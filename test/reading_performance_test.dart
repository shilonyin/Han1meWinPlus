import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/core/app_motion.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/data/comic_repository.dart';
import 'package:han1me_win_plus/src/data/local/comic_feed_cache.dart';
import 'package:han1me_win_plus/src/data/local/comic_store.dart';
import 'package:han1me_win_plus/src/data/local/download_repository.dart';
import 'package:han1me_win_plus/src/data/local/feed_cache_store.dart';
import 'package:han1me_win_plus/src/data/remote/mangadex_api.dart';
import 'package:han1me_win_plus/src/domain/models/account.dart';
import 'package:han1me_win_plus/src/domain/models/comic.dart';
import 'package:han1me_win_plus/src/features/account/account_controller.dart';
import 'package:han1me_win_plus/src/features/comics/comic_detail_snapshot.dart';
import 'package:han1me_win_plus/src/features/comics/comic_pages.dart';
import 'package:han1me_win_plus/src/features/comics/comic_source_manager.dart';
import 'package:han1me_win_plus/src/features/comics/venerax_source_loader.dart';
import 'package:han1me_win_plus/src/features/comics/venerax_js_engine.dart';
import 'package:han1me_win_plus/src/features/navigation/app_shell.dart';
import 'package:han1me_win_plus/src/features/navigation/exit_coordinator.dart';
import 'package:han1me_win_plus/src/features/reading/reading_page.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';
import 'package:han1me_win_plus/src/features/shared/scroll_actions.dart';

class _Settings extends SettingsController {
  @override
  Future<AppSettings> build() async =>
      const AppSettings(useSystemTitleBar: false);
}

class _Account extends AccountController {
  @override
  Future<Account?> build() async => null;
}

class _Downloads extends DownloadController {
  @override
  Future<DownloadState> build() async => const DownloadState();
}

class _FakeLibrary extends ComicLibraryController {
  @override
  Future<ComicLibraryState> build() async => const ComicLibraryState(
    favorites: [ComicCard(id: 'lib', title: '书库里的长长书名会被截断', coverUrl: '')],
  );
}

ComicReaderState _readerState() => ComicReaderState(
  progress: const {'lib': 2, 'his': 4},
  history: const [
    ComicHistoryEntry(
      id: 'his',
      title: '云云 decimal',
      coverUrl: '',
      page: 4,
      pageCount: 24,
      chapterId: 'his|3',
      chapterTitle: '第 3 话',
      at: 30 * 1000,
    ),
  ],
);

class _MemoryStore implements FeedCacheBackend {
  final _data = <String, Map<String, dynamic>>{};

  @override
  Future<Map<String, dynamic>?> read(String key) async {
    final value = _data[key];
    return value == null ? null : Map<String, dynamic>.from(value);
  }

  @override
  Future<void> write(String key, Map<String, dynamic> value) async {
    _data[key] = Map<String, dynamic>.from(value);
  }

  @override
  Future<void> removeWhere(bool Function(String key) test) async {
    _data.removeWhere((key, _) => test(key));
  }
}


ComicSearchResult _books(String title, [int count = 1]) => ComicSearchResult(
  items: List.generate(count, (i) => ComicCard(id: '$title$i', title: '$title$i', coverUrl: '')),
  page: 1,
  totalPages: 1,
);

class _Engine extends Fake implements VeneraJsEngine {
  final partition = Completer<String>();
  var requests = 0;

  @override
  dynamic eval(String code, {String? name}) {
    if (code.contains('map(e => e.type)')) {
      return jsonEncode(['multiPageComicList', 'multiPartPage', 'multiPageComicList']);
    }
    if (code.contains('explore[0].type')) return jsonEncode('multiPageComicList');
    if (code.contains('explore[0].load(1)')) {
      requests++;
      return partition.future;
    }
    if (code.contains('explore[1].load()')) throw StateError('单个分区暂时离线');
    if (code.contains('explore[2].load(1)')) return '[{"id":"A"},{"id":"B"}]';
    throw StateError('未知请求');
  }
}

