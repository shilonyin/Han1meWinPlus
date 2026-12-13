import 'dart:async';

import 'package:flutter/material.dart';
import '../../../l10n/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../core/scroll_tuning.dart';
import '../../data/local/comic_store.dart';
import '../../data/comic_repository.dart';
import '../../data/remote/mangadex_api.dart';
import '../../domain/models/comic.dart';
import '../../core/decode_size.dart';
import '../../core/reading_grid_metrics.dart';
import 'comic_card_favorite.dart';
import '../comics/comic_pages.dart';
import '../comics/comic_source_manager.dart';
import '../shared/app_error.dart';
import '../shared/app_image_cache.dart';
import '../shared/hero_banner_backdrop.dart';
import '../shared/hero_theme.dart';
import '../shared/press_scale.dart';
import '../shared/scroll_actions.dart';
import 'reading_source_picker.dart';
import '../comics/venerax_source_loader.dart';

/// 「阅读」页：主推 Hero / 搜索与常用分类 / 数据源 / 筛选标签 /
/// 排行网格 / 我的书库 / 阅读历史。
///
/// Hero 下方一块面板收着搜索行与数据源行，列表卡片带排名与收藏心形。
/// 列表走 [readingFeedProvider]（MangaDex 分类与排序）或当前源的 explore 分区，
/// Hero 沿用 [comicHomeProvider] 的首页榜单。MangaDex 不含轻小说，该分区明确说明，
/// 不拿别的分类冒充——假分类比没有分类更糟。
/// 书库与阅读进度复用项目已有的 comic_library.json / comic_reader.json。

/// 分类标签中文化：copy_manga 的主题里 TL/AA/FATE/C 展等是英文/缩写，
/// 首屏与弹层统一用中文名；没有映射的保留源脚本原文。
const _categoryZh = <String, String>{
  'TL': '女性向',
  'AA': 'AA 同人',
  'FATE': 'Fate 同人',
  'Fate': 'Fate 同人',
  'LoveLive': 'LoveLive 同人',
  'Love Live': 'LoveLive 同人',
  'C95': 'C95 同人展',
  'C96': 'C96 同人展',
  'C97': 'C97 同人展',
  'C98': 'C98 同人展',
  'C99': 'C99 同人展',
  'C100': 'C100 同人展',
  'C101': 'C101 同人展',
  // 其它源（jm / ehentai / hitomi 等）的分类项同样是英文，一并收进来。
  'BL': '耽美',
  'Yaoi': '耽美',
  'GL': '百合',
  'ゆり': '百合',
  'NTR': 'NTR',
  'netorare': 'NTR',
  'ABO': 'ABO 设定',
  'CG': 'CG 图集',
  '3D': '3D',
  'SM': 'SM',
  'Cosplay': 'Cosplay',
  'footjob': '足控',
  'ryona': '猎奇',
  'LGBTQ+': 'LGBTQ+',
  'WEBTOON': '条漫',
  'One-shots': '短篇',
  'oneshots': '短篇',
  'Completed': '已完结',
  'completed': '已完结',
  'Serializing': '连载中',
  'serializing': '连载中',
  'Latest Updates': '最新更新',
  'updates': '最新更新',
  'Chinese': '中文',
  'English': '英文',
  'Japanese': '日文',
  'category': '分类',
};

/// 分类标签按语言显示。
///
/// 中文界面用 [_categoryZh] 把源数据的英文缩写翻成中文（`TL` → 女性向）。
/// 英文界面直接显示源原文 —— `TL`、`AA`、`FATE` 本来就是英文，
/// 再翻成中文反而让英文用户看不懂。
String categoryLabel(String name, String languageCode) =>
    languageCode == 'en' ? name : (_categoryZh[name] ?? name);

/// explore 分区标题汉化：先去掉源名前缀（Picacg / MangaDex 等），
/// 再映射 Random/Latest/H24/D7/D30 等英文档位；未命中保留原文。
String sectionLabel(String title, String languageCode) {
  final cleaned = title
      .replaceFirst(
        RegExp(
          r'^(Picacg|MangaDex|Comick|Hitomi|JComic|Jm|JM)\s*',
          caseSensitive: false,
        ),
        '',
      )
      .trim();
  const sections = <String, String>{
    'Random': '随机推荐',
    'Latest': '最新上架',
    'Latest Updates': '最新更新',
    'H24': '24 小时热门',
    'D7': '7 天热门',
    'D30': '30 天热门',
    'Popular': '热门',
    'Popular New Titles': '热门新作',
    'New Titles': '新上架',
    'Recently Added': '最近添加',
  };
  // 英文界面：去掉源名前缀后直接显示（Random / Latest / H24 本来就是英文）。
  if (languageCode == 'en') return cleaned.isEmpty ? title : cleaned;
  final mapped = sections[cleaned];
  if (mapped != null) return mapped;
  return cleaned.isEmpty ? title : categoryLabel(cleaned, languageCode);
}

/// 首屏常用分类：从当前源真实分类里按名匹配，源没有就不显示。
const _quickCategoryNames = [
  '愛情',
  '歡樂向',
  '冒險',
  '奇幻',
  '百合',
  '校园',
  '科幻',
  '搞笑',
  '热血',
  '异世界',
];

/// 当前源的 explore 分区与 category 分类：都随换源 tick 重取。
final readingSectionsProvider =
    FutureProvider.autoDispose<List<VeneraExploreSection>>((ref) {
      ref.watch(readingSourceTickProvider);
      return ref.watch(comicRepositoryProvider).sourceExploreSections();
    });

final readingCategoriesProvider =
    FutureProvider.autoDispose<List<VeneraCategoryItem>>((ref) {
      ref.watch(readingSourceTickProvider);
      return ref.watch(comicRepositoryProvider).sourceCategories();
    });

/// 分区 / 分类请求：label 用于列表标题，section 与 category 二选一。
class ReadingFeedRequest {
  const ReadingFeedRequest({required this.label, this.section, this.category});

  final String label;
  final int? section;
  final VeneraCategoryItem? category;

  @override
  bool operator ==(Object other) =>
      other is ReadingFeedRequest &&
      other.label == label &&
      other.section == section &&
      other.category?.name == category?.name &&
      other.category?.param == category?.param;

  @override
  int get hashCode =>
      Object.hash(label, section, category?.name, category?.param);

  /// 缓存键：与 [hashCode] 用同一组字段，保证同一个请求落到同一条缓存。
  String get cacheKey =>
      'custom:${section ?? ''}:${category?.name ?? ''}:${category?.param ?? ''}';
}

final readingCustomFeedProvider = FutureProvider.autoDispose
    .family<ComicSearchResult, ReadingFeedRequest>((ref, request) {
      ref.watch(readingSourceTickProvider);
      final repo = ref.watch(comicRepositoryProvider);
      final cache = ref.watch(comicFeedCacheProvider);
      return feedWithCache(
        () => cache.read(request.cacheKey),
        (result) => cache.write(request.cacheKey, result),
        () {
          final category = request.category;
          if (category != null) return repo.categoryFeed(category);
          return repo.sectionFeed(request.section ?? 0);
        },
        onRefresh: (fresh) => ref.state = AsyncData(fresh),
        onRefreshError: (error) => ref.state = AsyncError(error, StackTrace.current),
      );
    });

/// 阅读主页与其他页面共用同一套明暗底色，Hero 渐隐末端也不会产生灰边。
Color readingPageBackgroundOf(BuildContext context) => heroScrimOf(context);

