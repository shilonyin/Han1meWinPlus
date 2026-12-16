import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/core/developer_mode.dart';
import 'package:han1me_win_plus/src/core/request_priority.dart';
import 'package:han1me_win_plus/src/data/han1me_repository.dart';
import 'package:han1me_win_plus/src/domain/models/video.dart';
import 'package:han1me_win_plus/src/features/shared/video_card.dart';
import 'package:han1me_win_plus/src/features/shared/app_image_cache.dart';
import 'package:han1me_win_plus/src/features/video/video_controller.dart';
import 'package:han1me_win_plus/src/data/assets/search_option_catalog.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_api.dart' show SearchResult;
import 'package:han1me_win_plus/src/domain/models/search_query.dart';
import 'package:han1me_win_plus/src/features/search/search_controller.dart';
import 'package:han1me_win_plus/src/features/search/search_page.dart';
import 'package:han1me_win_plus/src/features/shared/cinema_hero_backdrop.dart';
import 'package:han1me_win_plus/src/features/search/yume_schedule_view.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';

class _StubSettings extends SettingsController {
  _StubSettings(this._value);
  final AppSettings _value;

  @override
  Future<AppSettings> build() async => _value;
}

class _StubHistory extends SearchHistoryController {
  @override
  Future<List<SearchQuery>> build() async => const [];
}

SearchOptionCatalog _catalog() => SearchOptionCatalog(
  genres: SearchOptionGroup(const []),
  sorts: SearchOptionGroup(const []),
  durations: SearchOptionGroup(const []),
  releaseDates: SearchOptionGroup(const []),
  tags: const {},
);

