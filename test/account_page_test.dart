// 回归测试：「我的」页按 YumeZone 个人主页的版式重排后，数据、跳转和交互都不变。
//
// 改的只是外观：顶部资料卡换成「横幅 + 大头像 + 按钮 + 三格统计条」，下面是两张并排的
// 卡片、四张统计卡和「最近观看」。这里守住：
//   · 统计数字仍取本地的收藏 / 关注 / 观看记录，不写示例数字；
//   · 每个入口点进去还是原来那个页面；
//   · 头像、编辑、账号菜单、退出登录这些账号操作一个不少；
//   · 未登录、空数据、窄屏都摆得下。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:path/path.dart' as path;
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/platform_paths.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/data/local/library_repository.dart';
import 'package:han1me_win_plus/src/data/local/watch_repository.dart';
import 'package:han1me_win_plus/src/domain/models/account.dart';
import 'package:han1me_win_plus/src/domain/models/library.dart';
import 'package:han1me_win_plus/src/features/account/account_controller.dart';
import 'package:han1me_win_plus/src/features/account/account_skeleton.dart';
import 'package:han1me_win_plus/src/features/account/account_page.dart';
import 'package:han1me_win_plus/src/features/account/profile_ambient_backdrop.dart';
import 'package:han1me_win_plus/src/features/account/profile_banner_store.dart';
import 'package:han1me_win_plus/src/features/library/remote_library_controller.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';
import 'package:han1me_win_plus/src/features/shared/app_image_cache.dart';
import 'package:han1me_win_plus/src/features/shared/hero_image_filter.dart';
import 'package:han1me_win_plus/src/features/shared/app_top_bar.dart';
import 'package:han1me_win_plus/src/features/shared/fade_slide_in.dart';
import 'package:han1me_win_plus/src/features/shared/underline_tab_strip.dart';
import 'package:han1me_win_plus/src/features/shared/brand_panel.dart';
import 'package:han1me_win_plus/src/features/shared/video_card.dart';

class _StubSettings extends SettingsController {
  _StubSettings([this._seed = const AppSettings()]);

  final AppSettings _seed;

  @override
  Future<AppSettings> build() async => _seed;

  @override
  Future<void> saveChanges(
    AppSettings Function(AppSettings current) transform,
  ) async {
    final current = state.valueOrNull ?? _seed;
    state = AsyncData(transform(current));
  }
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
    continueItems: empty
        ? const []
        : const [
            WatchProgress(
              videoCode: 'v1',
              title: '第一集',
              positionMs: 60000,
              durationMs: 120000,
              updatedAt: 0,
            ),
          ],
    histories: empty
        ? const []
        : [
            WatchHistory(
              id: 'h1',
              videoCode: 'v1',
              title: '第一集',
              watchedMs: 120000,
              date: '2026-11-20',
              createdAt: now,
            ),
          ],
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
    for (final entry in _stubs.entries)
      GoRoute(path: entry.key, builder: (context, state) => Text(entry.value)),
    GoRoute(
      path: '/video/:code',
      builder: (context, state) =>
          Text('视频页替身 ${state.pathParameters['code']}'),
    ),
    GoRoute(
      path: '/account/profile/:id',
      builder: (context, state) => const Text('资料页替身'),
    ),
    // 作者页的路由只认 query 参数 `name`，没有 `:name` 路径段。
    GoRoute(
      path: '/author',
      builder: (context, state) =>
          Text('作者页替身 ${state.uri.queryParameters['name']}'),
    ),
  ],
);

Future<(_StubAccount, _StubSettings)> _useWithSettings(
  WidgetTester tester, {
  Account? account = _signedIn,
  bool empty = false,
  Size viewport = const Size(1600, 900),
  Brightness brightness = Brightness.dark,
  // 界面上有循环动画（比如占位骨架的呼吸）时传 false，由调用方自己把时间推进过去。
  bool settle = true,
  // 在线观看历史；默认不覆盖，走真实 provider（未登录抛错，页面退回本地记录）。
  List<FollowingVideo>? remoteHistory,
  WatchState? watchOverride,
  AppSettings settings = const AppSettings(),
}) async {
  tester.view.physicalSize = viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final stub = _StubAccount(account);
  final settingsStub = _StubSettings(settings);
  final router = _router();
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsProvider.overrideWith(() => settingsStub),
        accountProvider.overrideWith(() => stub),
        libraryProvider.overrideWith(
          () => _StubLibrary(_library(empty: empty)),
        ),
        watchProvider.overrideWith(
          () => _StubWatch(watchOverride ?? _watch(empty: empty)),
        ),
        if (remoteHistory != null)
          remoteLibraryProvider.overrideWith(
            (ref) async => RemoteLibrary(
              watchLater: const [],
              favorites: const [],
              playlists: const [],
              subscriptionArtists: const [],
              subscriptions: const [],
              history: remoteHistory,
            ),
          ),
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
  return (stub, settingsStub);
}