/// 排序档位的界面名：对应 yumezone 的 Most Followed / Top Rated / Recently Updated。
///
/// 这两个名字本身就是源的原文，英文界面直接用它们，中文界面才翻。
String _sortLabel(MangaDexSort sort, String languageCode) => switch (sort) {
  MangaDexSort.popular =>
    languageCode == 'en' ? 'Most followed' : '最多关注',
  MangaDexSort.rating => languageCode == 'en' ? 'Top rated' : '最高评分',
  MangaDexSort.latest =>
    languageCode == 'en' ? 'Recently updated' : '最近更新',
};

/// 推荐视图在首页最多排这么多本：当前源一页能回 100+ 本，全铺开会把
/// 「我的书库」「阅读历史」推到十几屏之外；其余走「高级浏览」。
const _homeGridLimit = 30;

/// 阅读历史的相对时间：刚刚 / N 分钟前 / N 小时前 / 昨天 / N 天前 / 日期。
///
/// 独立成纯函数是为了能直接测边界（跨天、跨年），不用 pumping 整页。
String readingHistoryWhen(int at, AppLocalizations l10n, {DateTime? now}) {
  final current = now ?? DateTime.now();
  final time = DateTime.fromMillisecondsSinceEpoch(at);
  final diff = current.difference(time);
  if (diff.inMinutes < 1) return l10n.timeJustNow;
  if (diff.inMinutes < 60) return l10n.timeMinutesAgo(diff.inMinutes);
  final sameDay =
      time.year == current.year &&
      time.month == current.month &&
      time.day == current.day;
  if (diff.inHours < 24 && sameDay) return l10n.timeHoursAgo(diff.inHours);
  final yesterday = current.subtract(const Duration(days: 1));
  if (time.year == yesterday.year &&
      time.month == yesterday.month &&
      time.day == yesterday.day) {
    return l10n.timeYesterday;
  }
  if (diff.inDays < 7) return l10n.timeDaysAgo(diff.inDays);
  // 更早的时间用日期本身。中文是「10月1日」「2025年10月1日」，
  // 英文用数字「10/1」「2025/10/1」—— 不引 intl 的日期数据：
  // 它要额外初始化 locale 符号表，纯函数和测试环境里拿不到，会静默退回同一个格式。
  final zh = l10n.localeName.startsWith('zh');
  if (time.year == current.year) {
    return zh ? '${time.month}月${time.day}日' : '${time.month}/${time.day}';
  }
  return zh
      ? '${time.year}年${time.month}月${time.day}日'
      : '${time.year}/${time.month}/${time.day}';
}

/// 「第 5 / 24 页」这种进度说明。
///
/// 中文保留「第 … / … 页」的原格式；英文是「Page 5 of 24」。
/// 语序和介词都不通，所以按语言各写一条，不拆成两个键去拼。
String _pageOf(BuildContext context, int page, int total) {
  final l10n = AppLocalizations.of(context)!;
  return l10n.localeName.startsWith('zh')
      ? '第 $page / $total 页'
      : 'Page $page of $total';
}

class ReadingPage extends ConsumerStatefulWidget {
  const ReadingPage({super.key});

  @override
  ConsumerState<ReadingPage> createState() => _ReadingPageState();
}

class _ReadingPageState extends ConsumerState<ReadingPage> {
  final _searchController = TextEditingController();
  final _category = MangaDexCategory.all;
  var _sort = MangaDexSort.popular;
  var _query = '';
  Timer? _debounce;
  // null = 推荐（原 explore 合并）；非空 = 某个分区或分类。
  ReadingFeedRequest? _custom;
  // 默认落在最左的「热门漫画」，与分段顺序一致。
  var _section = _ReadingSection.feed;

  /// 上一次停留的分区：内容区进出的方向由它和 [_section] 的先后决定。
  var _sectionFrom = _ReadingSection.feed;

  void _selectSection(_ReadingSection next) {
    if (next == _section) return;
    setState(() {
      _sectionFrom = _section;
      _section = next;
    });
  }

  /// 切换分区时内容区的进出位移。用固定像素而不是高度比例：书库只有一两本时
  /// 内容区不到 400 高，按比例算只挪 6px，等于没动。
  static const _sectionSlide = 28.0;

  /// Hero 右侧海报区占宽一半：左边全是文案（限宽 672，约三成半），右边是封面。
  static const _heroPosterFraction = 0.5;

  /// 面板里第一行（筛选标签与入口）到第二行（数据源条与搜索框）的垂直间距。
  ///
  /// 5 是点名的值，行内横向间距仍是 [_panelGap]。窄窗口下第一行的入口折到
  /// 标签组下面之后，「第一行」到「第二行」之间用的也是它，第二行内部折行同理。
  static const _panelRowGap = 5.0;

