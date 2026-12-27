import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import '../../domain/models/video_title.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'floating_player.dart';
import '../../core/video_player_shutdown.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_responsive.dart';
import '../../core/app_radius.dart';
import '../../core/decode_size.dart';
import '../../core/developer_mode.dart';
import '../../core/local_media_proxy.dart';
import '../../core/window_chrome.dart';
import '../../data/remote/han1me_api.dart';
import '../../domain/models/search_query.dart';
import '../../domain/models/video.dart';
import '../settings/settings_controller.dart';
import '../shared/app_image_cache.dart';
import '../shared/app_page_transition.dart';
import '../shared/ink_action.dart';
import '../shared/motion_widgets.dart';
import '../shared/press_scale.dart';
import '../shared/profile_hero_widgets.dart' show tabSectionMinBodyHeight;
import 'back_pill_button.dart';
import '../shared/hero_banner_backdrop.dart';
import '../shared/hero_theme.dart';
import 'video_actions.dart';
import 'video_comments.dart';
import 'video_controller.dart';
import 'video_player_panel.dart';

/// 开播后主窗口隐藏顶部导航，保留播放器的独立操作区。
final ValueNotifier<bool> videoPagePlaying = ValueNotifier<bool>(false);

class VideoDetailImmersiveView extends ConsumerStatefulWidget {
  const VideoDetailImmersiveView({
    super.key,
    required this.video,
    required this.onBack,
    this.onHome,
    this.onPrevious,
    this.onNext,
    this.onEpisodeSelected,
    this.hidePlayerTopBar = false,
    this.exitOnBack = false,
    this.initialTab,
    this.highlightCommentId,
    this.highlightReplyId,
  });

  final VideoDetail video;
  final VoidCallback onBack;

  /// 缓存直达播放：返回弹出整页回缓存页，而不是退到详情 Hero。
  final bool exitOnBack;
  final VoidCallback? onHome;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final ValueChanged<VideoCard>? onEpisodeSelected;
  final bool hidePlayerTopBar;
  final String? initialTab;
  final String? highlightCommentId;
  final String? highlightReplyId;

  @override
  ConsumerState<VideoDetailImmersiveView> createState() =>
      _VideoDetailImmersiveViewState();
}

