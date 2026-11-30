// 回归测试：里番 / 泡面番分类浏览页的滚动方式与首页一致。
//
// 背景：首页是一个 CustomScrollView，Hero 与内容同在一个滚动块里，鼠标 / 触控板放在
// 窗口任何位置拖动，整页一起走。分类浏览页原先把 Hero 与统计行钉在上方、只有结果
// 网格自己滚动：拖动落在 Hero 上没反应，滚轮要压在网格上才生效，两页手感不一致。
//
// 这里守：
//   1. 整页只有一个滚动条，Hero、统计行、结果都在里面（拖 Hero 整页跟着走）；
//   2. 滚动物理与缓存范围跟首页取同一组值（直接读首页源码比对，首页改了这里会红）；
//   3. 结果仍是按需构建的 sliver 网格，接页仍由滚到末尾触发；
//   4. 里番与泡面番两个页面的滚动结构一致。
import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary, ScrollCacheExtent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/app_scroll_behavior.dart';
import 'package:han1me_win_plus/src/core/developer_mode.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/data/assets/search_option_catalog.dart';
import 'package:han1me_win_plus/src/data/han1me_repository.dart';
import 'package:han1me_win_plus/src/data/local/json_store.dart';
import 'package:han1me_win_plus/src/data/local/video_meta_cache.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_api.dart'
    show Han1meApi, SearchResult;
import 'package:han1me_win_plus/src/data/remote/han1me_http_client.dart';
import 'package:han1me_win_plus/src/data/remote/jav/jav_api.dart';
import 'package:han1me_win_plus/src/domain/models/account.dart';
import 'package:han1me_win_plus/src/domain/models/search_query.dart';
import 'package:han1me_win_plus/src/domain/models/video.dart';
import 'package:han1me_win_plus/src/features/account/account_controller.dart';
import 'package:han1me_win_plus/src/features/search/search_controller.dart';
import 'package:han1me_win_plus/src/features/search/search_page.dart';
import 'package:han1me_win_plus/src/features/shared/cinema_hero_backdrop.dart';
import 'package:han1me_win_plus/src/features/search/search_suggestions.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';
import 'package:han1me_win_plus/src/features/shared/video_card.dart';
import 'package:han1me_win_plus/src/features/video/video_controller.dart';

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

/// 账号替身：build 永不完成，顶栏不会去刷资料。
class _AccountStub extends AccountController {
  final _never = Completer<Account?>();

  @override
  Future<Account?> build() => _never.future;
}

/// 只换掉 search()：首屏与往后接页都走真实 provider，只有仓库层是替身。
class _StubRepository extends Han1meRepository {
  _StubRepository(this.onSearch)
    : super(Han1meApi(Han1meHttpClient()), JavApi(Han1meHttpClient()));

  final Future<SearchResult> Function(int page) onSearch;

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
  }) => onSearch(page);
}

class _MemoryStore extends JsonStore {
  final _data = <String, Map<String, dynamic>>{};

  @override
  Future<Map<String, dynamic>> read(String fileName) async =>
      _data[fileName] ?? const {};

  @override
  Future<void> write(String fileName, Map<String, dynamic> value) async =>
      _data[fileName] = value;
}

/// 首屏给 80 张卡（约 12 排，远超一屏加缓存范围）：末尾那张一开始就在缓存范围之外，
/// 接下一页只能靠真的滚过去。第 2 页再给 2 张，到顶。
const _firstPageSize = 80;

VideoCard _card(String id, String title) =>
    VideoCard(id: id, title: title, coverUrl: '');

String _id(int page, int index) =>
    'p$page-${index.toString().padLeft(3, '0')}';

String _title(int page, int index) =>
    '作品 $page-${index.toString().padLeft(2, '0')}';

late List<int> requestedPages;
late ProviderContainer container;

/// 还活着的容器：同一个测试里先后渲染两个页面时，前一个要在这里显式释放，
/// 否则它托管的定时器会挂到测试结束。
final _liveContainers = <ProviderContainer>{};

