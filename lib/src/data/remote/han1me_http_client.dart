import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:charset/charset.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart' as webview;

import '../../core/app_logger.dart';
import '../../core/desktop_platform.dart';
import '../../core/video_language.dart';
import 'address_ranker.dart';
import 'browser_user_agent.dart';
import 'cdn_host_rewriter.dart';
import 'ech_service.dart';
import '../../core/local_media_proxy.dart';
import 'windows_connection_factory.dart';
import 'windows_http_overrides.dart';

class Han1meHttpResponse {
  const Han1meHttpResponse({required this.statusCode, required this.body, required this.headers, required this.url});

  final int statusCode;
  final String body;
  final Map<String, List<String>> headers;
  final String url;
}

/// 按域名清理 WebView cookie 时要覆盖的主机：站点自身 + `www.` 变体，
/// 外加**同一站群的所有镜像域名**。
///
/// 为什么要带上镜像：站点已把 `hanime1.com` **301 永久重定向**到
/// `hanime1.me`，而用户设置里存的仍是 `.com`。会话 cookie 是写在重定向之后的
/// 那个域名上的，只清 `.com` 等于什么都没清 —— 旧会话还在，用户再提交登录时
/// 站点认为「已登录态下发登录请求」，直接回 `auth.failed`。
///
/// 三个域名（`hanime1.com` / `hanime1.me` / `hanimeone.me`）是同一站点、登录态互通，
/// Dart 侧早就用共用的 cookie 桶（[Han1meHttpClient._mirrorCookieKey]）处理了这件事，
/// WebView 这边原来漏了。
///
/// 范围仍**锁死在站群自身**：一旦放大到「全清」，Cloudflare 的 `cf_clearance`
/// 会被一起抹掉，登录页立刻被 CF 挡住（回归 issue #18）。
List<String> webViewCookieHostsFor(Uri uri) {
  final host = uri.host.isEmpty ? uri.path : uri.host;
  // 只有确实是站群主机时才扩展；其它站点（AV 源等）保持原样，别误伤。
  final isHanimeHost = WindowsConnectionFactory.hanimeHosts.any(
    (mirror) => host == mirror || host == 'www.$mirror' || host.endsWith('.$mirror'),
  );
  if (!isHanimeHost) {
    return [host, if (!host.startsWith('www.')) 'www.$host'];
  }
  return [
    for (final mirror in WindowsConnectionFactory.hanimeHosts) ...[mirror, 'www.$mirror'],
  ];
}

/// 把 [webViewCookieHostsFor] 的主机名拼成交给 [CookieManager.deleteCookies] 的 URL。
///
/// **必须是绝对 URL**：`WebUri('hanime1.me/')` 解出来的 `scheme` 与 `host` 都是空串，
/// 而 Windows 端 `deleteCookies` 是拿这个串去调 `Network.getCookies` 的 —— 无效 URL
/// 取回空列表，删除循环一次都不跑，**什么都没删还回调 `true`**（静默失败）。
/// 拼 url 的这一步单独抽出来，就是为了让回归测试能直接钉住「host 不能为空」。
///
/// 还兜住另一种坏输入：`Uri.parse('hanime1.me')` 没有 scheme 时，**host 也是空的**
/// （整串被当成 path）。这种输入不能原样透传，否则又会拼出 `https:///` 这种空 host
/// 的地址，把同一个静默失败原样带回来。
List<webview.WebUri> webViewCookieUrlsFor(Uri uri, {String fallbackScheme = 'https'}) {
  final scheme = uri.scheme.isEmpty ? fallbackScheme : uri.scheme;
  final hosts = uri.host.isEmpty
      ? webViewCookieHostsFor(Uri.parse('$scheme://${uri.path}'))
      : webViewCookieHostsFor(uri);
  return [for (final host in hosts) webview.WebUri('$scheme://$host/')];
}

class Han1meHttpClient {
  static const _channel = MethodChannel('com.liar.han1meplus/http');
  static final _desktopCookies = <String, String>{};
  static final _permanentOriginRedirects = <String, String>{};
  static final _proxyEscapeUntil = <String, DateTime>{};
  static const _proxyEscapeTtl = Duration(minutes: 15);
  static final _directProxyFallbackUntil = <String, DateTime>{};
  static const _directProxyFallbackTtl = Duration(minutes: 15);
  static const _maxForbiddenIpRetries = 2;
  static HttpClient? _systemProxyClient;
  static String? _systemProxyClientRule;
  static String _videoLanguageValue = 'zhs';
  static String? _lastSyncedLangKey;
  static bool get _isDesktop => isDesktopHttpPlatform;

  /// 测试注入口：覆写系统代理规则查询。
  @visibleForTesting
  static Future<String> Function()? debugSystemProxyResolver;

  /// 测试注入口：覆写直连降级到系统代理时的请求执行，避免单测依赖外部代理端口。
  @visibleForTesting
  static Future<Han1meHttpResponse> Function({
    required String url,
    required String method,
    Map<String, String>? data,
    Map<String, String>? headers,
    String? responseCharset,
    required bool json,
    required bool followRedirects,
    required String proxyRule,
  })? debugSystemProxyRequestOverride;

  /// 更新全局期望的官网字幕语言 Cookie 值（`zhs` 简体 / `zht` 繁体）。
  static void updateVideoLanguageValue(String value) {
    if (_videoLanguageValue == value) return;
    _videoLanguageValue = value;
    _lastSyncedLangKey = null;
  }

  /// 确保发往官网的请求带上与当前应用语言一致的 `user_lang` Cookie，
  /// 避免在简体环境下进入双语/简繁双版本动漫时默认拿到繁体版本。
  static Future<void> ensureVideoLanguage(String baseUrl, {String? value}) async {
    final targetValue = value ?? _videoLanguageValue;
    final parsed = Uri.tryParse(baseUrl);
    final host = parsed?.host ?? '';
    if (host.isEmpty) return;
    final isHanimeHost = WindowsConnectionFactory.hanimeHosts.any(
      (mirror) => host == mirror || host.endsWith('.$mirror'),
    );
    if (!isHanimeHost) return;
    final key = _cookieKey(host);
    final cacheKey = '$key:$targetValue';
    final existing = _desktopCookies[key];
    if (_lastSyncedLangKey == cacheKey &&
        existing != null &&
        _splitCookies(existing)[videoLanguageCookieName] == targetValue) {
      return;
    }
    _desktopCookies[key] = _mergeCookiesStatic(
      existing,
      '$videoLanguageCookieName=$targetValue',
    );
    _lastSyncedLangKey = cacheKey;
  }

  /// 查询某主机当前是否处于「代理 WAF/断连 → 直连 ECH 逃生」有效期内。
  static bool isProxyEscaped(String host) {
    final key = host.toLowerCase();
    final until = _proxyEscapeUntil[key];
    if (until == null) return false;
    if (until.isAfter(DateTime.now())) return true;
    _proxyEscapeUntil.remove(key);
    return false;
  }

  static void _markProxyEscape(String host) {
    _proxyEscapeUntil[host.toLowerCase()] = DateTime.now().add(_proxyEscapeTtl);
  }

  /// 查询某主机当前是否处于「直连 403 / CF 经代理验证 → 临时对齐系统代理」有效期内。
  static bool isDirectProxyFallback(String host) {
    final key = _cookieKey(host.toLowerCase());
    final until = _directProxyFallbackUntil[key];
    if (until == null) return false;
    if (until.isAfter(DateTime.now())) return true;
    _directProxyFallbackUntil.remove(key);
    return false;
  }

  static void _markDirectProxyFallback(String host) {
    final key = _cookieKey(host.toLowerCase());
    _directProxyFallbackUntil[key] = DateTime.now().add(
      _directProxyFallbackTtl,
    );
  }

