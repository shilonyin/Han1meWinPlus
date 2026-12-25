import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'address_ranker.dart';
import 'ech_service.dart';
import 'network_exceptions.dart';

class WindowsConnectionFactory {
  static const hanimeHosts = {'hanime1.me', 'hanime1.com', 'hanimeone.me'};

  /// Cloudflare edge addresses that actually serve [hanimeHosts] with the right
  /// SNI. Verified 2026-09-15 by requesting `/` and `/search` over each address:
  /// `162.159.0.1`, `108.162.192.1` and `172.64.33.1` answer Cloudflare
  /// error 1034 (Direct IP access not allowed) for every path, so they were
  /// removed — dialing them only burned the timeout already before.
  static const builtInAddresses = [
    '104.26.8.104',
    '172.67.74.156',
    '172.64.229.154',
    '104.19.0.1',
    '104.18.0.1',
    '104.16.0.1',
    '188.114.96.1',
    '2606:4700:3035::ac43:bb8d',
    '2606:4700:3030::6815:746',
    '2606:4700:3030::6815:714',
  ];

  /// 图片 CDN（CDN77）的优选节点。实测同一张缩略图：`89.187.187.14` 总耗时
  /// 0.95s（TLS 0.31s），而 `143.244.51.58` / `.245` 的 TLS 握手要 1.4-1.6s、
  /// 总耗时 2.5-3.9s。系统 DNS 会同时返回这两段并随机命中，所以固定优先快节点；
  /// 它们连不上时仍会回退到系统解析（`_connect` 里把域名接在最后）。
  static const imageCdnAddresses = ['89.187.187.14', '89.187.187.10', '89.187.187.19'];

  /// host → 实测可用的地址。
  ///
  /// getchu 是日本源站，全站只有 `210.155.150.145` / `.166` 两个地址，而且质量极不稳定：
  /// 2026-09-15 实测 `.166` 直连 0.5s（`.145` 超时），到 09-21 就完全反了过来 —— `.166`
  /// 直接连不上、`.145` 能通但整页要 8.2s，而**走代理只要 1.79s**。所以两个都放进来，
  /// 交给 `AddressRanker` 按实测延迟挑，别再手工判断哪个快（判断一次就过期一次）。
  /// AV 源站点的候选地址。
  ///
  /// 五个内置 AV 源里只有 xHamster 的边缘地址在**直连**下真的能服务
  /// （2026-10-23 实测 `104.16.3.81` → 200 4.8s、`104.16.4.81` → 200 5.9s）。
  /// missav.ai / jable.tv / supjav.com / kissjav.li 的 Cloudflare 地址直连全部
  /// 超时或被按 IP 拒绝（403），必须走代理 —— 往候选池里塞这些地址等于每次都
  /// 先烧掉几个 4 秒超时，所以它们不列地址，请求直接回退到系统解析。
  static const javAddresses = <String, List<String>>{
    'zh.xhamster.com': ['104.16.3.81', '104.16.4.81'],
  };

  static const builtInHosts = <String, List<String>>{
    'hanime1.me': builtInAddresses,
    'hanime1.com': builtInAddresses,
    'hanimeone.me': builtInAddresses,
    'www.getchu.com': ['210.155.150.145', '210.155.150.166'],
    'vdownload.hembed.com': imageCdnAddresses,
    '1497203185.rsc.cdn77.org': imageCdnAddresses,
    ...javAddresses,
  };

  /// 解析用户填写的自定义直连 IP 列表（支持逗号、分号、换行或空格分隔）。
  static List<String> parseCustomHosts(String raw) => raw
      .split(RegExp(r'[,;\s]+'))
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toSet()
      .toList(growable: false);

  /// 校验自定义直连 IP 文本；返回不合法条目列表（为空表示全部有效）。
  static List<String> invalidCustomHosts(String raw) {
    if (raw.trim().isEmpty) return const [];
    final invalid = <String>[];
    for (final ip in parseCustomHosts(raw)) {
      final normalized = ip.startsWith('[') && ip.endsWith(']')
          ? ip.substring(1, ip.length - 1)
          : ip;
      if (InternetAddress.tryParse(normalized) == null) invalid.add(ip);
    }
    return invalid;
  }

  /// 提取合法的自定义直连 IP（去掉括号与非法项）。
  static List<String> validCustomHosts(String raw) {
    final result = <String>[];
    for (final ip in parseCustomHosts(raw)) {
      final normalized = ip.startsWith('[') && ip.endsWith(']')
          ? ip.substring(1, ip.length - 1)
          : ip;
      if (InternetAddress.tryParse(normalized) != null) result.add(normalized);
    }
    return result;
  }

