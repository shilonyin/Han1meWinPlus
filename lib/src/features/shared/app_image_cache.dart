import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:file/file.dart' as pf;
import 'package:file/local.dart' show LocalFileSystem;
import 'package:flutter/widgets.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart' show IOClient;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../../core/app_logger.dart';
import '../../core/debounced_cache_info_repository.dart';
import '../../core/developer_mode.dart';
import '../../core/face/face_crop.dart';
import '../../core/face/face_focus_service.dart';
import '../../core/platform_paths.dart';
import '../../data/remote/cdn_host_rewriter.dart';
import '../../data/remote/windows_http_overrides.dart';

/// 图片缓存索引文件的路径（`<应用数据目录>/han1me_images.json`）。
///
/// 必须显式给：`flutter_cache_manager` 内部用 `getApplicationSupportDirectory()` 决定索引位置，而那条路径在 Windows 上由 exe 的 VERSIONINFO（`CompanyName\ProductName`）拼出来，指向 `%APPDATA%\Han1meWinPlus\Han1meWinPlus\` —— 与应用真正在用的 `%APPDATA%\han1me_win_plus\` 是两个目录。
/// 后果实测过：索引写进了那个历史目录，而图片本体在 `%TEMP%`，两边对不上账，清缓存清不干净、索引还时不时写失败（`PathAccessException: 拒绝访问`）。
/// 详见 platform_paths.dart 的说明。
///
/// 惰性求值：`APPDATA` 要等进程起来才读得到，所以先给个 null，首次用到时再算。
String? _imageCacheIndexPath;

/// 封面图的磁盘缓存。
///
/// 图片站点（CDN77）的单张响应实测在 0.3–5s 之间抖（服务端回源慢），偶尔还会握手失败，
/// 客户端能做的就是别重复下载：`CacheManager` 默认只留 200 个对象，首页翻两屏就被挤掉。
/// 这里放宽到 2000 个（单张缩略图只有 20–50KB）、保留 30 天。

/// 漫画 CDN 的图片请求必须走系统代理：实测 storage1/img.picacomic.com 直连 20s 超时，走 PROXY 127.0.0.1:7890 才 200（301 后到 img 域）。
/// 项目全局 HttpOverrides 跟随用户设置（可能是 direct），不能改全局，只给封面缓存的 FileService 换一个按域名分流的 client。
class _ProxyAwareClient extends http.BaseClient {
  _ProxyAwareClient({
    http.Client Function()? directClientFactory,
    http.Client Function(String rule)? proxyClientFactory,
    Future<String> Function()? systemProxyResolver,
    Duration requestTimeout = _defaultRequestTimeout,
    DateTime Function()? clock,
  }) : _directClientFactory = directClientFactory ?? _defaultDirectClient,
       _proxyClientFactory = proxyClientFactory ?? _defaultProxyClient,
       _systemProxyResolver =
           systemProxyResolver ?? WindowsHttpOverrides.systemProxy,
       _requestTimeout = requestTimeout,
       _clock = clock ?? DateTime.now;

  static const _maxConnectionsPerHost = 10;
  static const _idleTimeout = Duration(seconds: 45);
  static const _connectTimeout = Duration(seconds: 10);
  static const _defaultRequestTimeout = Duration(seconds: 15);
  static const _fallbackRequestTimeout = Duration(seconds: 10);
  static const _directFallbackThreshold = 2;
  static const _directFallbackTtl = Duration(minutes: 3);

  static http.Client _defaultDirectClient() => _GracefulIOClient(
    HttpClient()
      ..maxConnectionsPerHost = _maxConnectionsPerHost
      ..idleTimeout = _idleTimeout
      ..connectionTimeout = _connectTimeout,
  );

  static http.Client _defaultProxyClient(String rule) => _GracefulIOClient(
    HttpClient()
      ..maxConnectionsPerHost = _maxConnectionsPerHost
      ..idleTimeout = _idleTimeout
      ..connectionTimeout = _connectTimeout
      ..findProxy = (_) => rule,
  );

  final http.Client Function() _directClientFactory;
  final http.Client Function(String rule) _proxyClientFactory;
  final Future<String> Function() _systemProxyResolver;
  final Duration _requestTimeout;
  final DateTime Function() _clock;
  http.Client? _direct;
  HttpOverrides? _directOverrides;
  http.Client? _proxy;
  String? _proxyClientRule;
  String? _cachedSystemProxyRule;
  DateTime? _proxyRuleFetchedAt;
  Future<String>? _pendingProxyRule;
  final Map<String, int> _directFailures = <String, int>{};
  final Map<String, DateTime> _directFallbackUntil = <String, DateTime>{};

  static const _proxyRuleTtl = Duration(seconds: 10);
  static const _goneCacheTtl = Duration(minutes: 10);
  static const _goneCacheLimit = 256;

  static const _proxyHosts = [
    'picacomic.com',
    'mangafunb.fun',
    'copy2000.online',
    'copy-manga.com',
    'mangadex.org',
  ];

  /// 跟随全局 [HttpOverrides.current] 变化按需重建直连 client，避免首帧锁死未配置时的裸 HttpClient。
  http.Client _directClient() {
    final current = HttpOverrides.current;
    if (_direct != null && identical(_directOverrides, current)) {
      return _direct!;
    }
    _direct?.close();
    if (_directOverrides != null && !identical(_directOverrides, current)) {
      _directFailures.clear();
      _directFallbackUntil.clear();
    }
    _directOverrides = current;
    return _direct = _directClientFactory();
  }

  bool get _isGlobalProxyActive {
    final current = HttpOverrides.current;
    return current is WindowsHttpOverrides && current.proxy != 'DIRECT';
  }

  /// 连续直连超时或握手失败时关闭旧直连连接池，下一次请求重建干净 socket 池。
  void _resetDirectClient() {
    _direct?.close();
    _direct = null;
    _directOverrides = null;
  }

