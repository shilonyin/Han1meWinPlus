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
import 'package:han1me_win_plus/src/data/han1me_repository.dart';
import 'package:han1me_win_plus/src/data/local/library_repository.dart';
import 'package:han1me_win_plus/src/data/local/watch_repository.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_api.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_http_client.dart';
import 'package:han1me_win_plus/src/data/remote/jav/jav_api.dart';
import 'package:han1me_win_plus/src/domain/models/account.dart';
import 'package:han1me_win_plus/src/domain/models/library.dart';
import 'package:han1me_win_plus/src/domain/models/site_notification.dart';
import 'package:han1me_win_plus/src/features/account/account_controller.dart';
import 'package:han1me_win_plus/src/features/account/account_skeleton.dart';
import 'package:han1me_win_plus/src/features/account/account_page.dart';
import 'package:han1me_win_plus/src/features/account/profile_ambient_backdrop.dart';
import 'package:han1me_win_plus/src/features/account/profile_banner_store.dart';
import 'package:han1me_win_plus/src/features/library/library_page.dart';
import 'package:han1me_win_plus/src/features/library/remote_library_controller.dart';
import 'package:han1me_win_plus/src/features/navigation/app_shell.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';
import 'package:han1me_win_plus/src/features/shared/app_image_cache.dart';
import 'package:han1me_win_plus/src/features/shared/hero_image_filter.dart';
import 'package:han1me_win_plus/src/features/shared/app_top_bar.dart';
import 'package:han1me_win_plus/src/features/shared/fade_slide_in.dart';
import 'package:han1me_win_plus/src/features/shared/profile_hero_widgets.dart';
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

  @override
  Future<void> removeFavorites(Set<String> videoCodes) async {
    final current = state.valueOrNull ?? initial;
    state = AsyncData(
      LibraryState(
        watchLater: current.watchLater,
        favorites: current.favorites
            .where((item) => !videoCodes.contains(item.videoCode))
            .toList(),
        playlists: current.playlists,
        artists: current.artists,
        subscriptionVideos: current.subscriptionVideos,
      ),
    );
  }

  @override
  Future<void> removeWatchLater(Set<String> videoCodes) async {
    final current = state.valueOrNull ?? initial;
    state = AsyncData(
      LibraryState(
        watchLater: current.watchLater
            .where((item) => !videoCodes.contains(item.videoCode))
            .toList(),
        favorites: current.favorites,
        playlists: current.playlists,
        artists: current.artists,
        subscriptionVideos: current.subscriptionVideos,
      ),
    );
  }
}

class _StubWatch extends WatchController {
  _StubWatch(this.initial);
  final WatchState initial;
  @override
  Future<WatchState> build() async => initial;

  @override
  Future<void> deleteHistories(Set<String> ids) async {
    final current = state.valueOrNull ?? initial;
    state = AsyncData(
      WatchState(
        continueItems: current.continueItems,
        histories: current.histories
            .where((item) => !ids.contains(item.id))
            .toList(),
      ),
    );
  }
}

class _StubAccountRepo extends Han1meRepository {
  _StubAccountRepo({
    this.playlistDetailBuilder,
    this.likedCommentsBuilder,
  }) : super(
         Han1meApi(Han1meHttpClient()),
         JavApi(Han1meHttpClient()),
       );

  final PlaylistDetail Function(String sort)? playlistDetailBuilder;
  final UserCommentHistoryPage Function(UserCommentHistoryFilter filter)?
  likedCommentsBuilder;
  final List<String> requestedPlaylistSorts = <String>[];
  final List<String> removedPlaylistItems = <String>[];

  @override
  Future<PlaylistDetail> playlist(
    String baseUrl,
    String playlistId,
    String sort, {
    int page = 1,
  }) async {
    requestedPlaylistSorts.add(sort);
    return playlistDetailBuilder!(sort);
  }

  @override
  Future<void> removePlaylistItem(
    String baseUrl,
    String token,
    String itemId,
  ) async {
    removedPlaylistItems.add(itemId);
  }