  WindowsConnectionFactory({
    required this.useBuiltInHosts,
    required this.useDoh,
    required this.dohPreset,
    required this.dohCustomUrl,
    required this.dohBootstrapIps,
    required this.dohTimeoutSeconds,
    this.customHosts = '',
    this.useEch = true,
  });

  final bool useBuiltInHosts;
  final bool useDoh;
  final String dohPreset;
  final String dohCustomUrl;
  final String dohBootstrapIps;
  final int dohTimeoutSeconds;
  final String customHosts;
  final bool useEch;

  Duration get _timeout => Duration(seconds: dohTimeoutSeconds);

  /// 域名兜底那一跳的等待上限。
  ///
  /// 比 [AddressRanker.probeTimeout] 宽（要走一次系统 DNS），但比 HttpClient 的
  /// 20s 连接超时窄：候选全挂时用户能早 12 秒看到「这个站点连不上」并直接去改代理。
  static const _hostFallbackTimeout = Duration(seconds: 8);

  /// 一次连接总共能花多久。
  ///
  /// 候选表最多 9 项、每项各自 4s 超时，最坏要 36 秒才轮完 —— 比改之前卡满 20s 还糟，
  /// 而且期间界面什么都不说。这里给个总预算：能用的节点在 4s 内就握手完了，轮过三个
  /// 都没好就说明线路本身不通，早点把结论交给界面。
  static const _connectBudget = Duration(seconds: 12);

  Future<ConnectionTask<Socket>> call(Uri uri, String? proxyHost, int? proxyPort) async {
    if (proxyHost != null) return Socket.startConnect(proxyHost, proxyPort ?? uri.port);
    final port = uri.hasPort ? uri.port : (uri.isScheme('https') ? 443 : 80);
    if (uri.isScheme('http')) return Socket.startConnect(uri.host, port);
    final custom = hanimeHosts.contains(uri.host)
        ? validCustomHosts(customHosts)
        : const <String>[];
    final builtInBase = useBuiltInHosts ? builtInHosts[uri.host] : null;
    final builtIn = custom.isNotEmpty
        ? <String>[...custom, ...?builtInBase]
        : builtInBase;
    final shouldTryEch =
        useEch && NativeEchBridge.isAvailable && EchHosts.isCoreDomain(uri.host);

    // DoH 与内置 Hosts 互补，但当已命中内置优选 IP 时不阻塞在 DoH 往返上：
    // 立即使用已缓存的 DoH 结果（若有）+ 内置 IP 并发建连，同时在后台静默刷新 DoH 缓存。
    List<String> resolved = const <String>[];
    if (builtIn != null) {
      if (useDoh) {
        final cachedDoh = _readCachedDoh(uri.host);
        if (cachedDoh != null) {
          resolved = cachedDoh;
        } else {
          unawaited(_resolveWithDoh(uri.host));
        }
      }
    } else if (useDoh || shouldTryEch) {
      resolved = await _resolveWithDoh(uri.host);
    }

    if (builtIn != null) {
      // 后台预热探测：只有「没有数据」或「数据已过期」的 host 才会真的发起，
      // 而且不 await——本次请求仍按当前已知的排序走，不会因为探测而变慢。
      // 开启 ECH 时跳过核心域的明文 SNI 探测，避免明文握手触发网络重置把健康 IP 标黑。
      if (useBuiltInHosts) {
        final warmTargets = (useEch && NativeEchBridge.isAvailable)
            ? <String, List<String>>{
                for (final entry in builtInHosts.entries)
                  if (!EchHosts.isCoreDomain(entry.key)) entry.key: entry.value,
              }
            : builtInHosts;
        if (warmTargets.isNotEmpty) {
          unawaited(
            AddressRanker.instance.warmUp(
              warmTargets,
              allowBadCertificate: hanimeHosts.contains,
            ),
          );
        }
      }
      return _connect(uri, mergeCandidates(builtIn: builtIn, resolved: resolved, host: uri.host), port, pinnedCustom: custom);
    }
    if (!useDoh && !shouldTryEch) return _startConnect(uri.host, port);
    return _connect(uri, mergeCandidates(builtIn: const [], resolved: resolved, host: uri.host), port);
  }

