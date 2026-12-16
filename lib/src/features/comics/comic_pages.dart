import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show SynchronousFuture;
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
import '../shared/hero_banner_backdrop.dart';
import '../shared/hero_theme.dart';
import '../shared/glass/glass_scroll_edge_bar.dart';
import '../navigation/app_shell.dart';
import '../../core/app_dialog.dart';
import '../../core/app_motion.dart';
import '../../core/platform_paths.dart';
import '../../core/window_chrome.dart';
import '../../core/screen_awake.dart';
import '../../core/image_trim.dart';
import 'comic_download_service.dart';
import '../../data/local/comic_download_repository.dart';
import '../shared/press_scale.dart';
import 'comic_detail_snapshot.dart';
import 'comic_source_manager.dart';
import '../shared/app_top_bar.dart';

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
    .family<ComicSearchResult, ({MangaDexCategory category, MangaDexSort sort, String query, int page})>((ref, args) {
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
                      fontWeight: FontWeight.w800,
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
                    onChanged: (page) => setState(() => _page = page),
                  ),
                ],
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
    if (selected == null) return;
    setState(() {
      _path = name == 'sort'
          ? _pathForSort(selected, widget.target.path)
          : '${widget.target.path}?$name=${Uri.encodeComponent(selected)}';
      _page = 1;
    });
  }
}

/// 详情页 Hero：封面图铺满，标题与操作压在渐变上，和阅读页同一套视觉语言。
/// Hero 按钮统一走 PressScale 的 hover 提亮 / 按下压暗。
/// state layer 会与之叠加成「按下反而变亮」，这里关掉只留一套反馈。
ButtonStyle _flatOverlay(ButtonStyle style) => style.copyWith(
      overlayColor: WidgetStateProperty.all(Colors.transparent),
    );