  @override
  Future<UserCommentHistoryPage> userLikedComments(
    String baseUrl,
    String userId, {
    required UserCommentHistoryFilter filter,
    int page = 1,
  }) async =>
      likedCommentsBuilder?.call(filter) ??
      const UserCommentHistoryPage(
        items: [],
        currentPage: 1,
        totalPages: 1,
      );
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
  '/account/upload': '上传视频页替身',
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
    GoRoute(
      path: '/account/pending/:id',
      builder: (context, state) =>
          Text('审核页替身 ${state.pathParameters['id']}'),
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
  testWidgets('没有页头、标题和返回箭头；头部移除设置与更多菜单，改为官网五胶囊', (tester) async {
    await _use(tester);
    expect(find.byType(AppTopBar), findsNothing, reason: '整条标题行都删了，不再有页头');
    expect(find.text(_l10n.mine), findsNothing, reason: '页面名不再重复一遍');
    expect(
      find.byIcon(Symbols.arrow_back_rounded),
      findsNothing,
      reason: '返回由常驻主导航承担',
    );
    expect(
      find.byTooltip(_l10n.settings),
      findsNothing,
      reason: '个人页按官网设计移除设置按钮',
    );
    expect(
      find.byIcon(Symbols.more_horiz_rounded),
      findsNothing,
      reason: '个人页按官网设计移除更多杂项菜单',
    );
    expect(find.byKey(const Key('account_nav_profile')), findsOneWidget);
    expect(find.byKey(const Key('account_nav_settings')), findsOneWidget);
    expect(find.byKey(const Key('account_nav_subscriptions')), findsOneWidget);
    expect(find.byKey(const Key('account_upload_button')), findsOneWidget);
    expect(find.byKey(const Key('account_share_button')), findsOneWidget);
  });

  testWidgets('沉浸式横幅：头像、用户名、@ID、站点与自定义背景入口，不展示写死假时间', (tester) async {
    await _use(tester);
    final host = Uri.parse(const AppSettings().resolvedBaseUrl).host;
    expect(find.byType(BrandPanel), findsNothing, reason: '已由沉浸式横幅替换旧版 BrandPanel');
    expect(find.byKey(const Key('profile_banner_card')), findsOneWidget);
    expect(find.byKey(const Key('customize_banner_button')), findsOneWidget);
    expect(
      find.descendant(of: _profileCard, matching: find.text('shilonyin')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _profileCard, matching: find.textContaining('@42')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _profileCard, matching: find.textContaining(host)),
      findsOneWidget,
      reason: '站点域名读设置里的真实域名',
    );
    expect(find.textContaining(_signedIn.joinedLabel!), findsOneWidget);
    expect(
      find.textContaining('上次更新 10 分钟前'),
      findsNothing,
      reason: '不再显示写死的示例时间',
    );
    final avatar = tester.getRect(find.byType(CircleAvatar).first);
    expect(avatar.width, greaterThanOrEqualTo(112), reason: '宽屏频道头像大气醒目，与右侧信息及胶囊块视觉均衡');
    expect(avatar.height, lessThanOrEqualTo(144), reason: '头像比例协调不过大');
    expect(tester.takeException(), isNull);
  });

  testWidgets('点头像打开站内资料页；编辑钮切入内嵌「编辑个人档案」视图', (tester) async {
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

  testWidgets('编辑钮切入官网同款「账户设置 → 编辑个人档案」内嵌表单', (tester) async {
    await _use(tester);
    await tester.tap(find.byTooltip(_l10n.editProfile));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('account_settings_profile_section')),
      findsOneWidget,
    );
    expect(find.text('shilonyin@example.com'), findsOneWidget);
    // 进入账户设置模式后，右侧「分享」胶囊切换为官网同款「退出登录」。
    expect(find.byKey(const Key('account_logout_button')), findsOneWidget);
    expect(find.byKey(const Key('account_share_button')), findsNothing);
  });

  testWidgets('统计摘要三项为本地收藏 / 关注 / 已看数量，点击直接切换对应内容视图', (tester) async {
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
    expect(find.text('A'), findsOneWidget, reason: '点收藏切入点赞列表');

    await tester.tap(
      find.descendant(of: _statStrip, matching: find.text(_l10n.followed)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('account_subscriptions_panel')), findsOneWidget);
    expect(find.text('作者甲'), findsOneWidget);

    await tester.tap(
      find.descendant(of: _statStrip, matching: find.text(_l10n.watched)),
    );
    await tester.pumpAndSettle();
    expect(find.text('第一集'), findsOneWidget);
  });

  testWidgets('观看记录：在线记录在前、本地补后，同一部影片只留一条', (tester) async {
    // 在线有一条与本地重复的（v1）、一条本地没有的（线上片）。
    await _use(
      tester,
      remoteHistory: const [
        FollowingVideo(videoCode: 'v1', title: '线上第一集', addedAt: 0),
        FollowingVideo(videoCode: 'r2', title: '线上第二集', addedAt: 0),
      ],
    );
    await tester.tap(find.text('观看记录').first);
    await tester.pumpAndSettle();
    // 在线优先：v1 显示在线那条的标题，本地那条被去重掉。
    expect(find.text('线上第一集'), findsOneWidget);
    expect(find.text('线上第二集'), findsOneWidget);
    expect(find.text('第一集'), findsNothing, reason: '与在线记录同 code 的本地条目不再重复出现');
  });

  testWidgets('观看记录：未登录时退回本地记录', (tester) async {
    await _use(tester, account: null);
    await tester.tap(find.text('观看记录').first);
    await tester.pumpAndSettle();
    expect(find.text('第一集'), findsWidgets, reason: '没有在线记录时仍显示本地播放记录');
    expect(tester.takeException(), isNull);
  });

  testWidgets('点击「账户设置」胶囊展示编辑个人档案、更改密码、账号管理与退出登录', (tester) async {
    await _use(tester);
    await tester.tap(find.byKey(const Key('account_nav_settings')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('account_settings_profile_section')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('account_settings_password_section')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('account_settings_accounts_section')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('account_logout_button')), findsOneWidget);
  });

  testWidgets('默认「首页」聚合展示观看记录/点赞/稍后观看，点击查看更多切入完整页签', (tester) async {
    await _use(tester);
    expect(find.byType(UnderlineTabStrip), findsOneWidget);
    expect(find.byKey(const Key('account_home_section_history')), findsOneWidget);
    expect(find.byKey(const Key('account_home_section_likes')), findsOneWidget);
    expect(
      find.byKey(const Key('account_home_section_watch_later')),
      findsOneWidget,
    );

    // 点点赞区块的「查看更多」直接切到完整点赞网格，并经过方向过渡动画平滑呈现。
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('account_home_section_likes')),
        matching: find.text('查看更多'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(
      find.byKey(const Key('account_section_switcher')),
      findsOneWidget,
      reason: '首页点查看更多通过方向滑入淡入过渡切换到目标分类页签',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('account_home_section_history')), findsNothing);
    expect(find.text('A'), findsOneWidget);
  });

