import 'dart:async';
import 'dart:collection' show UnmodifiableListView;
import 'dart:convert' show jsonDecode, jsonEncode;

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_logger.dart';
import '../../data/remote/han1me_api.dart';
import '../../data/remote/login_outcome.dart';
import '../../data/remote/webview_environment.dart';
import '../../domain/models/account.dart';
import '../settings/settings_controller.dart';
import 'account_profile_script.dart';

/// 站点那个人机验证勾选框的大小：由验证服务定死，改不了。
const double captchaBoxWidth = 302;
const double captchaBoxHeight = 76;

/// 人机验证窗的状态，以及借这个页面提交登录的办法。
///
/// 站点登录页的令牌、验证结果和会话都在同一个页面里，提交必须在那个页面里做，三者才对得上。
class CaptchaController extends ChangeNotifier {
  InAppWebViewController? _page;
  bool _loaded = false;
  bool _failed = false;
  bool _ready = false;
  bool _solved = false;
  bool _challengeOpen = false;
  bool _coverAll = false;
  Timer? _focusTimer;
  Timer? _watchdog;
  String? _failureReason;
  int _attempt = 0;
  bool _sessionActive = false;
  bool _sessionStale = false;

  /// 此刻在等页面跳到首页读资料（登录成功之后那一步）。这段跳转是预期内的，不能判成旧会话。
  bool get homeTripInFlight => _homeLoaded != null;
  Completer<void>? _homeLoaded;

  /// 正在等页面提交登录的结果：提交后页面会跳走（成功）或跳回登录页（失败）。
  Completer<LoginAttempt>? _loginWaiter;

  /// 此刻正在等登录提交的结果。页面跳走要按成功处理，不能当成旧会话。
  bool get loginInFlight => _loginWaiter != null && !_loginWaiter!.isCompleted;

  /// 进入「等登录结果」的状态，返回将来拿到结果的 Future。页面跳转后由 [finishLoginIfWaiting] 收尾。
  ///
  /// 单独拆出来是为了能对状态迁移本身做测试：不必真的建一块网页。
  Future<LoginAttempt> beginLoginWait() {
    final waiter = Completer<LoginAttempt>();
    _loginWaiter = waiter;
    return waiter.future;
  }

  /// 页面加载完了吗。没加载完就还没法在这个页面里提交。
  bool get loaded => _loaded;

  /// 页面加载失败（连不上站点、被防护拦住，或加载超时）。
  bool get failed => _failed;

  /// 失败的具体原因，给用户看的一句话。
  String? get failureReason => _failureReason;

  /// 重试次数。每次重试换一个值，用来重建这块网页。
  int get attempt => _attempt;

  /// 网页里已经有有效会话（站点把登录页重定向去了首页）。这种情况下不需要验证，直接完成登录即可。
  bool get sessionActive => _sessionActive;

  /// 失败是因为站点把登录页跳走了：多半是网页里存着旧的会话 cookie。
  /// 这种失败下「重试」要先清掉旧会话，否则还会被跳走。
  bool get sessionStale => _sessionStale;

  /// 勾选框已经显示出来。
  bool get ready => _ready;

  /// 已经拿到验证结果。
  bool get solved => _solved;

  /// 挑战窗口开着：点勾选后验证服务会弹出一块较大的挑战。
  bool get challengeOpen => _challengeOpen;

  /// 这块网页要盖住整个对话框：鼠标点进了勾选框（挑战马上要弹出来），或挑战窗口正开着。
  bool get coverAll => _coverAll;

  /// 页面在，可以在里面提交。
  bool get available => _page != null && _loaded;

  void attach(InAppWebViewController page) {
    _page = page;
    notifyListeners();
  }

  /// 网页上报自己的三项状态（勾选框出来没有、验证结果拿到没有、挑战开没开）。
  /// 不碰失败态：失败由加载、超时、防护这些更权威的来源决定。
  void applyPageState({required bool ready, required bool solved, required bool challengeOpen}) =>
      update(ready: ready, solved: solved, challengeOpen: challengeOpen);

