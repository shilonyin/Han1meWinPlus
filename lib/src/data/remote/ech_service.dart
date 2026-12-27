import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;

import '../local/feed_cache_store.dart';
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

  static const String _diskCachePrefix = 'ech_config_v1:';
  static const Duration _diskIoTimeout = Duration(milliseconds: 120);
  static final Map<String, _CachedEchConfig> _cache =
      <String, _CachedEchConfig>{};
  static final Map<String, Future<Uint8List?>> _inFlight =
      <String, Future<Uint8List?>>{};
  static final Map<String, HttpClient> _dohClients = <String, HttpClient>{};
  static int _epoch = 0;

  /// 仅供单元测试注入自定义 DoH 查询函数，验证并发去重与多端点竞速行为。
  @visibleForTesting
  static Future<({Uint8List wire, Duration ttl})?> Function({
    required Uri endpoint,
    required List<String> bootstrapIps,
    required String host,
    required Duration timeout,
  })? debugQueryOverride;

  /// 当前 DoH 配置变更时清空全部 ECH 配置缓存、复用的 DoH 连接池与在途查询。
  static void invalidateAll() {
    _epoch++;
    _cache.clear();
    _inFlight.clear();
    for (final client in _dohClients.values) {
      client.close(force: true);
    }
    _dohClients.clear();
  }

  static Future<_CachedEchConfig?> _readDiskCache(String sourceHost) async {
    if (debugQueryOverride != null) return null;
    try {
      final decoded = await FeedCacheStore.instance
          .read('$_diskCachePrefix$sourceHost')
          .timeout(_diskIoTimeout, onTimeout: () => null);
      if (decoded == null) return null;
      final expMs = decoded['exp'] as int? ?? 0;
      final expiresAt = DateTime.fromMillisecondsSinceEpoch(expMs);
      if (!expiresAt.isAfter(DateTime.now())) return null;
      final rawB64 = decoded['wire'] as String? ?? '';
      if (rawB64.isEmpty) return null;
      final wire = Uint8List.fromList(base64Decode(rawB64));
      if (!isValidEchConfigList(wire)) return null;
      return _CachedEchConfig(wire, expiresAt);
    } catch (_) {
      return null;
    }
  }

  static void _writeDiskCache(String sourceHost, Uint8List wire, DateTime expiresAt) {
    if (debugQueryOverride != null) return;
    unawaited(
      FeedCacheStore.instance
          .write('$_diskCachePrefix$sourceHost', {
            'exp': expiresAt.millisecondsSinceEpoch,
            'wire': base64Encode(wire),
          })
          .catchError((Object _) {}),
    );
  }

  /// 收到服务端 `ECH_REJECTED` 并附带 `retry_configs` 时写回内存与磁盘缓存供立即重试。
  static void putRetryConfig(String host, Uint8List wire) {
    if (!isValidEchConfigList(wire)) return;
    final key = _cacheKey(host);
    final copy = Uint8List.fromList(wire);
    final expiresAt = DateTime.now().add(_retryConfigTtl);
    _cache[key] = _CachedEchConfig(copy, expiresAt);
    _writeDiskCache(key, copy, expiresAt);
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
    Future<Uint8List?> runResolve() async {
      if (!bypassCache) {
        final diskHit = await _readDiskCache(sourceHost);
        if (diskHit != null) {
          if (requestEpoch == _epoch) {
            _cache[sourceHost] = diskHit;
          }
          return diskHit.wire;
        }
      }
      return _raceEndpoints(
        endpoints: endpoints,
        sourceHost: sourceHost,
        timeout: timeout,
        requestEpoch: requestEpoch,
      );
    }

    final future = runResolve();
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
            final expiresAt = DateTime.now().add(ttl);
            _cache[sourceHost] = _CachedEchConfig(parsed.wire, expiresAt);
            _writeDiskCache(sourceHost, parsed.wire, expiresAt);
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
          'https://dns.alidns.com/resolve',
          const ['223.5.5.5', '223.6.6.6'],
          allowCustomBootstrap: true,
        );
      case 'dnspod':
        addIfValid(
          'https://doh.pub/resolve',
          const ['1.12.12.12', '120.53.53.53'],
          allowCustomBootstrap: true,
        );
      case 'custom':
        addIfValid(customUrl, const [], allowCustomBootstrap: true);
    }
    // 兜底公共端点始终保留各自的引导 IP，不被用户自定义的其它端点 IP 误覆盖。
    // 阿里云 `/resolve` 国内直连免墙且原生支持 HTTPS(65) JSON（实测 ~150ms），与 cf-gateway 并发竞速。
    addIfValid('https://dns.alidns.com/resolve', const ['223.5.5.5', '223.6.6.6']);
    addIfValid(cfGatewayUrl, cfGatewayBootstrap);
    return list;
  }

  static HttpClient _clientForEndpoint(
    Uri endpoint,
    List<String> bootstrapIps,
    Duration timeout,
  ) {
    final key = '${endpoint.origin}|${bootstrapIps.join(',')}';
    final existing = _dohClients[key];
    if (existing != null) return existing;
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..idleTimeout = const Duration(seconds: 45)
      ..maxConnectionsPerHost = 4;
    // 对全部 bootstrap IP 做 120ms 错峰并发竞速，避免地区屏蔽首个引导 IP 时白等 5–10 秒超时。
    client.connectionFactory = (uri, proxyHost, proxyPort) async {
      if (proxyHost != null) {
        return Socket.startConnect(proxyHost, proxyPort ?? uri.port);
      }
      if (bootstrapIps.isEmpty || uri.host != endpoint.host) {
        return uri.scheme == 'https'
            ? SecureSocket.startConnect(uri.host, uri.port)
            : Socket.startConnect(uri.host, uri.port);
      }
      final socket = await raceBootstrapTls(
        ips: bootstrapIps,
        host: uri.host,
        port: uri.port,
        timeout: timeout,
      );
      return ConnectionTask.fromSocket(Future.value(socket), socket.destroy);
    };
    if (_dohClients.length >= 8) {
      final oldestKey = _dohClients.keys.first;
      _dohClients.remove(oldestKey)?.close(force: false);
    }
    _dohClients[key] = client;
    return client;
  }

  /// 对多组 DoH 引导 IP 做 120ms 错峰并发 TLS 竞速，首个握手成功立即胜出并销毁落后连接。
  static Future<SecureSocket> raceBootstrapTls({
    required List<String> ips,
    required String host,
    required int port,
    required Duration timeout,
  }) async {
    if (ips.length == 1) {
      final plain = await Socket.connect(ips.first, port, timeout: timeout);
      try {
        return await SecureSocket.secure(plain, host: host).timeout(timeout);
      } catch (_) {
        plain.destroy();
        rethrow;
      }
    }
    final completer = Completer<SecureSocket>();
    var nextIndex = 0;
    var active = 0;
    Timer? stagger;
    Timer? budgetTimer;
    Object? lastError;

    void stopTimers() {
      stagger?.cancel();
      stagger = null;
      budgetTimer?.cancel();
      budgetTimer = null;
    }

    budgetTimer = Timer(timeout, () {
      if (completer.isCompleted) return;
      stopTimers();
      completer.completeError(
        TimeoutException('DoH bootstrap TLS timed out for $host', timeout),
      );
    });

    void launchNext() {
      stagger?.cancel();
      stagger = null;
      if (completer.isCompleted) return;
      if (nextIndex >= ips.length) {
        if (active == 0) {
          stopTimers();
          completer.completeError(
            lastError ?? const SocketException('DoH bootstrap unavailable'),
          );
        }
        return;
      }
      final ip = ips[nextIndex++];
      active++;
      if (nextIndex < ips.length) {
        stagger = Timer(const Duration(milliseconds: 120), launchNext);
      }
      unawaited(() async {
        Socket? plain;
        try {
          plain = await Socket.connect(ip, port, timeout: timeout);
          if (completer.isCompleted) {
            plain.destroy();
            return;
          }
          final secure = await SecureSocket.secure(
            plain,
            host: host,
          ).timeout(timeout);
          if (!completer.isCompleted) {
            stopTimers();
            completer.complete(secure);
          } else {
            secure.destroy();
          }
        } catch (error) {
          plain?.destroy();
          lastError = error;
          active--;
          if (!completer.isCompleted) {
            if (nextIndex < ips.length) {
              launchNext();
            } else if (active == 0) {
              stopTimers();
              completer.completeError(error);
            }
          }
        }
      }());
    }

    launchNext();
    return completer.future;
  }

  static Future<({Uint8List wire, Duration ttl})?> _queryHttpsRecord({
    required Uri endpoint,
    required List<String> bootstrapIps,
    required String host,
    required Duration timeout,
  }) async {
    final client = _clientForEndpoint(endpoint, bootstrapIps, timeout);
    final request = await client
        .getUrl(endpoint.replace(queryParameters: {'name': host, 'type': 'HTTPS'}))
        .timeout(timeout);
    request.headers.set(HttpHeaders.acceptHeader, 'application/dns-json');
    final response = await request.close().timeout(timeout);
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>().catchError((Object _) {});
      return null;
    }
    final raw = await utf8.decoder.bind(response).join().timeout(timeout);
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) return null;
    return parseHttpsEchRecord(decoded, host);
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