  testWidgets('点击顶部「订阅内容」胶囊查看关注的作者并可直达作者页', (tester) async {
    await _use(tester);
    await tester.tap(find.byKey(const Key('account_nav_subscriptions')));
    await tester.pumpAndSettle();
    expect(find.text('作者甲'), findsOneWidget);
    expect(find.text('作者乙'), findsOneWidget);
    expect(find.text('有更新'), findsNothing, reason: '没有更新状态字段，不写死「有更新」');
    expect(find.textContaining('天前'), findsNothing);

    await tester.tap(find.text('作者甲'));
    await tester.pumpAndSettle();
    expect(find.text('作者页替身 作者甲'), findsOneWidget);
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
    await tester.tap(find.text('点赞'));
    await tester.pumpAndSettle();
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
    expect(find.text('暂无观看记录、点赞或播放清单'), findsOneWidget);
    await tester.tap(find.byKey(const Key('account_nav_subscriptions')));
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
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining('合格横版番剧'),
      ),
      findsOneWidget,
    );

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

  testWidgets('官网个人主页适配：头部展示 @ID/订阅者/视频数、五胶囊，页签按官网顺序排列并支持跨区搜索过滤', (
    tester,
  ) async {
    const channelAccount = Account(
      cookie: 'cookie-for-tests',
      id: '605056',
      name: 'shilonyin',
      email: 'shilonyin@example.com',
      avatarUrl: '',
      joinedLabel: '加入于 3 年前',
      subscriberCount: 12,
      videoCount: 3,
    );
    await _useWithSettings(
      tester,
      account: channelAccount,
      remoteHistory: const [],
    );

    // 头部频道元信息与 5 胶囊对齐官网。
    expect(find.textContaining('@605056'), findsOneWidget);
    expect(find.textContaining('12 位订阅者'), findsOneWidget);
    expect(find.textContaining('3 个视频'), findsOneWidget);
    expect(find.byKey(const Key('account_nav_profile')), findsOneWidget);
    expect(find.byKey(const Key('account_nav_settings')), findsOneWidget);
    expect(find.byKey(const Key('account_nav_subscriptions')), findsOneWidget);
    expect(find.byKey(const Key('account_upload_button')), findsOneWidget);
    expect(find.byKey(const Key('account_share_button')), findsOneWidget);

    // 底部 8 个页签严格按官网顺序呈现。
    for (final label in [
      '首页',
      '观看记录',
      _l10n.watchLater,
      '点赞',
      '评论与回复',
      _l10n.playlists,
      '上传的视频',
      '审核中的视频',
    ]) {
      expect(find.text(label), findsWidgets, reason: '缺少页签：$label');
    }

    // 页签栏右侧搜索框默认展开，可直接输入实时过滤首页聚合内容，清空后恢复。
    expect(find.byKey(const Key('account_tab_search_field')), findsOneWidget);
    expect(find.byIcon(Symbols.close_rounded), findsNothing);
    await tester.enterText(find.byKey(const Key('account_tab_search_field')), 'A');
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const Key('account_home_section_likes')),
        matching: find.text('A'),
      ),
      findsOneWidget,
    );
    expect(find.text('B'), findsNothing);
    expect(find.text('C'), findsNothing);

    await tester.tap(find.byIcon(Symbols.close_rounded));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('account_tab_search_field')), findsOneWidget);
    expect(find.byIcon(Symbols.close_rounded), findsNothing);
    expect(find.text('B'), findsOneWidget);
    expect(find.text('C'), findsOneWidget);

    // 切到播放清单页签正常展示空态（无播放清单时）。
    await tester.tap(find.text(_l10n.playlists).last);
    await tester.pumpAndSettle();
    expect(find.text(_l10n.noPlaylists), findsOneWidget);

    // 点击「上传视频」跳转至站内上传路由。
    await tester.tap(find.byKey(const Key('account_upload_button')));
    await tester.pumpAndSettle();
    expect(find.text('上传视频页替身'), findsOneWidget);
  });

  testWidgets('观看记录与点赞页签工具栏：排序切换、点赞子分类与编辑态右上角 × 即时移除', (
    tester,
  ) async {
    final stubRepo = _StubAccountRepo(
      likedCommentsBuilder: (filter) => UserCommentHistoryPage(
        items: [
          UserCommentHistoryItem(
            id: filter == UserCommentHistoryFilter.reply ? 'r-1' : 'c-1',
            kind: filter == UserCommentHistoryFilter.reply
                ? UserCommentHistoryKind.reply
                : UserCommentHistoryKind.comment,
            videoCode: '999',
            context: '关联番剧',
            content: filter == UserCommentHistoryFilter.reply
                ? '点赞过的子回复样本'
                : '点赞过的主评论样本',
            likeCount: 12,
            date: '刚刚',
            commentId: '10',
          ),
        ],
        currentPage: 1,
        totalPages: 1,
      ),
    );
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = _router();
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith(() => _StubSettings()),
          accountProvider.overrideWith(() => _StubAccount(_signedIn)),
          libraryProvider.overrideWith(() => _StubLibrary(_library())),
          watchProvider.overrideWith(() => _StubWatch(_watch())),
          han1meRepositoryProvider.overrideWithValue(stubRepo),
          remoteLibraryProvider.overrideWith(
            (ref) async => const RemoteLibrary(
              watchLater: [],
              favorites: [],
              playlists: [],
              subscriptionArtists: [],
              subscriptions: [],
              history: [
                FollowingVideo(
                  videoCode: 'h-new',
                  title: '最新观看影片',
                  addedAt: 200,
                  views: '500次',
                ),
                FollowingVideo(
                  videoCode: 'h-hot',
                  title: '热门观看影片',
                  addedAt: 100,
                  views: '10万次',
                ),
              ],
            ),
          ),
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

    // 切入「观看记录」：应出现最新/热门/最早排序按钮与编辑按钮。
    await tester.tap(find.text('观看记录').first);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('account_sort_latest')), findsOneWidget);
    expect(find.byKey(const Key('account_sort_popular')), findsOneWidget);
    expect(find.byKey(const Key('account_sort_oldest')), findsOneWidget);
    expect(find.byKey(const Key('account_tab_edit_button')), findsOneWidget);

    // 点编辑按钮进入编辑态，右上角出现 × 移除钮并按钮变为「完成编辑」。
    await tester.tap(find.byKey(const Key('account_tab_edit_button')));
    await tester.pumpAndSettle();
    expect(find.text('完成编辑'), findsOneWidget);
    expect(find.byKey(const Key('account_remove_h-new')), findsOneWidget);

    // 点击卡片右上角 × 立即移出该影片。
    await tester.tap(find.byKey(const Key('account_remove_h-new')));
    await tester.pumpAndSettle();
    expect(find.text('最新观看影片'), findsNothing);
    expect(find.text('热门观看影片'), findsOneWidget);

    // 切入「点赞」页签：默认「视频」子分类，且自动退出编辑态。
    await tester.tap(find.text('点赞').first);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('account_likes_sub_video')), findsOneWidget);
    expect(find.byKey(const Key('account_likes_sub_comment')), findsOneWidget);
    expect(find.byKey(const Key('account_likes_sub_reply')), findsOneWidget);
    expect(find.byKey(const Key('account_tab_edit_button')), findsOneWidget);

    // 点赞视频编辑态点击 × 立即取消点赞移出影片 A。
    await tester.tap(find.byKey(const Key('account_tab_edit_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('account_remove_a')));
    await tester.pumpAndSettle();
    expect(find.text('A'), findsNothing);
    expect(find.text('B'), findsOneWidget);

    // 切到「评论」与「回复」子分类：隐藏编辑按钮并渲染点赞评论/回复记录。
    await tester.tap(find.byKey(const Key('account_likes_sub_comment')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('account_tab_edit_button')), findsNothing);
    expect(find.text('点赞过的主评论样本'), findsOneWidget);

    await tester.tap(find.byKey(const Key('account_likes_sub_reply')));
    await tester.pumpAndSettle();
    expect(find.text('点赞过的子回复样本'), findsOneWidget);
  });

  testWidgets('播放清单详情页：宽窗官网左右双栏、排序与单条移除，窄窗单栏不溢出', (
    tester,
  ) async {
    const signedInWithCsrf = Account(
      cookie: 'cookie-for-tests',
      id: '42',
      name: 'shilonyin',
      csrfToken: 'csrf-pl',
    );
    final stubRepo = _StubAccountRepo(
      playlistDetailBuilder: (sort) => PlaylistDetail(
        playlist: const Playlist(id: 'pl-1', title: '精选番剧清单', count: 2),
        author: 'shilonyin',
        description: '收藏的精选内容',
        viewCount: 128,
        videos: sort == 'oldest'
            ? const [
                FollowingVideo(
                  videoCode: 'v2',
                  title: '清单老片',
                  artistName: '社团乙',
                  genre: '2D动画',
                  uploadTime: '3年前',
                  duration: '08:34',
                  rating: '100%',
                  views: '34.2万次',
                  addedAt: 1,
                  playlistItemId: 'item-2',
                ),
                FollowingVideo(
                  videoCode: 'v1',
                  title: '清单新片',
                  artistName: '社团甲',
                  genre: '里番',
                  uploadTime: '1年前',
                  duration: '16:11',
                  rating: '98%',
                  views: '580.6万次',
                  addedAt: 2,
                  playlistItemId: 'item-1',
                ),
              ]
            : const [
                FollowingVideo(
                  videoCode: 'v1',
                  title: '清单新片',
                  artistName: '社团甲',
                  genre: '里番',
                  uploadTime: '1年前',
                  duration: '16:11',
                  rating: '98%',
                  views: '580.6万次',
                  addedAt: 2,
                  playlistItemId: 'item-1',
                ),
                FollowingVideo(
                  videoCode: 'v2',
                  title: '清单老片',
                  artistName: '社团乙',
                  genre: '2D动画',
                  uploadTime: '3年前',
                  duration: '08:34',
                  rating: '100%',
                  views: '34.2万次',
                  addedAt: 1,
                  playlistItemId: 'item-2',
                ),
              ],
      ),
    );

    Widget buildHost() => ProviderScope(
      overrides: [
        settingsProvider.overrideWith(() => _StubSettings()),
        accountProvider.overrideWith(() => _StubAccount(signedInWithCsrf)),
        han1meRepositoryProvider.overrideWithValue(stubRepo),
      ],
      child: MaterialApp(
        theme: appTheme(null, const Color(0xffb3265a), brightness: Brightness.dark),
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => openRemotePlaylistPage(
                  context,
                  const Playlist(id: 'pl-1', title: '精选番剧清单', count: 2),
                ),
                child: const Text('打开清单'),
              ),
            ),
          ),
        ),
      ),
    );

    // 宽屏 1440×900：左右双栏。
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(buildHost());
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开清单'));
    await tester.pumpAndSettle();

    final sidebarRect = tester.getRect(
      find.byKey(const Key('playlist_info_sidebar_card')),
    );
    final firstItemRect = tester.getRect(find.text('清单新片'));
    expect(
      find.byType(AppTopNavBar),
      findsOneWidget,
      reason: '宽屏播放清单详情页保留顶部主导航栏',
    );
    expect(find.byKey(const Key('playlist_back_button')), findsOneWidget);
    expect(
      sidebarRect.right,
      lessThan(firstItemRect.left),
      reason: '宽屏下左侧信息卡与右侧横排视频列表左右并排',
    );
    expect(find.byKey(const Key('playlist_play_all_button')), findsOneWidget);
    expect(find.byKey(const Key('playlist_sort_popular')), findsOneWidget);

    // 切换排序为「最早」触发远端重拉。
    await tester.tap(find.byKey(const Key('playlist_sort_oldest')));
    await tester.pumpAndSettle();
    expect(stubRepo.requestedPlaylistSorts, contains('oldest'));

    // 点「编辑」后可直接点击单条 × 移出并调用 removePlaylistItem。
    await tester.tap(find.byKey(const Key('playlist_edit_items_button')));
    await tester.pumpAndSettle();
    expect(find.text('完成编辑'), findsOneWidget);
    await tester.tap(find.byKey(const Key('playlist_remove_item-1')));
    await tester.pumpAndSettle();
    expect(stubRepo.removedPlaylistItems, ['item-1']);
    expect(find.text('清单新片'), findsNothing);
    expect(find.text('清单老片'), findsOneWidget);

    // 窄屏 520×800 自动单栏不溢出。
    tester.view.physicalSize = const Size(520, 800);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('观看记录拥有数百条历史时首帧按 36 条渐进分批渲染，避免单帧全量构建卡顿', (
    tester,
  ) async {
    final manyHistories = [
      for (var i = 0; i < 120; i++)
        WatchHistory(
          id: 'h-$i',
          videoCode: 'code-$i',
          title: '历史影片 $i',
          watchedMs: 60000,
          date: '2026-12-27',
          createdAt: 100000 - i,
        ),
    ];
    await _useWithSettings(
      tester,
      watchOverride: WatchState(histories: manyHistories),
      remoteHistory: const [],
    );

    await tester.tap(find.text('观看记录').first);
    await tester.pumpAndSettle();

    final firstBatchGrid = tester.widget<VideoCardGrid>(
      find.byType(VideoCardGrid),
    );
    expect(
      firstBatchGrid.videos.length,
      36,
      reason: '120 条观看记录首帧只渲染前 36 条，避免单帧全量 build 卡顿',
    );

    // 搜索第 115 条（超出首批渲染窗口）仍能完整检索命中，且搜索框默认展开。
    await tester.enterText(
      find.byKey(const Key('account_tab_search_field')),
      '历史影片 115',
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(VideoCardGrid),
        matching: find.text('历史影片 115'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('有内容页签向下浏览后切到空页签：页签条与画面零快速位移，Hero 背景精准同步', (
    tester,
  ) async {
    final manyHistories = [
      for (var i = 0; i < 40; i++)
        WatchHistory(
          id: 'h-$i',
          videoCode: 'code-$i',
          title: '历史影片 $i',
          watchedMs: 60000,
          date: '2026-12-27',
          createdAt: 100000 - i,
        ),
    ];
    await _useWithSettings(
      tester,
      empty: true,
      watchOverride: WatchState(histories: manyHistories),
      remoteHistory: const [],
    );

    // 进入有大量内容的「观看记录」并向下滚动 240px（头像部分滚出，页签栏仍在屏幕上）。
    await tester.tap(find.text('观看记录').first);
    await tester.pumpAndSettle();
    final listView = tester.widget<ListView>(find.byType(ListView).first);
    final controller = listView.controller!;
    controller.jumpTo(240);
    await tester.pumpAndSettle();

    final tabTopBefore = tester.getRect(find.byType(UnderlineTabStrip)).top;
    final backdropTopBefore =
        tester.getRect(find.byKey(const Key('profile_hero_backdrop'))).top;
    expect(backdropTopBefore, closeTo(-240, 1));

    // 切换到无内容的「稍后观看」页签并等待过渡动画完整结束。
    await tester.tap(find.text(_l10n.watchLater).first);
    await tester.pumpAndSettle();

    final tabTopAfter = tester.getRect(find.byType(UnderlineTabStrip)).top;
    final backdropTopAfter =
        tester.getRect(find.byKey(const Key('profile_hero_backdrop'))).top;
    expect(
      controller.offset,
      closeTo(240, 1),
      reason: '切到空页签后页签下方保底视口高度托住滚动位置，不发生突然回顶位移',
    );
    expect(
      tabTopAfter,
      closeTo(tabTopBefore, 1),
      reason: '页签条在屏幕上原地稳住不动',
    );
    expect(
      backdropTopAfter,
      closeTo(-controller.offset, 1),
      reason: 'Hero 背景偏移与滚动位置始终精准锁死对齐',
    );
  });

  testWidgets('ScrollSyncedHeroStack：内容骤缩触发静默 correctPixels 时背景图即时回位不错位', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    var tall = true;
    late StateSetter setHostState;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              setHostState = setState;
              return ScrollSyncedHeroStack(
                controller: controller,
                backdropHeight: 400,
                backdrop: const SizedBox.expand(
                  key: Key('synced_backdrop_probe'),
                ),
                scrollable: ListView(
                  controller: controller,
                  children: [SizedBox(height: tall ? 2400 : 120)],
                ),
              );
            },
          ),
        ),
      ),
    );

    controller.jumpTo(600);
    await tester.pump();
    expect(
      tester.getRect(find.byKey(const Key('synced_backdrop_probe'))).top,
      closeTo(-600, 1),
    );

    // 突然把列表总高缩到 120（触发 Flutter 底层静默 correctPixels(0)）。
    setHostState(() => tall = false);
    await tester.pumpAndSettle();
    expect(controller.offset, closeTo(0, 1));
    expect(
      tester.getRect(find.byKey(const Key('synced_backdrop_probe'))).top,
      closeTo(0, 1),
      reason: '即使 ScrollController 未触发 notifyListeners，背景图也通过 ScrollMetricsNotification 立即回位到 0',
    );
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
