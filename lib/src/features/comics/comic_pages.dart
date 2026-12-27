import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:real_page_flip/real_page_flip.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../core/image_cache_budget.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../core/decode_size.dart';
import '../../core/scroll_tuning.dart';
import '../shared/app_image_cache.dart';
import '../../core/loading_indicators.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/keep_alive_for.dart';
import 'package:go_router/go_router.dart';

import '../../../l10n/app_localizations.dart';
import '../../data/comic_repository.dart';
import '../../data/remote/mangadex_api.dart';
import '../../data/remote/han1me_api.dart' show CloudflareChallengeException;
import '../../data/local/comic_archive.dart';
import '../../data/local/comic_store.dart';
import '../../data/local/comic_feed_cache.dart';
import '../../domain/models/comic.dart';
import '../../domain/models/download.dart';
import '../../core/app_shell.dart';
import '../shared/app_error.dart';
import '../shared/app_page_transition.dart';
import '../shared/app_toast.dart';
import '../shared/hero_banner_backdrop.dart';
import '../shared/hero_theme.dart';
import '../shared/motion_widgets.dart';
import '../shared/glass/glass_scroll_edge_bar.dart';
import '../settings/settings_controls.dart';
import '../navigation/app_shell.dart';
import '../../core/app_dialog.dart';
import '../../core/app_motion.dart';
import '../../core/platform_paths.dart';
import '../../core/window_chrome.dart';
import '../../core/screen_awake.dart';
import '../../core/image_trim.dart';
import 'comic_download_service.dart';
import '../../data/local/comic_download_repository.dart';
import '../shared/ink_action.dart';
import '../shared/press_scale.dart';
import 'comic_detail_snapshot.dart';
import 'comic_horizontal_strip.dart';
import 'comic_source_manager.dart';
import '../shared/app_top_bar.dart';

part 'comic_reader_settings.dart';

final readingSourceTickProvider = Provider<int>((ref) {
  final manager = ref.watch(comicSourceManagerProvider);
  final revision = manager.feedRevision;
  void changed() {
    if (manager.feedRevision != revision) ref.invalidateSelf();
  }
  manager.addListener(changed);
  ref.onDispose(() => manager.removeListener(changed));
  return revision;
});

final comicFeedCacheProvider = Provider((ref) {
  ref.watch(readingSourceTickProvider);
  return ComicFeedCache();
});

/// 阅读区只使用固定的禁漫 / Pica 源。先完成源选择，再允许首页、分区和分类请求启动，
/// 避免旧设置里的其它源先抢到首屏、随后又被切走。
final readingSourceReadyProvider = FutureProvider<void>((ref) async {
  final manager = ref.watch(comicSourceManagerProvider);
  // 测试与嵌入场景可以注入自己的管理器。固定源约束只作用于真实阅读源管理器，
  // 不阻断这些场景的受控 feed。
  if (identical(manager, ComicSourceManager.instance)) {
    await manager.ensureReadingSource();
  }
});

const defaultReadingFeed = (category: MangaDexCategory.all, sort: MangaDexSort.popular, query: '', page: 1);

final comicHomeProvider = AsyncNotifierProvider.autoDispose<ComicHomeController, ComicHome>(
  ComicHomeController.new,
);

class ComicHomeController extends AutoDisposeAsyncNotifier<ComicHome> {
  // Hero 和推荐原本各遍历当前源的全部分区。共用首屏才能保证两边同一批、同一顺序。
  ComicHome _home(ComicSearchResult feed) => ComicHome(
    trending: feed.items.take(8).toList(),
    latest: feed.items.skip(8).take(24).toList(),
  );

  @override
  FutureOr<ComicHome> build() {
    final provider = readingFeedProvider(defaultReadingFeed);
    final feed = ref.watch(provider);
    final result = feed.valueOrNull;
    if (!feed.isReloading && result != null) return _home(result);
    return ref.watch(provider.future).then(_home);
  }

  Future<ComicHome> refresh() async {
    final feed = await ref.refresh(readingFeedProvider(defaultReadingFeed).future);
    return _home(feed);
  }
}

String readingPartitionKey(int index) => 'custom:$index::';

/// 先显示上次的内容、再后台刷新（stale-while-revalidate）。
///
/// 有缓存就立刻交出去，界面不等网络；网络回来后写回缓存并由调用方更新状态。
/// 这样每次进阅读区都是「内容已经在」，而不是先转圈到源站回来。返回的 future 在
/// 有缓存时立刻完成、在没缓存时等同网络结果，两种情况调用方都能直接 await。
Future<ComicSearchResult> feedWithCache(
  Future<ComicSearchResult?> Function() readCache,
  Future<void> Function(ComicSearchResult) writeCache,
  Future<ComicSearchResult> Function() fetch, {
  required void Function(ComicSearchResult) onRefresh,
  required void Function(Object) onRefreshError,
  bool Function()? isCurrent,
  bool Function()? shouldRefresh,
}) async {
  final cached = await readCache();
  if (isCurrent?.call() == false) {
    return cached ?? const ComicSearchResult(items: [], page: 1, totalPages: 1);
  }
  if (cached != null && shouldRefresh?.call() == false) return cached;
  final network = Future<ComicSearchResult>.microtask(fetch);
  if (cached != null) {
    unawaited(network.then((fresh) {
      if (isCurrent?.call() == false) return;
      onRefresh(fresh);
      unawaited(writeCache(fresh));
    }, onError: (Object error) {
      if (isCurrent?.call() != false) onRefreshError(error);
    }));
    return cached;
  }
  final fresh = await network;
  if (isCurrent?.call() != false) unawaited(writeCache(fresh));
  return fresh;
}

/// 阅读分区列表：按分类 / 排序 / 搜索词按需取，参数变动自动重建。
final readingFeedProvider = FutureProvider.autoDispose
    .family<ComicSearchResult, ({MangaDexCategory category, MangaDexSort sort, String query, int page})>((ref, args) async {
      await ref.watch(readingSourceReadyProvider.future);
      final revision = ref.watch(readingSourceTickProvider);
      final manager = ref.watch(comicSourceManagerProvider);
      final repository = ref.watch(comicRepositoryProvider);
      final cache = ref.watch(comicFeedCacheProvider);
      final key = 'feed:${args.category.name}:${args.sort.name}:${args.query}:${args.page}';
      var disposed = false;
      ref.onDispose(() => disposed = true);
      bool current() => !disposed && revision == manager.feedRevision;
      // 只有默认首屏需要跨导航预热，搜索词不应常驻。
      if (args == defaultReadingFeed) keepAliveFor(ref, const Duration(minutes: 10));
      final manual = ref.state.isRefreshing;
      var displayed = false;
      var stale = false;
      return feedWithCache(
        () async {
          final snapshot = await cache.snapshot(key);
          if (snapshot == null || snapshot.result.items.isEmpty) return null;
          stale = !snapshot.fresh;
          displayed = true;
          return snapshot.result;
        },
        (result) => cache.write(key, result),
        () => repository.feed(
          category: args.category,
          sort: args.sort,
          query: args.query,
          page: args.page,
          onPartition: args == defaultReadingFeed ? (index, part) {
            if (!current() || part.items.isEmpty) return;
            cache.remember(readingPartitionKey(index), part);
            if (displayed) return;
            displayed = true;
            ref.state = AsyncData(ComicSearchResult(items: part.items, page: 1, totalPages: 1));
          } : null,
        ),
        isCurrent: current,
        shouldRefresh: () => manual || stale,
        // 随机推荐的顺序每次都可能不同。后台只更新下次要用的快照，不抢走正在浏览的列表。
        onRefresh: (fresh) {
          if (manual) ref.state = AsyncData(fresh);
        },
        onRefreshError: (error) => ref.state =
            AsyncError<ComicSearchResult>(error, StackTrace.current).copyWithPrevious(ref.state),
      );
    });

/// 阅读器的本地状态快照：进度与历史共用一次读盘。
///
/// 阅读器不是 Consumer、拿不到 ref，写盘后不会通知任何人；从阅读页跳出去
/// （详情 / 阅读器）再回来时由调用方 invalidate 它，书库进度与历史才会换新。
final readingStoreProvider =
    FutureProvider<ComicReaderState>((ref) => ComicReaderStore().load());

/// 阅读进度：复用阅读器已写入的 comic_reader.json，供书库卡片展示。
final readingProgressProvider = FutureProvider<Map<String, int>>((ref) async {
  final state = await ref.watch(readingStoreProvider.future);
  return state.progress;
});

/// 最近阅读记录：阅读页的「阅读历史」分区与书库的「继续阅读」都读它。
final readingHistoryProvider =
    FutureProvider<List<ComicHistoryEntry>>((ref) async {
  final state = await ref.watch(readingStoreProvider.future);
  return state.history;
});

final comicDetailProvider = FutureProvider.autoDispose.family<ComicDetailSnapshot, String>((ref, String id) {
  // 漫画列表 / 详情 / 浏览：用户在一本书里来回翻的间隔通常几分钟。
  keepAliveFor(ref, const Duration(minutes: 10));
  ref.watch(readingSourceTickProvider);
  final repository = ref.watch(comicRepositoryProvider);
  return ComicDetailSnapshot.load(
    id,
    cached: () => repository.cachedChapters(id),
    fresh: () => repository.detail(id),
  );
});
final _browseProvider = FutureProvider.autoDispose
    .family<ComicSearchResult, (String, int)>((ref, value) {
      // 漫画列表 / 详情 / 浏览：用户在一本书里来回翻的间隔通常几分钟。
      keepAliveFor(ref, const Duration(minutes: 10));
      ref.watch(readingSourceTickProvider);
      return ref.watch(comicRepositoryProvider).browse(value.$1, value.$2);
    });