  static void _clearDirectProxyFallback(String host) {
    _directProxyFallbackUntil.remove(_cookieKey(host.toLowerCase()));
  }

  static Future<String> _resolveSystemProxyRule() async {
    final override = debugSystemProxyResolver;
    if (override != null) return override();
    return WindowsHttpOverrides.systemProxy();
  }

  /// 在 WebView 完成 Cloudflare 质询并写回 `cf_clearance` 后调用。
  ///
  /// 桌面端 WebView2 始终遵循系统代理（见 `webview_environment.dart`）；
  /// 当用户主设置是「直连」而本机开启了系统代理时，WebView 拿到的 `cf_clearance`
  /// 绑定的是系统代理出口 IP，主通道继续走直连 ECH 会因出口 IP 不匹配立刻全站 403。
  /// 此处自动为该站群开启短期系统代理对齐窗口并重置原生连接池，消除验证后反复 403。
  static Future<bool> markCloudflareVerifiedViaWebView(String url) async {
    if (!_isDesktop) return false;
    final host = Uri.tryParse(url)?.host ?? '';
    if (host.isEmpty) return false;
    final overrides = HttpOverrides.current;
    if (overrides is! WindowsHttpOverrides || overrides.proxy != 'DIRECT') {
      return false;
    }
    final rule = await _resolveSystemProxyRule();
    if (rule == 'DIRECT') return false;
    _markDirectProxyFallback(host);
    NativeEchBridge.resetHttpPool();
    AppLogger.instance.info(
      'Cloudflare 验证经系统代理完成，主通道临时对齐系统代理出口（${_directProxyFallbackTtl.inMinutes} 分钟）host=$host',
      tag: 'net-h2',
    );
    return true;
  }

  /// 预热核心站点的 ECH 配置、Rust 原生 HTTP/2 长连接与真 ECH 节点测速。
  static Future<void> warmUpNativeH2Channel({
    required String baseUrl,
    required String dohPreset,
    required String dohCustomUrl,
    required String dohBootstrapIps,
    String customHosts = '',
    bool useBuiltInHosts = true,
  }) async {
    if (!NativeEchBridge.supportsHttp2) return;
    final uri = Uri.tryParse(baseUrl);
    final host =
        (uri != null && uri.host.isNotEmpty && EchHosts.isCoreDomain(uri.host))
            ? uri.host
            : 'hanime1.me';
    try {
      await AddressRanker.instance.ensureLoaded();
      final echConfig = await EchDoh.fetchConfigList(
        host,
        dohPreset: dohPreset,
        dohCustomUrl: dohCustomUrl,
        dohBootstrapIps: dohBootstrapIps,
        timeout: const Duration(seconds: 5),
      );
      if (echConfig == null) return;
      final ips = WindowsConnectionFactory.orderedCandidateIpsFor(
        host: host,
        useBuiltInHosts: useBuiltInHosts,
        customHosts: customHosts,
      );
      if (ips.isNotEmpty) {
        final pre = await NativeEchBridge.preconnect(
          host: host,
          ips: ips,
          port: 443,
          echConfig: echConfig,
          timeout: const Duration(seconds: 5),
          allowBadCert: useBuiltInHosts || customHosts.trim().isNotEmpty,
        );
        if (pre.ok && pre.winnerIp.isNotEmpty) {
          if (pre.milliseconds > 0) {
            AddressRanker.instance.recordSuccess(
              host,
              pre.winnerIp,
              Duration(milliseconds: pre.milliseconds),
            );
          }
          AppLogger.instance.info(
            'H2+ECH 预热完成 host=$host ip=${pre.winnerIp} ${pre.milliseconds}ms',
            tag: 'net-h2',
          );
        }
      }
      unawaited(
        WindowsConnectionFactory.warmUpEchCoreDomains(
          dohPreset: dohPreset,
          dohCustomUrl: dohCustomUrl,
          dohBootstrapIps: dohBootstrapIps,
          targetHost: host,
          customHosts: customHosts,
          useBuiltInHosts: useBuiltInHosts,
        ),
      );
    } catch (_) {}
  }

  /// 查询并改写已记忆的永久重定向（301/308）origin，省去后续请求重复吃一跳 RTT。
  static Uri applyPermanentOriginRedirect(Uri uri) {
    final targetOrigin = _permanentOriginRedirects[uri.origin];
    if (targetOrigin == null || targetOrigin == uri.origin) return uri;
    final target = Uri.tryParse(targetOrigin);
    if (target == null || target.host.isEmpty) return uri;
    return uri.replace(
      scheme: target.scheme,
      host: target.host,
      port: target.hasPort ? target.port : null,
    );
  }

  /// 记录整站级永久重定向（301/308 且路径一致，仅更换 origin）。
  static void recordPermanentOriginRedirect(Uri from, Uri to, int statusCode) {
    if (statusCode != HttpStatus.movedPermanently &&
        statusCode != HttpStatus.permanentRedirect) {
      return;
    }
    if (from.origin == to.origin) return;
    if (from.path != to.path) return;
    _permanentOriginRedirects[from.origin] = to.origin;
  }

  /// 仅供单元测试清空永久重定向记忆表。
  static void clearPermanentOriginRedirects() =>
      _permanentOriginRedirects.clear();

  /// Windows 端 WebView2 `CookieManager` 串行队列。
  ///
  /// `flutter_inappwebview_windows` 的 `createOrGetDefaultWebViewEnvironment`
  /// 在首次创建默认环境时会先赋值 `defaultEnvironment_` 再异步创建内部
  /// `webView_`；并发进入的第二路请求会直接拿半成品解引用空指针触发
  /// `0xC0000005` 闪退（issue #29）。将所有插件 Cookie 调用串行化即可杜绝该竞态。
  static Future<void> _webViewCookieQueue = Future<void>.value();

  /// 判断该地址是否需要从 WebView2 查询会话 Cookie。
  ///
  /// 独立静态媒体 CDN（如 `vdownload.hembed.com` / `1497203185.rsc.cdn77.org`）
  /// 仅靠签名查询串与 Referer 鉴权，不依赖站内会话；跳过 WebView2 查询既避免
  /// 启动/并发下载时无谓拉起 WebView2，也防止跨站泄露主站会话 Cookie。
  static bool shouldQueryWebViewCookies(String url) {
    final uri = Uri.tryParse(url);
    final host = uri?.host.toLowerCase() ?? '';
    if (host.isEmpty) return false;
    if (CdnHostRewriter.alternateHosts.containsKey(host) ||
        CdnHostRewriter.canonicalHosts.containsKey(host) ||
        host.endsWith('.hembed.com') ||
        host.endsWith('.rsc.cdn77.org')) {
      return false;
    }
    return true;
  }

  /// 将桌面端 WebView2 Cookie 通道调用严格串行化，避免底层并发空指针崩溃。
  static Future<T> serializeWebViewCookieOp<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _webViewCookieQueue = _webViewCookieQueue.catchError((Object _) {}).then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  /// 取「WebView 正在用的那个 WebView2 环境」。
  ///
  /// **必须和登录页/验证页共用一个环境，否则读写的是另一份 cookie 库。**
  /// `CookieManager.instance()` 不带参数时绑定的是 WebView2 的**默认环境**
  /// （数据目录在 exe 同目录），而登录页用的是带 `userDataFolder` 的自定义环境
  /// （数据目录在 `%APPDATA%\<产品名>\webview2`）。两者互不可见：
  /// 网页里登录成功后，应用按默认环境去读，读到的永远是空 —— 表现就是
  /// 「网页里明明登录成功、应用里永远是未登录」。
  final webview.WebViewEnvironment? Function()? _environment;

  webview.WebViewEnvironment? _cachedEnvironment;
  webview.CookieManager? _cachedCookieManager;

