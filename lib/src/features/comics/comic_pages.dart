import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:real_page_flip/real_page_flip.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../shared/app_image_cache.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../l10n/app_localizations.dart';
import '../../data/comic_repository.dart';
import '../../data/remote/mangadex_api.dart';
import '../../data/remote/han1me_api.dart' show CloudflareChallengeException;
import '../../data/local/comic_store.dart';
import '../../data/local/home_cache.dart';
import '../../domain/models/comic.dart';
import '../../core/app_shell.dart';
import '../shared/app_error.dart';
import '../shared/hero_banner_backdrop.dart';
import '../shared/hero_theme.dart';
import '../navigation/app_shell.dart';
import '../../core/app_dialog.dart';
import '../../core/app_motion.dart';
import '../../core/window_chrome.dart';
import '../shared/press_scale.dart';
import '../shared/app_top_bar.dart';

final comicHomeCacheProvider = Provider((_) => HomeCache());
final comicHomeProvider = AsyncNotifierProvider<ComicHomeController, ComicHome>(
  ComicHomeController.new,
);

class ComicHomeController extends AsyncNotifier<ComicHome> {
  @override
  Future<ComicHome> build() async {
    final cache = ref.read(comicHomeCacheProvider);
    final saved = await cache.readComics();
    if (saved != null) {
      // 同首页：先用缓存渲染、后台刷新，异常自己接住，别冒到界面。
      unawaited(refresh().catchError((_) => saved));
      return saved;
    }
    return refresh();
  }

  Future<ComicHome> refresh() async {
    final feed = await ref.read(comicRepositoryProvider).home();
    await ref.read(comicHomeCacheProvider).writeComics(feed);
    state = AsyncData(feed);
    return feed;
  }
}

/// 阅读分区列表：按分类 / 排序 / 搜索词按需取，参数变动自动重建。
final readingFeedProvider = FutureProvider.autoDispose
    .family<ComicSearchResult, ({MangaDexCategory category, MangaDexSort sort, String query, int page})>((ref, args) {
      ref.keepAlive();
      return ref.watch(comicRepositoryProvider).feed(
            category: args.category,
            sort: args.sort,
            query: args.query,
            page: args.page,
          );
    });

/// 阅读进度：复用阅读器已写入的 comic_reader.json，供「继续阅读」展示。
final readingProgressProvider = FutureProvider<Map<String, int>>((ref) async {
  final state = await ComicReaderStore().load();
  return state.progress;
});