class _VideoDetailImmersiveViewState
    extends ConsumerState<VideoDetailImmersiveView> {
  /// 是否已经点过「开始观看」。进详情页先看 Hero，点了才创建播放器。
  bool _playing = false;
  int _tab = 0;
  bool _grid = true;
  final _search = TextEditingController();
  final _scroll = ScrollController();
  final _heroKey = GlobalKey();

  @override
  void didUpdateWidget(VideoDetailImmersiveView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.video.id != oldWidget.video.id) {
      _search.clear();
      _tab = 0;
      if (_scroll.hasClients) _scroll.jumpTo(0);
      if (!_playing) _warmUpPrimarySource();
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.initialTab == 'comments' ||
        (widget.highlightCommentId?.isNotEmpty ?? false)) {
      _tab = 2;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ref.read(videoTabProvider(widget.video.id).notifier).state = 1;
        }
      });
    }
    if (pendingAutoPlayId.value == widget.video.id || floatingMiniMode.value) {
      pendingAutoPlayId.value = null;
      _playing = true;
      videoPagePlaying.value = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) videoPagePlaying.value = true;
      });
    } else {
      // 用户停留在详情 Hero 浏览简介/标签时，提前预热主清晰度前 256KB 与 CDN 连接，
      // 等真正点击「开始观看」时可零延迟吐出 MP4 头秒开起播。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_playing) _warmUpPrimarySource();
      });
    }
  }

  void _warmUpPrimarySource() {
    if (developerMode.value || widget.video.sources.isEmpty) return;
    final settings = ref.read(settingsProvider).valueOrNull;
    final preferred = settings?.preferredQuality ?? 720;
    final candidate = pickSourceToLoad(
      sources: widget.video.sources,
      preferredQuality: preferred,
      settingsHasError: true,
    );
    if (candidate == null ||
        !LocalMediaProxy.isProgressiveNetworkUrl(candidate.url)) {
      return;
    }
    final getchuTrailer = widget.video.id.startsWith('getchu-');
    final headers = <String, String>{
      ...?candidate.headers,
      if (candidate.headers == null) 'User-Agent': Han1meApi.userAgent,
      if (candidate.headers == null && settings != null)
        'Referer': getchuTrailer
            ? 'https://www.getchu.com/'
            : '${settings.resolvedBaseUrl}/watch?v=${widget.video.id}',
    };
    unawaited(LocalMediaProxy.instance.warmUp(candidate.url, headers: headers));
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// 「立即播放 / 开始观看」：在本页内嵌播放器里开播。
  void _play() {
    if (!mounted) return;
    ref.read(videoTabProvider(widget.video.id).notifier).state = 0;
    setState(() => _playing = true);
    videoPagePlaying.value = true;
  }

  @override
  Widget build(BuildContext context) {
    final video = widget.video;
    if (_playing) {
      return ColoredBox(
        color: Colors.black,
        child: VideoPlayerPanel(
          video: video,
          onBack: () {
            if (!mounted) return;
            // 缓存直达播放没有在线详情 Hero 可退：返回弹出整页回进入前的缓存页。
            if (widget.exitOnBack) {
              widget.onBack();
              return;
            }
            VideoPlayerShutdown.pauseAll();
            WindowChrome.visible.value = true;
            ref.read(videoTabProvider(widget.video.id).notifier).state =
                _tab == 2 ? 1 : 0;
            setState(() => _playing = false);
            videoPagePlaying.value = false;
          },
          onHome: widget.onHome,
          onPrevious: widget.onPrevious,
          onNext: widget.onNext,
          onEpisodeSelected: widget.onEpisodeSelected,
          hideTopBar: false,
        ),
      );
    }
    final l = AppLocalizations.of(context)!;
    final width = MediaQuery.sizeOf(context).width;
    final gutter = AppResponsive.gutterFor(width);
    final surface = AppDesignTokens.surfaceOf(context);
    final labels = [
      l.overview,
      if (video.playlist.isNotEmpty) l.episodeList,
      l.comments,
      if (video.related.isNotEmpty) l.relatedVideos,
    ];
    final indices = [
      0,
      if (video.playlist.isNotEmpty) 1,
      2,
      if (video.related.isNotEmpty) 3,
    ];
    final selected = indices.contains(_tab) ? _tab : 0;
    void select(VideoCard item) {
      final callback = widget.onEpisodeSelected;
      if (callback != null) {
        callback(item);
        return;
      }
      context.push('/video/${item.id}');
    }

    return ColoredBox(
      color: surface,
      child: LayoutBuilder(
        builder: (context, constraints) => CustomScrollView(
          controller: _scroll,
          scrollCacheExtent: const ScrollCacheExtent.pixels(1200),
          slivers: [
            // 顶栏悬浮在详情页上方（由 VideoPage 的 GlassScrollEdge 柔和承接滚动内容），
            // 这里只保留透明停靠占位让下方 TabBar 在 y=64 处吸顶，不再绘制硬切纯色横带。
            const PinnedHeaderSliver(child: SizedBox(height: 64)),
            SliverToBoxAdapter(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    top: -64,
                    child: HeroBannerBackdrop(
                      imageUrl: video.coverUrl ?? '',
                      background: surface,
                      alignment: const Alignment(.35, -.18),
                      posterFraction: AppResponsive.isCompact(width) ? null : .79,
                      bottomFadeStart: AppResponsive.isCompact(width) ? 0 : .30,
                      fallback: const _HeroFallback(),
                    ),
                  ),
                  _Hero(
                    key: _heroKey,
                    video: video,
                    onBack: widget.onBack,
                    onPlay: _play,
                  ),
                ],
              ),
            ),
            PinnedHeaderSliver(
              child: ColoredBox(
                color: surface,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: gutter),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          color: AppDesignTokens.dividerOf(context),
                        ),
                      ),
                    ),
                    child: DefaultTabController(
                      key: ValueKey((video.id, labels.length)),
                      initialIndex: indices.indexOf(selected),
                      length: labels.length,
                      child: TabBar(
                        isScrollable: true,
                        tabAlignment: TabAlignment.start,
                        dividerColor: Colors.transparent,
                        splashBorderRadius: BorderRadius.circular(AppRadius.sm),
                        indicatorColor: AppDesignTokens.accentOf(context),
                        indicatorWeight: 3,
                        labelPadding: const EdgeInsets.only(right: 24),
                        labelColor: heroInkOf(context),
                        unselectedLabelColor: heroInkSubtleOf(context),
                        labelStyle: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                        unselectedLabelStyle: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                        onTap: (index) {
                          final tab = indices[index];
                          final heroSize = _heroKey.currentContext?.size;
                          if (_scroll.hasClients && heroSize != null) {
                            if (_scroll.offset > heroSize.height)
                              _scroll.jumpTo(heroSize.height);
                          }
                          if (_tab != tab) {
                            setState(() => _tab = tab);
                            ref.read(videoTabProvider(video.id).notifier).state =
                                tab == 2 ? 1 : 0;
                          }
                        },
                        tabs: [
                          for (final (index, label) in labels.indexed)
                            InkTab(
                              height: AppResponsive.scaled(context, 52),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(label),
                                  if (indices[index] == 2 &&
                                      (video.commentCount ?? 0) > 0) ...[
                                    const SizedBox(width: 6),
                                    RollingNumber(
                                      text: '${video.commentCount}',
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            AppSliverFadeTransition(
              transitionKey: selected,
              sliver: selected == 0
                  ? SliverToBoxAdapter(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: tabSectionMinBodyHeight(
                            MediaQuery.sizeOf(context).height,
                            reservedTop: 220,
                          ),
                        ),
                        child: _OverviewTab(video: video),
                      ),
                    )
                  : selected == 2
                  ? SliverPadding(
                      padding: EdgeInsets.symmetric(horizontal: gutter - 16),
                      sliver: VideoCommentSlivers(
                        video: video,
                        highlightCommentId: widget.highlightCommentId,
                        highlightReplyId: widget.highlightReplyId,
                      ),
                    )
                  : selected == 1
                  ? _EpisodeSection(
                      viewportWidth: constraints.maxWidth,
                      video: video,
                      onSelected: select,
                      search: _search,
                      grid: _grid,
                      onGridChanged: (value) => setState(() => _grid = value),
                    )
                  : SliverToBoxAdapter(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: tabSectionMinBodyHeight(
                            MediaQuery.sizeOf(context).height,
                            reservedTop: 220,
                          ),
                        ),
                        child: _RelatedTab(video: video, onSelected: select),
                      ),
                    ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 48)),
          ],
        ),
      ),
    );
  }
}

