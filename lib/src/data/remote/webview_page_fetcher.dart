import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_logger.dart';
import '../../core/request_priority.dart';
import 'browser_user_agent.dart';
import 'webview_environment.dart';

final webViewPageFetcherProvider = Provider((ref) {
  final fetcher = WebViewPageFetcher(() => ref.read(webViewEnvironmentProvider.future));
  ref.onDispose(() => unawaited(fetcher.dispose()));
  return fetcher;
});

/// 后台预取需要 WebView 导航时抛出的可恢复信号。
///
/// 站点尚未热身时只允许前台或页面必需请求发起导航。
/// 后台预取遇到这个异常应直接放弃本次机会，不能把它记成挑战失败或连续失败。
class WebViewPrefetchDeferred implements Exception {
  const WebViewPrefetchDeferred([this.whenReady]);
  final Stream<void>? whenReady;
}

/// 用「无界面 WebView」（真实 Chromium 内核）代取页面。
///
/// 为什么需要它：Cloudflare 会按**客户端 TLS/HTTP2 指纹**（Ja3/Ja4）判定，
/// Dart 的 `HttpClient` 无论请求头怎么改都可能被拦 —— 实测过同一站点在同一代理
/// 出口下 curl 与真实浏览器都正常，Dart 恒定 403，把 `sec-ch-ua` / `sec-fetch-*`
/// / `Accept-Language` 补齐也没有用：拦的不是请求头而是 TLS 握手本身，Dart 侧
/// 无法绕过。
///
/// 解法不是换一个“更像浏览器”的请求，而是**真的用一个浏览器去取**：WebView2
/// 就是 Chromium，TLS 指纹、HTTP/2 特征、执行 JS 的能力都是真的，顺带还能把
/// 非交互式的 Cloudflare 挑战自动过掉（用户不用再手动点一次验证）。
///
/// 与 FlareSolverr / curl_cffi 是同一思路的两条实现路径：那两者要额外带一个
/// Python 服务或一个自编译的 curl 二进制，而 WebView 是应用本来就有的依赖。
class WebViewPageFetcher {
  WebViewPageFetcher(this._environment);

  /// 抓这些 AV 站点固定用桌面版 Chrome 的 UA（与 `JavApi.userAgent` 同一个值，
  /// 这样 WebView 拿到的 `cf_clearance` 与之后 Dart 请求的 UA 一致）。
  ///
  /// 版本号**动态取自本机 WebView2 内核**，不写死：`cf_clearance` 与 UA 绑定，
  /// 且 Cloudflare 会核对请求头 UA 与页面内 `navigator.userAgent`；写死的版本
  /// 一旦与真实内核不符（内核升到 154、代码还是 140）就会被判定成伪造浏览器，
  /// 验证永远过不去。详见 [BrowserUserAgent]。
  static String get userAgent => BrowserUserAgent.value;

  final Future<WebViewEnvironment?> Function() _environment;

  HeadlessInAppWebView? _webView;
  InAppWebViewController? _controller;
  Future<void>? _starting;
  Completer<void>? _loaded;
  bool _navigating = false;
  final _navigationWaiting = PriorityWaitQueue<_NavigationJob>();
  bool _disposed = false;

  /// 已经「热身」过的源：WebView 正停在该源上，挑战已过、cookie 已就绪。
  ///
  /// 之后对同一个源的抓取就不必再导航了（见 [_fetchInPage]）。
  String? _warmedOrigin;
  final _readyOrigins = StreamController<String>.broadcast();
  /// 页面内 `fetch()` 的结果回传：每个请求带一个 token，靠 JS 桥回传。
  final _pending = <String, Completer<String>>{};
  int _fetchToken = 0;
  bool _bridgeReady = false;

  /// WebView 已经启动并拿到控制器。
  bool get started => _controller != null;

  /// 打开 [url] 并返回最终页面的 HTML。
  ///
  /// 仍停在人机验证页（需要用户交互的那种）或加载失败时返回 null，调用方据此
  /// 走「让用户手动完成验证」的路径。
  /// 同源页面内 `fetch()` 的并发上限。
  ///
  /// 浏览器自己对同一站点也是 6 路并发，取同一个数量级：既能把这页要的十几个
  /// 请求压到两三轮，又不至于让 Cloudflare 把这批请求当成攻击。
  static const _fetchConcurrency = 6;
  int _fetchActive = 0;
  final _fetchWaiting = PriorityWaitQueue<Completer<bool>>();