final comicDetailProvider = FutureProvider.autoDispose.family((ref, String id) {
  ref.keepAlive();
  return ref.watch(comicRepositoryProvider).detail(id);
});
final _browseProvider = FutureProvider.autoDispose
    .family<ComicSearchResult, (String, int)>((ref, value) {
      ref.keepAlive();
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
          onRetry: () => ref.invalidate(comicHomeProvider),
        ),
        data: (feed) => M3EPullToRefreshIndicator(
          onRefresh: () async {
            await ref.read(comicHomeProvider.notifier).refresh();
          },
          // 列表里已经有内容，下拉刷新失败时不该整页换错误态，弹提示就够。
          onError: (error, _) => showAppErrorBar(
            context,
            error,
            onRetry: () =>
                unawaited(ref.read(comicHomeProvider.notifier).refresh()),
          ),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 2),
                  child: Text(
                    '漫画',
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
                    childAspectRatio: .52,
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
  static const _filters = <String, List<String>>{
    'sort': ['最新', '本日熱門', '本週熱門', '所有熱門'],
    '社團': [],
    '分類': [],
    '語言': [],
    '作者': [],
    '標籤': [],
    '角色': [],
    '同人': [],
  };

  late String _path = widget.target.path;
  var _page = 1;
  final _search = TextEditingController();

  @override
  void dispose() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WindowChrome.windowButtonsVisible.value = true;
    });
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
              children: _filters.entries.map((entry) {
                final selected = entry.key == 'sort'
                    ? _path != widget.target.path
                    : entry.key == widget.target.type;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilterChip(
                    label: Text(
                      selected && entry.key != 'sort'
                          ? '${entry.key}: ${widget.target.label}'
                          : entry.key,
                    ),
                    selected: selected,
                    onSelected: (_) => _chooseFilter(entry.key, entry.value),
                  ),
                );
              }).toList(),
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
    final choices = name == 'sort' ? values : [l10n.all, ...values];
    final selected = await showModalBottomSheet<String>(
      context: context,
      barrierColor: Colors.transparent,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: choices
              .map(
                (choice) => ListTile(
                  title: Text(choice),
                  onTap: () => Navigator.pop(context, choice),
                ),
              )
              .toList(),
        ),
      ),
    );
    if (selected == null) return;
    setState(() {
      _path = switch (selected) {
        '本日熱門' => '${widget.target.path}/popular-today',
        '本週熱門' => '${widget.target.path}/popular-week',
        '所有熱門' => '${widget.target.path}/popular',
        _ => widget.target.path,
      };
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
}) async {
  final route = MaterialPageRoute<void>(
    builder: (_) => ComicReaderPage(comic: comic),
  );
  if (replace) {
    await Navigator.of(context).pushReplacement(route);
  } else {
    await Navigator.of(context).push(route);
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

/// Hero 上的返回胶囊：主导航占最顶 64，返回放在它下面（Weebox 式）。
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
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: .14),
            borderRadius: AppRadius.all(AppRadius.pill),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: const [
              Icon(Symbols.arrow_back_rounded, size: 18, color: Colors.white),
              SizedBox(width: 6),
              Text('返回', style: TextStyle(color: Colors.white, fontSize: 13)),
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
      height: 520,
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
                    width: 116,
                    height: 174,
                    fit: BoxFit.cover,
                    faceFocus: true,
                  ),
                ),
                const SizedBox(width: 18),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        comic.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800, color: Colors.white, height: 1.15),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          if (rating != null) _MetaChip(icon: Symbols.star_rounded, label: rating.toStringAsFixed(1)),
                          if (status != null) _MetaChip(icon: Symbols.schedule_rounded, label: _statusLabel(status)),
                          if (year != null) _MetaChip(icon: Symbols.calendar_month_rounded, label: '$year'),
                          if (author != null && author.isNotEmpty) _MetaChip(icon: Symbols.person_rounded, label: author),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          _HeroAction(
                            child: FilledButton.icon(
                              onPressed: onRead,
                              icon: const Icon(Symbols.menu_book_rounded),
                              label: Text(l10n.read),
                              style: _flatOverlay(FilledButton.styleFrom(
                                // Weebox 的主按钮是固定品牌红，不随主题换色；
                                // 跟随 colorScheme.primary 会变成浅蓝，和封面/导航不同源。
                                backgroundColor: AppDesignTokens.accent,
                                foregroundColor: Colors.white,
                              )),
                            ),
                          ),
                          _HeroAction(
                            child: OutlinedButton.icon(
                              onPressed: onCache,
                              icon: const Icon(Symbols.download_rounded),
                              label: Text(l10n.cache),
                              style: _flatOverlay(OutlinedButton.styleFrom(
                                foregroundColor: Colors.white,
                                side: const BorderSide(color: Colors.white54),
                              )),
                            ),
                          ),
                          _HeroAction(
                            child: IconButton(
                              onPressed: onSave,
                              icon: const Icon(Symbols.bookmark_add_rounded),
                              color: Colors.white,
                              tooltip: l10n.library,
                              style: _flatOverlay(IconButton.styleFrom()),
                            ),
                          ),
                          _HeroAction(
                            child: IconButton(
                              onPressed: onInfo,
                              icon: const Icon(Symbols.info_rounded),
                              color: Colors.white,
                              tooltip: l10n.info,
                              style: _flatOverlay(IconButton.styleFrom()),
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

  static String _statusLabel(String value) => switch (value) {
        'ongoing' => '连载中',
        'completed' => '已完结',
        'hiatus' => '休刊中',
        'cancelled' => '已取消',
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
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: .16), borderRadius: BorderRadius.circular(AppRadius.pill)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: Colors.white),
          const SizedBox(width: 5),
          Text(label, style: const TextStyle(fontSize: 12, color: Colors.white)),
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
          loading: () => const Scaffold(
            body: Center(child: M3EContainedLoadingIndicator()),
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
          data: (comic) => _ComicDetail(comic: comic),
        );
  }
}

class _ComicDetail extends ConsumerStatefulWidget {
  const _ComicDetail({required this.comic});
  final ComicDetail comic;