  Han1meHttpClient({webview.WebViewEnvironment? Function()? webViewEnvironment}) : _environment = webViewEnvironment;

  /// 作用在 WebView 那个环境上的 CookieManager（环境没就绪时退回默认实例）。
  webview.CookieManager _cookieManager() {
    final environment = _environment?.call();
    if (identical(environment, _cachedEnvironment) && _cachedCookieManager != null) return _cachedCookieManager!;
    _cachedEnvironment = environment;
    return _cachedCookieManager = environment == null
        ? webview.CookieManager.instance()
        : webview.CookieManager.instance(webViewEnvironment: environment);
  }

  /// hanime 站群专用的 UA：**故意不冒充浏览器**。
  ///
  /// Cloudflare 会拿 UA 和 TLS/HTTP 指纹对账：Dart 的 `HttpClient` 只会 HTTP/1.1、
  /// ClientHello 也跟 Chrome 完全不像，一旦 UA 声称是 Chrome（实测移动版和桌面版
  /// 都中招，`curl/8.4.0` 这类已知工具 UA 同样被拦），就判为伪装并回
  /// `403 you have been blocked`；反过来用自报家门的 UA（或不带 UA）则是 200。
  /// 2026-09-25 用同一 cookie、同一秒对 `https://hanime1.me/user/605056/likes` 实测：
  /// 移动 Chrome UA / 桌面 Chrome UA / `curl/8.4.0` 全部 403（len=5484），
  /// `Han1meWinPlus/1.1.24` 与不带 UA 都是 200 且拿到完整的 60 条收藏。
  static const selfIdentifiedUserAgent = 'Han1meWinPlus/1.1.24';

  /// 浏览器 UA —— 需要「像浏览器」的场景用：登录 / Cloudflare 校验的 WebView、
  /// 无头代取、播放器请求头，以及会校验 `navigator.userAgent` 的 AV 站点。
  ///
  /// 版本号**动态取自本机 WebView2 内核**（见 [BrowserUserAgent]），不写死：
  /// 写死的版本一旦与真实内核不符（内核 154、代码写 149），请求头与页面自报的
  /// 信息自相矛盾，会被判定成伪造浏览器，验证永远过不去。
  static String get browserUserAgent => BrowserUserAgent.value;

  /// 按目标主机挑 UA。
  ///
  /// 两套 UA 服务的是**两类不同的站点**，不能合并：
  /// - hanime 站群（`hanime1.*` 等）：靠 [selfIdentifiedUserAgent] 绕过「冒充浏览器」
  ///   判定 —— Dart 客户端的 TLS 指纹装不成 Chrome，用浏览器 UA 反而会被 403。
  /// - 其它主机（AV 源、图片 CDN、getchu…）：站点会校验页面内 `navigator.userAgent`，
  ///   必须用与 WebView 内核一致的 [browserUserAgent]。
  static String userAgentFor(String host) {
    for (final mirror in WindowsConnectionFactory.hanimeHosts) {
      if (host == mirror || host.endsWith('.$mirror')) return selfIdentifiedUserAgent;
    }
    return browserUserAgent;
  }

  /// 镜像主机（`hanime1.com` / `hanime1.me` / `hanimeone.me`）共用的 cookie 桶名。
  ///
  /// 三者是同一站点、登录态互通，必须共用一个桶：`hanime1.com` 会 301 到
  /// `hanime1.me`，而 Dart 的 `HttpClient` 把 `Cookie` 当敏感头、跨主机重定向时
  /// 直接丢弃（见 [_maxRedirects] 处注释）。若 jar 仍按精确 host 分桶，跳到 `.me`
  /// 后重算 cookie 就查不到 `.com` 存下的登录态，服务端返回匿名页面 ——
  /// 表现为「我的」页收藏/稍后观看全空、账号卡片显示「0 部影片」。
  static const _mirrorCookieKey = 'hanime1-mirrors';

  static String _cookieKey(String host) {
    for (final mirror in WindowsConnectionFactory.hanimeHosts) {
      if (host == mirror || host.endsWith('.$mirror')) return _mirrorCookieKey;
    }
    return host;
  }

  Future<void> saveCookies(String cookies, {String? url}) async {
    if (!_isDesktop) {
      await _channel.invokeMethod<void>('saveCookies', {'cookies': cookies, if (url != null) 'url': url});
      return;
    }
    final host = Uri.tryParse(url ?? '')?.host;
    if (host != null && host.isNotEmpty) {
      final key = _cookieKey(host);
      _desktopCookies[key] = _mergeCookies(_desktopCookies[key], cookies);
    }
  }

  Future<void> clearCookies({String? url}) async {
    if (!_isDesktop) {
      await _channel.invokeMethod<void>('clearCookies', {if (url != null) 'url': url});
      return;
    }
    final host = Uri.tryParse(url ?? '')?.host;
    if (host == null || host.isEmpty) {
      _desktopCookies.clear();
    } else {
      _desktopCookies.remove(_cookieKey(host));
    }
  }

  Future<String> webViewCookies(String url) async {
    if (!_isDesktop) return await _channel.invokeMethod<String>('webViewCookies', {'url': url}) ?? '';
    if (!shouldQueryWebViewCookies(url)) return '';
    try {
      return await serializeWebViewCookieOp(() async {
        final cookies = await _cookieManager().getCookies(url: webview.WebUri(url));
        final value = cookies.map((cookie) => '${cookie.name}=${cookie.value}').join('; ');
        if (value.isNotEmpty) await saveCookies(value, url: url);
        return value;
      });
    } catch (_) {
      final parsed = Uri.tryParse(url);
      return parsed == null ? '' : _cookiesFor(parsed);
    }
  }

  /// 从**多个候选地址**汇总 WebView 里的 cookie（后出现的覆盖先出现的同名项）。
  ///
  /// 为什么不能只查一个地址：WebView 登录完成后停在哪一跳并不确定 —— 站点可能落到
  /// `hanime1.me`、`www.hanime1.me` 或某个镜像域；而 `CookieManager.getCookies(url)`
  /// **只返回该 URL 作用域内的 cookie**。只查 `settings.resolvedBaseUrl` 时，一旦登录
  /// 后停留在别的域名上就什么都取不到，「网页里登录成功、应用里仍是未登录」。
  /// 参考实现 用 `getCookie(url.host)` 取当前页域名，上游 参考实现 则是把
  /// 当前页域名、设置域名、全部镜像域一起查 —— 这里采用后者，覆盖面最大。
  Future<String> webViewCookiesFor(Iterable<String> urls) async {
    final merged = <String, String>{};
    for (final url in urls) {
      final value = await webViewCookies(url);
      if (value.isEmpty) continue;
      for (final entry in _splitCookies(value).entries) {
        merged[entry.key] = entry.value;
      }
    }
    return merged.entries.map((entry) => '${entry.key}=${entry.value}').join('; ');
  }

  static Map<String, String> _splitCookies(String cookies) => {
        for (final part in cookies.split(';'))
          if (part.trim().isNotEmpty && part.contains('='))
            part.trim().split('=').first.trim(): part.trim().substring(part.trim().indexOf('=') + 1),
      };

  Future<void> clearWebViewCookies() async {
    if (!_isDesktop) {
      await _channel.invokeMethod<void>('clearWebViewCookies');
      return;
    }
    await serializeWebViewCookieOp(() => _cookieManager().deleteAllCookies());
    await clearCookies();
  }