  /// 取一页。
  ///
  /// **同源已热身时并发**：导航只能一个一个来（一个 WebView 同时只能停在一页），
  /// 但页面内 `fetch()` 走的是 Chromium 自己的网络栈，可以同时发多个。
  /// 原来所有请求都排在同一条队列上，首页十几个请求只能一个一个等，
  /// 这是「进页面要干等」最主要的一处。
  /// [priority] 决定排队顺序；[shouldRun] 在真正执行前复查，返回 false 时跳过。
  Future<String?> html(
    String url, {
    Duration timeout = const Duration(seconds: 30),
    RequestPriority priority = RequestPriority.normal,
    bool Function()? shouldRun,
  }) {
    final uri = Uri.tryParse(url);
    final origin = uri == null ? null : '${uri.scheme}://${uri.authority}';
    if (priority == RequestPriority.prefetch &&
        (origin == null || origin != _warmedOrigin || !_bridgeReady)) {
      final ready = _readyOrigins.stream.where((value) => value == origin).take(1).map<void>((_) {});
      return Future<String?>.error(WebViewPrefetchDeferred(ready));
    }
    if (uri != null && uri.hasScheme && origin == _warmedOrigin && _bridgeReady) {
      return _fetchConcurrently(
        uri,
        url,
        timeout,
        priority: priority,
        shouldRun: shouldRun,
      );
    }
    return _enqueueNavigation(
      url,
      timeout,
      priority: priority,
      shouldRun: shouldRun,
    );
  }

  /// 页面内并发 fetch：[url] 失败（被挑战、空响应）就退回导航那条串行队列。
  Future<String?> _fetchConcurrently(
    Uri uri,
    String url,
    Duration timeout, {
    required RequestPriority priority,
    bool Function()? shouldRun,
  }) async {
    final acquired = await _acquireFetchSlot(priority);
    if (!acquired) return null;
    final watch = Stopwatch()..start();
    try {
      if (_disposed || (shouldRun != null && !shouldRun())) return null;
      // 等待并发名额时浏览器可能已切站。
      final text = uri.origin == _warmedOrigin ? await _fetchInPage(uri, timeout) : null;
      AppLogger.instance.info('fetch=${watch.elapsedMilliseconds}ms ${uri.path}', tag: 'fetch');
      if (text != null && text.isNotEmpty && !isChallengeBody(text)) return text;
    } finally {
      _releaseFetchSlot();
    }
    if (priority == RequestPriority.prefetch) {
      throw const WebViewPrefetchDeferred();
    }
    // 页面内取不到（挑战页 / 空响应）就只能重新导航一次。
    if (_disposed || (shouldRun != null && !shouldRun())) return null;
    return _enqueueNavigation(
      url,
      timeout,
      priority: priority,
      shouldRun: shouldRun,
    );
  }

  Future<bool> _acquireFetchSlot(RequestPriority priority) async {
    if (_disposed) return false;
    if (_fetchActive < _fetchConcurrency) {
      _fetchActive++;
      return true;
    }
    final waiter = Completer<bool>();
    _fetchWaiting.add(priority, waiter);
    return waiter.future;
  }

  void _releaseFetchSlot() {
    _fetchActive--;
    if (_disposed) return;
    final next = _fetchWaiting.takeNext();
    if (next != null && !next.isCompleted) {
      _fetchActive++;
      next.complete(true);
    }
  }

  /// 需要真正导航的请求，仍然串行：一个 WebView 同时只能加载一个页面。
  Future<String?> _enqueueNavigation(
    String url,
    Duration timeout, {
    required RequestPriority priority,
    bool Function()? shouldRun,
  }) {
    if (_disposed) return Future.value();
    if (priority == RequestPriority.prefetch) {
      return Future<String?>.error(const WebViewPrefetchDeferred());
    }
    final job = _NavigationJob(
      url: url,
      timeout: timeout,
      priority: priority,
      shouldRun: shouldRun,
    );
    _navigationWaiting.add(priority, job);
    _drainNavigationQueue();
    return job.completer.future;
  }