  /// 页面加载完成：停表，清掉旧的失败原因。
  void markLoaded() {
    _watchdog?.cancel();
    _failureReason = null;
    _sessionActive = false;
    update(loaded: true, failed: false);
  }

  /// 站点把登录页重定向到了别的页面：说明已经有会话，不需要人机验证。
  void markSessionActive() {
    _watchdog?.cancel();
    _failureReason = null;
    _sessionActive = true;
    _sessionStale = false;
    update(loaded: true, failed: false, ready: false, solved: false);
    AppLogger.instance.info('登录页被重定向走：网页里已有会话，无需人机验证', tag: 'login');
  }

  /// 站点把登录页跳去了别的页面：多半是网页里存着旧的会话 cookie，导致站点认为已登录。
  /// 这不是「等一会儿就好」，直接给出可操作的失败态。
  void markRedirected(String path) {
    _watchdog?.cancel();
    _sessionActive = false;
    _sessionStale = true;
    _failureReason = '站点把登录页跳到了 $path，可能是旧登录态导致的。清除旧会话后重试。';
    update(loaded: false, failed: true, ready: false, solved: false);
    AppLogger.instance.warning('登录页被重定向到 $path，按旧会话处理', tag: 'login');
  }

  /// 直接在当前页面读账号资料（已登录时用）。读不到不算错。
  Future<Account?> readProfileHere() async {
    try {
      return parseAccountProfile(await _page?.evaluateJavascript(source: accountProfileScript));
    } catch (error) {
      AppLogger.instance.debug('读取当前页账号资料失败: $error', tag: 'login');
      return null;
    }
  }

  /// 页面加载失败：停表，记下原因。
  void markFailed(String reason) {
    _watchdog?.cancel();
    _failureReason = reason;
    update(failed: true);
  }

  /// 开始盯加载：页面迟迟不完成（卡住、被静默拦下、网页环境起不来）时，
  /// 转圈不能无限转下去，必须落到一个看得见的失败态。
  void startWatchdog({Duration timeout = const Duration(seconds: 20)}) {
    _watchdog?.cancel();
    _watchdog = Timer(timeout, () {
      if (_loaded) return;
      _failureReason = '人机验证加载超时';
      AppLogger.instance.warning('人机验证加载超时：${timeout.inSeconds} 秒内页面没有加载完', tag: 'login');
      update(failed: true);
    });
  }

  /// 重试：换一块新网页重新加载。只让旧页面重新 load 没用——网页本身没建起来时它不会响应。
  ///
  /// [clearSession] 为真时先清掉站点 cookie：登录页被旧会话跳走时，不清掉还会被跳走。
  Future<void> retry({bool clearSession = false}) async {
    _watchdog?.cancel();
    if (clearSession) {
      try {
        await CookieManager.instance().deleteAllCookies();
        AppLogger.instance.info('已清除旧会话 cookie，准备重新加载登录页', tag: 'login');
      } catch (error) {
        AppLogger.instance.warning('清除旧会话失败: $error', tag: 'login');
      }
    }
    _attempt++;
    _failureReason = null;
    _sessionActive = false;
    _sessionStale = false;
    update(loaded: false, failed: false, ready: false, solved: false, challengeOpen: false, coverAll: false);
    notifyListeners();
    startWatchdog();
  }

  /// 鼠标点进了勾选框。验证服务要过一会儿才弹出挑战窗口，在那之前先把地方腾出来：
  /// 挑战是在多大的视口里弹出来的，就按多大的视口排版，等它弹出来再扩就晚了。
  void focusInBox() {
    _focusTimer?.cancel();
    update(coverAll: true);
    // 点了却既没弹挑战也没直接通过（比如点歪了）：过一会儿收回去。
    _focusTimer = Timer(const Duration(seconds: 4), () => update(coverAll: _challengeOpen));
  }

  /// 挑战窗口开着时把勾选框藏起来，免得从挑战窗口旁边露出一截；关掉后放出来。
  Future<void> setBoxHidden(bool hidden) async {
    try {
      await _page?.evaluateJavascript(source: "document.documentElement.style.setProperty('--hmp-box', '${hidden ? 'hidden' : 'visible'}');");
    } catch (error) {
      AppLogger.instance.debug('设置勾选框可见性失败: $error', tag: 'login');
    }
  }

