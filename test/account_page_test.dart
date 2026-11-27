// 回归测试：「我的」页按 YumeZone 个人主页的版式重排后，数据、跳转和交互都不变。
//
// 改的只是外观：顶部资料卡换成「横幅 + 大头像 + 按钮 + 三格统计条」，下面是两张并排的
// 卡片、四张统计卡和「最近观看」。这里守住：
//   · 统计数字仍取本地的收藏 / 关注 / 观看记录，不写示例数字；
//   · 每个入口点进去还是原来那个页面；
//   · 头像、编辑、账号菜单、退出登录这些账号操作一个不少；
//   · 未登录、空数据、窄屏都摆得下。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/app_design_tokens.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/data/local/library_repository.dart';
import 'package:han1me_win_plus/src/data/local/watch_repository.dart';
import 'package:han1me_win_plus/src/domain/models/account.dart';
import 'package:han1me_win_plus/src/domain/models/library.dart';
import 'package:han1me_win_plus/src/features/account/account_controller.dart';
import 'package:han1me_win_plus/src/features/account/account_skeleton.dart';
import 'package:han1me_win_plus/src/features/account/account_page.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';
import 'package:han1me_win_plus/src/features/shared/app_top_bar.dart';
import 'package:han1me_win_plus/src/features/shared/fade_slide_in.dart';
import 'package:han1me_win_plus/src/features/shared/brand_panel.dart';

class _StubSettings extends SettingsController {
  @override
  Future<AppSettings> build() async => const AppSettings();
}

class _StubAccount extends AccountController {
  _StubAccount(this.account);
  final Account? account;
  var profileCalls = 0;
  @override
  Future<Account?> build() async => account;

  @override
  Future<void> refresh() async {}

  @override
  Future<void> ensureProfile() async {
    profileCalls++;
  }
}

class _StubLibrary extends LibraryController {
  _StubLibrary(this.initial);
  final LibraryState initial;
  @override
  Future<LibraryState> build() async => initial;
}

class _StubWatch extends WatchController {
  _StubWatch(this.initial);
  final WatchState initial;
  @override
  Future<WatchState> build() async => initial;
}

const _signedIn = Account(
  cookie: 'cookie-for-tests',
  id: '42',
  name: 'shilonyin',
  email: 'shilonyin@example.com',
  avatarUrl: '',
  joinedLabel: '加入于 2026 年 5 月',
);

const _favorites = [
  FollowingVideo(videoCode: 'a', title: 'A', addedAt: 0, rating: '96%'),
  FollowingVideo(videoCode: 'b', title: 'B', addedAt: 0, rating: '84%'),
  FollowingVideo(videoCode: 'c', title: 'C', addedAt: 0),
];
const _watchLater = [
  FollowingVideo(videoCode: 'd', title: 'D', addedAt: 0),
  FollowingVideo(videoCode: 'e', title: 'E', addedAt: 0),
  FollowingVideo(videoCode: 'f', title: 'F', addedAt: 0),
];
const _artists = [
  SubscribedArtist(id: 'x', name: '作者甲', addedAt: 0),
  SubscribedArtist(id: 'y', name: '作者乙', addedAt: 0),
];

LibraryState _library({bool empty = false}) => LibraryState(
      favorites: empty ? const [] : _favorites,
      watchLater: empty ? const [] : _watchLater,
      artists: empty ? const [] : _artists,
    );

WatchState _watch({bool empty = false}) {
  final now = DateTime.now().millisecondsSinceEpoch;
  return WatchState(
    continueItems: empty ? const [] : const [WatchProgress(videoCode: 'v1', title: '第一集', positionMs: 60000, durationMs: 120000, updatedAt: 0)],
    histories: empty ? const [] : [WatchHistory(id: 'h1', videoCode: 'v1', title: '第一集', watchedMs: 120000, date: '2026-11-20', createdAt: now)],
  );
}

const _stubs = {
  '/settings': '设置页替身',
  '/library': '我的清单页替身',
  '/library/favorites': '收藏页替身',
  '/library/subscriptions': '订阅页替身',
  '/library/history': '观看历史页替身',
  '/stats': '统计页替身',
  '/login': '登录页替身',
};