  ({MangaDexCategory category, MangaDexSort sort, String query, int page})
  get _feedArgs => (category: _category, sort: _sort, query: _query, page: 1);

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_syncClearButton);
  }

  /// 整页滚动控制器：右下角「回到顶部」要它，刷新按钮也挂在同一个浮层上。
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    _debounce?.cancel();
    _searchController.removeListener(_syncClearButton);
    _searchController.dispose();
    super.dispose();
  }

  /// 输入框末尾的清除键只在有字时出现：监听控制器而不是 TextField 的 onChanged，
  /// 程序清空（clear()）时它也要跟着消失。
  void _syncClearButton() => setState(() {});

  // 全库搜索走服务端，输入停 400ms 才发请求，避免每个字符都打一次接口。
  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (mounted) setState(() => _query = value.trim());
    });
  }

  /// 「搜索」按钮与回车立即提交，不再等防抖。
  void _submitSearch() {
    _debounce?.cancel();
    setState(() => _query = _searchController.text.trim());
  }

  void _clearSearch() {
    _debounce?.cancel();
    _searchController.clear();
    setState(() => _query = '');
  }

  /// 阅读器不是 Consumer，写盘后没有通知；从阅读页跳出去再回来时在这里重读。
  void _refreshReadingStore() {
    if (!mounted) return;
    ref.invalidate(readingStoreProvider);
  }

  Future<void> _openDetail(String id) async {
    await context.push('/comics/$id');
    _refreshReadingStore();
  }

  /// 继续阅读：按历史记下的章节取分页图后进阅读器，页码由阅读器按章节进度恢复。
  ///
  /// 详情接口不带分页图时先按章节 id 取图，否则阅读器拿到空 imageUrls 直接显示加载失败。
  Future<void> _continueReading({required String id, String? chapterId}) async {
    final messenger = ScaffoldMessenger.of(context);
    // 文案在第一个 await 之前取好：catch 里再用 context 就是跨异步间隙。
    final l10n = AppLocalizations.of(context)!;
    messenger.showSnackBar(
      SnackBar(content: Text(l10n.comicLoadingChapters), duration: Duration(seconds: 3)),
    );
    try {
      // 继续阅读要进阅读器，必须拿完整的网络数据：快照只有章节列表、没有图。
      var detail = await (await ref.read(comicDetailProvider(id).future)).network;
      if (chapterId != null && detail.currentChapterId != chapterId) {
        detail = detail.copyWith(currentChapterId: chapterId);
      }
      if (detail.imageUrls.isEmpty) {
        final chapter = chapterId == null
            ? detail.chapters.firstOrNull
            : detail.chapters.where((item) => item.id == chapterId).firstOrNull;
        if (chapter != null) {
          final images = await ref
              .read(comicRepositoryProvider)
              .chapterImages(chapter.id);
          detail = detail.copyWith(
            imageUrls: images,
            pageCount: images.length,
            currentChapterId: chapter.id,
          );
        }
      }
      messenger.hideCurrentSnackBar();
      if (!mounted) return;
      if (detail.imageUrls.isEmpty) {
        await _openDetail(id);
        return;
      }
      await openComicReader(context, detail);
      _refreshReadingStore();
    } catch (error) {
      messenger.hideCurrentSnackBar();
      // 没选源、源不支持或源报错时把原因直接说出来，不吞成一句「加载失败」。
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            error is ComicSourceException
                ? error.message
                : l10n.comicChapterFailed,
          ),
        ),
      );
    }
  }

  /// 书库 = 收藏 + 稍后再看，按 id 去重（收藏优先）。
  List<ComicCard> _followedItems(ComicLibraryState? library) {
    final favorites = library?.favorites ?? const <ComicCard>[];
    final later = library?.watchLater ?? const <ComicCard>[];
    return <String, ComicCard>{
      for (final card in [...favorites, ...later]) card.id: card,
    }.values.toList();
  }

  List<VeneraCategoryItem> _quickCategories(List<VeneraCategoryItem> items) {
    final quick = <VeneraCategoryItem>[];
    for (final name in _quickCategoryNames) {
      for (final item in items) {
        if (item.name == name) {
          quick.add(item);
          break;
        }
      }
    }
    return quick;
  }

  /// 当前界面语言的代码（`zh` / `zh` / `en`）。
  ///
  /// 分类映射表要按语言决定「翻成中文」还是「显示源原文」，
  /// 所以这里直接取 locale，不经过 AppLocalizations。
  String _lang(BuildContext context) =>
      Localizations.localeOf(context).languageCode;

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(readingSourceTickProvider, (_, __) {
      // 换源后分区/分类上下文失效，回到推荐视图。
      if (mounted) setState(() => _custom = null);
    });
    final home = ref.watch(comicHomeProvider);
    final feed = _custom == null
        ? ref.watch(readingFeedProvider(_feedArgs))
        : ref.watch(readingCustomFeedProvider(_custom!));
    final library = ref.watch(comicLibraryProvider);
    final progress =
        ref.watch(readingProgressProvider).valueOrNull ?? const <String, int>{};
    final savedHistory =
        ref.watch(readingHistoryProvider).valueOrNull ??
        const <ComicHistoryEntry>[];
    // 历史快照是后来才加的：只有旧进度的用户，用书库里有进度的书拼一份，
    // 「继续阅读」不至于要等下次翻页才出现。
    final history = savedHistory.isNotEmpty
        ? savedHistory
        : [
            for (final comic in _followedItems(
              ref.read(comicLibraryProvider).valueOrNull,
            ))
              if (progress[comic.id] case final page?)
                ComicHistoryEntry(
                  id: comic.id,
                  title: comic.title,
                  coverUrl: comic.coverUrl,
                  page: page,
                  pageCount: 0,
                  at: 0,
                ),
          ];
    return Scaffold(
      backgroundColor: readingPageBackgroundOf(context),
      body: _content(context, home, feed, library, progress, history),
    );
  }

  Widget _content(
    BuildContext context,
    AsyncValue<ComicHome> homeFeed,
    AsyncValue<ComicSearchResult> feed,
    AsyncValue<ComicLibraryState> library,
    Map<String, int> progress,
    List<ComicHistoryEntry> history,
  ) {
    final size = MediaQuery.sizeOf(context);
    final width = size.width;
    final gutter = AppResponsive.pageGutterFor(width);
    // 页面骨架不依赖数据：站点被拦时仍能看到品牌区、搜索、Hero 与入口，错误只落在列表区。
    final home = homeFeed.valueOrNull;
    final hero = home == null
        ? null
        : (home.trending.isNotEmpty
              ? home.trending.first
              : (home.latest.isEmpty ? null : home.latest.first));
    final historyById = {for (final item in history) item.id: item};

    // 刷新与回到顶部两个浮层按钮，与主页同一个组件。
    return Stack(
      children: [
        CustomScrollView(
          controller: _scroll,
          dragStartBehavior: ScrollTuning.dragStartBehavior,
          slivers: [
        // 背景图、主推文案和搜索面板放在同一个 Stack 里，和主页一样：
        // 背景垫在最底层并向下多铺 170，文案和面板按先后压在它上面，共享滚动坐标。
        // 不拆成前后两个 sliver：那样溢出的背景在实机上会盖住面板的前两行
        // （widget 测试复现不出来），叠放顺序交给 Stack 才是确定的。
        SliverToBoxAdapter(child: _topStage(context, hero, gutter, width)),
        // 书库与历史是「接着上次读」的入口，必须一屏可见：排在推荐网格之前，
        // 推荐一页上百本，放在它后面等于要把这两个分区藏到十几屏之外。
        // 「我的书库 / 阅读历史 / 热门漫画」收成一条分段胶囊，同一时间只铺当前这一块。
        SliverToBoxAdapter(
          child: _sectionBar(context, gutter, library, history, feed),
        ),
        // 三个区块共用一段内容位：新内容从切换方向滑进来，旧内容往反方向淡出，
        // 像翻页签。只做交叉淡入时两张网格叠在同一位置互相稀释，看上去等于硬切。
        // 每个区块的内容用 shrinkWrap 的 GridView 装（当前区块最多 30 张卡，
        // 一次布局完不影响滚动——外层 CustomScrollView 仍负责整页滚动）。
        SliverToBoxAdapter(
          child: AnimatedSwitcher(
            duration: motionDuration(context, AppMotion.standard),
            switchInCurve: AppMotion.enter,
            switchOutCurve: AppMotion.exit,
            transitionBuilder: (child, animation) {
              // key 是 [_ReadingSection]：不是当前分区的那个 child 是正在退出的旧内容。
              final section = child.key;
              final leaving = section is ValueKey<_ReadingSection>
                  && section.value != _section;
              // 方向由「当前分区相对上一个分区」定，进出双方共用同一把尺：
              // 进入者若拿自己和当前分区比，方向恒为正，往回切时还是从右边进来。
              // 往右切，内容整体往左走：新内容从右边进来，旧内容往左边出去。
              final step = _section.index >= _sectionFrom.index ? 1 : -1;
              final fromX = (leaving ? -step : step) * _sectionSlide;
              final slide = Tween<Offset>(
                begin: Offset(fromX, 0),
                end: Offset.zero,
              ).animate(
                CurvedAnimation(parent: animation, curve: AppMotion.enter),
              );
              return FadeTransition(
                opacity: animation,
                child: ListenableBuilder(
                  listenable: animation,
                  child: child,
                  builder: (context, child) => Transform.translate(
                    offset: slide.value,
                    child: child,
                  ),
                ),
              );
            },
            layoutBuilder: (currentChild, previousChildren) => ClipRect(
              /// 裁剪到可视范围：否则交叉淡入的整块网格都会被当作离屏层参与合成，面积是整张网格高度乘 DPR 平方而不是可视区。
              child: Stack(
                alignment: Alignment.topLeft,
                children: [
                  ...previousChildren,
                  if (currentChild != null) currentChild,
                ],
              ),
            ),
            child: KeyedSubtree(
              key: ValueKey(_section),
              child: switch (_section) {
                _ReadingSection.library => _libraryContent(
                  context,
                  library,
                  progress,
                  historyById,
                  gutter,
                  width,
                ),
                _ReadingSection.history => _historyContent(
                  context,
                  history,
                  gutter,
                  width,
                ),
                _ReadingSection.feed => _feedContent(feed, gutter, width),
              },
            ),
          ),
        ),
          ],
        ),
        // 刷新：榜单与当前区块一起失效，和主页「刷新全部」同一个语义。
        // 定位方式和主页一致：组件自己只带内边距，落在哪由这里的 Positioned 决定。
        Positioned(
          right: 0,
          bottom: 0,
          child: ScrollActions(
            controller: _scroll,
            onRefresh: () async {
              ref.invalidate(comicHomeProvider);
              if (_custom == null) {
                ref.invalidate(readingFeedProvider(_feedArgs));
              } else {
                ref.invalidate(readingCustomFeedProvider(_custom!));
              }
            },
            onError: (error) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(AppLocalizations.of(context)!.comicRefreshFailed('$error'))),
              );
            },
          ),
        ),
      ],
    );
  }

  /// category.parts 的分类弹层：按分组展示源脚本声明的真实分类。
  Future<void> _openCategories(BuildContext context) async {
    final List<VeneraCategoryItem> items =
        ref.read(readingCategoriesProvider).valueOrNull ??
        await ref.read(readingCategoriesProvider.future);
    if (!mounted || !context.mounted) return;
    if (items.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context)!.comicNoCategoryApi)));
      return;
    }
    final parts = <String, List<VeneraCategoryItem>>{};
    for (final item in items) {
      parts.putIfAbsent(item.part, () => []).add(item);
    }
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppDesignTokens.surfaceOf(dialogContext),
        title: Text(AppLocalizations.of(context)!.comicCategories),
        content: SizedBox(
          width: (MediaQuery.sizeOf(context).width * .65).clamp(320.0, 620.0),
          height: (MediaQuery.sizeOf(context).height * .65).clamp(320.0, 480.0),
          child: ListView(
            children: [
              for (final entry in parts.entries) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 10),
                  child: Text(
                    entry.key,
                    style: TextStyle(
                      color: AppDesignTokens.inkOf(dialogContext),
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final item in entry.value)
                      _TaxonomyChip(
                        label: categoryLabel(item.name, _lang(context)),
                        selected: _custom?.category?.name == item.name,
                        onTap: () {
                          setState(() {
                            _custom = ReadingFeedRequest(
                              label:
                                  '${item.part} · ${categoryLabel(item.name, _lang(context))}',
                              category: item,
                            );
                          });
                          Navigator.pop(dialogContext);
                        },
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        actions: [
          PressScale(
            child: TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(AppLocalizations.of(context)!.close),
            ),
          ),
        ],
      ),
    );
  }

  /// 列表标题随分类、排序、搜索词变化；右侧是当前列表的本数。
  /// 分段胶囊行：左侧三段切换（书库 / 历史 / 热门），右侧是当前区块的补充信息
  /// （本数、「查看全部」或「清空」）。三个区块标题不再各自成行。
  Widget _sectionBar(
    BuildContext context,
    double gutter,
    AsyncValue<ComicLibraryState> library,
    List<ComicHistoryEntry> history,
    AsyncValue<ComicSearchResult> feed,
  ) {
    final count = feed.valueOrNull?.items.length;
    final capped = _capped && (count ?? 0) > _homeGridLimit;
    final subtle = TextStyle(
      fontSize: 13,
      color: AppDesignTokens.inkSubtleOf(context),
    );
    final trailing = switch (_section) {
      _ReadingSection.library => Text(
        AppLocalizations.of(context)!.comicCountShort(_followedItems(library.valueOrNull).length),
        style: subtle,
      ),
      _ReadingSection.history =>
        history.isEmpty
            ? null
            : PressScale(
                child: TextButton(
                  onPressed: () => _confirmClearHistory(context),
                  style: TextButton.styleFrom(
                    foregroundColor: AppDesignTokens.inkSubtleOf(context),
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(AppLocalizations.of(context)!.clearAll),
                ),
              ),
      _ReadingSection.feed =>
        count == null
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    capped
                        ? '${AppLocalizations.of(context)!.comicCount(count)} · ${AppLocalizations.of(context)!.comicShowingFirstN(_homeGridLimit)}'
                        : AppLocalizations.of(context)!.comicCount(count),
                    style: subtle,
                  ),
                  if (capped) ...[
                    const SizedBox(width: 6),
                    PressScale(
                      child: TextButton(
                        onPressed: () => _openDetailBrowse(),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        child: Text(AppLocalizations.of(context)!.comicViewAll),
                      ),
                    ),
                  ],
                ],
              ),
    };
    // 与下方卡片区之间留 16：与面板内部间距（12）和区块呼吸（20）同一档，
    // 之前 footer 0 + 网格 top 4 只有 4px，卡片像是贴着胶囊条。
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 20, gutter, 16),
      child: Row(
        children: [
          _SectionSegmented(
            selected: _section,
            onChanged: _selectSection,
          ),
          const SizedBox(width: 16),
          if (trailing != null) trailing,
        ],
      ),
    );
  }

  /// 推荐视图（没有选分区、没有搜索词）才会截断；用户主动选的分类不砍。
  bool get _capped => _custom == null && _query.isEmpty;

  /// 列表区：按分类 / 排序 / 搜索词从 MangaDex 全库取，失败只影响这一块。
  /// 热门漫画：按分类 / 排序 / 搜索词从当前源取，失败只影响这一块。
  Widget _feedContent(
    AsyncValue<ComicSearchResult> feed,
    double gutter,
    double width,
  ) {
    if (_category == MangaDexCategory.novel) {
      return Padding(
        padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 32),
        child: const _NovelNotice(),
      );
    }
    final bottom = EdgeInsets.fromLTRB(gutter, 0, gutter, 40);
    return feed.when(
      // 内边距与数据态一致（`bottom`：上 0、下 40）。
      // 原来写死 `vertical: 48`：转圈落在区块顶边下方 66px 处，数据到达后
      // 第一排卡片顶边在 0，整块内容会往上跳 48px。
      loading: () => Padding(
        padding: bottom,
        child: const Center(child: CircularProgressIndicator()),
      ),
      error: (error, _) => Padding(
        padding: bottom,
        child: SizedBox(
          height: 240,
          child: AppErrorView(
            error: error,
            onRetry: () => _custom == null
                ? ref.invalidate(readingFeedProvider(_feedArgs))
                : ref.invalidate(readingCustomFeedProvider(_custom!)),
          ),
        ),
      ),
      data: (result) {
        if (result.items.isEmpty) {
          return Padding(
            padding: bottom,
            child: Text(
              AppLocalizations.of(context)!.comicNoMatch,
              style: TextStyle(color: heroInkSubtleOf(context)),
            ),
          );
        }
        final items = _capped
            ? result.items.take(_homeGridLimit).toList()
            : result.items;
        return Padding(
          padding: bottom,
          child: _grid(
            width,
            items.length,
            (context, index) => _ComicGridCard(
              comic: items[index],
              rank: index + 1,
              onTap: () => _openDetail(items[index].id),
            ),
          ),
        );
      },
    );
  }

  /// 我的书库：收藏与稍后再看的封面卡，带「读到第 X 页」；点卡片进详情页，
  /// 续读走「阅读历史」里的「继续阅读」。
  ///
  /// 与热门漫画同一个网格、同一个卡片骨架：封面宽度 / 宽高比 / 圆角 / 书名行高与
  /// 字号 / 纵向间距全部共用 [_ReadingGrid] 与 [_ComicGridCard]，切换分区时网格
  /// 列数与换行位置不会变。进度改成封面底部的说明条，不再多占一行高度。
  Widget _libraryContent(
    BuildContext context,
    AsyncValue<ComicLibraryState> library,
    Map<String, int> progress,
    Map<String, ComicHistoryEntry> historyById,
    double gutter,
    double width,
  ) {
    final items = _followedItems(library.valueOrNull);
    if (items.isEmpty) {
      return Padding(
        padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 40),
        child: _EmptyNotice(
          icon: Symbols.bookmarks_rounded,
          text: AppLocalizations.of(context)!.comicLibraryEmpty,
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 40),
      child: _grid(width, items.length, (context, index) {
        final comic = items[index];
        final page = progress[comic.id];
        return _ComicGridCard(
          comic: comic,
          caption: page == null
              ? AppLocalizations.of(context)!.comicNotStarted
              : AppLocalizations.of(context)!.comicReadToPage(page + 1),
          captionIcon: Symbols.menu_book_rounded,
          onTap: () => _openDetail(comic.id),
        );
      }),
    );
  }

  /// 三个区块共用同一个网格：列数 / 卡宽 / 间距都由 [_ReadingGrid] 决定。
  Widget _grid(
    double width,
    int count,
    NullableIndexedWidgetBuilder itemBuilder,
  ) => LayoutBuilder(
    // 列数按网格**实际拿到**的宽度算，不按调用方传的窗口宽：
    // 外层有 gutter 内边距、全屏时内容区又会变宽，用窗口宽算会偏，
    // 而且窗口尺寸变化时 LayoutBuilder 会重新布局、列数自动跟着变。
    builder: (context, constraints) => GridView.builder(
      padding: EdgeInsets.zero,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: _ReadingGrid.delegateFor(constraints.maxWidth),
      itemCount: count,
      itemBuilder: itemBuilder,
    ),
  );

  /// 阅读历史：最近读过的章节与页码，点卡片从上次那一页继续。
  /// 规格与热门漫画完全一致，章节 / 页码 / 时间压在封面底部的说明条里。
  Widget _historyContent(
    BuildContext context,
    List<ComicHistoryEntry> history,
    double gutter,
    double width,
  ) {
    if (history.isEmpty) {
      return Padding(
        padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 40),
        child: _EmptyNotice(
          icon: Symbols.history_rounded,
          text: AppLocalizations.of(context)!.comicHistoryEmpty,
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 40),
      child: _grid(width, history.length, (context, index) {
        final entry = history[index];
        final chapter = entry.chapterTitle.isEmpty
            ? AppLocalizations.of(context)!.comicChapterUnrecorded
            : entry.chapterTitle;
        final pages = entry.pageCount <= 0
            ? AppLocalizations.of(context)!.comicPageN(entry.page + 1)
            : _pageOf(context, entry.page + 1, entry.pageCount);
        return _ComicGridCard(
          comic: ComicCard(
            id: entry.id,
            title: entry.title,
            coverUrl: entry.coverUrl,
          ),
          caption: entry.at == 0
              ? '$chapter\n$pages'
              : '$chapter\n$pages · ${readingHistoryWhen(entry.at, AppLocalizations.of(context)!)}',
          captionIcon: Symbols.play_arrow_rounded,
          onTap: () =>
              _continueReading(id: entry.id, chapterId: entry.chapterId),
        );
      }),
    );
  }

  Future<void> _confirmClearHistory(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppDesignTokens.surfaceOf(dialogContext),
        title: Text(AppLocalizations.of(context)!.comicClearHistory),
        content: Text(AppLocalizations.of(context)!.comicClearHistoryDescription),
        actions: [
          PressScale(
            child: TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(AppLocalizations.of(context)!.cancel),
            ),
          ),
          PressScale(
            child: FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(AppLocalizations.of(context)!.clearAll),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ComicReaderStore().clearHistory();
    _refreshReadingStore();
  }

  /// 顶部舞台：主推图从窗口最上一直铺到 Hero 结束，主顶栏（AppShell 浮层）
  /// 压在这张图上。高度、背景向下多溢出的渐隐段、文案贴底与左边距、标题字号
  /// 全部沿用主页 Hero 的规格（[cinemaHeroHeight] / [cinemaHeroBackdropOverflow] /
  /// bottomLeft + gutter+24 / [cinemaHeroTitleSize]），两个分区的横幅切换时
  /// 轮廓不跳。图上只有主推文案——搜索、分类、数据源与入口都收在
  /// 紧随其后的面板里，面板压在渐隐段上，和主页的卡片一样。
  Widget _topStage(
    BuildContext context,
    ComicCard? hero,
    double gutter,
    double width,
  ) {
    final size = MediaQuery.sizeOf(context);
    final height = cinemaHeroHeight(size);
    final detail = hero == null || hero.id.isEmpty
        ? null
        : ref.watch(comicDetailProvider(hero.id)).valueOrNull?.detail;
    final background = readingPageBackgroundOf(context);
    return Stack(
      children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          // 与主页一样多铺 170：按钮下方到面板顶部之间露出的不是硬切的图边，
          // 而是一段渐隐。背景不接事件。
          height: height + cinemaHeroBackdropOverflow,
          child: IgnorePointer(
            child: HeroBannerBackdrop(
              // 卡片封面是图床压过的 300×400 缩略图，铺满这里会糊；换成内嵌的原图。
              imageUrl: hero == null ? '' : heroCoverUrlOf(hero.coverUrl),
              background: background,
              alignment: Alignment.centerRight,
              fallback: ColoredBox(color: background),
              // 封面是竖版：铺满横框要放大好几倍，收进右半边才清晰。
              // 窄窗口（与主页的 compact 档同一断点）下整块本来就小，沿用全铺。
              posterFraction: size.width <= 820 ? null : _heroPosterFraction,
            ),
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: height,
              child: _heroCopyLayer(context, hero, detail, gutter),
            ),
            _libraryPanel(context, gutter, width),
          ],
        ),
      ],
    );
  }

  /// Hero 文案层：限宽 672、贴底贴左，位置与主页 Hero 的文案完全一致。
  Widget _heroCopyLayer(
    BuildContext context,
    ComicCard? hero,
    ComicDetail? detail,
    double gutter,
  ) {
    return Align(
      alignment: Alignment.bottomLeft,
      child: Padding(
        padding: EdgeInsets.fromLTRB(gutter + 24, 0, gutter + 24, 0),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 672),
          child: hero == null
              ? Padding(
                  padding: const EdgeInsets.only(bottom: 24),
                  child: Text(
                    AppLocalizations.of(context)!.comicNoRecommendations,
                    style: TextStyle(
                      color: heroInkOf(context),
                      fontSize: 20,
                    ),
                  ),
                )
              : _HeroCopy(
                  hero: hero,
                  description: detail?.description,
                  onRead: () => _continueReading(id: hero.id),
                  onDetail: () => _openDetail(hero.id),
                ),
        ),
      ),
    );
  }

  /// 面板：两行收着全部筛选与数据源入口——第一行筛选标签从左起、排序与高级浏览
  /// 靠右；第二行数据源条占满左侧、搜索框组贴右。同一档圆角，入口不单独占行。
  Widget _libraryPanel(BuildContext context, double gutter, double width) {
    final sections =
        ref.watch(readingSectionsProvider).valueOrNull ??
        const <VeneraExploreSection>[];
    final items =
        ref.watch(readingCategoriesProvider).valueOrNull ??
        const <VeneraCategoryItem>[];
    final quick = _quickCategories(items);
    final search = _SearchField(
      controller: _searchController,
      active: _query.isNotEmpty,
      onChanged: _onSearchChanged,
      onSubmit: _submitSearch,
      onClear: _clearSearch,
    );
    final wide = width >= 980;
    // 面板内宽：减去两侧页边距、面板 16 内边距与 1 描边。
    final innerWidth = width - gutter * 2 - 34;
    // 第二行：数据源条占满左侧，搜索框组贴右。搜索框按内宽的四成二给、
    // 最宽 742（原第一行里搜索框的宽度），数据源条拿剩下的——比按内容宽
    // 再把空白留在行尾紧得多；源名或信息项多到放不下时在条内折行，不溢出。
    final searchWidth = (innerWidth * .42).clamp(300.0, 742.0);
    final actions = Wrap(
      spacing: _panelGap,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: _stageActions(context),
    );
    final strip = _filterStrip(context, sections, quick);
    return Padding(
      // Hero 文案贴底，面板上沿留 24 与主页 Hero 下方内容的呼吸一致。
      padding: EdgeInsets.fromLTRB(gutter, 24, gutter, 0),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppDesignTokens.surfaceOf(context),
          borderRadius: AppRadius.all(AppRadius.lg),
          border: Border.all(color: AppDesignTokens.strokeOf(context)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 第一行：筛选标签从最左起，排序与高级浏览靠右。
            if (wide)
              Row(
                children: [
                  Expanded(child: strip),
                  const SizedBox(width: _panelGap),
                  actions,
                ],
              )
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  strip,
                  const SizedBox(height: _panelGap),
                  actions,
                ],
              ),
            const SizedBox(height: _panelRowGap),
            // 第二行：数据源条占满左侧，搜索框组贴右。
            if (wide)
              Row(
                children: [
                  const Expanded(child: ReadingSourceBar(embedded: true)),
                  const SizedBox(width: _panelGap),
                  SizedBox(width: searchWidth, child: search),
                ],
              )
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const ReadingSourceBar(embedded: true),
                  const SizedBox(height: _panelRowGap),
                  search,
                ],
              ),
          ],
        ),
      ),
    );
  }

  /// 面板内所有控件统一用 12 的间距：搜索/分类条、数据源条与三个入口之间都取它。
  static const _panelGap = 12.0;

  /// 只返回入口胶囊，间距由外层 Wrap(spacing: _panelGap) 统一给。
  /// 之前在这里手插 SizedBox，漏掉一处就会变成 0 间距，两颗胶囊贴在一起。
  List<Widget> _stageActions(BuildContext context) {
    return [
      PopupMenuButton<MangaDexSort>(
        tooltip: AppLocalizations.of(context)!.comicSortTitle,
        position: PopupMenuPosition.under,
        onSelected: (value) => setState(() => _sort = value),
        itemBuilder: (context) => [
          for (final sort in MangaDexSort.values)
            CheckedPopupMenuItem<MangaDexSort>(
              value: sort,
              checked: _sort == sort,
              child: Text(_sortLabel(sort, _lang(context))),
            ),
        ],
        child: _StagePill(
          icon: Symbols.swap_vert_rounded,
          label: _sortLabel(_sort, _lang(context)),
          trailing: Icon(
            Symbols.expand_more_rounded,
            size: 16,
            color: AppDesignTokens.inkSubtleOf(context),
          ),
        ),
      ),
      _StagePill(
        icon: Symbols.tune_rounded,
        label: AppLocalizations.of(context)!.comicAdvancedBrowse,
        onTap: () => _openDetailBrowse(),
      ),
    ];
  }

  Future<void> _openDetailBrowse() async {
    await context.push('/comics/browse');
    _refreshReadingStore();
  }

  /// 筛选标签条：推荐 + 当前源 explore 分区 + 常用分类 + 分类入口，一行横滚。
  /// 分区/分类名全部来自源脚本，不再只有「热门漫画」一个假分类。
  Widget _filterStrip(
    BuildContext context,
    List<VeneraExploreSection> sections,
    List<VeneraCategoryItem> quick,
  ) {
    return Container(
      height: 52,
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      decoration: BoxDecoration(
        color: AppDesignTokens.fieldFillOf(context),
        borderRadius: AppRadius.all(AppRadius.md),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          _TaxonomyChip(
            label: AppLocalizations.of(context)!.comicTabRecommend,
            selected: _custom == null,
            onTap: () => setState(() => _custom = null),
          ),
          for (final section in sections)
            _TaxonomyChip(
              label: sectionLabel(section.title, _lang(context)),
              selected: _custom?.section == section.index,
              onTap: () => setState(() {
                _custom = ReadingFeedRequest(
                  label: sectionLabel(section.title, _lang(context)),
                  section: section.index,
                );
              }),
            ),
          for (final item in quick)
            _TaxonomyChip(
              label: categoryLabel(item.name, _lang(context)),
              selected: _custom?.category?.name == item.name,
              onTap: () => setState(() {
                _custom = ReadingFeedRequest(
                  label: categoryLabel(item.name, _lang(context)),
                  category: item,
                );
              }),
            ),
          _TaxonomyChip(
            label: AppLocalizations.of(context)!.comicTabCategory,
            icon: Symbols.grid_view_rounded,
            selected: _custom?.category != null,
            onTap: () => _openCategories(context),
          ),
        ],
      ),
    );
  }
}

