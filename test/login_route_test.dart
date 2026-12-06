// 回归测试：登录是自绘表单的对话框，不是整页跳转的页面，也不嵌站点的登录网页。
//
// 打开 /login 时：底下的页面退后（轻度模糊、压暗），上面浮出对话框，遮罩可以点着关闭。
// 表单里有一块站点的人机验证（这里用替身），提交借那个页面完成；它建不出来时退回直连。
// 站点的登录网页是备用路线（/login/web）：被站点的防护拦下、或那个页面建不出来时才走过去。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/data/han1me_repository.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_http_client.dart';
import 'package:han1me_win_plus/src/data/remote/login_outcome.dart';
import 'package:han1me_win_plus/src/data/remote/webview_environment.dart';
import 'package:han1me_win_plus/src/domain/models/account.dart';
import 'package:han1me_win_plus/src/domain/models/video.dart';
import 'package:han1me_win_plus/src/features/account/account_controller.dart';
import 'package:han1me_win_plus/src/features/account/captcha_pane.dart';
import 'package:han1me_win_plus/src/features/account/login_dialog.dart';
import 'package:han1me_win_plus/src/features/account/login_dialog_frame.dart';
import 'package:han1me_win_plus/src/features/account/login_page.dart';
import 'package:han1me_win_plus/src/features/explore/explore_controller.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';
import 'package:han1me_win_plus/src/features/shared/app_image_cache.dart';
import 'package:han1me_win_plus/src/features/shared/brand_panel.dart';

/// 固定返回一份设置的替身：不读盘、不碰网络。
class _StubSettings extends SettingsController {
  @override
  Future<AppSettings> build() async => const AppSettings();
}

/// 账号替身：未登录。直连登录只记下邮箱密码、返回预设的结果；保存会话只记一次，不碰网络。
class _StubAccount extends AccountController {
  LoginAttempt result = const LoginAttempt(LoginOutcome.success, null);
  final calls = <(String, String)>[];
  String? savedCookie;
  Account? savedHint;

  @override
  Future<Account?> build() async => null;

  @override
  Future<LoginAttempt> login(String email, String password) async {
    calls.add((email, password));
    return result;
  }

  @override
  Future<void> saveCookie(String cookie, {Account? hint}) async {
    savedCookie = cookie;
    savedHint = hint;
  }
}

/// 人机验证窗的替身：不建网页，直接给出状态；提交只记下邮箱密码、返回预设的结果。
class _FakeCaptcha extends CaptchaController {
  var usable = false;
  LoginAttempt submitResult = const LoginAttempt(LoginOutcome.success, null);
  final submissions = <(String, String)>[];
  var profileReads = 0;
  var retries = 0;

  /// 每次告诉网页的勾选框落点。
  final pins = <Offset>[];

  /// 每次告诉网页勾选框藏不藏。
  final hiddenCalls = <bool>[];

  @override
  Future<void> setBoxHidden(bool hidden) async {
    hiddenCalls.add(hidden);
  }

  /// 勾选框出来了没有、验证结果拿到没有、页面加载失败没有、挑战窗口开着没有。
  void paint({bool ready = false, bool solved = false, bool failed = false, bool challengeOpen = false, bool coverAll = false}) {
    update(loaded: true, ready: ready, solved: solved, failed: failed, challengeOpen: challengeOpen, coverAll: coverAll);
  }

  @override
  Future<void> placeAnchor(double x, double y) async {
    pins.add(Offset(x, y));
  }

  @override
  bool get available => usable;

  @override
  Future<LoginAttempt> submitInPage(String email, String password) async {
    submissions.add((email, password));
    return submitResult;
  }

  @override
  Future<Account?> openHomeAndReadProfile(Uri homeUrl) async {
    profileReads++;
    return null;
  }

  @override
  Future<String?> currentOrigin() async => 'https://hanime1.me/';

  @override
  Future<void> retry({bool clearSession = false}) async {
    retries++;
    update(loaded: false, failed: false, ready: false, solved: false, challengeOpen: false, coverAll: false);
  }
}

/// 网络客户端的替身：采集登录信息时给出一份固定的会话，不碰 WebView 的 cookie。
class _StubHttp extends Han1meHttpClient {
  @override
  Future<String> webViewCookiesFor(Iterable<String> urls) async => 'session=abc';
}