class _PagedEngine extends Fake implements VeneraJsEngine {
  final calls = <(int, int)>[];
  @override
  dynamic eval(String code, {String? name}) {
    if (code.contains('map(e => e.type)')) {
      return jsonEncode(['multiPageComicList', 'multiPageComicList', 'multiPageComicList', 'multiPartPage']);
    }
    final match = RegExp(r'explore\[(\d+)\]\.load\((\d*)\)').firstMatch(code)!;
    final section = int.parse(match[1]!);
    final page = int.tryParse(match[2]!) ?? 1;
    calls.add((section, page));
    return jsonEncode({
      'comics': [{'id': '$section-${section == 1 ? 1 : page}'}],
      if (section == 0) 'maxPage': 1,
      if (section == 2) 'maxPage': '3',
    });
  }
}

class _CategoryEngine extends Fake implements VeneraJsEngine {
  final calls = <String>[];

  @override
  dynamic eval(String code, {String? name}) {
    if (code.contains('.category ?')) {
      return jsonEncode([
        {
          'name': '主题',
          'categories': ['每周必看'],
        },
      ]);
    }
    if (code.contains('categoryComics.load')) {
      calls.add(code);
      return jsonEncode({
        'comics': [
          {'id': 'category-ok', 'title': '分类结果'},
        ],
        'maxPage': 1,
      });
    }
    if (code.contains('optionLoader')) {
      return jsonEncode([
        {
          'options': ['mr-最新'],
        },
      ]);
    }
    throw StateError('未知分类请求');
  }
}

class _Manager extends ChangeNotifier implements ComicSourceManager {
  @override
  int feedRevision = 0;