class ComicExplorePage extends ConsumerWidget {
  const ComicExplorePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final home = ref.watch(comicHomeProvider);
    final mq = MediaQuery.sizeOf(context);
    final gutter = AppResponsive.gutterFor(mq.width);
    final gridCols = mq.width >= 1200 ? 6 : (mq.width >= 900 ? 5 : (mq.width >= 600 ? 4 : 3));
    return Scaffold(
      appBar: AppTopBar(
        // 影院沉浸式：顶栏透明，标题下放到内容区做成大标题。
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: permanentNavigationDrawer(context)
            ? null
            : PressScale(
                child: IconButton(
                  tooltip: l10n.navigationDrawer,
                  onPressed: openAppDrawer,
                  icon: const Icon(Symbols.menu_rounded),
                ),
              ),
        actions: [
          PressScale(
            child: IconButton(
              tooltip: l10n.comicBrowse,
              onPressed: () => context.push('/comics/browse'),
              icon: const Icon(Symbols.tune_rounded),
            ),
          ),
        ],
      ),
      body: home.when(
        loading: () => const Center(child: M3EContainedLoadingIndicator()),
        error: (error, _) => AppErrorView(
          error: error,
          onRetry: () => ref.invalidate(readingFeedProvider(defaultReadingFeed)),
        ),
        data: (feed) => RefreshIndicator(
          // 列表里已经有内容，下拉刷新失败时不该整页换错误态，弹提示就够。
          // Material 的 RefreshIndicator 没有 onError，异常要在这里自己接住。
          onRefresh: () async {
            try {
              await ref.read(comicHomeProvider.notifier).refresh();
            } catch (error) {
              if (!context.mounted) return;
              showAppErrorBar(
                context,
                error,
                onRetry: () =>
                    unawaited(ref.read(comicHomeProvider.notifier).refresh()),
              );
            }
          },
          child: CustomScrollView(
            dragStartBehavior: ScrollTuning.dragStartBehavior,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 2),
                  child: Text(
                    AppLocalizations.of(context)!.comicBadgeComic,
                    style: TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w700,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ),
              ),
              SliverToBoxAdapter(child: _Heading(title: l10n.trendingComics)),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 246,
                  child: CarouselView(
                    itemExtent: 160,
                    padding: EdgeInsets.symmetric(horizontal: gutter),
                    children: feed.trending
                        .map((comic) => ComicTile(comic: comic))
                        .toList(),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: _Heading(
                  title: l10n.latestComics,
                  action: () => context.push('/comics/browse'),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(gutter, 16, gutter, 16),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: gridCols,
                    childAspectRatio: .68,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 10,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, index) => ComicTile(comic: feed.latest[index]),
                    childCount: feed.latest.length,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ComicBrowseTarget {
  const ComicBrowseTarget(this.path, {this.type, this.label});
  final String path;
  final String? type;
  final String? label;
}

class ComicBrowsePage extends ConsumerStatefulWidget {
  const ComicBrowsePage({
    super.key,
    this.target = const ComicBrowseTarget('/comics'),
  });
  final ComicBrowseTarget target;

  @override
  ConsumerState<ComicBrowsePage> createState() => _ComicBrowsePageState();
}

class _ComicBrowsePageState extends ConsumerState<ComicBrowsePage> {
  /// 排序档位的原始标识。**不翻译**：它同时是路径映射的键，
  /// 翻译成英文后 `_pathForSort` 就匹配不到，点「Today」会退回默认路径。
  static const _sortRaw = ['最新', '本日熱門', '本週熱門', '所有熱門'];

  /// 筛选维度的原始标识，同样不翻译，与 `ComicBrowseTarget.type` 对齐。
  static const _dimensionRaw = ['社團', '分類', '語言', '作者', '標籤', '角色', '同人'];

  String _sortLabel(String raw, AppLocalizations l10n) => switch (raw) {
    '最新' => l10n.comicFilterLatest,
    '本日熱門' => l10n.comicFilterToday,
    '本週熱門' => l10n.comicFilterWeek,
    _ => l10n.comicFilterAllHot,
  };

  String _dimensionLabel(String raw, AppLocalizations l10n) => switch (raw) {
    '社團' => l10n.comicDimCircle,
    '分類' => l10n.comicDimCategory,
    '語言' => l10n.comicDimLanguage,
    '作者' => l10n.comicDimAuthor,
    '標籤' => l10n.comicDimTag,
    '角色' => l10n.comicDimCharacter,
    _ => l10n.comicDimParody,
  };

  /// 排序档位 → 路径后缀。用原始标识做键，与界面语言无关。
  String _pathForSort(String raw, String base) => switch (raw) {
    '本日熱門' => '$base/popular-today',
    '本週熱門' => '$base/popular-week',
    '所有熱門' => '$base/popular',
    _ => base,
  };

  late String _path = widget.target.path;
  var _page = 1;
  var _pageDirection = 0;
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final result = ref.watch(_browseProvider((_path, _page)));
    return Scaffold(
      appBar: AppTopBar(title: Text(l10n.comicBrowse)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: TextField(
              controller: _search,
              readOnly: true,
              decoration: InputDecoration(
                hintText: l10n.comicSearchUnavailable,
                prefixIcon: const Icon(Symbols.search_rounded),
                border: const OutlineInputBorder(),
              ),
            ),
          ),
          SizedBox(
            height: 58,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilterChip(
                    label: Text(l10n.comicSortTitle),
                    selected: _path != widget.target.path,
                    onSelected: (_) => _chooseFilter('sort', _sortRaw),
                  ),
                ),
                for (final raw in _dimensionRaw)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
                      label: Text(
                        raw == widget.target.type
                            ? '${_dimensionLabel(raw, l10n)}: ${widget.target.label}'
                            : _dimensionLabel(raw, l10n),
                      ),
                      selected: raw == widget.target.type,
                      onSelected: (_) => _chooseFilter(raw, const []),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: AppContentSwitcher(
              direction: _pageDirection,
              child: KeyedSubtree(
                key: ValueKey(
                  '$_path|$_page|${result.isLoading}|${result.hasError}|${result.valueOrNull?.items.length ?? 0}',
                ),
                child: result.when(
                  loading: () =>
                      const Center(child: M3EContainedLoadingIndicator()),
                  error: (error, _) => AppErrorView(
                    error: error,
                    onRetry: () => ref.invalidate(_browseProvider((_path, _page))),
                    onCloudflareVerified: () => _verifyCloudflare(
                      context,
                      error,
                      () => ref.invalidate(_browseProvider((_path, _page))),
                    ),
                  ),
                  data: (value) => Column(
                    children: [
                      Expanded(child: _ComicGrid(comics: value.items)),
                      _Pager(
                        page: value.page,
                        total: value.totalPages,
                        onChanged: (page) {
                          if (page == _page) return;
                          setState(() {
                            _pageDirection = page > _page ? 1 : -1;
                            _page = page;
                          });
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _chooseFilter(String name, List<String> values) async {
    final l10n = AppLocalizations.of(context)!;
    // 「全部」是界面文字，其余选项是源给的分类名（不翻译）。
    final choices = <(String?, String)>[
      if (name != 'sort') (null, l10n.all),
      if (name == 'sort')
        for (final raw in _sortRaw) (raw, _sortLabel(raw, l10n))
      else
        for (final value in values) (value, value),
    ];
    final selected = await showAppSheet<String?>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: choices
              .map(
                (choice) => ListTile(
                  title: Text(choice.$2),
                  onTap: () => Navigator.pop(context, choice.$1),
                ),
              )
              .toList(),
        ),
      ),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _pageDirection = 0;
      _path = name == 'sort'
          ? _pathForSort(selected, widget.target.path)
          : '${widget.target.path}?$name=${Uri.encodeComponent(selected)}';
      _page = 1;
    });
  }
}

/// go_router 重建页面时 state.extra 会丢，阅读器 builder 不能再用 `state.extra!`。
/// 跳转前按漫画 id 存一份，builder 里从 extra 取不到时回退到这里。
class ComicReaderPayload {
  static final Map<String, ComicDetail> _byId = <String, ComicDetail>{};
  static void put(ComicDetail comic) => _byId[comic.id] = comic;
  static ComicDetail? take(String? id) => id == null ? null : _byId[id];
}

/// 漫画页的缩放容器：捏合放大 / 拖动 / 双击复位。
///
/// 折叠引擎的滑动已关闭（`enableSwipe: false`），所以这里独占手势不会冲突。
/// 双击在放大状态下直接复位，避免用户放大后找不到退出的方式。
class _ZoomablePage extends StatefulWidget {
  const _ZoomablePage({required this.child});

  final Widget child;

  @override
  State<_ZoomablePage> createState() => _ZoomablePageState();
}

class _ZoomablePageState extends State<_ZoomablePage> {
  final _controller = TransformationController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 不挂 onDoubleTap：它会让单击等一个双击窗口（约 300ms），
    // 点击翻页会明显变慢。缩小回 1x 就是复位。
    return InteractiveViewer(
      transformationController: _controller,
      minScale: 1,
      maxScale: 4,
      panEnabled: true,
      scaleEnabled: true,
      child: widget.child,
    );
  }
}

/// 「点击区域」全屏编辑器（参考实现的交互：整屏分区，点区域选动作）。
class _TapZoneEditorPage extends StatefulWidget {
  const _TapZoneEditorPage({required this.initial});

  final List<int> initial;

  @override
  State<_TapZoneEditorPage> createState() => _TapZoneEditorPageState();
}

class _TapZoneEditorPageState extends State<_TapZoneEditorPage> {
  /// 触控区域的可选动作名（无 / 上一页 / 菜单 / 下一页），按语言取。
  List<String> get _labels => [
    AppLocalizations.of(context)!.comicNone,
    AppLocalizations.of(context)!.previousPage,
    AppLocalizations.of(context)!.comicMenu,
    AppLocalizations.of(context)!.nextPage,
  ];
  static const _defaults = [1, 2, 3, 1, 2, 3, 1, 2, 3];

  late List<int> _zones = widget.initial.length == 9
      ? [...widget.initial]
      : [..._defaults];

  Future<void> _editCell(int index) async {
    final selected = await showAppSheet<int>(
      context: context,
      builder: (sheetContext) => ColoredBox(
        // 深色底配白字：与原底部弹层一致，不用主题的 surface。
        color: const Color(0xFF1E1E22),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < _labels.length; i++)
                ListTile(
                  title: Text(_labels[i],
                      style: const TextStyle(color: Colors.white70)),
                  trailing: _zones[index] == i
                      ? const Icon(Symbols.check_rounded, color: Colors.white)
                      : null,
                  onTap: () => Navigator.pop(sheetContext, i),
                ),
            ],
          ),
        ),
      ),
    );
    if (selected == null || !mounted) return;
    setState(() => _zones[index] = selected);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // 透明底 + 很轻的遮罩，保留下面漫画的可读性（参考实现同款）。
      backgroundColor: Colors.transparent,
      body: ColoredBox(
        color: Colors.black.withValues(alpha: .28),
        child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      AppLocalizations.of(context)!.comicTapZoneHint,
                      style: TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                  ),
                  PressScale(child: IconButton(
                    onPressed: () => Navigator.pop(context, _zones),
                    icon: const Icon(Symbols.close_rounded, color: Colors.white),
                  )),
                ],
              ),
            ),
            Expanded(
              child: Column(
                children: [
                  for (var row = 0; row < 3; row++)
                    Expanded(
                      child: Row(
                        children: [
                          for (var col = 0; col < 3; col++)
                            Expanded(
                              child: GestureDetector(
                                onTap: () => _editCell(row * 3 + col),
                                child: Container(
                                  margin: const EdgeInsets.all(2),
                                  // 只留一格很淡的分区提示，不要黑底方块。
                                  decoration: BoxDecoration(
                                    border: Border.all(
                                        color: Colors.white24,
                                        width: 1),
                                  ),
                                  alignment: Alignment.center,
                                  // 胶囊标签（参考实现同款）：浅底深字、圆角全圆。
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 16, vertical: 7),
                                    decoration: BoxDecoration(
                                      color: Colors.white
                                          .withValues(alpha: .88),
                                      borderRadius:
                                          AppRadius.all(AppRadius.pill),
                                    ),
                                    child: Text(
                                      _labels[_zones[row * 3 + col]],
                                      style: const TextStyle(
                                          color: Color(0xFF1A1A1A),
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  PressScale(child: TextButton(
                    onPressed: () =>
                        setState(() => _zones = [..._defaults]),
                    child: Text(AppLocalizations.of(context)!.comicRestoreDefaults),
                  )),
                  Spacer(),
                  PressScale(child: FilledButton(
                    onPressed: () => Navigator.pop(context, _zones),
                    child: Text(AppLocalizations.of(context)!.comicDone),
                  )),
                ],
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }
}

/// 自动去白边的图片：解码后扫四边，用 drawImageRect 只画内容区。
class _TrimmedImage extends StatefulWidget {
  const _TrimmedImage({super.key, required this.image, this.onReady, this.fillHeight = false});

  final bool fillHeight;

  final ImageProvider image;
  final VoidCallback? onReady;

  @override
  State<_TrimmedImage> createState() => _TrimmedImageState();
}

class _TrimmedImageState extends State<_TrimmedImage> {
  ui.Image? _image;
  Rect? _src;
  ImageStream? _stream;
  ImageStreamListener? _listener;
  var _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final stream = widget.image.resolve(createLocalImageConfiguration(context));
    _stream = stream;
    _listener = ImageStreamListener((info, _) async {
      // 检测放在解码完成后，避免和首帧抢主线程；失败就按原图显示。
      Rect? src;
      try {
        src = await ImageTrim.detectContentRect(info.image);
      } catch (_) {
        src = null;
      }
      if (!mounted) {
        info.dispose();
        return;
      }
      _image?.dispose();
      setState(() {
        _image = info.image;
        _src = src;
      });
      widget.onReady?.call();
    });
    stream.addListener(_listener!);
  }

  @override
  void dispose() {
    final listener = _listener;
    if (listener != null) _stream?.removeListener(listener);
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    if (widget.fillHeight) {
      final ratio = image == null ? .7 :
          (_src?.width ?? image.width) / (_src?.height ?? image.height);
      return AspectRatio(
        aspectRatio: ratio,
        child: image == null ? null : CustomPaint(painter: _TrimmedImagePainter(image: image, src: _src)),
      );
    }
    if (image == null) return const SizedBox.expand();
    return CustomPaint(
      painter: _TrimmedImagePainter(image: image, src: _src),
      size: Size.infinite,
    );
  }
}

class _TrimmedImagePainter extends CustomPainter {
  const _TrimmedImagePainter({required this.image, required this.src});

  final ui.Image image;
  final Rect? src;

  @override
  void paint(Canvas canvas, Size size) {
    final source = src ??
        Rect.fromLTWH(
          0,
          0,
          image.width.toDouble(),
          image.height.toDouble(),
        );
    if (source.isEmpty || size.isEmpty) return;
    final scaleW = size.width / source.width;
    final scaleH = size.height / source.height;
    final scale = scaleW < scaleH ? scaleW : scaleH;
    final dst = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: source.width * scale,
      height: source.height * scale,
    );
    canvas.drawImageRect(
      image,
      source,
      dst,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(_TrimmedImagePainter old) =>
      old.image != image || old.src != src;
}

/// 阅读器的渲染分支（与 参考实现的 `ReadingMode` 一一对应）。
enum _GalleryKind {
  /// 折叠翻页（右左 / 左右 / 无动画）。
  flip,

  /// 消散：旧页淡出、新页淡入。
  dissolve,

  /// 拼页：整章所有页纵向连续滚动，页间零间距。
  continuous,

  /// 条漫：同样纵向滚动，但保留 8px 间距。
  longStrip,
  horizontal,
}

/// 计算阅读器的起始页。
///
/// 有章节 id 时**只认该章节自己的进度**；回退到漫画级 `progress` 会把上一章的
/// 页码带进新章节，新章节页数更少时会被 clamp 到最后一页
/// —— 这就是「点下一章直接跳到末页」的根因。
///
/// 只有拿不到 chapterId（单章/老数据）时才用漫画级进度。
@visibleForTesting
int resolveReaderStartPage({
  required Map<String, int> chapterProgress,
  required Map<String, int> progress,
  required String id,
  required String? chapterId,
  required int pageCount,
}) {
  final key = chapterId == null ? id : '$id:$chapterId';
  final saved = chapterProgress.containsKey(key)
      ? chapterProgress[key]!
      : (chapterId == null ? (progress[id] ?? 0) : 0);
  final last = pageCount > 0 ? pageCount - 1 : 0;
  return saved.clamp(0, last);
}

/// 打开阅读器的统一入口。
/// 阅读器是沉浸页，走 Flutter 原生 Navigator，不进 go_router 的路径栈：
/// `/comics/:id` 与 `/comics/:id/read` 同前缀，页面重建时会被路由匹配串到
/// 另一本漫画的详情页；原生路由只认当前传进来的 [comic]，pop 即回当前详情页。
Future<void> openComicReader(
  BuildContext context,
  ComicDetail comic, {
  bool replace = false,
  ComicArchive? archive,
  /// 强制从第 0 页开始（自动续章用）。
  /// 不传时按章节进度恢复；之前续章会落回「上次读到的那一页」，
  /// 看起来就是随机跳到某一页。
  bool startAtFirstPage = false,
}) async {
  final route = MaterialPageRoute<void>(
    builder: (_) => ComicReaderPage(
      comic: comic,
      archive: archive,
      startAtFirstPage: startAtFirstPage,
    ),
  );
  // 必须用 rootNavigator：从「缓存」页、书架、阅读 tab 打开时，最近的
  // Navigator 是 AppShell 的 branch——push 到那里会把阅读器套进外壳，
  // 顶部主导航（主页/新番/…/签到）一直留在屏幕上，沉浸页被压成一条。
  final navigator = Navigator.of(context, rootNavigator: true);
  if (replace) {
    await navigator.pushReplacement(route);
  } else {
    await navigator.push(route);
  }
}

/// 返回：能回退就 pop，--preview 直达（栈空）时回阅读分区。
/// 只写 maybePop 会出现「点了没反应」，只写 context.pop 在栈空时会抛。
void _popOrGoReading(BuildContext context) {
  final navigator = Navigator.of(context);
  if (navigator.canPop()) {
    navigator.pop();
  } else {
    context.go('/reading');
  }
}

/// Hero 上的返回胶囊：主导航占最顶 64，返回放在它下面（参考实现式）。
class _BackButton extends StatelessWidget {
  const _BackButton();

  @override
  Widget build(BuildContext context) {
    return InkAction(
      color: heroInkOf(context),
      onTap: () => _popOrGoReading(context),
      radius: AppRadius.pill,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: heroChipFillOf(context),
          borderRadius: AppRadius.all(AppRadius.pill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Symbols.arrow_back_rounded, size: 18),
            const SizedBox(width: 6),
            Text(AppLocalizations.of(context)!.comicBack,
                style: const TextStyle(fontSize: 13)),
          ],
        ),
      ),
    );
  }
}

class _DetailHero extends StatelessWidget {
  const _DetailHero({
    required this.comic,
    required this.gutter,
    required this.onRead,
    required this.onSave,
    required this.onCache,
    required this.onInfo,
    this.readLabel,
  });

  final ComicDetail comic;
  final double gutter;
  final VoidCallback onRead;
  final VoidCallback onSave;
  final VoidCallback onCache;
  final VoidCallback onInfo;
  final String? readLabel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final year = comic.year;
    final author = comic.author;
    final rating = comic.rating;
    final status = comic.status;
    return SizedBox(
      height: (MediaQuery.sizeOf(context).height * .58).clamp(320.0, 520.0),
      child: Stack(
        children: [
          Positioned.fill(
            child: HeroBannerBackdrop(
              imageUrl: comic.coverUrl,
              // 渐变终点取页面底色：底部平滑收进黑色内容区，不叠额外实色遮罩。
              background: heroScrimOf(context),
              alignment: Alignment.centerRight,
              fallback: ColoredBox(color: heroScrimOf(context)),
            ),
          ),
          Positioned(
            left: gutter,
            right: gutter,
            bottom: 32,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  child: AppCachedNetworkImage(
                    imageUrl: comic.coverUrl,
                    width: 180,
                    height: 270,
                    fit: BoxFit.cover,
                    faceFocus: true,
                    // 海报区宽度写死 180，不随窗口变，按它推导即可。
                    // 不给的话退回 1280 的兜底档，超采样 5.7 倍。
                    memCacheWidth: DecodeSize.forCard(
                      180,
                      MediaQuery.devicePixelRatioOf(context),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        comic.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 32,
                          fontWeight: FontWeight.w700,
                          // 原本是纯白字：亮色模式下改成墨色，暗色模式仍白。
                          color: heroInkOf(context),
                          height: 1.22,
                          // 白字压在深色封面上需要阴影；黑字在浅色封面不需要。
                          shadows: heroTitleShadowsOf(context),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          if (rating != null) _MetaChip(icon: Symbols.star_rounded, label: rating.toStringAsFixed(1)),
                          if (status != null) _MetaChip(icon: Symbols.schedule_rounded, label: _statusLabel(status, l10n)),
                          if (year != null) _MetaChip(icon: Symbols.calendar_month_rounded, label: '$year'),
                          if (author != null && author.isNotEmpty) _MetaChip(icon: Symbols.person_rounded, label: author),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          PressScale(
                            child: FilledButton.icon(
                              onPressed: onRead,
                              icon: const Icon(Symbols.menu_book_rounded),
                              label: Text(readLabel ?? l10n.read),
                              style: FilledButton.styleFrom(
                                backgroundColor: AppDesignTokens.accentOf(
                                  context,
                                ),
                                foregroundColor: AppDesignTokens.onAccentOf(
                                  context,
                                ),
                              ),
                            ),
                          ),
                          PressScale(
                            child: OutlinedButton.icon(
                              onPressed: onCache,
                              icon: Icon(Symbols.download_rounded),
                              label: Text(l10n.cache),
                              style: OutlinedButton.styleFrom(
                                // 原本白字白边：亮色模式反成墨色。
                                foregroundColor: heroInkOf(context),
                                side: BorderSide(
                                  color: heroInkOf(context)
                                      .withValues(alpha: .45),
                                ),
                              ),
                            ),
                          ),
                          PressScale(
                            child: IconButton(
                              onPressed: onSave,
                              icon: Icon(Symbols.bookmark_add_rounded),
                              color: heroInkOf(context),
                              tooltip: l10n.library,
                              style: IconButton.styleFrom(overlayColor: Colors.transparent),
                            ),
                          ),
                          PressScale(
                            child: IconButton(
                              onPressed: onInfo,
                              icon: Icon(Symbols.info_rounded),
                              color: heroInkOf(context),
                              tooltip: l10n.info,
                              style: IconButton.styleFrom(overlayColor: Colors.transparent),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // 返回胶囊压在 Hero 之上，放在最后才不会被背景图盖住。
          Positioned(
            left: 24,
            top: 80,
            child: _BackButton(),
          ),
        ],
      ),
    );
  }

  static String _statusLabel(String value, AppLocalizations l10n) =>
      switch (value) {
        'ongoing' => l10n.comicStatusOngoing,
        'completed' => l10n.comicStatusCompleted,
        'hiatus' => l10n.comicStatusHiatus,
        'cancelled' => l10n.comicStatusCancelled,
        _ => value,
      };
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: heroChipFillOf(context),
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 胶囊底是「深色深灰 / 浅色纯白」，文字跟着反色。
          Icon(icon, size: 14, color: heroInkOf(context)),
          const SizedBox(width: 4),
          Text(label,
              style: TextStyle(fontSize: 12, color: heroInkOf(context))),
        ],
      ),
    );
  }
}

class ComicDetailPage extends ConsumerWidget {
  const ComicDetailPage({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref
        .watch(comicDetailProvider(id))
        .when(
          // 加载态也挂主导航：数据态是 `glassScrollEdgeAppBar(AppTopNavBar(overlay: true))`，
          // 加载时整页只有一个转圈的话，用户既看不到顶栏、也没有返回入口 ——
          // 数据到达时顶栏突然出现，页面结构整体跳变。
          loading: () => Scaffold(
            appBar: glassScrollEdgeAppBar(
              PreferredSize(
                preferredSize: const Size.fromHeight(64),
                child: AppTopNavBar(overlay: true),
              ),
            ),
            body: const Center(child: M3EContainedLoadingIndicator()),
          ),
          error: (error, _) => Scaffold(
            appBar: AppTopBar(),
            body: AppErrorView(
              error: error,
              onRetry: () => ref.invalidate(comicDetailProvider(id)),
              onCloudflareVerified: () => _verifyCloudflare(
                context,
                error,
                () => ref.invalidate(comicDetailProvider(id)),
              ),
            ),
          ),
          // 有快照时先交快照：目录立刻能点，标题与封面等网络回来再补上。
          data: (snapshot) => _ComicDetail(comic: snapshot.detail),
        );
  }
}

class _ComicDetail extends ConsumerStatefulWidget {
  const _ComicDetail({required this.comic});
  final ComicDetail comic;

  @override
  ConsumerState<_ComicDetail> createState() => _ComicDetailState();
}

/// 来源面板：显示真实当前源与已加载源个数，不再写死某个站点。
class _SourcePanel extends StatelessWidget {
  const _SourcePanel({required this.chapterCount});

  final int chapterCount;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ComicSourceManager.instance,
      builder: (context, _) {
        final manager = ComicSourceManager.instance;
        final name = manager.active?.name ?? '未选择数据源';
        final total = manager.readingSourceCount;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: heroCardDecorationOf(context, borderRadius: AppRadius.all(AppRadius.lg)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(AppLocalizations.of(context)!.comicSourceWord, style: Theme.of(context).textTheme.titleMedium),
              Spacer(),
              Text(AppLocalizations.of(context)!.comicCurrentSource, style: TextStyle(fontSize: 12, color: heroInkSubtleOf(context))),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: AppDesignTokens.accentOf(context), borderRadius: AppRadius.all(AppRadius.sm)),
                child: Center(
                  child: Text(
                    name.isEmpty ? '?' : name.substring(0, 1),
                    style: TextStyle(
                        color: AppDesignTokens.onAccentOf(context),
                        fontWeight: FontWeight.w700,
                        fontSize: 13),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: heroInkOf(context), fontWeight: FontWeight.w700)),
                    Text(AppLocalizations.of(context)!.comicChapterCount(chapterCount),
                        style: TextStyle(
                            color: heroInkSubtleOf(context), fontSize: 12)),
                    Text(AppLocalizations.of(context)!.comicSourcesLoaded(total),
                        style: TextStyle(
                            color: heroInkSubtleOf(context), fontSize: 11)),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
      },
    );
  }
}

class _ComicDetailState extends ConsumerState<_ComicDetail> {
  // 简介与标签各自展开，互不牵连：一个按钮只管一个区块。
  var _descExpanded = false;
  var _tagsExpanded = false;
  var _chaptersExpanded = false;
  // 只翻转目录展示，不动 comic.chapters，阅读器的上一章/下一章仍按升序。
  var _ascending = true;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    final comic = widget.comic;
    final gutter = AppResponsive.gutterFor(MediaQuery.sizeOf(context).width);
    final id = comic.id;
    final card = ComicCard(id: id, title: comic.title, coverUrl: comic.coverUrl);
    final wide = MediaQuery.sizeOf(context).width >= 1100;
    final chapterCount = comic.chapters.length;
    final readerSnapshot = ref.watch(readingStoreProvider).valueOrNull;
    final lastHistory = readerSnapshot?.history
        .where((entry) => entry.id == id)
        .firstOrNull;
    final lastChapterId = lastHistory?.chapterId;
    final lastChapter = lastChapterId == null
        ? null
        : comic.chapters
              .where((chapter) => chapter.id == lastChapterId)
              .firstOrNull;
    final cachedChapterIds = <String>{
      for (final record in ComicDownloadStore.instance.records)
        if (record.comicId == id &&
            record.status == DownloadStatus.completed &&
            record.chapterId != null)
          record.chapterId!,
    };
    final continueLabel = lastChapter != null
        ? (isEn
              ? 'Continue · ${lastChapter.title.isNotEmpty ? lastChapter.title : 'Ch. ${lastChapter.number}'}'
              : '继续阅读 · ${lastChapter.title.isNotEmpty ? lastChapter.title : '第 ${lastChapter.number} 话'}')
        : (lastHistory != null && lastHistory.page > 0
              ? (isEn
                    ? 'Continue · P.${lastHistory.page + 1}'
                    : '继续阅读 · 第 ${lastHistory.page + 1} 页')
              : null);
    final orderedChapters =
        _ascending ? comic.chapters : comic.chapters.reversed.toList();
    final visibleChapters = _chaptersExpanded
        ? orderedChapters
        : orderedChapters.take(60);
    // 短胶囊目录：整行 ListTile 太占空间，序号 + 标题一枚胶囊即可；标注「上次读到」与「已缓存」。
    final accent = AppDesignTokens.accentOf(context);
    final chapterCards = visibleChapters
        .map(
          (chapter) {
            final isLastRead = chapter.id == lastChapterId;
            final isCached = cachedChapterIds.contains(chapter.id);
            return InkAction(
              color: isLastRead ? accent : heroInkOf(context),
              radius: AppRadius.pill,
              onTap: () => _openChapter(context, comic, chapter),
              child: Container(
                width: 220,
                height: 42,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: heroCardDecorationOf(
                  context,
                  borderRadius: AppRadius.all(AppRadius.pill),
                ).copyWith(
                  border: isLastRead
                      ? Border.all(color: accent, width: 1.4)
                      : null,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 22,
                      height: 22,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: isLastRead ? .32 : .22),
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        chapter.number.isEmpty ? '–' : chapter.number,
                        style: const TextStyle(fontSize: 10),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        chapter.title.isEmpty
                            ? '第 ${chapter.number} 章'
                            : chapter.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: isLastRead
                              ? FontWeight.w700
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                    if (isLastRead)
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Icon(
                          Symbols.history_rounded,
                          size: 14,
                          color: accent,
                        ),
                      ),
                    if (isCached)
                      const Padding(
                        padding: EdgeInsets.only(left: 4),
                        child: Icon(
                          Symbols.check_circle_rounded,
                          size: 14,
                          color: Colors.greenAccent,
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        )
        .toList();
    // 简介 + 标签作为左栏：宽屏把来源卡放到它们右边，目录才能整行铺开。
    final intro = <Widget>[
    if (comic.description != null && comic.description!.isNotEmpty) ...[
      Text(AppLocalizations.of(context)!.comicSynopsis, style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      Text(
        comic.description!,
        maxLines: _descExpanded ? 40 : 4,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 13, height: 1.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
      Align(
        alignment: Alignment.centerRight,
        child: PressScale(child: TextButton(
          onPressed: () => setState(() => _descExpanded = !_descExpanded),
          child: Text(_descExpanded ? AppLocalizations.of(context)!.comicCollapseSynopsis : AppLocalizations.of(context)!.comicExpandSynopsis),
        )),
      ),
      SizedBox(height: 10),
    ],
    if (comic.tags.isNotEmpty) ...[
      Row(
        children: [
          Text(l10n.tags, style: Theme.of(context).textTheme.titleMedium),
          const Spacer(),
          if (comic.tags.length > 12)
            PressScale(child: TextButton(
              onPressed: () => setState(() => _tagsExpanded = !_tagsExpanded),
              child: Text(
                _tagsExpanded
                    ? AppLocalizations.of(context)!.comicCollapse
                    : '展开全部（${comic.tags.length}）',
                style: const TextStyle(fontSize: 12),
              ),
            )),
        ],
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: comic.tags
            .take(_tagsExpanded ? comic.tags.length : 12)
            .map(
              (tag) => ActionChip(
                label: Text(tag.name),
                onPressed: () => context.push(
                  '/comics/browse',
                  extra: ComicBrowseTarget(tag.path, type: tag.type, label: tag.name),
                ),
              ),
            )
            .toList(),
      ),
      const SizedBox(height: 16),
    ],
    ];

    return Scaffold(
      // Hero 渐变的终点与内容区同源，底部才不会像被裁掉一条。
      backgroundColor: heroScrimOf(context),
      extendBodyBehindAppBar: true,
      // 根路由页面没有 AppShell，主导航自己浮在 Hero 上（参考实现式）；
      // 不带 navigationShell 时 AppTopNavBar 用 context.go 兜底跳转。
      appBar: glassScrollEdgeAppBar(
        PreferredSize(
          preferredSize: const Size.fromHeight(64),
          child: AppTopNavBar(overlay: true),
        ),
      ),
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          _DetailHero(
            comic: comic,
            gutter: gutter,
            readLabel: continueLabel,
            onRead: () => lastChapter != null
                ? _openChapter(context, comic, lastChapter)
                : _readFirstChapter(context, comic),
            onSave: () => _save(card),
            onCache: () => comic.chapters.length > 1
                ? _cacheSelectedChapters(comic, cachedChapterIds)
                : _cache(comic),
            onInfo: () => _info(comic),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(gutter, 16, gutter, 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: heroCardDecorationOf(
                    context,
                    borderRadius: AppRadius.all(AppRadius.lg),
                  ),
                  child: wide
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: intro,
                              ),
                            ),
                            const SizedBox(width: 16),
                            SizedBox(
                              width: 280,
                              child: _SourcePanel(chapterCount: chapterCount),
                            ),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ...intro,
                            const SizedBox(height: 8),
                            _SourcePanel(chapterCount: chapterCount),
                          ],
                        ),
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: heroCardDecorationOf(
                    context,
                    borderRadius: AppRadius.all(AppRadius.lg),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              l10n.chapter,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                          if (chapterCount > 0)
                            Text(
                              AppLocalizations.of(context)!.comicChapterCount(chapterCount),
                              style: TextStyle(
                                fontSize: 12,
                                color: Theme.of(context).colorScheme.onSurfaceVariant,
                              ),
                            ),
                          const SizedBox(width: 8),
                          InkAction(
                            color: heroInkSubtleOf(context),
                            radius: AppRadius.pill,
                            onTap: () => setState(() => _ascending = !_ascending),
                            child: Container(
                              height: 30,
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              decoration: heroCardDecorationOf(
                                context,
                                borderRadius: AppRadius.all(AppRadius.pill),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  AnimatedRotation(
                                    turns: _ascending ? 0 : .5,
                                    duration: motionDuration(context, AppMotion.brief),
                                    curve: AppMotion.settle,
                                    child: const Icon(Symbols.arrow_upward_rounded, size: 14),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    _ascending ? l10n.comicOrderAsc : l10n.comicOrderDesc,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (chapterCards.isEmpty)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Symbols.article_rounded),
                          title: Text(l10n.chapterOne),
                          trailing: Text(l10n.pageCount(comic.pageCount)),
                          onTap: () => _readFirstChapter(context, comic),
                        )
                      else ...[
                        Wrap(spacing: 10, runSpacing: 10, children: chapterCards),
                        if (chapterCount > 60) ...[
                          const SizedBox(height: 12),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: PressScale(
                              child: TextButton(
                                onPressed: () => setState(
                                  () => _chaptersExpanded = !_chaptersExpanded,
                                ),
                                child: Text(
                                  _chaptersExpanded
                                      ? l10n.comicCollapse
                                      : '${l10n.comicExpandSynopsis} ($chapterCount)',
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Hero「阅读」按钮：参考实现 详情数据不带分页图，
  /// 直接 openComicReader 会拿到空 imageUrls 显示加载失败；
  /// 这里先按第一章 id 取图再进阅读器。
  Future<void> _readFirstChapter(BuildContext context, ComicDetail comic) async {
    if (comic.imageUrls.isNotEmpty || comic.chapters.isEmpty) {
      await openComicReader(context, comic);
      return;
    }
    await _openChapter(context, comic, comic.chapters.first);
  }

  /// 点章节时按 chapterId 取该章分页图，复用同一份元数据进阅读器。
  Future<void> _openChapter(BuildContext context, ComicDetail comic, ComicChapter chapter) async {
    final l10n = AppLocalizations.of(context)!;
    showAppToast(context, l10n.comicLoadingChapters, icon: Symbols.menu_book_rounded);
    try {
      final images = await ref.read(comicRepositoryProvider).chapterImages(chapter.id);
      final detail = comic.copyWith(
        imageUrls: images,
        pageCount: images.length,
        currentChapterId: chapter.id,
      );
      if (!mounted || !context.mounted) return;
      await openComicReader(context, detail);
      if (mounted) ref.invalidate(readingStoreProvider);
    } catch (error) {
      if (!mounted || !context.mounted) return;
      // 没选源、源不支持或源报错时把原因直接说出来，不吞成一句「加载失败」。
      showAppToast(
        context,
        error is ComicSourceException ? error.message : l10n.comicChapterFailedRetry,
        icon: Symbols.error_rounded,
      );
    }
  }

  Future<void> _save(ComicCard card) async {
    final l10n = AppLocalizations.of(context)!;
    final favorite = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.addToLibrary),
        actions: [
          PressScale(
            child: TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l10n.watchLater),
            ),
          ),
          PressScale(
            child: FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.favoriteVideos),
            ),
          ),
        ],
      ),
    );
    if (favorite == null) return;
    if (favorite) {
      await ref.read(comicLibraryProvider.notifier).setFavorite(card, true);
    }
    if (!favorite) {
      await ref.read(comicLibraryProvider.notifier).setWatchLater(card, true);
    }
  }

  /// 多章节漫画批量选章缓存：支持全选、仅选未缓存与单章勾选，后台依次下载并实时写入下载页。
  Future<void> _cacheSelectedChapters(
    ComicDetail comic,
    Set<String> cachedIds,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    final selected = <String>{
      for (final ch in comic.chapters)
        if (!cachedIds.contains(ch.id)) ch.id,
    };
    if (selected.isEmpty && comic.chapters.isNotEmpty) {
      selected.add(comic.chapters.first.id);
    }
    final picked = await showAppDialog<List<ComicChapter>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialog) {
          final maxHeight = (MediaQuery.sizeOf(dialogContext).height * 0.56)
              .clamp(220.0, 480.0);
          return AlertDialog(
            title: Row(
              children: [
                Text(
                  isEn
                      ? 'Batch cache (${selected.length}/${comic.chapters.length})'
                      : '批量选章缓存（已选 ${selected.length}/${comic.chapters.length}）',
                ),
              ],
            ),
            content: SizedBox(
              width: AppResponsive.scaled(dialogContext, 480).clamp(
                0.0,
                AppResponsive.contentWidthFor(
                  MediaQuery.sizeOf(dialogContext).width,
                ),
              ),
              height: maxHeight,
              child: Column(
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      ActionChip(
                        label: Text(isEn ? 'Select all' : '全选'),
                        onPressed: () => setDialog(() {
                          selected
                            ..clear()
                            ..addAll(comic.chapters.map((c) => c.id));
                        }),
                      ),
                      ActionChip(
                        label: Text(isEn ? 'Uncached only' : '仅选未缓存'),
                        onPressed: () => setDialog(() {
                          selected
                            ..clear()
                            ..addAll(
                              comic.chapters
                                  .where((c) => !cachedIds.contains(c.id))
                                  .map((c) => c.id),
                            );
                        }),
                      ),
                      ActionChip(
                        label: Text(l10n.clear),
                        onPressed: () => setDialog(selected.clear),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.builder(
                      itemCount: comic.chapters.length,
                      itemBuilder: (_, index) {
                        final ch = comic.chapters[index];
                        final checked = selected.contains(ch.id);
                        final cached = cachedIds.contains(ch.id);
                        final label = ch.title.isEmpty
                            ? '第 ${ch.number} 章'
                            : ch.title;
                        return CheckboxListTile(
                          dense: true,
                          value: checked,
                          onChanged: (v) => setDialog(() {
                            if (v == true) {
                              selected.add(ch.id);
                            } else {
                              selected.remove(ch.id);
                            }
                          }),
                          title: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          secondary: cached
                              ? const Icon(
                                  Symbols.check_circle_rounded,
                                  size: 18,
                                  color: Colors.greenAccent,
                                )
                              : null,
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              PressScale(
                child: TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(l10n.cancel),
                ),
              ),
              PressScale(
                child: FilledButton(
                  onPressed: selected.isEmpty
                      ? null
                      : () => Navigator.pop(
                          dialogContext,
                          comic.chapters
                              .where((c) => selected.contains(c.id))
                              .toList(growable: false),
                        ),
                  child: Text(
                    isEn
                        ? 'Download (${selected.length})'
                        : '开始缓存 (${selected.length})',
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    showAppToast(
      context,
      isEn
          ? 'Queued ${picked.length} chapters for download'
          : '已加入 ${picked.length} 个章节到后台缓存队列',
      icon: Symbols.download_rounded,
    );
    final repo = ref.read(comicRepositoryProvider);
    final store = ComicDownloadStore.instance;
    unawaited(() async {
      for (final ch in picked) {
        final recordId = await store.start(
          comic.copyWith(currentChapterId: ch.id),
        );
        try {
          final images = await repo.chapterImages(ch.id);
          if (images.isEmpty) {
            await store.fail(recordId, l10n.comicChapterNoImages);
            continue;
          }
          final detail = comic.copyWith(
            imageUrls: images,
            pageCount: images.length,
            currentChapterId: ch.id,
          );
          final result = await ComicDownloadService.instance.downloadChapter(
            detail,
            onProgress: (done, total) => store.progress(recordId, done, total),
          );
          if (result.ok) {
            await store.complete(
              recordId,
              result.savedCount,
              result.directory ?? '',
            );
          } else {
            await store.fail(
              recordId,
              result.error ?? l10n.comicDownloadFailed,
            );
          }
        } catch (error) {
          await store.fail(recordId, describeError(error));
        }
      }
      if (mounted) setState(() {});
    }());
  }

  Future<void> _cache(ComicDetail comic) async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.cache),
        content: Text(l10n.cacheComicConfirmation),
        actions: [
          PressScale(
            child: TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l10n.cancel),
            ),
          ),
          PressScale(
            child: FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.confirm),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final category = await _chooseCategory();
    if (category == null || !mounted) return;
    // 先登记再取图：取图失败、章节没图这些前置失败，也要在下载页
    // 留下一条带原因的失败记录，而不是只弹一下 SnackBar 就没了踪影。
    final store = ComicDownloadStore.instance;
    final String recordId;
    try {
      recordId = await store.startArchive(comic);
    } on StateError catch (error) {
      if (!mounted) return;
      showAppToast(context, error.message, icon: Symbols.error_rounded);
      return;
    }
    try {
      // 参考实现 详情不带分页图：与「阅读」同一条取图路径，先取第一章再缓存。
      // 空 imageUrls 直接进 cache() 曾产出空归档还弹「完成」，用户哪里都找不到内容。
      var detail = comic;
      if (detail.imageUrls.isEmpty && detail.chapters.isNotEmpty) {
        final images = await ref
            .read(comicRepositoryProvider)
            .chapterImages(detail.chapters.first.id);
        detail = detail.copyWith(
          imageUrls: images,
          pageCount: images.length,
          currentChapterId: detail.chapters.first.id,
        );
      }
      if (detail.imageUrls.isEmpty) {
        throw StateError(l10n.comicChapterNoImages);
      }
      await ref
          .read(comicCacheProvider.notifier)
          .cache(detail, category: category, recordId: recordId);
    } catch (error) {
      // cache() 自己会登记失败；取图阶段的前置失败在这里补登记。
      if (!store.records.any((record) =>
          record.id == recordId && record.status == DownloadStatus.failed)) {
        await store.fail(recordId, describeError(error));
      }
      if (mounted) {
        showAppToast(context, describeError(error), icon: Symbols.error_rounded);
      }
      return;
    }
    if (mounted) {
      showAppToast(context, l10n.completed, icon: Symbols.check_circle_rounded);
    }
  }

  Future<String?> _chooseCategory() async {
    final existing = await ref.read(comicCacheProvider.notifier).categories();
    // 读分类是异步的：回来时页面可能已经被关掉，再弹对话框会挂在失效的 context 上。
    if (!mounted) return null;
    final l10n = AppLocalizations.of(context)!;
    return showAppDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.cacheCategory),
        content: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: existing
              .map(
                (category) => ActionChip(
                  label: Text(category),
                  onPressed: () => Navigator.pop(context, category),
                ),
              )
              .toList(),
        ),
        actions: [
          PressScale(
            child: TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.cancel),
            ),
          ),
        ],
      ),
    );
  }

  void _info(ComicDetail comic) => showAppSheet<void>(
    context: context,
    builder: (context) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          ListTile(
            title: Text(comic.title),
            onTap: () => Clipboard.setData(ClipboardData(text: comic.title)),
          ),
          ListTile(
            title: Text(comic.description ?? ''),
            onTap: () =>
                Clipboard.setData(ClipboardData(text: comic.description ?? '')),
          ),
        ],
      ),
    ),
  );
}

/// 参考实现式底部工具：图标 + 文字，禁用态统一压到 38% 白。
class _ReaderTool extends StatelessWidget {
  const _ReaderTool({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final compact =
        MediaQuery.sizeOf(context).width < AppResponsive.scaled(context, 560);
    return Tooltip(
      message: label,
      child: InkAction(
        color: enabled ? Colors.white : Colors.white38,
        hoverColor: AppDesignTokens.accentOnDarkOf(context),
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20),
              if (!compact) ...[
                const SizedBox(width: 6),
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class ComicReaderPage extends StatefulWidget {
  const ComicReaderPage({
    super.key,
    required this.comic,
    this.startAtFirstPage = false,
    this.archive,
    this.readerStore,
  });
  final ComicArchive? archive;
  final ComicReaderStore? readerStore;
  final ComicDetail comic;

  /// 打开时忽略已有进度，直接从第 0 页开始（自动续章用）。
  final bool startAtFirstPage;

  @override
  State<ComicReaderPage> createState() => _ComicReaderPageState();
}

class _ComicReaderPageState extends State<ComicReaderPage>
    with SingleTickerProviderStateMixin {
  var _page = 0;
  var _controls = true;
  var _mode = 0;
  bool _rightToLeft = false;
  bool _showToolbar = true;
  int _stripRevision = 0;
  int? _scrubPage;
  bool get _horizontal => _mode == 6;
  var _pageEffect = 0;
  var _doubleSpread = false;
  var _prefetchCount = 3;
  var _independent = false;
  var _tapTurn = true;
  var _swipeTurn = true;
  var _showStatusBar = true;
  var _pagePadding = 16.0;
  var _spreadGap = 10.0;
  var _turnLevel = 1;
  var _background = Colors.black;
  // 对齐 参考实现 阅读设置的三个开关：墨水屏 / 反向点击 / 音量键翻页。
  var _inkScreen = false;
  var _reverseTap = false;
  var _volumeKeyTurn = false;
  // 单手模式：左侧点击也当下一页（参考实现 操作 tab）。
  var _singleHand = false;
  var _headerLeft = 16.0;
  var _headerRight = 16.0;
  var _headerTop = 8.0;
  var _footerLeft = 16.0;
  var _footerRight = 16.0;
  var _footerBottom = 4.0;
  var _tapZones = const [1, 2, 3, 1, 2, 3, 1, 2, 3];
  var _keepScreenOn = false;
  var _trimEdges = false;
  var _stripWidthPercent = 65;
  var _downloading = false;
  var _zoomScale = 1.0;
  var _zoomHudVisible = false;
  var _isFullscreen = false;
  Timer? _zoomHudTimer;
  DateTime _lastWheelTurnAt = DateTime.fromMillisecondsSinceEpoch(0);
  ComicReaderState? _cachedReaderState;
  final ScrollController _stripScrollController = ScrollController();
  final Set<String> _prefetchedKeys = <String>{};
  // 当前实际使用的漫画详情。下载过本地的章节会把 imageUrls 换成磁盘路径。
  late ComicDetail _comic;
  ComicArchive? _archive;

  /// 下载当前章节：逐页拉图、**存盘前用 TrimService 去白边**，然后写成本地 JPG。
  /// 这就是 参考实现「漫画下载去白边」的落点。
  Future<void> _downloadChapter() async {
    if (_downloading) return;
    setState(() => _downloading = true);
    final l10n = AppLocalizations.of(context)!;
    final store = ComicDownloadStore.instance;
    final recordId = await store.start(_comic);
    if (mounted) {
      showAppToast(
        context,
        l10n.comicDownloadStarting,
        icon: Symbols.download_rounded,
      );
    }
    final result = await ComicDownloadService.instance.downloadChapter(
      _comic,
      onProgress: (done, total) {
        store.progress(recordId, done, total);
        if (!mounted || (done % 5 != 0 && done != total)) return;
        showAppToast(
          context,
          l10n.comicDownloadingProgress('$done', '$total'),
          icon: Symbols.download_rounded,
        );
      },
    );
    if (result.ok) {
      await store.complete(recordId, result.savedCount, result.directory ?? '');
    } else {
      await store.fail(recordId, result.error ?? l10n.comicDownloadFailed);
    }
    if (!mounted) return;
    setState(() => _downloading = false);
    showAppToast(
      context,
      result.ok
          ? '已下载 ${result.savedCount} 页'
          : (result.error ?? l10n.comicDownloadFailed),
      icon: result.ok ? Symbols.check_circle_rounded : Symbols.error_rounded,
    );
  }

  /// 实际渲染分支。
  ///
  /// 之前 `_mode` / `_pageEffect` / `_doubleSpread` 散落在 build、_change、
  /// 续章判定里各判一次，条件一多就互相打架（拼页抢双页、双页抢条漫）。
  /// 这里按 参考实现的做法收敛成单一判定，渲染只认它。
  _GalleryKind get _galleryKind {
    if (_horizontal) return _GalleryKind.horizontal;
    if (_pageEffect == 4) return _GalleryKind.continuous; // 拼页
    if (_mode == 4 || _mode == 5) return _GalleryKind.longStrip; // 条漫
    if (_pageEffect == 2) return _GalleryKind.dissolve; // 消散
    return _GalleryKind.flip; // 折叠 / 无动画
  }

  /// 音量键与桌面全套快捷键（方向键、翻页键、Space、Esc、F11、缩放 +/-/0、M 控栏）。
  bool _onVolumeKey(KeyEvent event) {
    if (!_ready || !mounted || ModalRoute.of(context)?.isCurrent != true ||
        event is! KeyDownEvent && event is! KeyRepeatEvent ||
        _comic.imageUrls.isEmpty) return false;
    final key = event.logicalKey;
    final kind = _galleryKind;
    final scrollMode =
        kind == _GalleryKind.continuous || kind == _GalleryKind.longStrip;

    if (event is KeyDownEvent) {
      if (key == LogicalKeyboardKey.escape) {
        if (_zoomScale > 1.05) {
          _setZoomScale(1.0);
          return true;
        }
        if (_isFullscreen) {
          _toggleFullscreen();
          return true;
        }
        Navigator.of(context).maybePop();
        return true;
      }
      if (key == LogicalKeyboardKey.f11) {
        _toggleFullscreen();
        return true;
      }
      if (key == LogicalKeyboardKey.keyM) {
        setState(() => _controls = !_controls);
        return true;
      }
      if (key == LogicalKeyboardKey.digit0 ||
          key == LogicalKeyboardKey.numpad0) {
        _setZoomScale(1.0);
        return true;
      }
      if (key == LogicalKeyboardKey.equal ||
          key == LogicalKeyboardKey.add ||
          key == LogicalKeyboardKey.numpadAdd) {
        _setZoomScale(_zoomScale + 0.25);
        return true;
      }
      if (key == LogicalKeyboardKey.minus ||
          key == LogicalKeyboardKey.numpadSubtract) {
        _setZoomScale(_zoomScale - 0.25);
        return true;
      }
    }

    if (key == LogicalKeyboardKey.space) {
      final reverse = HardwareKeyboard.instance.isShiftPressed;
      if (scrollMode) {
        _scrollStripByViewport(reverse ? -0.8 : 0.8);
      } else {
        _change(reverse ? -1 : 1);
      }
      return true;
    }

    // 所有分页模式（含仿真翻页 / 消散 / 无动画 / 横向连续）统一响应方向键与翻页键。
    if (!scrollMode) {
      if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight) {
        _change((key == LogicalKeyboardKey.arrowRight) != _rightToLeft ? 1 : -1);
        return true;
      }
      if (key == LogicalKeyboardKey.pageDown || key == LogicalKeyboardKey.pageUp) {
        _change(key == LogicalKeyboardKey.pageDown ? 1 : -1);
        return true;
      }
    } else if (key == LogicalKeyboardKey.pageDown ||
        key == LogicalKeyboardKey.pageUp) {
      _scrollStripByViewport(key == LogicalKeyboardKey.pageDown ? 0.85 : -0.85);
      return true;
    }
    if (!_volumeKeyTurn || event is! KeyDownEvent) return false;
    if (event.logicalKey == LogicalKeyboardKey.audioVolumeDown) {
      _change(1);
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.audioVolumeUp) {
      _change(-1);
      return true;
    }
    return false;
  }

  void _toggleFullscreen() {
    final next = !_isFullscreen;
    setState(() => _isFullscreen = next);
    unawaited(WindowChrome.setFullscreen(next));
  }

  void _setZoomScale(double target) {
    final next = (target * 4).round() / 4;
    final clamped = next.clamp(1.0, 4.0).toDouble();
    if ((clamped - _zoomScale).abs() < 0.01 && !_zoomHudVisible) return;
    _zoomHudTimer?.cancel();
    setState(() {
      _zoomScale = clamped;
      _zoomHudVisible = true;
    });
    _zoomHudTimer = Timer(const Duration(seconds: 1), () {
      if (mounted) setState(() => _zoomHudVisible = false);
    });
  }

  void _scrollStripByViewport(double factor) {
    if (!_stripScrollController.hasClients) return;
    final pos = _stripScrollController.position;
    if (!pos.hasContentDimensions) return;
    final target = (pos.pixels + pos.viewportDimension * factor).clamp(
      0.0,
      pos.maxScrollExtent,
    );
    unawaited(
      _stripScrollController.animateTo(
        target,
        duration: motionDuration(context, AppMotion.standard),
        curve: AppMotion.settle,
      ),
    );
  }

  void _handlePointerSignal(PointerSignalEvent event, bool scrollMode) {
    if (event is! PointerScrollEvent || !_ready || _comic.imageUrls.isEmpty) {
      return;
    }
    final dy = event.scrollDelta.dy;
    if (dy.abs() < 0.5) return;
    // Ctrl + 滚轮：平滑缩放漫画画布（1.0x ~ 4.0x）。
    if (HardwareKeyboard.instance.isControlPressed) {
      _setZoomScale(_zoomScale + (dy < 0 ? 0.25 : -0.25));
      return;
    }
    // 分页/仿真模式下（且未放大）支持节流桌面滚轮翻页；
    // 横向连续模式由 ComicHorizontalStrip._wheel 独占平滑滚动，避免外层硬切重建。
    if (!scrollMode && !_horizontal && _zoomScale <= 1.05) {
      final now = DateTime.now();
      if (now.difference(_lastWheelTurnAt) < AppMotion.brief) return;
      _lastWheelTurnAt = now;
      _change(dy > 0 ? 1 : -1);
    }
  }

  /// 翻页时长不走 motionDuration：系统「减少动画」时它会归零，
  /// 翻页会退化成瞬间切换，用户以为没翻页。这里用固定语义档位。
  Duration get _turnDuration => switch (_turnLevel) {
        0 => AppMotion.standard,
        2 => AppMotion.showcase,
        _ => AppMotion.page,
      };

  /// 双页模式实际是否生效。
  ///
  /// 参考实现的规则：双页开关只是用户偏好，拼页（纵向连续滚动）下自动不生效，
  /// 切回分页动效时恢复。这样阅读模式可以自由切换，开关也不会被强行改掉。
  bool get _effectiveDoubleSpread => _doubleSpread && _pageEffect != 4 && !_horizontal;

  /// 纸张折叠专用时长。
  ///
  /// 通用的 400ms（AppMotion.page）放在折叠翻页上太快——折角还没铺开就结束了，
  /// 观感像「刷一下换页」。实体书翻一页大约 0.6s，慢档给到 0.8s。
  /// 三档直接取 M3 官方 token（450/600/800ms）：AppMotion 没收这几个别名，
  /// 用 Durations 不是裸字面量，动效守卫放行，档位差也保得住。
  Duration get _flipDuration => switch (_turnLevel) {
        0 => Durations.long1,
        2 => Durations.extralong2,
        _ => Durations.long4,
      };
  var _ready = false;
  Offset? _pointerStart;
  var _pointers = 0;
  late final _readerStore = widget.readerStore ?? ComicReaderStore();
  var _loadingNextChapter = false;
  final _flipController = PageFlipController();

  /// 右左 / 左右 两种模式用 real_page_flip 的真·纸张折叠引擎
  /// （与 参考实现同一个包）；消散 / 无动画 仍走内置 AnimatedSwitcher。
  bool get _useFlipEngine => _mode < 4 && (_pageEffect == 0 || _pageEffect == 1);

  @override
  void initState() {
    super.initState();
    _comic = widget.comic;
    _archive = widget.archive;
    // 音量键翻页：只在阅读器存活期间监听，dispose 里摘掉。
    HardwareKeyboard.instance.addHandler(_onVolumeKey);
    // 单页解码后 20.6MB，默认预加载 7 页就超 Flutter 的 100MB 上限；超了会 LRU
    // 逐出正在显示的那一页，翻页时重解码。进阅读器放大、离开时恢复（见
    // [ImageCacheBudget]）。
    ImageCacheBudget.boost();
    // 阅读器隐藏右上角三个窗口按钮，但保留标题栏拖拽窄带（窗口仍可移动）。
    // 放到帧后，避免在 build 阶段通知 ValueListenable 触发上层重建。
    // 只隐藏右上角三个窗口按钮（保留标题栏拖拽窄带），不改整条标题栏的有无：
    // 删掉整条栏会让窗口拖不动。放到帧后，避免 build 阶段通知监听器。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) WindowChrome.enterReader();
    });
    _restore();
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onVolumeKey);
    _zoomHudTimer?.cancel();
    unawaited(_readerStore.flush());
    if (_isFullscreen) {
      unawaited(WindowChrome.setFullscreen(false));
    }
    _stripScrollController.dispose();
    ScreenAwake.instance.setEnabled(false);
    // 离开阅读器时把右上角窗口按钮还回去（这个类之前根本没有 dispose，
    // 那条恢复语句一度被加到了搜索页里）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WindowChrome.exitReader();
    });
    // 必须成对：只 boost 不 restore 的话，用户看完漫画回到列表页，那 256MB
    // 还占着（ImageCache 只在超上限时才逐出），白白挤压可用内存。
    ImageCacheBudget.restore();
    super.dispose();
  }

  Future<void> _restoreLocalPages() async {
    if (_archive != null) return;
    // 已经下载过的章节优先读本地（下载时已用 TrimService 裁过白边）。
    try {
      // 平台通道在测试/异常环境下可能不返回；超时按「没有本地图」处理，
      // 绝不能让 _restore 卡住（卡住就永远停在加载态）。
      // 两条本地来源并行探：章节目录下载与整本归档缓存。串行等会把最坏
      // 耗时叠成 800+800+…，超过阅读器加载态的容忍窗口（测试按 3s 推帧）。
      final localFuture = ComicDownloadService.instance
          .localImages(_comic)
          .timeout(
            const Duration(milliseconds: 800),
            onTimeout: () => const <String>[],
          );
      final entryFuture = ComicCacheController.entryFor(_comic.id).timeout(
        const Duration(milliseconds: 800),
        onTimeout: () => null,
      );
      final local = await localFuture;
      if (local.isNotEmpty) {
        _comic = _comic.copyWith(imageUrls: local, pageCount: local.length);
      } else {
        // 章节目录没有下载：用并行探好的归档条目（阅读器「缓存」走归档管线），
        // 缓存过的书重新打开时直接渲染本地页，不再拉网络。
        final entry = await entryFuture;
        // 核对章节归属：多章节漫画只归档了某一章时，不能把其它章节误替换成归档里的那一章。
        final matchesChapter =
            entry != null &&
            (_comic.imageUrls.isEmpty ||
                entry.chapterId == _comic.currentChapterId ||
                (entry.chapterId == null &&
                    (_comic.chapters.isEmpty ||
                        _comic.currentChapterId == null ||
                        _comic.currentChapterId == _comic.chapters.first.id)));
        if (matchesChapter) {
          final book = await ComicArchive.open(entry.archivePath).timeout(const Duration(seconds: 8));
          _archive = book;
          _comic = _comic.copyWith(imageUrls: book.names, pageCount: book.pages.length);
        }
      }
    } catch (_) {
      // 读本地失败不影响在线阅读，继续用网络图。
    }
  }

  Future<void> _restore() async {
    await _restoreLocalPages();
    if (!mounted) return;
    final id = _comic.id;
    final chapterId = _comic.currentChapterId;
    // 本地存储读失败（磁盘占用 / 平台插件未就绪）不能把阅读器锁死在加载态：
    // 否则用户连左上角的返回按钮都看不到，只能强杀应用。
    ComicReaderState state;
    try {
      // 平台通道挂起时 load() 也可能一直不返回，超时后按默认配置继续，
      // 不能让阅读器永远停在加载态（那样连返回按钮都渲染不出来）。
      state = await _readerStore.load().timeout(const Duration(seconds: 2));
    } catch (_) {
      state = const ComicReaderState();
    }
    if (!mounted) return;
    _cachedReaderState = state;
    final override = state.overrides[id];
    setState(() {
      _independent = override != null;
      _applyPreferences(
        override == null
            ? state
            : ComicReaderState.fromJson({
                ...state.toJson(),
                ...override,
                'rightToLeft':
                    override['rightToLeft'] ??
                    (override['pageEffect'] ?? state.pageEffect) == 1,
              }),
      );
      _page = widget.startAtFirstPage
          ? 0
          : resolveReaderStartPage(
              chapterProgress: state.chapterProgress,
              progress: state.progress,
              id: id,
              chapterId: chapterId,
              pageCount: _comic.pageCount,
            );
      if (_comic.imageUrls.isNotEmpty)
        _page = _page.clamp(0, _comic.imageUrls.length - 1);
      _ready = true;
    });
    // 条漫/拼页模式从上次页码恢复大致滚动偏移。
    final kind = _galleryKind;
    if ((kind == _GalleryKind.continuous || kind == _GalleryKind.longStrip) &&
        _page > 0 &&
        _comic.imageUrls.length > 1) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_stripScrollController.hasClients) return;
        final max = _stripScrollController.position.maxScrollExtent;
        if (max > 0) {
          final ratio = (_page / (_comic.imageUrls.length - 1)).clamp(0.0, 1.0);
          _stripScrollController.jumpTo(max * ratio);
        }
      });
    }
    _prefetch();
  }

  @override
  Widget build(BuildContext context) {
    final comic = _comic;
    final l = AppLocalizations.of(context)!;
    final accent = AppDesignTokens.accentOnDarkOf(context);
    // 原来的拼页和条漫使用纵向列表，横向连续单独按页面的实际宽度定位。
    final kind = _galleryKind;
    final scrollMode =
        kind == _GalleryKind.continuous || kind == _GalleryKind.longStrip;
    final spread = _effectiveDoubleSpread;
    final total = comic.imageUrls.length;
    final maxPage = (total - 1).toDouble().clamp(1.0, double.infinity);
    final chapters = comic.chapters;
    final currentIndex = comic.currentChapterId == null
        ? 0
        : chapters.indexWhere(
            (chapter) => chapter.id == comic.currentChapterId,
          );
    final hasPrev = chapters.isNotEmpty && currentIndex > 0;
    final hasNext =
        chapters.isNotEmpty &&
        currentIndex >= 0 &&
        currentIndex < chapters.length - 1;
    if (!_ready) {
      return Scaffold(
        backgroundColor: _background,
        body: Stack(
          children: [
            const Center(child: M3EContainedLoadingIndicator()),
            _readerBack(context),
          ],
        ),
      );
    }
    if (comic.imageUrls.isEmpty) {
      return Scaffold(
        backgroundColor: _background,
        body: Stack(
          children: [
            Center(
              child: Text(
                AppLocalizations.of(context)!.comicChapterImageFailed,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: .72),
                  fontSize: 14,
                ),
              ),
            ),
            _readerBack(context),
          ],
        ),
      );
    }
    return Scaffold(
      backgroundColor: _background,
      body: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerSignal: (event) => _handlePointerSignal(event, scrollMode),
        onPointerDown: _pointerDown,
        onPointerUp: (event) => _pointerUp(event, scrollMode),
        onPointerCancel: (_) {
          _pointerStart = null;
          _pointers = 0;
        },
        child: Stack(
          children: [
            // 内容必须放在 Stack 最底层：PageFlipWidget 是不透明画布，
            // 排在状态条之后会把顶部/底部的图标整块盖住。
            // Stack 的结构必须**始终固定**：只放一个 Positioned.fill，
            // 内部再用 KeyedSubtree 换子树。之前 here 直接在 Stack 的 children
            // 里「有/无 Positioned」切换，RenderStack 复用 slot 时会抛
            // `identical(childRenderObject, parentRenderObject)`。
            Positioned.fill(
              child: Semantics(
                container: true,
                explicitChildNodes: true,
                child: KeyedSubtree(
                  key: ValueKey((kind, spread)),
                  child: _horizontal
                      ? ComicHorizontalStrip(
                          key: ValueKey((
                            _stripRevision,
                            _rightToLeft,
                            MediaQuery.sizeOf(context).height,
                          )),
                          initialPage: _page,
                          reverse: _rightToLeft,
                          dragEnabled: _swipeTurn,
                          pageCount: comic.imageUrls.length,
                          itemBuilder: (context, index) => _Image(
                            archivePage: _archive?.pages[index],
                            url: comic.imageUrls[index],
                            cacheWidth: _decodeWidth(),
                            inkScreen: _inkScreen,
                            trimEdges: _trimEdges,
                            fillHeight: true,
                          ),
                          onPageChanged: (index) {
                            if (!mounted || !_horizontal || index == _page)
                              return;
                            setState(() => _page = index);
                            _save();
                            _prefetch();
                          },
                          onEnd: () => _maybeAutoNextChapter(
                            _page,
                            comic.imageUrls.length,
                          ),
                        )
                      : scrollMode
                      ? NotificationListener<ScrollNotification>(
                          // 拼页/条漫同步真实视口页码、支持进度条定位与滚底自动续下一章。
                          onNotification: (notification) {
                            final metrics = notification.metrics;
                            if (metrics.axis == Axis.vertical &&
                                metrics.maxScrollExtent > 0) {
                              if (total > 1) {
                                final ratio =
                                    (metrics.pixels / metrics.maxScrollExtent)
                                        .clamp(0.0, 1.0);
                                final estimated = (ratio * (total - 1))
                                    .round()
                                    .clamp(0, total - 1);
                                if (estimated != _page) {
                                  setState(() => _page = estimated);
                                  _save();
                                  _prefetch();
                                }
                              }
                              if (metrics.pixels >=
                                  metrics.maxScrollExtent - 120) {
                                _maybeAutoNextChapter(
                                  comic.pageCount - 1,
                                  comic.pageCount,
                                );
                              }
                            }
                            return false;
                          },
                          child: ListView.separated(
                            controller: _stripScrollController,
                            itemCount: total,
                            separatorBuilder: (_, __) =>
                                // 拼页要求页面紧连，不留任何缝隙；条漫档才留 8。
                                SizedBox(
                                  height: kind == _GalleryKind.continuous
                                      ? 0
                                      : (kind == _GalleryKind.longStrip
                                            ? 8
                                            : 0),
                                ),
                            itemBuilder: (_, index) {
                              final widthFactor =
                                  (_stripWidthPercent / 100.0).clamp(0.4, 1.0);
                              final pageWidget = _Image(
                                archivePage: _archive?.pages[index],
                                url: comic.imageUrls[index],
                                cacheWidth: _decodeWidth(),
                                inkScreen: _inkScreen,
                                trimEdges: _trimEdges,
                                fallbackUrl: index > 0
                                    ? comic.imageUrls[index - 1]
                                    : null,
                                placeholderHeight: 240,
                                fillWidth: true,
                              );
                              if (widthFactor >= 0.99) return pageWidget;
                              return Align(
                                alignment: Alignment.topCenter,
                                child: FractionallySizedBox(
                                  widthFactor: widthFactor,
                                  child: pageWidget,
                                ),
                              );
                            },
                          ),
                        )
                      : (_zoomScale > 1.05
                            ? InteractiveViewer(
                                minScale: 1.0,
                                maxScale: 4.0,
                                child: Transform.scale(
                                  scale: _zoomScale,
                                  child: _pageStage(comic, spread),
                                ),
                              )
                            : _pageStage(comic, spread)),
                ),
              ),
            ),
            // 参考实现式极简状态条常显；完整工具栏只在 _controls 展开时盖上来。
            // 这两层都在内容之上，四个角的图标才不会被图片遮住。
            if (_showStatusBar) ...[
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  ignoring: _controls,
                  child: AnimatedOpacity(
                    duration: motionDuration(context, AppMotion.brief),
                    curve: AppMotion.settle,
                    opacity: _controls ? 0 : 1,
                    child: _minimalTop(context, comic),
                  ),
                ),
              ),
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  ignoring: _controls,
                  child: AnimatedOpacity(
                    duration: motionDuration(context, AppMotion.brief),
                    curve: AppMotion.settle,
                    opacity: _controls ? 0 : 1,
                    child: _minimalBottom(context, comic, spread),
                  ),
                ),
              ),
            ],
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: !_controls,
                child: AnimatedSlide(
                  duration: motionDuration(context, AppMotion.standard),
                  curve: AppMotion.settle,
                  offset: _controls ? Offset.zero : const Offset(0, -0.3),
                  child: AnimatedOpacity(
                    duration: motionDuration(context, AppMotion.standard),
                    curve: AppMotion.settle,
                    opacity: _controls ? 1 : 0,
                    child: Container(
                  // 窗口按钮已在进入阅读器时隐藏，三个功能键直接贴右边缘。
                  // 不再需要 right:150 的避让——那会把按钮推到标题中间。
                  padding: EdgeInsets.fromLTRB(
                    8,
                    MediaQuery.paddingOf(context).top + 8,
                    12,
                    26,
                  ),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: .78),
                        Colors.black.withValues(alpha: .32),
                        Colors.transparent,
                      ],
                    ),
                  ),
                  child: Row(
                    children: [
                      PressScale(
                        child: IconButton(
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(
                            Symbols.arrow_back_rounded,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              comic.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _chapterLabel(comic),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_archive == null)
                        PressScale(
                          child: IconButton(
                            tooltip: AppLocalizations.of(
                              context,
                            )!.comicDownloadThisChapter,
                            onPressed: _downloading ? null : _downloadChapter,
                            icon: _downloading
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(
                                    Symbols.download_rounded,
                                    color: Colors.white,
                                  ),
                          ),
                        ),
                      PressScale(
                        child: IconButton(
                          tooltip: l.addToLibrary,
                          onPressed: _bookmark,
                          icon: const Icon(
                            Symbols.bookmark_add_rounded,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            ),
            ),
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: !_controls,
                child: AnimatedSlide(
                  duration: motionDuration(context, AppMotion.standard),
                  curve: AppMotion.settle,
                  offset: _controls ? Offset.zero : const Offset(0, 0.3),
                  child: AnimatedOpacity(
                    duration: motionDuration(context, AppMotion.standard),
                    curve: AppMotion.settle,
                    opacity: _controls ? 1 : 0,
                    child: DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Colors.black87],
                    ),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Text(
                                '${(_scrubPage ?? _page) + 1} / $total',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                  shadows: [Shadow(blurRadius: 4)],
                                ),
                              ),
                              Expanded(
                                child: SliderTheme(
                                  data: SliderTheme.of(context).copyWith(
                                    trackHeight: 3,
                                    thumbShape: const RoundSliderThumbShape(
                                      enabledThumbRadius: 6,
                                    ),
                                    overlayShape: const RoundSliderOverlayShape(
                                      overlayRadius: 12,
                                    ),
                                    activeTrackColor: accent,
                                    inactiveTrackColor: Colors.white38,
                                    thumbColor: Colors.white,
                                  ),
                                  child: Slider(
                                    value: (_scrubPage ?? _page)
                                        .toDouble()
                                        .clamp(0, maxPage),
                                    max: maxPage,
                                    onChanged: total < 2
                                        ? null
                                        : (value) => setState(
                                            () => _scrubPage = value.round(),
                                          ),
                                    onChangeEnd: total < 2
                                        ? null
                                        : (value) {
                                            setState(() => _scrubPage = null);
                                            _jump(value.round() + 1);
                                          },
                                  ),
                                ),
                              ),
                            ],
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              _ReaderTool(
                                icon: Symbols.skip_previous_rounded,
                                label: l.comicPrevChapter,
                                enabled: hasPrev,
                                onTap: () => _switchChapter(-1),
                              ),
                              _ReaderTool(
                                icon: Symbols.format_list_numbered_rounded,
                                label: l.comicOutline,
                                enabled: true,
                                onTap: _selectPage,
                              ),
                              _ReaderTool(
                                icon: Symbols.tune_rounded,
                                label: l.comicSettings,
                                enabled: true,
                                onTap: _settings,
                              ),
                              _ReaderTool(
                                icon: Symbols.skip_next_rounded,
                                label: l.comicNextChapter,
                                enabled: hasNext,
                                onTap: () => _switchChapter(1),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            ),
            ),
            if (_zoomHudVisible)
              Positioned(
                right: 16,
                bottom: _controls ? 116 : 36,
                child: IgnorePointer(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: .72),
                      borderRadius: AppRadius.all(AppRadius.pill),
                    ),
                    child: Text(
                      '${_zoomScale.toStringAsFixed(2)}x · 0 复位',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 参考实现式双页并排：左右两页之间留黑缝，支持日漫从右到左对调左右页位。
  Widget _spreadView(ComicDetail comic, int page) {
    final first = page.isEven ? page : page - 1;
    final second = first + 1;
    final firstWidget = Expanded(child: _spreadPage(comic, first));
    final secondWidget = second < comic.pageCount
        ? Expanded(child: _spreadPage(comic, second))
        : const Expanded(child: SizedBox());
    final height = MediaQuery.sizeOf(context).height - 72;
    return SizedBox(
      height: height,
      child: Padding(
        padding: EdgeInsets.symmetric(
            horizontal: _pagePadding, vertical: _pagePadding * .4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: _rightToLeft
              ? [
                  secondWidget,
                  SizedBox(
                    width: _spreadGap,
                    child: const ColoredBox(color: Colors.black),
                  ),
                  firstWidget,
                ]
              : [
                  firstWidget,
                  SizedBox(
                    width: _spreadGap,
                    child: const ColoredBox(color: Colors.black),
                  ),
                  secondWidget,
                  if (_zoomHudVisible)
              Positioned(
                right: 16,
                bottom: _controls ? 116 : 36,
                child: IgnorePointer(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: .72),
                      borderRadius: AppRadius.all(AppRadius.pill),
                    ),
                    child: Text(
                      '${_zoomScale.toStringAsFixed(2)}x · 0 复位',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _spreadPage(ComicDetail comic, int index) => InteractiveViewer(
        maxScale: 5,
        child: SizedBox.expand(
          child: _Image(
            archivePage: _archive?.pages[index],
            url: comic.imageUrls[index],
            cacheWidth: _decodeWidth(half: true),
            inkScreen: _inkScreen,
            trimEdges: _trimEdges,
          ),
        ),
      );

  /// 顶部极细状态条：书名 + 当前时间，和 参考实现 阅读界面一致。
  Widget _minimalTop(BuildContext context, ComicDetail comic) {
    final top = MediaQuery.paddingOf(context).top;
    return Container(
      height: top + 26,
      // 页眉边距（参考实现的「页眉 · 左右/上」）。
      padding: EdgeInsets.fromLTRB(_headerLeft, top + _headerTop, _headerRight, 0),
      color: Colors.black.withValues(alpha: .28),
      child: Row(
        children: [
          // 沉浸态常显条也留返回出口，控件收起时仍能退出。
          GestureDetector(
            onTap: () => Navigator.of(context).pop(),
            child: const Padding(
              padding: EdgeInsets.only(right: 10),
              child: Icon(Symbols.arrow_back_rounded, size: 14, color: Colors.white70),
            ),
          ),
          Expanded(
            child: Text(
              comic.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white70, fontSize: 11),
            ),
          ),
          Text(
            TimeOfDay.now().format(context),
            style: const TextStyle(color: Colors.white54, fontSize: 11),
          ),
        ],
      ),
    );
  }

  /// 底部极细状态条：章节 + 页码/百分比；双页时补右页页码，条漫/拼页同步实时滚动进度。
  Widget _minimalBottom(BuildContext context, ComicDetail comic, bool spread) {
    final total = comic.imageUrls.length;
    final leftNumber = _page + 1;
    final rightNumber = _page + 2;
    final hasRight = rightNumber <= total;
    // 百分比按「当前跨页的最后一张」算：双页时用右页，单页就是本页。
    // 之前双页用左页算，右页再套同一个百分比，两边的百分比永远是同一个值。
    final percentBase = spread && hasRight ? rightNumber : leftNumber;
    final percent = total > 0 ? ((percentBase / total) * 100).round() : 0;
    // 「右左」是 rtl：视觉左页其实是后一页（页码更大），右页才是前一页。
    final visualLeft = spread && _rightToLeft && hasRight ? rightNumber : leftNumber;
    final visualRight = spread ? (leftNumber == visualLeft ? rightNumber : leftNumber) : leftNumber;
    final chapter = _chapterLabel(comic);
    // 双页左右各一套「页码 / 总数 · 百分比」，不再重复拼章节名——
    // 章节名只在左侧出现一次，右侧只放页码。
    final leftLabel = spread
        ? '$chapter    $visualLeft / $total · $percent%'
        : chapter;
    final rightLabel = spread
        ? (hasRight ? '$visualRight / $total · $percent%' : '')
        : '';
    return Container(
      // 页脚边距（参考实现的「页脚 · 左右/下」）。
      padding: EdgeInsets.fromLTRB(
        _footerLeft,
        6,
        _footerRight,
        MediaQuery.paddingOf(context).bottom + _footerBottom,
      ),
      color: Colors.black.withValues(alpha: .28),
      child: spread
          ? Row(
              children: [
                Expanded(
                  child: Text(leftLabel,
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white70, fontSize: 11)),
                ),
                Expanded(
                  child: Text(rightLabel,
                      maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right,
                      style: const TextStyle(color: Colors.white70, fontSize: 11)),
                ),
              ],
            )
          : Row(
              children: [
                Expanded(
                  child: Text(chapter, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white54, fontSize: 10)),
                ),
                Text('$leftNumber / $total · $percent%',
                    style: const TextStyle(color: Colors.white70, fontSize: 11)),
              ],
            ),
    );
  }

  /// 加载态 / 空图态也要能退出，否则用户会卡在黑屏里点不到返回。
  Widget _readerBack(BuildContext context) => Positioned(
        left: 8,
        top: MediaQuery.paddingOf(context).top + 8,
        child: PressScale(
          child: IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Symbols.arrow_back_rounded, color: Colors.white),
          ),
        ),
      );

  String _chapterLabel(ComicDetail comic) {
    final id = comic.currentChapterId;
    if (id == null) return AppLocalizations.of(context)!.comicChapterFirst;
    final index = comic.chapters.indexWhere((chapter) => chapter.id == id);
    if (index < 0) return AppLocalizations.of(context)!.comicChapterWord;
    final chapter = comic.chapters[index];
    final number = chapter.number == '0' ? '${index + 1}' : chapter.number;
    final title = chapter.title;
    return title.isEmpty ? AppLocalizations.of(context)!.comicChapterN(number) : AppLocalizations.of(context)!.comicChapterNWithTitle(number, title);
  }

  /// 切章节时按 chapterId 取图，用 pushReplacement 换掉阅读器页面，
  /// 返回栈仍指向详情页，进度按「漫画:章节」恢复。
  Future<void> _switchChapter(int delta) async {
    final chapters = _comic.chapters;
    final current = _comic.currentChapterId;
    final index = current == null ? 0 : chapters.indexWhere((chapter) => chapter.id == current);
    final next = index + delta;
    if (next < 0 || next >= chapters.length) return;
    final chapter = chapters[next];
    final l10n = AppLocalizations.of(context)!;
    showAppToast(context, l10n.comicLoadingChapters, icon: Symbols.menu_book_rounded);
    try {
      final images = await ProviderScope.containerOf(context, listen: false)
          .read(comicRepositoryProvider)
          .chapterImages(chapter.id);
      final detail = _comic.copyWith(
        imageUrls: images,
        pageCount: images.length,
        currentChapterId: chapter.id,
      );
      if (!mounted || !context.mounted) return;
      // 自动/手动切章都强制从第一页开始，不继承上一章的页码。
      openComicReader(context, detail, replace: true, startAtFirstPage: true);
    } catch (error) {
      if (!mounted) return;
      // 没选源、源不支持或源报错时把原因直接说出来，不吞成一句「加载失败」。
      showAppToast(
        context,
        error is ComicSourceException ? error.message : l10n.comicChapterFailedRetry,
        icon: Symbols.error_rounded,
      );
    }
  }

  /// 右上角书签：把当前漫画加入本地书库。
  Future<void> _bookmark() async {
    final comic = _comic;
    final card = ComicCard(
      id: comic.id,
      title: comic.title,
      coverUrl: comic.coverUrl,
    );
    await ProviderScope.containerOf(context, listen: false)
        .read(comicLibraryProvider.notifier)
        .setFavorite(card, true);
    if (!mounted) return;
    showAppToast(
      context,
      AppLocalizations.of(context)!.comicAddedToLibrary,
      icon: Symbols.bookmark_added_rounded,
    );
  }

  void _pointerDown(PointerDownEvent event) {
    _pointers += 1;
    if (_pointers == 1) _pointerStart = event.position;
    if (_pointers > 1) _pointerStart = null;
  }

  void _pointerUp(PointerUpEvent event, bool long) {
    _pointers = (_pointers - 1).clamp(0, 10);
    final start = _pointerStart;
    _pointerStart = null;
    if (start == null || _pointers > 0) return;
    final delta = event.position - start;
    if (delta.distance < 12) {
      final size = MediaQuery.sizeOf(context);
      // 顶部/底部状态条交给按钮处理，避免点返回时顺带翻页。
      if (_controls && (event.position.dy < 72 || event.position.dy > size.height - 100)) return;
      // 条漫是连续滚动，改页码没有意义，点击只负责显隐界面栏。
      if (long) {
        setState(() => _controls = !_controls);
        return;
      }
      // 参考实现式：点左三分之一上一页、右三分之一下一页、中间切换控件。
      if (!_tapTurn) {
        setState(() => _controls = !_controls);
        return;
      }
      final x = event.position.dx;
      // 反向点击：左右三分区对调（参考实现的 reverseTap）。
      // 单手模式：左右都算「下一页」。
      if (_singleHand && (x < size.width / 3 || x >= size.width * 2 / 3)) {
        _change(1);
        return;
      }
      // 九宫格点击区域（参考实现的「点击区域」）：0=无 1=上一页 2=菜单 3=下一页。
      final zones = _tapZones.length == 9
          ? _tapZones
          : const [1, 2, 3, 1, 2, 3, 1, 2, 3];
      final col = (x / size.width * 3).floor().clamp(0, 2);
      final row = (event.position.dy / size.height * 3).floor().clamp(0, 2);
      final reverse = _reverseTap != _rightToLeft;
      switch (zones[row * 3 + (reverse ? 2 - col : col)]) {
        case 1:
          _change(-1);
        case 3:
          _change(1);
        case 2:
          setState(() => _controls = !_controls);
        default:
          break;
      }
      return;
    }
    // 折叠引擎自己接管滑动手势，外层再翻一次会双触发。
    if (long || _horizontal || !_swipeTurn || _useFlipEngine) return;
    if (_mode == 3 && delta.dy.abs() > delta.dx.abs() && delta.dy.abs() > 48) {
      _change(delta.dy < 0 ? 1 : -1);
      return;
    }
    if (_mode != 3 && delta.dx.abs() > delta.dy.abs() && delta.dx.abs() > 48) {
      final forward = _rightToLeft ? delta.dx > 0 : delta.dx < 0;
      _change(forward ? 1 : -1);
    }
  }

  /// 参考实现的五种翻页动效：右左/左右滑动、消散淡入、无动画、仿真卷曲。
  /// 卷曲用 3D rotateY 加透视近似 real_page_flip 的书页翻折效果。
  /// 按窗口宽度与 DPR 算解码宽度：单页占满宽度、双页每页半宽。
  /// 上限压到 1920/1280，避免超宽屏按原图解码。
  int _decodeWidth({bool half = false}) {
    final size = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final logical = half ? size.width / 2 : size.width;
    final cap = half ? 1280 : 1920;
    return (logical * dpr).round().clamp(320, cap);
  }

  /// 单页视图，页码可指定：动画期间旧页要用旧页码渲染。
  Widget _singlePage(ComicDetail comic, int page) => InteractiveViewer(
        maxScale: 5,
        child: Center(
          child: _Image(
            archivePage: _archive?.pages[page],
            url: comic.imageUrls[page],
            cacheWidth: _decodeWidth(),
            inkScreen: _inkScreen,
            trimEdges: _trimEdges,
          ),
        ),
      );

  /// 底层当前页不做任何变换，尺寸永远稳定；只让上层旧页翻走。
  /// 这样不会像 AnimatedSwitcher 双 child 同时做 3D 旋转那样畸变、卡顿。
  Widget _pageStage(ComicDetail comic, bool spread) {
    if (_useFlipEngine && comic.imageUrls.isNotEmpty) {
      // real_page_flip：物理纸张折叠 + 阴影 + 双页 spread，与 参考实现同源。
      // 它自己处理滑动与边缘点击；外层的 Listener 只负责"点击左/中/右"。
      // 关键：PageFlipSpreadMode.doubleSpread 的语义是「一个 index 就是一整幅
      // 跨页」，不是让包把两页并排。所以双页必须自己把 (2n, 2n+1) 合成一个 item，
      // itemCount 变成 ceil(总页数 / 2)；页码也要在「单页索引 ↔ 跨页索引」之间换算。
      // 参考实现的 double_spread_page_flip_widget.dart 做的正是这件事。
      final total = comic.imageUrls.length;
      final itemCount = spread ? (total + 1) ~/ 2 : total;
      final initial = spread ? _page ~/ 2 : _page;
      return PageFlipWidget(
        key: ValueKey<String>('flip-$spread-$_pageEffect'),
        contentRevision: (comic.id, comic.currentChapterId, _background, _spreadGap, _inkScreen, _trimEdges),
        itemCount: itemCount,
        initialIndex: initial,
        controller: _flipController,
        spreadMode: spread
            ? PageFlipSpreadMode.doubleSpread
            : PageFlipSpreadMode.single,
        readingDirection: _pageEffect == 1
            ? PageFlipReadingDirection.rtl
            : PageFlipReadingDirection.ltr,
        config: PageFlipConfig(
          backgroundColor: _background,
          // 单页纸背的旧页纹理会扫过黑边。保留折角和阴影，纸背取阅读背景。
          singlePageBackContentOpacity: 0,
          enableSinglePageSettleReveal: false,
          thinPaperStrength: 0,
          duration: _flipDuration,
          // 桌面端没有触感马达，声音默认关闭，避免无谓开销。
          enableHaptics: false,
          enableSound: false,
          // 默认 true = 点击瞬间跳页（没有翻页动画）。
          skipTapAnimation: false,
          // 滑动翻页必须有：之前为了给 InteractiveViewer 让手势把它关成 false，
          // 结果「设置里开着滑动翻页但怎么划都没反应」。
          // 缩放改用普通缩放手势（见 _ZoomablePage 的说明），不再和翻页抢。
          enableSwipe: _swipeTurn,
          // 点击边缘也走动画；0.1 是包默认的窄边缘，保留我们自己的三分区点击。
          edgeTapWidthRatio: 0.0,
          performanceProfile: DevicePerformanceProfile.medium,
          snapshotRefreshPolicy: PageFlipSnapshotRefreshPolicy.always,
        ),
        itemBuilder: (context, index) {
          // 把留白一起拍进快照，否则翻页的透明区域会露出底下那张纸。
          final first = spread ? index * 2 : index;
          Widget image(int page, Alignment alignment) => _Image(
            archivePage: _archive?.pages[page],
            url: comic.imageUrls[page],
            cacheWidth: _decodeWidth(half: spread),
            inkScreen: _inkScreen,
            trimEdges: _trimEdges,
            alignment: alignment,
            // 引擎提前截取相邻跨页。异步图像到达后，要按跨页索引重拍。
            onReady: () => _flipController.markPageDirty(index),
          );
          return ColoredBox(
            color: _background,
            child: spread
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: _rightToLeft
                        ? [
                            Expanded(
                              child: first + 1 < total
                                  ? image(first + 1, Alignment.centerRight)
                                  : const SizedBox.shrink(),
                            ),
                            SizedBox(width: _spreadGap, child: const ColoredBox(color: Colors.black)),
                            Expanded(child: image(first, Alignment.centerLeft)),
                          ]
                        : [
                            Expanded(child: image(first, Alignment.centerRight)),
                            SizedBox(width: _spreadGap, child: const ColoredBox(color: Colors.black)),
                            Expanded(
                              child: first + 1 < total
                                  ? image(first + 1, Alignment.centerLeft)
                                  : const SizedBox.shrink(),
                            ),
                          ],
                  )
                : Center(child: image(first, Alignment.center)),
          );
        },
        onPageChanged: (index) {
          // 跨页索引换算回单页索引；双页一次前进两页。
          final page = spread ? index * 2 : index;
          if (!mounted || page == _page) return;
          setState(() => _page = page);
          _save();
          _prefetch();
          _maybeAutoNextChapter(page, comic.imageUrls.length, spread: spread);
        },
      );
    }
    final page = spread ? _spreadView(comic, _page) : _singlePage(comic, _page);
    // 只用 Flutter 内置 AnimatedSwitcher。
    //
    // 之前用自定义 AnimationController 在旧页上叠 3D/位移，切「阅读模式」时
    // _applyLayout 不会重置那个控制器，_turnFromPage 永远不为 null，于是每帧
    // 都在渲染「旧页 + 新页」两张全尺寸图，最终卡死（用户报的「一切换动效就卡死」）。
    // 内置 AnimatedSwitcher 的动画状态完全由 widget 树管理，切动效/切布局
    // 都会自动丢弃旧状态，不会残留。
    return Center(
      child: AnimatedSwitcher(
        duration: _pageEffect == 3 ? Duration.zero : _turnDuration,
        switchInCurve: AppMotion.settle,
        switchOutCurve: AppMotion.settle,
        transitionBuilder: _pageTransition,
        child: KeyedSubtree(
          // 页码或布局变化都换 key，AnimatedSwitcher 才会播放转场。
          key: ValueKey<String>('$_page-$_doubleSpread'),
          child: page,
        ),
      ),
    );
  }

  /// 翻页转场：只用 Flutter 内置 Transition，不碰 Matrix4，也不需要外部控制器。
  /// AnimatedSwitcher 会同时驱动新页（正向）与旧页（反向），滑动/淡入自然衔接。
  Widget _pageTransition(Widget child, Animation<double> animation) {
    switch (_pageEffect) {
      case 2:
        return FadeTransition(opacity: animation, child: child);
      case 3:
        return child;
      case 4:
        return ScaleTransition(
          scale: Tween<double>(begin: .94, end: 1).animate(animation),
          child: FadeTransition(opacity: animation, child: child),
        );
      case 1:
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(-1, 0),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        );
      default:
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        );
    }
  }

  void _change(int delta) {
    // 跨页从偶数索引开始，横向连续按实际页码跳转。
    final twoPage = _effectiveDoubleSpread;
    final step = twoPage ? delta * 2 : delta;
    var next = (_page + step).clamp(0, _comic.imageUrls.length - 1);
    if (twoPage && next.isOdd) next -= 1;
    if (next == _page) {
      if (delta < 0) return;
      // 已经在末页：这里原本是静默 return，导致「读到最后一页」永远
      // 等不到自动续章 —— 因为末页根本走不到下面的分支。
      _maybeAutoNextChapter(_page, _comic.imageUrls.length,
          spread: _effectiveDoubleSpread);
      return;
    }
    if (_horizontal) {
      _jump(next + 1);
      return;
    }
    if (_useFlipEngine && _flipController.isAttached) {
      // nextPage / previousPage 才会播翻页动画；goToPage 是跳转语义。
      // 双页也能用：itemCount 已经是「跨页数」，前进一个 item 正好跨两页。
      if (delta > 0) {
        _flipController.nextPage();
      } else {
        _flipController.previousPage();
      }
      return;
    }
    setState(() {
      _page = next;
    });
    _save();
    _prefetch();
    _maybeAutoNextChapter(next, _comic.imageUrls.length,
        spread: _effectiveDoubleSpread);
  }

  /// 读到本章最后一页时自动加载下一章。
  ///
  /// 用 [_loadingNextChapter] 防重：翻到末页会连续触发 onPageChanged，
  /// 没有这个闸门会并发拉起好几次章节请求。
  void _maybeAutoNextChapter(int page, int total, {bool spread = false}) {
    // 双页一跨覆盖两页：总页数为偶数时，最后一跨的左页是 total-2，
    // 只判断 total-1 会漏掉这一跨。
    final lastStart = spread ? total - 2 : total - 1;
    if (page < lastStart) return;
    if (_loadingNextChapter) return;
    final chapters = _comic.chapters;
    if (chapters.length < 2) return;
    final current = _comic.currentChapterId;
    final index = current == null
        ? 0
        : chapters.indexWhere((chapter) => chapter.id == current);
    if (index < 0 || index >= chapters.length - 1) return; // 已经是最后一章
    _loadingNextChapter = true;
    unawaited(_switchChapter(1).whenComplete(() {
      _loadingNextChapter = false;
    }));
  }

  Future<void> _selectPage() async {
    final result = await showAppDialog<({int page, int chapter})>(
      context: context,
      builder: (_) => _ReaderOutline(comic: _comic, page: _page),
    );
    if (result == null || !mounted) return;
    final current = _comic.currentChapterId == null
        ? 0
        : _comic.chapters.indexWhere(
            (chapter) => chapter.id == _comic.currentChapterId,
          );
    if (current != result.chapter) {
      await _switchChapter(result.chapter - current);
    } else {
      _jump(result.page + 1);
    }
  }

  // 读取历史和确认设置时共用同一套布局约束。
  void _applyPreferences(ComicReaderState state) {
    _mode = state.mode;
    _pageEffect = state.pageEffect;
    _rightToLeft = state.rightToLeft;
    _doubleSpread = state.doubleSpread && !_horizontal;
    if (_doubleSpread && _mode >= 4) _mode = 0;
    _prefetchCount = state.prefetchCount;
    _tapTurn = state.tapTurn;
    _swipeTurn = state.swipeTurn;
    _showStatusBar = state.showStatusBar;
    _showToolbar = state.showToolbar;
    _controls = _showToolbar;
    _pagePadding = state.pagePadding;
    _inkScreen = state.inkScreen;
    _reverseTap = state.reverseTap;
    _volumeKeyTurn = state.volumeKeyTurn;
    _singleHand = state.singleHand;
    _headerLeft = state.headerLeft;
    _headerRight = state.headerRight;
    _headerTop = state.headerTop;
    _footerLeft = state.footerLeft;
    _footerRight = state.footerRight;
    _footerBottom = state.footerBottom;
    _tapZones = state.tapZones;
    _keepScreenOn = state.keepScreenOn;
    ScreenAwake.instance.setEnabled(_keepScreenOn);
    _trimEdges = state.trimEdges;
    _stripWidthPercent = state.stripWidthPercent.clamp(40, 100);
    _spreadGap = state.spreadGap;
    _turnLevel = state.turnLevel;
    _background = _backgroundFromName(state.background);
  }

  Map<String, dynamic> _preferences() =>
      ComicReaderState(
          mode: _mode,
          background: backgroundName(_background),
          rightToLeft: _rightToLeft,
          showToolbar: _showToolbar,
          pageEffect: _pageEffect,
          doubleSpread: _doubleSpread,
          prefetchCount: _prefetchCount,
          tapTurn: _tapTurn,
          swipeTurn: _swipeTurn,
          showStatusBar: _showStatusBar,
          pagePadding: _pagePadding,
          spreadGap: _spreadGap,
          turnLevel: _turnLevel,
          inkScreen: _inkScreen,
          reverseTap: _reverseTap,
          volumeKeyTurn: _volumeKeyTurn,
          singleHand: _singleHand,
          headerLeft: _headerLeft,
          headerRight: _headerRight,
          headerTop: _headerTop,
          footerLeft: _footerLeft,
          footerRight: _footerRight,
          footerBottom: _footerBottom,
          tapZones: _tapZones,
          keepScreenOn: _keepScreenOn,
          trimEdges: _trimEdges,
          stripWidthPercent: _stripWidthPercent,
        ).toJson()
        ..remove('progress')
        ..remove('chapterProgress')
        ..remove('history')
        ..remove('overrides');

  Future<void> _settings() async {
    final dialog = DialogRoute<(bool, Map<String, dynamic>)>(
      context: context,
      barrierColor: Colors.black38,
      builder: (_) =>
          _ReaderPreferences(values: _preferences(), independent: _independent),
    );
    final result = await Navigator.of(
      context,
      rootNavigator: true,
    ).push(dialog);
    // 等模态层释放语义节点，再把翻页引擎换成滚动视图。
    await dialog.completed;
    if (!mounted || result == null) return;
    setState(() {
      _independent = result.$1;
      _applyPreferences(ComicReaderState.fromJson(result.$2));
      if (_effectiveDoubleSpread && _page.isOdd) _page--;
    });
    _prefetch();
    await _save(immediate: true);
  }

  void _jump(int page) {
    var next = (page - 1).clamp(0, _comic.imageUrls.length - 1);
    if (_effectiveDoubleSpread && next.isOdd) next--;
    final kind = _galleryKind;
    final scrollMode =
        kind == _GalleryKind.continuous || kind == _GalleryKind.longStrip;
    if (scrollMode) {
      setState(() => _page = next);
      if (_stripScrollController.hasClients && _comic.imageUrls.length > 1) {
        final max = _stripScrollController.position.maxScrollExtent;
        if (max > 0) {
          final ratio = (next / (_comic.imageUrls.length - 1)).clamp(0.0, 1.0);
          _stripScrollController.jumpTo(max * ratio);
        }
      }
      _save();
      _prefetch();
      return;
    }
    if (_useFlipEngine && _flipController.isAttached) {
      _flipController.goToPage(_effectiveDoubleSpread ? next ~/ 2 : next);
      return;
    }
    setState(() {
      _page = next;
      if (_horizontal) _stripRevision++;
    });
    _save();
    _prefetch();
  }

  /// 内存即时更新阅读进度；默认走防抖落盘，退出/切章/改设置时传 [immediate] 立即落盘。
  Future<void> _save({bool immediate = false}) async {
    final saved = _cachedReaderState ?? await _readerStore.load();
    final id = _comic.id;
    final chapterId = _comic.currentChapterId;
    final key = chapterId == null ? id : '$id:$chapterId';
    final progress = {...saved.progress, id: _page};
    final chapterProgress = {...saved.chapterProgress, key: _page};
    final chapter = _comic.chapters
        .where((item) => item.id == chapterId)
        .firstOrNull;
    final history = ComicHistoryEntry.touch(
      saved.history,
      ComicHistoryEntry(
        id: id,
        title: _comic.title,
        coverUrl: _comic.coverUrl,
        page: _page,
        pageCount: _comic.imageUrls.length,
        chapterId: chapterId,
        chapterTitle: chapter == null
            ? ''
            : (chapter.title.isNotEmpty
                  ? chapter.title
                  : '第 ${chapter.number} 章'),
        at: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    // 关闭「独立设置」时不写该书覆盖，沿用全局配置。
    final values = _preferences();
    final overrides = {...saved.overrides};
    if (_independent) {
      overrides[id] = values;
    } else {
      overrides.remove(id);
    }
    final nextState = ComicReaderState.fromJson({
      ...saved.toJson(),
      if (!_independent) ...values,
      'progress': progress,
      'chapterProgress': chapterProgress,
      'history': [for (final entry in history) entry.toJson()],
      'overrides': overrides,
    });
    _cachedReaderState = nextState;
    // 单本设置不能随进度写回成全局默认值。
    if (immediate || widget.readerStore != null) {
      await _readerStore.save(nextState);
    } else {
      _readerStore.saveDeferred(nextState);
    }
  }

  void _prefetch() {
    // 向前优先预热（先 +1..+limit 再 -1），并按已预热集合去重、限制最多 3 路并发，
    // 避免连翻或条漫滚动时瞬间放出 20~40 个并发图片解码打爆内存和带宽。
    final limit = _prefetchCount.clamp(1, 20);
    final width = _decodeWidth(half: _effectiveDoubleSpread);
    final targets = <int>[
      for (var offset = 1; offset <= limit; offset += 1)
        if (_page + offset < _comic.imageUrls.length) _page + offset,
      if (_page - 1 >= 0) _page - 1,
    ];
    final queue = <int>[];
    for (final index in targets) {
      final url = _comic.imageUrls[index];
      final key = '$index|$url|$width';
      if (_prefetchedKeys.add(key)) queue.add(index);
    }
    if (queue.isEmpty) return;
    if (_prefetchedKeys.length > 128) _prefetchedKeys.clear();
    var cursor = 0;
    Future<void> worker() async {
      while (mounted && cursor < queue.length) {
        final index = queue[cursor++];
        if (index < 0 || index >= _comic.imageUrls.length) continue;
        final url = _comic.imageUrls[index];
        final page = _archive?.pages[index];
        final ImageProvider provider;
        if (page != null) {
          provider = ResizeImage(_ArchiveImage(page), width: width);
        } else if (isLocalFilePath(url)) {
          provider = ResizeImage(FileImage(File(localPathOf(url))), width: width);
        } else {
          provider = ResizeImage(appCachedImage(url), width: width);
        }
        await precacheAppImage(provider, context);
      }
    }

    final workerCount = queue.length < 3 ? queue.length : 3;
    for (var i = 0; i < workerCount; i++) {
      unawaited(worker());
    }
  }

  /// 阅读背景的五档颜色。标签跟语言走，所以只把颜色放常量，名字另取。
  static const backgroundColors = <Color>[
    Color(0xFFFFFFFF),
    Color(0xFFF5F1E8),
    Color(0xFFEFE3C8),
    Color(0xFF1A1A1E),
    Color(0xFF000000),
  ];

  /// 背景色的显示名。
  static String backgroundLabel(Color color, AppLocalizations l10n) =>
      switch (color.toARGB32()) {
        0xFFFFFFFF => l10n.comicBgPureWhite,
        0xFFF5F1E8 => l10n.comicBgPaper,
        0xFFEFE3C8 => l10n.comicBgSepia,
        0xFF1A1A1E => l10n.comicBgNight,
        _ => l10n.comicBgBlack,
      };

  Color _backgroundFromName(String name) {
    for (final color in backgroundColors) {
      if (backgroundName(color) == name) return color;
    }
    // 旧配置兼容：gray / white / black。
    return switch (name) {
      'gray' => Colors.grey,
      'white' => Colors.white,
      _ => Colors.black,
    };
  }

  static String backgroundName(Color color) {
    if (color == const Color(0xFFFFFFFF)) return 'white';
    if (color == const Color(0xFFF5F1E8)) return 'paper';
    if (color == const Color(0xFFEFE3C8)) return 'beige';
    if (color == const Color(0xFF1A1A1E)) return 'night';
    if (color == const Color(0xFF000000)) return 'black';
    if (color == Colors.grey) return 'gray';
    return 'black';
  }
}

class ComicLibraryPage extends ConsumerWidget {
  const ComicLibraryPage({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final selectedTab = initialTab.clamp(0, 1).toInt();
    final library = ref.watch(comicLibraryProvider);
    final title = selectedTab == 0 ? l10n.watchLater : l10n.favoriteVideos;
    return Scaffold(
      appBar: AppTopBar(
        leading: permanentNavigationDrawer(context)
            ? null
            : PressScale(
                child: IconButton(
                  tooltip: l10n.navigationDrawer,
                  onPressed: openAppDrawer,
                  icon: const Icon(Symbols.menu_rounded),
                ),
              ),
        title: Text(title),
      ),
      body: library.when(
        loading: () => const Center(child: M3EContainedLoadingIndicator()),
        error: (error, _) => AppErrorView(
          error: error,
          onRetry: () => ref.invalidate(comicLibraryProvider),
          onCloudflareVerified: () => _verifyCloudflare(
            context,
            error,
            () => ref.invalidate(comicLibraryProvider),
          ),
        ),
        data: (value) => _ComicGrid(
          comics: selectedTab == 0 ? value.watchLater : value.favorites,
        ),
      ),
    );
  }
}

class ComicCachePage extends ConsumerStatefulWidget {
  const ComicCachePage({super.key});

  @override
  ConsumerState<ComicCachePage> createState() => _ComicCachePageState();
}

class _ComicCachePageState extends ConsumerState<ComicCachePage> {
  var _category = '';
  var _categories = const <String>[defaultComicCategory];

  @override
  void initState() {
    super.initState();
    _loadCategories();
  }

  Future<void> _loadCategories() async {
    final categories = await ref.read(comicCacheProvider.notifier).categories();
    if (mounted) setState(() => _categories = categories);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppTopBar(
        leading: permanentNavigationDrawer(context)
            ? null
            : PressScale(
                child: IconButton(
                  tooltip: l10n.navigationDrawer,
                  onPressed: openAppDrawer,
                  icon: Icon(Symbols.menu_rounded),
                ),
              ),
        title: Text(l10n.cache),
        actions: [
          PressScale(
            child: IconButton(
              tooltip: l10n.cacheCategory,
              onPressed: _manageCategories,
              icon: const Icon(Symbols.folder_rounded),
            ),
          ),
        ],
      ),
      body: ref
          .watch(comicCacheProvider)
          .when(
            loading: () => const Center(child: M3EContainedLoadingIndicator()),
            error: (error, _) => AppErrorView(
              error: error,
              onRetry: () => ref.invalidate(comicCacheProvider),
              onCloudflareVerified: () => _verifyCloudflare(
                context,
                error,
                () => ref.invalidate(comicCacheProvider),
              ),
            ),
            data: (items) => _cacheList(items, l10n),
          ),
    );
  }

  Widget _cacheList(List<ComicCacheEntry> items, AppLocalizations l10n) {
    final categories = [
      '',
      ...{..._categories, ...items.map((item) => item.category)},
    ];
    if (!categories.contains(_category)) _category = '';
    final visible = _category.isEmpty
        ? items
        : items.where((item) => item.category == _category).toList();
    final all = AppLocalizations.of(context)!.all;
    String label(String category) => category.isEmpty
        ? all
        : (category == defaultComicCategory ? l10n.defaultCategory : category);
    return Column(
      children: [
        SizedBox(
          height: 52,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: categories
                .map(
                  (category) => Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(label(category)),
                      selected: _category == category,
                      onSelected: (_) => setState(() => _category = category),
                    ),
                  ),
                )
                .toList(),
          ),
        ),
        Expanded(
          child: visible.isEmpty
              ? Center(child: Text(l10n.noCache))
              : ListView(
                  children: visible
                      .map(
                        (item) => ListTile(
                          onTap: () => _open(item),
                          leading: AppCachedNetworkImage(
                            imageUrl: item.coverUrl,
                            width: 52,
                            fit: BoxFit.cover,
                            faceFocus: true,
                            // 列表行首的小方块写死 52 宽，不随窗口变。
                            // 不给的话退回 1280 的兜底档，超采样 19.7 倍。
                            memCacheWidth: DecodeSize.forCard(
                              52,
                              MediaQuery.devicePixelRatioOf(context),
                            ),
                          ),
                          title: Text(item.title),
                          subtitle: Text(
                            '${label(item.category)}  ${l10n.pageCount(item.pageCount)}',
                          ),
                          trailing: PressScale(
                            child: IconButton(
                              onPressed: () => ref
                                  .read(comicCacheProvider.notifier)
                                  .delete(item),
                              icon: const Icon(Symbols.delete_rounded),
                            ),
                          ),
                        ),
                      )
                      .toList(),
                ),
        ),
      ],
    );
  }

