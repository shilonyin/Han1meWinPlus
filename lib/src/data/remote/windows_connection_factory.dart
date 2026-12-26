import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../local/feed_cache_store.dart';
import 'address_ranker.dart';
import 'ech_service.dart';
import 'network_exceptions.dart';

class WindowsConnectionFactory {
  static const hanimeHosts = {'hanime1.me', 'hanime1.com', 'hanimeone.me'};

  /// Cloudflare 跨段优选边缘地址（均已验证支持 Hanime SNI 与 TLS 1.3 ECH）。
  ///
  /// 覆盖 `188.114.96–99`、`104.16–26`、`172.64/67`、`162.159.135–136` 多段 anycast，
  /// 当地区运营商临时劣化某一子网时可毫秒切换到同站其它健康边缘节点。
  static const builtInAddresses = [
    '188.114.96.1',
    '188.114.97.1',
    '188.114.98.1',
    '188.114.99.1',
    '104.16.0.1',
    '104.17.0.1',
    '104.18.0.1',
    '104.19.0.1',
    '104.21.0.1',
    '104.26.8.104',
    '172.64.229.154',
    '172.67.74.156',
    '162.159.135.42',
    '162.159.136.42',
    '104.16.132.229',
    '104.16.133.229',
    '2606:4700:3035::ac43:bb8d',
    '2606:4700:3030::6815:746',
    '2606:4700:3030::6815:714',
  ];

  /// 图片 CDN（CDN77）的优选节点。实测同一张缩略图：`89.187.187.14` 握手与下载稳定
  /// 更快，同网段备用节点（`.12/.15/.18/.10/.19`）在某节点受地区抖动影响时兜底；
  /// 全部连不上时仍会回退到系统解析（`_connect` 里把域名接在最后）。
  static const imageCdnAddresses = [
    '89.187.187.14',
    '89.187.187.12',
    '89.187.187.15',
    '89.187.187.18',
    '89.187.187.10',
    '89.187.187.19',
  ];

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

  /// 返回 [host] 按「自定义直连 IP → `AddressRanker` 优选顺序」排好序的字面 IP 列表。
  static List<String> orderedCandidateIpsFor({
    required String host,
    required bool useBuiltInHosts,
    required String customHosts,
    List<String> extraIps = const <String>[],
  }) {
    final custom = hanimeHosts.contains(host)
        ? validCustomHosts(customHosts)
        : const <String>[];
    final builtIn = useBuiltInHosts
        ? (builtInHosts[host] ?? const <String>[])
        : const <String>[];
    final seen = <String>{};
    final pool = <String>[];
    for (final ip in [...custom, ...builtIn, ...extraIps]) {
      if (InternetAddress.tryParse(ip) != null && seen.add(ip)) {
        pool.add(ip);
      }
    }
    if (pool.isEmpty) return const <String>[];
    final ranked = AddressRanker.instance.order(host, pool);
    return <String>[
      ...custom,
      for (final ip in ranked)
        if (!custom.contains(ip) && InternetAddress.tryParse(ip) != null) ip,
    ];
  }

  /// 构造基于原生 Rust TLS 1.3 ECH 的真实节点测速器，避免明文 SNI 探测被地区网络干扰重置。
  static Future<AddressProbe> Function(
    String host,
    String address,
    int port,
    bool allowBadCertificate,
  ) createEchProber({
    required String dohPreset,
    required String dohCustomUrl,
    required String dohBootstrapIps,
    Uint8List? preloadedConfig,
  }) {
    Uint8List? cachedConfig = preloadedConfig;
    Future<Uint8List?>? loadingConfig;
    Future<Uint8List?> ensureConfig(String host) {
      if (cachedConfig != null) return Future<Uint8List?>.value(cachedConfig);
      return loadingConfig ??= EchDoh.fetchConfigList(
        host,
        dohPreset: dohPreset,
        dohCustomUrl: dohCustomUrl,
        dohBootstrapIps: dohBootstrapIps,
        timeout: AddressRanker.probeTimeout,
      ).then((cfg) {
        cachedConfig = cfg;
        return cfg;
      });
    }

    return (
      String host,
      String address,
      int port,
      bool allowBadCertificate,
    ) async {
      final config = await ensureConfig(host);
      if (config == null) {
        return AddressProbe(address: address, ok: false, note: 'ech-config-missing');
      }
      final res = await NativeEchBridge.probeIp(
        host: host,
        ip: address,
        port: port,
        echConfig: config,
        timeout: AddressRanker.probeTimeout,
        allowBadCert: allowBadCertificate,
      );
      if (res.ok && res.milliseconds != null) {
        return AddressProbe(
          address: address,
          ok: true,
          milliseconds: res.milliseconds,
          note: 'ech',
        );
      }
      return AddressProbe(
        address: address,
        ok: false,
        note: res.echRejected ? 'ech-rejected' : res.error,
      );
    };
  }