  @override
  ConsumerState<_ComicDetail> createState() => _ComicDetailState();
}

/// 来源面板：Weebox 在章节右侧列来源，这里只显示真实使用的 MangaDex。
class _SourcePanel extends StatelessWidget {
  const _SourcePanel({required this.chapterCount});

  final int chapterCount;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: .06), borderRadius: AppRadius.all(AppRadius.lg)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('来源', style: Theme.of(context).textTheme.titleMedium),
              const Spacer(),
              const Text('当前', style: TextStyle(fontSize: 12, color: Colors.white54)),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: AppDesignTokens.accentOf(context), borderRadius: AppRadius.all(AppRadius.sm)),
                child: const Center(child: Text('MD', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13))),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('MangaDex', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                    Text('英语 · 共 $chapterCount 章', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ComicDetailState extends ConsumerState<_ComicDetail> {
  var _expanded = false;

  @override
  Widget build(BuildContext context) {
    final comic = widget.comic;
    final l10n = AppLocalizations.of(context)!;
    final gutter = AppResponsive.gutterFor(MediaQuery.sizeOf(context).width);
    final id = comic.id;
    final card = ComicCard(id: id, title: comic.title, coverUrl: comic.coverUrl);
    final wide = MediaQuery.sizeOf(context).width >= 1100;
    final chapterCount = comic.chapters.length;
    final chapterCards = comic.chapters
        .take(40)
        .map(
          (chapter) => PressScale(
            feedbackRadius: AppRadius.all(AppRadius.md),
            child: Card(
              child: ListTile(
                hoverColor: Colors.transparent,
                leading: CircleAvatar(
                  radius: 16,
                  child: Text(chapter.number.isEmpty ? '–' : chapter.number, style: const TextStyle(fontSize: 11)),
                ),
                title: Text(chapter.title.isEmpty ? '第 ${chapter.number} 章' : chapter.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text('${chapter.language.toUpperCase()} · ${chapter.pages > 0 ? '${chapter.pages} 页' : '章节'}', style: const TextStyle(fontSize: 11)),
                trailing: const Icon(Symbols.chevron_right_rounded),
                onTap: () => _openChapter(context, comic, chapter),
              ),
            ),
          ),
        )
        .toList();
    return Scaffold(
      // Hero 渐变的终点与内容区同源，底部才不会像被裁掉一条。
      backgroundColor: heroScrimOf(context),
      extendBodyBehindAppBar: true,
      // 根路由页面没有 AppShell，主导航自己浮在 Hero 上（Weebox 式）；
      // 不带 navigationShell 时 AppTopNavBar 用 context.go 兜底跳转。
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(64),
        child: AppTopNavBar(overlay: true),
      ),
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          _DetailHero(
            comic: comic,
            gutter: gutter,
            onRead: () => openComicReader(context, comic),
            onSave: () => _save(card),
            onCache: () => _cache(comic),
            onInfo: () => _info(comic),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(gutter, 20, gutter, 40),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (comic.description != null && comic.description!.isNotEmpty) ...[
                  Text('简介', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Text(
                    comic.description!,
                    maxLines: _expanded ? 40 : 4,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, height: 1.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => setState(() => _expanded = !_expanded),
                      child: Text(_expanded ? '收起' : '展开'),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                if (comic.tags.isNotEmpty) ...[
                  Text(l10n.tags, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: comic.tags
                        .take(_expanded ? comic.tags.length : 12)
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
                  if (comic.tags.length > 12)
                    Align(
                      alignment: Alignment.centerRight,
                      child: IconButton(
                        onPressed: () => setState(() => _expanded = !_expanded),
                        icon: Icon(_expanded ? Symbols.expand_less_rounded : Symbols.expand_more_rounded),
                      ),
                    ),
                  const SizedBox(height: 18),
                ],
                Row(
                  children: [
                    Text(l10n.chapter, style: Theme.of(context).textTheme.titleMedium),
                    const Spacer(),
                    if (chapterCount > 0)
                      Text('共 $chapterCount 章',
                          style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                  ],
                ),
                const SizedBox(height: 12),
                if (chapterCards.isEmpty)
                  ListTile(
                    leading: const Icon(Symbols.article_rounded),
                    title: Text(l10n.chapterOne),
                    trailing: Text(l10n.pageCount(comic.pageCount)),
                    onTap: () => openComicReader(context, comic),
                  )
                else if (wide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 2, child: Column(children: chapterCards)),
                      const SizedBox(width: 20),
                      Expanded(flex: 1, child: _SourcePanel(chapterCount: chapterCount)),
                    ],
                  )
                else
                  Column(
                    children: [
                      ...chapterCards,
                      const SizedBox(height: 16),
                      _SourcePanel(chapterCount: chapterCount),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 点章节时按 chapterId 取该章分页图，复用同一份元数据进阅读器。
  Future<void> _openChapter(BuildContext context, ComicDetail comic, ComicChapter chapter) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(const SnackBar(content: Text('正在加载章节…'), duration: Duration(seconds: 3)));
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
    } catch (_) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(const SnackBar(content: Text('章节加载失败，请重试')));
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
    if (category == null) return;
    try {
      await ref
          .read(comicCacheProvider.notifier)
          .cache(comic, category: category);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l10n.completed)));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$error')));
      }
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

  void _info(ComicDetail comic) => showModalBottomSheet<void>(
    context: context,
    barrierColor: Colors.transparent,
    showDragHandle: true,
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

/// Cmbok 式底部工具：图标 + 文字，禁用态统一压到 38% 白。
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
              const SizedBox(height: 3),
              Text(label, style: TextStyle(fontSize: 11, color: color)),
            ],
          ),
        ),
      ),
    );
  }
}

class ComicReaderPage extends StatefulWidget {
  const ComicReaderPage({super.key, required this.comic});
  final ComicDetail comic;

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

  /// 翻页时长不走 motionDuration：系统「减少动画」时它会归零，
  /// 翻页会退化成瞬间切换，用户以为没翻页。这里用固定语义档位。
  Duration get _turnDuration => switch (_turnLevel) {
        0 => AppMotion.standard,
        2 => AppMotion.showcase,
        _ => AppMotion.page,
      };

  /// 纸张折叠专用时长。
  ///
  /// 通用的 400ms（AppMotion.page）放在折叠翻页上太快——折角还没铺开就结束了，
  /// 观感像「刷一下换页」。实体书翻一页大约 0.6s，慢档给到 0.8s。
  Duration get _flipDuration => switch (_turnLevel) {
        0 => const Duration(milliseconds: 450),
        2 => const Duration(milliseconds: 800),
        _ => const Duration(milliseconds: 600),
      };
  var _ready = false;
  Offset? _pointerStart;
  var _pointers = 0;
  final _readerStore = ComicReaderStore();
  var _loadingNextChapter = false;
  final _flipController = PageFlipController();

  /// 右左 / 左右 两种模式用 real_page_flip 的真·纸张折叠引擎
  /// （与 Cmbok 同一个包）；消散 / 无动画 仍走内置 AnimatedSwitcher。
  bool get _useFlipEngine => _pageEffect == 0 || _pageEffect == 1;

  @override
  void initState() {
    super.initState();
    // 阅读器隐藏右上角三个窗口按钮，但保留标题栏拖拽窄带（窗口仍可移动）。
    // 放到帧后，避免在 build 阶段通知 ValueListenable 触发上层重建。
    // 只隐藏右上角三个窗口按钮（保留标题栏拖拽窄带），不改整条标题栏的有无：
    // 删掉整条栏会让窗口拖不动。放到帧后，避免 build 阶段通知监听器。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) WindowChrome.windowButtonsVisible.value = false;
    });
    _restore();
  }

  Future<void> _restore() async {
    final id = widget.comic.id;
    final chapterId = widget.comic.currentChapterId;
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
      _spreadGap = state.spreadGap;
      _turnLevel = state.turnLevel;
      _background = _backgroundFromName((override?['background'] as String?) ?? state.background);
      _page = resolveReaderStartPage(
        chapterProgress: state.chapterProgress,
        progress: state.progress,
        id: id,
        chapterId: chapterId,
        pageCount: widget.comic.pageCount,
      );
      _ready = true;
    });
    _prefetch();
  }

  @override
  Widget build(BuildContext context) {
    final comic = widget.comic;
    // 4/5 是长图卷轴；双页由独立开关控制，不占阅读模式档位。
    final long = _mode == 4 || _mode == 5;
    final spread = _doubleSpread;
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
              child: Text('章节图片加载失败，请返回重试',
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
        onPointerUp: (event) => _pointerUp(event, long),
        onPointerCancel: (_) => _pointerStart = null,
        child: Stack(
          children: [
            // 内容必须放在 Stack 最底层：PageFlipWidget 是不透明画布，
            // 排在状态条之后会把顶部/底部的图标整块盖住。
            if (long)
              ListView.separated(
                itemCount: comic.pageCount,
                separatorBuilder: (_, __) =>
                    SizedBox(height: _mode == 5 ? 8 : 0),
                itemBuilder: (_, index) => InteractiveViewer(
                  child: _Image(
                    url: comic.imageUrls[index],
                    cacheWidth: _decodeWidth(),
                  ),
                ),
              )
            else
              _pageStage(comic, spread),
            // Cmbok 式极简状态条常显；完整工具栏只在 _controls 展开时盖上来。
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
                  // Cmbok 的底部是整块不透明黑面板，不是渐变遮罩。
                  decoration: const BoxDecoration(
                    color: Colors.black,
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(16),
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
                                onChanged: long
                                    ? null
                                    : (value) =>
                                        setState(() => _page = value.round()),
                                onChangeEnd: long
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
                            label: '上一章',
                            enabled: hasPrev,
                            onTap: () => _switchChapter(-1),
                          ),
                          _ReaderTool(
                            icon: Symbols.format_list_numbered_rounded,
                            label: '目录',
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
                            label: '下一章',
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

  /// Cmbok 式双页并排：左右两页之间留黑缝，书页带投影做出立体感。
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
            // Cmbok 双页之间是细黑缝，不跟随用户设的白/灰阅读底色。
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
            url: comic.imageUrls[index],
            cacheWidth: _decodeWidth(half: true),
          ),
        ),
      );

  /// 顶部极细状态条：书名 + 当前时间，和 Cmbok 阅读界面一致。
  Widget _minimalTop(BuildContext context, ComicDetail comic) {
    final top = MediaQuery.paddingOf(context).top;
    return Container(
      height: top + 26,
      padding: EdgeInsets.fromLTRB(16, top + 4, 16, 0),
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
    final total = comic.pageCount;
    final current = _page + 1;
    final percent = total > 0 ? ((current / total) * 100).round() : 0;
    final rightNumber = _page + 2;
    final rightLabel = spread && rightNumber <= total ? '$rightNumber / $total · $percent%' : null;
    final chapter = _chapterLabel(comic);
    return Container(
      padding: EdgeInsets.fromLTRB(16, 6, 16, MediaQuery.paddingOf(context).bottom + 4),
      color: Colors.black.withValues(alpha: .28),
      child: spread
          ? Row(
              children: [
                Expanded(
                  child: Text('$chapter    $current / $total · $percent%',
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white70, fontSize: 11)),
                ),
                Expanded(
                  child: Text(rightLabel == null ? chapter : '$chapter    $rightLabel',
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
                Text('$current / $total · $percent%',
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
    if (id == null) return '第 1 章';
    final index = comic.chapters.indexWhere((chapter) => chapter.id == id);
    if (index < 0) return '章节';
    final chapter = comic.chapters[index];
    final number = chapter.number;
    final title = chapter.title;
    return title.isEmpty ? '第 $number 章' : '第 $number 章 · $title';
  }

  /// 切章节时按 chapterId 取图，用 pushReplacement 换掉阅读器页面，
  /// 返回栈仍指向详情页，进度按「漫画:章节」恢复。
  Future<void> _switchChapter(int delta) async {
    final chapters = widget.comic.chapters;
    final current = widget.comic.currentChapterId;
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
      final detail = widget.comic.copyWith(
        imageUrls: images,
        pageCount: images.length,
        currentChapterId: chapter.id,
      );
      if (!mounted || !context.mounted) return;
      messenger.hideCurrentSnackBar();
      openComicReader(context, detail, replace: true);
    } catch (_) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(const SnackBar(content: Text('章节加载失败，请重试')));
    }
  }

  /// 右上角书签：把当前漫画加入本地书库。
  Future<void> _bookmark() async {
    final comic = widget.comic;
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
        .showSnackBar(const SnackBar(content: Text('已加入书库')));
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
      // Cmbok 式：点左三分之一上一页、右三分之一下一页、中间切换控件。
      if (!_tapTurn) {
        setState(() => _controls = !_controls);
        return;
      }
      final x = event.position.dx;
      if (x < size.width / 3) {
        _change(-1);
      } else if (x > size.width * 2 / 3) {
        _change(1);
      } else {
        setState(() => _controls = !_controls);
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

  /// Cmbok 的五种翻页动效：右左/左右滑动、消散淡入、无动画、仿真卷曲。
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
            url: comic.imageUrls[page],
            cacheWidth: _decodeWidth(),
          ),
        ),
      );

  /// 底层当前页不做任何变换，尺寸永远稳定；只让上层旧页翻走。
  /// 这样不会像 AnimatedSwitcher 双 child 同时做 3D 旋转那样畸变、卡顿。
  Widget _pageStage(ComicDetail comic, bool spread) {
    if (_useFlipEngine && comic.imageUrls.isNotEmpty) {
      // real_page_flip：物理纸张折叠 + 阴影 + 双页 spread，与 Cmbok 同源。
      // 它自己处理滑动与边缘点击；外层的 Listener 只负责"点击左/中/右"。
      // 关键：PageFlipSpreadMode.doubleSpread 的语义是「一个 index 就是一整幅
      // 跨页」，不是让包把两页并排。所以双页必须自己把 (2n, 2n+1) 合成一个 item，
      // itemCount 变成 ceil(总页数 / 2)；页码也要在「单页索引 ↔ 跨页索引」之间换算。
      // Cmbok 的 double_spread_page_flip_widget.dart 做的正是这件事。
      final total = comic.imageUrls.length;
      final itemCount = spread ? (total + 1) ~/ 2 : total;
      final initial = spread ? _page ~/ 2 : _page;
      return PageFlipWidget(
        key: ValueKey<String>('flip-$spread-$_pageEffect'),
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
          duration: _flipDuration,
          // 桌面端没有触感马达，声音默认关闭，避免无谓开销。
          enableHaptics: false,
          enableSound: false,
          // 默认 true = 点击瞬间跳页（没有翻页动画）。
          skipTapAnimation: false,
          // 点击边缘也走动画；0.1 是包默认的窄边缘，保留我们自己的三分区点击。
          edgeTapWidthRatio: 0.0,
          performanceProfile: DevicePerformanceProfile.medium,
          snapshotRefreshPolicy: PageFlipSnapshotRefreshPolicy.always,
        ),
        itemBuilder: (context, index) {
          if (!spread) {
            return Center(
              child: _Image(
                url: comic.imageUrls[index],
                cacheWidth: _decodeWidth(),
              ),
            );
          }
          final left = index * 2;
          final right = left + 1;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _Image(
                  url: comic.imageUrls[left],
                  cacheWidth: _decodeWidth(half: true),
                ),
              ),
              SizedBox(
                width: _spreadGap,
                child: const ColoredBox(color: Colors.black),
              ),
              if (right < total)
                Expanded(
                  child: _Image(
                    url: comic.imageUrls[right],
                    cacheWidth: _decodeWidth(half: true),
                  ),
                )
              else
                const Expanded(child: SizedBox()),
            ],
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
    // 双页模式一次翻一跨（两页），左页索引保持偶数。
    final step = _doubleSpread ? delta * 2 : delta;
    var next = (_page + step).clamp(0, widget.comic.pageCount - 1);
    if (_doubleSpread && next.isOdd) next -= 1;
    if (next == _page) {
      // 已经在末页：这里原本是静默 return，导致「读到最后一页」永远
      // 等不到自动续章 —— 因为末页根本走不到下面的分支。
      _maybeAutoNextChapter(_page, widget.comic.imageUrls.length,
          spread: _doubleSpread);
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
    _maybeAutoNextChapter(next, widget.comic.imageUrls.length,
        spread: _doubleSpread);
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
    final chapters = widget.comic.chapters;
    if (chapters.length < 2) return;
    final current = widget.comic.currentChapterId;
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
    showModalBottomSheet<void>(
      context: context,
      barrierColor: Colors.transparent,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) => Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Slider(
                value: value,
                min: 1,
                max: widget.comic.pageCount.toDouble(),
                divisions: widget.comic.pageCount > 1
                    ? widget.comic.pageCount - 1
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
                width: 760,
                height: 470,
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
                        const Text('阅读设置', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
                        const Spacer(),
                        const Text('当前为全局设置，修改影响所有漫画', style: TextStyle(color: Colors.white54, fontSize: 11)),
                        const SizedBox(width: 12),
                        const Text('独立设置', style: TextStyle(color: Colors.white70, fontSize: 12)),
                        Switch(value: independent, onChanged: (value) => setDialog(() => independent = value)),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const TabBar(tabs: [
                      Tab(text: '阅读'),
                      Tab(text: '操作'),
                      Tab(text: '显示'),
                      Tab(text: '边距'),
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
                        TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('取消')),
                        FilledButton(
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
                          child: const Text('确认'),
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
    );
  }

  /// Cmbok 阅读设置的「阅读」页：五种翻页动效、预加载、双页开关。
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
          const Text('页面布局', style: TextStyle(color: Colors.white70, fontSize: 12)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (var index = 0; index < 3; index += 1)
                ChoiceChip(
                  label: Text(['单页', '条漫滚动', '双页并排'][index]),
                  selected: layout == index,
                  onSelected: (_) {
                    _applyLayout(index);
                    setDialog();
                  },
                ),
            ],
          ),
          const SizedBox(height: 18),
          const Text('阅读模式', style: TextStyle(color: Colors.white70, fontSize: 12)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (var index = 0; index < 5; index += 1)
                ChoiceChip(
                  label: Text(['右左', '左右', '消散', '无动画', '拼页'][index]),
                  selected: index == 4 ? _doubleSpread : effect == index,
                  onSelected: (_) {
                    if (index == 4) {
                      _applyLayout(2);
                      setDialog();
                    } else {
                      apply(index, _doubleSpread, prefetch);
                    }
                  },
                ),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              const Text('预加载', style: TextStyle(color: Colors.white70, fontSize: 12)),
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
          Material(
            type: MaterialType.transparency,
            child: SwitchListTile(
              title: const Text('双页模式', style: TextStyle(color: Colors.white70, fontSize: 12)),
              subtitle: const Text('横屏左右并排', style: TextStyle(color: Colors.white38, fontSize: 11)),
              value: _doubleSpread,
              onChanged: (value) {
                _applyLayout(value ? 2 : 0);
                setDialog();
              },
            ),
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
            const Text('翻页触发', style: TextStyle(color: Colors.white70, fontSize: 12)),
            const SizedBox(height: 8),
            Material(
              type: MaterialType.transparency,
              child: SwitchListTile(
                title: const Text('点击左右翻页', style: TextStyle(color: Colors.white70, fontSize: 12)),
                subtitle: const Text('左 1/3 上一页、右 1/3 下一页', style: TextStyle(color: Colors.white38, fontSize: 11)),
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
                title: const Text('滑动翻页', style: TextStyle(color: Colors.white70, fontSize: 12)),
                value: _swipeTurn,
                onChanged: (value) {
                  setState(() => _swipeTurn = value);
                  _save();
                  setDialog();
                },
              ),
            ),
            const Text('点击中间：显示 / 隐藏界面栏', style: TextStyle(color: Colors.white38, fontSize: 11)),
            const SizedBox(height: 16),
            const Text('翻页动画时长', style: TextStyle(color: Colors.white70, fontSize: 12)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (var index = 0; index < 3; index += 1)
                  ChoiceChip(
                    label: Text(['快', '标准', '慢'][index]),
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
            const Text('阅读背景', style: TextStyle(color: Colors.white70, fontSize: 12)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [Colors.black, Colors.grey, Colors.white]
                  .map(
                    (color) => ChoiceChip(
                      label: Text(color == Colors.black ? '黑色' : color == Colors.grey ? '灰色' : '白色'),
                      selected: background == color,
                      onSelected: (_) => onBackground(color),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 12),
            Material(
              type: MaterialType.transparency,
              child: SwitchListTile(
                title: const Text('显示顶部 / 底部状态条', style: TextStyle(color: Colors.white70, fontSize: 12)),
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
                title: const Text('默认展开工具栏', style: TextStyle(color: Colors.white70, fontSize: 12)),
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
            const SizedBox(height: 8),
            const Text('裁白边：需原生裁边实现，本版本未接入', style: TextStyle(color: Colors.white38, fontSize: 11)),
          ],
        ),
      );

  void _jump(int page) {
    final next = (page - 1).clamp(0, widget.comic.pageCount - 1);
    _change(next - _page);
  }

  Future<void> _save() async {
    final saved = await _readerStore.load();
    final id = widget.comic.id;
    final chapterId = widget.comic.currentChapterId;
    final key = chapterId == null ? id : '$id:$chapterId';
    final progress = {...saved.progress, id: _page};
    final chapterProgress = {...saved.chapterProgress, key: _page};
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
            },
          }
        : saved.overrides;
    await _readerStore.save(
      ComicReaderState(
        mode: _mode,
        background: _backgroundName(_background),
        progress: progress,
        chapterProgress: chapterProgress,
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
        if (index >= 0 && index < widget.comic.imageUrls.length) {
          final url = widget.comic.imageUrls[index];
          if (!url.startsWith('/')) {
            // 不能给 appCachedImage 传 maxWidth：它的 CacheManager 不是
            // ImageCacheManager，cached_network_image 会直接抛断言。
            // 用 Flutter 自带的 ResizeImage 在解码后缩放，效果相同且无依赖。
            precacheImage(
              ResizeImage(appCachedImage(url), width: width),
              context,
            ).catchError((_) {});
          }
        }
      }
    }
  }

  Color _backgroundFromName(String name) => switch (name) {
    'gray' => Colors.grey,
    'white' => Colors.white,
    _ => Colors.black,
  };
  String _backgroundName(Color color) => color == Colors.grey
      ? 'gray'
      : color == Colors.white
      ? 'white'
      : 'black';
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
                  icon: const Icon(Symbols.menu_rounded),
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
      final images = await ref.read(comicCacheProvider.notifier).extract(entry);
      if (!mounted) return;
      final comic = ComicDetail(
        id: entry.id,
        title: entry.title,
        coverUrl: entry.coverUrl,
        pageCount: entry.pageCount,
        tags: const [],
        imageUrls: images,
      );
      openComicReader(context, comic);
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
      await showModalBottomSheet<void>(
        context: context,
        barrierColor: Colors.transparent,
        showDragHandle: true,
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
                  child: AppCachedNetworkImage(
                    imageUrl: comic.coverUrl,
                    fit: BoxFit.cover,
                    width: double.infinity,
                    faceFocus: true,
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
              childAspectRatio: .52,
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
    final selected = await showModalBottomSheet<int>(
      context: context,
      barrierColor: Colors.transparent,
      showDragHandle: true,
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

class _Image extends StatelessWidget {
  const _Image({required this.url, required this.cacheWidth});
  final String url;

  /// 解码宽度上限（逻辑像素 × DPR，已由调用方算好）。
  /// 不限制会按原图解码：一页 1600×2400 的漫画 RGBA 约 15MB，
  /// 预取几张就把 300MB 图片缓存打满，随后 InteractiveViewer 放大再叠
  /// GPU 纹理，Windows 上直接以 0xc0000005 崩在 flutter_windows.dll。
  final int cacheWidth;

  @override
  Widget build(BuildContext context) {
    if (url.startsWith('/')) {
      return Image.file(
        File(url),
        fit: BoxFit.contain,
        cacheWidth: cacheWidth,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) =>
            const Icon(Symbols.broken_image_rounded, color: Colors.white),
      );
    }
    // 必须和 _prefetch 用同一个 provider 构造方式：
    // _prefetch 预热的是 ResizeImage(appCachedImage(url), width: ...)，
    // 如果这里改成 CachedNetworkImage 的 memCacheWidth，两者的 cache key
    // 不一致，预加载等于没做，翻页时就会露出加载态。
    return Image(
      image: ResizeImage(appCachedImage(url), width: cacheWidth),
      fit: BoxFit.contain,
      gaplessPlayback: true,
      // 未解码完成时不画 loading 圈：翻页过程中短暂空白比转圈干净。
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
          frame == null && !wasSynchronouslyLoaded
              // 撑住布局但不画转圈：翻页瞬间的空白比 loading 动画干净。
              ? const SizedBox.expand()
              : child,
      errorBuilder: (_, __, ___) =>
          const Icon(Symbols.broken_image_rounded, color: Colors.white),
    );
  }
}

/// 借应用内 WebView 过一次 Cloudflare 校验，成功后重跑 [retry]。
///
/// 漫画源（`comic_api.dart`）也会抛 [CloudflareChallengeException]，但原先这三处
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
