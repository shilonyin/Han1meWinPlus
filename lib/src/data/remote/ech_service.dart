import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;

import 'windows_connection_factory.dart';

/// ECH 域名策略，参考 Han1meViewer 的 `EchHosts`。
///
/// 核心 Hanime 站群域名在开启 ECH 时使用 Cloudflare 官方共享活源 `cloudflare-ech.com`
/// 获取最新 ECHConfigList；普通域名仅查自身 HTTPS(65) 记录，不跨站借用配置。
abstract final class EchHosts {
  static const String liveSourceHost = 'cloudflare-ech.com';
  static final RegExp _ipv4Literal = RegExp(r'^\d{1,3}(?:\.\d{1,3}){3}$');

  /// 合法 DNS 主机名才有资格查询 HTTPS(65) ECH 配置（排除 IP 字面量与空串）。
  static bool shouldTryEch(String host) {
    final normalized = normalize(host);
    return normalized.isNotEmpty &&
        !normalized.contains(':') &&
        !_ipv4Literal.hasMatch(normalized);
  }

  /// 是否为 Hanime 核心站点或子域。
  static bool isCoreDomain(String host) {
    final h = normalize(host);
    return WindowsConnectionFactory.hanimeHosts.any(
      (core) => h == core || h.endsWith('.$core'),
    );
  }

  /// 归一化域名：去首尾空白、方括号与末尾点，转小写。
  static String normalize(String host) {
    var value = host.trim().toLowerCase();
    if (value.startsWith('[') && value.endsWith(']') && value.length > 2) {
      value = value.substring(1, value.length - 1);
    }
    while (value.endsWith('.')) {
      value = value.substring(0, value.length - 1);
    }
    return value;
  }
}

/// 缓存的一份 ECHConfigList 字节串及其过期时间。
class _CachedEchConfig {
  const _CachedEchConfig(this.wire, this.expiresAt);

  final Uint8List wire;
  final DateTime expiresAt;
}

/// 通过 DoH 查询 HTTPS(65) 记录以获取 RFC 9460 `ECHConfigList`。
///
/// 与普通 DoH 解析共用预设/自定义端点、bootstrap IP 和超时配置；
/// 额外内置与 Han1meViewer 同款的 `cf-gateway` 预设作为 ECH 查询兜底端点。
class EchDoh {
  EchDoh._();

  static const String cfGatewayPreset = 'cf-gateway';
  static const String cfGatewayUrl =
      'https://82sew1c85i.cloudflare-gateway.com/dns-query';
  static const List<String> cfGatewayBootstrap = <String>['172.64.229.69'];
  static const Duration _maxTtl = Duration(hours: 1);
  static const Duration _retryConfigTtl = Duration(minutes: 5);
  static const int _maxCnameDepth = 16;

  static final Map<String, _CachedEchConfig> _cache =
      <String, _CachedEchConfig>{};
  static final Map<String, Future<Uint8List?>> _inFlight =
      <String, Future<Uint8List?>>{};
  static int _epoch = 0;

  /// 仅供单元测试注入自定义 DoH 查询函数，验证并发去重与多端点竞速行为。
  @visibleForTesting
  static Future<({Uint8List wire, Duration ttl})?> Function({
    required Uri endpoint,
    required List<String> bootstrapIps,
    required String host,
    required Duration timeout,
  })? debugQueryOverride;

  /// 当前 DoH 配置变更时清空全部 ECH 配置缓存与在途查询。
  static void invalidateAll() {
    _epoch++;
    _cache.clear();
    _inFlight.clear();
  }

  /// 收到服务端 `ECH_REJECTED` 并附带 `retry_configs` 时写回缓存供立即重试。
  static void putRetryConfig(String host, Uint8List wire) {
    if (!isValidEchConfigList(wire)) return;
    final key = _cacheKey(host);
    _cache[key] = _CachedEchConfig(
      Uint8List.fromList(wire),
      DateTime.now().add(_retryConfigTtl),
    );
  }

  static String _cacheKey(String host) {
    final normalized = EchHosts.normalize(host);
    return EchHosts.isCoreDomain(normalized)
        ? EchHosts.liveSourceHost
        : normalized;
  }