class _HeroAction extends StatelessWidget {
  const _HeroAction({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => PressScale(
        feedbackRadius: AppRadius.all(AppRadius.md),
        child: child,
      );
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
                      ? const Icon(Icons.check, color: Colors.white)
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
                    icon: const Icon(Icons.close, color: Colors.white),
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
  const _TrimmedImage({super.key, required this.image, this.onReady});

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
    return PressScale(
      feedbackRadius: AppRadius.all(AppRadius.pill),
      child: InkWell(
        onTap: () => _popOrGoReading(context),
        borderRadius: AppRadius.all(AppRadius.pill),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: heroChipFillOf(context),
            borderRadius: AppRadius.all(AppRadius.pill),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Symbols.arrow_back_rounded,
                  size: 18, color: heroInkOf(context)),
              SizedBox(width: 6),
              Text(AppLocalizations.of(context)!.comicBack,
                  style: TextStyle(color: heroInkOf(context), fontSize: 13)),
            ],
          ),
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
  });

  final ComicDetail comic;
  final double gutter;
  final VoidCallback onRead;
  final VoidCallback onSave;
  final VoidCallback onCache;
  final VoidCallback onInfo;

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
                          fontWeight: FontWeight.w800,
                          // 原本是纯白字：亮色模式下改成墨色，暗色模式仍白。
                          color: heroInkOf(context),
                          height: 1.15,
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
                          _HeroAction(
                            child: PressScale(child: FilledButton.icon(
                              onPressed: onRead,
                              icon: Icon(Symbols.menu_book_rounded),
                              label: Text(l10n.read),
                              style: _flatOverlay(FilledButton.styleFrom(
                                // 参考实现的主按钮是固定品牌红，不随主题换色；
                                // 跟随 colorScheme.primary 会变成浅蓝，和封面/导航不同源。
                                backgroundColor: AppDesignTokens.accent,
                                foregroundColor: Colors.white,
                              )),
                            )),
                          ),
                          _HeroAction(
                            child: PressScale(child: OutlinedButton.icon(
                              onPressed: onCache,
                              icon: Icon(Symbols.download_rounded),
                              label: Text(l10n.cache),
                              style: _flatOverlay(OutlinedButton.styleFrom(
                                // 原本白字白边：亮色模式反成墨色。
                                foregroundColor: heroInkOf(context),
                                side: BorderSide(
                                  color: heroInkOf(context)
                                      .withValues(alpha: .45),
                                ),
                              )),
                            )),
                          ),
                          _HeroAction(
                            child: PressScale(child: IconButton(
                              onPressed: onSave,
                              icon: Icon(Symbols.bookmark_add_rounded),
                              color: heroInkOf(context),
                              tooltip: l10n.library,
                              style: _flatOverlay(IconButton.styleFrom()),
                            )),
                          ),
                          _HeroAction(
                            child: PressScale(child: IconButton(
                              onPressed: onInfo,
                              icon: Icon(Symbols.info_rounded),
                              color: heroInkOf(context),
                              tooltip: l10n.info,
                              style: _flatOverlay(IconButton.styleFrom()),
                            )),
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
        final total = manager.sources.length;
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
                    style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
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
  // 只翻转目录展示，不动 comic.chapters，阅读器的上一章/下一章仍按升序。
  var _ascending = true;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final comic = widget.comic;
    final gutter = AppResponsive.gutterFor(MediaQuery.sizeOf(context).width);
    final id = comic.id;
    final card = ComicCard(id: id, title: comic.title, coverUrl: comic.coverUrl);
    final wide = MediaQuery.sizeOf(context).width >= 1100;
    final chapterCount = comic.chapters.length;
    final orderedChapters =
        _ascending ? comic.chapters : comic.chapters.reversed.toList();
    // 短胶囊目录：整行 ListTile 太占空间，序号 + 标题一枚胶囊即可。
    final chapterCards = orderedChapters
        .take(60)
        .map(
          (chapter) => PressScale(
            feedbackRadius: AppRadius.all(AppRadius.pill),
            child: InkWell(
              borderRadius: AppRadius.all(AppRadius.pill),
              onTap: () => _openChapter(context, comic, chapter),
              child: Container(
                width: 220,
                height: 42,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: heroCardDecorationOf(context, borderRadius: AppRadius.all(AppRadius.pill)),
                child: Row(
                  children: [
                    Container(
                      width: 22,
                      height: 22,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppDesignTokens.accentOf(context)
                            .withValues(alpha: .22),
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
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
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
            onRead: () => _readFirstChapter(context, comic),
            onSave: () => _save(card),
            onCache: () => _cache(comic),
            onInfo: () => _info(comic),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(gutter, 20, gutter, 40),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (wide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: intro,
                        ),
                      ),
                      const SizedBox(width: 20),
                      SizedBox(
                        width: (MediaQuery.sizeOf(context).width * .30).clamp(260.0, 340.0),
                        child: _SourcePanel(chapterCount: chapterCount),
                      ),
                    ],
                  )
                else
                  ...intro,
                Row(
                  children: [
                    Text(l10n.chapter, style: Theme.of(context).textTheme.titleMedium),
                    Spacer(),
                    if (chapterCount > 0)
                      Text(AppLocalizations.of(context)!.comicChapterCount(chapterCount),
                          style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                    const SizedBox(width: 8),
                    PressScale(
                      feedbackRadius: AppRadius.all(AppRadius.pill),
                      child: InkWell(
                        borderRadius: AppRadius.all(AppRadius.pill),
                        onTap: () =>
                            setState(() => _ascending = !_ascending),
                        child: Container(
                          height: 30,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: heroCardDecorationOf(context, borderRadius: AppRadius.all(AppRadius.pill)),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _ascending
                                    ? Symbols.arrow_upward_rounded
                                    : Symbols.arrow_downward_rounded,
                                size: 14,
                                color: heroInkSubtleOf(context),
                              ),
                              SizedBox(width: 4),
                              Text(
                                _ascending ? AppLocalizations.of(context)!.comicOrderAsc : AppLocalizations.of(context)!.comicOrderDesc,
                                style: TextStyle(
                                    fontSize: 12, color: heroInkSubtleOf(context)),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 12),
                if (chapterCards.isEmpty)
                  ListTile(
                    leading: Icon(Symbols.article_rounded),
                    title: Text(l10n.chapterOne),
                    trailing: Text(l10n.pageCount(comic.pageCount)),
                    onTap: () => _readFirstChapter(context, comic),
                  )
                else
                  Wrap(spacing: 10, runSpacing: 10, children: chapterCards),
                if (!wide && chapterCards.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  _SourcePanel(chapterCount: chapterCount),
                ],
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
    final messenger = ScaffoldMessenger.of(context);
    // 文案在第一个 await 之前取好：catch 里再用 context 就是跨异步间隙。
    final l10n = AppLocalizations.of(context)!;
    messenger.showSnackBar(
      SnackBar(content: Text(l10n.comicLoadingChapters), duration: Duration(seconds: 3)),
    );
    try {
      final images = await ref.read(comicRepositoryProvider).chapterImages(chapter.id);
      final detail = comic.copyWith(
        imageUrls: images,
        pageCount: images.length,
        currentChapterId: chapter.id,
      );
      if (!mounted || !context.mounted) return;
      messenger.hideCurrentSnackBar();
      await openComicReader(context, detail);
    } catch (error) {
      messenger.hideCurrentSnackBar();
      // 没选源、源不支持或源报错时把原因直接说出来，不吞成一句「加载失败」。
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            error is ComicSourceException ? error.message : l10n.comicChapterFailedRetry,
          ),
        ),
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
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.message)));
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
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(describeError(error))));
      }
      return;
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.completed)));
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
  const _ReaderTool({required this.icon, required this.label, required this.enabled, required this.onTap});

  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = enabled ? Colors.white : Colors.white38;
    return PressScale(
      enabled: enabled,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: AppRadius.all(AppRadius.md),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: color),
              const SizedBox(height: 4),
              Text(label, style: TextStyle(fontSize: 11, color: color)),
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
  var _pageEffect = 0;
  var _doubleSpread = false;
  var _prefetchCount = 3;
  var _independent = true;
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
  var _downloading = false;
  // 当前实际使用的漫画详情。下载过本地的章节会把 imageUrls 换成磁盘路径。
  late ComicDetail _comic;
  ComicArchive? _archive;

  /// 下载当前章节：逐页拉图、**存盘前用 TrimService 去白边**，然后写成本地 JPG。
  /// 这就是 参考实现「漫画下载去白边」的落点。
  Future<void> _downloadChapter() async {
    if (_downloading) return;
    setState(() => _downloading = true);
    final messenger = ScaffoldMessenger.of(context);
    // 文案在第一个 await 之前取好，后面回调里不再碰 context。
    final l10n = AppLocalizations.of(context)!;
    final store = ComicDownloadStore.instance;
    final recordId = await store.start(_comic);
    messenger.showSnackBar(SnackBar(
      content: Text(l10n.comicDownloadStarting),
      duration: const Duration(seconds: 2),
    ));
    final result = await ComicDownloadService.instance.downloadChapter(
      _comic,
      onProgress: (done, total) {
        store.progress(recordId, done, total);
        // 每 5 页刷一次提示，避免每页都重建 SnackBar。
        if (done % 5 != 0 && done != total) return;
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(SnackBar(
          content: Text(l10n.comicDownloadingProgress('$done', '$total')),
          duration: const Duration(milliseconds: 800),
        ));
      },
    );
    if (result.ok) {
      await store.complete(recordId, result.savedCount, result.directory ?? '');
    } else {
      await store.fail(recordId, result.error ?? l10n.comicDownloadFailed);
    }
    if (!mounted) return;
    setState(() => _downloading = false);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(
      content: Text(result.ok
          ? '已下载 ${result.savedCount} 页（已去白边）'
          : (result.error ?? AppLocalizations.of(context)!.comicDownloadFailed)),
      duration: const Duration(seconds: 3),
    ));
  }

  /// 实际渲染分支。
  ///
  /// 之前 `_mode` / `_pageEffect` / `_doubleSpread` 散落在 build、_change、
  /// 续章判定里各判一次，条件一多就互相打架（拼页抢双页、双页抢条漫）。
  /// 这里按 参考实现的做法收敛成单一判定，渲染只认它。
  _GalleryKind get _galleryKind {
    if (_pageEffect == 4) return _GalleryKind.continuous; // 拼页
    if (_mode == 4 || _mode == 5) return _GalleryKind.longStrip; // 条漫
    if (_pageEffect == 2) return _GalleryKind.dissolve; // 消散
    return _GalleryKind.flip; // 折叠 / 无动画
  }

  /// 音量键翻页（参考实现的 volumeKeyTurn）：下=下一页，上=上一页。
  bool _onVolumeKey(KeyEvent event) {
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
  bool get _effectiveDoubleSpread => _doubleSpread && _pageEffect != 4;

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
  bool get _useFlipEngine => _pageEffect == 0 || _pageEffect == 1;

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
        if (entry != null) {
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
    final override = state.overrides[id];
    setState(() {
      _mode = ((override?['mode'] as int?) ?? state.mode).clamp(0, 5);
      _pageEffect = ((override?['pageEffect'] as int?) ?? state.pageEffect).clamp(0, 4);
      _doubleSpread = (override?['doubleSpread'] as bool?) ?? state.doubleSpread;
      // 旧配置里「条漫 + 双页」同时开是冲突态：双页优先，忽略条漫档。
      if (_doubleSpread && _mode >= 4) _mode = 0;
      _prefetchCount =
          ((override?['prefetchCount'] as int?) ?? state.prefetchCount)
              .clamp(1, 20);
      _tapTurn = state.tapTurn;
      _swipeTurn = state.swipeTurn;
      _showStatusBar = state.showStatusBar;
      _pagePadding = state.pagePadding;
      _inkScreen = (override?['inkScreen'] as bool?) ?? state.inkScreen;
      _reverseTap = (override?['reverseTap'] as bool?) ?? state.reverseTap;
      _volumeKeyTurn = (override?['volumeKeyTurn'] as bool?) ?? state.volumeKeyTurn;
      _singleHand = (override?['singleHand'] as bool?) ?? state.singleHand;
      _headerLeft = (override?['headerLeft'] as num?)?.toDouble() ?? state.headerLeft;
      _headerRight = (override?['headerRight'] as num?)?.toDouble() ?? state.headerRight;
      _headerTop = (override?['headerTop'] as num?)?.toDouble() ?? state.headerTop;
      _footerLeft = (override?['footerLeft'] as num?)?.toDouble() ?? state.footerLeft;
      _footerRight = (override?['footerRight'] as num?)?.toDouble() ?? state.footerRight;
      _footerBottom = (override?['footerBottom'] as num?)?.toDouble() ?? state.footerBottom;
      final zones = override?['tapZones']; 
      _tapZones = zones is List
          ? zones.whereType<num>().map((v) => v.toInt().clamp(0, 3)).toList()
          : state.tapZones;
      _keepScreenOn = (override?['keepScreenOn'] as bool?) ?? state.keepScreenOn;
      // 阅读期间按设置阻止息屏（参考实现的「屏幕休眠 · 永不息屏」）。
      ScreenAwake.instance.setEnabled(_keepScreenOn);
      _trimEdges = (override?['trimEdges'] as bool?) ?? state.trimEdges;
      _spreadGap = state.spreadGap;
      _turnLevel = state.turnLevel;
      _background = _backgroundFromName((override?['background'] as String?) ?? state.background);
      _page = widget.startAtFirstPage
          ? 0
          : resolveReaderStartPage(
        chapterProgress: state.chapterProgress,
        progress: state.progress,
        id: id,
        chapterId: chapterId,
              pageCount: _comic.pageCount,
            );
      _ready = true;
    });
    _prefetch();
  }

  @override
  Widget build(BuildContext context) {
    final comic = _comic;
    // 4/5 是长图卷轴；双页由独立开关控制，不占阅读模式档位。
    // 拼页 = 整章所有页纵向连续滚动（参考实现 `_isContinuousMode` 的做法），
    // 不是两页并排：`ScrollablePositionedList` + 每页 width: infinity、
    // fit: contain、padding 为零，页面之间没有空白。
    final kind = _galleryKind;
    final scrollMode =
        kind == _GalleryKind.continuous || kind == _GalleryKind.longStrip;
    final spread = _effectiveDoubleSpread;
    final total = comic.pageCount;
    final maxPage = (total - 1).toDouble().clamp(1.0, double.infinity);
    final chapters = comic.chapters;
    final currentIndex = comic.currentChapterId == null
        ? 0
        : chapters.indexWhere((chapter) => chapter.id == comic.currentChapterId);
    final hasPrev = chapters.isNotEmpty && currentIndex > 0;
    final hasNext = chapters.isNotEmpty &&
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
              child: Text(AppLocalizations.of(context)!.comicChapterImageFailed,
                  style: TextStyle(color: Colors.white.withValues(alpha: .72), fontSize: 14)),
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
        onPointerDown: _pointerDown,
        onPointerUp: (event) => _pointerUp(event, scrollMode),
        onPointerCancel: (_) => _pointerStart = null,
        child: Stack(
          children: [
            // 内容必须放在 Stack 最底层：PageFlipWidget 是不透明画布，
            // 排在状态条之后会把顶部/底部的图标整块盖住。
            // Stack 的结构必须**始终固定**：只放一个 Positioned.fill，
            // 内部再用 KeyedSubtree 换子树。之前 here 直接在 Stack 的 children
            // 里「有/无 Positioned」切换，RenderStack 复用 slot 时会抛
            // `identical(childRenderObject, parentRenderObject)`。
            Positioned.fill(
              child: KeyedSubtree(
                key: ValueKey<String>(
                  'reader-content-$kind-$spread',
                ),
                child: scrollMode
                    ? NotificationListener<ScrollNotification>(
                        // 拼页是滚动列表，_page 不随滚动变；
                        // 这里监听滚到底部，主动触发「自动续下一章」。
                        onNotification: (notification) {
                          final metrics = notification.metrics;
                          if (metrics.axis == Axis.vertical &&
                              metrics.maxScrollExtent > 0 &&
                              metrics.pixels >=
                                  metrics.maxScrollExtent - 120) {
                            _maybeAutoNextChapter(
                              comic.pageCount - 1,
                              comic.pageCount,
                            );
                          }
                          return false;
                        },
                        child: ListView.separated(
                        itemCount: comic.pageCount,
                        separatorBuilder: (_, __) =>
                            // 拼页要求页面紧连，不留任何缝隙；条漫档才留 8。
                            SizedBox(
                              height: kind == _GalleryKind.continuous
                                  ? 0
                                  : (kind == _GalleryKind.longStrip ? 8 : 0),
                            ),
                        // 纵向列表里不能放 InteractiveViewer：高度无限会崩。
                        // 参考实现的拼页也没有缩放层，就是「每页撑满宽度、紧密相连」。
                        itemBuilder: (_, index) => _Image(
                          archivePage: _archive?.pages[index],
                          url: comic.imageUrls[index],
                          cacheWidth: _decodeWidth(),
                          inkScreen: _inkScreen,
                          fallbackUrl:
                              index > 0 ? comic.imageUrls[index - 1] : null,
                          placeholderHeight: 240,
                          fillWidth: true,
                        ),
                      ),
                    )
                    : _pageStage(comic, spread),
              ),
            ),
            // 参考实现式极简状态条常显；完整工具栏只在 _controls 展开时盖上来。
            // 这两层都在内容之上，四个角的图标才不会被图片遮住。
            if (_showStatusBar) ...[
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: _minimalTop(context, comic),
              ),
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: _minimalBottom(context, comic, spread),
              ),
            ],
            if (_controls)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Container(
                  // 窗口按钮已在进入阅读器时隐藏，三个功能键直接贴右边缘。
                  // 不再需要 right:150 的避让——那会把按钮推到标题中间。
                  padding: EdgeInsets.fromLTRB(
                      8, MediaQuery.paddingOf(context).top + 8, 12, 26),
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
                          icon: const Icon(Symbols.arrow_back_rounded,
                              color: Colors.white),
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
                                  fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _chapterLabel(comic),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: Colors.white70, fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                      if (_archive == null)
                        PressScale(
                        child: IconButton(
                          tooltip: AppLocalizations.of(context)!.comicDownloadThisChapter,
                          onPressed: _downloading ? null : _downloadChapter,
                          icon: _downloading
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Symbols.download_rounded,
                                  color: Colors.white),
                        ),
                      ),
                      PressScale(
                        child: IconButton(
                          onPressed: _bookmark,
                          icon: const Icon(Symbols.bookmark_add_rounded,
                              color: Colors.white),
                        ),
                      ),
                      PressScale(
                        child: IconButton(
                          onPressed: _selectPage,
                          icon: const Icon(Symbols.format_list_numbered_rounded,
                              color: Colors.white),
                        ),
                      ),
                      PressScale(
                        child: IconButton(
                          onPressed: _settings,
                          icon: const Icon(Symbols.tune_rounded,
                              color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (_controls)
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: Container(
                  padding: EdgeInsets.fromLTRB(
                      14, 16, 14, MediaQuery.paddingOf(context).bottom + 10),
                  // 参考实现的底部是整块不透明黑面板，不是渐变遮罩。
                  decoration: const BoxDecoration(
                    color: Colors.black,
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(AppRadius.lg),
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Text(
                            '${_page + 1} / $total',
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w600),
                          ),
                          Expanded(
                            child: SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                trackHeight: 3,
                                thumbShape: const RoundSliderThumbShape(
                                    enabledThumbRadius: 7),
                                overlayShape: const RoundSliderOverlayShape(
                                    overlayRadius: 12),
                                activeTrackColor: Colors.white,
                                inactiveTrackColor: Colors.white38,
                                thumbColor: Colors.white,
                              ),
                              child: Slider(
                                value: _page.toDouble().clamp(0, maxPage),
                                max: maxPage,
                                onChanged: scrollMode
                                    ? null
                                    : (value) =>
                                        setState(() => _page = value.round()),
                                onChangeEnd: scrollMode
                                    ? null
                                    : (_) {
                                        _save();
                                      },
                              ),
                            ),
                          ),
                        ],
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          _ReaderTool(
                            icon: Symbols.skip_previous_rounded,
                            label: AppLocalizations.of(context)!.comicPrevChapter,
                            enabled: hasPrev,
                            onTap: () => _switchChapter(-1),
                          ),
                          _ReaderTool(
                            icon: Symbols.format_list_numbered_rounded,
                            label: AppLocalizations.of(context)!.comicOutline,
                            enabled: true,
                            onTap: _selectPage,
                          ),
                          _ReaderTool(
                            icon: Symbols.tune_rounded,
                            label: '设置',
                            enabled: true,
                            onTap: _settings,
                          ),
                          _ReaderTool(
                            icon: Symbols.skip_next_rounded,
                            label: AppLocalizations.of(context)!.comicNextChapter,
                            enabled: hasNext,
                            onTap: () => _switchChapter(1),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 参考实现式双页并排：左右两页之间留黑缝，书页带投影做出立体感。
  Widget _spreadView(ComicDetail comic, int page) {
    final left = page.isEven ? page : page - 1;
    final right = left + 1;
    // 给 Row 明确高度：stretch 才能把左右两页拉到等高、按半屏高度铺满，
    // 否则 InteractiveViewer 拿到无界高度，图片周围会留一大圈空框。
    final height = MediaQuery.sizeOf(context).height - 72;
    return SizedBox(
      height: height,
      child: Padding(
        padding: EdgeInsets.symmetric(
            horizontal: _pagePadding, vertical: _pagePadding * .4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _spreadPage(comic, left)),
            // 参考实现 双页之间是细黑缝，不跟随用户设的白/灰阅读底色。
            SizedBox(
              width: _spreadGap,
              child: const ColoredBox(color: Colors.black),
            ),
            if (right < comic.pageCount)
              Expanded(child: _spreadPage(comic, right))
            else
              const Expanded(child: SizedBox()),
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

  /// 底部极细状态条：章节 + 页码/百分比；双页时补右页页码。
  Widget _minimalBottom(BuildContext context, ComicDetail comic, bool spread) {
    // 拼页是纵向连续滚动，页码由滚动位置决定、而 _page 只在点击翻页时变，
    // 显示它会是一串错数字。这里只留章节名和模式提示。
    if (_pageEffect == 4) {
      return Container(
        padding: EdgeInsets.fromLTRB(
            16, 6, 16, MediaQuery.paddingOf(context).bottom + 4),
        color: Colors.black.withValues(alpha: .28),
        child: Row(
          children: [
            Expanded(
              child: Text(_chapterLabel(comic),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Colors.white54, fontSize: 10)),
            ),
            Text(AppLocalizations.of(context)!.comicJoinPages,
                style: TextStyle(color: Colors.white70, fontSize: 11)),
          ],
        ),
      );
    }
    final total = comic.pageCount;
    final leftNumber = _page + 1;
    final rightNumber = _page + 2;
    final hasRight = rightNumber <= total;
    // 百分比按「当前跨页的最后一张」算：双页时用右页，单页就是本页。
    // 之前双页用左页算，右页再套同一个百分比，两边的百分比永远是同一个值。
    final percentBase = spread && hasRight ? rightNumber : leftNumber;
    final percent = total > 0 ? ((percentBase / total) * 100).round() : 0;
    // 「右左」是 rtl：视觉左页其实是后一页（页码更大），右页才是前一页。
    final visualLeft = spread && _pageEffect == 1 && hasRight ? rightNumber : leftNumber;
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
    final number = chapter.number;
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
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(const SnackBar(content: Text('正在加载章节…'), duration: Duration(seconds: 2)));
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
      messenger.hideCurrentSnackBar();
      // 自动/手动切章都强制从第一页开始，不继承上一章的页码。
      openComicReader(context, detail, replace: true, startAtFirstPage: true);
    } catch (error) {
      messenger.hideCurrentSnackBar();
      // 没选源、源不支持或源报错时把原因直接说出来，不吞成一句「加载失败」。
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            error is ComicSourceException ? error.message : AppLocalizations.of(context)!.comicChapterFailedRetry,
          ),
        ),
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
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(AppLocalizations.of(context)!.comicAddedToLibrary)));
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
      if (event.position.dy < 80 || event.position.dy > size.height - 160) return;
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
      if (_singleHand) {
        _change(1);
        return;
      }
      // 九宫格点击区域（参考实现的「点击区域」）：0=无 1=上一页 2=菜单 3=下一页。
      final zones = _tapZones.length == 9
          ? _tapZones
          : const [1, 2, 3, 1, 2, 3, 1, 2, 3];
      final col = (x / size.width * 3).floor().clamp(0, 2);
      final row = (event.position.dy / size.height * 3).floor().clamp(0, 2);
      switch (zones[row * 3 + col]) {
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
    if (long || !_swipeTurn || _useFlipEngine) return;
    if (_mode == 3 && delta.dy.abs() > delta.dx.abs() && delta.dy.abs() > 48) {
      _change(delta.dy < 0 ? 1 : -1);
      return;
    }
    if (_mode != 3 && delta.dx.abs() > delta.dy.abs() && delta.dx.abs() > 48) {
      final forward = _mode == 1 ? delta.dx < 0 : delta.dx > 0;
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
          enableSwipe: true,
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
                    children: [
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
    // 双页并排 / 拼页 都是一次翻一跨（两页），左页索引保持偶数。
    final twoPage = _effectiveDoubleSpread;
    final step = twoPage ? delta * 2 : delta;
    var next = (_page + step).clamp(0, _comic.pageCount - 1);
    if (twoPage && next.isOdd) next -= 1;
    if (next == _page) {
      // 已经在末页：这里原本是静默 return，导致「读到最后一页」永远
      // 等不到自动续章 —— 因为末页根本走不到下面的分支。
      _maybeAutoNextChapter(_page, _comic.imageUrls.length,
          spread: _effectiveDoubleSpread);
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

  void _selectPage() {
    var value = (_page + 1).toDouble();
    final controller = TextEditingController(text: '${_page + 1}');
    showAppSheet<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) => Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Slider(
                value: value,
                min: 1,
                max: _comic.pageCount.toDouble(),
                divisions: _comic.pageCount > 1
                    ? _comic.pageCount - 1
                    : null,
                onChanged: (next) =>
                    setSheet(() => value = next.roundToDouble()),
                onChangeEnd: (next) {
                  _jump(next.round());
                  Navigator.pop(context);
                },
              ),
              TextField(
                controller: controller,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: AppLocalizations.of(context)!.pageNumber,
                ),
                onSubmitted: (text) {
                  final page = int.tryParse(text);
                  if (page != null) _jump(page);
                  Navigator.pop(context);
                },
              ),
            ],
          ),
        ),
      ),
    ).whenComplete(controller.dispose);
  }

  /// 页面布局切换：单页 / 条漫滚动 / 双页并排，立即生效并写入配置。
  void _applyLayout(int layout) {
    setState(() {
      _mode = layout == 1 ? 5 : 0;
      _doubleSpread = layout == 2;
    });
    _save();
  }

  void _settings() {
    final l10n = AppLocalizations.of(context)!;
    var effect = _pageEffect;
    var spread = _doubleSpread;
    var prefetch = _prefetchCount;
    var independent = _independent;
    var background = _background;
    void apply(int nextEffect, bool nextSpread, int nextPrefetch, void Function() refresh) {
      effect = nextEffect;
      spread = nextSpread;
      prefetch = nextPrefetch;
      // 即时生效：点一下就能看到动效/双页变化，不必等「确认」。
      setState(() {
        _pageEffect = effect;
        _doubleSpread = spread;
        _prefetchCount = prefetch;
      });
      _save();
      refresh();
    }
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: .6),
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialog) => DefaultTabController(
          length: 4,
          child: Center(
            child: Material(
              color: Colors.transparent,
              child: Container(
                width: (MediaQuery.sizeOf(context).width * .72).clamp(320.0, 760.0),
                height: (MediaQuery.sizeOf(context).height * .62).clamp(280.0, 470.0),
                decoration: BoxDecoration(
                  color: const Color(0xFF101014),
                  borderRadius: AppRadius.all(AppRadius.xl),
                ),
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(AppLocalizations.of(context)!.comicReadingOptions, style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
                        Spacer(),
                        Text(AppLocalizations.of(context)!.comicGlobalSettingsHint, style: TextStyle(color: Colors.white54, fontSize: 11)),
                        SizedBox(width: 12),
                        Text(AppLocalizations.of(context)!.comicPerComicSettings, style: TextStyle(color: Colors.white70, fontSize: 12)),
                        Switch(value: independent, onChanged: (value) => setDialog(() => independent = value)),
                      ],
                    ),
                    SizedBox(height: 12),
                    TabBar(tabs: [
                      Tab(text: l10n.comicGroupReading),
                      Tab(text: l10n.comicGroupAction),
                      Tab(text: l10n.comicGroupDisplay),
                      Tab(text: l10n.comicGroupMargin),
                    ]),
                    Expanded(
                      child: TabBarView(
                        children: [
                          _readingTab(effect, spread, prefetch,
                              (e, s, p) => apply(e, s, p, () => setDialog(() {})),
                              () => setDialog(() {})),
                          _operationTab(() => setDialog(() {})),
                          _displayTab(background,
                              (color) {
                                background = color;
                                setDialog(() {});
                              }, () => setDialog(() {})),
                          _marginTab(() => setDialog(() {})),
                        ],
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        PressScale(child: TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(AppLocalizations.of(context)!.cancel))),
                        PressScale(child: FilledButton(
                          onPressed: () {
                            // 动效 / 布局 / 预加载在点击时已即时写入 State，
                            // 这里若用弹窗旧值覆盖，会把刚选的「双页并排」退回单页。
                            setState(() {
                              _independent = independent;
                              _background = background;
                            });
                            _save();
                            Navigator.pop(dialogContext);
                          },
                          child: Text(AppLocalizations.of(context)!.comicConfirm),
                        )),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 参考实现 阅读设置的「阅读」页：五种翻页动效、预加载、双页开关。
  Widget _readingTab(
    int effect,
    bool spread,
    int prefetch,
    void Function(int, bool, int) apply,
    void Function() setDialog,
  ) {
    final layout = _doubleSpread ? 2 : (_mode >= 4 ? 1 : 0);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
          Text(AppLocalizations.of(context)!.comicPageLayout, style: TextStyle(color: Colors.white70, fontSize: 12)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (var index = 0; index < 3; index += 1)
                ChoiceChip(
                  label: Text([AppLocalizations.of(context)!.comicSinglePage, AppLocalizations.of(context)!.comicScrollContinuous, AppLocalizations.of(context)!.comicDoublePage][index]),
                  selected: layout == index,
                  onSelected: (_) {
                    _applyLayout(index);
                    setDialog();
                  },
                ),
            ],
          ),
          SizedBox(height: 16),
          Text(AppLocalizations.of(context)!.comicReadingMode, style: TextStyle(color: Colors.white70, fontSize: 12)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (var index = 0; index < 5; index += 1)
                ChoiceChip(
                  label: Text([AppLocalizations.of(context)!.comicDirectionRL, AppLocalizations.of(context)!.comicDirectionLR, AppLocalizations.of(context)!.comicAnimDissolve, AppLocalizations.of(context)!.comicAnimNone, AppLocalizations.of(context)!.comicJoinPages][index]),
                  // 「拼页」是第 5 种翻页动效，不是双页开关。
                  // 之前它的选中态绑 `_doubleSpread`、点一下就 `_applyLayout(2)`，
                  // 等于把两个独立选项连在了一起。
                  selected: effect == index,
                  onSelected: (_) => apply(index, _doubleSpread, prefetch),
                ),
            ],
          ),
          SizedBox(height: 20),
          Row(
            children: [
              Text(AppLocalizations.of(context)!.comicPreload, style: TextStyle(color: Colors.white70, fontSize: 12)),
              Expanded(
                child: Slider(
                  // 上限 20：按用户要求放开。注意每张漫画页解码后仍占数 MB，
                  // 20 页 × 前后两侧最坏约 40 张，内存和网络都会明显上去。
                  // 这里的热身宽度必须和 _Image 的显示宽度一致，否则两个
                  // cache key 对不上，预加载等于白做。
                  value: prefetch.toDouble().clamp(1, 20),
                  min: 1,
                  max: 20,
                  divisions: 19,
                  onChanged: (value) => apply(effect, _doubleSpread, value.round()),
                ),
              ),
              Text('$prefetch', style: const TextStyle(color: Colors.white70, fontSize: 12)),
            ],
          ),
          ],
        ),
      ),
    );
  }

  /// 操作 Tab：翻页触发方式与动画时长，全部即时生效。
  Widget _operationTab(void Function() setDialog) => SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(AppLocalizations.of(context)!.comicTurnTrigger, style: TextStyle(color: Colors.white70, fontSize: 12)),
            SizedBox(height: 8),
            Material(
              type: MaterialType.transparency,
              child: SwitchListTile(
                title: Text(AppLocalizations.of(context)!.comicTapLeftRight, style: TextStyle(color: Colors.white70, fontSize: 12)),
                subtitle: Text(AppLocalizations.of(context)!.comicTapLeftRightHint, style: TextStyle(color: Colors.white38, fontSize: 11)),
                value: _tapTurn,
                onChanged: (value) {
                  setState(() => _tapTurn = value);
                  _save();
                  setDialog();
                },
              ),
            ),
            Material(
              type: MaterialType.transparency,
              child: SwitchListTile(
                title: Text(AppLocalizations.of(context)!.comicSwipeTurn, style: TextStyle(color: Colors.white70, fontSize: 12)),
                value: _swipeTurn,
                onChanged: (value) {
                  setState(() => _swipeTurn = value);
                  _save();
                  setDialog();
                },
              ),
            ),
            Material(
              type: MaterialType.transparency,
              child: ListTile(
                leading: Icon(Symbols.grid_view_rounded,
                    size: 20, color: Colors.white70),
                title: Text(AppLocalizations.of(context)!.comicTapZone,
                    style: TextStyle(color: Colors.white70, fontSize: 12)),
                subtitle: Text(AppLocalizations.of(context)!.comicTapZoneCustomHint,
                    style: TextStyle(color: Colors.white38, fontSize: 11)),
                trailing: const Icon(Symbols.chevron_right_rounded,
                    size: 18, color: Colors.white38),
                onTap: () => _openTapZoneEditor(),
              ),
            ),
            Material(
              type: MaterialType.transparency,
              child: SwitchListTile(
                title: Text(AppLocalizations.of(context)!.comicOneHandMode, style: TextStyle(color: Colors.white70, fontSize: 12)),
                subtitle: Text(AppLocalizations.of(context)!.comicOneHandHint, style: TextStyle(color: Colors.white38, fontSize: 11)),
                value: _singleHand,
                onChanged: (value) {
                  setState(() => _singleHand = value);
                  _save();
                  setDialog();
                },
              ),
            ),
            Material(
              type: MaterialType.transparency,
              child: SwitchListTile(
                title: Text(AppLocalizations.of(context)!.comicReverseTap, style: TextStyle(color: Colors.white70, fontSize: 12)),
                subtitle: Text(AppLocalizations.of(context)!.comicReverseTapHint, style: TextStyle(color: Colors.white38, fontSize: 11)),
                value: _reverseTap,
                onChanged: (value) {
                  setState(() => _reverseTap = value);
                  _save();
                  setDialog();
                },
              ),
            ),
            Material(
              type: MaterialType.transparency,
              child: SwitchListTile(
                title: Text(AppLocalizations.of(context)!.comicVolumeKeyTurn, style: TextStyle(color: Colors.white70, fontSize: 12)),
                subtitle: Text(AppLocalizations.of(context)!.comicVolumeKeyHint, style: TextStyle(color: Colors.white38, fontSize: 11)),
                value: _volumeKeyTurn,
                onChanged: (value) {
                  setState(() => _volumeKeyTurn = value);
                  _save();
                },
              ),
            ),
            Text(AppLocalizations.of(context)!.comicTapMiddleHint, style: TextStyle(color: Colors.white38, fontSize: 11)),
            SizedBox(height: 16),
            Text(AppLocalizations.of(context)!.comicTurnDuration, style: TextStyle(color: Colors.white70, fontSize: 12)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (var index = 0; index < 3; index += 1)
                  ChoiceChip(
                    label: Text([AppLocalizations.of(context)!.comicSpeedFast, AppLocalizations.of(context)!.comicSpeedNormal, AppLocalizations.of(context)!.comicSpeedSlow][index]),
                    selected: _turnLevel == index,
                    onSelected: (_) {
                      setState(() => _turnLevel = index);
                      _save();
                      setDialog();
                    },
                  ),
              ],
            ),
          ],
        ),
      );

  /// 显示 Tab：背景色、状态条、工具栏默认展开。
  Widget _displayTab(Color background, void Function(Color) onBackground, void Function() setDialog) =>
      SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(AppLocalizations.of(context)!.comicReaderBackground, style: TextStyle(color: Colors.white70, fontSize: 12)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: _ComicReaderPageState.backgroundColors
                  .map(
                    (color) => ChoiceChip(
                      label: Text(
                        _ComicReaderPageState.backgroundLabel(
                          color,
                          AppLocalizations.of(context)!,
                        ),
                      ),
                      selected: background == color,
                      onSelected: (_) => onBackground(color),
                    ),
                  )
                  .toList(),
            ),
            SizedBox(height: 12),
            Material(
              type: MaterialType.transparency,
              // 参考实现的「漫画墨水屏模式」：整页转灰度、压低对比，缓解纯白刺眼。
              child: SwitchListTile(
                title: Text(AppLocalizations.of(context)!.comicKeepAwake, style: TextStyle(color: Colors.white70, fontSize: 12)),
                subtitle: Text(AppLocalizations.of(context)!.comicKeepAwakeHint, style: TextStyle(color: Colors.white38, fontSize: 11)),
                value: _keepScreenOn,
                onChanged: (value) {
                  setState(() => _keepScreenOn = value);
                  ScreenAwake.instance.setEnabled(value);
                  _save();
                  setDialog();
                },
              ),
            ),
            Material(
              type: MaterialType.transparency,
              child: SwitchListTile(
                title: Text(AppLocalizations.of(context)!.comicAutoTrim, style: TextStyle(color: Colors.white70, fontSize: 12)),
                subtitle: Text(AppLocalizations.of(context)!.comicAutoTrimHint,
                    style: TextStyle(color: Colors.white38, fontSize: 11)),
                value: _trimEdges,
                onChanged: (value) {
                  setState(() => _trimEdges = value);
                  _save();
                  setDialog();
                },
              ),
            ),
            Material(
              type: MaterialType.transparency,
              child: SwitchListTile(
                title: Text(AppLocalizations.of(context)!.comicInkMode, style: TextStyle(color: Colors.white70, fontSize: 12)),
                subtitle: Text(AppLocalizations.of(context)!.comicInkModeHint, style: TextStyle(color: Colors.white38, fontSize: 11)),
                value: _inkScreen,
                onChanged: (value) {
                  setState(() => _inkScreen = value);
                  _save();
                  setDialog();
                },
              ),
            ),
            SizedBox(height: 12),
            Material(
              type: MaterialType.transparency,
              child: SwitchListTile(
                title: Text(AppLocalizations.of(context)!.comicShowStatusBars, style: TextStyle(color: Colors.white70, fontSize: 12)),
                value: _showStatusBar,
                onChanged: (value) {
                  setState(() => _showStatusBar = value);
                  _save();
                  setDialog();
                },
              ),
            ),
            Material(
              type: MaterialType.transparency,
              child: SwitchListTile(
                title: Text(AppLocalizations.of(context)!.comicExpandToolbar, style: TextStyle(color: Colors.white70, fontSize: 12)),
                value: _controls,
                onChanged: (value) {
                  setState(() => _controls = value);
                  setDialog();
                },
              ),
            ),
          ],
        ),
      );

  /// 边距 Tab：页边距与双页间距即时生效；裁白边需要原生实现，明确标注。
  /// 打开「点击区域」全屏编辑器（参考实现的交互：整屏分区 + 点区域选动作）。
  Future<void> _openTapZoneEditor() async {
    // 透明覆盖：编辑器要能看见下面的漫画页面（参考实现同款）。
    final result = await Navigator.of(context, rootNavigator: true).push<List<int>>(
      PageRouteBuilder<List<int>>(
        opaque: false,
        barrierColor: Colors.transparent,
        pageBuilder: (_, __, ___) =>
            _TapZoneEditorPage(initial: _tapZones),
      ),
    );
    if (result == null || !mounted) return;
    setState(() => _tapZones = result);
    _save();
  }

  Widget _marginTab(void Function() setDialog) => SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('页边距 ${_pagePadding.round()}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
            Slider(
              value: _pagePadding,
              min: 0,
              max: 48,
              onChanged: (value) {
                setState(() => _pagePadding = value);
                setDialog();
              },
              onChangeEnd: (_) => _save(),
            ),
            Text('双页间距 ${_spreadGap.round()}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
            Slider(
              value: _spreadGap,
              min: 0,
              max: 32,
              onChanged: (value) {
                setState(() => _spreadGap = value);
                setDialog();
              },
              onChangeEnd: (_) => _save(),
            ),
            SizedBox(height: 12),
            Text(AppLocalizations.of(context)!.comicHeader, style: TextStyle(color: Colors.white70, fontSize: 12)),
            Text('左右 ${_headerLeft.round()}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
            Slider(
              value: _headerLeft.clamp(0, 48),
              min: 0,
              max: 48,
              onChanged: (value) {
                setState(() {
                  _headerLeft = value;
                  _headerRight = value;
                });
                setDialog();
              },
              onChangeEnd: (_) => _save(),
            ),
            Text('上 ${_headerTop.round()}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
            Slider(
              value: _headerTop.clamp(0, 48),
              min: 0,
              max: 48,
              onChanged: (value) {
                setState(() => _headerTop = value);
                setDialog();
              },
              onChangeEnd: (_) => _save(),
            ),
            Text(AppLocalizations.of(context)!.comicFooter, style: TextStyle(color: Colors.white70, fontSize: 12)),
            Text('左右 ${_footerLeft.round()}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
            Slider(
              value: _footerLeft.clamp(0, 48),
              min: 0,
              max: 48,
              onChanged: (value) {
                setState(() {
                  _footerLeft = value;
                  _footerRight = value;
                });
                setDialog();
              },
              onChangeEnd: (_) => _save(),
            ),
            Text('下 ${_footerBottom.round()}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
            Slider(
              value: _footerBottom.clamp(0, 48),
              min: 0,
              max: 48,
              onChanged: (value) {
                setState(() => _footerBottom = value);
                setDialog();
              },
              onChangeEnd: (_) => _save(),
            ),
            SizedBox(height: 8),
            Text(AppLocalizations.of(context)!.comicTrimUnavailable, style: TextStyle(color: Colors.white38, fontSize: 11)),
          ],
        ),
      );

  void _jump(int page) {
    final next = (page - 1).clamp(0, _comic.pageCount - 1);
    _change(next - _page);
  }

  Future<void> _save() async {
    final saved = await _readerStore.load();
    final id = _comic.id;
    final chapterId = _comic.currentChapterId;
    final key = chapterId == null ? id : '$id:$chapterId';
    final progress = {...saved.progress, id: _page};
    final chapterProgress = {...saved.chapterProgress, key: _page};
    final chapter = _comic.chapters.where((item) => item.id == chapterId).firstOrNull;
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
            : (chapter.title.isNotEmpty ? chapter.title : '第 ${chapter.number} 章'),
        at: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    // 关闭「独立设置」时不写该书覆盖，沿用全局配置。
    final overrides = _independent
        ? {
            ...saved.overrides,
            id: {
        'mode': _mode,
        'background': _backgroundName(_background),
        'pageEffect': _pageEffect,
        'doubleSpread': _doubleSpread,
          'prefetchCount': _prefetchCount,
          'inkScreen': _inkScreen,
          'reverseTap': _reverseTap,
          'volumeKeyTurn': _volumeKeyTurn,
          'singleHand': _singleHand,
          'headerLeft': _headerLeft,
          'headerRight': _headerRight,
          'headerTop': _headerTop,
          'footerLeft': _footerLeft,
          'footerRight': _footerRight,
          'footerBottom': _footerBottom,
        'tapZones': _tapZones,
            },
          }
        : saved.overrides;
    await _readerStore.save(
      ComicReaderState(
        mode: _mode,
        background: _backgroundName(_background),
        progress: progress,
        chapterProgress: chapterProgress,
        history: history,
        overrides: overrides,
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
      ),
    );
  }

  void _prefetch() {
    // 预热前后各 _prefetchCount 页（1–20）。
    // 注意：预热用的宽度必须和 _Image 的 cacheWidth 完全一致，
    // 否则 ResizeImage 的 cache key 对不上，预加载不会命中显示层。
    final limit = _prefetchCount.clamp(1, 20);
    final width = _decodeWidth(half: _doubleSpread);
    for (var offset = 1; offset <= limit; offset += 1) {
      for (final index in [_page - offset, _page + offset]) {
        if (index >= 0 && index < _comic.imageUrls.length) {
          final url = _comic.imageUrls[index];
          final page = _archive?.pages[index];
          if (page != null) {
            unawaited(precacheAppImage(ResizeImage(_ArchiveImage(page), width: width), context));
          } else if (isLocalFilePath(url)) {
            // 本地图同样预热：翻页时 FileImage 也要解码，不预热会白一下。
            unawaited(precacheAppImage(
              ResizeImage(FileImage(File(localPathOf(url))), width: width),
              context,
            ));
          } else {
            // 不能给 appCachedImage 传 maxWidth：它的 CacheManager 不是
            // ImageCacheManager，cached_network_image 会直接抛断言。
            // 用 Flutter 自带的 ResizeImage 在解码后缩放，效果相同且无依赖。
            unawaited(precacheAppImage(
              ResizeImage(appCachedImage(url), width: width),
              context,
            ));
          }
        }
      }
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
      if (_backgroundName(color) == name) return color;
    }
    // 旧配置兼容：gray / white / black。
    return switch (name) {
      'gray' => Colors.grey,
      'white' => Colors.white,
      _ => Colors.black,
    };
  }

  String _backgroundName(Color color) {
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
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$error')));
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

class _Image extends StatelessWidget {
  const _Image({
    this.archivePage,
    required this.url,
    required this.cacheWidth,
    this.placeholderHeight,
    this.fillWidth = false,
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
  /// 不限制会按原图解码：一页 1600×2400 的漫画 RGBA 约 15MB，
  /// 预取几张就把 300MB 图片缓存打满，随后 InteractiveViewer 放大再叠
  /// GPU 纹理，Windows 上直接以 0xc0000005 崩在 flutter_windows.dll。
  final int cacheWidth;

  @override
  Widget build(BuildContext context) {
    final child = _buildRaw(context);
    if (!inkScreen) return child;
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
    final page = archivePage;
    Widget decoded(Widget child, int? frame, bool synchronous) {
      if (frame == null && !synchronous) {
        final height = placeholderHeight;
        return height == null ? const SizedBox.expand() : SizedBox(height: height);
      }
      if (onReady == null || synchronous) return child;
      return _DecodedFlipImage(onReady: onReady!, child: child);
    }
    Widget trimmed(ImageProvider provider) => _TrimmedImage(
      key: ValueKey((url, page, cacheWidth)),
      image: provider,
      onReady: onReady,
    );
    if (page != null) {
      final provider = ResizeImage(_ArchiveImage(page), width: cacheWidth);
      if (trimEdges) return trimmed(provider);
      return Image(
        key: ObjectKey(page),
        image: provider,
        fit: BoxFit.contain,
        alignment: alignment,
        width: fillWidth ? double.infinity : null,
        frameBuilder: (_, child, frame, synchronous) => decoded(child, frame, synchronous),
        errorBuilder: (_, __, ___) => const Icon(Symbols.broken_image_rounded, color: Colors.white),
      );
    }
    if (isLocalFilePath(url)) {
      // Windows 的本地路径是 C:\...，只认 startsWith('/') 会让每页都去请求网络。
      return Image.file(
        File(localPathOf(url)),
        key: ValueKey<String>(url),
        fit: BoxFit.contain,
        alignment: alignment,
        cacheWidth: cacheWidth,
        gaplessPlayback: false,
        frameBuilder: (_, child, frame, synchronous) => decoded(child, frame, synchronous),
        errorBuilder: (_, __, ___) =>
            const Icon(Symbols.broken_image_rounded, color: Colors.white),
      );
    }
    // 必须和 _prefetch 用同一个 provider 构造方式：
    // _prefetch 预热的是 ResizeImage(appCachedImage(url), width: ...)，
    // 如果这里改成 CachedNetworkImage 的 memCacheWidth，两者的 cache key
    // 不一致，预加载等于没做，翻页时就会露出加载态。
    final provider = ResizeImage(appCachedImage(url), width: cacheWidth);
    if (trimEdges) {
      // 自动去白边：先扫四边算内容区，再 drawImageRect 精确裁剪。
      return trimmed(provider);
    }
    return Image(
      // 每页一个 key：翻页时强制换一个新的 Image，而不是复用上一个
      // widget。复用时 gaplessPlayback 会拿**旧图**当占位，看起来就是
      // 「翻到新页先闪一下上一页的内容」。
      key: ValueKey<String>(url),
      image: provider,
      width: fillWidth ? double.infinity : null,
      fit: BoxFit.contain,
      alignment: alignment,
      gaplessPlayback: false,
      // 未解码完成时不画 loading 圈：翻页过程中短暂空白比转圈干净。
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (frame != null || wasSynchronouslyLoaded || !fillWidth) {
          return decoded(child, frame, wasSynchronouslyLoaded);
        }
        final height = placeholderHeight;
        final placeholder =
            height != null ? SizedBox(height: height) : const SizedBox.expand();
        final fallback = fallbackUrl;
        if (fallback == null || fallback.isEmpty) return placeholder;
        // 上一页刚才显示过，一定在 ImageCache 里，这里能同步取到。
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
            // 叠一层很淡的暗色，让模糊底不抢新图的对比。
            ColoredBox(color: Colors.black.withValues(alpha: .18)),
          ],
        );
        // 纵向列表高度无限，Stack(fit: expand) 会崩；有固定高度时先包一层。
        return height != null
            ? SizedBox(height: height, child: blurred)
            : blurred;
      },
      errorBuilder: (_, __, ___) =>
          const Icon(Symbols.broken_image_rounded, color: Colors.white),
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