  /// 带 10 秒 TTL 与并发去重的代理规则查询：优先遵循全局非直连配置，否则回退读取系统代理。
  Future<String> _resolveProxyRule() async {
    final currentOverrides = HttpOverrides.current;
    if (currentOverrides is WindowsHttpOverrides &&
        currentOverrides.proxy != 'DIRECT') {
      return currentOverrides.proxy;
    }
    final now = _clock();
    if (_cachedSystemProxyRule != null &&
        _proxyRuleFetchedAt != null &&
        now.difference(_proxyRuleFetchedAt!) < _proxyRuleTtl) {
      return _cachedSystemProxyRule!;
    }
    final pending = _pendingProxyRule ??= _systemProxyResolver();
    late final String rule;
    try {
      rule = await pending;
    } finally {
      if (identical(_pendingProxyRule, pending)) _pendingProxyRule = null;
    }
    _cachedSystemProxyRule = rule;
    _proxyRuleFetchedAt = _clock();
    return rule;
  }

  http.Client _proxyClientForRule(String rule) {
    if (_proxy != null && _proxyClientRule == rule) return _proxy!;
    _proxy?.close();
    _proxyClientRule = rule;
    return _proxy = _proxyClientFactory(rule);
  }

  Future<http.Client> _proxyClient() async {
    final rule = await _resolveProxyRule();
    return _proxyClientForRule(rule);
  }

  static bool _isDirectTransportFailure(Object error) =>
      error is TimeoutException ||
      error is SocketException ||
      error is HandshakeException ||
      error is HttpException ||
      error is http.ClientException;

  bool _isInDirectFallback(String host, DateTime now) {
    final until = _directFallbackUntil[host];
    if (until == null) return false;
    if (until.isAfter(now)) return true;
    _directFallbackUntil.remove(host);
    _directFailures.remove(host);
    return false;
  }

  static Uri _canonicalFallbackUri(Uri uri) {
    final canonical = CdnHostRewriter.canonicalHost(uri.host);
    if (canonical == uri.host) return uri;
    return uri.replace(host: canonical);
  }

  static http.BaseRequest _cloneRequestForUri(
    http.BaseRequest source,
    Uri uri,
  ) {
    final copy = http.Request(source.method, uri)
      ..followRedirects = source.followRedirects
      ..maxRedirects = source.maxRedirects
      ..persistentConnection = source.persistentConnection;
    if (source is http.Request) {
      copy.bodyBytes = source.bodyBytes;
    }
    copy.headers.addAll(source.headers);
    copy.headers.remove('host');
    copy.headers.remove('Host');
    return copy;
  }

  final Map<String, ({DateTime windowStart, int count})> _issueLogWindow =
      <String, ({DateTime windowStart, int count})>{};
  final Map<String, ({int statusCode, DateTime recordedAt})> _negativeUrls =
      <String, ({int statusCode, DateTime recordedAt})>{};

  /// 明确的「图床资源不存在或无法处理」状态码，在短 TTL 内负缓存避免切页反复请求死链。
  static bool _isNegativeCacheableStatus(int statusCode) =>
      statusCode == HttpStatus.notFound ||
      statusCode == HttpStatus.gone ||
      statusCode == HttpStatus.unprocessableEntity;

  void _logImageIssue(String host, String url, String detail) {
    _markNetworkImageFailureLogged(url, now: _clock());
    final now = _clock();
    final prev = _issueLogWindow[host];
    if (prev != null && now.difference(prev.windowStart) < _proxyRuleTtl) {
      if (prev.count >= 3) return;
      _issueLogWindow[host] = (
        windowStart: prev.windowStart,
        count: prev.count + 1,
      );
    } else {
      _issueLogWindow[host] = (windowStart: now, count: 1);
    }
    AppLogger.instance.warning('图片请求失败 [$host] $detail', tag: 'image');
  }

  /// 410（多为防盗链签名过期）按完整 URL 建键，换新签名时立即放行；
  /// 404 / 422（源图缺失或图床处理失败）按去签名的规范键建键，换签或切页不再反复打死链。
  int? _cachedNegativeStatus(String rawUrl, DateTime now) {
    for (final key in <String>[rawUrl, imageCacheKey(rawUrl)]) {
      final entry = _negativeUrls[key];
      if (entry == null) continue;
      if (now.difference(entry.recordedAt) < _goneCacheTtl) {
        return entry.statusCode;
      }
      _negativeUrls.remove(key);
    }
    return null;
  }

  void _rememberNegativeStatus(String rawUrl, int statusCode, DateTime now) {
    final key = statusCode == HttpStatus.gone
        ? rawUrl
        : imageCacheKey(rawUrl);
    _negativeUrls.remove(key);
    _negativeUrls[key] = (statusCode: statusCode, recordedAt: now);
    if (_negativeUrls.length > _goneCacheLimit) {
      _negativeUrls.remove(_negativeUrls.keys.first);
    }
  }

  http.StreamedResponse _finalizeResponse(
    http.StreamedResponse response, {
    required String host,
    required String rawUrl,
    required String path,
  }) {
    if (_isNegativeCacheableStatus(response.statusCode)) {
      _rememberNegativeStatus(rawUrl, response.statusCode, _clock());
    }
    if (response.statusCode >= 400) {
      _logImageIssue(host, rawUrl, 'HTTP ${response.statusCode} $path');
    }
    return response;
  }