  /// 清掉 WebView 里**某一个站点**的 cookie，其它站点原样保留。
  ///
  /// 登录页要的是「换一个账号登录」，所以必须先丢掉上一位用户的 `hanime1_session`，
  /// 否则站点直接回已登录页、根本不显示登录表单。但**不能**顺手清掉
  /// `cf_clearance`：它是 Cloudflare 给这台机器的通行证，与登录哪个账号无关。
  /// 用 [clearWebViewCookies] 或 `deleteAllCookies()` 会把 CF 凭证一并抹掉，
  /// 于是登录页一打开就撞上 CF 拦截，用户登录成功后跳转又被拦在首页前，
  /// 登录页根本收不到「已离开登录页」的信号（见 [LoginPage] 的保存时机），
  /// 结果就是「网页里明明登录成功、应用里永远是未登录」。
  ///
  /// 传给原生的**必须是绝对 URL**：`WebUri('hanime1.me/')`（裸主机加斜杠）解出来的
  /// `scheme` 与 `host` 都是空的，而 Windows 端的 `deleteCookies` 会拿这个串去调
  /// `Network.getCookies` —— 无效 URL 取回空列表，循环一次都不执行，**什么都没删，
  /// 却照样回调 `true`**。于是老会话一直在、登录页直接跳回已登录页，用户根本拿不到
  /// 表单；应用侧还继续拿旧会话请求，`saveCookie` 在检出 `id == null` 时抛错，
  /// 账号从不落盘 —— 这就是 issue #18 修复后仍然「登不进去」的原因。
  ///
  /// [keepMirror] 为真时只清 WebView 里的 cookie，内存镜像 [_desktopCookies] 原样留着。
  ///
  /// 「添加另一个账号」走的正是这条：登录页要的是干净会话，
  /// 但当前账号正靠内存镜像请求站点 —— 连镜像一起清，当前账号立刻掉线。
  /// 退出登录走的是另一个场景，它仍要连镜像一起清。
  Future<void> clearWebViewCookiesFor(String url, {bool keepMirror = false}) async {
    if (!_isDesktop) {
      await _channel.invokeMethod<void>('clearWebViewCookies');
      return;
    }
    final parsed = Uri.parse(url);
    final urls = webViewCookieUrlsFor(parsed);
    // **逐个 cookie 删，保留 Cloudflare 的凭证；而不是按域删掉整片。**
    //
    // 按域删（`deleteCookies(url:)`）会把该域上的 `cf_clearance` 一起抹掉，那是
    // Cloudflare 给这台机器的通行证、与登录哪个账号无关；丢了它登录页立刻被 CF
    // 挡住（回归 issue #18）。
    //
    // 这里**不按名字白名单删** —— 会话 cookie 叫什么由站点决定（改版就可能变），
    // 写死名字迟早会漏。改成「读出来、只留 CF 的、其余全删」：判据只有一条，
    // 就是 Cloudflare 的前缀，不依赖对站点实现的猜测。
    await serializeWebViewCookieOp(() async {
      for (final target in urls) {
        List<webview.Cookie> cookies;
        try {
          cookies = await _cookieManager().getCookies(url: target);
        } catch (_) {
          continue;
        }
        for (final cookie in cookies) {
          if (_isCloudflareCookie(cookie.name)) continue;
          try {
            await _cookieManager().deleteCookie(
              url: target,
              name: cookie.name,
              path: cookie.path ?? '/',
              domain: cookie.domain,
            );
          } catch (_) {
            // 单个 cookie 删不掉不该让整个登录流程失败。
          }
        }
      }
    });
    if (keepMirror) return;
    // 内存镜像也一起清（`deleteCookie` 不会同步到 [_desktopCookies]）。
    // 键必须走 [_cookieKey]：镜像域在镜像里统一存在 `hanime1-mirrors` 这一个桶下，
    // 拿裸主机名去 remove 永远删不到东西，旧会话会被一直重放。
    //
    // 这里只能整桶丢掉：桶里存的是拼好的 `k=v; k=v` 串，没有按名拆分的粒度。
    // 代价是 Dart 侧那份 CF 凭证也没了，但下一轮请求会重新学习
    // （[Han1meHttpClient] 每次响应都会 `_saveResponseCookies`），不影响可用性。
    for (final target in urls) {
      _desktopCookies.remove(_cookieKey(target.host));
    }
  }

  /// 是否是 Cloudflare 的凭证 cookie（`cf_clearance` / `cf_chl_*` 等）。
  ///
  /// 这些与「登录了哪个账号」无关，是 Cloudflare 发给这台机器的通行证，
  /// 清登录态时必须留着 —— 丢了它登录页自己就会被 CF 挡住（issue #18）。
  static bool _isCloudflareCookie(String name) => name.toLowerCase().startsWith('cf_');

  Future<void> setNetworkSettings({required bool useBuiltInHosts, required bool useDoh, required String dohPreset, required String dohCustomUrl, required String dohBootstrapIps, required int dohTimeoutSeconds, String proxyMode = 'direct', String customProxy = '', bool useAddressRanking = true, String customHosts = '', bool useEch = true}) async {
    // 地址优选器是全局单例（连接工厂在同步路径上要用它排序），设置在这里统一下发。
    AddressRanker.instance.enabled = useAddressRanking;
    // 图片 CDN 备用域名改写在直连且开启内置 Hosts 或 ECH 时生效，走代理时保持原域名。
    CdnHostRewriter.enabled = CdnHostRewriter.shouldEnable(
      useBuiltInHosts: useBuiltInHosts,
      useEch: useEch,
      proxyMode: proxyMode,
    );
    if (_isDesktop) {
      // 用户显式应用网络设置时先清 5s 系统代理缓存，避免刚改完系统代理被误判为无变化跳过。
      WindowsHttpOverrides.invalidateSystemProxyCache();
      final rule = await WindowsHttpOverrides.resolveRule(mode: proxyMode, custom: customProxy);
      final current = HttpOverrides.current;
      if (current is WindowsHttpOverrides &&
          current.proxy == rule &&
          current.useBuiltInHosts == useBuiltInHosts &&
          current.useDoh == useDoh &&
          current.dohPreset == dohPreset &&
          current.dohCustomUrl == dohCustomUrl &&
          current.dohBootstrapIps == dohBootstrapIps &&
          current.dohTimeoutSeconds == dohTimeoutSeconds &&
          current.customHosts == customHosts &&
          current.useEch == useEch) {
        return;
      }
      EchDoh.invalidateAll();
      WindowsConnectionFactory.invalidateDohCache();
      _proxyEscapeUntil.clear();
      _directProxyFallbackUntil.clear();
      NativeEchBridge.resetHttpPool();
      _resetSharedClient();
      _resetSystemProxyClient();
      LocalMediaProxy.instance.resetHttpClient();
      HttpOverrides.global = WindowsHttpOverrides(
        proxy: rule,
        useBuiltInHosts: useBuiltInHosts,
        useDoh: useDoh,
        dohPreset: dohPreset,
        dohCustomUrl: dohCustomUrl,
        dohBootstrapIps: dohBootstrapIps,
        dohTimeoutSeconds: dohTimeoutSeconds,
        customHosts: customHosts,
        useEch: useEch,
      );
      return;
    }
    EchDoh.invalidateAll();
    await _channel.invokeMethod<void>('setNetworkSettings', {'useBuiltInHosts': useBuiltInHosts, 'useDoh': useDoh, 'dohPreset': dohPreset, 'dohCustomUrl': dohCustomUrl, 'dohBootstrapIps': dohBootstrapIps, 'dohTimeoutSeconds': dohTimeoutSeconds});
  }

  /// 当前存着的、发给 [url] 时会带上的 cookie，拼成请求头里用的那一行。
  ///
  /// 登录接口提交成功后会话 cookie 就已经存进来了。直连登录没有网页可以采集，要靠这个把会话交给账号管理去保存。
  String cookiesFor(String url) => _cookiesFor(Uri.parse(url));

  Future<bool> hasCookie(String url, String name) async => _isDesktop ? _cookiesFor(Uri.parse(url)).split(';').any((cookie) => cookie.trim().split('=').first.toLowerCase() == name.toLowerCase()) : await _channel.invokeMethod<bool>('hasCookie', {'url': url, 'name': name}) ?? false;