  /// 这块网页盖住整个对话框时，勾选框该钉在对话框里的哪个位置（逻辑像素）。
  ///
  /// 不钉的话它会跟着网页的左上角跳到对话框角落。没有盖住时传 (0, 0)。
  Future<void> placeAnchor(double x, double y) async {
    final xText = x.toStringAsFixed(1);
    final yText = y.toStringAsFixed(1);
    try {
      await _page?.evaluateJavascript(
        source: "document.documentElement.style.setProperty('--hmp-x', '${xText}px'); document.documentElement.style.setProperty('--hmp-y', '${yText}px');",
      );
    } catch (error) {
      AppLogger.instance.debug('设置勾选框位置失败: $error', tag: 'login');
    }
  }

  /// 状态有变化。[failed] 为真表示页面加载失败，其余字段只在网页那边报上来时更新。
  ///
  /// 挑战窗口一开就盖住整个对话框；关掉、或勾选直接通过，就收回来。
  @protected
  void update({bool? loaded, bool? failed, bool? ready, bool? solved, bool? challengeOpen, bool? coverAll}) {
    final nextLoaded = loaded ?? _loaded;
    final nextFailed = failed ?? _failed;
    final nextReady = ready ?? _ready;
    final nextSolved = solved ?? _solved;
    final nextOpen = challengeOpen ?? _challengeOpen;
    var nextCover = coverAll ?? _coverAll;
    if (nextOpen) nextCover = true;
    if ((_challengeOpen && !nextOpen) || (!_solved && nextSolved)) nextCover = false;
    if (!nextCover) _focusTimer?.cancel();
    // 网页那边隔一会儿就报一次，没变化就别惊动界面。
    if (nextLoaded == _loaded && nextFailed == _failed && nextReady == _ready && nextSolved == _solved && nextOpen == _challengeOpen && nextCover == _coverAll) return;
    _loaded = nextLoaded;
    _failed = nextFailed;
    _ready = nextReady;
    _solved = nextSolved;
    _challengeOpen = nextOpen;
    _coverAll = nextCover;
    notifyListeners();
  }

  @override
  void dispose() {
    _focusTimer?.cancel();
    _watchdog?.cancel();
    super.dispose();
  }

  /// 验证还没做就点了登录：告诉界面别提交。
  void markPending() => update(solved: false);