/// 卸掉当前页面并释放它的容器。
Future<void> _disposeCurrentPage(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  if (_liveContainers.remove(container)) container.dispose();
  await tester.pump();
}

Future<SearchResult> _fakeSearch(int page) async {
  requestedPages.add(page);
  return SearchResult(
    items: page <= 1
        ? [
            for (var i = 1; i <= _firstPageSize; i++)
              _card(_id(1, i), _title(1, i)),
          ]
        : [_card(_id(2, 1), _title(2, 1)), _card(_id(2, 2), _title(2, 2))],
    page: page.clamp(1, 2),
    totalPages: 2,
  );
}

SearchOptionCatalog _catalog() => SearchOptionCatalog(
  genres: SearchOptionGroup(const [
    SearchOption(labels: {'zh-rCN': '里番'}, searchKey: '裏番'),
    SearchOption(labels: {'zh-rCN': '泡面番'}, searchKey: '泡麵番'),
  ]),
  // 统计行右侧的排序胶囊要有真实排序键才点得动。
  sorts: SearchOptionGroup(const [
    SearchOption(labels: {'zh-rCN': '最新'}, searchKey: 'latest'),
    SearchOption(labels: {'zh-rCN': '热门'}, searchKey: 'popular'),
  ]),
  durations: SearchOptionGroup(const []),
  releaseDates: SearchOptionGroup(const []),
  tags: const {},
);

const _genres = ['里番', '泡面番'];

Future<void> _pump(
  WidgetTester tester,
  String genre, {
  Future<SearchResult> Function(int page)? search,
}) async {
  requestedPages = [];
  container = ProviderContainer(
    overrides: [
      settingsProvider.overrideWith(() => _StubSettings(AppSettings())),
      searchHistoryProvider.overrideWith(_StubHistory.new),
      searchOptionCatalogProvider.overrideWith((ref) async => _catalog()),
      han1meRepositoryProvider.overrideWithValue(
        _StubRepository(search ?? _fakeSearch),
      ),
      videoMetaCacheProvider.overrideWithValue(VideoMetaCache(_MemoryStore())),
      // Hero 会对前几张封面读这个 provider；给个空实现，避免测试里发真实详情页请求。
      videoCardMetaProvider.overrideWith((ref, id) async => VideoCard(id: id, title: '', coverUrl: '')),
      accountProvider.overrideWith(_AccountStub.new),
      // Hero 背景会读前几个作品的详情图，换成本地替身免得打网络。
      for (var i = 1; i <= 5; i++)
        videoDetailProvider(_id(1, i)).overrideWith(
          (ref) async => VideoDetail(
            id: _id(1, i),
            title: _id(1, i),
            tags: const [],
            sources: const [],
            playlist: const [],
            related: const [],
          ),
        ),
    ],
  );
  _liveContainers.add(container);
  addTearDown(() {
    if (_liveContainers.remove(container)) container.dispose();
  });
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: RepaintBoundary(
        key: _paintKey,
        child: MaterialApp(
          // 与应用入口同一套滚动行为（鼠标 / 触控板拖动算数）。
          scrollBehavior: const AppScrollBehavior(),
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
    ),
  );
  await tester.pumpAndSettle();
}

Finder _pageScroll() => find.byType(CustomScrollView);

/// 整页滚动视图里的某段文字。
Finder _inPage(String text) =>
    find.descendant(of: _pageScroll(), matching: find.text(text));

/// 整页的绘制边界：像素断言从这里截图。
const _paintKey = ValueKey('browse-paint-surface');

/// [finder] 那一小块（四边各外扩几像素）里最亮的像素亮度（0–255）。
///
/// 只查「元素在不在」查不出被遮住的情况：盖住它的那一层照样让元素存在。
Future<int> _maxLuma(WidgetTester tester, Finder finder) async {
  final rect = tester.getRect(finder).inflate(6);
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_paintKey),
  );
  var best = 0;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    final raw = await image.toByteData();
    for (var y = rect.top.floor(); y < rect.bottom.ceil(); y++) {
      for (var x = rect.left.floor(); x < rect.right.ceil(); x++) {
        final i = (y * image.width + x) * 4;
        final r = raw!.getUint8(i);
        final g = raw.getUint8(i + 1);
        final b = raw.getUint8(i + 2);
        final luma = (r * 299 + g * 587 + b * 114) ~/ 1000;
        if (luma > best) best = luma;
      }
    }
  });
  return best;
}