class _EpisodeSection extends StatelessWidget {
  const _EpisodeSection({
    required this.viewportWidth,
    required this.video,
    required this.onSelected,
    required this.search,
    required this.grid,
    required this.onGridChanged,
  });
  final double viewportWidth;
  final VideoDetail video;
  final ValueChanged<VideoCard> onSelected;
  final TextEditingController search;
  final bool grid;
  final ValueChanged<bool> onGridChanged;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final gutter = AppResponsive.gutterFor(MediaQuery.sizeOf(context).width);
    final accent = AppDesignTokens.accentOf(context);
    final muted = AppDesignTokens.inkSubtleOf(context);
    Widget toggle(bool value) => PressScale(
      child: IconButton(
        isSelected: grid == value,
        tooltip: value ? l.switchToGrid : l.switchToList,
        onPressed: () => onGridChanged(value),
        icon: Icon(
          value ? Symbols.grid_view_rounded : Symbols.view_list_rounded,
          color: grid == value ? accent : muted,
          size: 20,
        ),
      ),
    );
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(gutter, 20, gutter, 8),
      sliver: SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: AppResponsive.scaled(context, 340),
                      ),
                      child: TextField(
                        controller: search,
                        style: TextStyle(
                          fontSize: 14,
                          color: AppDesignTokens.inkOf(context),
                        ),
                        decoration: InputDecoration(
                          isDense: true,
                          filled: true,
                          fillColor: AppDesignTokens.fieldFillOf(context),
                          hintText: l.searchEpisodes,
                          prefixIcon: const Icon(
                            Symbols.search_rounded,
                            size: 19,
                          ),
                          suffixIcon: ValueListenableBuilder(
                            valueListenable: search,
                            builder: (context, value, _) => value.text.isEmpty
                                ? const SizedBox.shrink()
                                : PressScale(
                                    child: IconButton(
                                      tooltip: l.clear,
                                      onPressed: search.clear,
                                      icon: const Icon(
                                        Symbols.close_rounded,
                                        size: 18,
                                      ),
                                    ),
                                  ),
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                            borderSide: BorderSide.none,
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                            borderSide: BorderSide(color: accent),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                toggle(true),
                toggle(false),
              ],
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 16)),
          ValueListenableBuilder(
            valueListenable: search,
            builder: (context, value, _) {
              final q = value.text.toLowerCase().trim();
              // 序号来自原播放列表，搜索结果不重新编号。
              final entries = video.playlist.indexed
                  .where((entry) {
                    final (index, item) = entry;
                    return q.isEmpty ||
                        item.title.toLowerCase().contains(q) ||
                        item.id.toLowerCase().contains(q) ||
                        (index + 1).toString() == q;
                  })
                  .toList(growable: false);
              if (entries.isEmpty)
                return SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Text(
                      l.noMatchingEpisodes,
                      style: TextStyle(color: muted),
                    ),
                  ),
                );
              Widget buildItem(BuildContext context, int index) {
                final (number, item) = entries[index];
                return _EpisodeTile(
                  key: ValueKey(item.id),
                  item: item,
                  number: number + 1,
                  grid: grid,
                  current: item.id == video.id,
                  cover: item.coverUrl.isNotEmpty
                      ? item.coverUrl
                      : (video.coverUrl ?? ''),
                  onTap: () => onSelected(item),
                );
              }

              if (!grid)
                return SliverList.builder(
                  itemCount: entries.length,
                  itemBuilder: buildItem,
                );
              final contentWidth = (viewportWidth - gutter * 2).clamp(
                0.0,
                double.infinity,
              );
              final columns =
                  ((contentWidth + 16) /
                          (AppResponsive.scaled(context, 208) + 16))
                      .floor()
                      .clamp(1, 7);
              final width = (contentWidth - 16 * (columns - 1)) / columns;
              return SliverGrid.builder(
                itemCount: entries.length,
                itemBuilder: buildItem,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: 16,
                  mainAxisSpacing: 16,
                  mainAxisExtent:
                      width * 9 / 16 +
                      12 +
                      MediaQuery.textScalerOf(context).scale(38),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _EpisodeTile extends StatelessWidget {
  const _EpisodeTile({
    super.key,
    required this.item,
    required this.number,
    required this.grid,
    required this.current,
    required this.cover,
    required this.onTap,
  });
  final VideoCard item;
  final int number;
  final bool grid, current;
  final String cover;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final accent = AppDesignTokens.accentOf(context);
    final muted = AppDesignTokens.inkSubtleOf(context);
    final radius = BorderRadius.circular(AppRadius.sm);
    final title = Text(
      episodeTitleAfterNumber(item.title, number),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 14,
        height: 1.32,
        fontWeight: current ? FontWeight.w700 : FontWeight.w500,
        color: current ? accent : AppDesignTokens.inkOf(context),
      ),
    );
    final ordinal = Text(
      number.toString().padLeft(2, '0'),
      style: TextStyle(
        color: current ? accent : muted,
        fontSize: 13,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    final thumbnail = ClipRRect(
      borderRadius: radius,
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: Stack(
          fit: StackFit.expand,
          children: [
            LayoutBuilder(
              builder: (context, c) {
                final fallback = ColoredBox(
                  color: AppDesignTokens.fieldFillOf(context),
                  child: Icon(Symbols.movie_rounded, color: muted),
                );
                if (cover.isEmpty) return fallback;
                return AppCachedNetworkImage(
                  imageUrl: cover,
                  fit: BoxFit.cover,
                  memCacheWidth: DecodeSize.forCard(
                    c.maxWidth,
                    MediaQuery.devicePixelRatioOf(context),
                  ),
                  errorWidget: (_, __, ___) => fallback,
                );
              },
            ),
            if ((item.duration ?? '').isNotEmpty && grid)
              Positioned(
                right: 8,
                bottom: 8,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: .72),
                    borderRadius: BorderRadius.circular(AppRadius.xs),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    child: Text(
                      item.duration!,
                      style: const TextStyle(color: Colors.white, fontSize: 11),
                    ),
                  ),
                ),
              ),
            if (current)
              DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: accent, width: 2),
                  borderRadius: radius,
                ),
              ),
          ],
        ),
      ),
    );
    return Semantics(
      selected: current,
      button: true,
      child: Tooltip(
        message: item.displayTitle,
        child: PressScale(
          scale: .985,
          child: InkWell(
            onTap: item.id.isEmpty ? null : onTap,
            borderRadius: radius,
            hoverColor: accent.withValues(alpha: .06),
            focusColor: accent.withValues(alpha: .12),
            child: grid
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      thumbnail,
                      const SizedBox(height: 8),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ordinal,
                          const SizedBox(width: 10),
                          Expanded(child: title),
                        ],
                      ),
                    ],
                  )
                : Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 8,
                      horizontal: 8,
                    ),
                    child: Row(
                      children: [
                        ordinal,
                        const SizedBox(width: 16),
                        SizedBox(width: 96, child: thumbnail),
                        const SizedBox(width: 16),
                        Expanded(child: title),
                        if (current) ...[
                          const SizedBox(width: 8),
                          Icon(
                            Symbols.play_arrow_rounded,
                            color: accent,
                            fill: 1,
                            size: 18,
                          ),
                        ],
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

class _Hero extends ConsumerWidget {
  const _Hero({
    super.key,
    required this.video,
    required this.onBack,
    required this.onPlay,
  });
  final VideoDetail video;
  final VoidCallback onBack;
  final VoidCallback onPlay;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context)!;
    final actions = videoActionsFor(context, ref, video);
    final playlist = actions.firstWhere(
      (a) => a.kind == VideoActionKind.playlist,
    );
    final artist = video.artist?.trim() ?? '';
    final genre = video.genre?.trim() ?? '';
    final metadata = [
      if ((video.uploadDate ?? '').isNotEmpty) video.uploadDate!,
      if (video.playlist.isNotEmpty) l.totalEpisodeCount(video.playlist.length),
      if ((video.duration ?? '').isNotEmpty) video.duration!,
      if ((video.rating ?? '').isNotEmpty) '${l.rating} ${video.rating}',
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final gutter = AppResponsive.gutterFor(box.maxWidth);
        final wide = !AppResponsive.isCompact(box.maxWidth);
        final scale = MediaQuery.textScalerOf(context).scale(1);
        final available = box.maxWidth - 2 * gutter;
        final height = (video.coverUrl ?? '').isEmpty
            ? 0.0
            : (MediaQuery.sizeOf(context).height * .52).clamp(
                wide ? 348.0 : 284.0,
                wide ? 500.0 : 390.0,
              );
        final lineWidth = wide
            ? (available * .50).clamp(420.0, 820.0)
            : available;
        final full = available >= 510 * scale;
        return ConstrainedBox(
          constraints: BoxConstraints(minHeight: height),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              gutter,
              AppResponsive.scaled(context, 20),
              gutter,
              24,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                BackPillButton(onTap: onBack),
                Padding(
                  padding: EdgeInsets.only(top: wide ? 48 : 32),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: lineWidth,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (artist.isNotEmpty || genre.isNotEmpty) ...[
                              Text(
                                [
                                  if (artist.isNotEmpty) artist,
                                  if (genre.isNotEmpty && genre != artist)
                                    genre,
                                ].join('    /    '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: heroInkSubtleOf(context),
                                ),
                              ),
                              const SizedBox(height: 10),
                            ],
                            Semantics(
                              header: true,
                              child: Tooltip(
                                message: video.title,
                                child: Text(
                                  video.displayTitle,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: wide ? 36 : 27,
                                    height: 1.2,
                                    fontWeight: FontWeight.w700,
                                    color: heroInkOf(context),
                                    shadows: heroTitleShadowsOf(context),
                                  ),
                                ),
                              ),
                            ),
                            if (metadata.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 16,
                                runSpacing: 4,
                                children: [
                                  for (final text in metadata)
                                    Text(
                                      text,
                                      style: TextStyle(
                                        fontSize: 13,
                                        height: 1.5,
                                        color: heroInkSubtleOf(context),
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _HeroButton(
                            label: l.startWatching,
                            icon: Symbols.play_arrow_rounded,
                            onTap: onPlay,
                            primary: true,
                          ),
                          if (full)
                            _HeroButton(
                              label: playlist.label,
                              icon: playlist.icon,
                              onTap: playlist.onPressed,
                            ),
                          for (final action in actions)
                            if (!full ||
                                action.kind != VideoActionKind.playlist)
                              _HeroIconButton(
                                icon: action.icon,
                                tooltip: action.label,
                                filled: action.filled,
                                onTap: action.onPressed,
                              ),
                        ],
                      ),
                      if (video.versions.length > 1) ...[
                        const SizedBox(height: 16),
                        VideoVersionChips(video: video),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _HeroFallback extends StatelessWidget {
  const _HeroFallback();

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          // 无封面时的占位渐变：浅色沿用原来的浅灰→白；深色换成两档冷灰，
          // 否则深色主题里 Hero 位置会露出一块发白的底，和遮罩对不上。
          colors: dark
              ? [
                  AppDesignTokens.surfaceRaisedOf(context),
                  AppDesignTokens.surfaceOf(context),
                  AppDesignTokens.pageBackgroundOf(context),
                ]
              : const [Color(0xFFD8D9E4), Color(0xFFECECF3), Color(0xFFFFFFFF)],
        ),
      ),
    );
  }
}

class _HeroTags extends StatelessWidget {
  const _HeroTags({required this.tags});

  final List<VideoTag> tags;

  @override
  Widget build(BuildContext context) {
    final border = heroTagBorderOf(context);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        // 按实际文字宽度换行，避免单个标签占掉整行。
        for (final tag in tags)
          IntrinsicWidth(
            child: InkAction(
              radius: AppRadius.sm,
              color: AppDesignTokens.inkOf(context),
              onTap: () {
                final url = Uri(
                  path: '/search',
                  queryParameters: {'tags[]': tag.name},
                ).toString();
                context.push(url, extra: SearchRouteRequest(initialUrl: url));
              },
              child: Container(
                constraints: const BoxConstraints(minHeight: 28),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: heroTagFillOf(context),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  border: border == null ? null : Border.all(color: border),
                ),
                child: Text(tag.name, style: const TextStyle(fontSize: 12)),
              ),
            ),
          ),
      ],
    );
  }
}