  /// 把「内置地址」「DoH 解析结果」「域名兜底项」合成一个候选池。
  ///
  /// 顺序是刻意的：[builtIn] 在前保证内置优选节点的优先级，[resolved] 接上让 DoH
  /// 能补上内置列表失效/过期的情况，[host] 永远最后 —— `AddressRanker.order` 也会
  /// 把非字面量地址恒定排在末尾，两边一致，绝不会出现「域名兜底项挡住真实 IP」。
  ///
  /// 去重是必要的：DoH 解析出来的往往就是那几个 Cloudflare anycast IP，和内置列表
  /// 高度重叠；不去重的话 `_connect` 会把同一个坏地址重复烧好几遍超时。
  static List<String> mergeCandidates({required List<String> builtIn, required List<String> resolved, required String host}) {
    final seen = <String>{};
    final merged = <String>[];
    for (final address in [...builtIn, ...resolved]) {
      // 域名兜底项统一在最后单独加，这里先跳过，避免它被提前插进 IP 中间。
      if (address == host) continue;
      if (seen.add(address)) merged.add(address);
    }
    merged.add(host);
    return merged;
  }

  List<String>? _readCachedDoh(String host) => _DohResolver(
    preset: dohPreset,
    customUrl: dohCustomUrl,
    bootstrapIps: dohBootstrapIps,
    timeout: _timeout,
  ).readCached(host);

  /// 用 DoH 解析 [host]，失败返回空表（调用方会退回内置地址或系统解析）。
  ///
  /// 单独抽出来是因为 `call` 里有两处要用，而且失败必须**静默兜底** —— DoH 不可用
  /// 不该让整个请求失败，退回原来的路径即可。
  Future<List<String>> _resolveWithDoh(String host) async {
    try {
      return await _DohResolver(
        preset: dohPreset,
        customUrl: dohCustomUrl,
        bootstrapIps: dohBootstrapIps,
        timeout: _timeout,
      ).resolve(host);
    } catch (_) {
      return const [];
    }
  }

  Future<ConnectionTask<Socket>> _connect(
    Uri uri,
    List<String> addresses,
    int port, {
    List<String> pinnedCustom = const <String>[],
  }) async {
    // 候选全挂时抛 [NetworkUnreachableException] 而不是最后那个 SocketException：
    // 界面据此说清「这个站点的节点全不通」并直接给出改代理的入口（见 app_error.dart）。
    // 其它异常（比如握手期崩了）原样上抛，别拿「网络不通」遮住真正的 bug。
    return NetworkUnreachableException.guard(
      uri.host,
      addresses.length,
      () => _connectCandidates(uri, addresses, port, pinnedCustom: pinnedCustom).timeout(_connectBudget),
    );
  }

  /// 对核心 Hanime 域名按需拉取 ECHConfigList；原生库不可用或未开启 ECH 时返回 null。
  Future<Uint8List?> _resolveEchConfig(String host) async {
    if (!useEch || !NativeEchBridge.isAvailable || !EchHosts.isCoreDomain(host)) {
      return null;
    }
    return EchDoh.fetchConfigList(
      host,
      dohPreset: dohPreset,
      dohCustomUrl: dohCustomUrl,
      dohBootstrapIps: dohBootstrapIps,
      timeout: AddressRanker.probeTimeout,
    );
  }

  /// 用原生 Rust TLS 1.3 ECH 库完成握手并返回本地明文透传 Socket。
  ///
  /// 遇到服务端 `ECH_REJECTED` 且下发了 `retry_configs` 时，写回缓存并原地重试一次；
  /// 仅当服务端明确拒绝 ECH 时才允许同 IP 回退普通 TLS，底层连接超时或失败则跳过该坏 IP。
  Future<({Socket? socket, bool shouldFallbackPlainTls})> _connectWithEch({
    required String host,
    required String address,
    required int port,
    required Uint8List echConfig,
    required bool allowBadCertificate,
  }) async {
    var currentConfig = echConfig;
    var rejected = false;
    for (var attempt = 0; attempt < 2; attempt++) {
      final result = await NativeEchBridge.connect(
        host: host,
        ip: address,
        port: port,
        echConfig: currentConfig,
        timeout: AddressRanker.probeTimeout,
        allowBadCert: allowBadCertificate,
      );
      if (result.status == EchConnectStatus.ok && result.localPort > 0) {
        final socket = await Socket.connect(
          InternetAddress.loopbackIPv4,
          result.localPort,
          timeout: const Duration(seconds: 3),
        );
        return (socket: socket, shouldFallbackPlainTls: false);
      }
      if (result.status == EchConnectStatus.echRejected) {
        rejected = true;
        if (attempt == 0) {
          final retry = result.retryConfig;
          if (retry != null && EchDoh.isValidEchConfigList(retry)) {
            EchDoh.putRetryConfig(host, retry);
            currentConfig = retry;
            continue;
          }
          final refreshed = await EchDoh.fetchConfigList(
            host,
            dohPreset: dohPreset,
            dohCustomUrl: dohCustomUrl,
            dohBootstrapIps: dohBootstrapIps,
            timeout: AddressRanker.probeTimeout,
            bypassCache: true,
          );
          if (refreshed != null) {
            currentConfig = refreshed;
            continue;
          }
        }
      }
      return (socket: null, shouldFallbackPlainTls: rejected);
    }
    return (socket: null, shouldFallbackPlainTls: rejected);
  }

