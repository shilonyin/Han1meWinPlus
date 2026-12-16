import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/developer_mode.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/data/local/watch_repository.dart';
import 'package:han1me_win_plus/src/domain/models/video.dart';
import 'package:han1me_win_plus/src/features/explore/explore_controller.dart';
import 'package:han1me_win_plus/src/features/explore/explore_page.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';
import 'package:han1me_win_plus/src/features/shared/app_image_cache.dart';

class _StubSettings extends SettingsController {
  @override
  Future<AppSettings> build() async => AppSettings();
}

class _StubHome extends HomeSectionsController {
  _StubHome(this.feed);

  HomeFeed feed;

  @override
  Future<HomeFeed> build() async => feed;

  void emit(HomeFeed next) {
    feed = next;
    state = AsyncData(next);
  }
}

class _EmptyWatch extends WatchController {
  @override
  Future<WatchState> build() async => const WatchState();
}

Widget _app(ProviderContainer container) => UncontrolledProviderScope(
  container: container,
  child: MaterialApp(
    theme: appTheme(null, const Color(0xffb3265a), brightness: Brightness.light),
    locale: const Locale('zh'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: const ExplorePage(),
  ),
);

void main() {
  testWidgets('双排横滑区按视口懒构建，保持列优先顺序和翻页滚动', (tester) async {
    final previousDeveloperMode = developerMode.value;
    developerMode.value = true;
    addTearDown(() => developerMode.value = previousDeveloperMode);
    tester.view.physicalSize = const Size(1600, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final videos = [
      for (var index = 0; index < 24; index++)
        VideoCard(
          id: 'v$index',
          title: '视频 $index',
          coverUrl: 'https://example.com/$index.jpg',
        ),
    ];
    final feed = HomeFeed(
      sections: [
        HomeSection(title: '测试分区', videos: videos),
      ],
    );
    final container = ProviderContainer(
      overrides: [
        settingsProvider.overrideWith(_StubSettings.new),
        homeSectionsProvider.overrideWith(() => _StubHome(feed)),
        watchProvider.overrideWith(_EmptyWatch.new),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(_app(container));
    await tester.pumpAndSettle();

    final grid = find.byType(GridView);
    expect(grid, findsOneWidget);
    final builtCovers = find.byType(AppCachedNetworkImage).evaluate().length;
    expect(builtCovers, greaterThan(0));
    expect(builtCovers, lessThan(videos.length), reason: '视口外的卡片不应一次性全部构造');
    expect(find.text('视频 23'), findsNothing);

    final first = tester.getTopLeft(find.text('视频 0'));
    final second = tester.getTopLeft(find.text('视频 1'));
    final nextColumn = tester.getTopLeft(find.text('视频 2'));
    expect(second.dy, greaterThan(first.dy), reason: '每列先向下排满两行');
    expect(nextColumn.dx, greaterThan(first.dx), reason: '第三张卡片进入下一列');
    expect(nextColumn.dy, closeTo(first.dy, .5));

    final l10n = await AppLocalizations.delegate.load(const Locale('zh'));
    await tester.tap(find.byTooltip(l10n.nextPage));
    await tester.pumpAndSettle();
    final scrollable = find.descendant(of: grid, matching: find.byType(Scrollable));
    final position = tester.state<ScrollableState>(scrollable).position;
    expect(position.pixels, greaterThan(0), reason: '顶栏翻页按钮仍要驱动横滑区');

    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.text('视频 23'), findsOneWidget);
  });

  testWidgets('补齐一个分区不会重建其它分区的横排子树', (tester) async {
    final previousDeveloperMode = developerMode.value;
    developerMode.value = true;
    addTearDown(() => developerMode.value = previousDeveloperMode);
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final a = VideoCard(
      id: 'a0',
      title: 'A0',
      coverUrl: 'https://example.com/a0.jpg',
    );
    final bVideos = [
      for (var index = 0; index < 6; index++)
        VideoCard(
          id: 'b$index',
          title: 'B$index',
          coverUrl: 'https://example.com/b$index.jpg',
        ),
    ];
    final initial = HomeFeed(
      sections: [
        HomeSection(title: 'A', videos: [a]),
        HomeSection(title: 'B', videos: bVideos),
      ],
    );
    final container = ProviderContainer(
      overrides: [
        settingsProvider.overrideWith(_StubSettings.new),
        homeSectionsProvider.overrideWith(() => _StubHome(initial)),
        watchProvider.overrideWith(_EmptyWatch.new),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(_app(container));
    await tester.pumpAndSettle();
    final before = tester.widget<Text>(find.text('A0'));

    final home = container.read(homeSectionsProvider.notifier) as _StubHome;
    home.emit(
      HomeFeed(
        sections: [
          HomeSection(title: 'A', videos: [a]),
          HomeSection(
            title: 'B',
            videos: [
              VideoCard(
                id: 'b-new',
                title: 'B-new',
                coverUrl: 'https://example.com/b-new.jpg',
              ),
              ...bVideos,
            ],
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('B-new'), findsOneWidget);
    expect(identical(tester.widget<Text>(find.text('A0')), before), isTrue);
  });
}
