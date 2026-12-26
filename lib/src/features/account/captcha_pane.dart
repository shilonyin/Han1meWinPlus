import 'dart:async';
import 'dart:collection' show UnmodifiableListView;
import 'dart:convert' show jsonDecode, jsonEncode;

import 'package:flutter/material.dart';
import '../../../l10n/app_localizations.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_logger.dart';
import '../../data/han1me_repository.dart';
import '../../data/remote/login_outcome.dart';
import '../../data/remote/webview_environment.dart';
import '../../domain/models/account.dart';
import '../settings/settings_controller.dart';
import 'account_profile_script.dart';
import 'session_gate.dart';

/// 站点那个人机验证勾选框的大小：由验证服务定死，改不了。
const double captchaBoxWidth = 302;
const double captchaBoxHeight = 76;

/// 人机验证窗的状态，以及借这个页面提交登录的办法。
///
/// 站点登录页的令牌、验证结果和会话都在同一个页面里，提交必须在那个页面里做，三者才对得上。
class CaptchaController extends ChangeNotifier {
  /// 文案要跟语言走，由界面在 build 时注入。
  ///
  /// controller 是纯 ChangeNotifier，没有 BuildContext。
  /// 界面每次重建时把当前的 l10n 塞进来，它内部拼错误提示时就用得上。
  AppLocalizations? l10n;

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
  bool _challengePage = false;
  bool _pendingChallenge = false;
  bool _loggingIn = false;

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

  /// 当前页面是 Cloudflare 人机挑战页：控件与站点那套不同，等用户自己点。
  bool get challengePage => _challengePage;

  /// 收到 403 但还没确认是不是挑战页：等页面加载完读标题再定。
  bool get pendingChallenge => _pendingChallenge;

  /// 记下「当前是 Cloudflare 挑战页」，并停掉「验证控件没出现」的看门狗。
  ///
  /// 网页同时铺满对话框：挑战控件不挂在站点那套 `.h-captcha` 上，只有完整视口才点得到。
  void markChallengePage() {
    _watchdog?.cancel();
    _challengePage = true;
    _pendingChallenge = false;
    update(loaded: true, failed: false, coverAll: true);
  }

  /// 勾选框已经显示出来。
  bool get ready => _ready;

  /// 已经拿到验证结果。
  bool get solved => _solved;

  /// 挑战窗口开着：点勾选后验证服务会弹出一块较大的挑战。
  bool get challengeOpen => _challengeOpen;

  /// 这块网页要盖住整个对话框：鼠标点进了勾选框（挑战马上要弹出来），或挑战窗口正开着。
  bool get coverAll => _coverAll;

  /// 已经登录成功、正在读资料与接会话。
  ///
  /// 这段要跑几秒（页面走到首页 → 读账号资料 → 取 cookie → 保存），期间网页停在站点首页。
  /// 验证窗这时必须藏起来：用户看到的是站点首页被塞进 302×76 的小窗里。
  bool get loggingIn => _loggingIn;

  /// 记下「已登录成功，网页可以收起来了」。
  void markLoggingIn() {
    if (_loggingIn) return;
    _loggingIn = true;
    notifyListeners();
  }

  /// 登录没通过：把网页放回来。
  ///
  /// 提交那一刻就藏起来是为了盖住跳转空档；页面若停在登录页（密码错、站点要二次验证），
  /// 网页得重新露出来 —— 错误提示和重试都要它。
  void clearLoggingIn() {
    if (!_loggingIn) return;
    _loggingIn = false;
    notifyListeners();
  }

  /// 页面在，可以在里面提交。
  bool get available => _page != null && _loaded;

  void attach(InAppWebViewController page) {
    _page = page;
    notifyListeners();
  }

