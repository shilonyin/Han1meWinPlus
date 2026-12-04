// 回归测试：顶栏右上角的头像与账号菜单。
//
// 参考的是 YumeZone 的头像下拉菜单：顶部是头像、用户名和两个小胶囊，下面一行状态条，
// 分隔线，三个带图标的菜单项，再一条分隔线，红色的「退出登录」。
//
// 这里守住：
//   · 导航栏不再单独放设置齿轮，设置入口收进菜单；头像是右侧最后一个元素。
//   · 未登录时菜单只留「我的」「设置」「登录」；已登录时弹出完整账号菜单。
//   · 菜单的布局与参考图对齐，并锚在头像下方、右对齐头像右缘。
//   · 菜单项各自跳到对应的页面；退出登录先确认，确认后才真的退出。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/app_design_tokens.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/domain/models/account.dart';
import 'package:han1me_win_plus/src/features/account/account_controller.dart';
import 'package:han1me_win_plus/src/features/account/account_skeleton.dart';
import 'package:han1me_win_plus/src/features/navigation/app_shell.dart';
import 'package:han1me_win_plus/src/features/navigation/account_avatar_button.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';

/// 固定返回一份设置的替身：不读盘、不碰网络。
class _StubSettings extends SettingsController {
  @override
  Future<AppSettings> build() async => const AppSettings();
}

/// 账号替身：直接给出登录状态，退出登录和补拉资料都只记一次调用，不碰网络。
class _StubAccount extends AccountController {
  _StubAccount(this.account);
  final Account? account;
  var logoutCalls = 0;
  var profileCalls = 0;

  @override
  Future<Account?> build() async => account;

  @override
  Future<void> ensureProfile() async {
    profileCalls++;
  }

  @override
  Future<void> logout() async {
    logoutCalls++;
  }
}

const _signedIn = Account(
  cookie: 'session=abc',
  id: '42',
  name: 'tester',
  email: 'tester@example.com',
  avatarUrl: '',
  joinedLabel: '加入于 2024 年 5 月',
);

/// 轻量路由表：只放顶栏会用到的四个地址，被打开的页面用一行字代替。
GoRouter _router() => GoRouter(
  routes: [
    GoRoute(
      path: '/',
      builder: (context, state) => const Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          // 与应用里四处用法一致：透明浮层（实心条底部有 1px 描边，会占掉内容行的高度）。
          child: AppTopNavBar(overlay: true),
        ),
      ),
    ),
    GoRoute(path: '/login', builder: (context, state) => const Text('登录页替身')),
    GoRoute(path: '/settings', builder: (context, state) => const Text('设置页替身')),
    GoRoute(path: '/mine', builder: (context, state) => const Text('我的页替身')),
  ],
);

Future<_StubAccount> _pump(WidgetTester tester, Account? account, {Size viewport = const Size(1600, 900)}) async {
  tester.view.physicalSize = viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final stub = _StubAccount(account);
  final router = _router();
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsProvider.overrideWith(_StubSettings.new),
        accountProvider.overrideWith(() => stub),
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
  return stub;
}

Finder get _avatar => find.byType(AccountAvatarButton);

/// 弹出的菜单面板：以「退出登录」那一项所在的那个面板为准。
Finder get _menuPanel => find.ancestor(of: find.text('退出登录'), matching: find.byType(Material)).first;