/// 单次原生 HTTP/2 + TLS 1.3 ECH + Brotli 请求结果。
class NativeEchHttpResult {
  const NativeEchHttpResult({
    required this.statusCode,
    required this.headers,
    required this.bodyBytes,
    this.winnerIp = '',
    this.protocol = '',
    this.reused = false,
    this.connectMs = 0,
    this.totalMs = 0,
    this.echRejected = false,
    this.error,
  });

  final int statusCode;
  final Map<String, List<String>> headers;
  final Uint8List bodyBytes;
  final String winnerIp;
  final String protocol;
  final bool reused;
  final int connectMs;
  final int totalMs;
  final bool echRejected;
  final String? error;

  bool get ok => error == null && statusCode > 0;
}

/// 单次原生 ECH 节点测速结果。
class NativeEchProbeResult {
  const NativeEchProbeResult({
    required this.ok,
    this.milliseconds,
    this.echRejected = false,
    this.error,
  });

  final bool ok;
  final int? milliseconds;
  final bool echRejected;
  final String? error;
}

typedef _NativeVersionC = ffi.Uint32 Function();
typedef _NativeVersionDart = int Function();

typedef _NativeResetPoolC = ffi.Void Function();
typedef _NativeResetPoolDart = void Function();

typedef _NativeFreeBytesC = ffi.Void Function(
  ffi.Pointer<ffi.Uint8> ptr,
  ffi.IntPtr len,
  ffi.IntPtr cap,
);
typedef _NativeFreeBytesDart = void Function(
  ffi.Pointer<ffi.Uint8> ptr,
  int len,
  int cap,
);