  /// Happy Eyeballs 错峰并发间隔：首选 IP 在此时间内未连上时，并行尝试下一候选，
  /// 避免单个黑洞 IP 连续烧光 4 秒超时并触发 12 秒总预算中断。
  static const _staggerDelay = Duration(milliseconds: 350);
  static const _maxConcurrentAttempts = 3;

  Future<ConnectionTask<Socket>> _connectSingleCandidate({
    required Uri uri,
    required String address,
    required int port,
    required Uint8List? echConfig,
    required bool allowBadCertificate,
    required AddressRanker ranker,
  }) async {
    Socket? plain;
    final stopwatch = Stopwatch()..start();
    try {
      if (address == uri.host) {
        final task = await _startConnect(uri.host, port);
        try {
          final socket = await task.socket.timeout(_hostFallbackTimeout);
          return ConnectionTask.fromSocket(Future.value(socket), socket.destroy);
        } catch (_) {
          task.cancel();
          rethrow;
        }
      }
      if (echConfig != null && InternetAddress.tryParse(address) != null) {
        final ech = await _connectWithEch(
          host: uri.host,
          address: address,
          port: port,
          echConfig: echConfig,
          allowBadCertificate: allowBadCertificate,
        );
        if (ech.socket != null) {
          ranker.recordSuccess(uri.host, address, stopwatch.elapsed);
          return ConnectionTask.fromSocket(
            Future.value(ech.socket!),
            ech.socket!.destroy,
          );
        }
        if (!ech.shouldFallbackPlainTls) {
          ranker.recordFailure(uri.host, address);
          throw SocketException(
            'ECH connection failed for ${uri.host} via $address',
            address: InternetAddress.tryParse(address),
            port: port,
          );
        }
      }
      // 逐个候选探测用短超时：候选里只要有一个黑洞地址，长超时就会让整次请求
      // 卡满设置里的秒数（默认 10s）才轮到下一个——实测内置列表里就踩过这种坑。
      plain = await Socket.connect(
        address,
        port,
        timeout: AddressRanker.probeTimeout,
      );
      // 握手也要限时：TCP 连上不代表能服务该站点，而且有的节点握手会卡很久
      // （实测 21 秒）。不设限的话这一次连接就把整条请求拖死，TimeoutException
      // 会走下面的 catch 把该地址记成失败、继续试下一个。
      final secure = await SecureSocket.secure(
        plain,
        host: uri.host,
        onBadCertificate: allowBadCertificate ? (_) => true : null,
      ).timeout(AddressRanker.probeTimeout);
      // 真实耗时比后台探测更贴近当前时刻，直接喂回去当这次的最优证据。
      ranker.recordSuccess(uri.host, address, stopwatch.elapsed);
      return ConnectionTask.fromSocket(Future.value(secure), secure.destroy);
    } catch (_) {
      plain?.destroy();
      if (address != uri.host) {
        // 把坏地址沉底，同一个节点就不必在每次请求里重新烧一遍超时。
        ranker.recordFailure(uri.host, address);
      }
      rethrow;
    }
  }