  Future<http.StreamedResponse?> _tryDirectFallbackSend(
    http.BaseRequest request, {
    required String host,
    required String rawUrl,
    required Duration timeout,
  }) async {
    final canonicalUri = _canonicalFallbackUri(request.url);
    if (!_isGlobalProxyActive) {
      final rule = await _resolveProxyRule();
      if (rule != 'DIRECT') {
        final fallbackRequest = _cloneRequestForUri(request, canonicalUri);
        final response = await _proxyClientForRule(
          rule,
        ).send(fallbackRequest).timeout(timeout);
        return _finalizeResponse(
          response,
          host: host,
          rawUrl: rawUrl,
          path: request.url.path,
        );
      }
    }
    if (canonicalUri != request.url) {
      final fallbackRequest = _cloneRequestForUri(request, canonicalUri);
      final response = await _directClient()
          .send(fallbackRequest)
          .timeout(timeout);
      return _finalizeResponse(
        response,
        host: host,
        rawUrl: rawUrl,
        path: request.url.path,
      );
    }
    return null;
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final rawUrl = request.url.toString();
    if (!isValidNetworkImageUrl(rawUrl)) {
      _markNetworkImageFailureLogged(rawUrl, now: _clock());
      return http.StreamedResponse(
        const Stream<List<int>>.empty(),
        HttpStatus.badRequest,
        request: request,
      );
    }
    final now = _clock();
    final cachedStatus = _cachedNegativeStatus(rawUrl, now);
    if (cachedStatus != null) {
      _markNetworkImageFailureLogged(rawUrl, now: now);
      return http.StreamedResponse(
        const Stream<List<int>>.empty(),
        cachedStatus,
        request: request,
      );
    }
    final host = request.url.host.toLowerCase();
    final needProxy = _proxyHosts.any((suffix) => host.endsWith(suffix));
    if (needProxy) {
      final client = await _proxyClient();
      try {
        final response = await client.send(request).timeout(_requestTimeout);
        return _finalizeResponse(
          response,
          host: host,
          rawUrl: rawUrl,
          path: request.url.path,
        );
      } catch (error) {
        _logImageIssue(host, rawUrl, '${request.url.path} | $error');
        rethrow;
      }
    }

    // 处于直连降级窗口内时，直接走系统代理（并将改写的 CDN 域名还原以适配分流）或回退原域名。
    if (_isInDirectFallback(host, now)) {
      try {
        final recovered = await _tryDirectFallbackSend(
          request,
          host: host,
          rawUrl: rawUrl,
          timeout: _requestTimeout,
        );
        if (recovered != null) return recovered;
      } catch (error) {
        if (_isDirectTransportFailure(error)) {
          // 系统代理可能中途关闭或失效，解除降级并平滑回落直连重试一次。
          _directFallbackUntil.remove(host);
        } else {
          _logImageIssue(host, rawUrl, '${request.url.path} | $error');
          rethrow;
        }
      }
    }

    final client = _directClient();
    try {
      final response = await client.send(request).timeout(_requestTimeout);
      if (response.statusCode < 500) {
        _directFailures.remove(host);
      }
      return _finalizeResponse(
        response,
        host: host,
        rawUrl: rawUrl,
        path: request.url.path,
      );
    } catch (error) {
      // 仅对当前活跃直连池且尚未进入降级期的失败计数：若同毫秒已被并发请求重置池，
      // 不把旧池产生的失败重复累加进新一轮计数，避免连续刷屏重置与雪崩回退。
      if (_isDirectTransportFailure(error) &&
          identical(_direct, client) &&
          !_isInDirectFallback(host, _clock())) {
        final strikes = (_directFailures[host] ?? 0) + 1;
        _directFailures[host] = strikes;
        if (strikes >= _directFallbackThreshold) {
          _resetDirectClient();
          _directFailures.remove(host);
          final canUseSystemProxy =
              !_isGlobalProxyActive && await _resolveProxyRule() != 'DIRECT';
          final hasAltHost = CdnHostRewriter.canonicalHosts.containsKey(host);
          if (canUseSystemProxy || hasAltHost) {
            _directFallbackUntil[host] = _clock().add(_directFallbackTtl);
            AppLogger.instance.warning(
              canUseSystemProxy
                  ? '图片直连 [$host] 连续失败 $strikes 次，已重置连接池并临时切换代理回退（${_directFallbackTtl.inMinutes} 分钟）'
                  : '图片直连 [$host] 连续失败 $strikes 次，已重置连接池并临时回退原域名（${_directFallbackTtl.inMinutes} 分钟）',
              tag: 'image',
            );
            try {
              final recovered = await _tryDirectFallbackSend(
                request,
                host: host,
                rawUrl: rawUrl,
                timeout: _fallbackRequestTimeout,
              );
              if (recovered != null) return recovered;
            } catch (fallbackError) {
              _directFallbackUntil.remove(host);
              _logImageIssue(
                host,
                rawUrl,
                '${request.url.path} | fallback: $fallbackError',
              );
              rethrow;
            }
          } else {
            AppLogger.instance.warning(
              '图片直连 [$host] 连续失败 $strikes 次，已重置连接池重建连接',
              tag: 'image',
            );
          }
        }
      }
      _logImageIssue(host, rawUrl, '${request.url.path} | $error');
      rethrow;
    }
  }

  @override
  void close() {
    _proxy?.close();
    _direct?.close();
    super.close();
  }
}

/// 温和关闭的 [IOClient] 包装：`close()` 调用底层 `HttpClient.close(force: false)`，
/// 允许共享连接池上已在途的并发封面请求自然完成，避免重置连接池时引发连环断连雪崩。
class _GracefulIOClient extends http.BaseClient {
  _GracefulIOClient(this._httpClient) : _delegate = IOClient(_httpClient);

  final HttpClient _httpClient;
  final IOClient _delegate;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _delegate.send(request);

  @override
  void close() {
    _httpClient.close(force: false);
  }
}

/// 仅供单元测试构造图片分流客户端以验证 [HttpOverrides] 切换与直连超时降级回退行为。
@visibleForTesting
http.BaseClient createProxyAwareImageClient({
  http.Client Function()? directClientFactory,
  http.Client Function(String rule)? proxyClientFactory,
  Future<String> Function()? systemProxyResolver,
  Duration? requestTimeout,
  DateTime Function()? clock,
}) => _ProxyAwareClient(
  directClientFactory: directClientFactory,
  proxyClientFactory: proxyClientFactory,
  systemProxyResolver: systemProxyResolver,
  requestTimeout: requestTimeout ?? _ProxyAwareClient._defaultRequestTimeout,
  clock: clock,
);

/// 图片缓存回退子目录名（位于应用数据目录下，与 `han1me_images.json` 同级）。
const imageCacheFallbackFolder = 'image_cache';