typedef _NativeProbeIpC = ffi.Int32 Function(
  ffi.Pointer<Utf8> host,
  ffi.Pointer<Utf8> ip,
  ffi.Uint16 port,
  ffi.Pointer<ffi.Uint8> echConfig,
  ffi.IntPtr echConfigLen,
  ffi.Uint32 timeoutMs,
  ffi.Uint8 allowBadCert,
  ffi.Pointer<ffi.Uint32> outMs,
  ffi.Pointer<Utf8> outErrBuf,
  ffi.IntPtr errBufCap,
);
typedef _NativeProbeIpDart = int Function(
  ffi.Pointer<Utf8> host,
  ffi.Pointer<Utf8> ip,
  int port,
  ffi.Pointer<ffi.Uint8> echConfig,
  int echConfigLen,
  int timeoutMs,
  int allowBadCert,
  ffi.Pointer<ffi.Uint32> outMs,
  ffi.Pointer<Utf8> outErrBuf,
  int errBufCap,
);

typedef _NativePreconnectC = ffi.Int32 Function(
  ffi.Pointer<Utf8> host,
  ffi.Pointer<Utf8> ipsCsv,
  ffi.Uint16 port,
  ffi.Pointer<ffi.Uint8> echConfig,
  ffi.IntPtr echConfigLen,
  ffi.Uint32 timeoutMs,
  ffi.Uint8 allowBadCert,
  ffi.Pointer<Utf8> outWinnerIp,
  ffi.IntPtr winnerIpCap,
  ffi.Pointer<ffi.Uint32> outMs,
  ffi.Pointer<Utf8> outErrBuf,
  ffi.IntPtr errBufCap,
);
typedef _NativePreconnectDart = int Function(
  ffi.Pointer<Utf8> host,
  ffi.Pointer<Utf8> ipsCsv,
  int port,
  ffi.Pointer<ffi.Uint8> echConfig,
  int echConfigLen,
  int timeoutMs,
  int allowBadCert,
  ffi.Pointer<Utf8> outWinnerIp,
  int winnerIpCap,
  ffi.Pointer<ffi.Uint32> outMs,
  ffi.Pointer<Utf8> outErrBuf,
  int errBufCap,
);