  Future<ConnectionTask<Socket>> _connectCandidates(
    Uri uri,
    List<String> addresses,
    int port, {
    List<String> pinnedCustom = const <String>[],
  }) async {
    final allowBadCertificate =
        (useBuiltInHosts || pinnedCustom.isNotEmpty) && hanimeHosts.contains(uri.host);
    final ranker = AddressRanker.instance;
    final echConfig = await _resolveEchConfig(uri.host);
    // 用户自定义直连 IP 始终排在最前；其余候选按延迟探测排序。
    final ordered = <String>[
      ...pinnedCustom,
      for (final address in ranker.order(uri.host, addresses))
        if (!pinnedCustom.contains(address)) address,
    ];
    if (ordered.isEmpty) {
      throw SocketException('No candidate addresses for ${uri.host}');
    }

    final completer = Completer<ConnectionTask<Socket>>();
    var nextIndex = 0;
    var active = 0;
    Timer? staggerTimer;
    Object? lastError;
    StackTrace? lastStackTrace;

    void launchNext() {
      staggerTimer?.cancel();
      staggerTimer = null;
      if (completer.isCompleted) return;
      if (nextIndex >= ordered.length) {
        if (active == 0) {
          completer.completeError(
            lastError ?? SocketException('All candidates failed for ${uri.host}'),
            lastStackTrace ?? StackTrace.current,
          );
        }
        return;
      }
      final address = ordered[nextIndex++];
      active++;
      if (nextIndex < ordered.length && active < _maxConcurrentAttempts) {
        staggerTimer = Timer(_staggerDelay, launchNext);
      }
      unawaited(
        _connectSingleCandidate(
          uri: uri,
          address: address,
          port: port,
          echConfig: echConfig,
          allowBadCertificate: allowBadCertificate,
          ranker: ranker,
        ).then<void>(
          (task) {
            active--;
            if (!completer.isCompleted) {
              staggerTimer?.cancel();
              staggerTimer = null;
              completer.complete(task);
            } else {
              // 竞速已结束，销毁晚到或多余的并发连接，避免 Socket 泄漏。
              task.cancel();
              unawaited(
                task.socket.then(
                  (socket) => socket.destroy(),
                  onError: (Object _, StackTrace _) {},
                ),
              );
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            active--;
            lastError = error;
            lastStackTrace = stackTrace;
            if (completer.isCompleted) return;
            if (nextIndex < ordered.length && active < _maxConcurrentAttempts) {
              launchNext();
            } else if (active == 0 && nextIndex >= ordered.length) {
              staggerTimer?.cancel();
              staggerTimer = null;
              completer.completeError(lastError!, lastStackTrace!);
            }
          },
        ),
      );
    }

    launchNext();
    return completer.future;
  }

  Future<ConnectionTask<Socket>> _startConnect(String host, int port) => SecureSocket.startConnect(host, port);

  /// 单独测一个 DoH 端点能不能真的解析出地址。
  ///
  /// 设置里那一栏原来只能「配了就祈祷」：选错端点（比如在 DNS 被污染的网络里选了
  /// 需要 bootstrap 的 Cloudflare）只能等到真正断网时才发现。这里给一个显式入口 ——
  /// 用当前填的 preset／自定义地址／bootstrap IP 真发一次查询，把耗时和地址数返回。
  ///
  /// 探测域名用 `example.com`：它必然有 A 记录，而且不会命中 `resolve` 里按真实站点
  /// 写下的那批缓存。
  static Future<DohProbeResult> probeDohEndpoint({
    required String preset,
    required String customUrl,
    required String bootstrapIps,
    required Duration timeout,
    String host = 'example.com',
  }) async {
    final resolver = _DohResolver(preset: preset, customUrl: customUrl, bootstrapIps: bootstrapIps, timeout: timeout);
    if (resolver._endpoint == null) {
      return DohProbeResult(host: host, addresses: const [], milliseconds: 0, error: 'invalid-endpoint');
    }
    final watch = Stopwatch()..start();
    try {
      final addresses = await resolver.resolve(host).timeout(timeout);
      return DohProbeResult(host: host, addresses: addresses, milliseconds: watch.elapsedMilliseconds);
    } catch (error) {
      return DohProbeResult(host: host, addresses: const [], milliseconds: watch.elapsedMilliseconds, error: error.toString());
    }
  }
}

/// [WindowsConnectionFactory.probeDohEndpoint] 的结果。
class DohProbeResult {
  const DohProbeResult({required this.host, required this.addresses, required this.milliseconds, this.error});

  final String host;
  final List<String> addresses;
  final int milliseconds;

  /// 非 null 表示这次解析失败（端点不可达／被污染／超时）。
  final String? error;

  bool get ok => error == null && addresses.isNotEmpty;
}

class _DohResolver {
  static final _cache = <String, _CachedAddresses>{};
  static final _inFlight = <String, Future<List<String>>>{};
  static final _clients = <String, HttpClient>{};

  const _DohResolver({
    required this.preset,
    required this.customUrl,
    required this.bootstrapIps,
    required this.timeout,
  });

  final String preset;
  final String customUrl;
  final String bootstrapIps;
  final Duration timeout;