  /// 在后台用真 TLS 1.3 ECH 并发探测核心站点候选节点并更新优选表。
  static Future<void> warmUpEchCoreDomains({
    required String dohPreset,
    required String dohCustomUrl,
    required String dohBootstrapIps,
    String targetHost = 'hanime1.me',
    String customHosts = '',
    bool useBuiltInHosts = true,
    bool forceRefresh = false,
  }) async {
    if (!NativeEchBridge.supportsProbe) {
      return;
    }
    final host = EchHosts.isCoreDomain(targetHost) ? targetHost : 'hanime1.me';
    final candidates = orderedCandidateIpsFor(
      host: host,
      useBuiltInHosts: useBuiltInHosts,
      customHosts: customHosts,
    );
    if (candidates.isEmpty) return;
    final config = await EchDoh.fetchConfigList(
      host,
      dohPreset: dohPreset,
      dohCustomUrl: dohCustomUrl,
      dohBootstrapIps: dohBootstrapIps,
      timeout: AddressRanker.probeTimeout,
    );
    if (config == null) return;
    final prober = createEchProber(
      dohPreset: dohPreset,
      dohCustomUrl: dohCustomUrl,
      dohBootstrapIps: dohBootstrapIps,
      preloadedConfig: config,
    );
    if (forceRefresh) {
      await AddressRanker.instance.probe(
        host,
        candidates,
        allowBadCertificate: true,
        customProber: prober,
      );
      return;
    }
    await AddressRanker.instance.warmUp(
      <String, List<String>>{host: candidates},
      allowBadCertificate: (_) => true,
      customProber: prober,
    );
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
      // 后台预热探测：非核心域走普通握手测速，开启 ECH 且原生库支持 v3 时核心域改走真 ECH 测速，
      // 彻底避免明文 SNI 探测在受限地区触发 3 秒 TCP 重传或误把健康边缘节点标黑。
      if (useBuiltInHosts) {
        final useEchProbe = useEch && NativeEchBridge.isAvailable;
        final warmTargets = useEchProbe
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
        if (useEchProbe &&
            EchHosts.isCoreDomain(uri.host) &&
            NativeEchBridge.supportsProbe) {
          unawaited(
            warmUpEchCoreDomains(
              dohPreset: dohPreset,
              dohCustomUrl: dohCustomUrl,
              dohBootstrapIps: dohBootstrapIps,
              targetHost: uri.host,
              customHosts: customHosts,
              useBuiltInHosts: useBuiltInHosts,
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
      () => _connectCandidates(
        uri,
        addresses,
        port,
        pinnedCustom: pinnedCustom,
        budget: _connectBudget,
      ),
    );
  }

  /// 清空 DoH 内存解析缓存与底层连接池（切换网络/代理/DoH 设置时调用）。
  static void invalidateDohCache() {
    _DohResolver.invalidateAll();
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
  static const _staggerDelay = Duration(milliseconds: 150);
  static const _maxConcurrentAttempts = 4;
  static const _dualLaunchThresholdMs = 350;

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
    Duration budget = _connectBudget,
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
    Timer? budgetTimer;
    Object? lastError;
    StackTrace? lastStackTrace;

    void stopTimers() {
      staggerTimer?.cancel();
      staggerTimer = null;
      budgetTimer?.cancel();
      budgetTimer = null;
    }

    budgetTimer = Timer(budget, () {
      if (completer.isCompleted) return;
      stopTimers();
      completer.completeError(
        TimeoutException('Connection timed out for ${uri.host}', budget),
      );
    });

    void launchNext() {
      staggerTimer?.cancel();
      staggerTimer = null;
      if (completer.isCompleted) return;
      if (nextIndex >= ordered.length) {
        if (active == 0) {
          stopTimers();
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
              stopTimers();
              completer.complete(task);
            } else {
              // 竞速已结束（含预算超时），销毁晚到或多余的并发连接，避免 Socket 与中继泄漏。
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
              stopTimers();
              completer.completeError(lastError!, lastStackTrace!);
            }
          },
        ),
      );
    }

    // 尚无优质低延迟缓存（> 350ms 或冷启动）时首轮直接双路并起，免去 150ms 等待。
    final bestKnownMs = ranker.bestLatencyFor(uri.host);
    final dualStart =
        ordered.length > 1 &&
        pinnedCustom.length != 1 &&
        (bestKnownMs == null || bestKnownMs > _dualLaunchThresholdMs);
    launchNext();
    if (dualStart && !completer.isCompleted && nextIndex < ordered.length) {
      launchNext();
    }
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
      final addresses = await resolver.resolveSingleEndpoint(host).timeout(timeout);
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
  static const _diskCachePrefix = 'doh_addr_v1:';
  static const _memTtl = Duration(minutes: 10);
  static const _diskFreshTtl = Duration(minutes: 30);
  static const _diskStaleTtl = Duration(hours: 24);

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

  static void invalidateAll() {
    _cache.clear();
    for (final client in _clients.values) {
      client.close(force: true);
    }
    _clients.clear();
  }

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

  /// 仅向当前配置的单个 DoH 端点发起探测（用于设置页验证端点本身是否可用）。
  Future<List<String>> resolveSingleEndpoint(String host) async {
    final endpoint = _endpoint;
    if (endpoint == null) return const [];
    final answers = await Future.wait([
      _query(endpoint, _bootstrapIps, host, 'A'),
      _query(endpoint, _bootstrapIps, host, 'AAAA'),
    ]);
    return answers.expand((answer) => answer).toSet().toList(growable: false);
  }

  /// 多端点竞速 + SWR 磁盘缓存解析 [host]，避免单个 DoH 端点在受限地区超时卡死。
  Future<List<String>> resolve(String host) async {
    final endpoints = _candidateEndpoints();
    if (endpoints.isEmpty) return const [];
    final primaryKey = '${endpoints.first.uri}:$host';
    final cached = _cache[primaryKey];
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      return cached.addresses;
    }
    final inflight = _inFlight[primaryKey];
    if (inflight != null) return inflight;

    final future = () async {
      final diskHit = await _readDiskCache(host);
      if (diskHit != null) {
        _cache[primaryKey] = _CachedAddresses(
          diskHit.addresses,
          DateTime.now().add(_memTtl),
        );
        if (diskHit.stale) {
          // 命中 24h 内旧缓存时先即时返回，后台静默多端点刷新。
          unawaited(
            _raceEndpoints(endpoints, host).then((fresh) {
              if (fresh.isNotEmpty) {
                _cache[primaryKey] = _CachedAddresses(
                  fresh,
                  DateTime.now().add(_memTtl),
                );
                _writeDiskCache(host, fresh);
              }
            }).catchError((Object _) {}),
          );
        }
        return diskHit.addresses;
      }

      final addresses = await _raceEndpoints(endpoints, host);
      if (addresses.isNotEmpty) {
        _cache[primaryKey] = _CachedAddresses(
          addresses,
          DateTime.now().add(_memTtl),
        );
        _writeDiskCache(host, addresses);
      }
      return addresses;
    }();
    _inFlight[primaryKey] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlight[primaryKey], future)) _inFlight.remove(primaryKey);
    }
  }

  Future<({List<String> addresses, bool stale})?> _readDiskCache(String host) async {
    try {
      final decoded = await FeedCacheStore.instance.read('$_diskCachePrefix$host');
      if (decoded == null) return null;
      final savedAtMs = (decoded['at'] as num?)?.toInt() ?? 0;
      if (savedAtMs <= 0) return null;
      final age = DateTime.now().difference(
        DateTime.fromMillisecondsSinceEpoch(savedAtMs),
      );
      if (age > _diskStaleTtl) return null;
      final rawList = decoded['ips'];
      if (rawList is! List) return null;
      final ips = rawList
          .whereType<String>()
          .where((ip) => InternetAddress.tryParse(ip) != null)
          .toList(growable: false);
      if (ips.isEmpty) return null;
      return (addresses: ips, stale: age > _diskFreshTtl);
    } catch (_) {
      return null;
    }
  }

  void _writeDiskCache(String host, List<String> addresses) {
    unawaited(
      FeedCacheStore.instance
          .write('$_diskCachePrefix$host', {
            'at': DateTime.now().millisecondsSinceEpoch,
            'ips': addresses,
          })
          .catchError((Object _) {}),
    );
  }

  /// 并发向当前预设及兜底 DoH 端点查询，首个返回非空合法 IP 列表的端点立即胜出。
  Future<List<String>> _raceEndpoints(
    List<({Uri uri, List<String> bootstrapIps})> endpoints,
    String host,
  ) {
    final completer = Completer<List<String>>();
    var remaining = endpoints.length;

    void doneOne(List<String> result) {
      remaining--;
      if (!completer.isCompleted && result.isNotEmpty) {
        completer.complete(result);
        return;
      }
      if (!completer.isCompleted && remaining == 0) {
        completer.complete(const <String>[]);
      }
    }

    for (final ep in endpoints) {
      unawaited(
        Future.wait([
          _query(ep.uri, ep.bootstrapIps, host, 'A').catchError((Object _) => const <String>[]),
          _query(ep.uri, ep.bootstrapIps, host, 'AAAA').catchError((Object _) => const <String>[]),
        ]).then<void>(
          (answers) => doneOne(
            answers.expand((item) => item).toSet().toList(growable: false),
          ),
          onError: (Object _, StackTrace _) => doneOne(const <String>[]),
        ),
      );
    }
    return completer.future;
  }

  List<({Uri uri, List<String> bootstrapIps})> _candidateEndpoints() {
    final list = <({Uri uri, List<String> bootstrapIps})>[];
    void add(Uri? uri, List<String> ips) {
      if (uri == null || !uri.hasScheme || uri.host.isEmpty) return;
      if (list.any((item) => item.uri == uri)) return;
      list.add((uri: uri, bootstrapIps: ips));
    }

    add(_endpoint, _bootstrapIps);
    // 地区容灾兜底端点：彼此保持独立引导 IP，不混用用户自定义的其它端点 IP。
    // 阿里云与 DNSPod 的 application/dns-json 接口路径为 `/resolve`（`/dns-query` 仅收 RFC 8484 二进制）。
    add(Uri.parse('https://dns.alidns.com/resolve'), const ['223.5.5.5', '223.6.6.6']);
    add(Uri.parse('https://doh.pub/resolve'), const ['1.12.12.12', '120.53.53.53']);
    add(Uri.parse(EchDoh.cfGatewayUrl), EchDoh.cfGatewayBootstrap);
    return list;
  }

  Uri? get _endpoint => switch (preset) {
        'alidns' => Uri.parse('https://dns.alidns.com/resolve'),
        'dnspod' => Uri.parse('https://doh.pub/resolve'),
        'cloudflare' => Uri.parse('https://cloudflare-dns.com/dns-query'),
        'cf-gateway' => Uri.parse(EchDoh.cfGatewayUrl),
        'custom' => Uri.tryParse(customUrl.trim()),
        _ => null,
      };

  /// 按端点与引导 IP 复用 Keep-Alive 长连接，并对多组引导 IP 做 120ms 错峰并发 TLS 竞速。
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
      final secure = await EchDoh.raceBootstrapTls(
        ips: bootstrap,
        host: uri.host,
        port: uri.port,
        timeout: timeout,
      );
      return ConnectionTask.fromSocket(Future.value(secure), secure.destroy);
    };
    if (_clients.length >= 8) {
      final evicted = _clients.remove(_clients.keys.first);
      evicted?.close(force: false);
    }
    _clients[poolKey] = client;
    return client;
  }

  Future<List<String>> _query(
    Uri endpoint,
    List<String> bootstrap,
    String host,
    String type,
  ) async {
    final client = _sharedClient(endpoint, bootstrap);
    final request = await client
        .getUrl(endpoint.replace(queryParameters: {'name': host, 'type': type}))
        .timeout(timeout);
    request.headers.set(HttpHeaders.acceptHeader, 'application/dns-json');
    final response = await request.close().timeout(timeout);
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>().catchError((Object _) {});
      return const [];
    }
    final body = await utf8.decoder.bind(response).join().timeout(timeout);
    final json = jsonDecode(body);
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