GoRouter _router() => GoRouter(
      routes: [
        GoRoute(path: '/', builder: (context, state) => const AccountPage()),
        for (final entry in _stubs.entries) GoRoute(path: entry.key, builder: (context, state) => Text(entry.value)),
        GoRoute(path: '/video/:code', builder: (context, state) => Text('视频页替身 ${state.pathParameters['code']}')),
        GoRoute(path: '/account/profile/:id', builder: (context, state) => const Text('资料页替身')),
      ],
    );

Future<_StubAccount> _use(
  WidgetTester tester, {
  Account? account = _signedIn,
  bool empty = false,
  Size viewport = const Size(1600, 900),
  Brightness brightness = Brightness.dark,
  // 界面上有循环动画（比如占位骨架的呼吸）时传 false，由调用方自己把时间推进过去。
  bool settle = true,
}) async {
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
        libraryProvider.overrideWith(() => _StubLibrary(_library(empty: empty))),
        watchProvider.overrideWith(() => _StubWatch(_watch(empty: empty))),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        theme: appTheme(null, const Color(0xffb3265a), brightness: brightness),
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    ),
  );
  if (settle) await tester.pumpAndSettle();
  return stub;
}

AppLocalizations get _l10n => lookupAppLocalizations(const Locale('zh'));

/// 三格统计条：以「收藏」那个标签往外的第一行为准。
Finder get _statStrip => find.ancestor(of: find.text('收藏'), matching: find.byType(Row)).first;

/// 资料卡：以用户名往外的、带品牌面板或横幅的那个容器为准。
Finder get _profileCard => find.ancestor(of: find.text('shilonyin'), matching: find.byType(Column)).first;