/// 带可写探测与自动回退的图片缓存文件系统。
///
/// `flutter_cache_manager` 默认的 `IOFileSystem` 直接写进 `getTemporaryDirectory()`
/// （Windows 即 `%TEMP%\han1me_images`），当系统临时目录因权限、安全软件或受控文件夹
/// 访问变为只读（`OS Error: 拒绝访问, errno = 5`）时，所有新下载封面全部写盘失败。
/// 这里先对主目录执行真实写探测；不可写时自动回退到应用自有数据目录的 `image_cache`，
/// 读取旧缓存条目时按需从可读的旧目录迁移一份，兼顾老缓存复用与新图 100% 可写。
class WritableImageCacheFileSystem implements FileSystem {
  WritableImageCacheFileSystem(
    this._cacheKey, {
    Future<String> Function()? primaryDirResolver,
    Future<String> Function()? fallbackDirResolver,
    Future<bool> Function(Directory directory)? writableProbe,
  })  : _primaryDirResolver = primaryDirResolver,
        _fallbackDirResolver = fallbackDirResolver,
        _writableProbe = writableProbe;

  final String _cacheKey;
  final Future<String> Function()? _primaryDirResolver;
  final Future<String> Function()? _fallbackDirResolver;
  final Future<bool> Function(Directory directory)? _writableProbe;

  static const _localFs = LocalFileSystem();
  Future<({pf.Directory active, pf.Directory? legacy})>? _resolved;

  Future<({pf.Directory active, pf.Directory? legacy})> _resolveDirs() {
    final cached = _resolved;
    if (cached != null) return cached;
    final task = _initDirs();
    _resolved = task;
    return task.catchError((Object error, StackTrace stackTrace) {
      if (identical(_resolved, task)) _resolved = null;
      Error.throwWithStackTrace(error, stackTrace);
    });
  }

  Future<({pf.Directory active, pf.Directory? legacy})> _initDirs() async {
    final primaryPath = _primaryDirResolver != null
        ? await _primaryDirResolver()
        : path.join((await getTemporaryDirectory()).path, _cacheKey);
    final probe = _writableProbe ?? _defaultWritableProbe;
    final primaryIo = Directory(primaryPath);
    if (await probe(primaryIo)) {
      return (active: _localFs.directory(primaryPath), legacy: null);
    }

    final fallbackPath = _fallbackDirResolver != null
        ? await _fallbackDirResolver()
        : path.join((await appStorageDirectory()).path, imageCacheFallbackFolder);
    final fallbackDir = _localFs.directory(fallbackPath);
    await fallbackDir.create(recursive: true);
    AppLogger.instance.warning(
      '图片缓存默认目录不可写（$primaryPath），已自动切换至 $fallbackPath',
      tag: 'image',
    );
    final legacyDir = _localFs.directory(primaryPath);
    return (
      active: fallbackDir,
      legacy: await legacyDir.exists() ? legacyDir : null,
    );
  }

  static Future<bool> _defaultWritableProbe(Directory directory) async {
    try {
      await directory.create(recursive: true);
      final probe = File(
        path.join(
          directory.path,
          '.han1me_write_probe_${DateTime.now().microsecondsSinceEpoch}',
        ),
      );
      try {
        await probe.writeAsBytes(const <int>[0], flush: true);
        return true;
      } finally {
        try {
          if (await probe.exists()) await probe.delete();
        } catch (_) {}
      }
    } catch (_) {
      return false;
    }
  }

  @override
  Future<pf.File> createFile(String name) async {
    final dirs = await _resolveDirs();
    if (!await dirs.active.exists()) {
      await dirs.active.create(recursive: true);
    }
    final target = dirs.active.childFile(name);
    final legacy = dirs.legacy;
    if (legacy != null && !await target.exists()) {
      final legacyFile = legacy.childFile(name);
      try {
        if (await legacyFile.exists()) {
          await legacyFile.copy(target.path);
        }
      } catch (_) {
        // 旧目录读取失败不影响后续重新下载写入可写回退目录。
      }
    }
    return target;
  }
}

final appImageCacheManager = CacheManager(
  Config(
    'han1me_images',
    stalePeriod: const Duration(days: 30),
    maxNrOfCacheObjects: 2000,
    fileService: HttpFileService(httpClient: _ProxyAwareClient()),
    fileSystem: WritableImageCacheFileSystem('han1me_images'),
    // 索引落到应用自己的数据目录，别让它跟着 VERSIONINFO 跑。
    // 使用防抖 O(1) 索引仓库，避免每落盘一张封面就在主线程同步全量 JSON 编码并 fsync。
    repo: DebouncedJsonCacheInfoRepository(
      path: _imageCacheIndexPath ??= _resolveImageCacheIndexPath(),
    ),
  ),
);

String _resolveImageCacheIndexPath() {
  final appData = Platform.environment['APPDATA'];
  final base = (appData != null && appData.isNotEmpty)
      ? Directory(path.join(appData, 'han1me_win_plus'))
      : Directory.systemTemp;
  return path.join(base.path, 'han1me_images.json');
}

/// 易变参数：这些值由服务端按请求现算，不能进缓存 key。
///
/// `secure` 的形态是 `<签名>,<过期时间戳>`，后半段是**服务器处理该请求时**生成的（实测三条记录的过期时间戳彼此只差几秒，而它们的抓取时间差了几百秒）。
/// 所以同一个视频每次抓页面拿到的封面 URL 都不同。
///
/// 后果实测过：缓存目录里 167 个文件只有 113 份唯一内容，**54 组是同一张图存了两份**，两组之间相隔约 23 分钟（两次启动各下载了一遍）。
/// 也就是说每次打开应用都要把首屏封面重新下一遍 —— 这正是「图片加载慢」里客户端能修的那部分。
///
/// 路径部分（如 `/image/thumbnail/406505h.jpg`）已经唯一标识了图片内容，用它做 key 就够了；
/// 请求时仍然带上完整 URL（含签名），否则服务端会 403。
///
/// 名单刻意收窄：只列语义明确的签名参数，不用 `st`/`e`/`exp` 这类短名 —— 它们也可能是尺寸或画质参数，误去掉会让不同的图共用一个 key。
/// 目前数据里出现的只有 `secure`（56/56 个 URL），其余是为将来接入其它源预留的。
const _volatileQueryParameters = {
  'secure',
  'token',
  'sign',
  'signature',
  'expires',
  'authkey',
};