/// 整页滚动视图当前的滚动偏移（0 = 在顶部）。
///
/// 滚出可视区的文字默认查找器是找不到的，衡量「回没回到顶部」要读偏移而不是读坐标。
double _pageOffset(WidgetTester tester) => tester
    .state<ScrollableState>(
      find.descendant(of: _pageScroll(), matching: find.byType(Scrollable)).first,
    )
    .position
    .pixels;

/// 统计行的文案（「共 N 部作品」里的 N 是站点给的总页数）。
String get _statsText => '共 2 部作品';

int _verticalScrollables(WidgetTester tester) => tester
    .widgetList<Scrollable>(find.byType(Scrollable))
    .where(
      // 搜索建议面板（SearchSuggestions）里那个不算：它平时是收起的（透明、不接收手势），
      // 只在输入框聚焦时才展开 —— 这是首页和分类页共有的一条输入辅助，不是结果区的滚动条。
      (scrollable) =>
          axisDirectionToAxis(scrollable.axisDirection) == Axis.vertical &&
          find
              .ancestor(
                of: find.byWidget(scrollable),
                matching: find.byType(SearchSuggestions),
              )
              .evaluate()
              .isEmpty,
    )
    .length;

/// 页面的滚动结构签名：滚动物理、缓存范围、是否受控、纵向滚动条数量。
String _scrollSignature(WidgetTester tester) {
  final view = tester.widget<CustomScrollView>(_pageScroll());
  return [
    view.physics.runtimeType.toString(),
    view.scrollCacheExtent.toString(),
    view.controller == null ? 'primary' : 'controlled',
    _verticalScrollables(tester).toString(),
  ].join('|');
}