  /// 在验证码所在的页面里提交登录：真实填写表单并点提交按钮，由站点自己走完整流程。
  ///
  /// 不自己拼 POST：站点的会话、防伪令牌和验证结果绑在同一个页面上，自己发请求容易在会话校验这一步被拒（表现为「登录没有成功」）。填表提交和用户手动输入走的是同一条路。
  Future<LoginAttempt> submitInPage(String email, String password) async {
    final page = _page;
    if (page == null) return const LoginAttempt(LoginOutcome.unknown, '验证页面还没准备好');
    final waiter = Completer<LoginAttempt>();
    _loginWaiter = waiter;
    // waiter 以错误收尾时 whenComplete 返回的 future 也会带错，而这里没人等它，
    // 不接住就会变成一条「未捕获异常」刷进日志。
    unawaited(waiter.future.then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
      if (identical(_loginWaiter, waiter)) _loginWaiter = null;
    }));
    final raw = await page
        .evaluateJavascript(source: _submitScript(email, password))
        .timeout(const Duration(seconds: 20), onTimeout: () => null)
        .catchError((Object error) {
      AppLogger.instance.warning('发起登录提交失败: $error', tag: 'login');
      return null;
    });
    final decoded = raw is String ? (raw.isEmpty ? null : jsonDecode(raw)) : raw;
    if (decoded is! Map || decoded['ok'] != true) {
      _loginWaiter = null;
      final reason = decoded is Map ? '${decoded['error']}' : '页面没有回应';
      AppLogger.instance.warning('登录提交没能发起: $reason', tag: 'login');
      return LoginAttempt(LoginOutcome.unknown, reason);
    }
    AppLogger.instance.info('登录提交已发起，等待页面跳转', tag: 'login');
    final attempt = await waiter.future.timeout(
      const Duration(seconds: 45),
      onTimeout: () {
        AppLogger.instance.warning('登录提交超时：页面没有跳转', tag: 'login');
        return const LoginAttempt(LoginOutcome.unknown, '页面没有跳转');
      },
    );
    _loginWaiter = null;
    return attempt;
  }

  /// 页面跳完后收尾：离开登录页算成功，仍停在登录页就把页面上的提示读出来分类。
  Future<void> finishLoginIfWaiting(Uri url) async {
    final waiter = _loginWaiter;
    if (waiter == null || waiter.isCompleted) return;
    final path = url.path;
    if (!path.startsWith('/login')) {
      AppLogger.instance.info('登录成功：页面跳到了 $url', tag: 'login');
      waiter.complete(const LoginAttempt(LoginOutcome.success, null));
      return;
    }
    var body = '';
    try {
      final text = await _page?.evaluateJavascript(source: 'document.body ? document.body.innerText.slice(0, 4000) : ""');
      body = text is String ? text : '';
    } catch (error) {
      AppLogger.instance.debug('读取登录页提示失败: $error', tag: 'login');
    }
    final attempt = classifyLoginResponse(statusCode: 200, landedPath: path, body: body);
    AppLogger.instance.warning(
      '登录没有通过：页面停在 $path，分类=${attempt.outcome.name}，页面提示前 300 字：${body.length > 300 ? body.substring(0, 300) : body}',
      tag: 'login',
    );
    waiter.complete(attempt);
  }

  /// 登录成功后让页面走到首页，从上面读账号资料。读不到不算错。
  Future<Account?> openHomeAndReadProfile(Uri homeUrl) async {
    final page = _page;
    if (page == null) return null;
    final loaded = Completer<void>();
    _homeLoaded = loaded;
    try {
      await page.loadUrl(urlRequest: URLRequest(url: WebUri(homeUrl.toString())));
      await loaded.future.timeout(const Duration(seconds: 8), onTimeout: () {});
      return parseAccountProfile(await page.evaluateJavascript(source: accountProfileScript));
    } catch (error) {
      AppLogger.instance.debug('登录后读取账号资料失败: $error', tag: 'login');
      return null;
    } finally {
      _homeLoaded = null;
    }
  }

  /// 页面此刻所在的域名（带协议和端口）。采集登录信息时要连它一起查。
  Future<String?> currentOrigin() async {
    final url = await _page?.getUrl();
    if (url == null || url.host.isEmpty) return null;
    return 'https://${url.authority}/';
  }

  /// 页面停下来时放行等首页的那一步。
  void pageStopped() {
    if (_homeLoaded?.isCompleted == false) _homeLoaded!.complete();
  }

  /// 填好登录表单并点提交。
  ///
  /// 输入值要连同 input / change 事件一起改：站点的表单校验和按钮状态都挂在事件上。
  String _submitScript(String email, String password) => '''
(function (email, password) {
  try {
    var form = document.querySelector('form[action*="/login"]') || document.querySelector('form');
    if (!form) return JSON.stringify({ok: false, error: '页面上找不到登录表单'});
    var emailInput = form.querySelector('input[name="email"]');
    var passwordInput = form.querySelector('input[name="password"]');
    if (!emailInput || !passwordInput) return JSON.stringify({ok: false, error: '登录表单里没有邮箱或密码框'});
    function setValue(el, value) {
      el.focus();
      el.value = value;
      el.dispatchEvent(new Event('input', {bubbles: true}));
      el.dispatchEvent(new Event('change', {bubbles: true}));
    }
    setValue(emailInput, email);
    setValue(passwordInput, password);
    var button = form.querySelector('button[type="submit"], input[type="submit"]');
    if (button) {
      button.click();
    } else if (form.requestSubmit) {
      form.requestSubmit();
    } else {
      form.submit();
    }
    return JSON.stringify({ok: true});
  } catch (e) {
    return JSON.stringify({ok: false, error: String(e)});
  }
})(${jsonEncode(email)}, ${jsonEncode(password)})
''';
}