  /// [followRedirects] 为 false 时不自动跟随重定向（只对桌面端生效：移动端走原生实现，
  /// 仍是自动跟随）。给 KVS 系站点用：它们会把非 ASCII 的 slug 以原始 UTF-8
  /// 字节写进 `Location`，而 HTTP 头按规范是 Latin-1，Dart 解出来是乱码，
  /// 自动跟随会一直拿到同一个 301（最后报 Redirect loop detected）。
  Future<Han1meHttpResponse> get(String url, {String? responseCharset, Map<String, String>? headers, bool followRedirects = true}) =>
      _request(url, responseCharset: responseCharset, headers: headers, followRedirects: followRedirects);

  Future<void> download(String url, String path) async {
    if (!_isDesktop) {
      await _channel.invokeMethod<void>('download', {'url': url, 'path': path});
      return;
    }
    // 下载要自己独占一条连接：结束时 `close(force: true)`，不能关掉共享实例。
    final client = _newDesktopClient();
    try {
      final request = await client
          .getUrl(Uri.parse(url))
          .timeout(_requestTimeout);
      request.headers.set(HttpHeaders.userAgentHeader, userAgentFor(request.uri.host));
      final cookie = _cookiesFor(request.uri);
      if (cookie.isNotEmpty) request.headers.set(HttpHeaders.cookieHeader, cookie);
      final response = await request.close().timeout(_requestTimeout);
      if (response.statusCode < 200 || response.statusCode >= 300) throw HttpException('Download failed: HTTP ${response.statusCode}', uri: request.uri);
      final output = File(path);
      await output.parent.create(recursive: true);
      final sink = output.openWrite();
      try {
        await response.timeout(const Duration(seconds: 30)).pipe(sink);
      } catch (_) {
        await sink.close().catchError((Object _) {});
        rethrow;
      }
      _saveResponseCookies(request.uri, response.cookies);
    } finally {
      client.close(force: true);
    }
  }

  Future<Han1meHttpResponse> post(String url, Map<String, String> data, {Map<String, String>? headers, String? responseCharset}) =>
      _request(url, method: 'POST', data: data, headers: headers, responseCharset: responseCharset);

  Future<Han1meHttpResponse> delete(String url, Map<String, String> data, {Map<String, String>? headers, bool json = false}) =>
      _request(url, method: 'DELETE', data: data, headers: headers, json: json);

  Future<Han1meHttpResponse> _request(String url, {String methodName = 'request', String method = 'GET', Map<String, String>? data, Map<String, String>? headers, String? responseCharset, bool json = false, bool followRedirects = true}) async {
    if (_isDesktop) return _desktopRequest(url, method: method, data: data, headers: headers, responseCharset: responseCharset, json: json, followRedirects: followRedirects);
    final response = await _channel.invokeMethod<dynamic>(methodName, {
      'url': url,
      'method': method,
      if (data != null) 'data': data,
        if (headers != null) 'headers': headers,
        if (responseCharset != null) 'responseCharset': responseCharset,
      if (json) 'json': true,
    });
    final result = Map<Object?, Object?>.from(response as Map);
    return Han1meHttpResponse(
      statusCode: result['statusCode']! as int,
      body: result['body']! as String,
      url: result['url']! as String,
      headers: Map<String, List<String>>.fromEntries(
        Map<Object?, Object?>.from(result['headers']! as Map).entries.map(
          (entry) => MapEntry(entry.key! as String, List<String>.from(entry.value! as List)),
        ),
      ),
    );
  }

  /// Dart 的 `HttpClient` 把 `Cookie` 当敏感头，跨主机重定向时**直接丢弃**
  /// （`_http/http_impl.dart` 的 `shouldCopyHeaderOnRedirect` 只允许同源复制 cookie），
  /// 而镜像站正是靠 `hanime1.com` → `hanime1.me` 这类跨主机 301 互相跳转：
  /// 第二跳变成匿名请求，服务端于是回一个**新的匿名会话**（`Set-Cookie`），
  /// 覆盖掉真正的登录态 —— 表现为「我的」页收藏/稍后观看全空、账号卡片「0 部影片」。
  /// 所以这里自己走重定向：每一跳都按目标 host 重新算 cookie，与浏览器行为一致。
  static const _maxRedirects = 5;

  /// 自己判断是否重定向，不用 `HttpClientResponse.isRedirect`：后者是**按请求方法**
  /// 分流的（`http_impl.dart` 里 GET/HEAD 认 301/302/303/307/308，而 POST 只认 303），
  /// 于是 POST 收到 301/302 时它返回 false，重定向不会被跟进、cookie 也不会重算。
  static bool _isRedirectStatus(int statusCode) =>
      statusCode == HttpStatus.movedPermanently ||
      statusCode == HttpStatus.found ||
      statusCode == HttpStatus.seeOther ||
      statusCode == HttpStatus.temporaryRedirect ||
      statusCode == HttpStatus.permanentRedirect;

  /// 整条桌面端请求链的总时限。
  ///
  /// 只设 `connectionTimeout` 是不够的：那个只管「TCP 连上要多久」，一旦连上之后
  /// 服务端迟迟不回包（TLS 握手卡住、慢速滴流），`request.close()` 与
  /// `response.fold()` 会一直挂着 —— 界面永远停在转圈，而且一行日志都不会有。
  /// 实测 www.getchu.com 的备用地址出现过 TLS 握手卡 21 秒，没有这层兜底就是整页等死。
  static const Duration _requestTimeout = Duration(seconds: 30);

  static bool _isCloudflareHardBlock(int statusCode, String body) =>
      statusCode == HttpStatus.forbidden &&
      body.contains('Attention Required') &&
      !body.contains('Just a moment');