Future<void> _pumpSearchPage(WidgetTester tester, String genre) async {
  final container = ProviderContainer(
    overrides: [
      settingsProvider.overrideWith(() => _StubSettings(AppSettings())),
      searchHistoryProvider.overrideWith(() => _StubHistory()),
      searchOptionCatalogProvider.overrideWith((ref) async => _catalog()),
      searchResultsProvider.overrideWith(
        (ref, _) async => const SearchResult(items: [], page: 1, totalPages: 1),
      ),
      // Hero 会对前几张封面读这个 provider；给个空实现，避免测试里发真实详情页请求。
      videoCardMetaProvider.overrideWith((ref, id) async => VideoCard(id: id, title: '', coverUrl: '')),
    ],
  );
  addTearDown(container.dispose);
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: appTheme(null, const Color(0xffb3265a), brightness: Brightness.dark),
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: SearchPage(
            request: SearchRouteRequest(
              initialQuery: SearchQuery(genre: genre),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _StubRepository implements Han1meRepository {
  final gate = Completer<VideoDetail>();
  int requests = 0;

  @override
  Future<VideoDetail> video(
    String baseUrl,
    String id, {
    bool preview = false,
    RequestPriority priority = RequestPriority.normal,
  }) {
    requests++;
    return gate.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

VideoCard _card(String id) => VideoCard(
  id: id,
  title: '番剧 $id',
  coverUrl: 'https://example.invalid/$id.jpg',
  uploadTime: '2026-11-23',
);

VideoDetail _detail(String id) => VideoDetail(
  id: id,
  title: id,
  uploadDate: '2026-11-23',
  tags: const [],
  sources: const [],
  playlist: const [],
  related: const [],
);

void main() {
  testWidgets('新番预告使用放送表', (tester) async {
    await _pumpSearchPage(tester, '新番預告');

    expect(find.byType(WeeboxScheduleHero), findsOneWidget);
    expect(find.text('放送表'), findsOneWidget);
  });

  testWidgets('放送表重复 build 不重复预取同一视频的日期', (tester) async {
    final repository = _StubRepository();
    final request = SearchRouteRequest(
      initialQuery: const SearchQuery(genre: '新番預告'),
    );
    final container = ProviderContainer(
      overrides: [
        settingsProvider.overrideWith(() => _StubSettings(AppSettings())),
        searchHistoryProvider.overrideWith(() => _StubHistory()),
        searchOptionCatalogProvider.overrideWith((ref) async => _catalog()),
        han1meRepositoryProvider.overrideWithValue(repository),
        // Hero 会读前几张封面的元数据；给空实现，避免多出详情页请求打乱预取计数。
        videoCardMetaProvider.overrideWith((ref, id) async => VideoCard(id: id, title: '', coverUrl: '')),
        searchResultsProvider.overrideWith(
          (ref, _) async => SearchResult(
            items: [_card('a'), _card('b')],
            page: 1,
            totalPages: 1,
          ),
        ),
        for (final id in ['a', 'b'])
          videoDetailProvider(id).overrideWith((ref) async => _detail(id)),
      ],
    );
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: appTheme(null, const Color(0xffb3265a), brightness: Brightness.dark),
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(child: SearchPage(request: request)),
        ),
      ),
    );
    await tester.pump();
    expect(repository.requests, 2);

    container.read(searchQueryProvider(request).notifier).text('');
    await tester.pump();
    expect(repository.requests, 2);

    repository.gate.complete(_detail('a'));
    await tester.pumpAndSettle();
  });

  testWidgets('时间线网络图片使用共享缓存并限制解码宽度', (tester) async {
    final previous = developerMode.value;
    developerMode.value = true;
    addTearDown(() => developerMode.value = previous);
    await tester.pumpWidget(
      MaterialApp(
        // 页面文字现在走本地化，裸 MaterialApp 没有 delegates 时
        // AppLocalizations.of(context) 会返回 null 并崩在取值处。
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: WeeboxScheduleBody(
            groups: {
              DateTime(2026, 11, 23): [_card('a')],
            },
            layout: ScheduleLayout.timeline,
            pageGutter: 16,
          ),
        ),
      ),
    );

    final images = tester
        .widgetList<AppCachedNetworkImage>(find.byType(AppCachedNetworkImage))
        .toList();
    expect(images, isNotEmpty);
    expect(images.every((image) => image.memCacheWidth != null), isTrue);
  });

  testWidgets('放送表空结果下背景撑满视口并随滚动跟随', (tester) async {
    await _pumpSearchPage(tester, '新番預告');

    // 背景层必须在滚动视图之外：Hero 在前景只占位文案，画面由背后那块撑住。
    final backdrop = find.byType(WeeboxScheduleHeroBackdrop);
    expect(backdrop, findsOneWidget);
    final backdropBox = tester.getRect(backdrop);
    final host = find
        .ancestor(of: backdrop, matching: find.byType(Stack))
        .first;
    // 空结果时内容很短，背景所在的 Stack 仍必须撑满视口；否则它按内容高度收缩，
    // 在 Hero 中间硬切出下方黑底。
    expect(tester.getSize(host).height, 900);
    expect(backdropBox.top, 0);
    expect(backdropBox.height, greaterThan(400));

    // 首帧就有整块底色，不会露出空白。
    expect(find.byType(CinemaHeroBackdrop), findsOneWidget);

    // 往下滚之后，背景跟着上移，仍然盖住整屏顶部而不是整块消失。
    final scrollable = tester.widget<SingleChildScrollView>(
      find.byType(SingleChildScrollView).first,
    );
    scrollable.controller!.jumpTo(120);
    await tester.pump();
    final scrolled = tester.getRect(backdrop);
    expect(scrolled.top, lessThan(0));
    expect(scrolled.top, greaterThan(-400));
  });

  testWidgets('里番保留分类浏览而不是放送表', (tester) async {
    await _pumpSearchPage(tester, '里番');

    expect(find.byType(WeeboxScheduleHero), findsNothing);
    expect(find.text('放送表'), findsNothing);
    expect(find.text('里番'), findsWidgets);
  });

  testWidgets('泡面番保留分类浏览而不是放送表', (tester) async {
    await _pumpSearchPage(tester, '泡面番');

    expect(find.byType(WeeboxScheduleHero), findsNothing);
    expect(find.text('放送表'), findsNothing);
    expect(find.text('泡面番'), findsWidgets);
  });
}
