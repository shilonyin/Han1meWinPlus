import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../data/local/comic_store.dart';
import '../../data/remote/mangadex_api.dart';
import '../../domain/models/comic.dart';
import '../comics/comic_pages.dart';
import '../shared/app_error.dart';
import '../shared/app_image_cache.dart';
import '../shared/hero_banner_backdrop.dart';
import '../shared/hero_theme.dart';
import '../shared/press_scale.dart';

/// Weebox「阅读」页：分类 / 全库搜索 / 排序 / 主推 Hero / 三类入口 / 排行 / 我的书库。
///
/// 列表走 [readingFeedProvider]（MangaDex 分类与排序），Hero 沿用
/// [comicHomeProvider] 的首页榜单。MangaDex 不含轻小说，该分区明确说明，
/// 不拿别的分类冒充——假分类比没有分类更糟。
/// 书库与阅读进度复用项目已有的 comic_library.json / comic_reader.json。

/// Hero 固定深蓝底：Weebox 阅读页就是这个调子，且不随应用明暗主题变，
/// 白字在两种主题下都读得清。
const _heroBg = readingHeroBackground;

/// 阅读页固定深色调（与 Weebox 一致），文字与控件面不跟随应用明暗主题，
/// 否则浅色主题下的深色墨字落在深蓝底上会读不清。
const _ink = Colors.white;
const _inkSubtle = Color(0xB3FFFFFF);
const _field = Color(0x14FFFFFF);

class ReadingPage extends ConsumerStatefulWidget {
  const ReadingPage({super.key});

  @override
  ConsumerState<ReadingPage> createState() => _ReadingPageState();
}

class _ReadingPageState extends ConsumerState<ReadingPage> {
  final _searchController = TextEditingController();
  var _category = MangaDexCategory.all;
  var _sort = MangaDexSort.popular;
  var _query = '';
  Timer? _debounce;

