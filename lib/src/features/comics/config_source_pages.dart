import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import '../../data/remote/comic_source_config.dart';
import '../../data/remote/web_comic_source_api.dart';
import '../../domain/models/comic.dart';
import '../shared/app_image_cache.dart';
import 'comic_pages.dart' show openComicReader;
import '../shared/press_scale.dart';

/// 配置化漫画源的浏览页：抓列表 → 点进详情。
///
/// 这是「导入的源真正能用」的入口：之前只做了导入与管理，没有浏览链路。
class ConfigSourceFeedPage extends ConsumerStatefulWidget {
  const ConfigSourceFeedPage({super.key, required this.source});

  final ComicSourceConfig source;

  @override
  ConsumerState<ConfigSourceFeedPage> createState() =>
      _ConfigSourceFeedPageState();
}

class _ConfigSourceFeedPageState extends ConsumerState<ConfigSourceFeedPage> {
  final _api = WebComicSourceApi();
  late Future<List<ComicCard>> _future;

  @override
  void initState() {
    super.initState();
    _future = _api.fetchList(widget.source);
  }

  @override
  void dispose() {
    _api.dispose();
    super.dispose();
  }

  void _retry() {
    setState(() => _future = _api.fetchList(widget.source));
  }

  @override
  Widget build(BuildContext context) {
    final ink = AppDesignTokens.inkOf(context);
    return Scaffold(
      appBar: AppBar(
        leading: PressScale(child: IconButton(
          tooltip: '返回',
          onPressed: () => _goBack(context),
          icon: const Icon(Symbols.arrow_back_rounded),
        )),
        title: Text(widget.source.name),
        actions: [
          PressScale(child: IconButton(
            tooltip: '刷新',
            onPressed: _retry,
            icon: const Icon(Symbols.refresh_rounded),
          )),
        ],
      ),
      body: FutureBuilder<List<ComicCard>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return _errorView(snapshot.error, ink);
          }
          final items = snapshot.data ?? const <ComicCard>[];
          if (items.isEmpty) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Symbols.search_off_rounded, size: 44, color: ink),
                  const SizedBox(height: 12),
                  const Text('这个源的列表页没有抓到内容'),
                  const SizedBox(height: 6),
                  Text(
                    '可能需要在漫画源里补 category_list_dom / category_url',
                    style: TextStyle(fontSize: 12, color: ink),
                  ),
                ],
              ),
            );
          }
          final width = MediaQuery.sizeOf(context).width;
          final columns = width >= 1500 ? 6 : (width >= 1000 ? 5 : 3);
          return GridView.builder(
            padding: const EdgeInsets.all(20),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              childAspectRatio: .68,
              crossAxisSpacing: 14,
              mainAxisSpacing: 16,
            ),
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              return PressScale(
                feedbackRadius: AppRadius.all(AppRadius.md),
                child: InkWell(
                  hoverColor: Colors.transparent,
                  highlightColor: Colors.transparent,
                  borderRadius: AppRadius.all(AppRadius.md),
                  onTap: () => context.push(
                    '/comics/source-detail',
                    extra: ConfigSourceDetailTarget(widget.source, item),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: AppRadius.all(AppRadius.md),
                          child: AppCachedNetworkImage(
                            imageUrl: item.coverUrl,
                            width: double.infinity,
                            fit: BoxFit.cover,
                            memCacheWidth: 480,
                            errorWidget: (_, __, ___) => ColoredBox(
                              color: AppDesignTokens.surfaceOf(context),
                              child: Icon(Symbols.broken_image_rounded,
                                  color: ink),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        item.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  Widget _errorView(Object? error, Color ink) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Symbols.cloud_off_rounded, size: 44, color: ink),
              const SizedBox(height: 12),
              const Text('抓取失败'),
              const SizedBox(height: 8),
              Text('$error',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11, color: ink)),
              const SizedBox(height: 16),
              PressScale(child: FilledButton(onPressed: _retry, child: const Text('重试'))),
            ],
          ),
        ),
      );

  void _goBack(BuildContext context) {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    } else {
      context.go('/comics/sources');
    }
  }
}

/// 进详情页要带两个东西：源配置 + 列表项的详情页地址。
class ConfigSourceDetailTarget {
  const ConfigSourceDetailTarget(this.source, this.card);
  final ComicSourceConfig source;
  final ComicCard card;
}

/// 配置源的详情页：抓标题/封面/简介/章节，点章节进阅读器。
class ConfigSourceDetailPage extends ConsumerStatefulWidget {
  const ConfigSourceDetailPage({super.key, required this.target});