  void changeSource() {
    feedRevision++;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Repository extends ComicRepository {
  _Repository() : super(ComicSourceManager.instance);

  final pending = <Completer<ComicSearchResult>>[];
  final sections = <int>[];
  final pages = <int>[];
  final sectionPages = <(int, int)>[];
  Future<ComicSearchResult> Function(int index, int page)? sectionLoader;
  void Function(int, ComicSearchResult)? publish;

  @override
  Future<ComicSearchResult> feed({
    required MangaDexCategory category,
    required MangaDexSort sort,
    String query = '',
    int page = 1,
    void Function(int, ComicSearchResult)? onPartition,
  }) {
    pages.add(page);
    publish = onPartition;
    final next = Completer<ComicSearchResult>();
    pending.add(next);
    return next.future;
  }

  @override
  Future<ComicHome> home() => throw StateError('主推不应另取一次首页');

  @override
  Future<ComicSearchResult> sectionFeed(int index, {int page = 1}) async {
    sections.add(index);
    sectionPages.add((index, page));
    if (sectionLoader != null) return sectionLoader!(index, page);
    return _books('分区$index-', 120);
  }

  @override
  Future<List<VeneraExploreSection>> sourceExploreSections() async =>
      const [VeneraExploreSection(index: 1, title: 'Latest'), VeneraExploreSection(index: 2, title: 'D7')];

  @override
  Future<List<VeneraCategoryItem>> sourceCategories() async => const [];
}

void main() {
  late _Repository repo;
  late _Manager manager;
  late ComicFeedCache cache;
  late ProviderContainer container;
  final feed = readingFeedProvider(defaultReadingFeed);
  const firstKey = 'feed:all:popular::1';

  setUp(() {
    repo = _Repository();
    manager = _Manager();
    addTearDown(manager.dispose);
    cache = ComicFeedCache(store: _MemoryStore());
    container = ProviderContainer(overrides: [
      settingsProvider.overrideWith(_Settings.new),
      downloadProvider.overrideWith(_Downloads.new),
      accountProvider.overrideWith(_Account.new),
      comicLibraryProvider.overrideWith(_FakeLibrary.new),
      comicSourceManagerProvider.overrideWithValue(manager),
      comicFeedCacheProvider.overrideWithValue(cache),
      comicRepositoryProvider.overrideWithValue(repo),
      readingStoreProvider.overrideWith((ref) async => _readerState()),
      comicDetailProvider.overrideWith((ref, id) async => ComicDetailSnapshot.ready(ComicDetail(
        id: id, title: id, coverUrl: '', pageCount: 0, tags: const [], imageUrls: const [],
      ))),
    ]);
    addTearDown(container.dispose);
  });

  test('源目录识别字面量，动态名称留给脚本处理', () {
    final source = sourceHeader('''
      class Demo extends ComicSource {
        name = "目录样例"
        key = 'demo'
        version = "1.0";
        account = {login: async () => true}
      }
    ''');
    expect(source?.name, '目录样例');
    expect(source?.key, 'demo');
    expect(source?.hasLogin, isTrue);
    expect(sourceHeader('class Dynamic extends ComicSource {\nkey="k"\nname=localize("k")\n}'), isNull);
  });

  test('禁漫与 Pica 分类都把空参数交给源默认值，并读取动态排序选项', () async {
    for (final key in ['jm', 'picacg']) {
      final engine = _CategoryEngine();
      final loader = VeneraSourceLoader(engine: engine);
      final categories = await loader.categories(key);
      final result = await loader.categoryComics(key, categories.single);

      expect(result.items.single.id, 'category-ok');
      expect(engine.calls.single, contains('null'));
      expect(engine.calls.single, contains('["mr"]'));
    }
  });

  test('聚合推荐翻页会跳过固定榜、已到末页和重复榜', () async {
    final engine = _PagedEngine();
    final loader = VeneraSourceLoader(engine: engine);
    expect((await loader.explore('demo')).items, hasLength(4));
    expect((await loader.explore('demo', page: 2)).items.single.id, '2-2');
    final last = await loader.explore('demo', page: 3);
    expect(last.items.single.id, '2-3');
    expect(last.totalPages, 3);
    expect(engine.calls, [(0, 1), (1, 1), (2, 1), (3, 1), (1, 2), (2, 2), (2, 3)]);
  });

  test('聚合与单分区同时请求只加载一次，单区失败不阻塞后续区，按声明顺序去重', () async {
    final engine = _Engine();
    final loader = VeneraSourceLoader(engine: engine);
    final loaded = <int>[];
    final all = loader.explore('source', onPartition: (index, _) => loaded.add(index));
    final section = loader.explorePartition('source', 0);
    await Future<void>.delayed(Duration.zero);
    expect(engine.requests, 1);
    engine.partition.complete('[{"id":"C"},{"id":"A"}]');
    expect((await all).items.map((e) => e.id), ['C', 'A', 'B']);
    expect((await section).items.map((e) => e.id), ['C', 'A']);
    expect(loaded, [0, 2]);
    await loader.explorePartition('source', 0);
    expect(engine.requests, 2, reason: '完成后仍可手动刷新');
  });

  test('推荐与 Hero 共用一个请求，首个分区先可读，完整列表才落盘', () async {
    final listen = container.listen(comicHomeProvider, (_, __) {});
    addTearDown(listen.close);
    await container.pump();
    await Future<void>.delayed(Duration.zero);
    expect(repo.pending, hasLength(1));
    final first = _books('第一批', 12);
    repo.publish!(1, first);
    await container.pump();
    expect(container.read(comicHomeProvider).requireValue.trending.first.title, '第一批0');
    expect(container.read(feed).requireValue.items, hasLength(12));
    expect(await cache.read(firstKey), isNull);
    const request = ReadingFeedRequest(label: '最新上架', section: 1);
    expect(container.read(readingCustomFeedProvider(request)).requireValue.items, hasLength(12));
    expect(repo.sections, isEmpty);
    repo.pending.single.complete(_books('完整', 121));
    await Future<void>.delayed(Duration.zero);
    await container.pump();
    expect(container.read(feed).requireValue.items, hasLength(121));
    expect((await cache.read(firstKey))!.items, hasLength(121));
    expect(container.read(comicHomeProvider).requireValue.trending.first.title, '完整0');
  });

  test('后台刷新不拿单个分区覆盖完整快照，失败仍可读旧数据', () async {
    await cache.write(firstKey, _books('旧', 121), savedAt: DateTime(2020));
    final listen = container.listen(feed, (_, __) {});
    addTearDown(listen.close);
    await container.read(feed.future);
    repo.publish!(1, _books('部分'));
    expect(container.read(feed).requireValue.items, hasLength(121));
    repo.pending.single.completeError(StateError('离线'));
    await Future<void>.delayed(Duration.zero);
    expect(container.read(feed).hasError, isTrue);
    expect(container.read(feed).valueOrNull!.items.first.title, '旧0');
  });

  test('主动刷新后，上一轮迟到的列表不能污染新列表和磁盘缓存', () async {
    await cache.write(firstKey, _books('旧'), savedAt: DateTime(2020));
    final listen = container.listen(feed, (_, __) {});
    addTearDown(listen.close);
    await container.read(feed.future);
    final previous = repo.publish!;
    container.invalidate(feed);
    await container.read(feed.future);
    expect(repo.pending, hasLength(2));
    repo.pending.last.complete(_books('新'));
    await Future<void>.delayed(Duration.zero);
    previous(1, _books('迟到分区'));
    repo.pending.first.complete(_books('迟到'));
    await Future<void>.delayed(Duration.zero);
    expect(container.read(feed).requireValue.items.single.title, '新0');
    expect((await cache.read(firstKey))!.items.single.title, '新0');
    expect(cache.recent(readingPartitionKey(1)), isNull);
  });

  test('近期分区缓存有上限，清除后内存与磁盘一起失效', () async {
    for (var i = 0; i < 20; i++) {
      cache.remember('$i', _books('分区$i'));
    }
    expect(cache.recent('0'), isNull);
    expect(cache.recent('19'), isNotNull);
    await cache.clear();
    expect(cache.recent('19'), isNull);
  });

  Future<void> mount(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1277, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => AppShell(navigationShell: shell, exitCoordinator: AppExitCoordinator()),
        branches: [
          for (final path in ['/', '/library', '/cache', '/settings', '/reading'])
            StatefulShellBranch(routes: [
              GoRoute(path: path, builder: (context, state) =>
                  path == '/reading' ? const ReadingPage() : Text('page-$path')),
            ]),
        ],
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: router,
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    ));
    await tester.pumpAndSettle();
  }