/// 把站点登录页裁成只剩人机验证的勾选框。
///
/// 页面本身照常存在：令牌、验证结果、会话都在里面。
final String _clipCss = '''
html, body { background: transparent !important; margin: 0 !important; padding: 0 !important; overflow: hidden !important; }
* { visibility: hidden !important; }
.h-captcha, .h-captcha * { visibility: var(--hmp-box, visible) !important; }
.h-captcha {
  /* 平时这块网页只有勾选框那么大，钉在左上角；腾地方盖住对话框时钉回它在表单里的位子。 */
  position: fixed !important; left: var(--hmp-x, 0px) !important; top: var(--hmp-y, 0px) !important; margin: 0 !important;
  width: ${captchaBoxWidth}px !important; height: ${captchaBoxHeight}px !important; z-index: 2147483647 !important;
}
.h-captcha iframe { border: 0 !important; }
/* 挑战窗口不挂在勾选框的容器下，得单独放出来；勾选框自己的可见性交给上面的变量。 */
iframe[src*="frame=challenge"] { visibility: visible !important; }

/* 真正打开的那个挑战窗口挪到对话框正中，视口装不下时整体缩小。
   做法放在样式规则里、按最高优先级生效：验证服务会不停地把它自己的位置写回元素，样式规则不会被它盖掉。
   三个量由脚本量出来写进变量（见桥接脚本里的 center）：--hmp-dx / --hmp-dy 是平移，--hmp-s 是缩放，
   --hmp-own 是验证服务自己的变换（最先应用，原样留着）。 */
iframe[data-hmp-open="1"] {
  margin: 0 !important;
  transform: translate(var(--hmp-dx, 0px), var(--hmp-dy, 0px)) scale(var(--hmp-s, 1)) var(--hmp-own, translate(0px, 0px)) !important;
}
''';

/// 裁剪样式的注入函数，页面一打开和加载完后各调一次（见 [_clipScript] 与 [_bridgeJs]）。
///
/// 走样式表对象，不往页面里塞样式节点：站点页面的安全策略会拦掉外来节点的样式，
/// 而脚本直接建样式表不受那条限制。
final String _clipInjectJs = '''
function __hmpClipLogin() {
  if (window.__hmpLoginClipped) return;
  try {
    var sheet = new CSSStyleSheet();
    sheet.replaceSync(${jsonEncode(_clipCss)});
    document.adoptedStyleSheets = (document.adoptedStyleSheets || []).concat([sheet]);
    window.__hmpLoginClipped = true;
  } catch (e) {}
}
''';

/// 页面一打开就把裁剪样式塞进去，免得先闪出整个站点。
///
/// 随页面启动的脚本必须是 JavaScript。
String _clipScript() => '''
(function () {
  $_clipInjectJs
  __hmpClipLogin();
  document.addEventListener('DOMContentLoaded', __hmpClipLogin);
})();
''';