/// Hero 按钮行右侧的圆形图标按钮（下载 / 收藏等）。
class _HeroIconButton extends StatelessWidget {
  const _HeroIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.filled = false,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  /// 已生效的操作（已收藏）画成实心，和未生效的描边态区分开。
  final bool filled;

  @override
  Widget build(BuildContext context) => PressScale(
    child: IconButton(
      tooltip: tooltip,
      onPressed: onTap,
      icon: PulseOnChange(
        active: filled,
        peakScale: 1.10,
        child: Icon(icon, size: 20, fill: filled ? 1 : 0),
      ),
      style: IconButton.styleFrom(
        fixedSize: const Size.square(44),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        overlayColor: Colors.transparent,
        backgroundColor: heroChipFillOf(context),
        foregroundColor: filled
            ? AppDesignTokens.accentOf(context)
            : heroInkOf(context),
        disabledForegroundColor: heroInkSubtleOf(context),
        side: heroIsDark(context)
            ? null
            : BorderSide(color: heroFieldBorderOf(context)),
      ),
    ),
  );
}

class _HeroButton extends StatelessWidget {
  const _HeroButton({
    required this.label,
    required this.icon,
    required this.onTap,
    this.primary = false,
  });
  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final bool primary;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final foreground = primary ? scheme.onPrimary : heroInkOf(context);
    final radius = BorderRadius.circular(AppRadius.sm);
    return InkAction(
      onTap: onTap,
      lift: true,
      radius: AppRadius.sm,
      color: foreground,
      hoverColor: primary ? foreground : null,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: EdgeInsets.symmetric(
          horizontal: primary ? 20 : 16,
          vertical: 10,
        ),
        decoration: BoxDecoration(
          color: primary ? scheme.primary : heroChipFillOf(context),
          border: primary || heroIsDark(context)
              ? null
              : Border.all(color: heroFieldBorderOf(context)),
          borderRadius: radius,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, fill: primary ? 1 : 0, size: primary ? 22 : 20),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OverviewTab extends StatelessWidget {
  const _OverviewTab({required this.video});
  final VideoDetail video;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final width = MediaQuery.sizeOf(context).width;
    final gutter = AppResponsive.gutterFor(width);
    final description = video.description?.trim() ?? '';
    final hasCopy = description.isNotEmpty || video.tags.isNotEmpty;
    final heading = TextStyle(
      fontSize: 17,
      fontWeight: FontWeight.w600,
      color: AppDesignTokens.inkOf(context),
    );
    final copy = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (description.isNotEmpty) ...[
          Text(l.description, style: heading),
          const SizedBox(height: 12),
          SelectionArea(
            child: Text(
              description,
              style: TextStyle(
                fontSize: 14,
                height: 1.78,
                color: AppDesignTokens.inkSubtleOf(context),
              ),
            ),
          ),
        ],
        if (video.tags.isNotEmpty) ...[
          if (description.isNotEmpty) const SizedBox(height: 20),
          _HeroTags(tags: video.tags),
        ],
      ],
    );
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.basicInfo, style: heading),
        const SizedBox(height: 12),
        _InfoList(video: video),
      ],
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 24, gutter, 16),
      child: Align(
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: AppResponsive.contentWidthCap,
          ),
          child: !hasCopy
              ? details
              : width < 860 * AppResponsive.textScaleOf(context)
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [copy, const SizedBox(height: 32), details],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 5, child: copy),
                    const SizedBox(width: 48),
                    Expanded(flex: 3, child: details),
                  ],
                ),
        ),
      ),
    );
  }
}