  Future<Han1meHttpResponse> _desktopRequest(String url, {required String method, Map<String, String>? data, Map<String, String>? headers, String? responseCharset, required bool json, bool followRedirects = true}) async {
    final initialUri = followRedirects
        ? applyPermanentOriginRedirect(Uri.parse(url))
        : Uri.parse(url);
    final overrides = HttpOverrides.current;
    final canUseNativeH2 =
        overrides is WindowsHttpOverrides &&
        NativeEchBridge.supportsHttp2 &&
        initialUri.isScheme('https') &&
        EchHosts.isCoreDomain(initialUri.host);

    // 0. 直连模式下若近期因 403 或 WebView CF 验证触发过系统代理出口对齐，优先走系统代理。
    // 若系统代理中途被关闭或连接失败，自动清掉对齐标记并回落原直连 ECH 通道。
    if (overrides is WindowsHttpOverrides &&
        overrides.proxy == 'DIRECT' &&
        isDirectProxyFallback(initialUri.host)) {
      final sysRule = await _resolveSystemProxyRule();
      if (sysRule != 'DIRECT') {
        try {
          return await _runSystemProxyHops(
            proxyRule: sysRule,
            url: url,
            method: method,
            data: data,
            headers: headers,
            responseCharset: responseCharset,
            json: json,
            followRedirects: followRedirects,
          ).timeout(_requestTimeout);
        } catch (error) {
          _clearDirectProxyFallback(initialUri.host);
          _resetSystemProxyClient();
          AppLogger.instance.warning(
            '系统代理对齐通道异常，自动恢复直连 ECH host=${initialUri.host} err=$error',
            tag: 'net-h2',
          );
        }
      } else {
        _clearDirectProxyFallback(initialUri.host);
      }
    }

    // 1. 直连开启 ECH，或代理模式因 WAF/断连进入直连逃生期时，优先走 Rust 原生 HTTP/2 + ECH + Brotli 主通道。
    if (canUseNativeH2 &&
        ((overrides.proxy == 'DIRECT' && overrides.useEch) ||
            isProxyEscaped(initialUri.host))) {
      try {
        final nativeRes = await _runNativeH2EchHops(
          overrides: overrides,
          url: url,
          method: method,
          data: data,
          headers: headers,
          responseCharset: responseCharset,
          json: json,
          followRedirects: followRedirects,
        ).timeout(_requestTimeout);
        if (nativeRes != null) {
          // 直连 H2+ECH 换 IP 重试后仍被 Cloudflare 403 拦截时，若本机存在可用系统代理，
          // 尝试经系统代理自动自愈（避免本机宽带出口 IP 被 CF 拦截时整站不可用）。
          if (nativeRes.statusCode == HttpStatus.forbidden &&
              overrides.proxy == 'DIRECT' &&
              (method == 'GET' || method == 'HEAD')) {
            final recovered = await _tryDirectSystemProxyFallback(
              url: url,
              method: method,
              data: data,
              headers: headers,
              responseCharset: responseCharset,
              json: json,
              followRedirects: followRedirects,
              host: initialUri.host,
            );
            if (recovered != null) return recovered;
          }
          return nativeRes;
        }
      } on TimeoutException {
        throw HttpException(
          'Request timed out after ${_requestTimeout.inSeconds}s',
          uri: Uri.parse(url),
        );
      } catch (_) {
        // 原生通道不可用时平滑回落 Dart 通道，不阻断页面访问。
      }
    }

    final client = _desktopClient();
    final canProxyEscape =
        canUseNativeH2 && overrides.proxy != 'DIRECT' && overrides.useEch;
    try {
      final response = await _runHops(
        client,
        url,
        method: method,
        data: data,
        headers: headers,
        responseCharset: responseCharset,
        json: json,
        followRedirects: followRedirects,
      ).timeout(_requestTimeout);

      // 2. 代理出口被 Cloudflare WAF 硬封锁（403 Attention Required）时自动切原生直连 ECH 逃生。
      if (canProxyEscape &&
          _isCloudflareHardBlock(response.statusCode, response.body)) {
        AppLogger.instance.warning(
          '代理访问 ${initialUri.host} 被 Cloudflare 硬封锁，切换原生直连 ECH+H2 逃生',
          tag: 'net-h2',
        );
        final escaped = await _tryNativeEscape(
          overrides: overrides,
          url: url,
          method: method,
          data: data,
          headers: headers,
          responseCharset: responseCharset,
          json: json,
          followRedirects: followRedirects,
          host: initialUri.host,
        );
        if (escaped != null) return escaped;
      }

      // 3. 直连模式（关闭 ECH 或原生通道回落后）核心站点收到 403 且本机开着系统代理时尝试自愈。
      if (overrides is WindowsHttpOverrides &&
          overrides.proxy == 'DIRECT' &&
          response.statusCode == HttpStatus.forbidden &&
          (method == 'GET' || method == 'HEAD') &&
          EchHosts.isCoreDomain(initialUri.host)) {
        final recovered = await _tryDirectSystemProxyFallback(
          url: url,
          method: method,
          data: data,
          headers: headers,
          responseCharset: responseCharset,
          json: json,
          followRedirects: followRedirects,
          host: initialUri.host,
        );
        if (recovered != null) return recovered;
      }
      return response;
    } on TimeoutException {
      if (canProxyEscape && (method == 'GET' || method == 'HEAD')) {
        final escaped = await _tryNativeEscape(
          overrides: overrides,
          url: url,
          method: method,
          data: data,
          headers: headers,
          responseCharset: responseCharset,
          json: json,
          followRedirects: followRedirects,
          host: initialUri.host,
        );
        if (escaped != null) return escaped;
      }
      // 超时的这条链还挂在 socket 上，但**不能**再 `close(force: true)` 了：
      // [client] 现在是全应用复用的那个实例，关掉会把其它在途请求一起掐断。
      // 及时返回给上层，挂着的连接交给 `idleTimeout` 回收。
      throw HttpException('Request timed out after ${_requestTimeout.inSeconds}s', uri: Uri.parse(url));
    } on SocketException {
      if (canProxyEscape && (method == 'GET' || method == 'HEAD')) {
        final escaped = await _tryNativeEscape(
          overrides: overrides,
          url: url,
          method: method,
          data: data,
          headers: headers,
          responseCharset: responseCharset,
          json: json,
          followRedirects: followRedirects,
          host: initialUri.host,
        );
        if (escaped != null) return escaped;
      }
      rethrow;
    } on HandshakeException {
      if (canProxyEscape && (method == 'GET' || method == 'HEAD')) {
        final escaped = await _tryNativeEscape(
          overrides: overrides,
          url: url,
          method: method,
          data: data,
          headers: headers,
          responseCharset: responseCharset,
          json: json,
          followRedirects: followRedirects,
          host: initialUri.host,
        );
        if (escaped != null) return escaped;
      }
      rethrow;
    } on HttpException {
      if (canProxyEscape && (method == 'GET' || method == 'HEAD')) {
        final escaped = await _tryNativeEscape(
          overrides: overrides,
          url: url,
          method: method,
          data: data,
          headers: headers,
          responseCharset: responseCharset,
          json: json,
          followRedirects: followRedirects,
          host: initialUri.host,
        );
        if (escaped != null) return escaped;
      }
      rethrow;
    }
  }

  Future<Han1meHttpResponse?> _tryNativeEscape({
    required WindowsHttpOverrides overrides,
    required String url,
    required String method,
    Map<String, String>? data,
    Map<String, String>? headers,
    String? responseCharset,
    required bool json,
    required bool followRedirects,
    required String host,
  }) async {
    try {
      final escaped = await _runNativeH2EchHops(
        overrides: overrides,
        url: url,
        method: method,
        data: data,
        headers: headers,
        responseCharset: responseCharset,
        json: json,
        followRedirects: followRedirects,
      ).timeout(_requestTimeout);
      if (escaped != null &&
          !_isCloudflareHardBlock(escaped.statusCode, escaped.body)) {
        _markProxyEscape(host);
        return escaped;
      }
    } catch (_) {}
    return null;
  }