typedef _NativeHttpRequestC = ffi.Int32 Function(
  ffi.Pointer<ffi.Uint8> reqJsonPtr,
  ffi.IntPtr reqJsonLen,
  ffi.Pointer<ffi.Uint8> bodyPtr,
  ffi.IntPtr bodyLen,
  ffi.Pointer<ffi.Uint8> echConfigPtr,
  ffi.IntPtr echConfigLen,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>> outMetaPtr,
  ffi.Pointer<ffi.IntPtr> outMetaLen,
  ffi.Pointer<ffi.IntPtr> outMetaCap,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>> outBodyPtr,
  ffi.Pointer<ffi.IntPtr> outBodyLen,
  ffi.Pointer<ffi.IntPtr> outBodyCap,
);
typedef _NativeHttpRequestDart = int Function(
  ffi.Pointer<ffi.Uint8> reqJsonPtr,
  int reqJsonLen,
  ffi.Pointer<ffi.Uint8> bodyPtr,
  int bodyLen,
  ffi.Pointer<ffi.Uint8> echConfigPtr,
  int echConfigLen,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>> outMetaPtr,
  ffi.Pointer<ffi.IntPtr> outMetaLen,
  ffi.Pointer<ffi.IntPtr> outMetaCap,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>> outBodyPtr,
  ffi.Pointer<ffi.IntPtr> outBodyLen,
  ffi.Pointer<ffi.IntPtr> outBodyCap,
);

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
/// v3 起在兼容原 TCP 中继通道的同时，提供原生 HTTP/2 多路复用 + TLS 1.3 ECH + Brotli 引擎、
/// 原生多 IP 竞速预热与真 ECH 单 IP 延迟探测。所有 FFI 调用均在常驻后台 Worker Isolate
/// 中执行，绝不阻塞 UI 线程。
abstract final class NativeEchBridge {
  static const String _dllName = 'han1me_ech.dll';
  static String? _resolvedPath;
  static bool? _available;
  static int _version = 0;
  static _NativeResetPoolDart? _resetPoolFn;
  static const int _poolSize = 8;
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

  /// 测试注入口：模拟原生 ECH 节点延迟探测。
  @visibleForTesting
  static Future<NativeEchProbeResult> Function({
    required String host,
    required String ip,
    required int port,
    required Uint8List echConfig,
    required Duration timeout,
    required bool allowBadCert,
  })? debugProbeOverride;

  /// 测试注入口：模拟原生 HTTP/2 + ECH + Brotli 请求。
  @visibleForTesting
  static Future<NativeEchHttpResult> Function({
    required String method,
    required String url,
    required String host,
    required int port,
    required List<String> ips,
    required List<(String, String)> headers,
    required Uint8List body,
    required Uint8List echConfig,
    required Duration timeout,
    required bool allowBadCert,
  })? debugHttpOverride;

  /// 测试注入口：观测原生连接池重置调用。
  @visibleForTesting
  static VoidCallback? debugResetPoolOverride;

  /// 重置探测状态（仅供测试）。
  @visibleForTesting
  static void debugReset() {
    _resolvedPath = null;
    _available = null;
    _version = 0;
    _resetPoolFn = null;
    debugConnectOverride = null;
    debugProbeOverride = null;
    debugHttpOverride = null;
    debugResetPoolOverride = null;
    for (final worker in _idleWorkers) {
      worker.dispose();
    }
    _idleWorkers.clear();
    _spawnedWorkers = 0;
  }

  /// 当前载入的原生库是否支持 v3 原生 HTTP/2 + ECH + Brotli 通道。
  static bool get supportsHttp2 {
    if (debugHttpOverride != null) return true;
    return isAvailable && _version >= 3;
  }

  /// 当前载入的原生库是否支持 v3 原生真 ECH 节点测速。
  static bool get supportsProbe {
    if (debugProbeOverride != null) return true;
    return isAvailable && _version >= 3;
  }