/// 判断字符串是否为具备主机的合法 `http`/`https` 图片地址。
///
/// 空串或缺少主机的占位值若直接交给 `CachedNetworkImage`，会在 `http` 客户端抛出 `No host specified in URI` 警告；在入口提前识别即可直接走占位。
bool isValidNetworkImageUrl(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return false;
  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.host.isEmpty) return false;
  return uri.isScheme('http') || uri.isScheme('https');
}

/// 判断带过期时间戳的图床防盗链 URL（如 CDN77 的 `?secure=<签名>,<Unix秒>`）是否已过期。
///
/// 不包含可识别过期时间戳的地址一律返回 `false`，避免误伤普通无签名图床。
bool isSignedImageUrlExpired(
  String url, {
  DateTime? now,
  Duration leeway = const Duration(seconds: 30),
}) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.queryParameters.isEmpty) return false;
  int? expiresSeconds;
  final secure = uri.queryParameters['secure'];
  if (secure != null && secure.contains(',')) {
    final tail = secure.substring(secure.lastIndexOf(',') + 1).trim();
    final parsed = int.tryParse(tail);
    if (parsed != null && parsed > 1000000000) {
      expiresSeconds = parsed;
    }
  }
  if (expiresSeconds == null) {
    final expires = uri.queryParameters['expires']?.trim();
    if (expires != null) {
      final parsed = int.tryParse(expires);
      if (parsed != null && parsed > 1000000000) {
        expiresSeconds = parsed;
      }
    }
  }
  if (expiresSeconds == null) return false;
  final expiresAt = DateTime.fromMillisecondsSinceEpoch(
    expiresSeconds * 1000,
    isUtc: true,
  );
  final reference = (now ?? DateTime.now()).toUtc().add(leeway);
  return !reference.isBefore(expiresAt);
}

final Map<String, DateTime> _recentNetworkFailureLogs = <String, DateTime>{};
const _networkFailureDedupWindow = Duration(seconds: 2);
const _networkFailureLogLimit = 128;

void _markNetworkImageFailureLogged(String url, {DateTime? now}) {
  final key = imageCacheKey(url);
  final at = now ?? DateTime.now();
  _recentNetworkFailureLogs.remove(key);
  _recentNetworkFailureLogs[key] = at;
  if (_recentNetworkFailureLogs.length > _networkFailureLogLimit) {
    _recentNetworkFailureLogs.remove(_recentNetworkFailureLogs.keys.first);
  }
}

bool _wasNetworkImageFailureLoggedRecently(String url, {DateTime? now}) {
  final key = imageCacheKey(url);
  final at = _recentNetworkFailureLogs[key];
  if (at == null) return false;
  final elapsed = (now ?? DateTime.now()).difference(at);
  if (elapsed <= _networkFailureDedupWindow && !elapsed.isNegative) {
    return true;
  }
  _recentNetworkFailureLogs.remove(key);
  return false;
}

/// 去掉易变参数后的 URL，用作缓存 key。
///
/// 解析失败时原样返回：宁可退化成「按完整 URL 缓存」，也不要用一个错误的 key 让不同的图互相覆盖。
String imageCacheKey(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return url;
  final canonicalHost = CdnHostRewriter.canonicalHost(uri.host);
  final normalizedUrl = canonicalHost == uri.host
      ? url
      : uri.replace(host: canonicalHost).toString();
  if (uri.queryParameters.isEmpty) return normalizedUrl;
  final kept = <String, String>{};
  uri.queryParameters.forEach((key, value) {
    if (!_volatileQueryParameters.contains(key.toLowerCase()))
      kept[key] = value;
  });
  // 按字符串切出「不含查询串」的基址，而不是走 Uri.replace —— 后者几次三番
  // 留下孤立的 `?` 或 `#`（replace 把 null 当「不变」，传空串又会留下分隔符）。
  final withoutQuery = normalizedUrl.split('?').first.split('#').first;
  if (kept.isEmpty) return withoutQuery;
  // 保留的参数用 Uri 编码回查询串，保证与请求时一致。
  final query = Uri(queryParameters: kept).query;
  return '$withoutQuery?$query';
}

/// 大图位置（Hero 背景）该用的封面地址；原地址不适合放大时换成内嵌的原图，否则原样返回。
///
/// 守的是一个实测到的问题：Picacg 的封面是图床代理地址
/// `/tobeimg/<签名>/rs:fill:300:400:0/g:sm/<原图地址的 base64>.jpg`，固定缩成
/// 300×400（实测 3 张都是 300×400 JPEG）。卡片够用；放进 Hero 的海报区
/// （约占宽一半）还要放大 3 倍以上，整张图都是糊的。签名盖住整段路径，
/// 改缩放参数会被拒；但末段就是原图地址，解出来直接取（实测 1280×1800 左右，
/// 150–250KB，不需要任何请求头），放进同一块海报区是缩小显示。
///
/// 这是按地址形态匹配的优化，不是按数据源：别的源、别的图床没有这一段，
/// 原样返回，调用点不用关心当前是哪个源。
String heroCoverUrlOf(String coverUrl) {
  const marker = '/tobeimg/';
  final start = coverUrl.indexOf(marker);
  if (start < 0) return coverUrl;
  final tail = coverUrl.substring(start + marker.length);
  final encoded = tail.substring(tail.lastIndexOf('/') + 1);
  // 切掉可能跟在后面的查询串或片段：base64 字符集里没有 `?` 和 `#`。
  final cut = RegExp(r'[?#]').firstMatch(encoded)?.start ?? -1;
  // 末段形如 `<base64>.jpg`：扩展名是代理顺手挂上的，`.` 不在 base64 字符集里，
  // 不先截掉就整段解不出来。
  final body = cut < 0 ? encoded : encoded.substring(0, cut);
  final extensionDot = body.lastIndexOf('.');
  final decoded = _decodeUrlSafeBase64(
    extensionDot < 0 ? body : body.substring(0, extensionDot),
  );
  if (decoded == null) return coverUrl;
  // 字符类只收实测出现的字符，到第一个扩展名就停：解码结果后面若还跟着别的内容，
  // 不在类内就自然截断。
  final original = RegExp(
    r'https?://[A-Za-z0-9._~:/@%+-]+?[.](?:jpe?g|png|webp|gif|avif)',
    caseSensitive: false,
  ).firstMatch(decoded)?.group(0);
  return original ?? coverUrl;
}