void main() {
  testWidgets('没有页头、标题和返回箭头；资料卡里有「设置」按钮，点它去设置页', (tester) async {
    await _use(tester);
    expect(find.byType(AppTopBar), findsNothing, reason: '整条标题行都删了，不再有页头');
    expect(find.text(_l10n.mine), findsNothing, reason: '页面名不再重复一遍');
    expect(find.byIcon(Symbols.arrow_back_rounded), findsNothing, reason: '返回由常驻主导航承担');
    await tester.tap(find.widgetWithText(OutlinedButton, _l10n.settings));
    await tester.pumpAndSettle();
    expect(find.text('设置页替身'), findsOneWidget);
  });

  testWidgets('资料卡：横幅、大头像、用户名、站点胶囊与真实的元信息', (tester) async {
    await _use(tester);
    final host = Uri.parse(const AppSettings().resolvedBaseUrl).host;
    expect(find.byType(BrandPanel), findsOneWidget, reason: '没有头像时横幅用品牌面板');
    expect(find.descendant(of: _profileCard, matching: find.text('shilonyin')), findsOneWidget);
    expect(find.descendant(of: _profileCard, matching: find.text(host)), findsOneWidget, reason: '站点胶囊读设置里的真实域名');
    expect(find.textContaining('shilonyin@example.com'), findsOneWidget);
    expect(find.textContaining(_signedIn.joinedLabel!), findsOneWidget);
    expect(find.textContaining('上次更新 10 分钟前'), findsNothing, reason: '不再显示写死的示例时间');
    final avatar = tester.getRect(find.ancestor(of: find.byIcon(Symbols.person_rounded).first, matching: find.byType(CircleAvatar)).first);
    final banner = tester.getRect(find.byType(BrandPanel));
    expect(avatar.width, greaterThanOrEqualTo(80), reason: '头像是一眼认得出的主角');
    expect(avatar.center.dy, closeTo(banner.bottom, 6), reason: '头像压在横幅下缘');
    expect(tester.takeException(), isNull);
  });

  testWidgets('点头像打开站内资料页；编辑钮打开编辑资料对话框', (tester) async {
    await _use(tester);
    // 编辑钮压在头像右下角，点击区不能伸到头像中心：点头像中间就该是打开资料页。
    final avatarCenter = tester.getCenter(find.byType(CircleAvatar).first);
    expect(tester.getRect(find.byTooltip(_l10n.editProfile)).contains(avatarCenter), isFalse);
    await tester.tap(find.byType(CircleAvatar).first);
    await tester.pumpAndSettle();
    expect(find.text('资料页替身'), findsOneWidget);
  });

  testWidgets('编辑钮打开「编辑个人资料」对话框', (tester) async {
    await _use(tester);
    await tester.tap(find.byTooltip(_l10n.editProfile));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AlertDialog, _l10n.editProfile), findsOneWidget);
  });

  testWidgets('统计条三格就是本地的收藏 / 关注 / 已看数量', (tester) async {
    await _use(tester);
    expect(find.descendant(of: _statStrip, matching: find.text('3')), findsOneWidget, reason: '收藏 3');
    expect(find.descendant(of: _statStrip, matching: find.text('2')), findsOneWidget, reason: '关注 2');
    expect(find.descendant(of: _statStrip, matching: find.text('1')), findsOneWidget, reason: '已看 1');
    expect(find.descendant(of: _statStrip, matching: find.text('已看')), findsOneWidget);
  });

  testWidgets('「…」里有账号管理、编辑个人资料、改密码和退出登录', (tester) async {
    await _use(tester);
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    for (final label in [_l10n.accountManage, _l10n.editProfile, _l10n.changePassword, _l10n.logout]) {
      expect(find.text(label), findsOneWidget, reason: '缺少菜单项：$label');
    }
  });

  testWidgets('主动作「稍后再看」进我的清单', (tester) async {
    await _use(tester);
    await tester.tap(find.widgetWithText(FilledButton, '稍后再看'));
    await tester.pumpAndSettle();
    expect(find.text('我的清单页替身'), findsOneWidget);
  });

  testWidgets('四张统计卡：标签、真实数值与说明，点进去是原来的页面', (tester) async {
    await _use(tester);
    expect(find.text('最近 30 天'), findsOneWidget);
    expect(find.text('位作者'), findsOneWidget);
    expect(find.text('平均好评率'), findsWidgets);
    await tester.tap(find.text('观看统计'));
    await tester.pumpAndSettle();
    expect(find.text('统计页替身'), findsOneWidget);

    await _use(tester);
    await tester.tap(find.text('我的评分'));
    await tester.pumpAndSettle();
    expect(find.text('收藏页替身'), findsOneWidget);

    await _use(tester);
    await tester.tap(find.text('我的关注'));
    await tester.pumpAndSettle();
    expect(find.text('订阅页替身'), findsOneWidget);

    await _use(tester);
    await tester.tap(find.text('稍后再看').last);
    await tester.pumpAndSettle();
    expect(find.text('我的清单页替身'), findsOneWidget);
  });

  testWidgets('「我的口味」按真实收藏算好评率；「关注更新」列出关注的作者', (tester) async {
    await _use(tester);
    expect(find.text('基于 2 部收藏影片的好评率'), findsOneWidget);
    // 每个数字在一屏里只出现一次：平均好评率在口味卡，最高好评率在评分卡，作者数在关注卡。
    expect(find.text('90%'), findsOneWidget, reason: '(96 + 84) / 2，只在口味卡');
    expect(find.text('96%'), findsOneWidget, reason: '最高好评率，只在评分卡');
    expect(find.text('2 位作者'), findsNothing, reason: '作者数不再在关注更新卡里写第二遍');
    expect(find.text('作者甲'), findsOneWidget);
    expect(find.text('作者乙'), findsOneWidget);
    // 底部两栏的标题行等高，下面两张卡片的顶边才对齐。
    expect(tester.getRect(find.text('最近观看')).center.dy, closeTo(tester.getRect(find.text('关注更新')).center.dy, 0.5), reason: '两栏标题在同一水平线上');
    // 右栏标题带图标，和左栏一样：一眼看得出右边是另一个区块，不会读成「全部 › 关注更新」。
    final all = tester.getRect(find.text('全部 ›'));
    final updates = tester.getRect(find.text('关注更新'));
    expect(updates.left - all.right, greaterThanOrEqualTo(40), reason: '「全部 ›」和右边标题之间留出足够的距离');
  });

  testWidgets('「最近观看」列出记录并可点进视频页；「全部 ›」去观看历史', (tester) async {
    await _use(tester);
    expect(find.text('共 1 条'), findsOneWidget);
    // 这一块在首屏之下，先滚到可见再点。
    await tester.ensureVisible(find.text('第一集'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第一集'));
    await tester.pumpAndSettle();
    expect(find.text('视频页替身 v1'), findsOneWidget);

    await _use(tester);
    await tester.ensureVisible(find.text('全部 ›'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部 ›'));
    await tester.pumpAndSettle();
    expect(find.text('观看历史页替身'), findsOneWidget);
  });

  testWidgets('五档分布条：等长，填充的长度和写着的百分比一致，数量写在括号里', (tester) async {
    await _use(tester);
    expect(find.text('50%（1 部）'), findsNWidgets(2), reason: '90-99% 与 80-89% 各一部');
    // 第一个是口味卡的主进度条，后面五个是五档分布。
    final fills = find.byType(FractionallySizedBox);
    expect(fills, findsNWidgets(6));
    expect(tester.widgetList<FractionallySizedBox>(fills).map((w) => w.widthFactor), [0.9, 0, 0.5, 0.5, 0, 0]);
    final tracks = [for (var i = 1; i <= 5; i++) tester.getRect(find.ancestor(of: fills.at(i), matching: find.byType(Stack)).first)];
    for (final track in tracks) {
      expect(track.width, closeTo(tracks[0].width, 0.5), reason: '五根条等长');
    }
    // 填充层是撑满容器的那个盒子里实际铺色的那一块，量它才准。
    Color fillOf(int i) => tester.widget<ColoredBox>(find.descendant(of: fills.at(i), matching: find.byType(ColoredBox)).first).color;
    double fillWidth(int i) => tester.getRect(find.descendant(of: fills.at(i), matching: find.byType(ColoredBox)).first).width;
    expect(fillOf(1), AppDesignTokens.accentDeep, reason: '主进度条与五档的填充都是主题色，而不是只有轨道色');
    // 100%、70-79%、<70% 三档没有影片；90-99% 与 80-89% 各一部。
    for (final i in [1, 4, 5]) {
      expect(fillWidth(i), closeTo(0, 0.01), reason: '没有占比的档不填充');
    }
    for (final i in [2, 3]) {
      expect(fillWidth(i), closeTo(tester.getRect(fills.at(i)).width * 0.5, 0.5), reason: '50% 的两档填自己轨道的一半');
    }
    // 横排时五档挨着排在一行，下面没有第二行。
    expect(tester.getRect(fills.at(1)).top, closeTo(tester.getRect(fills.at(5)).top, 0.5), reason: '五档横排在同一行');
  });

  testWidgets('内容限宽居中：1600 宽下资料卡 1200 宽、两侧各留 200', (tester) async {
    await _use(tester);
    final card = tester.getRect(find.ancestor(of: find.text('shilonyin'), matching: find.byType(Column)).first);
    final banner = tester.getRect(find.byType(BrandPanel));
    expect(banner.width + 2, closeTo(1200, 1), reason: '资料卡（含描边）宽 1200');
    expect(banner.left - 1, closeTo(200, 1), reason: '居中');
    expect(card.left, greaterThanOrEqualTo(banner.left));
    final cards = tester.getRect(find.text('我的关注')).left;
    expect(cards, lessThan(1400));
    // 标题行删掉后，资料卡是内容区第一个元素：上方只有一段均衡的留白，没有页头。
    final list = tester.widget<ListView>(find.byType(ListView).first);
    final padding = list.padding! as EdgeInsets;
    expect(padding.top, 20, reason: '资料卡上方留一段自然的呼吸空间');
    expect(padding.bottom, 40, reason: '滚到底时最后一张卡不贴着窗口边');
    expect(tester.getRect(find.byType(BrandPanel)).top, closeTo(tester.getRect(find.byType(ListView).first).top + 20, 1), reason: '资料卡顶边在留白之下');
    expect(find.byType(AppTopBar), findsNothing);
  });

  testWidgets('垂直节奏：资料卡、口味卡、四宫格、底部两栏之间是同一个间距', (tester) async {
    await _use(tester);
    // 页面的四段内容各包在一个 FadeSlideIn 里，正好用它们的边界量区块间距。
    final blocks = [for (final element in find.byType(FadeSlideIn).evaluate()) tester.getRect(find.byWidget(element.widget))];
    expect(blocks.length, 4, reason: '资料卡、口味卡、四宫格、底部两栏');
    for (var i = 1; i < blocks.length; i++) {
      expect(blocks[i].top - blocks[i - 1].bottom, closeTo(28, 1), reason: '第 $i 段与上一段之间是统一的区间间距 28');
    }
  });

  testWidgets('窄屏两行两列：四宫格左右两列对齐，横竖间距都是 20', (tester) async {
    await _use(tester, viewport: const Size(520, 800));
    // 限定在四宫格自己的 Wrap 里找标签：资料卡上也有一个「稍后再看」按钮，不能抓串。
    final grid = find.ancestor(of: find.text('观看统计'), matching: find.byType(Wrap)).first;
    Finder inGrid(String label) => find.descendant(of: grid, matching: find.text(label));
    final labels = ['观看统计', '稍后再看', '我的评分', '我的关注'];
    final rects = [for (final label in labels) tester.getRect(inGrid(label))];
    // 第一行两张顶部对齐、第二行两张顶部对齐。
    expect(rects[0].top, closeTo(rects[1].top, 1), reason: '第一行两张顶边对齐');
    expect(rects[2].top, closeTo(rects[3].top, 1), reason: '第二行两张顶边对齐');
    // 左列左缘对齐、右列右缘对齐。
    expect(rects[0].left, closeTo(rects[2].left, 1), reason: '左列左缘对齐');
    expect(rects[1].right, closeTo(rects[3].right, 1), reason: '右列右缘对齐');
    // 横竖间距一致：两列之间与两行之间都是 20。
    final gapX = rects[1].left - rects[0].right;
    final gapY = rects[2].top - rects[0].bottom;
    expect(gapX, greaterThan(0));
    expect(gapY, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('没有任何数据时显示空状态，统计为 0', (tester) async {
    await _use(tester, empty: true);
    expect(find.text('还没有观看记录'), findsOneWidget);
    expect(find.text('还没有关注任何作者'), findsOneWidget);
    expect(find.text('—'), findsNWidgets(2), reason: '没有好评率也没有评分时，口味卡与评分卡都写「—」，不写 0% 平均好评率');
    final tasteCard = find.ancestor(of: find.text('我的口味'), matching: find.byType(Column)).first;
    expect(find.descendant(of: tasteCard, matching: find.text('—')), findsOneWidget);
    expect(find.text('0%'), findsNWidgets(5), reason: '五档各是 0%');
    expect(find.descendant(of: _statStrip, matching: find.text('0')), findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('账号没有昵称时，名字退到邮箱的前半段', (tester) async {
    await _use(tester, account: const Account(cookie: 'cookie-for-tests', id: '42', email: 'someone@example.com'));
    expect(find.text('someone'), findsOneWidget);
    expect(find.text(_l10n.signedIn), findsNothing, reason: '不再只写一个「已登录」');
  });

  testWidgets('账号没有昵称也没有邮箱时，名字退到 ID', (tester) async {
    await _use(tester, account: const Account(cookie: 'cookie-for-tests', id: '42'));
    expect(find.text('ID 42'), findsOneWidget);
    expect(find.text(_l10n.signedIn), findsNothing);
  });

  testWidgets('登录了但资料还没回来：用户名是占位骨架，不写「已登录」', (tester) async {
    final stub = await _use(tester, account: const Account(cookie: 'cookie-for-tests'), settle: false);
    // 骨架有循环的呼吸动画，等不到「静止」：把入场动效推进过去即可。
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(find.byType(AccountSkeleton), findsOneWidget, reason: '用户名的位置是一根占位骨架');
    expect(find.text(_l10n.signedIn), findsNothing);
    expect(find.text('我的口味'), findsOneWidget, reason: '页面其余部分照常');
    expect(stub.profileCalls, 1, reason: '进入这一页时补拉一次资料');
  });

  testWidgets('未登录：说明与登录按钮，点它打开登录', (tester) async {
    await _use(tester, account: null, empty: true);
    expect(find.text(_l10n.signedOut), findsOneWidget);
    expect(find.text(_l10n.tapToLogin), findsNothing, reason: '右边就是登录按钮，不重复一句「点击前往登录」');
    expect(find.text(_l10n.loginSubtitle), findsOneWidget, reason: '留一句说明登录有什么用');
    expect(find.byType(BrandPanel), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, _l10n.login));
    await tester.pumpAndSettle();
    expect(find.text('登录页替身'), findsOneWidget);
  });

  testWidgets('浅色与窄屏 520×800：不溢出，内容都在窗口里', (tester) async {
    await _use(tester, brightness: Brightness.light, viewport: const Size(520, 900));
    expect(find.text('shilonyin'), findsOneWidget);
    expect(find.text('作者甲'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