  ({MangaDexCategory category, MangaDexSort sort, String query, int page})
      get _feedArgs => (category: _category, sort: _sort, query: _query, page: 1);

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  // 全库搜索走服务端，输入停 400ms 才发请求，避免每个字符都打一次接口。
  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (mounted) setState(() => _query = value.trim());
    });
  }

  void _switchCategory(MangaDexCategory category) {
    setState(() {
      _category = category;
      _query = '';
      _searchController.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final home = ref.watch(comicHomeProvider);
    final feed = ref.watch(readingFeedProvider(_feedArgs));
    final library = ref.watch(comicLibraryProvider);
    final progress = ref.watch(readingProgressProvider);
    return Scaffold(
      backgroundColor: _heroBg,
      body: _content(context, home, feed, library, progress),
    );
  }

  Widget _content(
    BuildContext context,
    AsyncValue<ComicHome> homeFeed,
    AsyncValue<ComicSearchResult> feed,
    AsyncValue<ComicLibraryState> library,
    AsyncValue<Map<String, int>> progress,
  ) {
    final width = MediaQuery.sizeOf(context).width;
    final gutter = AppResponsive.pageGutterFor(width);
    // 页面骨架不依赖数据：站点被拦时仍能看到分类、Hero 与入口，错误只落在列表区。
    final home = homeFeed.valueOrNull;
    // 首页「发烧」与「最新」两栏可能重复，按 id 合并后给三张入口卡当封面。
    final all = home == null
        ? const <ComicCard>[]
        : <String, ComicCard>{
            for (final card in [...home.trending, ...home.latest]) card.id: card,
          }.values.toList();
    final hero = home == null
        ? null
        : (home.trending.isNotEmpty
            ? home.trending.first
            : (home.latest.isEmpty ? null : home.latest.first));
    final wide = width >= 1100;

    return CustomScrollView(
      slivers: [
        // 主顶栏与二级筛选都压在同一张 Hero 背景图上（Weebox 式）：
        // 顶部三块合成一个 sliver，图片才能一起滚动、不被纯色块切断。
        SliverToBoxAdapter(child: _topStage(context, hero, all, gutter, wide)),
        if (!wide)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(gutter, 16, gutter, 0),
              child: _categoryCards(context, all),
            ),
          ),
        SliverToBoxAdapter(child: _feedHeader(context, gutter)),
        _feedSliver(feed, gutter, width),
        _librarySliver(library, progress, gutter),
      ],
    );
  }

  /// 列表标题随分类、排序、搜索词变化；右侧是排序档位。
  Widget _feedHeader(BuildContext context, double gutter) {
    String title;
    if (_category == MangaDexCategory.manhwa) {
      title = '热门韩漫';
    } else if (_category == MangaDexCategory.manga) {
      title = '热门漫画';
    } else {
      title = switch (_sort) {
        MangaDexSort.latest => '最新上架',
        MangaDexSort.rating => '高分漫画',
        _ => '热门漫画',
      };
    }
    if (_query.isNotEmpty) title = '搜索「$_query」';
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 28, gutter, 12),
      child: Row(
        children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: AppDesignTokens.accent, shape: BoxShape.circle)),
          const SizedBox(width: 10),
          Text(title, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: _ink)),
          const Spacer(),
          _sortChip('热门', MangaDexSort.popular),
          const SizedBox(width: 8),
          _sortChip('最新', MangaDexSort.latest),
          const SizedBox(width: 8),
          _sortChip('高分', MangaDexSort.rating),
        ],
      ),
    );
  }

  Widget _sortChip(String label, MangaDexSort value) {
    final selected = _sort == value;
    return PressScale(
      feedbackRadius: AppRadius.all(AppRadius.pill),
      child: InkWell(
        borderRadius: AppRadius.all(AppRadius.pill),
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        hoverColor: Colors.transparent,
        onTap: () => setState(() => _sort = value),
        child: Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(color: selected ? _ink : _field, borderRadius: AppRadius.all(AppRadius.pill)),
          alignment: Alignment.center,
          child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: selected ? _heroBg : _ink)),
        ),
      ),
    );
  }

  /// 列表区：按分类 / 排序 / 搜索词从 MangaDex 全库取，失败只影响这一块。
  Widget _feedSliver(AsyncValue<ComicSearchResult> feed, double gutter, double width) {
    if (_category == MangaDexCategory.novel) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 40),
          child: const _NovelNotice(),
        ),
      );
    }
    return feed.when(
      loading: () => const SliverToBoxAdapter(
        child: Padding(padding: EdgeInsets.symmetric(vertical: 48), child: Center(child: CircularProgressIndicator())),
      ),
      error: (error, _) => SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 40),
          child: SizedBox(
            height: 240,
            child: AppErrorView(error: error, onRetry: () => ref.invalidate(readingFeedProvider(_feedArgs))),
          ),
        ),
      ),
      data: (result) {
        if (result.items.isEmpty) {
          return SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 40),
              child: Text('没有匹配的漫画', style: TextStyle(color: _inkSubtle)),
            ),
          );
        }
        return SliverPadding(
          padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 40),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: width >= 1500 ? 6 : (width >= 1000 ? 5 : 3),
              childAspectRatio: .56,
              crossAxisSpacing: 14,
              mainAxisSpacing: 16,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) => _RankedCard(rank: index + 1, comic: result.items[index]),
              childCount: result.items.length,
            ),
          ),
        );
      },
    );
  }

  /// 我的书库：复用 comic_library.json 与阅读器的 comic_reader.json。
  Widget _librarySliver(AsyncValue<ComicLibraryState> library, AsyncValue<Map<String, int>> progress, double gutter) {
    final favorites = library.valueOrNull?.favorites ?? const <ComicCard>[];
    final later = library.valueOrNull?.watchLater ?? const <ComicCard>[];
    final items = <String, ComicCard>{
      for (final card in [...favorites, ...later]) card.id: card,
    }.values.toList();
    final saved = progress.valueOrNull ?? const <String, int>{};
    return SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 48),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(width: 8, height: 8, decoration: BoxDecoration(color: AppDesignTokens.accent, shape: BoxShape.circle)),
                const SizedBox(width: 10),
                Text('我的书库', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: _ink)),
              ],
            ),
            const SizedBox(height: 14),
            if (items.isEmpty)
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(color: _field, borderRadius: AppRadius.all(AppRadius.lg)),
                child: Row(
                  children: [
                    Icon(Symbols.bookmarks_rounded, color: _inkSubtle, size: 20),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text('还没有收藏 · 在漫画详情页或卡片右上角可加入书库', style: TextStyle(color: _inkSubtle, fontSize: 13)),
                    ),
                  ],
                ),
              )
            else
              SizedBox(
                height: 174,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 12),
                  itemBuilder: (context, index) => _LibraryCard(comic: items[index], page: saved[items[index].id]),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 顶部分类 / 搜索 / 导入条：Weebox 把三者并成一行，窄屏时换行。
  Widget _filterBar(BuildContext context, bool wide) {
    // Weebox：四个分类同处一个圆角药丸，只有选中项才是独立白胶囊。
    final chips = Container(
      height: 52,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: _field, borderRadius: AppRadius.all(AppRadius.pill)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _CategoryChip(label: '全部', color: null, selected: _category == MangaDexCategory.all, onTap: () => _switchCategory(MangaDexCategory.all)),
          _CategoryChip(label: '漫画', color: const Color(0xFFE5484D), selected: _category == MangaDexCategory.manga, onTap: () => _switchCategory(MangaDexCategory.manga)),
          _CategoryChip(label: '韩漫', color: const Color(0xFF8E4EC6), selected: _category == MangaDexCategory.manhwa, onTap: () => _switchCategory(MangaDexCategory.manhwa)),
          _CategoryChip(label: '轻小说', color: const Color(0xFFF5A524), selected: _category == MangaDexCategory.novel, onTap: () => _switchCategory(MangaDexCategory.novel)),
        ],
      ),
    );
    final search = SizedBox(
      width: wide ? 520 : double.infinity,
      height: 52,
      child: TextField(
        controller: _searchController,
        onChanged: _onSearchChanged,
        style: TextStyle(fontSize: 15, color: _ink),
        decoration: InputDecoration(
          hintText: '搜索标题',
          hintStyle: TextStyle(color: _inkSubtle),
          prefixIcon: Icon(Symbols.search_rounded, size: 20, color: _inkSubtle),
          filled: true,
          fillColor: _field,
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          border: OutlineInputBorder(borderRadius: AppRadius.all(AppRadius.pill), borderSide: BorderSide.none),
        ),
      ),
    );
    final importButton = PressScale(
      feedbackRadius: AppRadius.all(AppRadius.pill),
      child: InkWell(
        borderRadius: AppRadius.all(AppRadius.pill),
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        hoverColor: Colors.transparent,
        onTap: () => context.push('/comics/sources'),
        child: Container(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(color: _field, borderRadius: AppRadius.all(AppRadius.pill)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Symbols.dns_rounded, size: 20, color: _ink),
              const SizedBox(width: 8),
              Text('管理漫画源', style: TextStyle(fontSize: 15, color: _ink)),
            ],
          ),
        ),
      ),
    );
    if (!wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [chips, const SizedBox(height: 12), search, const SizedBox(height: 12), importButton],
      );
    }
    return Row(children: [chips, const SizedBox(width: 16), search, const Spacer(), importButton]);
  }

  /// 顶部舞台：主推图从窗口最上一直铺到 Hero 结束，主顶栏（AppShell 浮层）
  /// 与二级筛选都压在这张图上，和 Weebox 阅读页一样没有独立的导航栏底色。
  Widget _topStage(BuildContext context, ComicCard? hero, List<ComicCard> all, double gutter, bool wide) {
    const topBar = 64;
    // 二级筛选：40 上间距 + 52 控件 + 20 下间距。
    const filterHeight = 112;
    final height = (topBar + filterHeight + (wide ? 420 : 360)).toDouble();
    return SizedBox(
      height: height,
      child: Stack(
        children: [
          Positioned.fill(
            child: HeroBannerBackdrop(
              imageUrl: hero?.coverUrl ?? '',
              background: _heroBg,
              alignment: Alignment.centerRight,
              fallback: const ColoredBox(color: _heroBg),
            ),
          ),
          Positioned(
            top: topBar.toDouble(),
            left: gutter,
            right: gutter,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(0, 40, 0, 20),
              child: _filterBar(context, wide),
            ),
          ),
          Positioned(
            left: gutter,
            right: wide ? gutter + 600 : gutter,
            bottom: 48,
            child: hero == null
                ? const Text('暂无推荐', style: TextStyle(color: Colors.white, fontSize: 20))
                : _HeroCopy(hero: hero, onRead: () => _openReader(hero)),
          ),
          if (wide)
            Positioned(
              right: gutter,
              top: (topBar + filterHeight + 36).toDouble(),
              width: 560,
              child: _categoryCards(context, all),
            ),
        ],
      ),
    );
  }

  /// 三张入口卡片：漫画接到现有浏览页，韩漫/轻小说明确标注数据源待接入。
  Widget _categoryCards(BuildContext context, List<ComicCard> all) {
    String cover(int index) => index < all.length ? all[index].coverUrl : '';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(child: _EntryCard(title: '漫画', subtitle: '热门与经典', colors: const [Color(0xFF5A1420), Color(0xFF2A0A10)], coverUrl: cover(0), onTap: () => _switchCategory(MangaDexCategory.manga))),
            const SizedBox(width: 12),
            Expanded(child: _EntryCard(title: '韩漫', subtitle: '韩国条漫', colors: const [Color(0xFF35206B), Color(0xFF1A1038)], coverUrl: cover(1), onTap: () => _switchCategory(MangaDexCategory.manhwa))),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: _EntryCard(title: '轻小说', subtitle: '停不下来的小说', colors: const [Color(0xFF5A3C12), Color(0xFF2A1C08)], coverUrl: cover(2), onTap: () => _switchCategory(MangaDexCategory.novel))),
            const Expanded(child: SizedBox()),
          ],
        ),
      ],
    );
  }

  Future<void> _openReader(ComicCard hero) async {
    try {
      // 阅读器需要分页图片列表，首页只带了封面，先取详情再进。
      final detail = await ref.read(comicDetailProvider(hero.id).future);
      if (!mounted) return;
      await openComicReader(context, detail);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('加载章节失败，请打开详情后重试')));
      }
    }
  }

}