  Future<Han1meHttpResponse?> _runNativeH2EchHops({
    required WindowsHttpOverrides overrides,
    required String url,
    required String method,
    Map<String, String>? data,
    Map<String, String>? headers,
    String? responseCharset,
    required bool json,
    required bool followRedirects,
  }) async {
    var currentMethod = method;
    var currentUri = followRedirects
        ? applyPermanentOriginRedirect(Uri.parse(url))
        : Uri.parse(url);
    var sendBody = data != null;
    final allowBadCert =
        overrides.useBuiltInHosts || overrides.customHosts.trim().isNotEmpty;

    for (var hop = 0; ; hop++) {
      if (!currentUri.isScheme('https') ||
          !EchHosts.isCoreDomain(currentUri.host)) {
        // 跳转到非核心站点时无缝切回 Dart 通道续跑，不丢前几跳写入的 Cookie。
        return _runHops(
          _desktopClient(),
          currentUri.toString(),
          method: currentMethod,
          data: sendBody ? data : null,
          headers: headers,
          responseCharset: responseCharset,
          json: json,
          followRedirects: followRedirects,
        );
      }

      var echConfig = await EchDoh.fetchConfigList(
        currentUri.host,
        dohPreset: overrides.dohPreset,
        dohCustomUrl: overrides.dohCustomUrl,
        dohBootstrapIps: overrides.dohBootstrapIps,
        timeout: AddressRanker.probeTimeout,
      );
      if (echConfig == null) return null;

      final ips = WindowsConnectionFactory.orderedCandidateIpsFor(
        host: currentUri.host,
        useBuiltInHosts: overrides.useBuiltInHosts || overrides.proxy != 'DIRECT',
        customHosts: overrides.customHosts,
      );
      if (ips.isEmpty) return null;

      // 构造请求头与请求体。
      final headerMap = <String, String>{};
      headerMap['user-agent'] = userAgentFor(currentUri.host);
      final cookie = _cookiesFor(currentUri);
      if (cookie.isNotEmpty) headerMap['cookie'] = cookie;
      headers?.forEach((k, v) {
        headerMap[k.toLowerCase()] = v;
      });
      Uint8List bodyBytes;
      if (data != null && sendBody) {
        if (json) {
          headerMap['content-type'] = 'application/json';
          bodyBytes = Uint8List.fromList(utf8.encode(jsonEncode(data)));
        } else {
          headerMap['content-type'] =
              'application/x-www-form-urlencoded; charset=utf-8';
          final form = data.entries
              .map(
                (entry) =>
                    '${Uri.encodeQueryComponent(entry.key)}=${Uri.encodeQueryComponent(entry.value)}',
              )
              .join('&');
          bodyBytes = Uint8List.fromList(utf8.encode(form));
        }
      } else {
        bodyBytes = Uint8List(0);
      }

      final reqHeaders = <(String, String)>[
        for (final entry in headerMap.entries) (entry.key, entry.value),
      ];
      final port = currentUri.hasPort ? currentUri.port : 443;

      final tried403Ips = <String>{};
      var candidateIps = List<String>.from(ips);
      var forbiddenRetries = 0;

      Future<NativeEchHttpResult> sendNative(List<String> targetIps) async {
        var res = await NativeEchBridge.httpRequest(
          method: currentMethod,
          url: currentUri.toString(),
          host: currentUri.host,
          port: port,
          ips: targetIps,
          headers: reqHeaders,
          body: bodyBytes,
          echConfig: echConfig!,
          timeout: _requestTimeout,
          allowBadCert: allowBadCert,
        );
        if (!res.ok && res.echRejected) {
          final refreshed = await EchDoh.fetchConfigList(
            currentUri.host,
            dohPreset: overrides.dohPreset,
            dohCustomUrl: overrides.dohCustomUrl,
            dohBootstrapIps: overrides.dohBootstrapIps,
            timeout: AddressRanker.probeTimeout,
            bypassCache: true,
          );
          if (refreshed != null) {
            echConfig = refreshed;
            res = await NativeEchBridge.httpRequest(
              method: currentMethod,
              url: currentUri.toString(),
              host: currentUri.host,
              port: port,
              ips: targetIps,
              headers: reqHeaders,
              body: bodyBytes,
              echConfig: echConfig!,
              timeout: _requestTimeout,
              allowBadCert: allowBadCert,
            );
          }
        }
        return res;
      }

      var result = await sendNative(candidateIps);
      final canRetry403 = currentMethod == 'GET' || currentMethod == 'HEAD';

      // 边缘 IP 返回 403 时，严禁把该 IP 记为成功节点；驱逐该 IP、清空旧 H2 连接池并换备用 IP 重试。
      while (result.ok && result.statusCode == HttpStatus.forbidden) {
        if (result.winnerIp.isNotEmpty) {
          tried403Ips.add(result.winnerIp);
          AddressRanker.instance.recordFailure(currentUri.host, result.winnerIp);
          NativeEchBridge.resetHttpPool();
        }
        if (result.winnerIp.isEmpty ||
            !canRetry403 ||
            forbiddenRetries >= _maxForbiddenIpRetries) {
          break;
        }
        candidateIps = candidateIps
            .where((ip) => !tried403Ips.contains(ip))
            .toList(growable: false);
        if (candidateIps.isEmpty) break;
        forbiddenRetries++;
        AppLogger.instance.warning(
          'H2+ECH 节点 ${result.winnerIp} 返回 403，换备用节点重试 ($forbiddenRetries/$_maxForbiddenIpRetries) host=${currentUri.host}',
          tag: 'net-h2',
        );
        result = await sendNative(candidateIps);
      }

      if (!result.ok) {
        AppLogger.instance.debug(
          'H2+ECH 回落 Dart 通道 host=${currentUri.host} err=${result.error}',
          tag: 'net-h2',
        );
        if (hop > 0) {
          return _runHops(
            _desktopClient(),
            currentUri.toString(),
            method: currentMethod,
            data: sendBody ? data : null,
            headers: headers,
            responseCharset: responseCharset,
            json: json,
            followRedirects: followRedirects,
          );
        }
        return null;
      }

      if (result.statusCode != HttpStatus.forbidden &&
          result.connectMs > 0 &&
          result.winnerIp.isNotEmpty) {
        AddressRanker.instance.recordSuccess(
          currentUri.host,
          result.winnerIp,
          Duration(milliseconds: result.connectMs),
        );
      }
      if (!result.reused) {
        AppLogger.instance.info(
          '$currentMethod ${currentUri.path} -> ${result.statusCode} '
          '[${result.protocol} ip=${result.winnerIp} conn=${result.connectMs}ms total=${result.totalMs}ms]',
          tag: 'net-h2',
        );
      } else {
        AppLogger.instance.debug(
          '$currentMethod ${currentUri.path} -> ${result.statusCode} '
          '[${result.protocol}/reused ip=${result.winnerIp} total=${result.totalMs}ms]',
          tag: 'net-h2',
        );
      }

      await _saveRawSetCookies(currentUri, result.headers['set-cookie']);
      final locationHeaders = result.headers['location'];
      final location =
          (locationHeaders != null && locationHeaders.isNotEmpty)
              ? locationHeaders.first
              : null;
      if (followRedirects &&
          _isRedirectStatus(result.statusCode) &&
          location != null &&
          hop < _maxRedirects) {
        if (result.statusCode == HttpStatus.seeOther ||
            ((result.statusCode == HttpStatus.movedPermanently ||
                    result.statusCode == HttpStatus.found) &&
                currentMethod == 'POST')) {
          currentMethod = 'GET';
          sendBody = false;
        }
        final nextUri = currentUri.resolve(location);
        recordPermanentOriginRedirect(currentUri, nextUri, result.statusCode);
        currentUri = nextUri;
        continue;
      }

      return Han1meHttpResponse(
        statusCode: result.statusCode,
        body: _decode(result.bodyBytes, responseCharset),
        headers: result.headers,
        url: currentUri.toString(),
      );
    }
  }

  Future<Han1meHttpResponse?> _tryDirectSystemProxyFallback({
    required String url,
    required String method,
    Map<String, String>? data,
    Map<String, String>? headers,
    String? responseCharset,
    required bool json,
    required bool followRedirects,
    required String host,
  }) async {
    final rule = await _resolveSystemProxyRule();
    if (rule == 'DIRECT') return null;
    try {
      final response = await _runSystemProxyHops(
        proxyRule: rule,
        url: url,
        method: method,
        data: data,
        headers: headers,
        responseCharset: responseCharset,
        json: json,
        followRedirects: followRedirects,
      ).timeout(_requestTimeout);
      if (response.statusCode != HttpStatus.forbidden) {
        _markDirectProxyFallback(host);
        AppLogger.instance.info(
          '直连 403 自动切换系统代理恢复成功（${_directProxyFallbackTtl.inMinutes} 分钟）host=$host status=${response.statusCode}',
          tag: 'net-h2',
        );
        return response;
      }
    } catch (_) {
      // 系统代理不可用时保留原 403 响应，不遮蔽错误。
    }
    return null;
  }

  Future<Han1meHttpResponse> _runSystemProxyHops({
    required String proxyRule,
    required String url,
    required String method,
    Map<String, String>? data,
    Map<String, String>? headers,
    String? responseCharset,
    required bool json,
    required bool followRedirects,
  }) {
    final override = debugSystemProxyRequestOverride;
    if (override != null) {
      return override(
        url: url,
        method: method,
        data: data,
        headers: headers,
        responseCharset: responseCharset,
        json: json,
        followRedirects: followRedirects,
        proxyRule: proxyRule,
      );
    }
    final client = _getSystemProxyClient(proxyRule);
    return _runHops(
      client,
      url,
      method: method,
      data: data,
      headers: headers,
      responseCharset: responseCharset,
      json: json,
      followRedirects: followRedirects,
    );
  }