/// 图床省略了填充的 URL-safe base64；长度不是 4 的倍数时补齐。
/// 补不齐（长度除 4 余 1，不是合法编码）时返回 null，让调用点退回原地址。
String? _decodeUrlSafeBase64(String source) {
  if (source.isEmpty) return null;
  for (final padded in [source, source.substring(0, source.length - 1)]) {
    try {
      return utf8.decode(
        base64Url.decode('$padded${'=' * (-padded.length % 4)}'),
      );
    } on FormatException {
      continue;
    }
  }
  return null;
}

const String _kImageUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

/// hanime 图床（hembed / vdownload 等）有防盗链：缺 Referer/UA 会 403。
/// 统一给这类图片补上请求头，避免封面大面积加载失败。
Map<String, String>? _defaultImageHeaders(String url) {
  final rawHost = Uri.tryParse(url)?.host.toLowerCase() ?? '';
  final host = CdnHostRewriter.canonicalHost(rawHost).toLowerCase();
  if (host.contains('hembed') ||
      host.contains('hanime') ||
      host.contains('hani1') ||
      host.contains('vdownload')) {
    return {
      'Referer': 'https://hanime1.me/',
      'User-Agent': _kImageUserAgent,
    };
  }
  return null;
}

/// 头像这类网络图片也走同一个缓存，避免每次启动都重新下载一遍。
///
/// [cacheKey] 显式指定，不走默认的「整个 URL」：见 [imageCacheKey] 的说明。
///
/// [httpHeaders] 对需要防盗链的站点是**必需**的（Getchu 的图不带 Referer 直接 403），传了才拿得到图。
ImageProvider appNetworkImage(String url, {Map<String, String>? httpHeaders}) {
  if (developerMode.value) return developerSolidImage;
  final requestUrl = CdnHostRewriter.rewriteUrl(url);
  return CachedNetworkImageProvider(
    requestUrl,
    cacheKey: imageCacheKey(url),
    headers: httpHeaders ?? _defaultImageHeaders(url),
    cacheManager: appImageCacheManager,
  );
}

/// 需要额外参数时用这个，别直接 `new CachedNetworkImageProvider`。
///
/// **不要在这里传 `maxWidth` / `maxHeight`**：[appImageCacheManager] 是普通 `CacheManager`，
/// 不是 `ImageCacheManager`，`cached_network_image` 会直接抛断言。
/// debug 下整张图加载失败，release 下缩放被悄悄忽略。
/// 要缩放就在外面包一层 `ResizeImage`。
///
/// 直接构造会退回默认的「按完整 URL 缓存」，于是带 `secure` 的封面每次都会重新下载 ——这正是 [imageCacheKey] 要解决的问题。
/// 所有加载网络图的地方都该走这里或 [appNetworkImage]，两个入口共享同一个 [appImageCacheManager]。
/// [cacheKeySuffix] 会给磁盘缓存键加后缀，**人脸检测那条路径必须用它**。
///
/// 检测和显示如果共用同一个 cacheKey，会撞进 flutter_cache_manager 的一个竞态：它的 `WebHelper._memCache` 按 key 去重，同一个 key 的**第二个**请求会被 push 进下载队列，等前一个完成后从队列里取出来执行时 `_memCache[key]!` 已经是 null（前一个在 `finally` 里把它删了），于是抛 Null check operator，那个 Future 没有人接 —— 订阅者既拿不到图也拿不到错误，界面就永远停在占位态。
/// Getchu 页上「卡片只剩一块白板、连标题都不显示」就是这个：检测先拿同一 key 发了一次不带 Referer 的请求，403 收场后把 subject 删掉，随后显示层的排队请求正好撞上。
///
/// 加了后缀之后两边各走各的缓存条目，互不影响。
ImageProvider appCachedImage(
  String url, {
  Map<String, String>? httpHeaders,
  String? cacheKeySuffix,
}) {
  if (developerMode.value) return developerSolidImage;
  final baseKey = imageCacheKey(url);
  final requestUrl = CdnHostRewriter.rewriteUrl(url);
  return CachedNetworkImageProvider(
    requestUrl,
    cacheKey: cacheKeySuffix == null ? baseKey : '$baseKey$cacheKeySuffix',
    headers: httpHeaders ?? _defaultImageHeaders(url),
    cacheManager: appImageCacheManager,
  );
}

/// 预热一张图。
///
/// **必须给 `precacheImage` 传 `onError`**：不给的话它会用 `FlutterError.reportError` 上报失败。
/// 异常绕开调用方的 `catch` 直达 `FlutterError.onError`，日志里就是一条「未捕获异常」。
/// 图片加载失败本来就不是致命错误，不该按未捕获异常记。
///
/// [onFailure] 拿到失败原因；不传就只记一条 debug 日志。
Future<void> precacheAppImage(
  ImageProvider provider,
  BuildContext? context, {
  void Function(Object error)? onFailure,
}) async {
  if (context == null) return;
  Object? failure;
  await precacheImage(
    provider,
    context,
    onError: (Object error, StackTrace? stackTrace) => failure = error,
  );
  if (failure == null) return;
  if (onFailure != null) {
    onFailure(failure!);
  } else {
    AppLogger.instance.debug('图片预热失败: $failure', tag: 'image');
  }
}

/// [CachedNetworkImage] 的替代品：自动带上稳定的 [cacheKey]。
///
/// 各处加载封面都该用它，别直接 `CachedNetworkImage(...)` —— 后者默认按完整 URL 缓存，带 `secure` 的封面于是每次启动都重新下载一遍（见 [imageCacheKey]）。
/// 这里把 [cacheManager] 也固定住，少一处可以写错的地方。
class AppCachedNetworkImage extends StatelessWidget {
  const AppCachedNetworkImage({
    required this.imageUrl,
    this.fit,
    this.width,
    this.height,
    this.memCacheWidth,
    this.alignment = Alignment.center,
    this.faceFocus = false,
    this.faceCropMethod = CropMethod.mostFaces,
    this.httpHeaders,
    this.placeholder,
    this.errorWidget,
    this.imageBuilder,
    this.faceImageBuilder,
    this.fadeInDuration = Duration.zero,
    this.fadeOutDuration = Duration.zero,
    super.key,
  });

