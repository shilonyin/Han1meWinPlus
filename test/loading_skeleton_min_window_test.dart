// 回归测试：窗口缩到最小时，首页 / 搜索 / 视频页的加载骨架能看全。
//
// 三个骨架都比 600 高（光 Hero 就 400 起），而它们被放在有界高度的容器里。
// 骨架自己是不带滚动的 Column，调用处不套滚动容器的话，下面一截被裁掉又滚不动
// （实测 600 高下：首页裁掉 442、搜索 130、视频 74），窗口越小露出来的越少。
// 这里用真实页面的加载态守住：不溢出，并且能滚到最后一个占位块。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/core/request_priority.dart';
import 'package:han1me_win_plus/src/core/window_chrome.dart';
import 'package:han1me_win_plus/src/data/assets/search_option_catalog.dart';
import 'package:han1me_win_plus/src/data/han1me_repository.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_api.dart' show Han1meApi, SearchResult;
import 'package:han1me_win_plus/src/data/remote/han1me_http_client.dart';
import 'package:han1me_win_plus/src/data/remote/jav/jav_api.dart';
import 'package:han1me_win_plus/src/domain/models/account.dart';
import 'package:han1me_win_plus/src/domain/models/search_query.dart';
import 'package:han1me_win_plus/src/domain/models/video.dart';
import 'package:han1me_win_plus/src/features/account/account_controller.dart';
import 'package:han1me_win_plus/src/features/explore/explore_controller.dart';
import 'package:han1me_win_plus/src/features/explore/explore_page.dart';
import 'package:han1me_win_plus/src/features/search/search_page.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';
import 'package:han1me_win_plus/src/features/video/video_controller.dart';
import 'package:han1me_win_plus/src/features/video/video_detail_skeleton.dart';
import 'package:han1me_win_plus/src/features/video/video_page.dart';

/// 固定返回一份设置的替身：不读盘、不碰网络。
class _StubSettings extends SettingsController {
  @override
  Future<AppSettings> build() async => AppSettings();
}

/// 账号替身：build 永不完成，页面按「未登录」渲染。
class _StubAccount extends AccountController {
  final _never = Completer<Account?>();

  @override
  Future<Account?> build() => _never.future;
}

/// 首页数据永不返回，页面停在加载态。
class _LoadingHome extends HomeSectionsController {
  final _never = Completer<HomeFeed>();

  @override
  Future<HomeFeed> build() => _never.future;
}

/// 搜索永不返回的仓库替身：只覆写 [Han1meRepository.search]。
class _NeverSearchRepository extends Han1meRepository {
  _NeverSearchRepository() : super(Han1meApi(Han1meHttpClient()), JavApi(Han1meHttpClient()));

  /// 一直不返回；用例收尾时把时钟拨过搜索的上限，让它自己超时。
  final pending = Completer<SearchResult>();

  @override
  Future<SearchResult> search({
    required String baseUrl,
    required String query,
    required String genre,
    required String sort,
    required String date,
    required String duration,
    required List<String> tags,
    required bool broad,
    required String type,
    required int page,
    RequestPriority priority = RequestPriority.normal,
  }) => pending.future;
}

SearchOptionCatalog _catalog() => SearchOptionCatalog(
  genres: SearchOptionGroup(const [
    SearchOption(labels: {'zh-rCN': '全部'}, searchKey: null),
  ]),
  sorts: SearchOptionGroup(const []),
  durations: SearchOptionGroup(const []),
  releaseDates: SearchOptionGroup(const []),
  tags: const {},
);