  test('新鲜推荐快照直接复用，点刷新仍能强制换一批', () async {
    await cache.write(firstKey, _books('快照', 121));
    final sub = container.listen(feed, (_, __) {});
    addTearDown(sub.close);
    expect((await container.read(feed.future)).items.first.title, '快照0');
    await Future<void>.delayed(Duration.zero);
    expect(repo.pending, isEmpty);
    container.invalidate(feed);
    await container.read(feed.future);
    expect(repo.pending, hasLength(1));
    repo.pending.single.complete(_books('手动'));
    await Future<void>.delayed(Duration.zero);
    expect(container.read(feed).requireValue.items.single.title, '手动0');
  });

  test('过期快照后台更新不替换眼前的 Hero 和列表', () async {
    await cache.write(firstKey, _books('眼前', 80), savedAt: DateTime(2020));
    final sub = container.listen(comicHomeProvider, (_, __) {});
    addTearDown(sub.close);
    await container.read(comicHomeProvider.future);
    final initial = container.read(feed).requireValue;
    repo.pending.single.complete(_books('下一次', 100));
    await Future<void>.delayed(Duration.zero);
    await container.pump();
    expect(container.read(feed).requireValue, same(initial));
    expect(container.read(comicHomeProvider).requireValue.trending.first.title, '眼前0');
    expect((await cache.read(firstKey))!.items.first.title, '下一次0');
  });

  Future<void> bottom(WidgetTester tester) async {
    final scroll = tester.widget<ScrollActions>(find.byType(ScrollActions)).controller;
    for (var i = 0; i < 3; i++) {
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pump();
    }
  }

  ComicSearchResult batch(String prefix, int page, {int pages = 2, int count = 42}) =>
      ComicSearchResult(items: _books(prefix, count).items, page: page, totalPages: pages);

