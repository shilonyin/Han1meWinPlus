import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../data/local/comic_store.dart';
import '../../data/comic_repository.dart';
import '../../data/remote/mangadex_api.dart';
import '../../domain/models/comic.dart';
import '../comics/comic_pages.dart';
import '../comics/comic_source_manager.dart';
import '../shared/app_error.dart';
import '../shared/app_image_cache.dart';
import '../shared/hero_banner_backdrop.dart';
import '../shared/hero_theme.dart';
import '../shared/press_scale.dart';
import 'reading_source_picker.dart';
import '../comics/venerax_source_loader.dart';

/// Weebox「阅读」页：分类 / 全库搜索 / 排序 / 主推 Hero / 三类入口 / 排行 / 我的书库。
///
/// 列表走 [readingFeedProvider]（MangaDex 分类与排序），Hero 沿用
/// [comicHomeProvider] 的首页榜单。MangaDex 不含轻小说，该分区明确说明，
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

String categoryLabel(String name) => _categoryZh[name] ?? name;

/// explore 分区标题汉化：先去掉源名前缀（Picacg / MangaDex 等），
/// 再映射 Random/Latest/H24/D7/D30 等英文档位；未命中保留原文。
String sectionLabel(String title) {
  final cleaned = title
      .replaceFirst(
        RegExp(r'^(Picacg|MangaDex|Comick|Hitomi|JComic|Jm|JM)\s*',
            caseSensitive: false),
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
  final mapped = sections[cleaned];
  if (mapped != null) return mapped;
  return cleaned.isEmpty ? title : categoryLabel(cleaned);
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
  int get hashCode => Object.hash(label, section, category?.name, category?.param);
}

final readingCustomFeedProvider = FutureProvider.autoDispose
    .family<ComicSearchResult, ReadingFeedRequest>((ref, request) {
  ref.watch(readingSourceTickProvider);
  final repo = ref.watch(comicRepositoryProvider);
  final category = request.category;
  if (category != null) return repo.categoryFeed(category);
  return repo.sectionFeed(request.section ?? 0);
});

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
  final _category = MangaDexCategory.all;
  var _sort = MangaDexSort.popular;
  var _query = '';
  Timer? _debounce;
  // null = 推荐（原 explore 合并）；非空 = 某个分区或分类。
  ReadingFeedRequest? _custom;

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
        SliverToBoxAdapter(child: _topStage(context, hero, gutter, wide)),
        // 数据源上下文：33 个 VeneraX 源的身份与切换入口收在 Hero 与列表之间。
        SliverToBoxAdapter(child: ReadingSourceBar(gutter: gutter)),
        SliverToBoxAdapter(child: _taxonomyBar(context, gutter)),
        SliverToBoxAdapter(child: _quickCategoryBar(context, gutter)),
        SliverToBoxAdapter(child: _feedHeader(context, gutter)),
        _feedSliver(feed, gutter, width),
        _librarySliver(library, progress, gutter),
      ],
    );
  }


  /// 分类层：推荐 + 当前源 explore 分区 + category 分类入口。
  /// 分区/分类名全部来自源脚本，不再只有「热门漫画」一个假分类。
  Widget _taxonomyBar(BuildContext context, double gutter) {
    final sections =
        ref.watch(readingSectionsProvider).valueOrNull ?? const <VeneraExploreSection>[];
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 18, gutter, 0),
      child: SizedBox(
        height: 40,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            _TaxonomyChip(
              label: '推荐',
              selected: _custom == null,
              onTap: () => setState(() => _custom = null),
            ),
            for (final section in sections)
              _TaxonomyChip(
                label: sectionLabel(section.title),
                selected: _custom?.section == section.index,
                onTap: () => setState(() {
                  _custom = ReadingFeedRequest(
                    label: sectionLabel(section.title),
                    section: section.index,
                  );
                }),
              ),
            _TaxonomyChip(
              label: '分类',
              icon: Symbols.grid_view_rounded,
              selected: _custom?.category != null,
              onTap: () => _openCategories(context),
            ),
          ],
        ),
      ),
    );
  }


  /// 首屏常用分类排：从当前源分类里挑出高频主题，点一下直接进内容。
  Widget _quickCategoryBar(BuildContext context, double gutter) {
    final items = ref.watch(readingCategoriesProvider).valueOrNull ??
        const <VeneraCategoryItem>[];
    if (items.isEmpty) return const SizedBox.shrink();
    final quick = <VeneraCategoryItem>[];
    for (final name in _quickCategoryNames) {
      for (final item in items) {
        if (item.name == name) {
          quick.add(item);
          break;
        }
      }
    }
    if (quick.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 12, gutter, 0),
      child: SizedBox(
        height: 40,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            Padding(
              padding: const EdgeInsets.only(right: 12, top: 8),
              child: Text(
                '常用',
                style: TextStyle(color: _inkSubtle, fontSize: 13),
              ),
            ),
            for (final item in quick)
              _TaxonomyChip(
                label: categoryLabel(item.name),
                selected: _custom?.category?.name == item.name,
                onTap: () => setState(() {
                  _custom = ReadingFeedRequest(
                    label: categoryLabel(item.name),
                    category: item,
                  );
                }),
              ),
          ],
        ),
      ),
    );
  }

  /// category.parts 的分类弹层：按分组展示源脚本声明的真实分类。
  Future<void> _openCategories(BuildContext context) async {
    final List<VeneraCategoryItem> items =
        ref.read(readingCategoriesProvider).valueOrNull ??
            await ref.read(readingCategoriesProvider.future);
    if (!mounted || !context.mounted) return;
    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('当前源没有分类接口')),
      );
      return;
    }
    final parts = <String, List<VeneraCategoryItem>>{};
    for (final item in items) {
      parts.putIfAbsent(item.part, () => []).add(item);
    }
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF14161F),
        title: const Text('漫画分类'),
        content: SizedBox(
          width: 620,
          height: 480,
          child: ListView(
            children: [
              for (final entry in parts.entries) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 10),
                  child: Text(
                    entry.key,
                    style: const TextStyle(
                      color: Colors.white,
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
                        label: categoryLabel(item.name),
                        selected: _custom?.category?.name == item.name,
                        onTap: () {
                          setState(() {
                            _custom = ReadingFeedRequest(
                              label: '${item.part} · ${categoryLabel(item.name)}',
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
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('关闭'),
          ),
        ],
      ),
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
    if (_custom != null) title = _custom!.label;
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
              childAspectRatio: .68,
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

  /// 顶部搜索条：只做漫画，分类 chips 与占位入口已删，保留真功能搜索。
  Widget _filterBar(BuildContext context, bool wide) {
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
    // 源切换与管理在 ReadingSourceBar；分类维度对单一漫画源无意义。
    return search;
  }

  /// 顶部舞台：主推图从窗口最上一直铺到 Hero 结束，主顶栏（AppShell 浮层）
  /// 与二级筛选都压在这张图上，和 Weebox 阅读页一样没有独立的导航栏底色。
  Widget _topStage(BuildContext context, ComicCard? hero, double gutter, bool wide) {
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
            right: wide ? gutter + 240 : gutter,
            bottom: 48,
            child: hero == null
                ? const Text('暂无推荐', style: TextStyle(color: Colors.white, fontSize: 20))
                : _HeroCopy(hero: hero, onRead: () => _openReader(hero)),
          ),
        ],
      ),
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
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: PressScale(
        feedbackRadius: AppRadius.all(AppRadius.pill),
        child: InkWell(
          borderRadius: AppRadius.all(AppRadius.pill),
          onTap: onTap,
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: selected ? _ink : _field,
              borderRadius: AppRadius.all(AppRadius.pill),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 16, color: selected ? _heroBg : _ink),
                  const SizedBox(width: 6),
                ],
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: selected ? _heroBg : _ink,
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
        // 参考 yumezone 的 FEATURED/07 + 10 TOTAL：源身份提到 Hero 文案最上方。
        ListenableBuilder(
          listenable: ComicSourceManager.instance,
          builder: (context, _) {
            final manager = ComicSourceManager.instance;
            final name = manager.active?.name ?? '内置 MangaDex';
            return Text(
              'SOURCE / $name  ·  ${manager.sources.length} TOTAL',
              style: TextStyle(
                color: Colors.white.withValues(alpha: .62),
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