  Future<void> _open(ComicCacheEntry entry) async {
    try {
      final book = await ComicArchive.open(entry.archivePath);
      if (!mounted) return;
      final comic = ComicDetail(
        id: entry.id,
        title: entry.title,
        coverUrl: entry.coverUrl,
        pageCount: book.pages.length,
        tags: const [],
        imageUrls: book.names,
      );
      await openComicReader(context, comic, archive: book);
    } catch (error) {
      if (mounted) {
        showAppToast(context, '$error', icon: Symbols.error_rounded);
      }
    }
  }

  Future<void> _manageCategories() async {
    final l10n = AppLocalizations.of(context)!;
    final controller = TextEditingController();
    try {
      await showAppSheet<void>(
        context: context,
        builder: (sheetContext) => StatefulBuilder(
          builder: (sheetContext, setSheet) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: controller,
                          decoration: InputDecoration(
                            labelText: l10n.newCategory,
                          ),
                        ),
                      ),
                      PressScale(
                        child: IconButton(
                          onPressed: () async {
                            await ref
                                .read(comicCacheProvider.notifier)
                                .addCategory(controller.text);
                            controller.clear();
                            await _loadCategories();
                            setSheet(() {});
                          },
                          icon: const Icon(Symbols.add_rounded),
                        ),
                      ),
                    ],
                  ),
                  ..._categories.map(
                    (category) => ListTile(
                      title: Text(
                        category == defaultComicCategory
                            ? l10n.defaultCategory
                            : category,
                      ),
                      trailing: category == defaultComicCategory
                          ? null
                          : PressScale(
                              child: IconButton(
                                onPressed: () async {
                                  await ref
                                      .read(comicCacheProvider.notifier)
                                      .deleteCategory(category);
                                  await _loadCategories();
                                  setSheet(() {});
                                },
                                icon: const Icon(Symbols.delete_rounded),
                              ),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    } finally {
      controller.dispose();
    }
  }
}

class ComicTile extends StatelessWidget {
  const ComicTile({super.key, required this.comic});
  final ComicCard comic;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 整块卡片就是一个跳转入口，所以必须是**可聚焦的按钮**而不是裸 GestureDetector：
    // 后者键盘 Tab 不到、Enter/Space 无反应，读屏也读不出"这是能点开的"。
    // InkWell 自带 ActivateIntent（Enter/Space 激活）与 onTap 语义；焦点高亮单独给，
    // 因为下面把水波纹关掉了，否则键盘用户看不出焦点停在哪儿。
    // 外套一层透明 Material：InkWell 需要一个 Material 祖先才能画墨迹，而卡片本身
    // 不铺底色（封面与标题直接落在页面底上），透明 Material 不会带来第二层白板。
    return Material(
      type: MaterialType.transparency,
      child: PressScale(
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.xs),
          mouseCursor: SystemMouseCursors.click,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          focusColor: theme.colorScheme.primary.withValues(alpha: .16),
          onTap: () => context.push('/comics/${comic.id}'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  // 卡宽由外层容器给：首页轮播写死 160，两个网格按列数均分。
                  // 所以必须取实际约束，写死常量的话窗口拉宽后封面会糊。
                  child: LayoutBuilder(
                    builder: (context, constraints) => AppCachedNetworkImage(
                      imageUrl: comic.coverUrl,
                      fit: BoxFit.cover,
                      width: double.infinity,
                      faceFocus: true,
                      // 不给的话退回 1280 的兜底档，160 的轮播卡会超采样 8 倍。
                      memCacheWidth: DecodeSize.forCard(
                        constraints.maxWidth,
                        MediaQuery.devicePixelRatioOf(context),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(comic.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.onSurface)),
            ],
          ),
        ),
      ),
    );
  }
}