  testWidgets('推荐可以滚过第 30 本，触底只接一次，追加去重并保留首屏', (tester) async {
    await mount(tester);
    await tester.tap(find.text('阅读'));
    await tester.pumpAndSettle();
    repo.pending.single.complete(batch('首批', 1));
    await tester.pumpAndSettle();
    expect(repo.pages, [1]);
    await bottom(tester);
    expect(find.text('首批41'), findsOneWidget);
    expect(repo.pages, [1, 2]);
    final previous = tester.getTopLeft(find.text('首批41'));
    repo.pending.last.complete(ComicSearchResult(
      items: [..._books('首批', 3).items, ..._books('续页', 24).items],
      page: 2,
      totalPages: 2,
    ));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('首批41')), previous);
    await bottom(tester);
    expect(find.text('续页23'), findsOneWidget);
    expect(repo.pages, [1, 2]);
    final scroll = tester.widget<ScrollActions>(find.byType(ScrollActions)).controller;
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(find.text('共 66 本'), findsOneWidget);
  });

  testWidgets('最新上架接到 60 本，切热门再回来仍是原有 60 本且下一页从 4 开始', (tester) async {
    repo.sectionLoader = (index, page) async =>
        batch('分区$index-$page-', page, pages: index == 1 ? 4 : 1, count: 20);
    await mount(tester);
    await tester.tap(find.text('阅读'));
    await tester.pumpAndSettle();
    repo.pending.single.complete(_books('主推'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('最新上架').last);
    await tester.pumpAndSettle();
    final scroll = tester.widget<ScrollActions>(find.byType(ScrollActions)).controller;
    for (var i = 0; i < 2; i++) {
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
    }
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(find.text('60 本'), findsOneWidget);
    await tester.tap(find.text('7 天热门').last);
    await tester.pumpAndSettle();
    // 后台推荐更新时，自己的首屏缓存可能已经被换成了另一批。
    cache.remember(readingPartitionKey(1), batch('后台', 1, pages: 4, count: 20));
    await tester.tap(find.text('最新上架').last);
    await tester.pumpAndSettle();
    expect(find.text('60 本'), findsOneWidget);
    expect(find.text('分区1-1-0'), findsOneWidget);
    await bottom(tester);
    await tester.pumpAndSettle();
    expect(repo.sectionPages, [(1, 1), (1, 2), (1, 3), (2, 1), (1, 4)]);
    expect(find.text('分区1-4-19'), findsOneWidget);
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.widget<ScrollActions>(find.byType(ScrollActions)).onRefresh();
    await tester.pumpAndSettle();
    expect(repo.sectionPages.last, (1, 1));
    expect(find.text('20 本'), findsOneWidget);
  });

  testWidgets('分区续页失败可重试，整页重复不再往下刷', (tester) async {
    repo.sectionLoader = (index, page) async {
      if (page == 2 && repo.sections.length == 2) throw StateError('离线');
      return batch('固定排行', page, pages: 100);
    };
    await mount(tester);
    await tester.tap(find.text('阅读'));
    await tester.pumpAndSettle();
    repo.pending.single.complete(_books('主推'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('最新上架').last);
    await tester.pumpAndSettle();
    await bottom(tester);
    await tester.pumpAndSettle();
    expect(find.text('固定排行41'), findsOneWidget);
    expect(repo.sectionPages, [(1, 1), (1, 2)]);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    await bottom(tester);
    expect(find.text('重试'), findsNothing);
    expect(repo.sectionPages, [(1, 1), (1, 2), (1, 2)]);
  });

  testWidgets('旧分区的后续页晚到，不会混进新分区', (tester) async {
    final delayed = Completer<ComicSearchResult>();
    repo.sectionLoader = (index, page) async {
      if (index == 1 && page == 2) return delayed.future;
      return batch('分区$index-', page, pages: index == 1 ? 2 : 1);
    };
    await mount(tester);
    await tester.tap(find.text('阅读'));
    await tester.pumpAndSettle();
    repo.pending.single.complete(_books('主推'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('最新上架').last);
    await tester.pumpAndSettle();
    await bottom(tester);
    final scroll = tester.widget<ScrollActions>(find.byType(ScrollActions)).controller;
    scroll.jumpTo(0);
    await tester.pump();
    await tester.tap(find.text('7 天热门').last);
    await tester.pumpAndSettle();
    delayed.complete(batch('迟到', 2));
    await tester.pumpAndSettle();
    await bottom(tester);
    expect(find.text('分区2-41'), findsOneWidget);
    expect(find.textContaining('迟到'), findsNothing);
    expect(repo.sectionPages, [(1, 1), (1, 2), (2, 1)]);
  });

  testWidgets('已缓存的推荐在后台失败时仍可查看，点重试可以恢复', (tester) async {
    await cache.write(firstKey, _books('已有内容', 50), savedAt: DateTime(2020));
    await mount(tester);
    await tester.tap(find.text('阅读'));
    await tester.pumpAndSettle();
    expect(find.text('已有内容0'), findsWidgets);
    repo.pending.first.completeError(StateError('离线'));
    await tester.pumpAndSettle();
    expect(find.text('已有内容0'), findsWidgets);
    await tester.tap(find.byTooltip(RegExp('刷新失败.*离线')));
    await tester.pumpAndSettle();
    expect(repo.pending, hasLength(2));
    repo.pending.last.complete(_books('恢复'));
    await tester.pumpAndSettle();
    expect(find.text('恢复0'), findsWidgets);
    expect(find.byTooltip(RegExp('刷新失败')), findsNothing);
  });

  testWidgets('切源立即清掉旧 Hero 和标签，上一源的慢请求结束后也不会闪回', (tester) async {
    await cache.write(firstKey, _books('旧推荐', 35), savedAt: DateTime(2020));
    await mount(tester);
    await tester.tap(find.text('阅读'));
    await tester.pumpAndSettle();
    expect(find.text('旧推荐0'), findsWidgets);
    await tester.tap(find.text('最新上架').last);
    await tester.pumpAndSettle();
    expect(find.text('分区1-0'), findsOneWidget);
    await cache.clear();
    manager.changeSource();
    await tester.pumpAndSettle();
    expect(find.text('旧推荐0'), findsNothing);
    expect(find.text('分区1-0'), findsNothing);
    expect(find.text('暂无推荐'), findsNothing);
    expect(repo.pending, hasLength(2));
    repo.pending.first.complete(_books('过期'));
    await tester.pumpAndSettle();
    expect(find.text('过期0'), findsNothing);
    expect(await cache.read(firstKey), isNull);
    repo.pending.last.complete(_books('新推荐'));
    await tester.pumpAndSettle();
    expect(find.text('新推荐0'), findsWidgets);
  });

  testWidgets('短暂路过不加载，悬停预热后点击直接复用，切回首帧恢复分区和滚动位置', (tester) async {
    await mount(tester);
    final read = find.text('阅读');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(read));
    await tester.pump(AppMotion.instant);
    await mouse.moveTo(const Offset(0, 0));
    await tester.pump(AppMotion.standard);
    expect(repo.pending, isEmpty);
    await mouse.moveTo(tester.getCenter(read));
    await tester.pump(AppMotion.standard);
    expect(repo.pending, hasLength(1));
    repo.pending.single.complete(_books('推荐条目', 121));
    await tester.pumpAndSettle();
    await tester.tap(read);
    await tester.pumpAndSettle();
    expect(repo.pending, hasLength(1));
    await tester.tap(find.text('最新上架').last);
    await tester.pumpAndSettle();
    expect(repo.sections, [1]);
    expect(find.text('分区1-0'), findsOneWidget);
    expect(find.text('分区1-119', skipOffstage: false), findsNothing);
    final built = find.textContaining('分区1-', skipOffstage: false).evaluate().length;
    expect(built, inInclusiveRange(1, 18), reason: '首屏只布局视口及缓存范围内的卡片');
    await tester.tap(find.text('7 天热门').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('最新上架').last);
    await tester.pump();
    expect(find.text('分区1-0'), findsOneWidget);
    expect(repo.sections, [1, 2]);
    await tester.pumpAndSettle();
    final scroll = tester.widget<ScrollActions>(find.byType(ScrollActions)).controller;
    scroll.jumpTo(720);
    await tester.pumpAndSettle();
    for (final label in ['主页', '下载', '主页']) {
      if (label == '下载') {
        await tester.tap(find.byTooltip(label));
      } else {
        await tester.tap(find.text(label));
      }
      await tester.pumpAndSettle();
      await tester.tap(read);
      await tester.pump();
      expect(tester.widget<ScrollActions>(find.byType(ScrollActions)).controller, same(scroll));
      expect(scroll.offset, closeTo(720, 1));
      expect(repo.pending, hasLength(1));
      expect(repo.sections, [1, 2]);
      await tester.pumpAndSettle();
    }
    await tester.widget<ScrollActions>(find.byType(ScrollActions)).onRefresh();
    await tester.pumpAndSettle();
    expect(repo.sections, [1, 2, 1]);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -20000));
    await tester.pumpAndSettle();
    expect(find.text('分区1-119'), findsOneWidget);
  });
}