  List<String>? readCached(String host) {
    final endpoint = _endpoint;
    if (endpoint == null) return null;
    final key = '$endpoint:$host';
    final cached = _cache[key];
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      return cached.addresses;
    }
    return null;
  }

  Future<List<String>> resolve(String host) async {
    final endpoint = _endpoint;
    if (endpoint == null) return const [];
    final key = '$endpoint:$host';
    final cached = _cache[key];
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      return cached.addresses;
    }
    // Single-flight 并发去重：同一域名同时发起多次 DoH 查询时复用同一个在途请求。
    final inflight = _inFlight[key];
    if (inflight != null) return inflight;
    final future = () async {
      final answers = await Future.wait([
        _query(endpoint, host, 'A'),
        _query(endpoint, host, 'AAAA'),
      ]);
      final addresses = answers
          .expand((answer) => answer)
          .toSet()
          .toList(growable: false);
      if (addresses.isNotEmpty) {
        _cache[key] = _CachedAddresses(
          addresses,
          DateTime.now().add(const Duration(minutes: 5)),
        );
      }
      return addresses;
    }();
    _inFlight[key] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlight[key], future)) _inFlight.remove(key);
    }
  }

  Uri? get _endpoint => switch (preset) {
        'alidns' => Uri.parse('https://dns.alidns.com/dns-query'),
        'dnspod' => Uri.parse('https://doh.pub/dns-query'),
        'cloudflare' => Uri.parse('https://cloudflare-dns.com/dns-query'),
        'cf-gateway' => Uri.parse(EchDoh.cfGatewayUrl),
        'custom' => Uri.tryParse(customUrl.trim()),
        _ => null,
      };

  /// 按端点与引导 IP 复用 Keep-Alive 长连接，避免每次 DNS 查询都重新做完整 TLS 握手。
  HttpClient _sharedClient(Uri endpoint, List<String> bootstrap) {
    final poolKey = '${endpoint.origin}|${bootstrap.join(",")}';
    final existing = _clients[poolKey];
    if (existing != null) {
      existing.connectionTimeout = timeout;
      return existing;
    }
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..idleTimeout = const Duration(seconds: 60)
      ..maxConnectionsPerHost = 4;
    client.connectionFactory = (uri, proxyHost, proxyPort) async {
      if (proxyHost != null) {
        return Socket.startConnect(proxyHost, proxyPort ?? uri.port);
      }
      if (bootstrap.isEmpty || uri.host != endpoint.host) {
        return uri.scheme == 'https'
            ? SecureSocket.startConnect(uri.host, uri.port)
            : Socket.startConnect(uri.host, uri.port);
      }
      Object? lastError;
      for (final ip in bootstrap) {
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
      throw lastError ?? const SocketException('DoH bootstrap unavailable');
    };
    if (_clients.length >= 6) {
      final evicted = _clients.remove(_clients.keys.first);
      evicted?.close(force: false);
    }
    _clients[poolKey] = client;
    return client;
  }

  Future<List<String>> _query(Uri endpoint, String host, String type) async {
    final client = _sharedClient(endpoint, _bootstrapIps);
    final request = await client
        .getUrl(endpoint.replace(queryParameters: {'name': host, 'type': type}))
        .timeout(timeout);
    request.headers.set(HttpHeaders.acceptHeader, 'application/dns-json');
    final response = await request.close().timeout(timeout);
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>().catchError((Object _) {});
      return const [];
    }
    final json = jsonDecode(await utf8.decoder.bind(response).join());
    if (json is! Map) return const [];
    return (json['Answer'] as List? ?? const [])
        .whereType<Map>()
        .map((answer) => answer['data'])
        .whereType<String>()
        .where((address) => InternetAddress.tryParse(address) != null)
        .toList(growable: false);
  }

  List<String> get _bootstrapIps {
    final values = bootstrapIps.split(RegExp(r'[,;\s]+')).where((value) => InternetAddress.tryParse(value) != null).toList();
    if (values.isNotEmpty) return values;
    return switch (preset) {
      'alidns' => const ['223.5.5.5', '223.6.6.6'],
      'dnspod' => const ['1.12.12.12', '120.53.53.53'],
      'cloudflare' => const ['1.1.1.1', '1.0.0.1'],
      'cf-gateway' => EchDoh.cfGatewayBootstrap,
      _ => const [],
    };
  }
}

class _CachedAddresses {
  const _CachedAddresses(this.addresses, this.expiresAt);

  final List<String> addresses;
  final DateTime expiresAt;
}