  final String imageUrl;
  final BoxFit? fit;
  final double? width;
  final double? height;
  final int? memCacheWidth;

  /// 调用方没给 [memCacheWidth] 时的默认解码上限。
  ///
  /// 不传就按原图解码：一张 1200×1800 的 RGBA 约 8.6MB。
  /// 全应用十来处封面同时铺开时内存和合成都吃不消，1280 已超过 150% 缩放下最宽卡片的显示宽度。
  static const defaultDecodeWidth = 1280;
  final Alignment alignment;

  /// 是否按检出的人脸决定 [alignment]。
  ///
  /// 打开后：检测到脸 → 把脸圈进裁切窗口；
  /// 没检到 → 顶部居中兜底（海报主体绝大多数压在上半张，居中裁常把脑袋切一半）。
  /// 还没算完时先用 [alignment]，算完自动刷新。
  ///
  /// 默认关闭：头像、漫画页这类不该按脸对齐的地方保持原样，只有明确的「封面/海报」位置才打开。
  final bool faceFocus;
  final CropMethod faceCropMethod;

  final Map<String, String>? httpHeaders;
  final PlaceholderWidgetBuilder? placeholder;
  final LoadingErrorWidgetBuilder? errorWidget;

  /// 自定义图片层。
  /// 加载完成后才会被调用，所以可以用它把「图到齐了」这件事转告外层的其它内容（例如让标题和价格跟封面同时出现）。
  final ImageWidgetBuilder? imageBuilder;

  /// 和 [imageBuilder] 一样，但额外拿到算好的对齐方式。
  ///
  /// 传了 [imageBuilder] 就必然要自己造 `Image`，而 `Image` 的 [BoxFit.cover] 裁哪一块由它自己的 `alignment` 决定 —— 外面 [CachedNetworkImage] 的 `alignment` 传不进去，[faceFocus] 就白开了。
  /// 这些地方改用本回调。
  final FaceImageBuilder? faceImageBuilder;
  final Duration fadeInDuration;
  final Duration fadeOutDuration;

  @override
  Widget build(BuildContext context) {
    // 开发者模式：所有封面一律纯色占位，连网络请求都不发。
    // 放在最前面短路，faceFocus 那条异步人脸检测也一并跳过。
    if (developerMode.value) {
      return SizedBox(
        width: width,
        height: height,
        child: const ColoredBox(color: developerCoverColor),
      );
    }
    if (!isValidNetworkImageUrl(imageUrl)) {
      return placeholder?.call(context, imageUrl) ??
          errorWidget?.call(
            context,
            imageUrl,
            const FormatException('invalid image url'),
          ) ??
          SizedBox(width: width, height: height);
    }
    if (!faceFocus || FaceFocusService.disabledByEnv) return _build(alignment);
    return _FaceFocusedImage(key: ValueKey<String>(imageUrl), image: this);
  }

  /// [faceImageBuilder] 优先：它需要拿到 [resolved] 才能把裁切位置带上。
  ImageWidgetBuilder? _resolvedImageBuilder(Alignment resolved) {
    final faceBuilder = faceImageBuilder;
    if (faceBuilder == null) return imageBuilder;
    return (context, provider) => faceBuilder(context, provider, resolved);
  }

  static final Map<String, ({DateTime windowStart, int count})>
  _errorLogWindow = <String, ({DateTime windowStart, int count})>{};

  static void _logImageLoadError(String url, Object error) {
    // 底层网络客户端已记录过同一图片的请求失败（含 410 负缓存静默短路）时，
    // 不再重复输出第二条 WARN；仅记录非网络侧错误（如本地解码损坏）。
    if (_wasNetworkImageFailureLoggedRecently(url)) return;
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? 'unknown';
    final now = DateTime.now();
    final prev = _errorLogWindow[host];
    if (prev != null &&
        now.difference(prev.windowStart) < const Duration(seconds: 10)) {
      if (prev.count >= 3) return;
      _errorLogWindow[host] = (
        windowStart: prev.windowStart,
        count: prev.count + 1,
      );
    } else {
      _errorLogWindow[host] = (windowStart: now, count: 1);
    }
    final path = Uri.tryParse(url)?.path ?? url;
    AppLogger.instance.warning('图片加载异常 [$host] $path | $error', tag: 'image');
  }

  Widget _build(Alignment resolved) => CachedNetworkImage(
    imageUrl: CdnHostRewriter.rewriteUrl(imageUrl),
    cacheKey: imageCacheKey(imageUrl),
    cacheManager: appImageCacheManager,
    fit: fit,
    width: width,
    height: height,
    memCacheWidth: memCacheWidth ?? defaultDecodeWidth,
    alignment: resolved,
    httpHeaders: httpHeaders ?? _defaultImageHeaders(imageUrl),
    placeholder: placeholder,
    errorWidget: errorWidget,
    errorListener: (error) => _logImageLoadError(imageUrl, error),
    imageBuilder: _resolvedImageBuilder(resolved),
    fadeInDuration: fadeInDuration,
    fadeOutDuration: fadeOutDuration,
  );
}

/// 和 [ImageWidgetBuilder] 同形，多一个算好的对齐方式。
typedef FaceImageBuilder =
    Widget Function(
      BuildContext context,
      ImageProvider provider,
      Alignment alignment,
    );

/// [AppCachedNetworkImage.faceFocus] 的实现：按检出的人脸挑对齐方式。
///
/// 单独拆出来是为了让它**有状态** —— 人脸检测是异步的，结果回来时要能重建自己。
/// 直接在 [AppCachedNetworkImage] 里做会让所有封面（含头像、漫画页）都变成有状态组件，那些地方根本用不到。
class _FaceFocusedImage extends StatefulWidget {
  const _FaceFocusedImage({required this.image, super.key});

  final AppCachedNetworkImage image;

  @override
  State<_FaceFocusedImage> createState() => _FaceFocusedImageState();
}