class _HeroCopy extends StatelessWidget {
  const _HeroCopy({required this.hero, required this.onRead});

  final ComicCard hero;
  final VoidCallback onRead;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(color: AppDesignTokens.accent.withValues(alpha: .9), borderRadius: AppRadius.all(AppRadius.xs)),
          child: const Text('漫画', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
        ),
        const SizedBox(height: 16),
        Text(hero.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 40, fontWeight: FontWeight.w800, color: Colors.white, height: 1.15)),
        const SizedBox(height: 10),
        Text('热门与经典 · 点击开始阅读', style: TextStyle(fontSize: 14, color: Colors.white.withValues(alpha: .72))),
        const SizedBox(height: 22),
        Wrap(
          spacing: 12,
          children: [
            FilledButton.icon(onPressed: onRead, icon: const Icon(Symbols.book_rounded, size: 18), label: const Text('阅读')),
            OutlinedButton.icon(
              onPressed: () => context.push('/comics/${hero.id}'),
              icon: const Icon(Symbols.info_rounded, size: 18),
              label: const Text('详情'),
              style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white54)),
            ),
          ],
        ),
      ],
    );
  }
}

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({required this.label, required this.color, required this.selected, required this.onTap});

  final String label;
  final Color? color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return PressScale(
      feedbackRadius: AppRadius.all(AppRadius.pill),
      child: InkWell(
        borderRadius: AppRadius.all(AppRadius.pill),
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        hoverColor: Colors.transparent,
        onTap: onTap,
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          decoration: BoxDecoration(
            color: selected ? _ink : Colors.transparent,
            borderRadius: AppRadius.all(AppRadius.pill),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (color != null) ...[
                Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                const SizedBox(width: 8),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: selected ? _heroBg : _ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EntryCard extends StatelessWidget {
  const _EntryCard({required this.title, required this.subtitle, required this.colors, required this.coverUrl, required this.onTap});

  final String title;
  final String subtitle;
  final List<Color> colors;
  final String coverUrl;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return PressScale(
      feedbackRadius: AppRadius.all(AppRadius.lg),
      child: InkWell(
        borderRadius: AppRadius.all(AppRadius.lg),
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        hoverColor: Colors.transparent,
        onTap: onTap,
        child: Container(
          height: 132,
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors),
            borderRadius: AppRadius.all(AppRadius.lg),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(title, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text(subtitle, style: TextStyle(color: Colors.white.withValues(alpha: .72), fontSize: 12)),
                  ],
                ),
              ),
              if (coverUrl.isNotEmpty)
                ClipRRect(
                  borderRadius: AppRadius.all(AppRadius.sm),
                  child: AppCachedNetworkImage(imageUrl: coverUrl, width: 62, height: 92, fit: BoxFit.cover),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RankedCard extends ConsumerWidget {
  const _RankedCard({required this.rank, required this.comic});

  final int rank;
  final ComicCard comic;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final library = ref.watch(comicLibraryProvider).valueOrNull;
    final saved = library?.favorites.any((item) => item.id == comic.id) ?? false;
    final id = comic.id;
    return PressScale(
      feedbackRadius: AppRadius.all(AppRadius.md),
      child: InkWell(
        borderRadius: AppRadius.all(AppRadius.md),
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        hoverColor: Colors.transparent,
        onTap: () => context.push('/comics/$id'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: ClipRRect(
                      borderRadius: AppRadius.all(AppRadius.md),
                      child: AppCachedNetworkImage(imageUrl: comic.coverUrl, fit: BoxFit.cover, width: double.infinity),
                    ),
                  ),
                  Positioned(
                    left: 8,
                    top: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(color: Colors.black.withValues(alpha: .72), borderRadius: AppRadius.all(AppRadius.xs)),
                      child: Text('$rank', style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w800)),
                    ),
                  ),
                  Positioned(
                    right: 8,
                    top: 8,
                    child: GestureDetector(
                      onTap: () => ref.read(comicLibraryProvider.notifier).setFavorite(comic, !saved),
                      child: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(color: Colors.black.withValues(alpha: .72), shape: BoxShape.circle),
                        child: Icon(
                          Symbols.favorite_rounded,
                          size: 17,
                          fill: saved ? 1 : 0,
                          color: saved ? AppDesignTokens.accent : Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(comic.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _ink)),
          ],
        ),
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
      decoration: BoxDecoration(color: _field, borderRadius: AppRadius.all(AppRadius.lg)),
      child: Row(
        children: [
          Icon(Symbols.info_rounded, color: _inkSubtle),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '轻小说：MangaDex 只收录漫画，AniList / Jikan 在当前网络不可达，Weebox 用的 RoyalRoad / NovelFull 等网页源尚未接入。该分区暂不提供内容。',
              style: TextStyle(color: _inkSubtle, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}

/// 书库卡片：封面 + 标题 + 阅读器已保存的进度。
class _LibraryCard extends StatelessWidget {
  const _LibraryCard({required this.comic, required this.page});

  final ComicCard comic;
  final int? page;

  @override
  Widget build(BuildContext context) {
    final id = comic.id;
    final number = page == null ? null : page! + 1;
    return PressScale(
      feedbackRadius: AppRadius.all(AppRadius.md),
      child: InkWell(
        borderRadius: AppRadius.all(AppRadius.md),
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        hoverColor: Colors.transparent,
        onTap: () => context.push('/comics/$id'),
        child: SizedBox(
          width: 112,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: AppRadius.all(AppRadius.md),
                child: AppCachedNetworkImage(imageUrl: comic.coverUrl, width: 112, height: 132, fit: BoxFit.cover),
              ),
              const SizedBox(height: 8),
              Text(comic.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _ink)),
              const SizedBox(height: 4),
              Text(number == null ? '未开始' : '读到第 $number 页', style: TextStyle(fontSize: 11, color: _inkSubtle)),
            ],
          ),
        ),
      ),
    );
  }
}