  /// 网页上报自己的三项状态（勾选框出来没有、验证结果拿到没有、挑战开没开）。
  /// 不碰失败态：失败由加载、超时、防护这些更权威的来源决定。
  ///
  /// [challenge] 为真表示当前页面是 Cloudflare 人机挑战页：那是验证流程的入口，
  /// 既不能判失败，也不能按「勾选框没出现」处理。
  void applyPageState({required bool ready, required bool solved, required bool challengeOpen, bool challenge = false}) {
    if (challenge) {
      markChallengePage();
      return;
    }
    // 挑战页刚结束（验证通过、页面自己跳回登录页）：把铺满收回来。
    // 不收的话整片登录页会一直盖在对话框上，表单和按钮都点不到。
    if (_challengePage) {
      _challengePage = false;
      _pendingChallenge = false;
      update(ready: ready, solved: solved, challengeOpen: challengeOpen, coverAll: challengeOpen);
      return;
    }
    update(ready: ready, solved: solved, challengeOpen: challengeOpen);
  }

  /// 页面加载完成：停表，清掉旧的失败原因。
  void markLoaded() {
    _watchdog?.cancel();
    _failureReason = null;
    _sessionActive = false;
    update(loaded: true, failed: false);
  }

  /// 站点把登录页跳去了别的页面：多半是网页里存着旧的会话 cookie，导致站点认为已登录。
  /// 这不是「等一会儿就好」，直接给出可操作的失败态。
  void markRedirected(String path) {
    _watchdog?.cancel();
    _sessionActive = false;
    _sessionStale = true;
    _failureReason = l10n?.loginRedirectedStale(path) ?? path;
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

  /// 页面加载失败：停表，记下原因，并把网页收回勾选框那块大小。
  ///
  /// 收回是必须的。铺满状态下的网页会把底下那层「失败原因 + 重试」整个盖住，
  /// 用户只看到一块看得见却点不动的验证，界面上没有任何可操作的东西。
  void markFailed(String reason) {
    _watchdog?.cancel();
    _failureReason = reason;
    _pendingChallenge = false;
    _challengePage = false;
    update(failed: true, coverAll: false);
  }

  /// 开始盯加载：页面迟迟不完成（卡住、被静默拦下、网页环境起不来）时，
  /// 转圈不能无限转下去，必须落到一个看得见的失败态。
  void startWatchdog({Duration timeout = const Duration(seconds: 20)}) {
    _watchdog?.cancel();
    _watchdog = Timer(timeout, () {
      // 已经加载完、或已经确认是 Cloudflare 挑战页，就不该再按超时处理：
      // 挑战页会一直保持 pending，那个「加载完成」永远不会来。
      if (_loaded || _challengePage) return;
      _failureReason = '人机验证加载超时';
      AppLogger.instance.warning('人机验证加载超时：${timeout.inSeconds} 秒内页面没有加载完', tag: 'login');
      update(failed: true, coverAll: false);
    });
  }

  /// 重试：换一块新网页重新加载。只让旧页面重新 load 没用——网页本身没建起来时它不会响应。
  ///
  /// 会话由 [CaptchaPane] 在每次建网页之前清（只清 WebView 那一侧、保留 `cf_clearance`），
  /// 这里不再自己清：以前用 `CookieManager.instance()` 绑的是 WebView2 的**默认环境**，
  /// 跟登录页用的自定义环境不是同一份 cookie 库，删的是另一份 —— 等于没清，
  /// 却顺手把默认环境里的 `cf_clearance` 也丢了。
  Future<void> retry() async {
    _watchdog?.cancel();
    _attempt++;
    _failureReason = null;
    _sessionActive = false;
    _sessionStale = false;
    _challengePage = false;
    _pendingChallenge = false;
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

  /// 在验证码所在的页面里提交登录：真实填写表单并点提交按钮，由站点自己走完整流程。
  ///
  /// 不自己拼 POST：站点的会话、防伪令牌和验证结果绑在同一个页面上，自己发请求容易在会话校验这一步被拒（表现为「登录没有成功」）。填表提交和用户手动输入走的是同一条路。
  Future<LoginAttempt> submitInPage(String email, String password) async {
    final page = _page;
    if (page == null) return LoginAttempt(LoginOutcome.unknown, l10n?.loginPageNotReady ?? '');
    final waiter = Completer<LoginAttempt>();
    _loginWaiter = waiter;
    // waiter 以错误收尾时 whenComplete 返回的 future 也会带错，而这里没人等它，
    // 不接住就会变成一条「未捕获异常」刷进日志。
    unawaited(waiter.future.then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
      if (identical(_loginWaiter, waiter)) _loginWaiter = null;
    }));
    final raw = await page
        .evaluateJavascript(source: _submitScript(email, password, l10n!))
        .timeout(const Duration(seconds: 20), onTimeout: () => null)
        .catchError((Object error) {
      AppLogger.instance.warning('发起登录提交失败: $error', tag: 'login');
      return null;
    });
    final decoded = raw is String ? (raw.isEmpty ? null : jsonDecode(raw)) : raw;
    if (decoded is! Map || decoded['ok'] != true) {
      _loginWaiter = null;
      clearLoggingIn();
      final reason = decoded is Map ? '${decoded['error']}' : '页面没有回应';
      AppLogger.instance.warning('登录提交没能发起: $reason', tag: 'login');
      return LoginAttempt(LoginOutcome.unknown, reason);
    }
    AppLogger.instance.info('登录提交已发起，等待页面跳转', tag: 'login');
    // 提交一到就藏网页：页面从这一刻起就在跳转了，而判定成功要等它加载完（实测隔 4 秒）。
    // 这段空档里网页已经跳到站点首页，302×76 的小窗里塞的就是首页的导航。
    markLoggingIn();
    final attempt = await waiter.future.timeout(
      const Duration(seconds: 45),
      onTimeout: () {
        AppLogger.instance.warning('登录提交超时：页面没有跳转', tag: 'login');
        clearLoggingIn();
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
      markLoggingIn();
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
    clearLoggingIn();
    if (!waiter.isCompleted) {
      waiter.complete(attempt);
    }
  }

  /// 登录成功后让页面走到首页，从上面读账号资料。读不到不算错。
  Future<Account?> openHomeAndReadProfile(Uri homeUrl) async {
    final page = _page;
    if (page == null) return null;
    markLoggingIn();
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
  String _submitScript(String email, String password, AppLocalizations l10n) => '''
(function (email, password) {
  try {
    var form = document.querySelector('form[action*="/login"]') || document.querySelector('form');
    if (!form) return JSON.stringify({ok: false, error: '${l10n.loginFormMissing}'});
    var emailInput = form.querySelector('input[name="email"]');
    var passwordInput = form.querySelector('input[name="password"]');
    if (!emailInput || !passwordInput) return JSON.stringify({ok: false, error: '${l10n.loginFieldsMissing}'});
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
/* body 的盒子要撑满视口，overflow: hidden 才只藏滚动条、不裁内容。
   站点登录页的 body 内容高度只有 555（比视口 640 矮），盒子不撑满时
   overflow: hidden 会把超出 555 的东西整条切掉 —— 挑战窗口高 570 放在 top=35，
   底边到 605，下半截就被切没了。撑满之后 605 < 640，装得下。 */
html, body { background: transparent !important; margin: 0 !important; padding: 0 !important; height: 100% !important; overflow: hidden !important; }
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
/* 挑战窗口被挪到正中后，它的父容器装不下：父容器停在 left=146、宽 520（右缘 666），
   而窗口被挪到 left=180（右缘 700）—— 伸出去的 34px 被父容器的 overflow: hidden 切掉。
   屏幕上量到的宽度 475.9 就是这么少的（520 少 34 再加四舍五入）。
   CSS 选不了父元素，由桥接脚本给祖先打标记（见 unclipAncestors）。 */
[data-hmp-noclip="1"] { overflow: visible !important; }
''';

/// 裁剪样式的注入函数，页面一打开和加载完后各调一次（见 [_clipScript] 与 [_bridgeJs]）。
///
/// 走样式表对象，不往页面里塞样式节点：站点页面的安全策略会拦掉外来节点的样式，
/// 而脚本直接建样式表不受那条限制。
final String _clipInjectJs = '''
function __hmpIsChallenge() {
  // Cloudflare 人机挑战页：标题是「Just a moment...」，页面上挂着挑战平台的脚本与表单。
  // 这类页面没有站点那套 .h-captcha，裁剪会把整页藏起来，所以不能裁。
  try {
    if (window._cf_chl_opt || window._cf_chl_ctx) return true;
    if (/just a moment|checking your browser|please wait|请稍候|正在验证|正在驗證|安全验证/i.test(document.title || '')) return true;
    return !!document.querySelector('script[src*="/cdn-cgi/challenge-platform/"], #challenge-form, #challenge-running, #cf-chl-widget, #cf-please-wait, .cf-turnstile, input[name="cf-turnstile-response"], input[name="cf_chl_opt"]');
  } catch (e) { return false; }
}
function __hmpClipLogin() {
  if (window.__hmpLoginClipped) return;
  // 挑战页一律不裁：裁剪靠 `* { visibility: hidden }` 只留出 .h-captcha，
  // 而 Cloudflare 挑战页没有这个类，整页会被藏起来，Turnstile 画得出来也点不动。
  if (__hmpIsChallenge()) return;
  // 站点自己的验证控件还没出现时也不裁：裁了会把登录页整片藏掉，用户什么都看不到。
  if (!document.querySelector('.h-captcha')) return;
  try {
    var sheet = new CSSStyleSheet();
    sheet.replaceSync(${jsonEncode(_clipCss)});
    document.adoptedStyleSheets = (document.adoptedStyleSheets || []).concat([sheet]);
    // 留着引用：挑战页出现时要能只撤掉这一张表，不能把页面自己的样式一起清掉。
    window.__hmpSheet = sheet;
    window.__hmpLoginClipped = true;
  } catch (e) {}
}
''';

/// 撤销裁剪样式：只拿掉我们自己注入的那一张表，页面自己的样式不动。
String _unclipScript() => '''
(function () {
  try {
    var sheet = window.__hmpSheet;
    if (sheet) {
      document.adoptedStyleSheets = (document.adoptedStyleSheets || []).filter(function (s) {
        return s !== sheet;
      });
    }
    window.__hmpSheet = null;
    window.__hmpLoginClipped = false;
    // 放开的祖先 overflow 一并收回：那张样式表已经撤掉，标记留着也只是残留属性。
    document.querySelectorAll('[data-hmp-noclip]').forEach(function (el) {
      el.removeAttribute('data-hmp-noclip');
    });
  } catch (e) {}
})();
''';

/// 问页面「你是不是 Cloudflare 人机挑战页」。
///
/// 挑战页由内联脚本现场搭出来，类名是随机的，没有站点那套固定结构。
/// 它稳定可认的痕迹是内联脚本写出的 `_cf_chl_opt`，以及脚本随后插进来的 `cf-turnstile-response` 输入框。
/// 标题随语言变（英文 Just a moment、中文请稍候），只能当补充线索。
String _challengeProbeJs() => '''
(function () {
  try {
    if (window._cf_chl_opt || window._cf_chl_ctx) return true;
    var found = document.querySelector('input[name="cf-turnstile-response"], input[name="cf_chl_opt"], #cf-chl-widget, #cf-please-wait, #challenge-form, #challenge-running, .cf-turnstile');
    return !!found;
  } catch (e) { return false; }
})();
''';

/// 往页面里装裁剪逻辑。
///
/// **不能随页面启动注入**：文档刚打开时 Cloudflare 的挑战脚本还没写出 `_cf_chl_opt`。
/// 那时判断不出是不是挑战页，裁剪会误注进去把 Turnstile 整片藏掉。
/// 所以只在页面加载完、确认不是挑战页之后由 [_handleChallengePage] 调用。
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
  // 挑战窗口的祖先链上，装不下它的那几层把 overflow 放开。
  //
  // 窗口被 center() 挪到正中后会伸出父容器（父容器停在 146、窗口挪到 180），
  // 父容器的 overflow: hidden 把伸出去的那截切掉 —— 屏幕上看到的就是右侧被一条硬线切平。
  // CSS 选不了父元素，只能在这里逐层打标记，由样式规则放开。
  function unclipAncestors(f) {
    var el = f.parentElement;
    var depth = 0;
    while (el && el !== document.documentElement && depth < 6) {
      var s = getComputedStyle(el);
      if (s.overflowX !== 'visible' || s.overflowY !== 'visible') el.setAttribute('data-hmp-noclip', '1');
      el = el.parentElement;
      depth++;
    }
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
        unclipAncestors(f);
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
      // Cloudflare 人机挑战页：验证流程的入口，要让用户自己点，不能当失败。
      challenge: __hmpIsChallenge(),
      // 真被防护拦下（不是挑战页）：站点直接拒了当前出口。
      blocked: /attention required|access denied|error 1020/i.test(document.title),
      // 裁剪生效的凭据：勾选框的容器被钉到了窗口左上角。
      clipped: !!box && getComputedStyle(box.parentElement).position === 'fixed',
      viewport: window.innerWidth + 'x' + window.innerHeight,
      // 挑战窗口此刻的位置：校正到居中的过程要看得见。
      at: (function () { var c = document.querySelector('iframe[data-hmp-open]'); if (!c) return ''; var q = c.getBoundingClientRect(); return Math.round(q.left) + ',' + Math.round(q.top) + ' ' + Math.round(q.width) + 'x' + Math.round(q.height); })(),
      // 挑战窗口有没有画出视口（右侧显示不全时先看这里）：
      // 窗口本身没出框就是 WebView 那一侧被裁，出了框才是居中算错了。
      over: (function () {
        var c = document.querySelector('iframe[data-hmp-open]');
        if (!c) return '';
        var q = c.getBoundingClientRect();
        return (q.left < -0.5 ? '左' + Math.round(-q.left) : '') + (q.right > window.innerWidth + 0.5 ? '右' + Math.round(q.right - window.innerWidth) : '')
          + (q.top < -0.5 ? '上' + Math.round(-q.top) : '') + (q.bottom > window.innerHeight + 0.5 ? '下' + Math.round(q.bottom - window.innerHeight) : '')
          + ' 缩放=' + (parseFloat(c.style.getPropertyValue('--hmp-s')) || 1).toFixed(3)
          + ' 自身=' + c.offsetWidth + 'x' + c.offsetHeight
          + ' 横向滚动=' + (c.scrollWidth > c.clientWidth ? '有' : '无')
          // 实际生效的变换：只记平移与缩放分量，不记矩阵原文（验证服务会不停微调它）。
          + ' 变换=' + (function () {
            var m = new DOMMatrixReadOnly(getComputedStyle(c).transform);
            return m.a.toFixed(3) + ',' + m.d.toFixed(3) + ' 平移' + Math.round(m.e) + ',' + Math.round(m.f);
          })();
      })(),
      // 挑战窗口「量出来 520、画出来只有 476」时被谁截短。
      // 沿祖先链找 `overflow` 不是 visible 的那一层：右边缘是硬切（放大看是一条笔直的竖线），
      // 而 getBoundingClientRect 仍报 520 —— 这是被祖先裁剪的典型特征，不是窗口摆得偏。
      clip: (function () {
        var c = document.querySelector('iframe[data-hmp-open]');
        if (!c) return '';
        var parts = [];
        var el = c.parentElement;
        var depth = 0;
        while (el && depth < 6) {
          var s = getComputedStyle(el);
          var clipped = s.overflowX !== 'visible' || s.overflow !== 'visible' || s.overflowY !== 'visible';
          var r = el.getBoundingClientRect();
          var tag = el.tagName.toLowerCase() + (el.className && typeof el.className === 'string' ? '.' + el.className.split(' ')[0] : '');
          if (clipped || r.width < c.offsetWidth) {
            parts.push(tag + ':' + Math.round(r.width) + 'x' + Math.round(r.height) + '@' + Math.round(r.left) + ','
              + Math.round(r.top) + ' ov=' + s.overflowX + '/' + s.overflowY);
          }
          el = el.parentElement;
          depth++;
        }
        return parts.join(' | ') || '无祖先裁剪';
      })(),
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
  String _lastOver = '';
  String _lastClip = '';

  @override
  void initState() {
    super.initState();
    // 网页还没开始加载就先盯表：网页环境起不来时不会触发任何网页事件，
    // 只靠页面回调永远等不到失败，界面会一直转圈。
    widget.controller.startWatchdog();
  }

  @override
  Widget build(BuildContext context) {
    // controller 是纯 ChangeNotifier，拿不到 BuildContext：
    // 每次重建把当前语言的 l10n 塞进去，它拼错误提示时用。
    widget.controller.l10n = AppLocalizations.of(context)!;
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

  /// Cloudflare 挑战页的标题是「Just a moment...」。
  ///
  /// 见到它就说明站点要访客先过人机验证：这是验证流程的入口，不能判成登录页出错，
  /// 否则用户永远没机会点那个勾选框。判失败只认「挑战页没出现」这一种情况。
  Future<void> _handleChallengePage(InAppWebViewController page) async {
    var title = '';
    var probe = false;
    try {
      title = await page.getTitle() ?? '';
      // 标题会随 Cloudflare 返回的语言变，不能只认它：再看页面里挑战脚本留下的痕迹。
      final raw = await page.evaluateJavascript(source: _challengeProbeJs());
      probe = raw == true || '$raw' == 'true';
    } catch (error) {
      AppLogger.instance.debug('判断挑战页失败: $error', tag: 'login');
    }
    if (!mounted) return;
    if (probe || title.contains('Just a moment') || title.contains('请稍候')) {
      AppLogger.instance.info('页面是 Cloudflare 人机挑战页（$title），等待用户完成验证', tag: 'login');
      // 挑战页要用户自己点，控件不是站点那套，所以这里不判「验证控件没出现」。
      // 先把之前可能装上的裁剪撤掉，再铺满：裁剪会把挑战控件整片藏起来。
      try {
        await page.evaluateJavascript(source: _unclipScript());
      } catch (error) {
        AppLogger.instance.debug('撤销裁剪样式失败: $error', tag: 'login');
      }
      widget.controller.markChallengePage();
      return;
    }
    // 不是挑战页：把裁剪装上（页面里已经有站点自己的验证控件时才会真正生效）。
    try {
      await page.evaluateJavascript(source: _clipScript());
    } catch (error) {
      AppLogger.instance.debug('注入裁剪样式失败: $error', tag: 'login');
    }
    // 挂起过的 403 走到这里说明不是挑战页，而是登录页真的出错，这时才判失败。
    if (widget.controller.pendingChallenge) {
      widget.controller.markFailed(widget.controller.l10n?.loginForbidden403 ?? '');
    }
  }

  Widget _environmentWebView(Uri loginUrl, Uri base) {
    final environmentError = ref.watch(webViewEnvironmentErrorProvider);
    if (environmentError != null) {
      // 环境建不起来时网页永远出不来：主动落到失败态，别让界面一直转圈。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || widget.controller.failed) return;
        widget.controller.markFailed(
          widget.controller.l10n?.loginWebviewFailed(environmentError) ?? '',
        );
      });
    }
    return ref.watch(webViewEnvironmentProvider).when(
        // 环境还在建：先不给网页，外层显示加载中。
        loading: () => const SizedBox.shrink(),
        error: (_, __) => _clearedThenWebView(loginUrl, base, null),
        data: (environment) => _clearedThenWebView(loginUrl, base, environment),
      );
  }

  /// 先清掉 WebView 里的本站会话，再建网页。
  ///
  /// 不清的话，已登录时网页带着现成的会话去开 `/login`，站点直接把它重定向回首页：
  /// 首页没有 `.h-captcha`，裁剪样式装不上，整页网页就露在「验证区」里。
  /// 未登录时没有会话可带，所以一直是正常的。
  /// 表现就是「添加其他账号时下方显示的是网页内容」。
  ///
  /// 清会话必须在**建网页之前**做完：`initialUrlRequest` 在创建时就发出去了，
  /// 创建后再清已经来不及，页面早就跟着旧会话跳走了。
  ///
  /// 只清 WebView 这一侧（`keepMirror: true`）：当前账号正靠内存镜像请求站点，
  /// 连它一起清，当前账号立刻掉线。`cf_clearance` 保留，登录页不会被 Cloudflare 挡住。
  Widget _clearedThenWebView(Uri loginUrl, Uri base, WebViewEnvironment? environment) {
    return SessionGate(
      // 重试换了一块新网页（attempt 变了）：会话要重新清，否则新网页还是带着旧会话。
      attempt: widget.controller.attempt,
      clear: () async {
        try {
          await ref.read(han1meHttpClientProvider).clearWebViewCookiesFor(loginUrl.toString(), keepMirror: true);
          AppLogger.instance.info('已清掉 WebView 里的本站会话，准备加载登录页', tag: 'login');
        } catch (error) {
          // 清失败也要照常建网页：拿不到干净会话只是回到旧行为，不能把用户堵死在空白上。
          AppLogger.instance.warning('清除 WebView 里的本站会话失败: $error', tag: 'login');
        }
      },
      // 清完才给网页：之前外层显示的正是表单里那块位子底下的「加载中」。
      builder: () => _webView(loginUrl, base, environment),
    );
  }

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
      ),
      initialUserScripts: UnmodifiableListView([
        // 只注入桥接脚本：裁剪要等页面加载完、确认不是 Cloudflare 挑战页之后再装。
        UserScript(source: _bridgeJs, injectionTime: UserScriptInjectionTime.AT_DOCUMENT_END),
      ]),
      onWebViewCreated: (page) {
        AppLogger.instance.info('人机验证窗已创建，开始加载登录页', tag: 'login');
        controller.attach(page);
        // 看门狗从这一刻重新起算：清会话、建环境都发生在网页创建之前，
        // 那段时间不该算进「20 秒内页面没加载完」里。
        controller.startWatchdog();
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
            final challenge = state['challenge'] == true;
            final clipped = state['clipped'] == true;
            final at = '${state['at'] ?? ''}';
            final over = '${state['over'] ?? ''}';
            final clip = '${state['clip'] ?? ''}';
            if (ready != controller.ready || solved != controller.solved || open != controller.challengeOpen || blocked != controller.failed || challenge != controller.challengePage || clipped != _clipped || at != _lastAt || over != _lastOver || clip != _lastClip) {
              _clipped = clipped;
              _lastAt = at;
              _lastOver = over;
              _lastClip = clip;
              AppLogger.instance.info(
                '人机验证状态: ready=$ready solved=$solved open=$open challenge=$challenge blocked=$blocked 裁剪生效=$clipped 网页视口=${state['viewport'] ?? ''} 挑战窗口位置=$at 出框=$over 祖先裁剪=$clip 页面里的窗口: ${state['frames'] ?? ''}',
                tag: 'login',
              );
            }
            // 只更新网页自己的三项状态。失败态由加载/超时/防护决定，这里不能覆盖：
            // 之前这里顺手写 failed: blocked，会把 404 或超时设好的失败态冲回「加载中」。
            if (challenge) {
              // 挑战页要用户自己点：不能判失败，也不能按「勾选框没出现」处理。
              controller.applyPageState(ready: ready, solved: solved, challengeOpen: open, challenge: true);
            } else if (blocked) {
              controller.markFailed(AppLocalizations.of(context)!.loginBlockedBySite);
            } else {
              controller.applyPageState(ready: ready, solved: solved, challengeOpen: open);
            }
          },
        );
      },
      onLoadStop: (page, url) {
        AppLogger.instance.info('人机验证所在的页面加载完: $url', tag: 'login');
        // Cloudflare 挑战页的标题是「Just a moment...」，它不是登录页出错，而是验证流程的入口。
        // 响应头 Cf-Mitigated 在 WebView2 的 onReceivedHttpError 里读不到，只能靠标题认。
        unawaited(_handleChallengePage(page));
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
          controller.markRedirected(path.isEmpty ? AppLocalizations.of(context)!.loginOtherPage : path);
          return;
        }
        controller.markLoaded();
        // 页面到了但验证控件迟迟没画出来：给一个明确的失败态，别让转圈无限转。
        Timer(const Duration(seconds: 6), () {
          if (mounted && controller.loaded && !controller.ready && !controller.failed && !controller.challengePage) {
            controller.markFailed(AppLocalizations.of(context)!.loginCaptchaMissing);
          }
        });
        controller.pageStopped();
        unawaited(controller.finishLoginIfWaiting(Uri.parse(url.toString())));
      },
      onReceivedHttpError: (page, request, response) {
        if (request.isForMainFrame != true || !mounted) return;
        final status = response.statusCode ?? 0;
        final path = request.url.path;
        AppLogger.instance.warning('人机验证页面返回错误: $status (${request.url})', tag: 'login');
        if (status < 400) return;
        // 403 就是这个站点的 Cloudflare 人机验证页，不等 onLoadStop 再判。
        // 挑战页会一直保持 pending，那个回调根本不来；等它就等于永远停在「加载中」，
        // 看门狗再把它判成失败，界面就成了看得见却点不动的死块。
        // 这里当场按挑战页处理，之后再由页面里的 _cf_chl_opt 复核（见 _handleChallengePage）。
        if (status == 403) {
          AppLogger.instance.info('登录页返回 403，按 Cloudflare 挑战页处理：撤销裁剪并铺满网页', tag: 'login');
          controller.markChallengePage();
          // 裁剪样式靠 `* { visibility: hidden }` 只留出 .h-captcha，而 Cloudflare 挑战页
          // 没有这个类：整页都会被隐藏，Turnstile 加载了也看不见、点不到。撤销它。
          unawaited(page.evaluateJavascript(source: _unclipScript()));
          return;
        }
        if (controller.loginInFlight) {
          // 登录后跳到首页时，首页自己回的 404 跟登录无关，不能当成旧会话。
          return;
        }
        if (!path.startsWith('/login')) {
          // 登录页被跳走后返回的 404：根因是旧会话把登录页跳走了，按旧会话处理才能清干净。
          controller.markRedirected(path.isEmpty ? AppLocalizations.of(context)!.loginOtherPage : path);
          return;
        }
        controller.markFailed(AppLocalizations.of(context)!.loginStatusRetry('$status'));
      },
      onReceivedError: (_, request, error) {
        if (request.isForMainFrame != true || !mounted) return;
        // 挑战页会请求 challenges.cloudflare.com 的子域与 dnstest.dev，这些 DNS 失败是
        // 预期且非致命的（Cloudflare 官方文档点名要求 WebView 集成不要把它们当致命错误）。
        final host = request.url.host;
        if (host.endsWith('.challenges.cloudflare.com') || host == 'dnstest.dev' || host.endsWith('.dnstest.dev')) {
          AppLogger.instance.debug('挑战页子域探测失败（预期内，不影响验证）: $host', tag: 'login');
          return;
        }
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