class _InfoList extends StatelessWidget {
  const _InfoList({required this.video});

  final VideoDetail video;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final rows = <(String, String)>[
      if ((video.views ?? '').isNotEmpty) (l10n.views, video.views!),
      if (video.rating != null) (l10n.rating, video.rating!),
      if (video.commentCount != null)
        (l10n.commentCount, '${video.commentCount}'),
      if (video.duration != null) (l10n.durationLabel, video.duration!),
      if (video.uploadDate != null) (l10n.releaseDateTitle, video.uploadDate!),
      if (video.artist != null) (l10n.author, video.artist!),
      if (video.genre != null) (l10n.categoryLabel, video.genre!),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final row in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                SizedBox(
                  width: AppResponsive.scaled(context, 100),
                  child: Text(
                    row.$1,
                    // 标签承载的是信息（与右侧的值成对出现），用次级正文；
                    // 「说明文字」那一档在白底上只有约 3.4:1。
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.55,
                      color: AppDesignTokens.inkSubtleOf(context),
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    row.$2,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.55,
                      color: AppDesignTokens.inkOf(context),
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (rows.isEmpty)
          Text(
            l10n.noInfo,
            style: TextStyle(
              fontSize: 13,
              height: 1.55,
              color: AppDesignTokens.inkSubtleOf(context),
            ),
          ),
      ],
    );
  }
}

