import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderEditable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/core/app_responsive.dart';
import 'package:han1me_win_plus/src/core/color_contrast.dart';
import 'package:han1me_win_plus/src/data/comic_repository.dart';
import 'package:han1me_win_plus/src/data/local/comic_store.dart';
import 'package:han1me_win_plus/src/data/remote/mangadex_api.dart';
import 'package:han1me_win_plus/src/domain/models/comic.dart';
import 'package:han1me_win_plus/src/features/comics/comic_pages.dart';
import 'package:han1me_win_plus/src/features/comics/comic_source_manager.dart';
import 'package:han1me_win_plus/src/features/shared/hero_banner_backdrop.dart';
import 'package:han1me_win_plus/src/features/shared/hero_theme.dart';
import 'package:han1me_win_plus/src/features/reading/reading_page.dart';
import 'package:han1me_win_plus/src/features/reading/reading_source_picker.dart';

/// Picacg 封面的图床代理形态（签名用占位）：Hero 要换成内嵌的原图。
const _proxiedHeroCover =
    'https://storage1.picacomic.com/static/tobeimg/SIGNATURE_PLACEHOLDER_0000000000000000000/rs:fill:300:400:0/g:sm/aHR0cHM6Ly9zdG9yYWdlMS5waWNhY29taWMuY29tL3N0YXRpYy9jZjdjOGY0ZC0yNjNmLTQ3YTEtYTg1MC1iODBkMDI2MzBlN2UuanBn.jpg';
const _hero = ComicCard(
  id: 'hero',
  title: '强人所难',
  coverUrl: _proxiedHeroCover,
);
const _items = [
  ComicCard(id: 'r1', title: '排行一', coverUrl: ''),
  ComicCard(id: 'r2', title: '排行二', coverUrl: ''),
];

class _FakeHome extends ComicHomeController {
  @override
  Future<ComicHome> build() async =>
      ComicHome(trending: [_hero], latest: const []);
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

/// 详情页与高级浏览用替身页：真实页面会去抓网络。
Widget _app({
  List<Override> overrides = const [],
  double width = 1600,
  Brightness brightness = Brightness.light,
}) {
  return ProviderScope(
    overrides: [
      comicHomeProvider.overrideWith(_FakeHome.new),
      comicLibraryProvider.overrideWith(_FakeLibrary.new),
      comicDetailProvider.overrideWith(
        (ref, id) async => ComicDetail(
          id: id,
          title: _hero.title,
          coverUrl: '',
          pageCount: 0,
          tags: const [],
          imageUrls: const [],
          // 历史条目记的章节 id：详情不带分页图时，「继续阅读」按它去取图。
          chapters: const [
            ComicChapter(id: 'his|3', number: '3', title: '第 3 话', language: '', pages: 24),
          ],
          description: '这是一段主推简介',
        ),
      ),
      readingFeedProvider.overrideWith(
        (ref, args) async =>
            const ComicSearchResult(items: _items, page: 1, totalPages: 1),
      ),
      readingStoreProvider.overrideWith((ref) async => _readerState()),
      readingSectionsProvider.overrideWith((ref) async => []),
      readingCategoriesProvider.overrideWith((ref) async => []),
      ...overrides,
    ],
    child: MaterialApp.router(
      theme: ThemeData(brightness: brightness),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      routerConfig: GoRouter(
        initialLocation: '/reading',
        routes: [
          GoRoute(
            path: '/reading',
            builder: (context, state) => const ReadingPage(),
          ),
          // browse 必须排在 :id 前面，否则 /comics/browse 会被当成 id=browse 的详情页。
          GoRoute(
            path: '/comics/browse',
            builder: (context, state) => const Scaffold(body: Text('高级浏览')),
          ),
          GoRoute(
            path: '/comics/:id',
            builder: (context, state) =>
                Scaffold(body: Text('详情 ${state.pathParameters['id']}')),
          ),
        ],
      ),
    ),
  );
}

/// 没有当前源的仓库替身：取章节图时像真实仓库一样抛 [ComicSourceException]。
class _NoSourceRepository extends ComicRepository {
  _NoSourceRepository() : super(ComicSourceManager.instance);