/// 阅读页内容区的三个区块，由分段胶囊切换。
enum _ReadingSection { feed, library, history }

/// 分段胶囊：浅灰药丸容器里三个等宽选项。
///
/// 选中项是一块实心药丸（图标 + 粗字），未选中项只留彩色圆点 + 次级灰字。
/// 这块药丸是独立的一层，用 [AnimatedAlign] 在三个槽位之间滑过去；如果改成两个
/// item 各自变底色，切换看起来只是「闪一下」，没有从哪滑到哪的方向感。
class _SectionSegmented extends StatelessWidget {
  const _SectionSegmented({required this.selected, required this.onChanged});

  final _ReadingSection selected;
  final ValueChanged<_ReadingSection> onChanged;

  /// 三个分区的图标与配色（与语言无关，所以能是常量）。
  static const _items = <(_ReadingSection, IconData, Color)>[
    (
      _ReadingSection.feed,
      Symbols.local_fire_department_rounded,
      Color(0xFFE5484D),
    ),
    (
      _ReadingSection.library,
      Symbols.bookmarks_rounded,
      Color(0xFF8E7CF3),
    ),
    (
      _ReadingSection.history,
      Symbols.history_rounded,
      Color(0xFFF5A524),
    ),
  ];

  /// 分区标签：文案要跟语言走，不能放进上面那个 const 列表。
  static String _label(
    _ReadingSection section,
    AppLocalizations l10n,
  ) => switch (section) {
    _ReadingSection.feed => l10n.comicPopular,
    _ReadingSection.library => l10n.comicMyLibrary,
    _ReadingSection.history => l10n.comicReadingHistory,
  };