  void _drainNavigationQueue() {
    if (_disposed) {
      _finishQueuedNavigation();
      return;
    }
    if (_navigating) return;
    final job = _navigationWaiting.takeNext();
    if (job == null) return;
    _navigating = true;
    unawaited(() async {
      try {
        AppLogger.instance.info(
          'queue wait ${job.queuedAt.elapsedMilliseconds}ms priority=${job.priority.name}',
          tag: 'fetch',
        );
        if (job.shouldRun != null && !job.shouldRun!()) {
          if (!job.completer.isCompleted) job.completer.complete(null);
          return;
        }
        final html = await _load(job.url, job.timeout);
        if (!job.completer.isCompleted) job.completer.complete(html);
      } catch (error, stackTrace) {
        if (!job.completer.isCompleted) {
          job.completer.completeError(error, stackTrace);
        }
      } finally {
        // 完成通知和上层的冷却登记都在微任务里，下一项要等它们处理完再复查。
        if (!_navigationWaiting.isEmpty) await Future<void>.delayed(Duration.zero);
        _navigating = false;
        _drainNavigationQueue();
      }
    }());
  }

  void _finishQueuedNavigation() {
    for (final job in _navigationWaiting.takeAll()) {
      if (!job.completer.isCompleted) job.completer.complete(null);
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _completeLoad();
    unawaited(_readyOrigins.close());
    _finishQueuedNavigation();
    for (final waiter in _fetchWaiting.takeAll()) {
      if (!waiter.isCompleted) waiter.complete(false);
    }
    final webView = _webView;
    _webView = null;
    _controller = null;
    _starting = null;
    _warmedOrigin = null;
    for (final completer in _pending.values) {
      if (!completer.isCompleted) completer.complete('');
    }
    _pending.clear();
    if (webView != null) {
      try {
        await webView.dispose();
      } catch (_) {}
    }
  }

  Future<String?> _load(String url, Duration timeout) async {
    final controller = await _ensureController();
    if (controller == null || _disposed) return null;
    final uri = Uri.tryParse(url);
    final origin = uri == null ? null : '${uri.scheme}://${uri.authority}';
    // 同一个源已经待过时，直接用页面内的 fetch 取：不导航 = 不渲染页面、不等
    // load 事件、不跑广告脚本。首页好几分区抓下来能快上几倍。
    if (origin != null && origin == _warmedOrigin && uri!.hasScheme) {
      final text = await _fetchInPage(uri, timeout);
      if (text != null && text.isNotEmpty && !isChallengeBody(text)) return text;
    }
    _warmedOrigin = null;
    final loaded = Completer<void>();
    _loaded = loaded;
    try {
      await controller.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
    } catch (_) {
      return null;
    }
    await loaded.future.timeout(timeout, onTimeout: () {});
    if (_disposed) return null;
    var html = await _readHtml(controller);
    // 挑战页在验证通过后会自己 reload，这里轮询等它变成真正的页面。
    for (var attempt = 0; attempt < 12 && isChallengeBody(html); attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 1000));
      if (_disposed) return null;
      html = await _readHtml(controller);
    }
    // 页面真的出来了（且不再是挑战页）才算热身成功；是挑战页就下次仍走导航。
    if (!_disposed && html.isNotEmpty && !isChallengeBody(html)) {
      _warmedOrigin = origin;
      if (_bridgeReady && origin != null) _readyOrigins.add(origin);
    }
    return html;
  }

  /// 在当前页面里 `fetch()` 取同源 URL。
  ///
  /// 走的是 Chromium 自己的网络栈（TLS 指纹、cookie 与导航完全一致），只是不渲染
  /// 页面；结果用 JS 桥回传 —— WebView2 的 `ExecuteScript` 不会等 Promise，所以
  /// 不能直接把 fetch 的返回值取回来。
  Future<String?> _fetchInPage(Uri uri, Duration timeout) async {
    final controller = _controller;
    if (controller == null || _disposed || !_bridgeReady) return null;
    final token = 't${_fetchToken++}';
    final completer = Completer<String>();
    _pending[token] = completer;
    final script = '''
(function () {
  var send = function (text) {
    try { window.flutter_inappwebview.callHandler('pageText', '$token', text || ''); } catch (e) {}
  };
  fetch(${jsonEncode(uri.toString())}, { credentials: 'include' })
    .then(function (response) { return response.ok ? response.text() : ''; })
    .then(send)
    .catch(function () { send(''); });
})();
''';
    try {
      await controller.evaluateJavascript(source: script);
    } catch (_) {
      _pending.remove(token);
      return null;
    }
    try {
      final text = await completer.future.timeout(timeout);
      return text.isEmpty ? null : text;
    } catch (_) {
      _pending.remove(token);
      return null;
    }
  }

  Future<InAppWebViewController?> _ensureController() async {
    if (_controller != null) return _controller;
    final task = _starting ??= _start();
    try {
      await task;
    } finally {
      // 启动失败或超时未能拿到 controller 时清理状态，允许后续请求自愈重试。
      if (_controller == null && identical(_starting, task)) {
        _starting = null;
      }
    }
    return _controller;
  }

  Future<void> _start() async {
    final environment = await _environment();
    if (_disposed) return;
    final webView = HeadlessInAppWebView(
      initialSize: const Size(1280, 900),
      webViewEnvironment: environment,
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        userAgent: userAgent,
        supportMultipleWindows: false,
        // 抓 HTML 不需要图片；挡掉能省不少带宽与时间。
        blockNetworkImage: true,
      ),
      onWebViewCreated: (controller) {
        _controller = controller;
        _registerBridge(controller);
      },
      onLoadStop: (_, __) => _completeLoad(),
      onReceivedError: (_, __, ___) => _completeLoad(),
      // 不在 onReceivedHttpError 提前结束等待：403 响应头到达时页面 DOM 与校验脚本
      // 往往尚未解析完毕，提前触发会导致立刻读到空文档并误判失败。
    );
    _webView = webView;
    try {
      await webView.run();
    } catch (_) {
      _webView = null;
      return;
    }
    // `run()` 只是把创建命令发下去，控制器是异步回来的。
    for (var attempt = 0; attempt < 60 && _controller == null; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    _controller ??= webView.webViewController;
  }

  void _completeLoad() {
    final loaded = _loaded;
    if (loaded != null && !loaded.isCompleted) loaded.complete();
  }

  /// 注册页面内 `fetch()` 的结果回传通道。
  void _registerBridge(InAppWebViewController controller) {
    if (_bridgeReady) return;
    try {
      controller.addJavaScriptHandler(
        handlerName: 'pageText',
        callback: (arguments) {
          final token = arguments.isNotEmpty ? '${arguments[0]}' : '';
          final text = arguments.length > 1 && arguments[1] is String ? arguments[1] as String : '';
          _pending.remove(token)?.complete(text);
          return null;
        },
      );
      _bridgeReady = true;
    } catch (_) {
      // 平台不支持 JS 桥（或注册失败）时保持 false，抓取一律走导航那条路。
      _bridgeReady = false;
    }
  }

  Future<String> _readHtml(InAppWebViewController controller) async {
    try {
      final html = await controller.evaluateJavascript(source: "window.document.getElementsByTagName('html')[0].outerHTML;");
      return html is String ? html : '';
    } catch (_) {
      return '';
    }
  }

  /// 是否还是「人机验证 / 已被拦截」页面。
  ///
  /// 只认强特征：`challenge-platform` 之类的脚本在**正常**的 Cloudflare 页面上
  /// 也会出现，拿它当判据会误判（这正是 [JavApi] 里那份判据要看状态码的原因）。
  static bool isChallengeBody(String? body) {
    if (body == null || body.isEmpty) return false;
    return RegExp(
      r'Just a moment|cf-chl-|Sorry, you have been blocked|Attention Required|Verifying you are human|Checking your browser|正在进行安全验证|請稍候|请稍候',
      caseSensitive: false,
    ).hasMatch(body);
  }
}

class _NavigationJob {
  _NavigationJob({
    required this.url,
    required this.timeout,
    required this.priority,
    this.shouldRun,
  });

  final String url;
  final Duration timeout;
  final RequestPriority priority;
  final bool Function()? shouldRun;
  final queuedAt = Stopwatch()..start();
  final completer = Completer<String?>();
}