/// 相关作品：网格卡片，最多两排；每排张数按宽度算，超出分页（左右箭头翻页）。
class _RelatedTab extends StatefulWidget {
  const _RelatedTab({required this.video, required this.onSelected});

  final VideoDetail video;
  final ValueChanged<VideoCard> onSelected;

  @override
  State<_RelatedTab> createState() => _RelatedTabState();
}

class _RelatedTabState extends State<_RelatedTab> {
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    final video = widget.video;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppResponsive.gutterFor(MediaQuery.sizeOf(context).width),
        24,
        AppResponsive.gutterFor(MediaQuery.sizeOf(context).width),
        24,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          const gap = 16.0;
          final minCardWidth = AppResponsive.scaled(context, 220);
          final cardWidth = AppResponsive.cardWidthFor(
            availableWidth: constraints.maxWidth,
            minCardWidth: minCardWidth,
            gap: gap,
          );
          final cols = ((constraints.maxWidth + gap) / (cardWidth + gap))
              .floor();
          final perPage = cols < 1 ? 1 : cols * 2;
          final pageCountRaw = (video.related.length + perPage - 1) ~/ perPage;
          final pageCount = pageCountRaw < 1 ? 1 : pageCountRaw;
          final p = _page < 0
              ? 0
              : (_page > pageCount - 1 ? pageCount - 1 : _page);
          final shown = video.related.skip(p * perPage).take(perPage).toList();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (pageCount > 1)
                Row(
                  children: [
                    RollingNumber(
                      text: '${p + 1} / $pageCount',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppDesignTokens.inkOf(context),
                      ),
                    ),
                    const Spacer(),
                    _RailArrow(
                      icon: Symbols.chevron_left_rounded,
                      onTap: p > 0 ? () => setState(() => _page = p - 1) : null,
                    ),
                    const SizedBox(width: 8),
                    _RailArrow(
                      icon: Symbols.chevron_right_rounded,
                      onTap: p < pageCount - 1
                          ? () => setState(() => _page = p + 1)
                          : null,
                    ),
                  ],
                ),
              if (pageCount > 1) const SizedBox(height: 16),
              Wrap(
                spacing: gap,
                runSpacing: 20,
                children: [
                  for (final item in shown)
                    SizedBox(
                      width: cardWidth,
                      child: _RelatedCard(
                        item: item,
                        onTap: item.id.isEmpty
                            ? null
                            : () => widget.onSelected(item),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _RailArrow extends StatelessWidget {
  const _RailArrow({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => PressScale(
    child: InkWell(
      onTap: onTap,
      customBorder: const CircleBorder(),
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: AppDesignTokens.fieldFillOf(context),
          shape: BoxShape.circle,
        ),
        child: Icon(
          icon,
          size: 20,
          color: onTap == null
              ? AppDesignTokens.inkSubtleOf(context).withValues(alpha: .4)
              : AppDesignTokens.inkOf(context),
        ),
      ),
    ),
  );
}

/// 封面真实宽高比缓存：同一张图只解析一次，滚动时不再反复解码。
final Map<String, double> _coverAspectCache = <String, double>{};

/// 读取封面实际尺寸并返回宽高比，取不到时退回 16:9。
Future<double> _coverAspect(String url) async {
  final cached = _coverAspectCache[url];
  if (cached != null) return cached;
  if (url.isEmpty) return 16 / 9;
  try {
    final stream = appNetworkImage(url).resolve(const ImageConfiguration());
    final completer = Completer<double>();
    final listener = ImageStreamListener(
      (info, _) {
        if (!completer.isCompleted)
          completer.complete(info.image.width / info.image.height);
        info.dispose();
      },
      onError: (error, stack) {
        if (!completer.isCompleted) completer.completeError(error, stack);
      },
    );
    stream.addListener(listener);
    try {
      final ratio = await completer.future.timeout(const Duration(seconds: 8));
      if (_coverAspectCache.length >= 256)
        _coverAspectCache.remove(_coverAspectCache.keys.first);
      _coverAspectCache[url] = ratio;
      return ratio;
    } finally {
      stream.removeListener(listener);
    }
  } catch (_) {
    return 16 / 9;
  }
}

/// 单张相关视频卡：封面按自身真实比例显示，标题与作者/播放量在下。
class _RelatedCard extends StatelessWidget {
  const _RelatedCard({required this.item, required this.onTap});

  final VideoCard item;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => FutureBuilder<double>(
    future: _coverAspect(item.coverUrl),
    builder: (context, snapshot) {
      // 极端长条会撑坏网格，收敛到 0.56~1.9，仍保留竖版与横版的区别。
      final ratio = (snapshot.data ?? 16 / 9).clamp(0.56, 1.9);
      return PressScale(
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.md),
                child: AspectRatio(
                  aspectRatio: ratio,
                  // 卡宽由外层按可用宽度均分（AppResponsive.cardWidthFor），
                  // 所以必须取实际约束，写死常量的话窗口拉宽后封面会糊。
                  child: LayoutBuilder(
                    builder: (context, constraints) => AppCachedNetworkImage(
                      imageUrl: item.coverUrl,
                      fit: BoxFit.cover,
                      // 不给的话退回 1280 的兜底档，相关视频卡会超采样 3 倍以上。
                      memCacheWidth: DecodeSize.forCard(
                        constraints.maxWidth,
                        MediaQuery.devicePixelRatioOf(context),
                      ),
                      errorWidget: (context, url, error) =>
                          const ColoredBox(color: Color(0xFF3D3540)),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                cleanDisplayTitle(item.title),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppDesignTokens.inkOf(context),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                [
                  if (item.tags.isNotEmpty) item.tags.take(2).join(' · '),
                  if (item.rating != null)
                    item.tags.isEmpty
                        ? '${AppLocalizations.of(context)!.rating} ${item.rating}%'
                        : '${item.rating}%',
                  if (item.tags.isEmpty &&
                      item.rating == null &&
                      item.artist != null)
                    item.artist!,
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: AppDesignTokens.inkSubtleOf(context),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