void main() {
  setUp(() {
    // 封面一律纯色块：不发网络请求，测试只关心滚动。
    final previous = developerMode.value;
    developerMode.value = true;
    addTearDown(() => developerMode.value = previous);
  });

  for (final genre in _genres) {
    group(genre, () {
    testWidgets('Hero 延伸的渐隐背景垫在下面，不盖住统计行（深色）', (tester) async {
      await _pump(tester, genre);

      // 背景若留在滚动内容里，它向下延伸的那截（深色主题的渐隐过渡）会盖住
      // 后面的统计行和卡片。
      expect(
        find.descendant(
          of: _pageScroll(),
          matching: find.byType(CinemaHeroBackdrop),
        ),
        findsNothing,
      );

      // 统计行那一小块里要有明显亮于底色的像素：被盖住时这里是一片纯暗。
      expect(await _maxLuma(tester, _inPage(_statsText)), greaterThan(120));
    });

      testWidgets('整页只有一个滚动条，Hero、统计行、结果都在里面', (tester) async {
        await _pump(tester, genre);

        expect(_pageScroll(), findsOneWidget);
        expect(_verticalScrollables(tester), 1);
        expect(_inPage(genre), findsOneWidget);
        expect(_inPage(_statsText), findsOneWidget);
        expect(_inPage(_title(1, 1)), findsOneWidget);
      });

      testWidgets('在 Hero 上拖动：按着就整页跟随，松手后顺着惯性继续滑', (tester) async {
        await _pump(tester, genre);
        final heroTop = tester.getTopLeft(_inPage(genre)).dy;
        final statsTop = tester.getTopLeft(_inPage(_statsText)).dy;
        final cardTop = tester.getTopLeft(_inPage(_title(1, 1))).dy;

        // 分步手势：第一段越过触发阈值，第二段结束时手指还按在屏幕上。
        final gesture = await tester.startGesture(
          tester.getCenter(_inPage(genre)),
        );
        await gesture.moveBy(
          const Offset(0, -120),
          timeStamp: const Duration(milliseconds: 100),
        );
        await tester.pump();
        await gesture.moveBy(
          const Offset(0, -180),
          timeStamp: const Duration(milliseconds: 200),
        );
        await tester.pump();

        // 手指没松：整页已经跟着走了 —— 这就是「随滑动整体跟随移动」。
        final heroMoved = heroTop - tester.getTopLeft(_inPage(genre)).dy;
        // 触发阈值那一段也完整计入（页面从手指按下那一刻起就跟手）。
        expect(heroMoved, closeTo(300, 4), reason: '按住拖 300，页面就该跟着走 300');
        expect(
          statsTop - tester.getTopLeft(_inPage(_statsText)).dy,
          closeTo(heroMoved, .5),
          reason: '统计行要和 Hero 一起走',
        );
        expect(
          cardTop - tester.getTopLeft(_inPage(_title(1, 1))).dy,
          closeTo(heroMoved, .5),
          reason: '卡片要和 Hero 一起走，而不是各滚各的',
        );

        // 没带速度地松手：停在原地。
        await gesture.up();
        await tester.pumpAndSettle();
        expect(
          heroTop - tester.getTopLeft(_inPage(genre)).dy,
          closeTo(heroMoved, .5),
        );

        // 带着速度拖再松手：顺着惯性继续滑。拖动落在卡片上 —— Hero 标题此刻已经
        // 滑到顶部导航浮层底下，从那里起手会被导航栏接走。
        final beforeFling = _pageOffset(tester);
        await tester.timedDrag(
          _inPage(_title(1, 1)),
          const Offset(0, -200),
          const Duration(milliseconds: 120),
        );
        await tester.pumpAndSettle();
        expect(
          _pageOffset(tester),
          greaterThan(beforeFling + 200 + 40),
          reason: '松手后还要顺着惯性继续滑',
        );
      });

      testWidgets('鼠标直接拖 Hero 也能滚（与应用入口同一套滚动行为）', (tester) async {
        await _pump(tester, genre);
        final heroTop = tester.getTopLeft(_inPage(genre)).dy;

        await tester.drag(
          _inPage(genre),
          const Offset(0, -240),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();

        expect(
          heroTop - tester.getTopLeft(_inPage(genre)).dy,
          greaterThan(0),
          reason: '触发区域是整个窗口，压在 Hero 上也要生效',
        );
      });

      testWidgets('滚轮压在 Hero 上也能滚', (tester) async {
        await _pump(tester, genre);
        final heroTop = tester.getTopLeft(_inPage(genre)).dy;

        // 真实滚轮是一条悬停在画面上的鼠标指针发出的滚动信号：
        // 先把指针放到 Hero 上，再发一条「向下滚 240」（增量 dy 为正是往下滚）。
        final onHero = tester.getCenter(_inPage(genre));
        await tester.sendEventToBinding(
          PointerHoverEvent(kind: PointerDeviceKind.mouse, position: onHero),
        );
        await tester.pump();
        await tester.sendEventToBinding(
          PointerScrollEvent(
            kind: PointerDeviceKind.mouse,
            position: onHero,
            scrollDelta: const Offset(0, 240),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          heroTop - tester.getTopLeft(_inPage(genre)).dy,
          closeTo(240, .5),
          reason: '滚轮落在 Hero 上要带着整页往下走',
        );
      });

      testWidgets('结果仍是按需构建的 sliver 网格，不提前把每一页都实例化', (
        tester,
      ) async {
        await _pump(tester, genre);

        expect(find.byType(VideoCardGrid), findsNothing);
        expect(find.byType(SliverGrid), findsOneWidget);
        expect(
          // 缓存范围里预先建好的卡片算「舞台外」，默认的查找器看不到，连它们一起数。
          find.byType(VideoCardTile, skipOffstage: false).evaluate().length,
          lessThan(_firstPageSize),
          reason: '80 张卡只该建出一屏加缓存范围里的那几十张',
        );
      });

      testWidgets('滚到底才接下一页，到最后一页不再请求', (tester) async {
        await _pump(tester, genre);
        // 末尾在缓存范围之外：没滚过去就不该接页。
        expect(requestedPages, [1]);

        for (var i = 0; i < 12 && !requestedPages.contains(2); i++) {
          await tester.drag(_pageScroll(), const Offset(0, -2400));
          await tester.pumpAndSettle();
        }
        expect(requestedPages, contains(2), reason: '滚到末尾要把第 2 页接上');
        // 接页是在末尾那行滚进缓存范围时发生的（还没露面就先接上）；
        // 再往下滚一点，第 2 页的卡片就该露出来。
        await tester.drag(_pageScroll(), const Offset(0, -1200));
        await tester.pumpAndSettle();
        expect(_inPage(_title(2, 1)), findsOneWidget);

        for (var i = 0; i < 3; i++) {
          await tester.drag(_pageScroll(), const Offset(0, -2400));
          await tester.pumpAndSettle();
        }
        expect(requestedPages.where((page) => page > 2), isEmpty);
      });

      testWidgets('换排序后新结果从顶部重新排出（与原先换条件重置网格一致）', (tester) async {
        await _pump(tester, genre);

        // 统计行还露在眼前时点排序 —— 这也是唯一点得到排序的位置。
        await tester.drag(_pageScroll(), const Offset(0, -250));
        await tester.pumpAndSettle();
        final before = _pageOffset(tester);
        expect(before, greaterThan(200));
        expect(_inPage(_statsText), findsOneWidget);

        await tester.tap(find.text('最新'));
        await tester.pumpAndSettle();

        // 换条件时结果区先进入加载状态，内容高度缩回去，页面自然回到顶部 ——
        // 新结果出来后从头排，效果等同原先「整个网格重建、位置归零」。
        expect(_pageOffset(tester), 0);
        expect(_inPage(_statsText), findsOneWidget);
        expect(_inPage(_title(1, 1)), findsOneWidget);
      });

      testWidgets('点刷新后回到顶部，让刷新结果立刻可见（与首页一致）', (tester) async {
        await _pump(tester, genre);
        final l10n = AppLocalizations.of(tester.element(find.byType(SearchPage)))!;

        await tester.drag(_pageScroll(), const Offset(0, -1200));
        await tester.pumpAndSettle();
        expect(_pageOffset(tester), greaterThan(600));

        await tester.tap(find.byTooltip(l10n.refresh));
        await tester.pumpAndSettle();

        expect(_pageOffset(tester), 0);
      });
    });
  }

  testWidgets('滚动物理与缓存范围跟首页取同一组值', (tester) async {
    await _pump(tester, '里番');
    // 直接读首页源码：首页以后改了取值，这里会红，提醒把分类页一起改。
    final home = File(
      'lib/src/features/explore/explore_page.dart',
    ).readAsStringSync();
    final homePhysics = RegExp(
      'physics: const ([A-Za-z]+)[(]',
    ).firstMatch(home)?.group(1);
    final homeCache = double.tryParse(
      RegExp(
        'scrollCacheExtent: const ScrollCacheExtent[.]pixels[(]([0-9.]+)[)]',
      ).firstMatch(home)?.group(1) ?? '',
    );
    expect(homePhysics, isNotNull, reason: '没在首页里找到滚动物理的声明');
    expect(homeCache, isNotNull, reason: '没在首页里找到滚动缓存范围的声明');

    final view = tester.widget<CustomScrollView>(_pageScroll());
    expect(view.physics?.runtimeType.toString(), homePhysics);
    expect(view.scrollCacheExtent, ScrollCacheExtent.pixels(homeCache!));
  });


  testWidgets('里番与泡面番的滚动结构一致', (tester) async {
    final signatures = <String>[];
    for (final genre in _genres) {
      await _pump(tester, genre);
      signatures.add(_scrollSignature(tester));
      // 先把这一个页面连同容器释放干净，再渲染下一个。
      await _disposeCurrentPage(tester);
    }
    expect(signatures[0], signatures[1]);
    expect(signatures[0], contains('controlled'));
  });
}