class _ComicGrid extends StatelessWidget {
  const _ComicGrid({required this.comics});

  final List<ComicCard> comics;

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    final gutter = AppResponsive.gutterFor(w);
    final cols = w >= 1200 ? 6 : (w >= 900 ? 5 : (w >= 600 ? 4 : 3));
    return comics.isEmpty
        ? Center(child: Text(AppLocalizations.of(context)!.noComics))
        : GridView.builder(
            padding: EdgeInsets.fromLTRB(gutter, 16, gutter, 16),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              childAspectRatio: .68,
              mainAxisSpacing: 12,
              crossAxisSpacing: 10,
            ),
            itemCount: comics.length,
            itemBuilder: (_, index) => ComicTile(comic: comics[index]),
          );
  }
}

class _Heading extends StatelessWidget {
  const _Heading({required this.title, this.action});
  final String title;
  final VoidCallback? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
    child: Row(
      children: [
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleLarge),
        ),
        if (action != null)
          PressScale(
            child: TextButton(
              onPressed: action,
              child: Text(AppLocalizations.of(context)!.more),
            ),
          ),
      ],
    ),
  );
}

class _Pager extends StatelessWidget {
  const _Pager({
    required this.page,
    required this.total,
    required this.onChanged,
  });
  final int page;
  final int total;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(12),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        PressScale(
          child: IconButton(
            onPressed: page > 1 ? () => onChanged(page - 1) : null,
            icon: const Icon(Symbols.chevron_left_rounded),
          ),
        ),
        PressScale(
          child: TextButton(
            onPressed: () => _showPages(context),
            child: Text('$page/$total'),
          ),
        ),
        PressScale(
          child: IconButton(
            onPressed: page < total ? () => onChanged(page + 1) : null,
            icon: const Icon(Symbols.chevron_right_rounded),
          ),
        ),
      ],
    ),
  );

  Future<void> _showPages(BuildContext context) async {
    final selected = await showAppSheet<int>(
      context: context,
      builder: (context) => SafeArea(
        child: GridView.builder(
          shrinkWrap: true,
          padding: const EdgeInsets.all(16),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 5,
          ),
          itemCount: total,
          itemBuilder: (_, index) => PressScale(
            child: TextButton(
              onPressed: () => Navigator.pop(context, index + 1),
              child: Text('${index + 1}'),
            ),
          ),
        ),
      ),
    );
    if (selected != null) onChanged(selected);
  }
}

