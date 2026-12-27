import 'dart:async';

import 'package:flutter/material.dart';
import '../../../l10n/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_dialog.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../core/scroll_tuning.dart';
import '../../core/keep_alive_for.dart';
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
import '../shared/app_page_transition.dart';
import '../shared/app_toast.dart';
import '../shared/hero_banner_backdrop.dart';
import '../shared/hero_theme.dart';
import '../shared/ink_action.dart';
import '../shared/press_scale.dart';
import '../shared/profile_hero_widgets.dart' show tabSectionMinBodyHeight;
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
    FutureProvider.autoDispose<List<VeneraExploreSection>>((ref) async {
      await ref.watch(readingSourceReadyProvider.future);
      ref.watch(readingSourceTickProvider);
      keepAliveFor(ref, const Duration(minutes: 10));
      return ref.watch(comicRepositoryProvider).sourceExploreSections();
    });

final readingCategoriesProvider =
    FutureProvider.autoDispose<List<VeneraCategoryItem>>((ref) async {
      await ref.watch(readingSourceReadyProvider.future);
      ref.watch(readingSourceTickProvider);
      keepAliveFor(ref, const Duration(minutes: 10));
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

  /// 标签文案随界面语言变化，缓存只按源里的分区序号或分类参数区分。
  String get cacheKey => section != null
      ? readingPartitionKey(section!)
      : 'custom::${category?.name ?? ''}:${category?.param ?? ''}';
}

final readingCustomFeedProvider = FutureProvider.autoDispose
    .family<ComicSearchResult, ReadingFeedRequest>((ref, request) {
      final revision = ref.watch(readingSourceTickProvider);
      final manager = ref.watch(comicSourceManagerProvider);
      final repo = ref.watch(comicRepositoryProvider);
      final cache = ref.watch(comicFeedCacheProvider);
      final key = request.cacheKey;
      final manual = ref.state.isRefreshing;
      final recent = manual ? null : cache.recent(key);
      if (recent != null) return recent;
      var disposed = false;
      ref.onDispose(() => disposed = true);
      bool current() => !disposed && manager.feedRevision == revision;
      var stale = false;
      return feedWithCache(
        () async {
          final snapshot = await cache.snapshot(key);
          if (snapshot == null || snapshot.result.items.isEmpty) return null;
          stale = !snapshot.fresh;
          if (current()) cache.remember(key, snapshot.result);
          return snapshot.result;
        },
        (result) {
          cache.remember(key, result);
          return cache.write(key, result);
        },
        () {
          final category = request.category;
          if (category != null) return repo.categoryFeed(category);
          return repo.sectionFeed(request.section ?? 0);
        },
        isCurrent: current,
        shouldRefresh: () => manual || stale,
        onRefresh: (fresh) {
          if (manual) ref.state = AsyncData(fresh);
        },
        onRefreshError: (error) => ref.state =
            AsyncError<ComicSearchResult>(error, StackTrace.current).copyWithPrevious(ref.state),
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

/// 鼠标停在阅读入口时，只准备当前源和首排封面。首屏已就绪时不重复预热。
Future<void> warmReadingPage(BuildContext context, WidgetRef ref) async {
  final entry = readingFeedProvider(defaultReadingFeed);
  final container = ProviderScope.containerOf(context, listen: false);
  if (container.exists(entry)) {
    if (!ref.read(entry).hasError) return;
    ref.invalidate(entry);
  }
  final revision = ref.read(readingSourceTickProvider);
  ref.read(readingSectionsProvider);
  ref.read(readingCategoriesProvider);
  final ComicSearchResult result;
  try {
    result = await ref.read(entry.future);
  } catch (_) {
    // 预取失败不覆盖当前页面，真正进入阅读时仍能重试。
    return;
  }
  if (!context.mounted || revision != ref.read(readingSourceTickProvider) || result.items.isEmpty) return;
  final width = MediaQuery.sizeOf(context).width;
  final columns = ReadingGridMetrics.columnsFor(width - 2 * AppResponsive.pageGutterFor(width));
  void warm(String url, int pixels) {
    if (url.isEmpty) return;
    unawaited(precacheAppImage(ResizeImage.resizeIfNeeded(pixels, null, appNetworkImage(url)), context));
  }
  warm(heroCoverUrlOf(result.items.first.coverUrl), HeroBannerBackdrop.defaultDecodeWidth);
  final pixels = _cardDecodeWidth(context);
  for (final item in result.items.take(columns)) {
    warm(item.coverUrl, pixels);
  }
}

int _cardDecodeWidth(BuildContext context) {
  final width = MediaQuery.sizeOf(context).width;
  return DecodeSize.forCard(width / ReadingGridMetrics.columnsFor(width), MediaQuery.devicePixelRatioOf(context));
}

/// 一次首屏对应一组追加结果。即便筛选条件相同，刷新后的首屏也不接收旧回包。
class _ReadingPages {
  _ReadingPages(this.identity, this.first)
      : items = [...first.items],
        _ids = {for (final item in first.items) item.id},
        page = first.page,
        hasMore = first.items.isNotEmpty && first.page < first.totalPages;

  final Object identity;
  final ComicSearchResult first;
  final List<ComicCard> items;
  final Set<String> _ids;
  int page;
  bool hasMore;
  bool loading = false;
  Object? error;

  void append(ComicSearchResult next) {
    final before = items.length;
    for (final card in next.items) {
      if (_ids.add(card.id)) items.add(card);
    }
    loading = false;
    page = next.page;
    // 有些排行接口接受页码却总返回第一页，整页重复时停止。
    hasMore = items.length > before && page < next.totalPages;
  }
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
    if (next == _ReadingSection.feed) _checkAfterLayout();
  }

  /// 切换分区时内容区的进出位移。用固定像素而不是高度比例：书库只有一两本时
  /// 内容区不到 400 高，按比例算只挪 6px，等于没动。
  static const _sectionSlide = 28.0;

  /// Hero 右侧海报区占宽一半：左边全是文案（限宽 672，约三成半），右边是封面。
  static const _heroPosterFraction = 0.5;

  ({MangaDexCategory category, MangaDexSort sort, String query, int page})
  get _feedArgs => (category: _category, sort: _sort, query: _query, page: 1);

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_syncClearButton);
    _scroll.addListener(_checkNextPage);
    ref.listenManual<int>(readingSourceTickProvider, (previous, next) {
      if (!mounted || previous == next) return;
      setState(() {
        _custom = null;
        _pages = null;
        _visited.clear();
      });
    });
    unawaited(ComicSourceManager.instance.ensureReadingSource());
  }

  /// 整页滚动控制器：右下角「回到顶部」要它，刷新按钮也挂在同一个浮层上。
  final _scroll = ScrollController();
  _ReadingPages? _pages;

  // 保存各分区的首屏和续页游标，避免重新选中标签时只剩下第一页。
  // 只保留最近的列表模型，不保留离屏网格、封面或已离开的搜索词。
  final _visited = <Object, _ReadingPages>{};
  static const _maxVisited = 8;

  void _showFeed(AsyncValue<ComicSearchResult> feed, Object identity) {
    final first = feed.isReloading ? null : feed.valueOrNull;
    if (first == null) {
      _pages = null;
      return;
    }
    if (_pages?.identity == identity && _pages?.first == first) return;
    final previous = _visited.remove(identity);
    final pages = previous?.first == first ? previous! : _ReadingPages(identity, first);
    _pages = pages;
    if (_custom != null || _query.isEmpty) {
      _visited[identity] = pages;
      if (_visited.length > _maxVisited) _visited.remove(_visited.keys.first);
    }
    if (!feed.isLoading) _checkAfterLayout();
  }

  bool _retained(_ReadingPages pages) =>
      mounted && (_pages == pages || _visited[pages.identity] == pages);

  void _checkNextPage() {
    final pages = _pages;
    if (!mounted || pages == null || !_scroll.hasClients ||
        _section != _ReadingSection.feed || !pages.hasMore ||
        pages.loading || pages.error != null) return;
    final position = _scroll.position;
    if (position.extentAfter <= position.viewportDimension * .7 &&
        TickerMode.valuesOf(context).enabled) {
      unawaited(_loadNextPage(pages));
    }
  }

  Future<void> _loadNextPage(_ReadingPages pages) async {
    if (pages.loading || !pages.hasMore || pages != _pages) return;
    final repo = ref.read(comicRepositoryProvider);
    final custom = _custom;
    final next = pages.page + 1;
    setState(() {
      pages.loading = true;
      pages.error = null;
    });
    try {
      final ComicSearchResult result;
      if (custom == null) {
        result = await repo.feed(category: _category, sort: _sort, query: _query, page: next);
      } else if (custom.category case final category?) {
        result = await repo.categoryFeed(category, page: next);
      } else {
        result = await repo.sectionFeed(custom.section!, page: next);
      }
      if (!_retained(pages)) return;
      pages.append(result);
    } catch (error) {
      if (!_retained(pages)) return;
      pages.loading = false;
      pages.error = error;
    }
    if (_pages == pages) {
      setState(() {});
      _checkAfterLayout();
    }
  }

  // 首屏或新接的一页太短时，滚动监听可能根本不会触发。
  void _checkAfterLayout() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkNextPage());
  }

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
  void _onSearchChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (mounted) _submitSearch();
    });
  }

  /// 「搜索」按钮与回车立即提交，不再等防抖。
  void _submitSearch() {
    _debounce?.cancel();
    setState(() {
      _query = _searchController.text.trim();
      if (_query.isNotEmpty) {
        _custom = null;
        _sectionFrom = _section;
        _section = _ReadingSection.feed;
      }
    });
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
    final l10n = AppLocalizations.of(context)!;
    showAppToast(
      context,
      l10n.comicLoadingChapters,
      icon: Symbols.menu_book_rounded,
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
      if (!mounted) return;
      if (detail.imageUrls.isEmpty) {
        await _openDetail(id);
        return;
      }
      await openComicReader(context, detail);
      _refreshReadingStore();
    } catch (error) {
      if (!mounted) return;
      // 没选源、源不支持或源报错时把原因直接说出来，不吞成一句「加载失败」。
      showAppToast(
        context,
        error is ComicSourceException
            ? error.message
            : l10n.comicChapterFailed,
        icon: Symbols.error_rounded,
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
      _visited.clear();
      _pages = null;
      if (mounted && _custom != null) setState(() => _custom = null);
    });
    final home = ref.watch(comicHomeProvider);
    final identity = _custom ?? _feedArgs;
    // 保持已访问分区的 provider 存活，避免从另一次后台预取换入新的首屏。
    // 离屏分区完成请求时不触发当前分区重建。
    for (final saved in _visited.keys.whereType<ReadingFeedRequest>()) {
      if (saved != _custom) ref.listen(readingCustomFeedProvider(saved), (_, __) {});
    }
    final feed = _custom == null
        ? ref.watch(readingFeedProvider(_feedArgs))
        : ref.watch(readingCustomFeedProvider(_custom!));
    _showFeed(feed, identity);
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
    final home = homeFeed.isReloading ? null : homeFeed.valueOrNull;
    final hero = home == null
        ? null
        : (home.trending.isNotEmpty
              ? home.trending.first
              : (home.latest.isEmpty ? null : home.latest.first));

    // 刷新与回到顶部两个浮层按钮，与主页同一个组件。
    return Stack(
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final contentWidth = (constraints.maxWidth - gutter * 2).clamp(
              0.0,
              double.infinity,
            );
            final cardDecodeWidth = _cardDecodeWidth(context);
            return CustomScrollView(
              controller: _scroll,
              dragStartBehavior: ScrollTuning.dragStartBehavior,
              slivers: [
                // 背景和面板共用一个 Stack，Hero 的渐隐尾部才不会盖住面板。
                SliverToBoxAdapter(
                  child: _topStage(context, hero, gutter, width, loading: homeFeed.isLoading),
                ),
                SliverToBoxAdapter(
                  child: _sectionBar(context, gutter, library, history, feed),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 40),
                  sliver: switch (_section) {
                    _ReadingSection.library => _libraryContent(
                      context,
                      library,
                      progress,
                      contentWidth,
                      cardDecodeWidth,
                    ),
                    _ReadingSection.history => _historyContent(
                      context,
                      history,
                      contentWidth,
                      cardDecodeWidth,
                    ),
                    _ReadingSection.feed => _feedContent(
                      feed,
                      contentWidth,
                      cardDecodeWidth,
                    ),
                  },
                ),
                if (_section == _ReadingSection.feed && _pages != null)
                  SliverToBoxAdapter(child: _pageFooter(_pages!)),
              ],
            );
          },
        ),
        // 独立分区只刷新本区，避免顺带重跑全部推荐分区。
        // 定位方式和主页一致：组件自己只带内边距，落在哪由这里的 Positioned 决定。
        Positioned(
          right: 0,
          bottom: 0,
          child: ScrollActions(
            controller: _scroll,
            onRefresh: () async {
              _retryFeed();
              if (_custom == null && _feedArgs != defaultReadingFeed) {
                ref.invalidate(readingFeedProvider(defaultReadingFeed));
              }
            },
            onError: (error) {
              showAppToast(
                context,
                AppLocalizations.of(context)!.comicRefreshFailed('$error'),
                icon: Symbols.error_rounded,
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
      showAppToast(
        context,
        AppLocalizations.of(context)!.comicNoCategoryApi,
        icon: Symbols.info_rounded,
      );
      return;
    }
    final parts = <String, List<VeneraCategoryItem>>{};
    for (final item in items) {
      parts.putIfAbsent(item.part, () => []).add(item);
    }
    await showAppDialog<void>(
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

  /// 分段胶囊行：左侧三段切换（书库 / 历史 / 热门），右侧是当前区块的补充信息
  /// （已加载本数或「清空」）。三个区块标题不再各自成行。
  Widget _sectionBar(
    BuildContext context,
    double gutter,
    AsyncValue<ComicLibraryState> library,
    List<ComicHistoryEntry> history,
    AsyncValue<ComicSearchResult> feed,
  ) {
    final count = _pages?.items.length;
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
                    overlayColor: Colors.transparent,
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
                    _pages!.hasMore
                        ? AppLocalizations.of(context)!.comicCountShort(count)
                        : AppLocalizations.of(context)!.comicCount(count),
                    style: subtle,
                  ),
                  if (feed.hasError)
                    PressScale(
                      child: IconButton(
                        tooltip: AppLocalizations.of(context)!.comicRefreshFailed('${feed.error}'),
                        icon: const Icon(Symbols.refresh_rounded, size: 18),
                        onPressed: _retryFeed,
                      ),
                    ),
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

  Widget _pageFooter(_ReadingPages pages) {
    if (!pages.loading && pages.error == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 32),
      child: Center(
        child: pages.loading
            ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
            : PressScale(
                child: TextButton.icon(
                  onPressed: () => _loadNextPage(pages),
                  icon: const Icon(Symbols.refresh_rounded, size: 18),
                  label: Text(AppLocalizations.of(context)!.retry),
                ),
              ),
      ),
    );
  }

  void _retryFeed() {
    _visited.remove(_custom ?? _feedArgs);
    _pages = null;
    final custom = _custom;
    if (custom == null) {
      ref.invalidate(readingFeedProvider(_feedArgs));
    } else {
      ref.read(comicFeedCacheProvider).forget(custom.cacheKey);
      ref.invalidate(readingCustomFeedProvider(custom));
    }
  }

  Widget _feedContent(
    AsyncValue<ComicSearchResult> feed,
    double contentWidth,
    int cardDecodeWidth,
  ) {
    final minBodyHeight = tabSectionMinBodyHeight(
      MediaQuery.sizeOf(context).height,
      reservedTop: 180,
    );
    if (_category == MangaDexCategory.novel) {
      return SliverToBoxAdapter(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minBodyHeight),
          child: const Align(
            alignment: Alignment.topCenter,
            child: _NovelNotice(),
          ),
        ),
      );
    }
    return feed.when(
      skipError: true,
      loading: () => _grid(
        contentWidth,
        ReadingGridMetrics.maxColumns,
        (context, _) => DecoratedBox(
          decoration: BoxDecoration(
            color: AppDesignTokens.fieldFillOf(context),
            borderRadius: AppRadius.all(AppRadius.md),
          ),
        ),
      ),
      error: (error, _) => SliverToBoxAdapter(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minBodyHeight),
          child: Center(
            child: AppErrorView(error: error, onRetry: _retryFeed),
          ),
        ),
      ),
      data: (result) {
        final items = _pages?.items ?? result.items;
        if (items.isEmpty) {
          return SliverToBoxAdapter(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: minBodyHeight),
              child: Align(
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: const EdgeInsets.only(top: 40),
                  child: Text(
                    AppLocalizations.of(context)!.comicNoMatch,
                    style: TextStyle(color: heroInkSubtleOf(context)),
                  ),
                ),
              ),
            ),
          );
        }
        return _grid(contentWidth, items.length, (context, index) => _ComicGridCard(
          comic: items[index],
          rank: index + 1,
          decodeWidth: cardDecodeWidth,
          onTap: () => _openDetail(items[index].id),
        ));
      },
    );
  }

  Widget _libraryContent(
    BuildContext context,
    AsyncValue<ComicLibraryState> library,
    Map<String, int> progress,
    double contentWidth,
    int cardDecodeWidth,
  ) {
    final minBodyHeight = tabSectionMinBodyHeight(
      MediaQuery.sizeOf(context).height,
      reservedTop: 180,
    );
    final items = _followedItems(library.valueOrNull);
    if (items.isEmpty) {
      return SliverToBoxAdapter(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minBodyHeight),
          child: Align(
            alignment: Alignment.topCenter,
            child: _EmptyNotice(
              icon: Symbols.bookmarks_rounded,
              text: AppLocalizations.of(context)!.comicLibraryEmpty,
            ),
          ),
        ),
      );
    }
    final l10n = AppLocalizations.of(context)!;
    return _grid(contentWidth, items.length, (context, index) {
      final comic = items[index];
      final page = progress[comic.id];
      return _ComicGridCard(
        comic: comic,
        decodeWidth: cardDecodeWidth,
        caption: page == null
            ? l10n.comicNotStarted
            : l10n.comicReadToPage(page + 1),
        captionIcon: Symbols.menu_book_rounded,
        onTap: () => _openDetail(comic.id),
      );
    });
  }

  /// 在外层滚动视口按行构建。切换分段只给可见行做动画，屏幕外的封面不参与解码；
  /// 短列表底部按需补足最小视口高度，避免向下滚过 Hero 后切到短分段发生猛跳。
  Widget _grid(double width, int count, IndexedWidgetBuilder itemBuilder) {
    final columns = ReadingGridMetrics.columnsFor(width);
    const gap = ReadingGridMetrics.crossAxisSpacing;
    const rowGap = ReadingGridMetrics.mainAxisSpacing;
    final cardWidth = (width - gap * (columns - 1)) / columns;
    final rowHeight = cardWidth / ReadingGridMetrics.childAspectRatio;
    final rows = (count + columns - 1) ~/ columns;
    final switchDuration = motionDuration(context, AppPageTransition.duration);
    final listSliver = SliverFixedExtentList.builder(
      itemExtent: rowHeight + rowGap,
      itemCount: rows,
      itemBuilder: (context, row) {
        final start = row * columns;
        return Padding(
          padding: const EdgeInsets.only(bottom: rowGap),
          child: AnimatedSwitcher(
            duration: switchDuration,
            switchInCurve: AppPageTransition.enterCurve,
            switchOutCurve: AppPageTransition.exitCurve,
            transitionBuilder: _slideRow,
            child: Row(
              key: ValueKey(_section),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < columns && start + i < count; i++) ...[
                  if (i > 0) const SizedBox(width: gap),
                  SizedBox(width: cardWidth, child: itemBuilder(context, start + i)),
                ],
              ],
            ),
          ),
        );
      },
    );
    final minBodyHeight = tabSectionMinBodyHeight(
      MediaQuery.sizeOf(context).height,
      reservedTop: 180,
    );
    final totalHeight = rows * (rowHeight + rowGap);
    if (totalHeight >= minBodyHeight) return listSliver;
    return SliverMainAxisGroup(
      slivers: [
        listSliver,
        SliverToBoxAdapter(child: SizedBox(height: minBodyHeight - totalHeight)),
      ],
    );
  }

  Widget _slideRow(Widget child, Animation<double> animation) {
    final offset = Tween<double>(begin: _sectionSlide, end: 0).animate(animation);
    return FadeTransition(
      opacity: animation,
      child: AnimatedBuilder(
        animation: animation,
        child: child,
        builder: (context, row) {
          final leaving = child.key != ValueKey(_section);
          final step = _section.index >= _sectionFrom.index ? 1 : -1;
          return IgnorePointer(
            ignoring: leaving,
            child: Transform.translate(
              offset: Offset((leaving ? -step : step) * offset.value, 0),
              child: row,
            ),
          );
        },
      ),
    );
  }

  Widget _historyContent(
    BuildContext context,
    List<ComicHistoryEntry> history,
    double contentWidth,
    int cardDecodeWidth,
  ) {
    final minBodyHeight = tabSectionMinBodyHeight(
      MediaQuery.sizeOf(context).height,
      reservedTop: 180,
    );
    if (history.isEmpty) {
      return SliverToBoxAdapter(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minBodyHeight),
          child: Align(
            alignment: Alignment.topCenter,
            child: _EmptyNotice(
              icon: Symbols.history_rounded,
              text: AppLocalizations.of(context)!.comicHistoryEmpty,
            ),
          ),
        ),
      );
    }
    final l10n = AppLocalizations.of(context)!;
    return _grid(contentWidth, history.length, (context, index) {
      final entry = history[index];
      final chapter = entry.chapterTitle.isEmpty
          ? l10n.comicChapterUnrecorded
          : entry.chapterTitle;
      final pages = entry.pageCount <= 0
          ? l10n.comicPageN(entry.page + 1)
          : _pageOf(context, entry.page + 1, entry.pageCount);
      return _ComicGridCard(
        comic: ComicCard(
          id: entry.id,
          title: entry.title,
          coverUrl: entry.coverUrl,
        ),
        decodeWidth: cardDecodeWidth,
        caption: entry.at == 0
            ? '$chapter\n$pages'
            : '$chapter\n$pages · ${readingHistoryWhen(entry.at, l10n)}',
        captionIcon: Symbols.play_arrow_rounded,
        onTap: () =>
            _continueReading(id: entry.id, chapterId: entry.chapterId),
      );
    });
  }

  Future<void> _confirmClearHistory(BuildContext context) async {
    final confirmed = await showAppDialog<bool>(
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
    double width, {
    required bool loading,
  }) {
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
              // 阅读页保持原有纯右侧海报薄纱，不额外叠加左下暗角。
              cornerVignette: false,
            ),
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: height,
              child: hero == null && loading
                  ? null
                  : _heroCopyLayer(context, hero, detail, gutter),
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

  /// 面板：按「数据源 → 工具 → 当前源分区」组织阅读入口，减少控件堆在同一行的感觉。
  Widget _libraryPanel(BuildContext context, double gutter, double width) {
    // 换源时不沿用旧源的二级菜单，等当前源声明回来后再展示。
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
    final dense = width >= 1180;
    final innerWidth = width - gutter * 2 - 22;
    final searchWidth = (innerWidth * .28).clamp(240.0, 420.0);
    final actions = Wrap(
      spacing: _panelGap,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: _stageActions(context),
    );
    final strip = _filterStrip(context, sections, quick);
    return Padding(
      // Hero 文案贴底，面板上沿留 24 与主页 Hero 下方内容的呼吸一致。
      padding: EdgeInsets.fromLTRB(gutter, 16, gutter, 0),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppDesignTokens.surfaceOf(context),
          borderRadius: AppRadius.all(AppRadius.lg),
          border: Border.all(color: AppDesignTokens.strokeOf(context)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 大窗口把源、分区、搜索和操作压进同一条工具带，内容网格成为主视觉。
            if (dense)
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const SizedBox(
                    width: 218,
                    child: ReadingSourceBar(embedded: true),
                  ),
                  const SizedBox(width: _panelGap),
                  SizedBox(
                    width: searchWidth,
                    child: search,
                  ),
                  const SizedBox(width: _panelGap),
                  Expanded(child: strip),
                  const SizedBox(width: _panelGap),
                  actions,
                ],
              )
            else if (wide)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(
                        width: 218,
                        child: ReadingSourceBar(embedded: true),
                      ),
                      const SizedBox(width: _panelGap),
                      Expanded(child: search),
                      const SizedBox(width: _panelGap),
                      actions,
                    ],
                  ),
                  const SizedBox(height: 8),
                  strip,
                ],
              )
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const ReadingSourceBar(embedded: true),
                  const SizedBox(height: 8),
                  search,
                  const SizedBox(height: 8),
                  actions,
                  const SizedBox(height: 8),
                  strip,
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
        borderRadius: AppRadius.all(AppRadius.md),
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
      height: 44,
      padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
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
    return SizedBox(
      width: width,
      height: _SectionSegmented._itemHeight,
      child: Semantics(
        selected: selected,
        button: true,
        child: InkAction(
          radius: AppRadius.pill,
          onTap: onTap,
          color: selected ? selectedInk : AppDesignTokens.inkSubtleOf(context),
          hoverColor: selected ? selectedInk : AppDesignTokens.accentOf(context),
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  dimension: 16,
                  child: Center(
                    child: AnimatedSwitcher(
                      duration: motionDuration(context, AppMotion.quick),
                      child: selected
                          ? Icon(icon, key: const ValueKey('segment-icon'), size: 16)
                          : Container(
                              key: const ValueKey('segment-dot'),
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
                            ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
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

class _ComicGridCard extends ConsumerWidget {
  const _ComicGridCard({
    required this.comic,
    required this.onTap,
    this.rank,
    this.decodeWidth,
    this.caption,
    this.captionIcon,
  });

  final ComicCard comic;
  final VoidCallback onTap;

  /// 左上角排名角标，只有热门漫画给。
  final int? rank;

  /// 外层按当前列数算好的封面解码宽度；缺省时回退动态计算。
  final int? decodeWidth;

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
                      memCacheWidth: decodeWidth ?? _cardDecodeWidth(context),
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
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      right: 8,
                      top: 8,
                      child: PressScale(
                        feedbackRadius: AppRadius.all(AppRadius.pill),
                        isolateRepaint: false,
                        child: InkWell(
                          hoverColor: Colors.transparent,
                          highlightColor: Colors.transparent,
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
                                  ? AppDesignTokens.accentOnDarkOf(context)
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

/// 排序入口由外层菜单负责激活，独立入口自行处理点击。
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
    return InkAction(
      radius: AppRadius.md,
      color: AppDesignTokens.inkOf(context),
      onTap: onTap,
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          borderRadius: AppRadius.all(AppRadius.md),
          border: Border.all(color: AppDesignTokens.strokeOf(context)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18),
            const SizedBox(width: 8),
            Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            if (trailing != null) ...[const SizedBox(width: 4), trailing!],
          ],
        ),
      ),
    );
  }
}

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
              hoverColor: Colors.transparent,
              highlightColor: Colors.transparent,
              borderRadius: radius,
              onTap: onSubmit,
              child: Container(
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: active
                      ? AppDesignTokens.accentOf(context)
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
                        ? AppDesignTokens.onAccentOf(context)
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
      child: Semantics(
        selected: selected,
        button: true,
        child: InkAction(
          onTap: onTap,
          color: selected ? paper : ink,
          hoverColor: selected ? paper : AppDesignTokens.accentOf(context),
          radius: AppRadius.md,
          child: AnimatedContainer(
            duration: motionDuration(context, AppMotion.quick),
            curve: AppMotion.settle,
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: selected ? ink : ink.withValues(alpha: 0),
              borderRadius: AppRadius.all(AppRadius.md),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 16),
                  const SizedBox(width: 6),
                ],
                Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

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
    final outline = BorderSide(color: heroInkSubtleOf(context));
    final intro = description?.trim() ?? '';
    const introSize = 14.0;
    const introHeight = 1.5;
    const introLines = 2;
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
              'SOURCE / $name  ·  ${manager.readingSourceCount} TOTAL',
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
            color: AppDesignTokens.accentOf(context).withValues(alpha: .92),
            borderRadius: AppRadius.all(AppRadius.xs),
          ),
          child: Text(
            AppLocalizations.of(context)!.comicBadgeLabel,
            style: TextStyle(
              color: AppDesignTokens.onAccentOf(context),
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
            fontWeight: FontWeight.w700,
            color: ink,
            height: cinemaHeroTitleLineHeight,
          ),
        ),
        const SizedBox(height: 8),
        // 详情异步补齐，预留两行使标题和来源行在图片加载前后保持原位。
        SizedBox(
          height: (MediaQuery.textScalerOf(context).scale(introSize) * introHeight).ceilToDouble() * introLines,
          child: Text(
            intro.isEmpty ? AppLocalizations.of(context)!.comicHeroSubtitle : intro,
            maxLines: introLines,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: introSize,
              color: heroInkSubtleOf(context),
              height: introHeight,
            ),
          ),
        ),
        const SizedBox(height: 20),
        Wrap(
          spacing: 12,
          runSpacing: 10,
          children: [
            PressScale(
              child: FilledButton.icon(
                onPressed: onRead,
                style: FilledButton.styleFrom(
                  backgroundColor: AppDesignTokens.accentOf(context),
                  foregroundColor: AppDesignTokens.onAccentOf(context),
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