Widget _app(ProviderContainer container, Widget page) => UncontrolledProviderScope(
  container: container,
  child: MaterialApp(
    theme: appTheme(null, const Color(0xffb3265a), brightness: Brightness.light),
    locale: const Locale('zh'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Material(child: page),
  ),
);

/// 视口取窗口能缩到的最小尺寸。
Future<void> _useMinWindowSize(WidgetTester tester) async {
  tester.view.physicalSize = WindowChrome.minimumClientSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// 骨架不溢出，并且能一路滚到最后一个占位块。
Future<void> _expectScrollableToTheEnd(WidgetTester tester, Finder skeleton) async {
  expect(
    tester.takeException(),
    isNull,
    reason: '骨架比可用高度高，要能滚动，不能是裁掉一截的死布局',
  );
  final last = find.descendant(of: skeleton, matching: find.byType(Container)).last;
  final height = WindowChrome.minimumClientSize.height;
  expect(
    tester.getRect(last).top,
    greaterThanOrEqualTo(height),
    reason: '最后一个占位块起初在视口下方（否则这条测试滚不滚都过，没意义）',
  );

  // 直接把滚动条拨到底：页面在骨架上面还叠着手势层，模拟拖动落不到骨架上。
  final scrollable = find.ancestor(of: skeleton, matching: find.byType(Scrollable)).first;
  final position = tester.state<ScrollableState>(scrollable).position;
  expect(position.maxScrollExtent, greaterThan(0), reason: '骨架要真的能滚');
  position.jumpTo(position.maxScrollExtent);
  await tester.pumpAndSettle();

  expect(tester.takeException(), isNull);
  expect(
    tester.getRect(last).bottom,
    lessThanOrEqualTo(height + .5),
    reason: '滚到底之后最后一个占位块要能看到',
  );
}

void main() {
  testWidgets('首页：骨架在最小窗口下不溢出，能滚到最后一个占位块', (tester) async {
    final container = ProviderContainer(
      overrides: [
        settingsProvider.overrideWith(_StubSettings.new),
        homeSectionsProvider.overrideWith(_LoadingHome.new),
      ],
    );
    addTearDown(container.dispose);
    await _useMinWindowSize(tester);
    await tester.pumpWidget(_app(container, const ExplorePage()));
    await tester.pumpAndSettle();

    await _expectScrollableToTheEnd(tester, find.byKey(const ValueKey('home-skeleton')));
  });

  testWidgets('搜索结果：骨架在最小窗口下不溢出，能滚到最后一个占位块', (tester) async {
    final repository = _NeverSearchRepository();
    final container = ProviderContainer(
      overrides: [
        settingsProvider.overrideWith(_StubSettings.new),
        searchOptionCatalogProvider.overrideWith((ref) async => _catalog()),
        han1meRepositoryProvider.overrideWithValue(repository),
      ],
    );
    addTearDown(container.dispose);
    await _useMinWindowSize(tester);
    await tester.pumpWidget(
      _app(
        container,
        SearchPage(
          request: SearchRouteRequest(initialQuery: SearchQuery(text: '少女', genre: '')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await _expectScrollableToTheEnd(tester, find.byKey(const ValueKey('browse-skeleton')));

    // 把时钟拨过搜索的 45 秒上限，让它自己超时：那条超时计时器触发完才不会悬着。
    await tester.pump(const Duration(seconds: 46));
    await tester.pumpAndSettle();
  });

  testWidgets('视频详情：骨架在最小窗口下不溢出，能滚到最后一个占位块', (tester) async {
    final container = ProviderContainer(
      overrides: [
        settingsProvider.overrideWith(_StubSettings.new),
        accountProvider.overrideWith(_StubAccount.new),
        videoDetailProvider.overrideWith((ref, id) => Completer<VideoDetail>().future),
      ],
    );
    addTearDown(container.dispose);
    await _useMinWindowSize(tester);
    await tester.pumpWidget(_app(container, VideoPage(id: 'v1')));
    await tester.pumpAndSettle();

    // Hero 骨架必须从窗口顶端 y=0 无缝铺满顶栏背后，不能空出 64px 黑色横带。
    final heroTop = tester
        .getTopLeft(find.byKey(const ValueKey('video-detail-skeleton-hero')))
        .dy;
    expect(heroTop, 0);

    await _expectScrollableToTheEnd(tester, find.byType(VideoDetailSkeleton));
  });
}