Future<_StubAccount> _use(
  WidgetTester tester, {
  Account? account = _signedIn,
  bool empty = false,
  Size viewport = const Size(1600, 900),
  Brightness brightness = Brightness.dark,
  bool settle = true,
  List<FollowingVideo>? remoteHistory,
}) async {
  final (stub, _) = await _useWithSettings(
    tester,
    account: account,
    empty: empty,
    viewport: viewport,
    brightness: brightness,
    settle: settle,
    remoteHistory: remoteHistory,
  );
  return stub;
}

AppLocalizations get _l10n => lookupAppLocalizations(const Locale('zh'));

/// 紧凑统计行：以「收藏」标签往外的整条统计 Row 为准（位于所有单项的共同父行）。
Finder get _statStrip => find
    .ancestor(of: find.text(_l10n.favorite), matching: find.byType(Row))
    .at(1);

/// 资料卡：以用户名往外的、带品牌面板或横幅的那个容器为准。
Finder get _profileCard => find
    .ancestor(of: find.text('shilonyin'), matching: find.byType(Column))
    .first;

void main() {
  testWidgets('没有页头、标题和返回箭头；头部有「设置」图标钮，点它去设置页', (tester) async {
    await _use(tester);
    expect(find.byType(AppTopBar), findsNothing, reason: '整条标题行都删了，不再有页头');
    expect(find.text(_l10n.mine), findsNothing, reason: '页面名不再重复一遍');
    expect(
      find.byIcon(Symbols.arrow_back_rounded),
      findsNothing,
      reason: '返回由常驻主导航承担',
    );
    await tester.tap(find.byTooltip(_l10n.settings));
    await tester.pumpAndSettle();
    expect(find.text('设置页替身'), findsOneWidget);
  });

  testWidgets('沉浸式圆角横幅：头像、用户名、站点胶囊、真实元信息与自定义背景入口', (tester) async {
    await _use(tester);
    final host = Uri.parse(const AppSettings().resolvedBaseUrl).host;
    // 不再用旧版 BrandPanel，而是新的大圆角沉浸横幅。
    expect(find.byType(BrandPanel), findsNothing, reason: '已由沉浸式横幅替换旧版 BrandPanel');
    expect(find.byKey(const Key('profile_banner_card')), findsOneWidget);
    expect(find.byKey(const Key('customize_banner_button')), findsOneWidget);
    expect(
      find.descendant(of: _profileCard, matching: find.text('shilonyin')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _profileCard, matching: find.text(host)),
      findsOneWidget,
      reason: '站点胶囊读设置里的真实域名',
    );
    expect(find.textContaining('shilonyin@example.com'), findsOneWidget);
    expect(find.textContaining(_signedIn.joinedLabel!), findsOneWidget);
    expect(
      find.textContaining('上次更新 10 分钟前'),
      findsNothing,
      reason: '不再显示写死的示例时间',
    );
    final avatar = tester.getRect(find.byType(CircleAvatar).first);
    expect(avatar.width, greaterThanOrEqualTo(48), reason: '头像仍然一眼认得出');
    expect(avatar.height, lessThanOrEqualTo(96), reason: '头像比例克制不过大');
    expect(tester.takeException(), isNull);
  });

  testWidgets('点头像打开站内资料页；编辑钮打开编辑资料对话框', (tester) async {
    await _use(tester);
    // 编辑钮压在头像右下角，点击区不能伸到头像中心：点头像中间就该是打开资料页。
    final avatarCenter = tester.getCenter(find.byType(CircleAvatar).first);
    expect(
      tester.getRect(find.byTooltip(_l10n.editProfile)).contains(avatarCenter),
      isFalse,
    );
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

  testWidgets('统计条三格就是本地的收藏 / 关注 / 已看数量，点进去是对应的清单页', (tester) async {
    await _use(tester);
    expect(
      find.descendant(of: _statStrip, matching: find.text('3')),
      findsOneWidget,
      reason: '收藏 3',
    );
    expect(
      find.descendant(of: _statStrip, matching: find.text('2')),
      findsOneWidget,
      reason: '关注 2',
    );
    expect(
      find.descendant(of: _statStrip, matching: find.text('1')),
      findsOneWidget,
      reason: '已看 1',
    );
    expect(
      find.descendant(of: _statStrip, matching: find.text(_l10n.watched)),
      findsOneWidget,
    );

    await tester.tap(
      find.descendant(of: _statStrip, matching: find.text(_l10n.favorite)),
    );
    await tester.pumpAndSettle();
    expect(find.text('收藏页替身'), findsOneWidget, reason: '收藏跳收藏页');

    await _use(tester);
    await tester.tap(
      find.descendant(of: _statStrip, matching: find.text(_l10n.followed)),
    );
    await tester.pumpAndSettle();
    expect(find.text('订阅页替身'), findsOneWidget, reason: '关注跳订阅页');

    await _use(tester);
    await tester.tap(
      find.descendant(of: _statStrip, matching: find.text(_l10n.watched)),
    );
    await tester.pumpAndSettle();
    expect(find.text('观看历史页替身'), findsOneWidget, reason: '已看跳观看历史');
  });

  testWidgets('观看历史：在线记录在前、本地补后，同一部影片只留一条', (tester) async {
    // 在线有一条与本地重复的（v1）、一条本地没有的（线上片）。
    await _use(
      tester,
      remoteHistory: const [
        FollowingVideo(videoCode: 'v1', title: '线上第一集', addedAt: 0),
        FollowingVideo(videoCode: 'r2', title: '线上第二集', addedAt: 0),
      ],
    );
    await tester.tap(find.text(_l10n.watchHistory).last);
    await tester.pumpAndSettle();
    // 在线优先：v1 显示在线那条的标题，本地那条被去重掉。
    expect(find.text('线上第一集'), findsOneWidget);
    expect(find.text('线上第二集'), findsOneWidget);
    expect(find.text('第一集'), findsNothing, reason: '与在线记录同 code 的本地条目不再重复出现');
  });

  testWidgets('观看历史：未登录时退回本地记录', (tester) async {
    await _use(tester, account: null);
    await tester.tap(find.text(_l10n.watchHistory).last);
    await tester.pumpAndSettle();
    expect(find.text('第一集'), findsWidgets, reason: '没有在线记录时仍显示本地播放记录');
    expect(tester.takeException(), isNull);
  });

  testWidgets('「…」里有账号管理、编辑个人资料、改密码和退出登录', (tester) async {
    await _use(tester);
    // 菜单改用 showMenu 自己锚定（PopupMenuButton 的 offset 要按菜单宽度去猜），
    // 所以这里按图标找按钮。
    await tester.tap(find.byIcon(Symbols.more_horiz_rounded));
    await tester.pumpAndSettle();
    for (final label in [
      _l10n.accountManage,
      _l10n.editProfile,
      _l10n.changePassword,
      _l10n.logout,
    ]) {
      expect(find.text(label), findsOneWidget, reason: '缺少菜单项：$label');
    }
  });

  testWidgets('菜单不盖住头部的统计数字', (tester) async {
    await _use(tester);
    await tester.tap(find.byIcon(Symbols.more_horiz_rounded));
    await tester.pumpAndSettle();
    // 菜单从胶囊按钮排正下方展开，位于统计行之下，绝不遮挡任何统计数字。
    final menu = tester.getRect(find.text(_l10n.accountManage));
    final watched = tester.getRect(find.text(_l10n.watched));
    expect(
      menu.overlaps(watched),
      isFalse,
      reason: '菜单位于按钮排正下方，不与统计行重叠',
    );
  });

  testWidgets('菜单在按钮下方 5px、水平居中对齐按钮', (tester) async {
    await _use(tester);
    final button = tester.getRect(find.byIcon(Symbols.more_horiz_rounded));
    await tester.tap(find.byIcon(Symbols.more_horiz_rounded));
    await tester.pumpAndSettle();

    final menu = tester.getRect(find.byType(PopupMenuItem<String>).first);
    // 菜单顶边在按钮下沿下方 5px。
    expect(menu.top, closeTo(button.bottom + 5, 1), reason: '菜单贴着按钮下方 5px');
    // 水平居中：菜单中心与按钮中心对齐。
    expect(menu.center.dx, closeTo(button.center.dx, 1), reason: '菜单与按钮水平居中');
  });

  testWidgets('页签切网格内容：收藏 / 稍后观看 / 观看历史 / 我的订阅', (tester) async {
    await _use(tester);
    // 默认停在「收藏」，网格里是收藏的影片。
    expect(find.byType(UnderlineTabStrip), findsOneWidget);
    // 关注数只出现在头部统计条。
    expect(find.text(_l10n.followed), findsOneWidget, reason: '关注只在统计条出现一次');

    // 切到「我的订阅」：列的是作者，不是影片网格。
    await tester.tap(find.text(_l10n.subscriptions).last);
    await tester.pumpAndSettle();
    expect(find.text('作者甲'), findsOneWidget);
    expect(find.text('作者乙'), findsOneWidget);
    // 「有更新」是写死的假标签：本地库没有作者更新状态字段，不能再出现。
    expect(find.text('有更新'), findsNothing, reason: '没有更新状态字段，不写死「有更新」');

    // 切到「观看历史」：网格里是历史记录。
    await tester.tap(find.text(_l10n.watchHistory).last);
    await tester.pumpAndSettle();
    expect(find.text('第一集'), findsWidgets);
  });

  testWidgets('订阅页签的作者行直接进作者页，带上作者名', (tester) async {
    await _use(tester);
    await tester.tap(find.text(_l10n.subscriptions).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('作者甲'));
    await tester.pumpAndSettle();
    // 点作者名进的是作者页，不是另一个作者列表。
    expect(find.text('作者页替身 作者甲'), findsOneWidget);
  });

  testWidgets('订阅页签的作者行不显示订阅时间：远端数据没有这个字段', (tester) async {
    await _use(tester);
    await tester.tap(find.text(_l10n.subscriptions).last);
    await tester.pumpAndSettle();
    // 远端作者的 addedAt 恒为 0、genre 为空，算出来会是「20792 天前」，所以不再显示副标题。
    expect(find.textContaining('天前'), findsNothing);
    expect(find.text('作者甲'), findsOneWidget);
  });

  testWidgets('「我的口味」已删除，评分数据不再出现', (tester) async {
    await _use(tester);
    expect(find.text('我的口味'), findsNothing, reason: '口味卡整个去掉了');
    expect(find.text('平均好评率'), findsNothing, reason: '评分数据不再显示');
    // 「96%」是收藏影片卡片上的评分角标，不是口味卡的大数字；口味卡自己已删。
    expect(find.text('基于 2 部收藏影片的好评率'), findsNothing);
  });

  testWidgets('网格里的影片可点进视频页', (tester) async {
    await _use(tester);
    // 默认页签是收藏：点收藏里的第一部。
    await tester.ensureVisible(find.text('A').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('A').first);
    await tester.pumpAndSettle();
    expect(find.text('视频页替身 a'), findsOneWidget);
  });

  testWidgets('宽屏全宽顶通 Hero 与内容轨道对齐：背景铺满 1600 宽、内容区 1504 宽两侧各留 48', (
    tester,
  ) async {
    await _use(tester);
    final backdrop = tester.getRect(find.byKey(const Key('profile_hero_backdrop')));
    expect(backdrop.left, 0, reason: 'Hero 背景全宽贴左，无内部圆角边距');
    expect(backdrop.top, 0, reason: 'Hero 背景直达窗口顶端，穿透浮层顶栏');
    expect(backdrop.width, closeTo(1600, 1), reason: 'Hero 背景铺满整个窗口宽');

    final head = tester.getRect(
      find
          .ancestor(
            of: find.text('shilonyin'),
            matching: find.byType(Container),
          )
          .first,
    );
    expect(head.width, closeTo(1504, 2), reason: '资料内容轨道跟随页面可用宽度');
    expect(head.left, closeTo(48, 2), reason: '内容区只保留页面 gutter');
    final list = tester.widget<ListView>(find.byType(ListView).first);
    final padding = list.padding! as EdgeInsets;
    expect(padding.top, 0, reason: '列表从顶边开始，由 Hero 顶部留白承接浮层导航');
    expect(padding.bottom, 40, reason: '滚到底时最后一张卡不贴着窗口边');
    expect(find.byType(AppTopBar), findsNothing);
  });

  testWidgets('2048 宽全屏不再把资料卡和网格收在中间窄栏', (tester) async {
    await _use(tester, viewport: const Size(2048, 1100));
    final head = tester.getRect(
      find
          .ancestor(
            of: find.text('shilonyin'),
            matching: find.byType(Container),
          )
          .first,
    );
    expect(head.width, closeTo(1952, 2), reason: '全屏资料卡使用窗口可用宽度');
    expect(head.left, closeTo(48, 2), reason: '全屏只保留页面 gutter');
    final grid = tester.widget<VideoCardGrid>(find.byType(VideoCardGrid));
    expect(grid.cardsPerRow, 7, reason: '全屏网格列数随可用宽度增加');
  });

  testWidgets('垂直节奏：头部、入口列表、底部两栏之间是同一个间距', (tester) async {
    await _use(tester);
    // 页面的三段内容各包在一个 FadeSlideIn 里，正好用它们的边界量区块间距。
    final blocks = [
      for (final element in find.byType(FadeSlideIn).evaluate())
        tester.getRect(find.byWidget(element.widget)),
    ];
    expect(blocks.length, 2, reason: '头部、页签与网格');
    for (var i = 1; i < blocks.length; i++) {
      expect(
        blocks[i].top - blocks[i - 1].bottom,
        closeTo(24, 1),
        reason: '第 $i 段与上一段之间是统一的区间间距 24',
      );
    }
  });

  testWidgets('窄屏 520×800：页签与网格不溢出', (tester) async {
    await _use(tester, viewport: const Size(520, 800));
    expect(find.byType(UnderlineTabStrip), findsOneWidget);
    expect(find.text('作者甲'), findsNothing, reason: '默认页签是收藏，不列作者');
    expect(tester.takeException(), isNull);
  });

  testWidgets('没有任何数据时显示空状态，统计为 0', (tester) async {
    await _use(tester, empty: true);
    // 收藏为空时网格给一句空状态与「全部」入口。
    expect(find.text(_l10n.noFavoriteVideos), findsOneWidget);
    await tester.tap(find.text(_l10n.subscriptions).last);
    await tester.pumpAndSettle();
    expect(find.text(_l10n.noFollowedArtists), findsOneWidget);
    expect(
      find.descendant(of: _statStrip, matching: find.text('0')),
      findsNWidgets(3),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('账号没有昵称时，名字退到邮箱的前半段', (tester) async {
    await _use(
      tester,
      account: const Account(
        cookie: 'cookie-for-tests',
        id: '42',
        email: 'someone@example.com',
      ),
    );
    expect(find.text('someone'), findsOneWidget);
    expect(find.text(_l10n.signedIn), findsNothing, reason: '不再只写一个「已登录」');
  });

  testWidgets('账号没有昵称也没有邮箱时，名字退到 ID', (tester) async {
    await _use(
      tester,
      account: const Account(cookie: 'cookie-for-tests', id: '42'),
    );
    expect(find.text('ID 42'), findsOneWidget);
    expect(find.text(_l10n.signedIn), findsNothing);
  });

  testWidgets('登录了但资料还没回来：用户名是占位骨架，不写「已登录」', (tester) async {
    final stub = await _use(
      tester,
      account: const Account(cookie: 'cookie-for-tests'),
      settle: false,
    );
    // 骨架有循环的呼吸动画，等不到「静止」：把入场动效推进过去即可。
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(
      find.byType(AccountSkeleton),
      findsOneWidget,
      reason: '用户名的位置是一根占位骨架',
    );
    expect(find.text(_l10n.signedIn), findsNothing);
    expect(find.byType(UnderlineTabStrip), findsOneWidget, reason: '页面其余部分照常');
    expect(stub.profileCalls, 1, reason: '进入这一页时补拉一次资料');
  });

  testWidgets('未登录：说明与登录按钮，点它打开登录', (tester) async {
    await _use(tester, account: null, empty: true);
    expect(find.text(_l10n.signedOut), findsOneWidget);
    expect(
      find.text(_l10n.tapToLogin),
      findsNothing,
      reason: '右边就是登录按钮，不重复一句「点击前往登录」',
    );
    expect(
      find.text(_l10n.loginSubtitle),
      findsOneWidget,
      reason: '留一句说明登录有什么用',
    );
    // 未登录也是紧凑头：不铺横幅，和登录后那头保持一致。
    expect(find.byType(BrandPanel), findsNothing, reason: '未登录头部也没有横幅');
    await tester.tap(find.widgetWithText(FilledButton, _l10n.login));
    await tester.pumpAndSettle();
    expect(find.text('登录页替身'), findsOneWidget);
  });

  testWidgets('浅色与窄屏 520×800：不溢出，内容都在窗口里', (tester) async {
    await _use(
      tester,
      brightness: Brightness.light,
      viewport: const Size(520, 900),
    );
    expect(find.text('shilonyin'), findsOneWidget);
    expect(find.byType(UnderlineTabStrip), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('AppSettings 横幅配置序列化与旧版缺省 JSON 兼容', () {
    final legacy = AppSettings.fromJson(const <String, dynamic>{});
    expect(legacy.profileBannerMode, ProfileBannerMode.recentWatch);
    expect(legacy.profileBannerPath, isEmpty);

    final unknownEnum = AppSettings.fromJson(const {
      'profileBannerMode': 'futureVideoMode',
      'profileBannerPath': '  C:/banner.gif  ',
    });
    expect(unknownEnum.profileBannerMode, ProfileBannerMode.recentWatch);
    expect(unknownEnum.profileBannerPath, 'C:/banner.gif');

    const custom = AppSettings(
      profileBannerMode: ProfileBannerMode.customImage,
      profileBannerPath: r'C:\banners\hero.webp',
    );
    final roundTripped = AppSettings.fromJson(custom.toJson());
    expect(roundTripped.profileBannerMode, ProfileBannerMode.customImage);
    expect(roundTripped.profileBannerPath, r'C:\banners\hero.webp');
  });

  test('resolveRecentWatchBanner 按时间戳优先取本地记录并兜底在线历史', () {
    final fromLocal = resolveRecentWatchBanner(
      watch: const WatchState(
        continueItems: [
          WatchProgress(
            videoCode: 'old',
            title: '较早续播',
            coverUrl: 'https://img.example.com/old.jpg',
            positionMs: 1000,
            durationMs: 2000,
            updatedAt: 100,
          ),
        ],
        histories: [
          WatchHistory(
            id: 'h-new',
            videoCode: 'new',
            title: '最新观看',
            watchedMs: 5000,
            date: '2026-12-26',
            createdAt: 200,
            coverUrl: 'https://img.example.com/new.jpg',
          ),
        ],
      ),
      remoteHistory: const [
        FollowingVideo(
          videoCode: 'remote',
          title: '在线记录',
          addedAt: 300,
          coverUrl: 'https://img.example.com/remote.jpg',
        ),
      ],
    );
    expect(fromLocal?.url, 'https://img.example.com/new.jpg');
    expect(fromLocal?.title, '最新观看');

    final fromRemote = resolveRecentWatchBanner(
      watch: const WatchState(
        histories: [
          WatchHistory(
            id: 'h-no-cover',
            videoCode: 'v1',
            title: '无封面记录',
            watchedMs: 5000,
            date: '2026-12-26',
            createdAt: 500,
          ),
        ],
      ),
      remoteHistory: const [
        FollowingVideo(
          videoCode: 'remote',
          title: '在线记录',
          addedAt: 300,
          coverUrl: 'https://img.example.com/remote.jpg',
        ),
      ],
    );
    expect(fromRemote?.url, 'https://img.example.com/remote.jpg');
    expect(fromRemote?.title, '在线记录');

    final none = resolveRecentWatchBanner(
      watch: const WatchState(),
      remoteHistory: const [],
    );
    expect(none, isNull);
  });

  test('ProfileBannerStore 仅接受静态图与动图，持久化时自动清理旧副本', () async {
    final tempRoot = await Directory.systemTemp.createTemp('han1me_banner_');
    final storageDir = Directory(path.join(tempRoot.path, 'storage'));
    final sourceDir = Directory(path.join(tempRoot.path, 'source'));
    await storageDir.create(recursive: true);
    await sourceDir.create(recursive: true);
    final prevRoot = debugAppStorageRoot;
    debugAppStorageRoot = storageDir.path;
    addTearDown(() async {
      debugAppStorageRoot = prevRoot;
      if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
    });

    final videoFile = File(path.join(sourceDir.path, 'clip.mp4'));
    await videoFile.writeAsBytes(const [0, 1, 2, 3]);
    expect(ProfileBannerStore.isSupportedImagePath(videoFile.path), isFalse);
    await expectLater(
      ProfileBannerStore.persistBannerFile(videoFile.path),
      throwsFormatException,
    );

    final pngFile = File(path.join(sourceDir.path, 'cover.png'));
    await pngFile.writeAsBytes(_onePixelPng);
    final first = await ProfileBannerStore.persistBannerFile(
      pngFile.path,
      clock: () => DateTime.fromMillisecondsSinceEpoch(1000),
    );
    expect(File(first).existsSync(), isTrue);
    expect(path.dirname(first), storageDir.path);

    final gifFile = File(path.join(sourceDir.path, 'anim.gif'));
    await gifFile.writeAsBytes(_onePixelGif);
    final second = await ProfileBannerStore.persistBannerFile(
      gifFile.path,
      clock: () => DateTime.fromMillisecondsSinceEpoch(2000),
    );
    expect(File(second).existsSync(), isTrue);
    expect(File(first).existsSync(), isFalse, reason: '换图后自动清理上一次留下的旧横幅');
  });

  testWidgets('最近观看模式下自动跳过竖屏封面并顺延替换合格横图，且在弹窗中可切换为星夜远景或本地动图', (
    tester,
  ) async {
    late final Directory tempRoot;
    late final Directory storageDir;
    late final File gifFile;
    await tester.runAsync(() async {
      tempRoot = await Directory.systemTemp.createTemp('han1me_banner_ui_');
      storageDir = Directory(path.join(tempRoot.path, 'storage'));
      final sourceDir = Directory(path.join(tempRoot.path, 'source'));
      await storageDir.create(recursive: true);
      await sourceDir.create(recursive: true);
      gifFile = File(path.join(sourceDir.path, 'loop.gif'));
      await gifFile.writeAsBytes(_onePixelGif);
    });

    final prevRoot = debugAppStorageRoot;
    final prevPicker = ProfileBannerStore.debugPickFile;
    final prevEvaluator = HeroImageEligibility.debugEvaluator;
    HeroImageEligibility.debugClearCache();
    HeroImageEligibility.debugEvaluator = (url) async =>
        !url.contains('portrait');
    debugAppStorageRoot = storageDir.path;
    ProfileBannerStore.debugPickFile = ({required String label}) async =>
        gifFile.path;
    addTearDown(() async {
      debugAppStorageRoot = prevRoot;
      ProfileBannerStore.debugPickFile = prevPicker;
      HeroImageEligibility.debugEvaluator = prevEvaluator;
      HeroImageEligibility.debugClearCache();
      if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    });

    final (_, settingsStub) = await _useWithSettings(
      tester,
      watchOverride: const WatchState(
        histories: [
          WatchHistory(
            id: 'h-older-wide',
            videoCode: 'v98',
            title: '合格横版番剧',
            watchedMs: 120000,
            date: '2026-12-25',
            createdAt: 900,
            coverUrl: 'https://img.example.com/wide-recent.jpg',
          ),
          WatchHistory(
            id: 'h-newest-portrait',
            videoCode: 'v99',
            title: '竖屏封面番剧',
            watchedMs: 120000,
            date: '2026-12-26',
            createdAt: 1000,
            coverUrl: 'https://img.example.com/portrait-cover.jpg',
          ),
        ],
      ),
      settle: false,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final bannerNetworkImage = tester.widget<AppCachedNetworkImage>(
      find.descendant(
        of: find.byKey(const Key('profile_hero_backdrop')),
        matching: find.byType(AppCachedNetworkImage),
      ),
    );
    expect(
      bannerNetworkImage.imageUrl,
      'https://img.example.com/wide-recent.jpg',
      reason: '最新一条竖屏封面自动跳过，顺延替换为下一条合格横版封面',
    );

    // 打开横幅设置弹窗：应展示实际生效的那部合格横图影片名。
    await tester.tap(find.byKey(const Key('customize_banner_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.textContaining('合格横版番剧'), findsOneWidget);

    // 切换为默认主题渐变。
    await tester.tap(find.byKey(const Key('banner_option_gradient')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(
      settingsStub.state.valueOrNull?.profileBannerMode,
      ProfileBannerMode.gradient,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('profile_hero_backdrop')),
        matching: find.byType(AppCachedNetworkImage),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('profile_hero_backdrop')),
        matching: find.byType(ProfileAmbientBackdrop),
      ),
      findsOneWidget,
    );

    // 再次打开弹窗并选择本地 GIF 动图：真实文件复制放到 runAsync 中完成，
    // 渲染出的 Image 直接用 FileImage（不套 ResizeImage）以保留动图帧动画。
    await tester.tap(find.byKey(const Key('customize_banner_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('banner_pick_local_file_button')));
      for (var i = 0; i < 20; i++) {
        if (settingsStub.state.valueOrNull?.profileBannerMode ==
            ProfileBannerMode.customImage) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      settingsStub.state.valueOrNull?.profileBannerMode,
      ProfileBannerMode.customImage,
    );
    final bannerFileImages = tester
        .widgetList<Image>(
          find.descendant(
            of: find.byKey(const Key('profile_hero_backdrop')),
            matching: find.byType(Image),
          ),
        )
        .where((widget) => widget.image is FileImage)
        .toList();
    expect(bannerFileImages, hasLength(1), reason: 'GIF 动图直接使用 FileImage 保留动画');
    // 推进 toast 定时销毁，避免退出时留挂起 timer。
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('自定义本地静态 PNG 启用解码限宽控内存；文件丢失时优雅降级不报错', (
    tester,
  ) async {
    late final Directory tempRoot;
    late final File pngFile;
    await tester.runAsync(() async {
      tempRoot = await Directory.systemTemp.createTemp('han1me_banner_png_');
      pngFile = File(path.join(tempRoot.path, 'wall.png'));
      await pngFile.writeAsBytes(_onePixelPng);
    });
    addTearDown(() {
      if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    });

    await _useWithSettings(
      tester,
      settings: AppSettings(
        profileBannerMode: ProfileBannerMode.customImage,
        profileBannerPath: pngFile.path,
      ),
      settle: false,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final resizedImages = tester
        .widgetList<Image>(
          find.descendant(
            of: find.byKey(const Key('profile_hero_backdrop')),
            matching: find.byType(Image),
          ),
        )
        .where((widget) => widget.image is ResizeImage)
        .toList();
    expect(resizedImages, hasLength(1), reason: '本地静态大图通过 cacheWidth 限制显存占用');
    expect(tester.takeException(), isNull);

    // 本地路径不存在时自动优雅降级。
    await _useWithSettings(
      tester,
      settings: AppSettings(
        profileBannerMode: ProfileBannerMode.customImage,
        profileBannerPath: path.join(tempRoot.path, 'missing.png'),
      ),
      settle: false,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('profile_hero_backdrop')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

/// 1×1 透明 PNG 样本，用于本地静态图解码测试。
const List<int> _onePixelPng = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
];

/// 1×1 透明 GIF89a 样本，用于本地动图解码测试。
const List<int> _onePixelGif = <int>[
  0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 0x01, 0x00,
  0x01, 0x00, 0x80, 0x00, 0x00, 0x00, 0x00, 0x00,
  0xFF, 0xFF, 0xFF, 0x21, 0xF9, 0x04, 0x01, 0x00,
  0x00, 0x00, 0x00, 0x2C, 0x00, 0x00, 0x00, 0x00,
  0x01, 0x00, 0x01, 0x00, 0x00, 0x02, 0x02, 0x44,
  0x01, 0x00, 0x3B,
];