  HttpClient _getSystemProxyClient(String rule) {
    if (_systemProxyClient != null && _systemProxyClientRule == rule) {
      return _systemProxyClient!;
    }
    _systemProxyClient?.close(force: false);
    _systemProxyClientRule = rule;
    return _systemProxyClient = _newDesktopClient()
      ..findProxy = (_) => rule;
  }

  static void _resetSystemProxyClient() {
    _systemProxyClient?.close(force: false);
    _systemProxyClient = null;
    _systemProxyClientRule = null;
  }

  Future<void> _saveRawSetCookies(Uri uri, List<String>? rawHeaders) async {
    if (rawHeaders == null || rawHeaders.isEmpty) return;
    final pairs = <String>[];
    for (final raw in rawHeaders) {
      final first = raw.split(';').first.trim();
      if (first.contains('=')) pairs.add(first);
    }
    if (pairs.isNotEmpty) {
      await saveCookies(pairs.join('; '), url: uri.toString());
    }
  }

  Future<Han1meHttpResponse> _runHops(HttpClient client, String url, {required String method, Map<String, String>? data, Map<String, String>? headers, String? responseCharset, required bool json, bool followRedirects = true}) async {
    var currentMethod = method;
    var currentUri = followRedirects
        ? applyPermanentOriginRedirect(Uri.parse(url))
        : Uri.parse(url);
    var sendBody = data != null;
    var retriedTransient = false;
    for (var hop = 0; ; hop++) {
      try {
        final request = await client.openUrl(currentMethod, currentUri);
        // 重定向由下面手动处理，原因见 [_maxRedirects] 的注释：交给 Dart 会丢 cookie。
        request.followRedirects = false;
        request.headers.set(HttpHeaders.userAgentHeader, userAgentFor(currentUri.host));
        final cookie = _cookiesFor(currentUri);
        if (cookie.isNotEmpty) request.headers.set(HttpHeaders.cookieHeader, cookie);
        headers?.forEach(request.headers.set);
        if (data != null && sendBody) {
          if (json) {
            request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
            request.write(jsonEncode(data));
          } else {
            request.headers.contentType = ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
            request.write(data.entries.map((entry) => '${Uri.encodeQueryComponent(entry.key)}=${Uri.encodeQueryComponent(entry.value)}').join('&'));
          }
        }
        final response = await request.close();
        _saveResponseCookies(currentUri, response.cookies);
        final location = response.headers.value(HttpHeaders.locationHeader);
        if (followRedirects && _isRedirectStatus(response.statusCode) && location != null && hop < _maxRedirects) {
          await response.drain<void>();
          // 303 一律转 GET；301/302 按惯例只把 POST 转 GET（保住 DELETE 等语义）；
          // 307/308 保持方法并重发 body。
          if (response.statusCode == HttpStatus.seeOther ||
              ((response.statusCode == HttpStatus.movedPermanently || response.statusCode == HttpStatus.found) && currentMethod == 'POST')) {
            currentMethod = 'GET';
            sendBody = false;
          }
          final nextUri = currentUri.resolve(location);
          recordPermanentOriginRedirect(currentUri, nextUri, response.statusCode);
          currentUri = nextUri;
          continue;
        }
        final builder = BytesBuilder(copy: false);
        await for (final chunk in response) {
          builder.add(chunk);
        }
        final bytes = builder.takeBytes();
        final responseHeaders = <String, List<String>>{};
        response.headers.forEach((name, values) => responseHeaders[name] = values);
        return Han1meHttpResponse(statusCode: response.statusCode, body: _decode(bytes, responseCharset), headers: responseHeaders, url: currentUri.toString());
      } on HttpException {
        if (!retriedTransient &&
            hop == 0 &&
            (currentMethod == 'GET' || currentMethod == 'HEAD')) {
          retriedTransient = true;
          hop--;
          continue;
        }
        rethrow;
      } on SocketException {
        if (!retriedTransient &&
            hop == 0 &&
            (currentMethod == 'GET' || currentMethod == 'HEAD')) {
          retriedTransient = true;
          hop--;
          continue;
        }
        rethrow;
      }
    }
  }


  String _decode(List<int> bytes, String? charset) {
    if (charset?.toLowerCase() case 'euc-jp' || 'euc_jp') return eucJp.decode(bytes);
    return Encoding.getByName(charset ?? 'utf-8')?.decode(bytes) ?? utf8.decode(bytes, allowMalformed: true);
  }

  /// 全应用复用的 HttpClient。
  ///
  /// 原来每个请求 `HttpClient()` 新建、用完 `close(force: true)`，连接零复用：
  /// 经代理时每个请求都要重走 TCP + CONNECT + TLS 握手。实测应用内单个请求
  /// 0.6–7 秒，而同一页面在浏览器里 0.3 秒就够 —— 浏览器快的最主要一条就是
  // 必须 static：`Han1meHttpClient()` 是普通构造，调用方每处都在 new。
  // 非 static 时初始化阶段设好的客户端会留在临时对象上、随即被丢弃，请求对象
  // 拿到的永远是 null —— 连接复用会静默失效。
  static HttpClient? _sharedClient;

  HttpClient _desktopClient() => _sharedClient ??= _newDesktopClient();

  /// 需要独占连接的场景（下载大文件）用它：下载结束要 `close`，不能关共享实例。
  HttpClient _newDesktopClient() => HttpClient()
    ..idleTimeout = const Duration(seconds: 45)
    ..maxConnectionsPerHost = 10;

  /// 网络设置（代理 / Hosts / DoH）变了，旧实例绑着旧规则，必须重建。
  /// 测试用：清掉跨用例共享的连接。
  ///
  /// 改成 static 之后，同一个测试文件里多个用例会复用上一个用例建立的连接，
  /// 而那个连接指向的是已经关掉的本地测试服务器。
  static void resetConnectionsForTesting() {
    _sharedClient?.close(force: true);
    _sharedClient = null;
    _resetSystemProxyClient();
    _proxyEscapeUntil.clear();
    _directProxyFallbackUntil.clear();
    debugSystemProxyResolver = null;
    debugSystemProxyRequestOverride = null;
  }

  void _resetSharedClient() {
    _sharedClient?.close(force: true);
    _sharedClient = null;
  }

  String _cookiesFor(Uri uri) {
    final key = _cookieKey(uri.host);
    final value = _desktopCookies[key];
    if (value != null) return value;
    // 非镜像主机（图片 CDN 等）仍按原样精确/后缀匹配。
    if (key != uri.host) return '';
    return _desktopCookies.entries.where((entry) => uri.host.endsWith('.${entry.key}')).map((entry) => entry.value).join('; ');
  }

  void _saveResponseCookies(Uri uri, List<Cookie> cookies) {
    if (cookies.isEmpty) return;
    saveCookies(cookies.map((cookie) => '${cookie.name}=${cookie.value}').join('; '), url: uri.toString());
  }

  String _mergeCookies(String? current, String next) =>
      _mergeCookiesStatic(current, next);

  static String _mergeCookiesStatic(String? current, String next) {
    final cookies = <String, String>{};
    for (final cookie in [...(current ?? '').split(';'), ...next.split(';')]) {
      final separator = cookie.indexOf('=');
      if (separator > 0) cookies[cookie.substring(0, separator).trim()] = cookie.substring(separator + 1).trim();
    }
    return cookies.entries.map((entry) => '${entry.key}=${entry.value}').join('; ');
  }
}