  /// 静默预热核心域 ECH 配置（启动或网络设置更新后异步调用，不阻塞主路径）。
  static Future<void> warmUpCoreDomains({
    required String dohPreset,
    required String dohCustomUrl,
    required String dohBootstrapIps,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (!NativeEchBridge.isAvailable) return;
    try {
      await fetchConfigList(
        'hanime1.me',
        dohPreset: dohPreset,
        dohCustomUrl: dohCustomUrl,
        dohBootstrapIps: dohBootstrapIps,
        timeout: timeout,
      );
    } catch (_) {}
  }

  /// 获取 [host] 对应的 ECHConfigList（带 TTL 缓存、并发去重与多端点竞速）；查询失败返回 null。
  static Future<Uint8List?> fetchConfigList(
    String host, {
    required String dohPreset,
    required String dohCustomUrl,
    required String dohBootstrapIps,
    required Duration timeout,
    bool bypassCache = false,
  }) async {
    final normalized = EchHosts.normalize(host);
    if (!EchHosts.shouldTryEch(normalized)) return null;
    final sourceHost = _cacheKey(normalized);
    final now = DateTime.now();
    if (!bypassCache) {
      final hit = _cache[sourceHost];
      if (hit != null) {
        if (hit.expiresAt.isAfter(now)) return hit.wire;
        _cache.remove(sourceHost);
      }
      final existing = _inFlight[sourceHost];
      if (existing != null) return existing;
    }

    final endpoints = _candidateEndpoints(
      preset: dohPreset,
      customUrl: dohCustomUrl,
      bootstrapIps: dohBootstrapIps,
    );
    if (endpoints.isEmpty) return null;

    final requestEpoch = _epoch;
    final future = _raceEndpoints(
      endpoints: endpoints,
      sourceHost: sourceHost,
      timeout: timeout,
      requestEpoch: requestEpoch,
    );
    if (!bypassCache) {
      _inFlight[sourceHost] = future;
    }
    try {
      return await future;
    } finally {
      if (!bypassCache && identical(_inFlight[sourceHost], future)) {
        _inFlight.remove(sourceHost);
      }
    }
  }

  /// 并发向全部候选 DoH 端点查询 HTTPS(65) 记录，首个返回合法 ECH 配置即胜出返回。
  static Future<Uint8List?> _raceEndpoints({
    required List<({Uri uri, List<String> bootstrapIps})> endpoints,
    required String sourceHost,
    required Duration timeout,
    required int requestEpoch,
  }) {
    final completer = Completer<Uint8List?>();
    final query = debugQueryOverride ?? _queryHttpsRecord;
    var remaining = endpoints.length;

    void finishOne(({Uint8List wire, Duration ttl})? parsed) {
      remaining--;
      if (!completer.isCompleted && parsed != null) {
        if (requestEpoch == _epoch) {
          final ttl = parsed.ttl > _maxTtl ? _maxTtl : parsed.ttl;
          if (ttl > Duration.zero) {
            _cache[sourceHost] = _CachedEchConfig(
              parsed.wire,
              DateTime.now().add(ttl),
            );
          }
        }
        completer.complete(parsed.wire);
        return;
      }
      if (!completer.isCompleted && remaining == 0) {
        completer.complete(null);
      }
    }

    for (final ep in endpoints) {
      unawaited(
        query(
          endpoint: ep.uri,
          bootstrapIps: ep.bootstrapIps,
          host: sourceHost,
          timeout: timeout,
        ).then<void>(
          finishOne,
          onError: (Object _, StackTrace _) => finishOne(null),
        ),
      );
    }
    return completer.future;
  }

  /// 供单测校验不同 DoH 预设下的候选端点与引导 IP 隔离行为。
  @visibleForTesting
  static List<({Uri uri, List<String> bootstrapIps})> candidateEndpointsForTest({
    required String preset,
    required String customUrl,
    required String bootstrapIps,
  }) => _candidateEndpoints(
    preset: preset,
    customUrl: customUrl,
    bootstrapIps: bootstrapIps,
  );

  static List<({Uri uri, List<String> bootstrapIps})> _candidateEndpoints({
    required String preset,
    required String customUrl,
    required String bootstrapIps,
  }) {
    final customBootstrap = bootstrapIps
        .split(RegExp(r'[,;\s]+'))
        .where((value) => InternetAddress.tryParse(value) != null)
        .toList(growable: false);

    final list = <({Uri uri, List<String> bootstrapIps})>[];
    void addIfValid(
      String? rawUrl,
      List<String> fallbackBootstrap, {
      bool allowCustomBootstrap = false,
    }) {
      final uri = rawUrl == null ? null : Uri.tryParse(rawUrl.trim());
      if (uri == null || !uri.hasScheme || uri.host.isEmpty) return;
      if (list.any((item) => item.uri == uri)) return;
      list.add((
        uri: uri,
        bootstrapIps: allowCustomBootstrap && customBootstrap.isNotEmpty
            ? customBootstrap
            : fallbackBootstrap,
      ));
    }

    switch (preset) {
      case cfGatewayPreset:
        addIfValid(cfGatewayUrl, cfGatewayBootstrap, allowCustomBootstrap: true);
      case 'cloudflare':
        addIfValid(
          'https://cloudflare-dns.com/dns-query',
          const ['1.1.1.1', '1.0.0.1'],
          allowCustomBootstrap: true,
        );
      case 'alidns':
        addIfValid(
          'https://dns.alidns.com/dns-query',
          const ['223.5.5.5', '223.6.6.6'],
          allowCustomBootstrap: true,
        );
      case 'dnspod':
        addIfValid(
          'https://doh.pub/dns-query',
          const ['1.12.12.12', '120.53.53.53'],
          allowCustomBootstrap: true,
        );
      case 'custom':
        addIfValid(customUrl, const [], allowCustomBootstrap: true);
    }
    // 兜底公共端点始终保留各自的引导 IP，不被用户自定义的其它端点 IP 误覆盖。
    addIfValid(cfGatewayUrl, cfGatewayBootstrap);
    addIfValid('https://dns.alidns.com/dns-query', const ['223.5.5.5', '223.6.6.6']);
    return list;
  }

  static Future<({Uint8List wire, Duration ttl})?> _queryHttpsRecord({
    required Uri endpoint,
    required List<String> bootstrapIps,
    required String host,
    required Duration timeout,
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    // 轮询全部 bootstrap IP，无 bootstrap 时强制走系统直连避免 DoH 递归自解析。
    client.connectionFactory = (uri, proxyHost, proxyPort) async {
      if (proxyHost != null) {
        return Socket.startConnect(proxyHost, proxyPort ?? uri.port);
      }
      if (bootstrapIps.isEmpty || uri.host != endpoint.host) {
        return uri.scheme == 'https'
            ? SecureSocket.startConnect(uri.host, uri.port)
            : Socket.startConnect(uri.host, uri.port);
      }
      Object? lastError;
      for (final ip in bootstrapIps) {
        Socket? plain;
        try {
          plain = await Socket.connect(ip, uri.port, timeout: timeout);
          final secure = await SecureSocket.secure(plain, host: uri.host);
          return ConnectionTask.fromSocket(Future.value(secure), secure.destroy);
        } catch (error) {
          plain?.destroy();
          lastError = error;
        }
      }
      throw lastError ?? const SocketException('ECH DoH bootstrap unavailable');
    };
    try {
      final request = await client
          .getUrl(endpoint.replace(queryParameters: {'name': host, 'type': 'HTTPS'}))
          .timeout(timeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/dns-json');
      final response = await request.close().timeout(timeout);
      if (response.statusCode != HttpStatus.ok) return null;
      final raw = await utf8.decoder.bind(response).join().timeout(timeout);
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      return parseHttpsEchRecord(decoded, host);
    } finally {
      client.close(force: true);
    }
  }

  /// 从 `application/dns-json` 响应中沿 CNAME 链提取合法的 `ech=` 配置字节与 TTL。
  @visibleForTesting
  static ({Uint8List wire, Duration ttl})? parseHttpsEchRecord(
    Map<String, dynamic> dnsJson,
    String queryHost,
  ) {
    final answers = dnsJson['Answer'];
    if (answers is! List || answers.isEmpty) return null;
    var owner = EchHosts.normalize(queryHost);
    var minTtlSeconds = _maxTtl.inSeconds;
    final visited = <String>{};

    for (var depth = 0; depth <= _maxCnameDepth; depth++) {
      if (!visited.add(owner)) return null;
      for (final raw in answers) {
        if (raw is! Map) continue;
        final type = (raw['type'] as num?)?.toInt() ?? -1;
        if (type != 65) continue;
        final name = EchHosts.normalize(raw['name']?.toString() ?? '');
        if (name != owner) continue;
        final wire = extractEchWire(raw['data']?.toString() ?? '');
        if (wire == null) continue;
        final ttl = (raw['TTL'] as num?)?.toInt() ?? 60;
        final effectiveTtl = ttl < minTtlSeconds ? ttl : minTtlSeconds;
        return (
          wire: wire,
          ttl: Duration(seconds: effectiveTtl.clamp(0, _maxTtl.inSeconds)),
        );
      }
      String? nextOwner;
      for (final raw in answers) {
        if (raw is! Map) continue;
        final type = (raw['type'] as num?)?.toInt() ?? -1;
        if (type != 5) continue;
        final name = EchHosts.normalize(raw['name']?.toString() ?? '');
        if (name != owner) continue;
        final target = EchHosts.normalize(raw['data']?.toString() ?? '');
        if (target.isEmpty) continue;
        final ttl = (raw['TTL'] as num?)?.toInt() ?? 60;
        if (ttl < minTtlSeconds) minTtlSeconds = ttl;
        nextOwner = target;
        break;
      }
      if (nextOwner == null) return null;
      owner = nextOwner;
    }
    return null;
  }

  /// 从 HTTPS(65) 记录文本（如 `1 . alpn="h2" ech=AEX+...`）提取并校验 ECHConfigList 字节。
  @visibleForTesting
  static Uint8List? extractEchWire(String data) {
    final match = RegExp(r'(?:^|\s)ech="?([A-Za-z0-9+/=]+)"?(?:\s|$)')
        .firstMatch(data);
    if (match == null) return null;
    final b64 = match.group(1)!;
    try {
      final bytes = base64Decode(base64.normalize(b64));
      return isValidEchConfigList(bytes) ? Uint8List.fromList(bytes) : null;
    } catch (_) {
      return null;
    }
  }

  /// 校验 RFC 9460 ECHConfigList wire 格式（2 字节大端总长度 + 至少一条非空配置）。
  static bool isValidEchConfigList(Uint8List bytes) {
    if (bytes.length < 4) return false;
    final declared = (bytes[0] << 8) | bytes[1];
    return declared > 0 && declared == bytes.length - 2;
  }
}

/// 原生 ECH 握手结果状态。
enum EchConnectStatus { ok, echRejected, failed }

/// 单次原生 ECH 握手结果。
class EchConnectResult {
  const EchConnectResult({
    required this.status,
    this.localPort = 0,
    this.retryConfig,
    this.error,
  });

  final EchConnectStatus status;
  final int localPort;
  final Uint8List? retryConfig;
  final String? error;
}

typedef _NativeVersionC = ffi.Uint32 Function();
typedef _NativeVersionDart = int Function();

typedef _NativeConnectC = ffi.Int32 Function(
  ffi.Pointer<Utf8> host,
  ffi.Pointer<Utf8> ip,
  ffi.Uint16 port,
  ffi.Pointer<ffi.Uint8> echConfig,
  ffi.IntPtr echConfigLen,
  ffi.Uint32 timeoutMs,
  ffi.Uint8 allowBadCert,
  ffi.Pointer<ffi.Uint16> outLocalPort,
  ffi.Pointer<ffi.Uint8> outRetryBuf,
  ffi.IntPtr retryBufCap,
  ffi.Pointer<ffi.IntPtr> outRetryLen,
  ffi.Pointer<Utf8> outErrBuf,
  ffi.IntPtr errBufCap,
);

typedef _NativeConnectDart = int Function(
  ffi.Pointer<Utf8> host,
  ffi.Pointer<Utf8> ip,
  int port,
  ffi.Pointer<ffi.Uint8> echConfig,
  int echConfigLen,
  int timeoutMs,
  int allowBadCert,
  ffi.Pointer<ffi.Uint16> outLocalPort,
  ffi.Pointer<ffi.Uint8> outRetryBuf,
  int retryBufCap,
  ffi.Pointer<ffi.IntPtr> outRetryLen,
  ffi.Pointer<Utf8> outErrBuf,
  int errBufCap,
);

/// Windows 原生 Rust TLS 1.3 ECH 动态库（`han1me_ech.dll`）桥接层。
///
/// 握手通过 `Isolate.run` 在后台 isolate 中同步执行，绝不阻塞 UI 线程；
/// 单元测试进程或缺失 DLL 时平滑报告 `available == false` 并交由上层走普通直连。
abstract final class NativeEchBridge {
  static const String _dllName = 'han1me_ech.dll';
  static String? _resolvedPath;
  static bool? _available;
  static const int _poolSize = 3;
  static final List<_EchWorker> _idleWorkers = <_EchWorker>[];
  static final List<Completer<_EchWorker>> _waiters = <Completer<_EchWorker>>[];
  static int _spawnedWorkers = 0;

  /// 测试注入口：用于单元测试模拟 ECH 握手成功、被拒返回 retryConfig 等路径。
  @visibleForTesting
  static Future<EchConnectResult> Function({
    required String host,
    required String ip,
    required int port,
    required Uint8List echConfig,
    required Duration timeout,
    required bool allowBadCert,
  })? debugConnectOverride;

  /// 重置探测状态（仅供测试）。
  @visibleForTesting
  static void debugReset() {
    _resolvedPath = null;
    _available = null;
    debugConnectOverride = null;
    for (final worker in _idleWorkers) {
      worker.dispose();
    }
    _idleWorkers.clear();
    _spawnedWorkers = 0;
  }

  static Future<_EchWorker> _acquireWorker(String dllPath) async {
    if (_idleWorkers.isNotEmpty) return _idleWorkers.removeLast();
    if (_spawnedWorkers < _poolSize) {
      _spawnedWorkers++;
      try {
        return await _EchWorker.spawn(dllPath);
      } catch (_) {
        _spawnedWorkers--;
        rethrow;
      }
    }
    final completer = Completer<_EchWorker>();
    _waiters.add(completer);
    return completer.future;
  }

  static void _releaseWorker(_EchWorker worker) {
    if (_waiters.isNotEmpty) {
      _waiters.removeAt(0).complete(worker);
    } else {
      _idleWorkers.add(worker);
    }
  }

  /// 当前运行环境是否已成功载入 `han1me_ech.dll`。
  static bool get isAvailable {
    if (debugConnectOverride != null) return true;
    final cached = _available;
    if (cached != null) return cached;
    if (!Platform.isWindows) {
      _available = false;
      return false;
    }
    final candidates = <String>[
      path.join(File(Platform.resolvedExecutable).parent.path, _dllName),
      _dllName,
    ];
    for (final candidate in candidates) {
      try {
        final lib = ffi.DynamicLibrary.open(candidate);
        final version = lib
            .lookupFunction<_NativeVersionC, _NativeVersionDart>(
              'han1me_ech_version',
            )();
        if (version >= 1) {
          _resolvedPath = candidate;
          _available = true;
          return true;
        }
      } catch (_) {
        // 尝试下一候选路径。
      }
    }
    _available = false;
    return false;
  }

  /// 在后台 isolate 发起一次原生 TLS 1.3 ECH 握手，成功后返回本地回环转发端口。
  static Future<EchConnectResult> connect({
    required String host,
    required String ip,
    required int port,
    required Uint8List echConfig,
    required Duration timeout,
    required bool allowBadCert,
  }) {
    final override = debugConnectOverride;
    if (override != null) {
      return override(
        host: host,
        ip: ip,
        port: port,
        echConfig: echConfig,
        timeout: timeout,
        allowBadCert: allowBadCert,
      );
    }
    if (!isAvailable || _resolvedPath == null) {
      return Future<EchConnectResult>.value(
        const EchConnectResult(
          status: EchConnectStatus.failed,
          error: 'native ech dll unavailable',
        ),
      );
    }
    return _connectViaPool(
      _resolvedPath!,
      host,
      ip,
      port,
      echConfig,
      timeout.inMilliseconds,
      allowBadCert,
    );
  }

  static Future<EchConnectResult> _connectViaPool(
    String dllPath,
    String host,
    String ip,
    int port,
    Uint8List echConfig,
    int timeoutMs,
    bool allowBadCert,
  ) async {
    final worker = await _acquireWorker(dllPath);
    try {
      return await worker.connect(
        host: host,
        ip: ip,
        port: port,
        echConfig: echConfig,
        timeoutMs: timeoutMs,
        allowBadCert: allowBadCert,
      );
    } finally {
      _releaseWorker(worker);
    }
  }
}

/// 常驻轻量 ECH FFI Worker Isolate：只加载一次 `han1me_ech.dll` 并复用函数指针。
class _EchWorker {
  _EchWorker._(this._isolate, this._sendPort);

  final Isolate _isolate;
  final SendPort _sendPort;

  static Future<_EchWorker> spawn(String dllPath) async {
    final readyPort = ReceivePort();
    final isolate = await Isolate.spawn<_EchWorkerInit>(
      _echWorkerMain,
      _EchWorkerInit(readyPort.sendPort, dllPath),
      debugName: 'han1me-ech-worker',
    );
    final sendPort = await readyPort.first as SendPort;
    readyPort.close();
    return _EchWorker._(isolate, sendPort);
  }

  Future<EchConnectResult> connect({
    required String host,
    required String ip,
    required int port,
    required Uint8List echConfig,
    required int timeoutMs,
    required bool allowBadCert,
  }) async {
    final reply = ReceivePort();
    _sendPort.send(<Object?>[
      reply.sendPort,
      host,
      ip,
      port,
      TransferableTypedData.fromList(<Uint8List>[echConfig]),
      timeoutMs,
      allowBadCert,
    ]);
    final raw = await reply.first as List<Object?>;
    reply.close();
    final statusIndex = raw[0]! as int;
    final localPort = raw[1]! as int;
    final retryRaw = raw[2] as TransferableTypedData?;
    final error = raw[3] as String?;
    return EchConnectResult(
      status: EchConnectStatus.values[statusIndex],
      localPort: localPort,
      retryConfig: retryRaw?.materialize().asUint8List(),
      error: error,
    );
  }

  void dispose() {
    _sendPort.send(null);
    _isolate.kill(priority: Isolate.immediate);
  }
}

class _EchWorkerInit {
  const _EchWorkerInit(this.readyPort, this.dllPath);
  final SendPort readyPort;
  final String dllPath;
}

void _echWorkerMain(_EchWorkerInit init) {
  final lib = ffi.DynamicLibrary.open(init.dllPath);
  final connectFn = lib.lookupFunction<_NativeConnectC, _NativeConnectDart>(
    'han1me_ech_connect',
  );
  final inbox = ReceivePort();
  init.readyPort.send(inbox.sendPort);
  inbox.listen((Object? message) {
    if (message == null) {
      inbox.close();
      return;
    }
    if (message is! List || message.length < 7) return;
    final reply = message[0] as SendPort;
    final host = message[1] as String;
    final ip = message[2] as String;
    final port = message[3] as int;
    final echConfig =
        (message[4] as TransferableTypedData).materialize().asUint8List();
    final timeoutMs = message[5] as int;
    final allowBadCert = message[6] as bool;
    final result = _nativeEchConnectWithFn(
      connectFn,
      host,
      ip,
      port,
      echConfig,
      timeoutMs,
      allowBadCert,
    );
    reply.send(<Object?>[
      result.status.index,
      result.localPort,
      result.retryConfig == null
          ? null
          : TransferableTypedData.fromList(<Uint8List>[result.retryConfig!]),
      result.error,
    ]);
  });
}

EchConnectResult _nativeEchConnectWithFn(
  _NativeConnectDart connectFn,
  String host,
  String ip,
  int port,
  Uint8List echConfig,
  int timeoutMs,
  bool allowBadCert,
) {

  const retryCap = 4096;
  const errCap = 512;
  final hostPtr = host.toNativeUtf8();
  final ipPtr = ip.toNativeUtf8();
  final echPtr = calloc<ffi.Uint8>(echConfig.length);
  final outPortPtr = calloc<ffi.Uint16>();
  final retryBufPtr = calloc<ffi.Uint8>(retryCap);
  final outRetryLenPtr = calloc<ffi.IntPtr>();
  final errBufPtr = calloc<ffi.Uint8>(errCap);

  try {
    echPtr.asTypedList(echConfig.length).setAll(0, echConfig);
    final code = connectFn(
      hostPtr,
      ipPtr,
      port,
      echPtr,
      echConfig.length,
      timeoutMs,
      allowBadCert ? 1 : 0,
      outPortPtr,
      retryBufPtr,
      retryCap,
      outRetryLenPtr,
      errBufPtr.cast<Utf8>(),
      errCap,
    );
    final errText = errBufPtr.cast<Utf8>().toDartString();
    if (code == 0) {
      return EchConnectResult(
        status: EchConnectStatus.ok,
        localPort: outPortPtr.value,
      );
    }
    if (code == 1) {
      final retryLen = outRetryLenPtr.value;
      final retryBytes = retryLen > 0 && retryLen <= retryCap
          ? Uint8List.fromList(retryBufPtr.asTypedList(retryLen))
          : null;
      return EchConnectResult(
        status: EchConnectStatus.echRejected,
        retryConfig: retryBytes,
        error: errText.isEmpty ? 'ech rejected' : errText,
      );
    }
    return EchConnectResult(
      status: EchConnectStatus.failed,
      error: errText.isEmpty ? 'ech connect failed ($code)' : errText,
    );
  } finally {
    calloc.free(hostPtr);
    calloc.free(ipPtr);
    calloc.free(echPtr);
    calloc.free(outPortPtr);
    calloc.free(retryBufPtr);
    calloc.free(outRetryLenPtr);
    calloc.free(errBufPtr);
  }
}