/// 首页数据替身：直接给出一份推荐，不读缓存、不碰网络。
class _StubHome extends HomeSectionsController {
  _StubHome(this.feed);

  final HomeFeed feed;

  @override
  Future<HomeFeed> build() async => feed;
}

/// 三个候选：一张首屏推荐、一张分区封面，第三个没有封面，不该被挑中。
const _feed = HomeFeed(
  featured: [VideoCard(id: 'a', title: 'A', coverUrl: 'https://img.example/a.jpg')],
  sections: [
    HomeSection(
      title: '最新上市',
      videos: [VideoCard(id: 'b', title: 'B', coverUrl: 'https://img.example/b.jpg'), VideoCard(id: 'c', title: 'C', coverUrl: '')],
    ),
  ],
);

const _wrongCredentials = '邮箱或密码不对，请检查后重试。';
const _captchaRequired = '站点要求先完成人机验证。请用站点登录页登录。';
const _blocked = '被站点的防护拦住了。请用站点登录页登录，或稍后再试。';
const _failed = '登录没有成功，请稍后再试。';
const _captchaPending = '请先勾选下方的人机验证。';
const _captchaLoading = '正在加载人机验证…';
const _captchaFailed = '人机验证加载失败。可以重试，或改用站点登录页。';

void main() {
  late GoRouter router;

  Future<({ _StubAccount account, _FakeCaptcha captcha })> useApp(
    WidgetTester tester, {
    Size viewport = const Size(1600, 900),
    HomeFeed? feed,
  }) async {
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final account = _StubAccount();
    final captcha = _FakeCaptcha();
    router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (context, state) => const Scaffold(body: Center(child: Text('下层页面')))),
        GoRoute(path: '/login', pageBuilder: buildLoginPage),
        GoRoute(path: '/login/web', pageBuilder: buildSiteLoginPage),
        GoRoute(path: '/login/cookies', builder: (context, state) => const Scaffold(body: Center(child: Text('手动录入页替身')))),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith(_StubSettings.new),
          accountProvider.overrideWith(() => account),
          captchaControllerProvider.overrideWithValue(captcha),
          homeSectionsProvider.overrideWith(() => _StubHome(feed ?? const HomeFeed(sections: []))),
          han1meHttpClientProvider.overrideWithValue(_StubHttp()),
          // 人机验证窗不建真的网页：给一块带记号的空白，好量它的位置。
          captchaPaneBuilderProvider.overrideWithValue((context, controller) => const SizedBox(key: Key('captcha-pane'))),
          // 备用的站点登录页要用的环境：让它一直停在加载态，不会真的去建内嵌网页。
          webViewEnvironmentProvider.overrideWith((ref) => Completer<WebViewEnvironment?>().future),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          theme: appTheme(null, const Color(0xffb3265a), brightness: Brightness.dark),
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await tester.pumpAndSettle();
    // 默认让人机验证的勾选框已经出来：加载中那个转圈是循环动画，会让等不到「静止」的用例超时。
    captcha.paint(ready: true);
    return (account: account, captcha: captcha);
  }

  /// 转场是固定的时长，推进过去即可。
  Future<void> openLogin(WidgetTester tester) async {
    unawaited(router.push<void>('/login'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
  }

  /// 对话框开着时的等待。邮箱框打开即聚焦，光标一直闪，等不到「静止」：固定推进一段。
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 200));
  }

  /// 退出转场比进入短。
  Future<void> settleClose(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  final emailField = find.byType(TextFormField).at(0);
  final passwordField = find.byType(TextFormField).at(1);
  final submitButton = find.widgetWithText(FilledButton, '登录');

  /// 对话框那块面板本身：以邮箱输入框往外的第一块面板为准（对话框组件自己铺满整屏）。
  final dialogPanel = find.ancestor(of: find.byType(TextFormField).first, matching: find.byType(Material)).first;
  final captchaPane = find.byKey(const Key('captcha-pane'));

  Future<void> fillAndSubmit(WidgetTester tester, {String email = 'someone@example.com', String password = 'secret'}) async {
    await tester.enterText(emailField, email);
    await tester.enterText(passwordField, password);
    await tester.tap(submitButton);
    await settle(tester);
  }

  testWidgets('打开登录是自绘表单：背景轻度模糊，不嵌站点的登录网页', (tester) async {
    await useApp(tester);
    await openLogin(tester);
    expect(find.byType(LoginDialog), findsOneWidget);
    expect(find.byType(LoginDialogFrame), findsNothing, reason: '登录入口不再内嵌站点的登录网页');
    expect(find.byType(TextFormField), findsNWidgets(2), reason: '邮箱、密码两个输入框');
    expect(find.text('下方打开的是站点的登录页，登录成功后会自动返回。'), findsNothing);
    expect(find.text('用站点账号登录后即可同步收藏与观看记录'), findsOneWidget, reason: '标题下一句说明');
    expect(find.text('登录信息仅保存在本机'), findsOneWidget);
    expect(find.text('手动录入 Cookies'), findsOneWidget);
    expect(find.text('用站点登录页'), findsOneWidget, reason: '站点网页登录降为备用入口');
    final filter = tester.widget<BackdropFilter>(find.byType(BackdropFilter)).filter.toString();
    expect(filter, contains('blur'), reason: '背景做模糊');
    final sigma = double.tryParse(RegExp(r'blur\(([\d.]+)').firstMatch(filter)?.group(1) ?? '');
    expect(sigma, isNotNull);
    expect(sigma, inInclusiveRange(1, 8), reason: '只是轻度模糊，底下的页面还认得出');
    expect(find.byType(ModalBarrier), findsWidgets, reason: '压暗');
    expect(find.text('下层页面'), findsOneWidget, reason: '透明路由：下层页面没有被换掉');
    final panel = tester.getRect(dialogPanel);
    expect(panel.width, closeTo(880, 1));
    expect(panel.height, lessThanOrEqualTo(560), reason: '一屏放得下，不用滚动');
    expect(find.byType(BrandPanel), findsOneWidget, reason: '没有推荐数据时右栏是品牌面板');
    expect(tester.takeException(), isNull);
  });

  testWidgets('人机验证摆在密码框下方，勾选框那么大；挑战窗口打开时扩成盖住整个对话框', (tester) async {
    final stubs = await useApp(tester);
    stubs.captcha.paint();
    await openLogin(tester);
    expect(find.text(_captchaLoading), findsOneWidget, reason: '网页画出来之前是一句加载提示');
    stubs.captcha.paint(ready: true);
    await settle(tester);
    expect(find.text(_captchaLoading), findsNothing);
    final at = tester.getRect(captchaPane);
    final panel = tester.getRect(dialogPanel);
    expect(at.size, const Size(captchaBoxWidth, captchaBoxHeight));
    expect(at.top, greaterThanOrEqualTo(tester.getRect(passwordField).bottom), reason: '在密码框下方');
    expect(at.left, lessThan(panel.center.dx), reason: '在左栏里');
    // 验证控件定宽 302，居中后应与整列输入框同一条中线。
    expect(at.center.dx, closeTo(tester.getRect(emailField).center.dx, 1), reason: '与邮箱输入框水平居中对齐');
    stubs.captcha.paint(ready: true, challengeOpen: true);
    await tester.pump();
    await tester.pump();
    final covered = tester.getRect(captchaPane);
    final grown = tester.getRect(dialogPanel);
    expect(grown.height, closeTo(640, 1), reason: '对话框长高到装得下挑战窗口（约 400×600）');
    expect(covered.left, closeTo(grown.left, 1));
    expect(covered.top, closeTo(grown.top, 1));
    expect(covered.width, closeTo(grown.width, 1));
    expect(covered.height, closeTo(grown.height, 1));
    // 勾选框钉回它在对话框里的位子，不跟着网页的左上角跳走。落点是相对对话框的坐标。
    expect(stubs.captcha.pins.last, at.topLeft - panel.topLeft);
    expect(stubs.captcha.hiddenCalls.last, isTrue, reason: '挑战窗口开着时把勾选框藏起来');
    expect(find.byKey(const ValueKey('captcha-scrim')), findsOneWidget, reason: '挑战底下垫一层遮罩');
    stubs.captcha.paint(ready: true);
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(tester.getRect(captchaPane).size, const Size(captchaBoxWidth, captchaBoxHeight), reason: '挑战关掉后缩回');
    expect(tester.getRect(dialogPanel).height, closeTo(panel.height, 1), reason: '对话框收回原来的高度');
    expect(stubs.captcha.pins.last, Offset.zero, reason: '网页只有勾选框那么大时，勾选框就在它的左上角');
    expect(stubs.captcha.hiddenCalls.last, isFalse, reason: '挑战关掉后勾选框放出来');
    expect(find.byKey(const ValueKey('captcha-scrim')), findsNothing);
    // 加载中的转圈是循环动画，测试跑完时它可能还转着，接住它。
    tester.takeException();
  });

  testWidgets('鼠标一点进勾选框就先把地方腾出来；没弹挑战也没通过的话过一会儿收回去', (tester) async {
    final stubs = await useApp(tester);
    await openLogin(tester);
    final before = tester.getRect(dialogPanel).height;
    stubs.captcha.focusInBox();
    await settle(tester);
    expect(tester.getRect(dialogPanel).height, closeTo(640, 1), reason: '挑战还没弹出来就先长高，验证服务按大视口排版');
    expect(stubs.captcha.pins.last, isNot(Offset.zero), reason: '勾选框钉回原位');
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    expect(tester.getRect(dialogPanel).height, closeTo(before, 1), reason: '点了却什么都没发生，收回去');
  });

  testWidgets('勾选直接通过、不用答题：不弹挑战，也不长高', (tester) async {
    final stubs = await useApp(tester);
    await openLogin(tester);
    final before = tester.getRect(dialogPanel).height;
    stubs.captcha.focusInBox();
    await settle(tester);
    stubs.captcha.paint(ready: true, solved: true);
    await settle(tester);
    expect(tester.getRect(dialogPanel).height, closeTo(before, 1));
  });

  testWidgets('矮窗口 1200×520：对话框不超出窗口，表单能滚动，验证码窗跟着它的位子走', (tester) async {
    final stubs = await useApp(tester, viewport: const Size(1200, 520));
    await openLogin(tester);
    final panel = tester.getRect(dialogPanel);
    expect(panel.top, greaterThanOrEqualTo(0), reason: '上边不出窗口');
    expect(panel.bottom, lessThanOrEqualTo(520), reason: '下边不出窗口');
    expect(panel.left, greaterThanOrEqualTo(0));
    expect(panel.right, lessThanOrEqualTo(1200));
    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable).first);
    expect(scrollable.position.maxScrollExtent, greaterThan(0), reason: '表单比可用的高度长，可以滚动');
    expect(captchaPane, findsOneWidget);
    expect(tester.getRect(captchaPane).top, greaterThanOrEqualTo(panel.top), reason: '验证码窗在对话框里');
    final before = tester.getRect(captchaPane).top;
    await tester.drag(find.byType(TextFormField).first, const Offset(0, -300));
    await settle(tester);
    expect(tester.getRect(captchaPane).top, lessThan(before), reason: '表单往上滚，验证码窗跟着它的位子上去');
    expect(stubs.captcha.pins.last, Offset.zero, reason: '窗口矮不影响落点的基准：仍然相对这块网页自己的左上角');
    stubs.captcha.paint(ready: true, challengeOpen: true);
    await settle(tester);
    final grown = tester.getRect(dialogPanel);
    expect(grown.height, closeTo(520 - 48, 1), reason: '挑战期间对话框长到窗口允许的最大值，不超过窗口');
    expect(tester.getRect(captchaPane), grown);
  });

  testWidgets('右栏字标缩小后居中，贴在面板底部', (tester) async {
    await useApp(tester);
    await openLogin(tester);
    final pane = tester.getRect(find.byType(BrandPanel));
    final lockup = tester.getRect(find.byType(BrandLockup));
    expect(lockup.center.dx, closeTo(pane.center.dx, 1), reason: '字标在右栏里居中');
    // 字标是整张 SVG（图标 + 手写体字名），不是拿图标加文字拼的。
    final logo = tester.getRect(find.byType(SvgPicture));
    expect(logo.height, 40, reason: '字标 40 高：比下面 13 号的标语宽一截，图标才压得住文字');
    expect(pane.bottom - lockup.bottom, closeTo(28, 1), reason: '和左栏的下内边距同一条线');
  });

  testWidgets('点关闭按钮：关掉对话框，回到原来的页面', (tester) async {
    await useApp(tester);
    await openLogin(tester);
    await tester.tap(find.byIcon(Symbols.close_rounded));
    await settleClose(tester);
    expect(find.byType(LoginDialog), findsNothing);
    expect(find.text('下层页面'), findsOneWidget);
    expect(router.routerDelegate.currentConfiguration.uri.path, '/');
  });

  testWidgets('点遮罩也能关掉', (tester) async {
    await useApp(tester);
    await openLogin(tester);
    await tester.tapAt(const Offset(40, 800));
    await settleClose(tester);
    expect(find.byType(LoginDialog), findsNothing);
    expect(find.text('下层页面'), findsOneWidget);
  });

  testWidgets('按 Esc 也能关掉', (tester) async {
    await useApp(tester);
    await openLogin(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleClose(tester);
    expect(find.byType(LoginDialog), findsNothing);
    expect(find.text('下层页面'), findsOneWidget);
  });

  testWidgets('空着不能提交：两条提示，不去登录', (tester) async {
    final stubs = await useApp(tester);
    await openLogin(tester);
    await tester.tap(submitButton);
    await settle(tester);
    expect(find.text('请输入邮箱'), findsOneWidget);
    expect(find.text('请输入密码'), findsOneWidget);
    expect(stubs.account.calls, isEmpty);
    expect(stubs.captcha.submissions, isEmpty);
  });

  testWidgets('人机验证没做就点登录：提示先勾选，两条路都不提交', (tester) async {
    final stubs = await useApp(tester);
    stubs.captcha.usable = true;
    stubs.captcha.paint(ready: true);
    await openLogin(tester);
    await fillAndSubmit(tester);
    expect(find.text(_captchaPending), findsOneWidget);
    expect(stubs.captcha.submissions, isEmpty, reason: '不带验证结果去提交只会被拒，还可能触发站点的风控');
    expect(stubs.account.calls, isEmpty);
  });

  testWidgets('验证过了再登录：在验证页面里提交，成功后接住会话、读资料，关掉对话框', (tester) async {
    final stubs = await useApp(tester);
    stubs.captcha.usable = true;
    stubs.captcha.paint(ready: true, solved: true);
    await openLogin(tester);
    await fillAndSubmit(tester, email: '  someone@example.com ');
    expect(stubs.captcha.submissions, [('someone@example.com', 'secret')]);
    expect(stubs.captcha.profileReads, 1, reason: '登录成功后到首页读一次账号资料');
    expect(stubs.account.savedCookie, 'session=abc', reason: '会话保存下来');
    expect(stubs.account.calls, isEmpty, reason: '能借验证页面提交时就不走直连');
    expect(find.byType(LoginDialog), findsNothing);
    expect(find.text('下层页面'), findsOneWidget);
  });

  testWidgets('验证页面里提交被拒：提示留在表单里，不劝人去站点页', (tester) async {
    final stubs = await useApp(tester);
    stubs.captcha.usable = true;
    stubs.captcha.paint(ready: true, solved: true);
    stubs.captcha.submitResult = const LoginAttempt(LoginOutcome.wrongCredentials, 'x');
    await openLogin(tester);
    await fillAndSubmit(tester);
    expect(find.text(_wrongCredentials), findsOneWidget);
    expect(find.text('用站点登录页'), findsOneWidget, reason: '只留底部那一个入口');
    expect(stubs.account.savedCookie, isNull);
  });

  testWidgets('验证页面建不出来：退回直连提交，结果照常提示', (tester) async {
    final stubs = await useApp(tester);
    stubs.account.result = const LoginAttempt(LoginOutcome.captchaRequired, null);
    await openLogin(tester);
    await fillAndSubmit(tester);
    expect(stubs.account.calls, [('someone@example.com', 'secret')]);
    expect(stubs.captcha.submissions, isEmpty);
    expect(find.text(_captchaRequired), findsOneWidget);
    expect(find.text('用站点登录页'), findsNWidgets(2), reason: '提示行里一个，底部一个');
    await tester.tap(find.text('用站点登录页').first);
    // 换过去的站点登录页停在加载态（转圈），等不到静止：把转场推进过去即可。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(LoginDialog), findsNothing);
    expect(find.byType(LoginDialogFrame), findsOneWidget, reason: '换成了站点登录页的对话框');
    expect(find.byType(LoginPage), findsOneWidget, reason: '站点的登录网页成了当前这一页');
  });

  testWidgets('被站点的防护拦下：同样给出站点登录页入口', (tester) async {
    final stubs = await useApp(tester);
    stubs.account.result = const LoginAttempt(LoginOutcome.cloudflareBlocked, 'https://hanime1.me/');
    await openLogin(tester);
    await fillAndSubmit(tester);
    expect(find.text(_blocked), findsOneWidget);
    expect(find.text('https://hanime1.me/'), findsNothing, reason: '接口给的原文不摆到界面上');
  });

  testWidgets('拿不准的失败：只说登录没成功', (tester) async {
    final stubs = await useApp(tester);
    stubs.account.result = const LoginAttempt(LoginOutcome.unknown, 'HTTP 500');
    await openLogin(tester);
    await fillAndSubmit(tester);
    expect(find.text(_failed), findsOneWidget);
    expect(find.text('HTTP 500'), findsNothing);
  });

  testWidgets('人机验证加载失败：说出原因，能重试', (tester) async {
    final stubs = await useApp(tester);
    await openLogin(tester);
    stubs.captcha.paint(failed: true);
    await tester.pump();
    await tester.pump();
    expect(find.text(_captchaFailed), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(stubs.captcha.retries, 1, reason: '点重试会重建那块网页');
  });

  testWidgets('加载失败：立刻显示失败原因与重试，不再转圈', (tester) async {
    final stubs = await useApp(tester);
    await openLogin(tester);
    stubs.captcha.markFailed('人机验证加载超时');
    await settle(tester);
    expect(find.textContaining('人机验证加载超时'), findsOneWidget, reason: '显示具体原因');
    expect(find.text('重试'), findsOneWidget);
    expect(find.text(_captchaLoading), findsNothing, reason: '不能还停在加载中');
  });

  testWidgets('密码默认藏着，点眼睛才显示', (tester) async {
    await useApp(tester);
    await openLogin(tester);
    bool obscured() => tester.widget<EditableText>(find.descendant(of: passwordField, matching: find.byType(EditableText))).obscureText;
    expect(obscured(), isTrue);
    await tester.tap(find.byIcon(Symbols.visibility_rounded));
    await settle(tester);
    expect(obscured(), isFalse);
    expect(find.byIcon(Symbols.visibility_off_rounded), findsOneWidget);
  });

  testWidgets('右栏从首页推荐里随机挑一张封面，没封面的不挑', (tester) async {
    await useApp(tester, feed: _feed);
    await openLogin(tester);
    final image = tester.widget<AppCachedNetworkImage>(find.byType(AppCachedNetworkImage));
    expect({'https://img.example/a.jpg', 'https://img.example/b.jpg'}, contains(image.imageUrl));
    expect(find.byType(BrandPanel), findsOneWidget, reason: '图片底下仍垫着品牌面板');
    // 缓存组件在测试环境里找不到取临时目录的系统接口，是环境异常，不是界面问题。
    await tester.pump(const Duration(milliseconds: 200));
    tester.takeException();
  });

  testWidgets('窄屏 520×800：收成单栏，关闭按钮挪到表单右上', (tester) async {
    await useApp(tester, viewport: const Size(520, 800));
    await openLogin(tester);
    expect(find.byType(LoginDialog), findsOneWidget);
    expect(find.text('发现 · 追番 · 管理'), findsNothing, reason: '窄屏不放右栏');
    expect(find.byIcon(Symbols.close_rounded), findsOneWidget);
    expect(tester.getRect(captchaPane).size, const Size(captchaBoxWidth, captchaBoxHeight));
    expect(tester.takeException(), isNull);
  });

  testWidgets('备用路线 /login/web：站点登录页的对话框，背景同样轻度模糊', (tester) async {
    await useApp(tester);
    unawaited(router.push<void>('/login/web'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(LoginDialogFrame), findsOneWidget);
    expect(find.byType(LoginDialog), findsNothing);
    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(find.byType(ModalBarrier), findsWidgets);
  });
}