/// 显示与预读共用页对象作为缓存键，翻页时复用已经解码的图片。
class _ArchiveImage extends ImageProvider<ComicArchivePage> {
  const _ArchiveImage(this.page);
  final ComicArchivePage page;

  @override
  Future<ComicArchivePage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(page);

  @override
  ImageStreamCompleter loadImage(ComicArchivePage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _decode(key, decode), scale: 1);

  static Future<ui.Codec> _decode(ComicArchivePage key, ImageDecoderCallback decode) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(await key.read());
    return decode(buffer);
  }
}

// frameBuilder 在父组件重建时也会执行。每次从占位切到真实图片只通知一次。
class _DecodedFlipImage extends StatefulWidget {
  const _DecodedFlipImage({required this.onReady, required this.child});
  final VoidCallback onReady;
  final Widget child;

  @override
  State<_DecodedFlipImage> createState() => _DecodedFlipImageState();
}

class _DecodedFlipImageState extends State<_DecodedFlipImage> {
  @override
  void initState() {
    super.initState();
    widget.onReady();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _Image extends StatefulWidget {
  const _Image({
    this.archivePage,
    required this.url,
    required this.cacheWidth,
    this.placeholderHeight,
    this.fillWidth = false,
    this.fillHeight = false,
    this.alignment = Alignment.center,
    this.inkScreen = false,
    this.trimEdges = false,
    this.fallbackUrl,
    this.onReady,
  });

  final ComicArchivePage? archivePage;

  /// 未解码时的高度占位。
  ///
  /// 纵向列表（拼页 / 条漫）的高度是无限的，用 `SizedBox.expand` 会直接崩；
  /// 这里给固定高度，照 参考实现 `_buildContinuousImage` 的 240。
  final double? placeholderHeight;

  /// 纵向列表里每页要撑满宽度（参考实现 `_buildContinuousImage` 的 `width: infinity`），
  /// 否则窄图会按自身尺寸显示、右边留空。
  final bool fillWidth;
  final bool fillHeight;

  /// 双页并排时用来把多出来的黑边推到屏幕外侧（参考实现同款做法）。
  final Alignment alignment;

  /// 漫画墨水屏模式：整页转灰度并压低对比，缓解纯白刺眼（参考实现同款）。
  final bool inkScreen;

  /// 启用后会在图片解码完毕时检测内容边界。
  final bool trimEdges;

  /// 只有纵向滚动的固定高度占位允许使用模糊底。翻页时留白必须保持阅读背景。
  final String? fallbackUrl;
  final VoidCallback? onReady;
  final String url;

  /// 解码宽度上限（逻辑像素 × DPR，已由调用方算好）。
  final int cacheWidth;

  @override
  State<_Image> createState() => _ImageState();
}

class _ImageState extends State<_Image> {
  var _retryNonce = 0;

  @override
  void didUpdateWidget(covariant _Image oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.archivePage != widget.archivePage) {
      _retryNonce = 0;
    }
  }

  Future<void> _retryLoad() async {
    final url = widget.url;
    if (widget.archivePage == null && !isLocalFilePath(url) && url.isNotEmpty) {
      final base = appCachedImage(url);
      unawaited(ResizeImage(base, width: widget.cacheWidth).evict());
      unawaited(base.evict());
      try {
        await appImageCacheManager.removeFile(imageCacheKey(url));
      } catch (_) {}
    }
    if (mounted) setState(() => _retryNonce++);
  }

  @override
  Widget build(BuildContext context) {
    final child = _buildRaw(context);
    if (!widget.inkScreen) return child;
    // 墨水屏：RGB 取亮度权重转灰度，并稍微压低对比，缓解纯白刺眼。
    return ColorFiltered(
      colorFilter: const ColorFilter.matrix(<double>[
        0.2126, 0.7152, 0.0722, 0, 0,
        0.2126, 0.7152, 0.0722, 0, 0,
        0.2126, 0.7152, 0.0722, 0, 0,
        0, 0, 0, 1, 0,
      ]),
      child: child,
    );
  }

  Widget _buildRaw(BuildContext context) {
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    final url = widget.url;
    final cacheWidth = widget.cacheWidth;
    final fillHeight = widget.fillHeight;
    final fillWidth = widget.fillWidth;
    final alignment = widget.alignment;
    final trimEdges = widget.trimEdges;
    final placeholderHeight = widget.placeholderHeight;
    final onReady = widget.onReady;
    final fallbackUrl = widget.fallbackUrl;

    Widget errorPage() => SizedBox(
      width: fillHeight ? MediaQuery.sizeOf(context).height * .7 : null,
      height: placeholderHeight,
      child: Center(
        child: PressScale(
          child: OutlinedButton.icon(
            onPressed: () => unawaited(_retryLoad()),
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              side: BorderSide(color: Colors.white.withValues(alpha: .35)),
            ),
            icon: const Icon(Symbols.refresh_rounded, size: 18),
            label: Text(isEn ? 'Failed · Tap to retry' : '加载失败 · 点击重试'),
          ),
        ),
      ),
    );
    final page = widget.archivePage;
    Widget decoded(Widget child, int? frame, bool synchronous) {
      if (frame == null && !synchronous) {
        if (fillHeight) return const AspectRatio(aspectRatio: .7);
        final height = placeholderHeight;
        return height == null ? const SizedBox.expand() : SizedBox(height: height);
      }
      if (onReady == null || synchronous) return child;
      return _DecodedFlipImage(onReady: onReady, child: child);
    }
    Widget trimmed(ImageProvider provider) => _TrimmedImage(
      key: ValueKey((url, page, cacheWidth, _retryNonce)),
      image: provider,
      onReady: onReady,
      fillHeight: fillHeight,
    );
    if (page != null) {
      final provider = ResizeImage(_ArchiveImage(page), width: cacheWidth);
      if (trimEdges) return trimmed(provider);
      return Image(
        key: ValueKey((page, _retryNonce)),
        image: provider,
        height: fillHeight ? double.infinity : null,
        fit: BoxFit.contain,
        alignment: alignment,
        width: fillWidth ? double.infinity : null,
        frameBuilder: (_, child, frame, synchronous) => decoded(child, frame, synchronous),
        errorBuilder: (_, __, ___) => errorPage(),
      );
    }
    if (isLocalFilePath(url)) {
      if (trimEdges) return trimmed(ResizeImage(FileImage(File(localPathOf(url))), width: cacheWidth));
      return Image.file(
        File(localPathOf(url)),
        key: ValueKey('$url#$_retryNonce'),
        height: fillHeight ? double.infinity : null,
        fit: BoxFit.contain,
        alignment: alignment,
        cacheWidth: cacheWidth,
        gaplessPlayback: false,
        frameBuilder: (_, child, frame, synchronous) => decoded(child, frame, synchronous),
        errorBuilder: (_, __, ___) => errorPage(),
      );
    }
    final provider = ResizeImage(appCachedImage(url), width: cacheWidth);
    if (trimEdges) {
      return trimmed(provider);
    }
    return Image(
      key: ValueKey('$url#$_retryNonce'),
      image: provider,
      width: fillWidth ? double.infinity : null,
      height: fillHeight ? double.infinity : null,
      fit: BoxFit.contain,
      alignment: alignment,
      gaplessPlayback: false,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (frame != null || wasSynchronouslyLoaded || !fillWidth) {
          return decoded(child, frame, wasSynchronouslyLoaded);
        }
        final height = placeholderHeight;
        final placeholder =
            height != null ? SizedBox(height: height) : const SizedBox.expand();
        final fallback = fallbackUrl;
        if (fallback == null || fallback.isEmpty) return placeholder;
        final blurred = Stack(
          fit: StackFit.expand,
          children: [
            ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
              child: Image(
                image: ResizeImage(appCachedImage(fallback), width: cacheWidth),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, __, ___) => placeholder,
              ),
            ),
            ColoredBox(color: Colors.black.withValues(alpha: .18)),
          ],
        );
        return height != null
            ? SizedBox(height: height, child: blurred)
            : blurred;
      },
      errorBuilder: (_, __, ___) => errorPage(),
    );
  }
}

/// 借应用内 WebView 过一次 Cloudflare 校验，成功后重跑 [retry]。
///
/// 漫画源也会抛 [CloudflareChallengeException]，但原先这三处
/// 错误态只有「重试」——被挑战时用户点几次都一样，只能去视频那边撞运气。
Future<void> _verifyCloudflare(
  BuildContext context,
  Object error,
  VoidCallback retry,
) async {
  final url = error is CloudflareChallengeException ? error.url : null;
  if (await context.push<bool>('/cloudflare', extra: url) == true) {
    await Future<void>.delayed(const Duration(milliseconds: 250));
    retry();
  }
}