/// 把验证控件的状态报回应用：勾选框出来没有、验证结果拿到没有、挑战窗口开没开、页面有没有被防护拦住。
///
/// 挑战窗口在页面一加载时就预先建好一个隐藏的，所以只有「真的看得见」才算开着。
final String _bridgeJs = '''
(function () {
  $_clipInjectJs
  // 随页面启动的那次万一没赶上，这里再补一次。
  __hmpClipLogin();
  function visible(f) {
    var r = f.getBoundingClientRect(), s = getComputedStyle(f);
    return s.display !== 'none' && s.visibility !== 'hidden' && parseFloat(s.opacity || '1') > 0.05
        && r.width > 250 && r.height > 100 && r.bottom > 0 && r.right > 0 && r.top > -500 && r.left > -500;
  }
  // 把打开着的挑战窗口挪到对话框正中；视口装不下时整体缩小到装下（装得下就不缩）。
  //
  // 它的位置是验证服务按自己的算法排的，还会不停地写回去。所以不直接改它的位置，只量「此刻差多少」，
  // 把平移量和缩放写进变量，由样式规则（带标记的那个挑战窗口）持续生效。
  function center(f) {
    var iw = window.innerWidth, ih = window.innerHeight;
    var r = f.getBoundingClientRect();
    var s = Math.max(0.5, Math.min(1, (ih - 16) / f.offsetHeight, (iw - 16) / f.offsetWidth));
    var cx = parseFloat(f.style.getPropertyValue('--hmp-dx')) || 0;
    var cy = parseFloat(f.style.getPropertyValue('--hmp-dy')) || 0;
    var cs = parseFloat(f.style.getPropertyValue('--hmp-s')) || 1;
    var dx = cx + ((iw - f.offsetWidth * s) / 2 - r.left);
    var dy = cy + ((ih - f.offsetHeight * s) / 2 - r.top);
    // 验证服务自己也在挪它，差一点点就别抢了，不然两个来回拉锯。
    if (Math.abs(dx - cx) < 12 && Math.abs(dy - cy) < 12 && s === cs) return;
    f.style.setProperty('--hmp-dx', dx.toFixed(1) + 'px');
    f.style.setProperty('--hmp-dy', dy.toFixed(1) + 'px');
    f.style.setProperty('--hmp-s', s.toFixed(4));
  }
  function summary(f) {
    var r = f.getBoundingClientRect(), s = getComputedStyle(f);
    return ((f.src.split('#')[1] || '').split('&')[0] || 'other') + ':' + Math.round(r.width) + 'x' + Math.round(r.height)
        + ':' + s.visibility + ':' + s.display + ':' + s.opacity + '@' + Math.round(r.left) + ',' + Math.round(r.top);
  }
  function notify() {
    var frames = document.querySelectorAll('iframe');
    var open = false;
    for (var i = 0; i < frames.length; i++) {
      var f = frames[i];
      if (!/frame=challenge/.test(f.src)) continue;
      // 验证服务自己的变换先记下来：得在下面那条样式规则生效之前读，读到的是它原本的。
      if (!f.hasAttribute('data-hmp-t')) {
        f.setAttribute('data-hmp-t', '1');
        var own = getComputedStyle(f).transform;
        if (own && own !== 'none') f.style.setProperty('--hmp-own', own);
      }
      // 打开着的挑战窗口打上标记：样式靠它把这个窗口挪到对话框正中。藏起来的（预加载的）那个去掉标记。
      if (visible(f)) {
        open = true;
        f.setAttribute('data-hmp-open', '1');
        center(f);
      } else if (f.hasAttribute('data-hmp-open')) {
        f.removeAttribute('data-hmp-open');
        f.removeAttribute('data-hmp-t');
        ['--hmp-dx', '--hmp-dy', '--hmp-s', '--hmp-own'].forEach(function (name) { f.style.removeProperty(name); });
      }
    }
    var box = document.querySelector('textarea[name="h-captcha-response"]');
    var state = {
      open: open,
      ready: !!document.querySelector('.h-captcha iframe'),
      solved: !!(box && box.value),
      blocked: /just a moment|attention required|checking your browser|驗證您是否|正在驗證/i.test(document.title),
      // 裁剪生效的凭据：勾选框的容器被钉到了窗口左上角。
      clipped: !!box && getComputedStyle(box.parentElement).position === 'fixed',
      viewport: window.innerWidth + 'x' + window.innerHeight,
      // 挑战窗口此刻的位置：校正到居中的过程要看得见。
      at: (function () { var c = document.querySelector('iframe[data-hmp-open]'); if (!c) return ''; var q = c.getBoundingClientRect(); return Math.round(q.left) + ',' + Math.round(q.top) + ' ' + Math.round(q.width) + 'x' + Math.round(q.height); })(),
      frames: [].map.call(frames, summary).join(' | ')
    };
    try {
      window.flutter_inappwebview.callHandler('onCaptchaState', state);
    } catch (e) {}
  }
  new MutationObserver(function () { setTimeout(notify, 0); }).observe(document.documentElement, {childList: true, subtree: true, attributes: true, attributeFilter: ['style']});
  setInterval(notify, 600);
  // 焦点一进勾选框，挑战窗口马上要弹出来：先告诉应用把地方腾出来。
  window.addEventListener('blur', function () {
    try { window.flutter_inappwebview.callHandler('onCaptchaFocus', {}); } catch (e2) {}
  });
  window.addEventListener('message', function (e) {
    if (String(e.origin || '').indexOf('hcaptcha') >= 0) setTimeout(notify, 0);
  });
})();
''';