Rect _rect(WidgetTester tester, Finder finder) => tester.getRect(finder);

Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(_avatar);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('导航栏不再有设置齿轮，头像是右侧最后一个元素', (tester) async {
    await _pump(tester, _signedIn);
    final bar = find.byType(AppTopNavBar);
    expect(
      find.descendant(of: bar, matching: find.byIcon(Symbols.settings_rounded)),
      findsNothing,
      reason: '设置入口收进了头像菜单',
    );
    final avatar = _rect(tester, _avatar);
    final search = _rect(tester, find.text('搜索视频、作者、标签…'));
    expect(avatar.left, greaterThan(search.right), reason: '头像在搜索框右侧');
    // 导航栏右侧仍给窗口按钮留出 150：头像右缘就落在这条线上，紧邻窗口按钮。
    expect(_rect(tester, bar).right - avatar.right, closeTo(150, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('未登录：点头像弹精简菜单，能进「我的」页，也能去登录', (tester) async {
    await _pump(tester, null);
    await _openMenu(tester);
    // 没有账号信息可摆：只有「我的」「设置」「登录」，菜单不带头部。
    expect(find.text('我的'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget, reason: '未登录也要能改代理、语言这些本地设置');
    expect(find.text('登录'), findsOneWidget);
    expect(find.text('退出登录'), findsNothing);
    expect(find.text('账号管理'), findsNothing);
    expect(find.byType(PopupMenuDivider), findsNothing);
    final mine = _rect(tester, find.text('我的'));
    final settings = _rect(tester, find.text('设置'));
    final login = _rect(tester, find.text('登录'));
    expect(settings.top, greaterThan(mine.bottom), reason: '设置在「我的」下面');
    expect(login.top, greaterThan(settings.bottom), reason: '登录在最下面');
    expect(login.left, closeTo(mine.left, 1), reason: '各项文字左缘对齐');
    expect(settings.left, closeTo(mine.left, 1), reason: '各项文字左缘对齐');

    await tester.tap(find.text('登录'));
    await tester.pumpAndSettle();
    expect(find.text('登录页替身'), findsOneWidget, reason: '登录是对话框路由');

    await _pump(tester, null);
    await _openMenu(tester);
    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    expect(find.text('我的页替身'), findsOneWidget, reason: '未登录也进得了「我的」页');
  });

  testWidgets('已登录：点头像弹出账号菜单，布局对齐参考图', (tester) async {
    await _pump(tester, _signedIn);
    await _openMenu(tester);

    // 顶部：头像在左，用户名在右；两个小胶囊排在用户名下面。
    final menuAvatar = find.descendant(of: _menuPanel, matching: find.byIcon(Symbols.person_rounded)).first;
    final name = find.text('tester');
    expect(_rect(tester, menuAvatar).right, lessThanOrEqualTo(_rect(tester, name).left));
    // 两个胶囊说的是账号的两件事：来源站点、站上的 ID。没有信息量的「已登录」不再占一位。
    final member = find.text('hanime1.com');
    final level = find.text('ID 42');
    expect(find.text('已登录'), findsNothing, reason: '用户名有内容时不再写一个「已登录」');
    // 头像居中对齐「用户名 + 胶囊」这一整块：参考图里用户名偏上、胶囊偏下。
    final block = Rect.fromLTRB(0, _rect(tester, name).top, 0, _rect(tester, level).bottom);
    expect(_rect(tester, menuAvatar).center.dy, closeTo(block.center.dy, 1.5));
    expect(_rect(tester, member).top, greaterThanOrEqualTo(_rect(tester, name).bottom));
    expect(_rect(tester, level).left, greaterThan(_rect(tester, member).right), reason: '第二个胶囊排在第一个右边');
    expect(_rect(tester, level).center.dy, closeTo(_rect(tester, member).center.dy, 1));

    // 状态条在胶囊下面。
    final joined = find.text('加入于 2024 年 5 月');
    expect(_rect(tester, joined).top, greaterThan(_rect(tester, member).bottom));

    // 分隔线、三个菜单项、再一条分隔线、红色的退出登录，自上而下。
    expect(find.byType(PopupMenuDivider), findsNWidgets(2));
    final order = ['tester', '我的', '账号管理', '设置', '退出登录'].map((label) => _rect(tester, find.text(label)).top).toList();
    for (var i = 1; i < order.length; i++) {
      expect(order[i], greaterThan(order[i - 1]), reason: '自上而下的顺序不对');
    }
    final dividerTops = [for (final e in find.byType(PopupMenuDivider).evaluate()) (e.renderObject! as RenderBox).localToGlobal(Offset.zero).dy]..sort();
    // 从上往下只有一条内容左缘：头像、分隔线、菜单项图标都对齐在面板内边距上。
    final itemIcons = [for (final icon in [Symbols.switch_account_rounded, Symbols.settings_rounded, Symbols.logout_rounded]) _rect(tester, find.descendant(of: _menuPanel, matching: find.byIcon(icon)))];
    for (final icon in itemIcons) {
      expect(icon.left, closeTo(_rect(tester, menuAvatar).left, 1), reason: '菜单项图标与头像左缘对齐');
    }
    // 站点名要完整显示，不能被旁边的 ID 胶囊挤成省略号。
    final siteChip = find.ancestor(of: find.text('hanime1.com'), matching: find.byType(Container)).first;
    expect(_rect(tester, find.text('hanime1.com')).right, lessThanOrEqualTo(_rect(tester, siteChip).right), reason: '站点胶囊放得下整个站点名');
    expect(tester.widget<Text>(find.text('hanime1.com')).overflow, isNotNull);
    expect(dividerTops[0], greaterThan(_rect(tester, joined).bottom), reason: '第一条分隔线在头部下面');
    expect(dividerTops[0], lessThan(_rect(tester, find.text('我的')).top));
    expect(dividerTops[1], greaterThan(_rect(tester, find.text('设置')).bottom));
    expect(dividerTops[1], lessThan(_rect(tester, find.text('退出登录')).top));
    final scheme = Theme.of(tester.element(_menuPanel)).colorScheme;
    expect(tester.widget<Text>(find.text('退出登录')).style?.color, scheme.error, reason: '退出登录是红色的');

    // 锚在头像下方，右缘对齐头像右缘，整体在窗口内。
    final avatar = _rect(tester, _avatar);
    final panel = _rect(tester, _menuPanel);
    expect(panel.top, greaterThan(avatar.bottom));
    expect(panel.top - avatar.bottom, lessThan(24), reason: '菜单紧贴头像下方');
    expect(panel.right, closeTo(avatar.right, 1), reason: '右对齐头像右缘');
    expect(panel.left, greaterThan(0));
    expect(panel.bottom, lessThan(900));
  });

  testWidgets('菜单打开时头像带一圈展开态，关掉后恢复', (tester) async {
    await _pump(tester, _signedIn);
    Container avatar() => tester.widget<Container>(find.descendant(of: _avatar, matching: find.byType(Container)).first);
    expect(avatar().foregroundDecoration, isNull);
    await _openMenu(tester);
    final ring = avatar().foregroundDecoration;
    expect(ring, isNotNull, reason: '打开时头像外有一圈环，交代面板从哪儿来');
    expect((ring! as BoxDecoration).border!.top.color, AppDesignTokens.inkOf(tester.element(_avatar)), reason: '环用文字色：主题色的环压在主题色的头像上看不出来');
    expect(tester.getRect(_avatar).width, 40, reason: '展开态不改变头像的占位');
    await tester.tapAt(const Offset(40, 600));
    await tester.pumpAndSettle();
    expect(find.text('退出登录'), findsNothing);
    expect(avatar().foregroundDecoration, isNull);
  });

  testWidgets('有资料但没有昵称：名字退到邮箱前半段，ID 胶囊照常显示', (tester) async {
    await _pump(tester, const Account(cookie: 'cookie-for-tests', id: '7', email: 'someone@example.com'));
    await _openMenu(tester);
    expect(find.text('someone'), findsOneWidget);
    expect(find.text('ID 7'), findsOneWidget);
    expect(find.byType(AccountSkeleton), findsNothing, reason: '资料是齐的，不放骨架');
  });

  testWidgets('登录了但资料还没回来：名字和 ID 的位置是占位骨架，不写「已登录」', (tester) async {
    final stub = await _pump(tester, const Account(cookie: 'cookie-for-tests'));
    await tester.tap(_avatar);
    // 骨架有循环的呼吸动画，等不到「静止」：把菜单的转场推进过去即可。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(AccountSkeleton), findsNWidgets(2), reason: '名字一根，ID 胶囊一根');
    expect(find.text('已登录'), findsNothing);
    expect(find.text('退出登录'), findsOneWidget, reason: '登录态是确定的，该有的操作都在');
    expect(find.text('加入于'), findsNothing, reason: '加入时间要等资料回来');
    expect(stub.profileCalls, 1, reason: '打开菜单时补拉一次资料');
  });

  testWidgets('没有加入时间时，菜单不显示状态条那一行', (tester) async {
    await _pump(tester, const Account(cookie: 'session=abc', id: '7', name: 'newbie'));
    await _openMenu(tester);
    expect(find.text('ID 7'), findsOneWidget);
    expect(find.byType(PopupMenuDivider), findsNWidgets(2));
    expect(find.textContaining('加入于'), findsNothing);
  });

  testWidgets('点「设置」进设置页，点「我的」进我的页', (tester) async {
    await _pump(tester, _signedIn);
    await _openMenu(tester);
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(find.text('设置页替身'), findsOneWidget);

    await _pump(tester, _signedIn);
    await _openMenu(tester);
    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    expect(find.text('我的页替身'), findsOneWidget);
  });

  testWidgets('点「退出登录」先确认，确认后才真的退出', (tester) async {
    final stub = await _pump(tester, _signedIn);
    await _openMenu(tester);
    await tester.tap(find.text('退出登录'));
    await tester.pumpAndSettle();
    expect(find.text('确定要退出当前账号吗？'), findsOneWidget, reason: '先弹确认');
    expect(stub.logoutCalls, 0, reason: '没确认之前不退出');

    await tester.tap(find.widgetWithText(FilledButton, '退出登录'));
    await tester.pumpAndSettle();
    expect(stub.logoutCalls, 1);
  });

  testWidgets('窄屏 520×800：菜单不越出窗口', (tester) async {
    await _pump(tester, _signedIn, viewport: const Size(520, 800));
    // 导航栏在窄屏下本来就放不下、会横向溢出，是另行处理的既有问题；
    // 这里只确认它是那条溢出，再往下验证菜单。
    final known = tester.takeException();
    expect(known, isA<FlutterError>().having((e) => e.toString(), 'text', contains('overflowed')), reason: '窄屏下导航栏的溢出是已知问题；除此之外不该有别的异常');
    await tester.tap(_avatar, warnIfMissed: false);
    await tester.pumpAndSettle();
    final panel = _rect(tester, _menuPanel);
    expect(panel.left, greaterThanOrEqualTo(0));
    expect(panel.right, lessThanOrEqualTo(520));
    expect(panel.bottom, lessThanOrEqualTo(800));
    expect(tester.takeException(), isNull, reason: '菜单自身不溢出');
  });
}