  /// 三项等宽：按最长标签「我的书库」给，四字标签加图标与内边距正好放下。
  static const _itemWidth = 124.0;
  static const _itemHeight = 40.0;

  @override
  Widget build(BuildContext context) {
    final pill = AppRadius.all(AppRadius.pill);
    // 选中药丸与同页筛选标签（[_TaxonomyChip]）是同一套反转：底取正文色，字取页面底色。
    // 不能写死近黑：深色主题下容器是 #26262C，近黑药丸比容器还暗，两者对比只有
    // 1.1:1，选中态只剩白字在撑，和旁边亮底的「推荐」标签方向相反。
    // 前景也必须跟着换：药丸取了 inkOf 之后字还用白色，深色主题就是白底白字。
    final selectedFill = AppDesignTokens.inkOf(context);
    final selectedInk = AppDesignTokens.pageBackgroundOf(context);
    final index = _items.indexWhere((item) => item.$1 == selected);
    final travel = _items.length == 1
        ? 0.0
        : -1 + 2 * index / (_items.length - 1);
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppDesignTokens.fieldFillOf(context),
        borderRadius: pill,
      ),
      child: SizedBox(
        width: _itemWidth * _items.length,
        height: _itemHeight,
        child: Stack(
          children: [
            AnimatedAlign(
              // 250ms + 强调减速：起步快、收尾缓，位移看得出来是「滑过去」。
              duration: motionDuration(context, AppMotion.emphasis),
              curve: AppMotion.enter,
              alignment: Alignment(travel, 0),
              child: Container(
                width: _itemWidth,
                height: _itemHeight,
                decoration: BoxDecoration(
                  color: selectedFill,
                  borderRadius: pill,
                ),
              ),
            ),
            Row(
              children: [
                for (final (section, icon, dot) in _items)
                  _SegmentItem(
                    label: _label(
                      section,
                      AppLocalizations.of(context)!,
                    ),
                    icon: icon,
                    dot: dot,
                    selectedInk: selectedInk,
                    width: _itemWidth,
                    selected: section == selected,
                    onTap: () => onChanged(section),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SegmentItem extends StatelessWidget {
  const _SegmentItem({
    required this.label,
    required this.icon,
    required this.dot,
    required this.selectedInk,
    required this.width,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color dot;

  /// 选中项的图标与文字色，与选中药丸的底色成对。
  final Color selectedInk;
  final double width;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = AppRadius.all(AppRadius.pill);
    return SizedBox(
      width: width,
      height: _SectionSegmented._itemHeight,
      child: PressScale(
        feedbackRadius: radius,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          hoverColor: AppDesignTokens.inkOf(context).withValues(alpha: .06),
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // 图标与圆点尺寸不同，外面套固定 16 方框，切换时文字不会左右跳。
                SizedBox(
                  width: 16,
                  height: 16,
                  child: Center(
                    child: AnimatedSwitcher(
                      duration: motionDuration(context, AppMotion.quick),
                      child: selected
                          ? Icon(
                              icon,
                              key: const ValueKey('segment-icon'),
                              size: 16,
                              color: selectedInk,
                            )
                          : Container(
                              key: const ValueKey('segment-dot'),
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: dot,
                                shape: BoxShape.circle,
                              ),
                            ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                AnimatedDefaultTextStyle(
                  duration: motionDuration(context, AppMotion.quick),
                  curve: AppMotion.standardCurve,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: selected
                        ? selectedInk
                        : AppDesignTokens.inkSubtleOf(context),
                  ),
                  child: Text(label),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 阅读页三个区块（热门漫画 / 我的书库 / 阅读历史）共用的网格规格。
///
/// 三个区块共用一份：各写一份 5 列 / 6 列很容易对不上，换分区时列数还会跳。
abstract final class _ReadingGrid {
  // 列数与比例的规则在 ReadingGridMetrics，这里只负责拼成 grid delegate；
  // 规则单独抽出来才能被测试直接守卫。
  static int crossAxisCountFor(double width) =>
      ReadingGridMetrics.columnsFor(width);

  static SliverGridDelegateWithFixedCrossAxisCount delegateFor(double width) =>
      SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: crossAxisCountFor(width),
        childAspectRatio: ReadingGridMetrics.childAspectRatio,
        crossAxisSpacing: ReadingGridMetrics.crossAxisSpacing,
        mainAxisSpacing: ReadingGridMetrics.mainAxisSpacing,
      );
}

/// 三个区块共用的封面卡：封面（圆角 12）铺满上半部，下面固定两行书名。
///
/// 排名角标、收藏心形、底部说明条（进度 / 章节页码）全部叠在封面内部，
/// 不占布局高度——封面宽高比因此严格一致，换分区时卡片不会一个高一个矮。
/// 书名区钉死两行高度，卡片高度才不会被单行书名缩掉。
class _ComicGridCard extends ConsumerWidget {
  const _ComicGridCard({
    required this.comic,
    required this.onTap,
    this.rank,
    this.caption,
    this.captionIcon,
  });

  final ComicCard comic;
  final VoidCallback onTap;

  /// 左上角排名角标，只有热门漫画给。
  final int? rank;

  /// 封面底部的说明条，需要两行时在文案里换行（历史卡是章节 + 页码）。
  final String? caption;
  final IconData? captionIcon;

  static const _titleGap = 8.0;

  /// 书名区固定两行高度：13 × 1.3 × 2 ≈ 34，留一点余量。
  static const _titleHeight = 42.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 只订阅「这一本在不在书库」，别本书的收藏变化不会重建这张卡（见 isComicSavedProvider）。
    final saved = ref.watch(isComicSavedProvider(comic.id));
    final badge = Colors.black.withValues(alpha: .72);
    final radius = AppRadius.all(AppRadius.md);
    return PressScale(
      feedbackRadius: radius,
      // 外层 GridView 的 item 已是独立绘制边界，这里再切一层只多一个合成节点。
      isolateRepaint: false,
      child: InkWell(
        borderRadius: radius,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        hoverColor: Colors.transparent,
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: radius,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    AppCachedNetworkImage(
                      imageUrl: comic.coverUrl,
                      fit: BoxFit.cover,
                      width: double.infinity,
                      // 按卡片显示宽 × DPR 推导。写死档位会让同一封面被解码成不同尺寸，
                      // ImageCache 里各占一份、滚动时反复重新解码。
                      memCacheWidth: DecodeSize.forCard(
                        MediaQuery.sizeOf(context).width /
                            ReadingGridMetrics.columnsFor(
                              MediaQuery.sizeOf(context).width,
                            ),
                        MediaQuery.devicePixelRatioOf(context),
                      ),
                    ),
                    if (rank != null)
                      Positioned(
                        left: 8,
                        top: 8,
                        child: Container(
                          width: 28,
                          height: 28,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: badge,
                            borderRadius: AppRadius.all(AppRadius.sm),
                          ),
                          child: Text(
                            '$rank',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      right: 8,
                      top: 8,
                      child: PressScale(
                        feedbackRadius: AppRadius.all(AppRadius.pill),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => ref
                              .read(comicLibraryProvider.notifier)
                              .setFavorite(comic, !saved),
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: badge,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Symbols.favorite_rounded,
                              size: 18,
                              fill: saved ? 1 : 0,
                              color: saved
                                  ? AppDesignTokens.accent
                                  : Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (caption != null)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: DecoratedBox(
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Color(0x00000000), Color(0xC7000000)],
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(8, 16, 8, 8),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (captionIcon != null) ...[
                                  Icon(
                                    captionIcon,
                                    size: 13,
                                    color: Colors.white,
                                  ),
                                  const SizedBox(width: 4),
                                ],
                                Expanded(
                                  child: Text(
                                    caption!,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      height: 1.25,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: _titleGap),
            SizedBox(
              height: _titleHeight,
              child: Text(
                comic.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: heroInkOf(context),
                  height: 1.3,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 分区空态：一行图标 + 说明，底色与卡片同一档。
class _EmptyNotice extends StatelessWidget {
  const _EmptyNotice({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      decoration: BoxDecoration(
        color: heroCardFillOf(context),
        borderRadius: AppRadius.all(AppRadius.lg),
        border: Border.fromBorderSide(heroCardBorderOf(context)),
      ),
      child: Row(
        children: [
          Icon(icon, color: heroInkSubtleOf(context), size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: heroInkSubtleOf(context), fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}

/// 轻小说分区：MangaDex 只收录漫画，外部轻小说源尚未接入，明确说明不冒充。
class _NovelNotice extends StatelessWidget {
  const _NovelNotice();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: heroCardFillOf(context),
        borderRadius: AppRadius.all(AppRadius.lg),
      ),
      child: Row(
        children: [
          Icon(Symbols.info_rounded, color: heroInkSubtleOf(context)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              AppLocalizations.of(context)!.comicLightNovelNotice,
              style: TextStyle(color: heroInkSubtleOf(context), fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}

/// 面板上的入口胶囊：透明底 + 细描边，圆角与面板内其它控件同一档，悬停提亮由 PressScale 负责。
class _StagePill extends StatelessWidget {
  const _StagePill({
    required this.icon,
    required this.label,
    this.onTap,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final radius = AppRadius.all(AppRadius.md);
    return PressScale(
      feedbackRadius: radius,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        hoverColor: AppDesignTokens.inkOf(context).withValues(alpha: .06),
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: Colors.transparent,
            borderRadius: radius,
            border: Border.all(color: AppDesignTokens.strokeOf(context)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: AppDesignTokens.inkOf(context)),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppDesignTokens.inkOf(context),
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 4), trailing!],
            ],
          ),
        ),
      ),
    );
  }
}

/// 搜索框：底与描边走面板字段令牌；末尾的「搜索」按钮随输入状态变粉，清除键只在有字时出现。
class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.active,
    required this.onChanged,
    required this.onSubmit,
    required this.onClear,
  });

  final TextEditingController controller;
  final bool active;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmit;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final radius = AppRadius.all(AppRadius.md);
    return Container(
      height: 52,
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
      decoration: BoxDecoration(
        color: AppDesignTokens.fieldFillOf(context),
        borderRadius: radius,
        border: Border.all(color: Colors.transparent),
      ),
      child: Row(
        children: [
          Icon(
            Symbols.search_rounded,
            size: 22,
            color: AppDesignTokens.inkSubtleOf(context),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: controller,
              onChanged: onChanged,
              onSubmitted: (_) => onSubmit(),
              textInputAction: TextInputAction.search,
              style: TextStyle(
                fontSize: 15,
                color: AppDesignTokens.inkOf(context),
              ),
              decoration: InputDecoration(
                border: InputBorder.none,
                isDense: true,
                filled: false,
                contentPadding: EdgeInsets.zero,
                hintText: AppLocalizations.of(context)!.comicSearchHint,
                hintStyle: TextStyle(
                  color: AppDesignTokens.inkSubtleOf(context),
                  fontSize: 15,
                ),
              ),
            ),
          ),
          if (controller.text.isNotEmpty)
            PressScale(
              feedbackRadius: AppRadius.all(AppRadius.pill),
              child: IconButton(
                tooltip: AppLocalizations.of(context)!.clear,
                visualDensity: VisualDensity.compact,
                onPressed: onClear,
                icon: Icon(
                  Symbols.close_rounded,
                  size: 18,
                  color: AppDesignTokens.inkSubtleOf(context),
                ),
              ),
            ),
          const SizedBox(width: 6),
          PressScale(
            feedbackRadius: radius,
            child: InkWell(
              borderRadius: radius,
              onTap: onSubmit,
              child: Container(
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: active
                      ? AppDesignTokens.accentDeep
                      : AppDesignTokens.inkOf(context),
                  borderRadius: radius,
                ),
                // 未激活时底是反色（深色主题下为白），字要回到页面底色才看得见。
                child: Text(
                  AppLocalizations.of(context)!.comicSearchAction,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: active
                        ? Colors.white
                        : AppDesignTokens.pageBackgroundOf(context),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 筛选标签胶囊：选中深色实心，未选中透明底。
class _TaxonomyChip extends StatelessWidget {
  const _TaxonomyChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final ink = AppDesignTokens.inkOf(context);
    final paper = AppDesignTokens.pageBackgroundOf(context);
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: PressScale(
        feedbackRadius: AppRadius.all(AppRadius.md),
        child: InkWell(
          borderRadius: AppRadius.all(AppRadius.md),
          onTap: onTap,
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: selected ? ink : Colors.transparent,
              borderRadius: AppRadius.all(AppRadius.md),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 16, color: selected ? paper : ink),
                  const SizedBox(width: 6),
                ],
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: selected ? paper : ink,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 主推文案：来源行、粉色标签、标题、简介与两颗操作。
class _HeroCopy extends StatelessWidget {
  const _HeroCopy({
    required this.hero,
    required this.description,
    required this.onRead,
    required this.onDetail,
  });

  final ComicCard hero;
  final String? description;
  final VoidCallback onRead;
  final VoidCallback onDetail;

  @override
  Widget build(BuildContext context) {
    final ink = heroInkOf(context);
    final pill = AppRadius.all(AppRadius.pill);
    final outline = BorderSide(color: heroInkSubtleOf(context));
    final intro = description?.trim() ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // 参考 yumezone 的 FEATURED/07 + 10 TOTAL：源身份提到 Hero 文案最上方。
        ListenableBuilder(
          listenable: ComicSourceManager.instance,
          builder: (context, _) {
            final manager = ComicSourceManager.instance;
            final name = manager.active?.name ?? AppLocalizations.of(context)!.comicNoSourceSelected;
            return Text(
              'SOURCE / $name  ·  ${manager.sources.length} TOTAL',
              style: TextStyle(
                color: heroInkSubtleOf(context),
                fontSize: 12,
                letterSpacing: 1.6,
                fontWeight: FontWeight.w600,
              ),
            );
          },
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: AppDesignTokens.accent.withValues(alpha: .92),
            borderRadius: AppRadius.all(AppRadius.xs),
          ),
          child: Text(
            AppLocalizations.of(context)!.comicBadgeLabel,
            style: TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          hero.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            // 字号、行高与主页 Hero 同一套，换分区时标题不会一大一小。
            fontSize: cinemaHeroTitleSize(MediaQuery.sizeOf(context)),
            fontWeight: FontWeight.w900,
            color: ink,
            height: cinemaHeroTitleLineHeight,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          intro.isEmpty ? AppLocalizations.of(context)!.comicHeroSubtitle : intro,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 14,
            color: heroInkSubtleOf(context),
            height: 1.5,
          ),
        ),
        const SizedBox(height: 20),
        Wrap(
          spacing: 12,
          runSpacing: 10,
          children: [
            PressScale(
              feedbackRadius: pill,
              child: FilledButton.icon(
                onPressed: onRead,
                style: FilledButton.styleFrom(
                  backgroundColor: AppDesignTokens.accentDeep,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  shape: const StadiumBorder(),
                ),
                icon: const Icon(Symbols.menu_book_rounded, size: 18),
                label: Text(
                  AppLocalizations.of(context)!.comicReadAction,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            PressScale(
              feedbackRadius: pill,
              child: OutlinedButton.icon(
                onPressed: onDetail,
                style: OutlinedButton.styleFrom(
                  foregroundColor: ink,
                  side: outline,
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  shape: const StadiumBorder(),
                ),
                icon: const Icon(Symbols.info_rounded, size: 18),
                label: Text(
                  AppLocalizations.of(context)!.comicDetailAction,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