  /// 清空原生 HTTP/2 持久连接池（网络设置或代理切换时调用）。
  static void resetHttpPool() {
    final override = debugResetPoolOverride;
    if (override != null) {
      override();
      return;
    }
    if (debugHttpOverride != null) return;
    if (!isAvailable || _version < 3 || _resolvedPath == null) return;
    try {
      _resetPoolFn ??= ffi.DynamicLibrary.open(_resolvedPath!)
          .lookupFunction<_NativeResetPoolC, _NativeResetPoolDart>(
            'han1me_ech_reset_pool',
          );
      _resetPoolFn!();
    } catch (_) {}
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
    if (debugConnectOverride != null ||
        debugProbeOverride != null ||
        debugHttpOverride != null) {
      return true;
    }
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
          _version = version;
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

  /// 测速单个候选 IP 的真实 TCP + TLS 1.3 ECH 握手延迟（不建回环中继）。
  static Future<NativeEchProbeResult> probeIp({
    required String host,
    required String ip,
    required int port,
    required Uint8List echConfig,
    required Duration timeout,
    required bool allowBadCert,
  }) async {
    final override = debugProbeOverride;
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
    if (!isAvailable || _version < 3 || _resolvedPath == null) {
      return const NativeEchProbeResult(
        ok: false,
        error: 'native ech v3 unavailable',
      );
    }
    final worker = await _acquireWorker(_resolvedPath!);
    try {
      return await worker.probeIp(
        host: host,
        ip: ip,
        port: port,
        echConfig: echConfig,
        timeoutMs: timeout.inMilliseconds,
        allowBadCert: allowBadCert,
      );
    } finally {
      _releaseWorker(worker);
    }
  }

  /// 异步多 IP 竞速预热面向 [host] 的 HTTP/2 + TLS 1.3 ECH 持久连接。
  static Future<({bool ok, String winnerIp, int milliseconds})> preconnect({
    required String host,
    required List<String> ips,
    required int port,
    required Uint8List echConfig,
    required Duration timeout,
    required bool allowBadCert,
  }) async {
    if (!isAvailable || _version < 3 || _resolvedPath == null || ips.isEmpty) {
      return (ok: false, winnerIp: '', milliseconds: 0);
    }
    final worker = await _acquireWorker(_resolvedPath!);
    try {
      return await worker.preconnect(
        host: host,
        ipsCsv: ips.join(','),
        port: port,
        echConfig: echConfig,
        timeoutMs: timeout.inMilliseconds,
        allowBadCert: allowBadCert,
      );
    } finally {
      _releaseWorker(worker);
    }
  }

  /// 通过原生 HTTP/2 + TLS 1.3 ECH + Brotli/Gzip 持久连接池发起一次完整请求。
  static Future<NativeEchHttpResult> httpRequest({
    required String method,
    required String url,
    required String host,
    required int port,
    required List<String> ips,
    required List<(String, String)> headers,
    required Uint8List body,
    required Uint8List echConfig,
    required Duration timeout,
    required bool allowBadCert,
  }) async {
    final override = debugHttpOverride;
    if (override != null) {
      return override(
        method: method,
        url: url,
        host: host,
        port: port,
        ips: ips,
        headers: headers,
        body: body,
        echConfig: echConfig,
        timeout: timeout,
        allowBadCert: allowBadCert,
      );
    }
    if (!isAvailable || _version < 3 || _resolvedPath == null) {
      return NativeEchHttpResult(
        statusCode: 0,
        headers: const {},
        bodyBytes: Uint8List(0),
        error: 'native ech http2 unavailable',
      );
    }
    final worker = await _acquireWorker(_resolvedPath!);
    try {
      return await worker.httpRequest(
        method: method,
        url: url,
        host: host,
        port: port,
        ips: ips,
        headers: headers,
        body: body,
        echConfig: echConfig,
        timeoutMs: timeout.inMilliseconds,
        allowBadCert: allowBadCert,
      );
    } finally {
      _releaseWorker(worker);
    }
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
      0, // op=connect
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

  Future<NativeEchProbeResult> probeIp({
    required String host,
    required String ip,
    required int port,
    required Uint8List echConfig,
    required int timeoutMs,
    required bool allowBadCert,
  }) async {
    final reply = ReceivePort();
    _sendPort.send(<Object?>[
      1, // op=probe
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
    return NativeEchProbeResult(
      ok: raw[0]! as bool,
      milliseconds: raw[1] as int?,
      echRejected: raw[2]! as bool,
      error: raw[3] as String?,
    );
  }

  Future<({bool ok, String winnerIp, int milliseconds})> preconnect({
    required String host,
    required String ipsCsv,
    required int port,
    required Uint8List echConfig,
    required int timeoutMs,
    required bool allowBadCert,
  }) async {
    final reply = ReceivePort();
    _sendPort.send(<Object?>[
      2, // op=preconnect
      reply.sendPort,
      host,
      ipsCsv,
      port,
      TransferableTypedData.fromList(<Uint8List>[echConfig]),
      timeoutMs,
      allowBadCert,
    ]);
    final raw = await reply.first as List<Object?>;
    reply.close();
    return (
      ok: raw[0]! as bool,
      winnerIp: raw[1]! as String,
      milliseconds: raw[2]! as int,
    );
  }

  Future<NativeEchHttpResult> httpRequest({
    required String method,
    required String url,
    required String host,
    required int port,
    required List<String> ips,
    required List<(String, String)> headers,
    required Uint8List body,
    required Uint8List echConfig,
    required int timeoutMs,
    required bool allowBadCert,
  }) async {
    final reply = ReceivePort();
    final reqJson = utf8.encode(
      jsonEncode(<String, Object?>{
        'method': method,
        'url': url,
        'host': host,
        'port': port,
        'ips': ips,
        'headers': [for (final h in headers) <String>[h.$1, h.$2]],
        'timeout_ms': timeoutMs,
        'allow_bad_cert': allowBadCert ? 1 : 0,
      }),
    );
    _sendPort.send(<Object?>[
      3, // op=http
      reply.sendPort,
      TransferableTypedData.fromList(<Uint8List>[Uint8List.fromList(reqJson)]),
      TransferableTypedData.fromList(<Uint8List>[body]),
      TransferableTypedData.fromList(<Uint8List>[echConfig]),
    ]);
    final raw = await reply.first as List<Object?>;
    reply.close();
    final metaJson = raw[0] as String?;
    final bodyData = raw[1] as TransferableTypedData?;
    final fallbackErr = raw[2] as String?;
    final bodyBytes = bodyData?.materialize().asUint8List() ?? Uint8List(0);
    if (metaJson == null || metaJson.isEmpty) {
      return NativeEchHttpResult(
        statusCode: 0,
        headers: const {},
        bodyBytes: Uint8List(0),
        error: fallbackErr ?? 'empty native meta',
      );
    }
    final decoded = jsonDecode(metaJson) as Map<String, dynamic>;
    final rawHeaders = (decoded['headers'] as Map?) ?? const {};
    final parsedHeaders = <String, List<String>>{
      for (final entry in rawHeaders.entries)
        entry.key.toString(): (entry.value as List? ?? const [])
            .map((item) => item.toString())
            .toList(growable: false),
    };
    return NativeEchHttpResult(
      statusCode: (decoded['status'] as num?)?.toInt() ?? 0,
      headers: parsedHeaders,
      bodyBytes: bodyBytes,
      winnerIp: decoded['winner_ip'] as String? ?? '',
      protocol: decoded['protocol'] as String? ?? '',
      reused: decoded['reused'] == true,
      connectMs: (decoded['connect_ms'] as num?)?.toInt() ?? 0,
      totalMs: (decoded['total_ms'] as num?)?.toInt() ?? 0,
      echRejected: decoded['ech_rejected'] == true,
      error: decoded['error'] as String?,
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
  _NativeProbeIpDart? probeFn;
  _NativePreconnectDart? preconnectFn;
  _NativeHttpRequestDart? httpFn;
  _NativeFreeBytesDart? freeBytesFn;
  try {
    probeFn = lib.lookupFunction<_NativeProbeIpC, _NativeProbeIpDart>(
      'han1me_ech_probe_ip',
    );
    preconnectFn = lib.lookupFunction<_NativePreconnectC, _NativePreconnectDart>(
      'han1me_ech_preconnect',
    );
    httpFn = lib.lookupFunction<_NativeHttpRequestC, _NativeHttpRequestDart>(
      'han1me_ech_http_request',
    );
    freeBytesFn = lib.lookupFunction<_NativeFreeBytesC, _NativeFreeBytesDart>(
      'han1me_ech_free_bytes',
    );
  } catch (_) {
    // 兼容旧版 v1/v2 DLL。
  }

  final inbox = ReceivePort();
  init.readyPort.send(inbox.sendPort);
  inbox.listen((Object? message) {
    if (message == null) {
      inbox.close();
      return;
    }
    if (message is! List || message.length < 3) return;
    final op = message[0] as int;
    final reply = message[1] as SendPort;

    try {
      if (op == 0) {
        final host = message[2] as String;
        final ip = message[3] as String;
        final port = message[4] as int;
        final echConfig =
            (message[5] as TransferableTypedData).materialize().asUint8List();
        final timeoutMs = message[6] as int;
        final allowBadCert = message[7] as bool;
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
      } else if (op == 1) {
        if (probeFn == null) {
          reply.send(<Object?>[false, null, false, 'probe unavailable']);
          return;
        }
        final host = message[2] as String;
        final ip = message[3] as String;
        final port = message[4] as int;
        final echConfig =
            (message[5] as TransferableTypedData).materialize().asUint8List();
        final timeoutMs = message[6] as int;
        final allowBadCert = message[7] as bool;
        reply.send(
          _nativeProbeIpWithFn(
            probeFn,
            host,
            ip,
            port,
            echConfig,
            timeoutMs,
            allowBadCert,
          ),
        );
      } else if (op == 2) {
        if (preconnectFn == null) {
          reply.send(<Object?>[false, '', 0]);
          return;
        }
        final host = message[2] as String;
        final ipsCsv = message[3] as String;
        final port = message[4] as int;
        final echConfig =
            (message[5] as TransferableTypedData).materialize().asUint8List();
        final timeoutMs = message[6] as int;
        final allowBadCert = message[7] as bool;
        reply.send(
          _nativePreconnectWithFn(
            preconnectFn,
            host,
            ipsCsv,
            port,
            echConfig,
            timeoutMs,
            allowBadCert,
          ),
        );
      } else if (op == 3) {
        if (httpFn == null || freeBytesFn == null) {
          reply.send(<Object?>[null, null, 'http2 unavailable']);
          return;
        }
        final reqJson =
            (message[2] as TransferableTypedData).materialize().asUint8List();
        final reqBody =
            (message[3] as TransferableTypedData).materialize().asUint8List();
        final echConfig =
            (message[4] as TransferableTypedData).materialize().asUint8List();
        reply.send(
          _nativeHttpRequestWithFn(httpFn, freeBytesFn, reqJson, reqBody, echConfig),
        );
      }
    } catch (error) {
      // 确保任意异常路径都回包，避免主 Isolate 的 await reply.first 永久挂死。
      switch (op) {
        case 0:
          reply.send(<Object?>[EchConnectStatus.failed.index, 0, null, '$error']);
        case 1:
          reply.send(<Object?>[false, null, false, '$error']);
        case 2:
          reply.send(<Object?>[false, '', 0]);
        case 3:
          reply.send(<Object?>[null, null, '$error']);
      }
    }
  });
}

List<Object?> _nativeProbeIpWithFn(
  _NativeProbeIpDart probeFn,
  String host,
  String ip,
  int port,
  Uint8List echConfig,
  int timeoutMs,
  bool allowBadCert,
) {
  const errCap = 256;
  final hostPtr = host.toNativeUtf8();
  final ipPtr = ip.toNativeUtf8();
  final echPtr = calloc<ffi.Uint8>(echConfig.length);
  final outMsPtr = calloc<ffi.Uint32>();
  final errBufPtr = calloc<ffi.Uint8>(errCap);
  try {
    echPtr.asTypedList(echConfig.length).setAll(0, echConfig);
    final code = probeFn(
      hostPtr,
      ipPtr,
      port,
      echPtr,
      echConfig.length,
      timeoutMs,
      allowBadCert ? 1 : 0,
      outMsPtr,
      errBufPtr.cast<Utf8>(),
      errCap,
    );
    if (code == 0) {
      return <Object?>[true, outMsPtr.value, false, null];
    }
    final errText = errBufPtr.cast<Utf8>().toDartString();
    return <Object?>[false, null, code == 1, errText];
  } finally {
    calloc.free(hostPtr);
    calloc.free(ipPtr);
    calloc.free(echPtr);
    calloc.free(outMsPtr);
    calloc.free(errBufPtr);
  }
}

List<Object?> _nativePreconnectWithFn(
  _NativePreconnectDart preconnectFn,
  String host,
  String ipsCsv,
  int port,
  Uint8List echConfig,
  int timeoutMs,
  bool allowBadCert,
) {
  const winnerCap = 128;
  const errCap = 256;
  final hostPtr = host.toNativeUtf8();
  final ipsPtr = ipsCsv.toNativeUtf8();
  final echPtr = calloc<ffi.Uint8>(echConfig.length);
  final winnerBuf = calloc<ffi.Uint8>(winnerCap);
  final outMsPtr = calloc<ffi.Uint32>();
  final errBufPtr = calloc<ffi.Uint8>(errCap);
  try {
    echPtr.asTypedList(echConfig.length).setAll(0, echConfig);
    final code = preconnectFn(
      hostPtr,
      ipsPtr,
      port,
      echPtr,
      echConfig.length,
      timeoutMs,
      allowBadCert ? 1 : 0,
      winnerBuf.cast<Utf8>(),
      winnerCap,
      outMsPtr,
      errBufPtr.cast<Utf8>(),
      errCap,
    );
    if (code == 0) {
      return <Object?>[
        true,
        winnerBuf.cast<Utf8>().toDartString(),
        outMsPtr.value,
      ];
    }
    return <Object?>[false, '', 0];
  } finally {
    calloc.free(hostPtr);
    calloc.free(ipsPtr);
    calloc.free(echPtr);
    calloc.free(winnerBuf);
    calloc.free(outMsPtr);
    calloc.free(errBufPtr);
  }
}

List<Object?> _nativeHttpRequestWithFn(
  _NativeHttpRequestDart httpFn,
  _NativeFreeBytesDart freeBytesFn,
  Uint8List reqJson,
  Uint8List reqBody,
  Uint8List echConfig,
) {
  final reqPtr = calloc<ffi.Uint8>(reqJson.length);
  final bodyPtr = reqBody.isEmpty ? ffi.nullptr : calloc<ffi.Uint8>(reqBody.length);
  final echPtr = calloc<ffi.Uint8>(echConfig.length);
  final outMetaPtr = calloc<ffi.Pointer<ffi.Uint8>>();
  final outMetaLen = calloc<ffi.IntPtr>();
  final outMetaCap = calloc<ffi.IntPtr>();
  final outBodyPtr = calloc<ffi.Pointer<ffi.Uint8>>();
  final outBodyLen = calloc<ffi.IntPtr>();
  final outBodyCap = calloc<ffi.IntPtr>();
  try {
    reqPtr.asTypedList(reqJson.length).setAll(0, reqJson);
    if (reqBody.isNotEmpty) {
      bodyPtr.asTypedList(reqBody.length).setAll(0, reqBody);
    }
    echPtr.asTypedList(echConfig.length).setAll(0, echConfig);
    final code = httpFn(
      reqPtr,
      reqJson.length,
      bodyPtr,
      reqBody.length,
      echPtr,
      echConfig.length,
      outMetaPtr,
      outMetaLen,
      outMetaCap,
      outBodyPtr,
      outBodyLen,
      outBodyCap,
    );
    if (code != 0) {
      return <Object?>[null, null, 'native http call failed ($code)'];
    }
    final mPtr = outMetaPtr.value;
    final mLen = outMetaLen.value;
    final mCap = outMetaCap.value;
    final bPtr = outBodyPtr.value;
    final bLen = outBodyLen.value;
    final bCap = outBodyCap.value;
    try {
      String? metaText;
      if (mPtr != ffi.nullptr && mLen > 0) {
        metaText = utf8.decode(mPtr.asTypedList(mLen), allowMalformed: true);
      }
      TransferableTypedData? bodyTransfer;
      if (bPtr != ffi.nullptr && bLen > 0) {
        final copy = Uint8List.fromList(bPtr.asTypedList(bLen));
        bodyTransfer = TransferableTypedData.fromList(<Uint8List>[copy]);
      }
      return <Object?>[metaText, bodyTransfer, null];
    } finally {
      if (mPtr != ffi.nullptr && mCap > 0) freeBytesFn(mPtr, mLen, mCap);
      if (bPtr != ffi.nullptr && bCap > 0) freeBytesFn(bPtr, bLen, bCap);
    }
  } finally {
    calloc.free(reqPtr);
    if (bodyPtr != ffi.nullptr) calloc.free(bodyPtr);
    calloc.free(echPtr);
    calloc.free(outMetaPtr);
    calloc.free(outMetaLen);
    calloc.free(outMetaCap);
    calloc.free(outBodyPtr);
    calloc.free(outBodyLen);
    calloc.free(outBodyCap);
  }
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