  final ConfigSourceDetailTarget target;

  @override
  ConsumerState<ConfigSourceDetailPage> createState() =>
      _ConfigSourceDetailPageState();
}

class _ConfigSourceDetailPageState
    extends ConsumerState<ConfigSourceDetailPage> {
  final _api = WebComicSourceApi();
  late Future<ComicDetail> _future;
  String? _loadingChapter;

  @override
  void initState() {
    super.initState();
    _future = _api.fetchDetail(
      widget.target.source,
      widget.target.card.id,
    );
  }

  @override
  void dispose() {
    _api.dispose();
    super.dispose();
  }

  void _retry() {
    setState(() => _future = _api.fetchDetail(
          widget.target.source,
          widget.target.card.id,
        ));
  }

  Future<void> _openChapter(ComicDetail comic, ComicChapter chapter) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _loadingChapter = chapter.id);
    messenger.showSnackBar(
      const SnackBar(content: Text('正在加载章节…'), duration: Duration(seconds: 2)),
    );
    try {
      final images = await _api.fetchChapterImages(
        widget.target.source,
        chapter.id,
      );
      if (!mounted || !context.mounted) return;
      if (images.isEmpty) {
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(
          const SnackBar(content: Text('这一章没抓到图片，可能需要 img_dom 或解密脚本')),
        );
        setState(() => _loadingChapter = null);
        return;
      }
      final detail = comic.copyWith(
        imageUrls: images,
        pageCount: images.length,
        currentChapterId: chapter.id,
      );
      messenger.hideCurrentSnackBar();
      openComicReader(context, detail);
    } catch (error) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(content: Text('章节加载失败：$error')));
    } finally {
      if (mounted) setState(() => _loadingChapter = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ink = AppDesignTokens.inkOf(context);
    return Scaffold(
      appBar: AppBar(
        leading: PressScale(child: IconButton(
          tooltip: '返回',
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Symbols.arrow_back_rounded),
        )),
        title: Text(widget.target.source.name),
      ),
      body: FutureBuilder<ComicDetail>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Symbols.cloud_off_rounded, size: 44, color: ink),
                  const SizedBox(height: 12),
                  const Text('详情抓取失败'),
                  const SizedBox(height: 8),
                  Text('${snapshot.error}',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 11, color: ink)),
                  const SizedBox(height: 16),
                  PressScale(child: FilledButton(onPressed: _retry, child: const Text('重试'))),
                ],
              ),
            );
          }
          final comic = snapshot.data!;
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: AppRadius.all(AppRadius.md),
                    child: AppCachedNetworkImage(
                      imageUrl: comic.coverUrl,
                      width: 116,
                      height: 174,
                      fit: BoxFit.cover,
                      memCacheWidth: 480,
                      errorWidget: (_, __, ___) => const SizedBox(
                        width: 116,
                        height: 174,
                        child: Icon(Symbols.broken_image_rounded),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(comic.title,
                            style: const TextStyle(
                                fontSize: 22, fontWeight: FontWeight.w700)),
                        if (comic.artist != null && comic.artist!.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(comic.artist!,
                              style: TextStyle(fontSize: 12, color: ink)),
                        ],
                        const SizedBox(height: 10),
                        Text('共 ${comic.chapters.length} 章',
                            style: TextStyle(fontSize: 12, color: ink)),
                      ],
                    ),
                  ),
                ],
              ),
              if (comic.description != null &&
                  comic.description!.isNotEmpty) ...[
                const SizedBox(height: 20),
                const Text('简介',
                    style:
                        TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                Text(comic.description!,
                    style: TextStyle(fontSize: 13, height: 1.5, color: ink)),
              ],
              const SizedBox(height: 20),
              const Text('章节',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              if (comic.chapters.isEmpty)
                Text('没抓到章节：检查 chapter_link_dom 与 chapter_url_pattern',
                    style: TextStyle(fontSize: 12, color: ink)),
              for (final chapter in comic.chapters)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: _loadingChapter == chapter.id
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Symbols.article_rounded, size: 18),
                  title: Text(
                    chapter.title.isEmpty ? '第 ${chapter.number} 话' : chapter.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(chapter.number,
                      style: TextStyle(fontSize: 11, color: ink)),
                  trailing: const Icon(Symbols.chevron_right_rounded, size: 18),
                  onTap: _loadingChapter == null
                      ? () => _openChapter(comic, chapter)
                      : null,
                ),
            ],
          );
        },
      ),
    );
  }
}