class _FaceFocusedImageState extends State<_FaceFocusedImage> {
  final FaceFocusService _service = FaceFocusService.instance;

  Alignment _alignment = Alignment.center;

  /// 上次算对齐用的目标尺寸。尺寸变了（窗口缩放、卡片变宽）要重算。
  Size? _alignedFor;

  /// 这张图是否已经有检测结果（不管是「有人脸」还是「确认没人脸」）。
  bool _hasResult = false;

  @override
  void initState() {
    super.initState();
    _alignment = widget.image.alignment;
    _service.addListener(_onResult);
    // 首次走到这里就把模型和磁盘缓存预热起来；重复调用是幂等的。
    unawaited(_service.warmUp());
    // headers 要一起带上：Getchu 那类防盗链站点不带 Referer 会 403，
    // 检测这边拿不到图就会被错记成「没有脸」。
    _service.request(
      widget.image.imageUrl,
      httpHeaders:
          widget.image.httpHeaders ??
          _defaultImageHeaders(widget.image.imageUrl),
    );
  }

  @override
  void dispose() {
    _service.removeListener(_onResult);
    super.dispose();
  }

  void _onResult() {
    if (!mounted) return;
    // 服务是全局单例，任何一张图算完都会广播。这里只在**自己这张**刚从
    // 「没算过」变成「算完了」时重建一次，别让整屏封面互相触发。
    final has = _service.resultFor(widget.image.imageUrl) != null;
    if (has == _hasResult) return;
    setState(() {
      _hasResult = has;
      _alignedFor = null;
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    // 用布局约束而不是 findRenderObject：首帧还没布局时拿不到尺寸，
    // 而 LayoutBuilder 一上来就有可用空间，不会漏掉第一次计算。
    builder: (context, constraints) {
      final image = widget.image;
      final size = _targetSize(image.width, image.height, constraints);
      if (size != null && size != _alignedFor) {
        _alignedFor = size;
        final resolved = faceAlignmentFor(
          image.imageUrl,
          size,
          method: image.faceCropMethod,
        );
        _alignment = resolved ?? image.alignment;
      }
      return image._build(_alignment);
    },
  );
}

/// 图片实际会占据的尺寸。
///
/// 优先用组件自己给的宽高；没给（封面常见的「撑满父级」写法）就用布局给的空间。
/// 都拿不到时返回 null —— 猜一个尺寸去算裁切只会算出错的框。
Size? _targetSize(
  double? explicitWidth,
  double? explicitHeight,
  BoxConstraints constraints,
) {
  var width = explicitWidth;
  var height = explicitHeight;
  // `width: double.infinity` 这种「撑满父级」的写法是有限值判断不出来的：
  // 拿它去算裁切比例会得到无穷大的宽高比，算出来的对齐是 NaN。
  if (width != null && !width.isFinite) width = null;
  if (height != null && !height.isFinite) height = null;
  width ??= constraints.maxWidth.isFinite ? constraints.maxWidth : null;
  height ??= constraints.maxHeight.isFinite ? constraints.maxHeight : null;
  if (width == null || height == null || width <= 0 || height <= 0) return null;
  // 裁切窗口只跟宽高比有关，所以传显示尺寸即可；memCacheWidth 只影响解码
  // 精度，不影响取景。
  return Size(width, height);
}

/// 已经自己拿到 [ImageProvider] 时的人脸取景版本。
///
/// [AppCachedNetworkImage] 只能覆盖「还没开始加载」的地方。
/// 缓存页、播放列表这类卡片往往先算出一个 provider（本地文件优先、没有本地文件才退回网络），图片加载交给调用处自己管，此时仍按 [faceUrl] 的检测结果决定裁切位置。
///
/// [faceUrl] 为空（纯本地文件、不知道来源封面）时保持居中，不做任何事。
class FaceAlignedImage extends StatefulWidget {
  const FaceAlignedImage({
    required this.provider,
    required this.faceUrl,
    this.fit,
    this.alignment = Alignment.center,
    this.faceCropMethod = CropMethod.mostFaces,
    this.faceHttpHeaders,
    super.key,
  });

  final ImageProvider provider;
  final String? faceUrl;
  final BoxFit? fit;
  final Alignment alignment;
  final CropMethod faceCropMethod;

  /// 检测 [faceUrl] 时要带的请求头（防盗链站点必需）。
  final Map<String, String>? faceHttpHeaders;

  @override
  State<FaceAlignedImage> createState() => _FaceAlignedImageState();
}

class _FaceAlignedImageState extends State<FaceAlignedImage> {
  final FaceFocusService _service = FaceFocusService.instance;

  Alignment _alignment = Alignment.center;
  Size? _alignedFor;
  bool _hasResult = false;

  String? get _url => widget.faceUrl;

  @override
  void initState() {
    super.initState();
    _alignment = widget.alignment;
    _service.addListener(_onResult);
    final url = _url;
    if (url != null) {
      _service.request(
        url,
        httpHeaders: widget.faceHttpHeaders ?? _defaultImageHeaders(url),
      );
    }
  }

  @override
  void didUpdateWidget(covariant FaceAlignedImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.faceUrl == widget.faceUrl) return;
    _alignedFor = null;
    _hasResult = false;
    final url = _url;
    if (url != null) {
      _service.request(
        url,
        httpHeaders: widget.faceHttpHeaders ?? _defaultImageHeaders(url),
      );
    }
  }

  @override
  void dispose() {
    _service.removeListener(_onResult);
    super.dispose();
  }

  void _onResult() {
    if (!mounted) return;
    final url = _url;
    final has = url != null && _service.resultFor(url) != null;
    if (has == _hasResult) return;
    setState(() {
      _hasResult = has;
      _alignedFor = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final url = _url;
    Widget image(Alignment resolved) =>
        Image(image: widget.provider, fit: widget.fit, alignment: resolved);
    if (url == null) return image(widget.alignment);
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = _targetSize(null, null, constraints);
        if (size != null && size != _alignedFor) {
          _alignedFor = size;
          _alignment =
              faceAlignmentFor(url, size, method: widget.faceCropMethod) ??
              widget.alignment;
        }
        return image(_alignment);
      },
    );
  }
}