/// 人机验证窗：站点登录页裁成只剩验证勾选框的那一小块，背景透明。
///
/// 平时只有勾选框那么大；挑战窗口开着时由外层把它扩成盖住整个对话框，挑战显示在对话框之上。
class CaptchaPane extends ConsumerStatefulWidget {
  const CaptchaPane({super.key, required this.controller});

  final CaptchaController controller;

  @override
  ConsumerState<CaptchaPane> createState() => _CaptchaPaneState();
}

class _CaptchaPaneState extends ConsumerState<CaptchaPane> {
  /// 上次报上来的「裁剪是否生效」和挑战窗口位置，只为变了才写日志。
  bool _clipped = false;
  String _lastAt = '';

  @override
  void initState() {
    super.initState();
    // 网页还没开始加载就先盯表：网页环境起不来时不会触发任何网页事件，
    // 只靠页面回调永远等不到失败，界面会一直转圈。
    widget.controller.startWatchdog();
  }

  @override
  Widget build(BuildContext context) {
    final baseUrl = ref.watch(settingsProvider).valueOrNull?.resolvedBaseUrl ?? 'https://hanime1.com';
    final base = Uri.parse(baseUrl);
    final loginUrl = Uri.parse('$baseUrl/login');
    // 重试时换一块新网页（attempt 变了就换 key），旧那块不再复用。
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) => KeyedSubtree(
        key: ValueKey(widget.controller.attempt),
        child: _environmentWebView(loginUrl, base),
      ),
    );
  }

  Widget _environmentWebView(Uri loginUrl, Uri base) =>
      ref.watch(webViewEnvironmentProvider).when(
          // 环境还在建：先不给网页，外层显示加载中。
          loading: () => const SizedBox.shrink(),
          error: (_, __) => _webView(loginUrl, base, null),
          data: (environment) => _webView(loginUrl, base, environment),
        );

  Widget _webView(Uri loginUrl, Uri base, WebViewEnvironment? environment) {
    final controller = widget.controller;
    return InAppWebView(
      webViewEnvironment: environment,
      initialUrlRequest: URLRequest(url: WebUri(loginUrl.toString())),
      initialSettings: InAppWebViewSettings(
        transparentBackground: true,
        javaScriptEnabled: true,
        domStorageEnabled: true,
        thirdPartyCookiesEnabled: true,
        supportZoom: false,
        userAgent: Han1meApi.userAgent,
      ),
      initialUserScripts: UnmodifiableListView([
        UserScript(source: _clipScript(), injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START),
        UserScript(source: _bridgeJs, injectionTime: UserScriptInjectionTime.AT_DOCUMENT_END),
      ]),
      onWebViewCreated: (page) {
        AppLogger.instance.info('人机验证窗已创建，开始加载登录页', tag: 'login');
        controller.attach(page);
        // 这个组件在 Windows 上既不会在创建时应用「背景透明」（默认是一块不透明的白色），
        // 改设置时又只认「值变了」。所以先关后开，强制它变一次。
        unawaited(page
            .setSettings(settings: InAppWebViewSettings(transparentBackground: false))
            .then((_) => page.setSettings(settings: InAppWebViewSettings(transparentBackground: true)))
            .catchError((Object error) {
          AppLogger.instance.warning('设置验证码窗的背景透明失败: $error', tag: 'login');
        }));
        page.addJavaScriptHandler(handlerName: 'onCaptchaFocus', callback: (_) {
          if (mounted) controller.focusInBox();
        });
        page.addJavaScriptHandler(
          handlerName: 'onCaptchaState',
          callback: (args) {
            final state = args.whereType<Map>().firstOrNull;
            if (state == null || !mounted) return;
            final ready = state['ready'] == true;
            final solved = state['solved'] == true;
            final open = state['open'] == true;
            final blocked = state['blocked'] == true;
            final clipped = state['clipped'] == true;
            final at = '${state['at'] ?? ''}';
            if (ready != controller.ready || solved != controller.solved || open != controller.challengeOpen || blocked != controller.failed || clipped != _clipped || at != _lastAt) {
              _clipped = clipped;
              _lastAt = at;
              AppLogger.instance.info(
                '人机验证状态: ready=$ready solved=$solved open=$open blocked=$blocked 裁剪生效=$clipped 网页视口=${state['viewport'] ?? ''} 挑战窗口位置=$at 页面里的窗口: ${state['frames'] ?? ''}',
                tag: 'login',
              );
            }
            // 只更新网页自己的三项状态。失败态由加载/超时/防护决定，这里不能覆盖：
            // 之前这里顺手写 failed: blocked，会把 404 或超时设好的失败态冲回「加载中」。
            if (blocked) {
              controller.markFailed('被站点的防护拦住了，请稍后用站点登录页');
            } else {
              controller.applyPageState(ready: ready, solved: solved, challengeOpen: open);
            }
          },
        );
      },
      onLoadStop: (_, url) {
        AppLogger.instance.info('人机验证所在的页面加载完: $url', tag: 'login');
        final path = Uri.tryParse(url.toString())?.path ?? '';
        if (!path.startsWith('/login')) {
          // 提交之后跳到别的页面 = 登录成功（站点登录后跳首页）。先判这一条，
          // 否则会被下面的「旧会话」规则抢走，等待者永远等不到结果。
          if (controller.loginInFlight) {
            unawaited(controller.finishLoginIfWaiting(Uri.parse(url.toString())));
            return;
          }
          // 登录成功后让页面去首页读资料：同样是预期内的跳转。
          if (controller.homeTripInFlight) return;
          // 没提交就被跳走：多半是网页里存着旧会话。不再假装「在加载」，直接给出可操作的失败态。
          controller.markRedirected(path.isEmpty ? '其它页面' : path);
          return;
        }
        controller.markLoaded();
        // 页面到了但验证控件迟迟没画出来：给一个明确的失败态，别让转圈无限转。
        Timer(const Duration(seconds: 6), () {
          if (mounted && controller.loaded && !controller.ready && !controller.failed) {
            controller.markFailed('人机验证控件没有出现');
          }
        });
        controller.pageStopped();
        unawaited(controller.finishLoginIfWaiting(Uri.parse(url.toString())));
      },
      onReceivedHttpError: (_, request, response) {
        if (request.isForMainFrame != true || !mounted) return;
        final status = response.statusCode ?? 0;
        final path = request.url.path;
        AppLogger.instance.warning('人机验证页面返回错误: $status (${request.url})', tag: 'login');
        if (status < 400) return;
        if (controller.loginInFlight) {
          // 登录后跳到首页时，首页自己回的 404 跟登录无关，不能当成旧会话。
          return;
        }
        if (!path.startsWith('/login')) {
          // 登录页被跳走后返回的 404：根因是旧会话把登录页跳走了，按旧会话处理才能清干净。
          controller.markRedirected(path.isEmpty ? '其它页面' : path);
          return;
        }
        controller.markFailed('登录页返回错误（$status），请重试或改用站点登录页');
      },
      onReceivedError: (_, request, error) {
        if (request.isForMainFrame != true || !mounted) return;
        AppLogger.instance.warning('人机验证所在的页面加载失败: ${error.description} (${request.url})', tag: 'login');
        controller.markFailed('人机验证加载失败：${error.description}');
      },
      onLoadStart: (_, url) {
        // 只记日志：失败态由 markFailed / 看门狗决定，重试时由 retry() 统一复位。
        // 之前这里「失败过就清掉」，会把已确定的失败态清回加载中，而看门狗已被取消，界面就永远转圈。
        AppLogger.instance.info('人机验证窗开始加载: $url', tag: 'login');
      },
    );
  }
}