  @override
  Future<List<String>> chapterImages(String chapterId) async =>
      throw const ComicSourceException('还没有选择漫画源 · 在「数据源 → 管理」里添加并启用一个');
}

/// 页面是一个 CustomScrollView，下方的分区要滚进缓存范围才会被布局。
Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    240,
    scrollable: find.byType(Scrollable).first,
  );
  for (var i = 0; i < 3; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _pump(
  WidgetTester tester, {
  double width = 1600,
  // Hero 与主页同规格后首屏到不了历史区，默认给一个能看全个人分区的窗口高。
  double height = 1300,
  List<Override> overrides = const [],
  Brightness brightness = Brightness.light,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    _app(width: width, overrides: overrides, brightness: brightness),
  );
  // 等各级 FutureProvider 落地；不去等网络图片，所以用固定帧数而不是 pumpAndSettle。
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  group('阅读历史数据', () {
    test('同一本书只留最新一条，超过上限截断', () {
      final base = DateTime.now().millisecondsSinceEpoch;
      final seeded = List.generate(
        ComicHistoryEntry.maxCount,
        (index) => ComicHistoryEntry(
          id: 'c$index',
          title: '',
          coverUrl: '',
          page: 0,
          pageCount: 0,
          at: base,
        ),
      );
      final touched = ComicHistoryEntry.touch(
        seeded,
        ComicHistoryEntry(
          id: 'c5',
          title: 'new',
          coverUrl: '',
          page: 9,
          pageCount: 0,
          at: base + 1,
        ),
      );
      // 恰好等于上限时再 touch 已有的一本：旧的那条被移走，总数不变。
      expect(touched.length, ComicHistoryEntry.maxCount);
      expect(touched.first.title, 'new');
      expect(touched.where((item) => item.id == 'c5').length, 1);
      final overflow = ComicHistoryEntry.touch(
        touched,
        ComicHistoryEntry(
          id: 'fresh',
          title: '',
          coverUrl: '',
          page: 0,
          pageCount: 0,
          at: base + 2,
        ),
      );
      expect(overflow.length, ComicHistoryEntry.maxCount);
      expect(overflow.last.id, 'c22', reason: '最旧的 c23 被挤出上限');
    });

    test('json 往返保留历史，旧文件没有 history 时为空', () {
      final state = ComicReaderState.fromJson({..._readerState().toJson()});
      expect(state.history.single.chapterTitle, '第 3 话');
      expect(state.history.single.chapterId, 'his|3');
      expect(state.progress['lib'], 2);
      expect(ComicReaderState.fromJson({'progress': {}}).history, isEmpty);
    });

    test('相对时间跨天跨年', () {
      final now = DateTime(2026, 11, 29, 14, 30);
      int at(DateTime time) => time.millisecondsSinceEpoch;
      expect(readingHistoryWhen(at(now), now: now), '刚刚');
      expect(
        readingHistoryWhen(
          at(now.subtract(const Duration(minutes: 5))),
          now: now,
        ),
        '5 分钟前',
      );
      expect(
        readingHistoryWhen(
          at(now.subtract(const Duration(hours: 3))),
          now: now,
        ),
        '3 小时前',
      );
      expect(
        readingHistoryWhen(at(DateTime(2026, 11, 28, 23, 0)), now: now),
        '昨天',
      );
      expect(
        readingHistoryWhen(at(DateTime(2026, 11, 24, 9, 0)), now: now),
        '5 天前',
      );
      expect(
        readingHistoryWhen(at(DateTime(2026, 10, 1, 9, 0)), now: now),
        '10月1日',
      );
      expect(
        readingHistoryWhen(at(DateTime(2025, 12, 31, 9, 0)), now: now),
        '2025年12月31日',
      );
    });
  });

  testWidgets('面板里只有搜索、数据源、排序与高级浏览，没有品牌行、已关注作品、18+', (tester) async {
    await _pump(tester);
    expect(find.text('Manga Library'), findsNothing, reason: '品牌行已去掉');
    expect(find.text('最多关注'), findsOneWidget);
    expect(find.text('已关注作品'), findsNothing, reason: '已关注作品入口已去掉');
    expect(find.text('高级浏览'), findsOneWidget);
    expect(find.text('18+'), findsNothing);
    expect(find.text('这是一段主推简介'), findsOneWidget, reason: '主推简介来自详情接口');
    final read = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '阅读'),
    );
    expect(read.style?.foregroundColor?.resolve({}), Colors.white);
  });

  /// 分段胶囊默认落在最左的「热门漫画」，其它区块要先点出来。
  Future<void> selectSegment(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('搜索框、数据源栏、筛选标签在面板里，排行卡在「热门漫画」分段下', (tester) async {
    await _pump(tester);
    expect(find.text('搜索'), findsOneWidget);
    expect(find.text('搜索漫画、韩漫、作者、标签…'), findsOneWidget);
    // 筛选标签与搜索框同一行，不再单独占一行。
    expect(
      tester.getTopLeft(find.text('推荐')).dy,
      greaterThanOrEqualTo(tester.getTopLeft(find.text('搜索')).dy - 8),
    );
    expect(find.text('推荐'), findsOneWidget);
    expect(find.text('分类'), findsOneWidget);
    // 数据源并进面板第三行：紧跟搜索行之下，且「数据源」仍在首屏。
    final source = tester.getTopLeft(find.text('数据源')).dy;
    expect(source, greaterThan(tester.getTopLeft(find.text('搜索')).dy));
    expect(source, lessThan(900), reason: '数据源行紧跟面板前两行');
    // 横向 ListView 会把子项拉满容器高；胶囊必须仍是 36 高的药丸，不是被拉成圆。
    expect(
      tester
          .getSize(
            find
                .ancestor(of: find.text('推荐'), matching: find.byType(InkWell))
                .first,
          )
          .height,
      36,
    );
    expect(find.text('1'), findsOneWidget, reason: '排行角标');
    expect(find.text('排行一'), findsOneWidget, reason: '默认铺最左的热门漫画');
    expect(find.text('读到第 3 页'), findsNothing, reason: '同一时间只铺当前区块');
    await selectSegment(tester, '我的书库');
    expect(find.text('排行一'), findsNothing);
    expect(find.text('读到第 3 页'), findsOneWidget);
  });

  testWidgets('分段胶囊：选中项深底带图标，未选中项只有彩色圆点，三项等宽、顺序热门/书库/历史', (tester) async {
    await _pump(tester);
    final library = tester.getRect(find.text('我的书库'));
    final history = tester.getRect(find.text('阅读历史'));
    final feed = tester.getRect(find.text('热门漫画'));
    expect(library.top, history.top);
    expect(history.top, feed.top);
    expect(library.width, history.width);
    expect(history.width, feed.width);
    expect(feed.left, lessThan(library.left));
    expect(library.left, lessThan(history.left));
    // 默认选最左的热门：该项里有图标，另两项各有一个 8px 圆点。
    Finder seg(IconData icon) => find.byWidgetPredicate(
      (w) => w is Icon && w.icon == icon && w.size == 16,
    );
    expect(seg(Symbols.local_fire_department_rounded), findsOneWidget);
    expect(seg(Symbols.bookmarks_rounded), findsNothing);
    // 未选中项有一颗 8px 彩色圆点（数据源条上也有 8px 绿点，排除掉）。
    final dots = tester
        .widgetList<Container>(find.byType(Container))
        .where(
          (c) =>
              c.decoration is BoxDecoration &&
              (c.decoration! as BoxDecoration).shape == BoxShape.circle &&
              c.constraints?.maxWidth == 8 &&
              (c.decoration! as BoxDecoration).color != const Color(0xFF7BD88F),
        )
        .map((c) => (c.decoration! as BoxDecoration).color)
        .toSet();
    expect(
      dots,
      containsAll(const [Color(0xFF8E7CF3), Color(0xFFF5A524)]),
      reason: '未选中的两项分别是紫色与橙色圆点',
    );
    await selectSegment(tester, '阅读历史');
    expect(seg(Symbols.history_rounded), findsOneWidget);
    expect(seg(Symbols.local_fire_department_rounded), findsNothing);
    // 分段标签不再带原来的粉色圆点标题。
    expect(find.text('我的书库'), findsOneWidget);
  });

  testWidgets('分区顺序：Hero → 面板 → 分段胶囊 → 当前区块，胶囊与卡片不贴', (tester) async {
    await _pump(tester);
    final source = tester.getBottomLeft(find.text('数据源')).dy;
    final segmented = tester.getTopLeft(find.text('热门漫画')).dy;
    final card = tester.getTopLeft(find.text('排行一')).dy;
    expect(source, lessThan(segmented));
    expect(card - segmented, greaterThan(40), reason: '胶囊行与卡片之间留出间距');
  });

  testWidgets('Hero 背景用封面内嵌的原图，不用 300×400 的缩略图', (tester) async {
    await _pump(tester);
    final backdrop = tester.widget<HeroBannerBackdrop>(
      find.byType(HeroBannerBackdrop).first,
    );
    expect(
      backdrop.imageUrl,
      'https://storage1.picacomic.com/static/cf7c8f4d-263f-47a1-a850-b80d02630e7e.jpg',
      reason: '缩略图铺满 Hero 要放大 6 倍以上，整张图是糊的',
    );
  });

  testWidgets('Hero 与主页同一规格：高度、背景多溢出 170、文案贴底、标题同字号', (tester) async {
    const size = Size(1600, 1300);
    await _pump(tester, height: size.height);
    final heroHeight = cinemaHeroHeight(size);
    final backdrop = tester.getRect(find.byType(HeroBannerBackdrop).first);
    expect(
      backdrop.height,
      heroHeight + cinemaHeroBackdropOverflow,
      reason: '背景和主页一样多铺 170，按钮下方是渐隐而不是硬切的图边',
    );
    final title = tester.widget<Text>(find.text('强人所难'));
    expect(
      title.style?.fontSize,
      cinemaHeroTitleSize(size),
      reason: '标题字号走主页同一个公式',
    );
    // 文案贴 Hero 底边：按钮的下沿落在 Hero 本体内，面板从它下面开始。
    final read = tester.getRect(find.text('阅读').first);
    expect(read.bottom, lessThanOrEqualTo(heroHeight));
    expect(heroHeight - read.bottom, lessThan(40), reason: '按钮贴底');
    final panel = tester.getRect(find.byType(TextField).first);
    expect(panel.top, greaterThan(heroHeight), reason: '面板在 Hero 本体之下');
    // 面板压在溢出的背景上：溢出段里点搜索框，命中的是面板而不是背景图。
    final search = find.byType(TextField).first;
    final hit = tester.hitTestOnBinding(
      tester.getCenter(search) + const Offset(0, 0),
    );
    expect(
      hit.path.any(
        (entry) => entry.target is RenderEditable,
      ),
      isTrue,
      reason: '搜索框能收到点击，没有被溢出的背景盖住',
    );
  });

  testWidgets('书库卡带「读到第 X 页」；阅读历史分段带章节、页码与继续阅读', (tester) async {
    await _pump(tester);
    await selectSegment(tester, '我的书库');
    expect(find.text('读到第 3 页'), findsOneWidget, reason: '进度存的是 0 起页码 2');
    expect(find.text('1 本'), findsOneWidget);
    await selectSegment(tester, '阅读历史');
    // 历史卡的说明条把章节 / 页码 / 时间压在封面底部两行里。
    expect(find.textContaining('第 3 话'), findsOneWidget);
    expect(find.textContaining('第 5 / 24 页'), findsOneWidget);
    expect(find.byIcon(Symbols.play_arrow_rounded), findsWidgets);
  });

  testWidgets('当前源抓不到时把源的原因原文显示在列表区，不换成别的源', (tester) async {
    await _pump(
      tester,
      overrides: [
        readingFeedProvider.overrideWith(
          (ref, args) async =>
              throw const ComicSourceException('当前源「Picacg」登录失效 · 请重新登录'),
        ),
      ],
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('当前源「Picacg」登录失效'), findsOneWidget);
    expect(find.textContaining('Bad state'), findsNothing);
  });

  testWidgets('排序下拉切换后胶囊文字跟着变', (tester) async {
    await _pump(tester);
    await tester.tap(find.text('最多关注'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(CheckedPopupMenuItem<MangaDexSort>, '最近更新'),
    );
    await tester.pumpAndSettle();
    expect(find.text('最近更新'), findsOneWidget);
  });

  testWidgets('只有旧进度没有历史时，用书库里有进度的书拼一条「继续阅读」', (tester) async {
    await _pump(
      tester,
      overrides: [
        readingStoreProvider.overrideWith(
          (ref) async => const ComicReaderState(progress: {'lib': 2}),
        ),
      ],
    );
    await selectSegment(tester, '阅读历史');
    expect(
      find.textContaining('第 3 页'),
      findsOneWidget,
      reason: '回退记录没有总页数与时间',
    );
    expect(find.byIcon(Symbols.play_arrow_rounded), findsWidgets);
    expect(
      find.textContaining('1970'),
      findsNothing,
      reason: '回退记录没有阅读时间，不显示日期',
    );
  });

  testWidgets('推荐超过 30 本时只排前 30 并给出「查看全部」', (tester) async {
    final many = List.generate(
      35,
      (index) => ComicCard(id: 'm$index', title: '批量$index', coverUrl: ''),
    );
    await _pump(
      tester,
      overrides: [
        readingFeedProvider.overrideWith(
          (ref, args) async =>
              ComicSearchResult(items: many, page: 1, totalPages: 1),
        ),
      ],
    );
    await selectSegment(tester, '热门漫画');
    expect(find.text('共 35 本 · 显示前 30 本'), findsOneWidget);
    expect(find.text('查看全部'), findsOneWidget);
    // 批量29 是第 30 本、批量30 是第 31 本：后者不该被布局出来。
    await _scrollTo(tester, find.text('批量29'));
    expect(find.text('批量29'), findsOneWidget);
    expect(find.text('批量30'), findsNothing);
  });

  testWidgets('「查看全部」进高级浏览', (tester) async {
    final many = List.generate(
      35,
      (index) => ComicCard(id: 'm$index', title: '批量$index', coverUrl: ''),
    );
    await _pump(
      tester,
      overrides: [
        readingFeedProvider.overrideWith(
          (ref, args) async =>
              ComicSearchResult(items: many, page: 1, totalPages: 1),
        ),
      ],
    );
    await selectSegment(tester, '热门漫画');
    // 直接触发按钮：横幅滚出视口后「高级浏览」只剩替身页上那一处，便于断言落到了哪。
    tester
        .widget<TextButton>(find.widgetWithText(TextButton, '查看全部'))
        .onPressed!();
    await tester.pumpAndSettle();
    expect(find.text('高级浏览'), findsOneWidget);
  });

  testWidgets('没选源时点「继续阅读」把源的原因说出来，不吞成一句加载失败', (tester) async {
    // 详情不带分页图，「继续阅读」要按章节 id 取图；仓库替身模拟「没有当前源」。
    await _pump(
      tester,
      height: 1500,
      overrides: [
        comicRepositoryProvider.overrideWithValue(_NoSourceRepository()),
      ],
    );
    await selectSegment(tester, '阅读历史');
    await tester.tap(find.text('云云 decimal'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.textContaining('还没有选择漫画源'), findsOneWidget);
    expect(find.textContaining('加载章节失败'), findsNothing);
  });

  testWidgets('书库卡点击进详情页（不直接进阅读器）', (tester) async {
    await _pump(tester);
    await selectSegment(tester, '我的书库');
    await _scrollTo(tester, find.text('读到第 3 页'));
    await tester.tap(find.text('读到第 3 页'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('详情 lib'), findsOneWidget);
  });

  testWidgets('阅读历史「清空」先弹确认，取消不动数据', (tester) async {
    await _pump(tester);
    await selectSegment(tester, '阅读历史');
    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    expect(find.text('清空阅读历史'), findsOneWidget, reason: '先确认再清');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('清空阅读历史'), findsNothing);
    expect(find.byIcon(Symbols.play_arrow_rounded), findsWidgets);
  });

  testWidgets('入口在数据源行右侧，数据源条与搜索行等宽', (tester) async {
    await _pump(tester);
    final source = tester.getRect(find.text('数据源'));
    final search = tester.getRect(find.text('搜索漫画、韩漫、作者、标签…'));
    final sort = tester.getRect(find.text('最多关注'));
    // 「数据源」文字在内边距 12 之内，条本身与搜索行等宽：左沿差不超过内边距。
    expect((source.left - search.left).abs(), lessThanOrEqualTo(16));
    expect(sort.top, greaterThan(search.bottom), reason: '入口已挪到第三行');
    expect(sort.left, greaterThan(source.right));
  });

  testWidgets('排行卡点开进详情', (tester) async {
    await _pump(tester);
    await selectSegment(tester, '热门漫画');
    await _scrollTo(tester, find.text('排行一'));
    await tester.tap(find.text('排行一'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('详情 r1'), findsOneWidget);
  });

  testWidgets('卡片规格：三个区块的卡片宽高完全一致（同一网格同一骨架）', (tester) async {
    await _pump(tester, height: 1700);
    Finder cards() => find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == '_ComicGridCard',
    );
    Rect firstCard() => tester.getRect(cards().first);

    final feedRect = firstCard();
    await selectSegment(tester, '我的书库');
    final libraryRect = firstCard();
    await selectSegment(tester, '阅读历史');
    final historyRect = firstCard();

    for (final (name, rect) in [('书库', libraryRect), ('历史', historyRect)]) {
      expect(rect.width, closeTo(feedRect.width, .5), reason: '$name卡宽度与热门卡一致');
      expect(
        rect.height,
        closeTo(feedRect.height, .5),
        reason: '$name卡高度与热门卡一致',
      );
      expect(rect.top, closeTo(feedRect.top, .5), reason: '$name卡起始行与热门卡一致');
      expect(rect.left, closeTo(feedRect.left, .5), reason: '$name卡列位置与热门卡一致');
    }
    // 同一行首张卡即为比较基准，三块都按同一网格换行。
  });

  testWidgets('两处间距：分段胶囊→卡片 20，数据源→入口 12、入口之间 12', (tester) async {
    await _pump(tester, height: 1700);
    // 分段胶囊底 = _SegmentItem 的 40 高方框底 + 容器 4 的内边距。
    final pillBottom =
        tester
            .getRect(
              find
                  .byWidgetPredicate(
                    (w) => w.runtimeType.toString() == '_SegmentItem',
                  )
                  .first,
            )
            .bottom +
        4;
    final cardTop = tester
        .getRect(
          find
              .byWidgetPredicate(
                (w) => w.runtimeType.toString() == '_ComicGridCard',
              )
              .first,
        )
        .top;
    // 胶囊容器底 → 第一张卡顶 = 16（胶囊自身 padding 4 已在 pillBottom 里算掉）。
    expect(cardTop - pillBottom, closeTo(16, .5), reason: '分段胶囊与卡片区的间距');

    Rect pillRect(String label) => tester.getRect(
      find.ancestor(of: find.text(label), matching: find.byType(InkWell)).first,
    );
    final sourceRight = tester.getRect(find.byType(ReadingSourceBar)).right;
    final sort = pillRect('最多关注');
    final browse = pillRect('高级浏览');
    expect(sort.left - sourceRight, closeTo(12, .5), reason: '数据源条与第一颗入口');
    expect(browse.left - sort.right, closeTo(12, .5), reason: '入口之间');
  });

  testWidgets('切换有动效：选中药丸平滑滑过去，内容按方向滑入、旧内容反向淡出', (tester) async {
    await _pump(tester, height: 1700);
    Finder indicator() => find
        .descendant(
          of: find.byType(AnimatedAlign).first,
          matching: find.byType(Container),
        )
        .first;
    // 这一段内容的外层平移：从 AnimatedSwitcher 往下先序遍历遇到的第一个 Transform。
    // 包着这本书标题的过渡层，取最近的一层：MaterialApp 自己还套了几层
    // 恒为 1 的 FadeTransition，取最外层拿到的是它们。
    Finder hostOf(String text) => find
        .ancestor(
          of: find.text(text),
          matching: find.byType(FadeTransition),
        )
        .first;
    double slideOf(String text) => tester
        .widget<Transform>(
          find
              .descendant(
                of: hostOf(text),
                matching: find.byType(Transform),
              )
              .first,
        )
        .transform
        .getTranslation()
        .x;
    double opacityOf(String text) =>
        tester.widget<FadeTransition>(hostOf(text)).opacity.value;
    final start = tester.getCenter(indicator());
    await tester.tap(find.text('我的书库'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final mid = tester.getCenter(indicator());
    final enterX = slideOf('书库里的长长书名会被截断');
    final exitX = slideOf('排行一');
    await tester.pump(const Duration(milliseconds: 400));
    final end = tester.getCenter(indicator());
    expect(end.dx, greaterThan(start.dx), reason: '药丸向右滑到第二项');
    expect(
      mid.dx,
      allOf(greaterThan(start.dx), lessThan(end.dx)),
      reason: '中途停在两项之间，说明是滑动而不是瞬跳',
    );
    expect(enterX, greaterThan(0), reason: '往右切：新内容从右侧滑进来');
    expect(exitX, lessThan(0), reason: '旧内容往左侧滑出去');
    expect(opacityOf('书库里的长长书名会被截断'), 1, reason: '新内容完全显现');
    expect(
      slideOf('书库里的长长书名会被截断'),
      0,
      reason: '动画落定后内容停在原位',
    );
    expect(find.text('排行一'), findsNothing, reason: '旧内容已移除');
    // 反方向切回：新内容从左边进来。
    await tester.tap(find.text('热门漫画'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(slideOf('排行一'), lessThan(0), reason: '往左切：新内容从左侧滑进来');
    expect(slideOf('书库里的长长书名会被截断'), greaterThan(0));
    expect(opacityOf('排行一'), allOf(greaterThan(0), lessThan(1)), reason: '新内容正在淡入');
  });

  testWidgets('分段胶囊配色：选中药丸与容器、选中文字与药丸的对比度都达标（明暗两套）', (tester) async {
    for (final brightness in [Brightness.dark, Brightness.light]) {
      await _pump(tester, brightness: brightness);
      final pillFill = tester
          .widget<Container>(
            find
                .descendant(
                  of: find.byType(AnimatedAlign).first,
                  matching: find.byType(Container),
                )
                .first,
          )
          .decoration! as BoxDecoration;
      final trackFill = tester
          .widget<Container>(
            find
                .ancestor(
                  of: find.byType(AnimatedAlign).first,
                  matching: find.byType(Container),
                )
                .first,
          )
          .decoration! as BoxDecoration;
      final labelStyle = tester
          .widget<AnimatedDefaultTextStyle>(
            find
                .ancestor(
                  of: find.text('热门漫画').first,
                  matching: find.byType(AnimatedDefaultTextStyle),
                )
                .first,
          )
          .style;
      final icon = tester.widget<Icon>(
        find.byWidgetPredicate(
          (w) => w is Icon && w.icon == Symbols.local_fire_department_rounded,
        ),
      );
      expect(
        contrastRatio(pillFill.color!, trackFill.color!),
        greaterThanOrEqualTo(accessibleUiMinContrast),
        reason: '$brightness 选中块要在容器上看得出轮廓',
      );
      expect(
        contrastRatio(labelStyle.color!, pillFill.color!),
        greaterThanOrEqualTo(accessibleTextMinContrast),
        reason: '$brightness 选中文字要读得清',
      );
      expect(icon.color, labelStyle.color, reason: '图标与文字同色');
      expect(
        contrastRatio(icon.color!, pillFill.color!),
        greaterThanOrEqualTo(accessibleTextMinContrast),
      );
      expect(
        pillFill.color,
        brightness == Brightness.dark
            ? const Color(0xFFECECF1)
            : const Color(0xFF1B1B1F),
        reason: '与同页筛选标签同一套反转：底取正文色',
      );
    }
  });

  testWidgets('入口位置：宽窗口在数据源条右侧同行，窄窗口折到数据源条下方', (tester) async {
    // 980 及以上走宽屏分支：数据源条占满左侧，入口靠右。
    await _pump(tester, width: 1000);
    final source = tester.getRect(find.byType(ReadingSourceBar));
    final sort = tester.getRect(find.text('最多关注'));
    expect(sort.left, greaterThan(source.right), reason: '入口在数据源条右侧');
    expect(sort.center.dy, closeTo(source.center.dy, 2), reason: '与数据源条同行');
    // 最右一颗入口贴到面板内边距：右缘 = 窗口宽 - 页边距 - 面板 16 内边距 - 1 描边。
    expect(
      tester
          .getRect(
            find
                .ancestor(of: find.text('高级浏览'), matching: find.byType(InkWell))
                .first,
          )
          .right,
      closeTo(1000 - AppResponsive.pageGutterFor(1000) - 16 - 1, 1),
      reason: '入口贴齐面板右内缘，数据源行与搜索行等宽',
    );
    // 980 以下：搜索、分类、数据源、入口依次竖排，各占整行。
    await _pump(tester, width: 900);
    final narrowSource = tester.getRect(find.byType(ReadingSourceBar));
    final narrowSort = tester.getRect(find.text('最多关注'));
    expect(
      narrowSort.top,
      greaterThanOrEqualTo(narrowSource.bottom),
      reason: '窄于 980 时入口不与数据源条同行',
    );
    expect(
      narrowSource.right,
      closeTo(900 - AppResponsive.pageGutterFor(900) - 16 - 1, 1),
      reason: '窄屏下数据源条占满整行，右缘仍贴面板内缘',
    );
  });
}
