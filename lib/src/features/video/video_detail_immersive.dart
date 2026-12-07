import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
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
import '../../domain/models/search_query.dart';
import '../../domain/models/video.dart';
import '../shared/app_image_cache.dart';
import '../shared/press_scale.dart';
import 'back_pill_button.dart';
import '../shared/hero_banner_backdrop.dart';
import '../shared/hero_theme.dart';
import 'video_actions.dart';
import 'video_comments.dart';
import 'video_player_panel.dart';

/// 沉浸式视频详情页：上半部是铺满的 Hero（模糊背景 + 标题 + 标签 + 主操作），
/// 下半部用 Tab 在「概览 / 剧集 / 评论 / 相关」之间切换。
///
/// Hero 与 Tab 栏固定在顶部，只有 Tab 内容区滚动 —— 整页套一个滚动容器的话，
/// 评论区自带的 `CustomScrollView` 会把滚轮吃掉，页面滚不下去。
/// 视频页是否正处于“播放中”。为 true 时 video_page 隐藏主站顶部导航，进入沉浸播放。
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

  @override
  ConsumerState<VideoDetailImmersiveView> createState() =>
      _VideoDetailImmersiveViewState();
}

class _VideoDetailImmersiveViewState
    extends ConsumerState<VideoDetailImmersiveView> {
  /// 是否已经点过「开始观看」。进详情页先看 Hero，点了才创建播放器。
  bool _playing = false;
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    floatingMiniMode.addListener(_onMiniMode);
    if (pendingAutoPlayId.value == widget.video.id) {
      pendingAutoPlayId.value = null;
      _playing = true;
      videoPagePlaying.value = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) videoPagePlaying.value = true;
      });
    }
  }

  void _onMiniMode() {
    // 退出小窗：恢复为播放中，避免回到详情页（右侧分支重建时 _playing 丢失）。
    if (!floatingMiniMode.value && mounted && !_playing) {
      setState(() => _playing = true);
      videoPagePlaying.value = true;
    }
  }

  @override
  void dispose() {
    floatingMiniMode.removeListener(_onMiniMode);
    super.dispose();
  }

  /// 「立即播放 / 开始观看」：在本页内嵌播放器里开播。
  void _play() {
    if (!mounted) return;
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
    return LayoutBuilder(
      builder: (context, viewport) {
        final heroHeight = AppResponsive.scaled(context, AppResponsive.isCompact(viewport.maxWidth) ? 400 : 520);
        // 整页一起滚：Hero 与 Tab 栏跟着滚走，不是固定在顶部、只让下面那块局部滚。
        // Tab 内容自己不再滚动（见 _buildTab），所以评论区要传 NeverScrollableScrollPhysics，
        // 否则它自带的 CustomScrollView 会把滚轮吃掉。
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: heroHeight,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    HeroBannerBackdrop(
                      imageUrl: video.coverUrl ?? '',
                      background: AppDesignTokens.surfaceOf(context),
                      alignment: Alignment.center,
                      fallback: const _HeroFallback(),
                    ),
                    _Hero(
                      video: video,
                      onBack: widget.onBack,
                      onPlay: _play,
                    ),
                  ],
                ),
              ),
              ColoredBox(
                color: AppDesignTokens.surfaceOf(context),
                child: _tabBar(),
              ),
              ColoredBox(
                color: AppDesignTokens.surfaceOf(context),
                // IndexedStack 而不是 TabBarView：四个 Tab 同时保活，切回评论不会重新
                // 拉数据；也没有横向滑动手势，桌面端鼠标拖动不会误切 Tab。
                child: IndexedStack(
                  index: _tab,
                  children: [
                    for (var i = 0; i < _tabCount; i++) _buildTab(context, video, i),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _tabBar() => Padding(
    padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
    child: Row(
      children: [
        for (var i = 0; i < _tabCount; i++) ...[
          PressScale(
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              onTap: () => setState(() => _tab = i),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 14,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _tabLabel(context, i),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: _tab == i
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: _tab == i
                            ? AppDesignTokens.inkOf(context)
                            : AppDesignTokens.inkMutedOf(context),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      width: 32,
                      height: 3,
                      decoration: BoxDecoration(
                        color: _tab == i
                            ? AppDesignTokens.accent
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(AppRadius.xs),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (i < _tabCount - 1) const SizedBox(width: 12),
        ],
      ],
    ),
  );

  static const int _tabCount = 4;

  String _tabLabel(BuildContext context, int index) {
    final l10n = AppLocalizations.of(context)!;
    return switch (index) {
      0 => l10n.overview,
      1 => l10n.episodeList,
      2 => l10n.comments,
      _ => l10n.relatedVideos,
    };
  }

  /// 各 Tab 的内容。整页一起滚，Tab 内容自己不再滚动。
  Widget _buildTab(BuildContext context, VideoDetail video, int index) {
    // 优先走外层回调（`pushReplacement`，不叠栈、旧播放页 dispose 时会暂停播放器）；
    // 外层没给（如单独渲染本页的测试）才退回裸 push。
    void select(VideoCard item) {
      final callback = widget.onEpisodeSelected;
      if (callback != null) {
        callback(item);
        return;
      }
      context.push('/video/${item.id}');
    }

    return switch (index) {
      0 => _OverviewTab(video: video),
      1 => _EpisodeSection(video: video, onSelected: select),
      3 => _RelatedTab(video: video, onSelected: select),
      // 评论自带滚动容器：整页滚动时要禁掉它自己的滚动，否则滚轮被它吃掉。
      // 禁掉之后它必须拿到确定的高度 —— 嵌在整页滚动里纵向无界，CustomScrollView
      // 会直接报「Vertical viewport was given unbounded height」。高度跟随文字缩放，
      // 并以视口高为上限，避免放大后把页面撑得过长。
      _ => SizedBox(
        height: AppResponsive.scaled(context, 900).clamp(0.0, MediaQuery.sizeOf(context).height),
        child: VideoCommentsView(video: video, physics: const NeverScrollableScrollPhysics()),
      ),
    };
  }
}


/// 剧集 Tab：搜索框 + 网格/列表切换。
class _EpisodeSection extends StatefulWidget {
  const _EpisodeSection({required this.video, required this.onSelected});

  final VideoDetail video;

  /// 选集后由外层统一导航（`pushReplacement`），不在这里直接 `context.push`：
  /// 裸 push 会把旧播放页留在栈里，旧播放器还活着继续出声，返回键也要一路退过每一集。
  final ValueChanged<VideoCard> onSelected;

  @override
  State<_EpisodeSection> createState() => _EpisodeSectionState();
}

class _EpisodeSectionState extends State<_EpisodeSection> {
  final TextEditingController _searchCtl = TextEditingController();
  bool _grid = true;
  String _q = '';

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final video = widget.video;
    final items = video.playlist.where((e) {
      if (_q.isEmpty) return true;
      final k = _q.toLowerCase();
      return e.title.toLowerCase().contains(k) || e.id.contains(k);
    }).toList();
    return Padding(
      padding: EdgeInsets.fromLTRB(
          AppResponsive.gutterFor(MediaQuery.sizeOf(context).width),
          AppResponsive.scaled(context, 24),
          AppResponsive.gutterFor(MediaQuery.sizeOf(context).width),
          AppResponsive.scaled(context, 24)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(l10n.episodeList,
                  style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: AppDesignTokens.inkOf(context))),
              const SizedBox(width: 8),
              Text(l10n.totalEpisodeCount(video.playlist.length),
                  style: TextStyle(
                      fontSize: 12, color: AppDesignTokens.inkSubtleOf(context))),
              const Spacer(),
              SizedBox(
                width: 220,
                height: 38,
                child: TextField(
                  controller: _searchCtl,
                  onChanged: (v) => setState(() => _q = v.trim()),
                  style: TextStyle(fontSize: 13, color: AppDesignTokens.inkOf(context)),
                  decoration: InputDecoration(
                    isDense: true,
                    filled: true,
                    fillColor: AppDesignTokens.fieldFillOf(context),
                    hintText: l10n.searchEpisodes,
                    hintStyle: TextStyle(fontSize: 13, color: AppDesignTokens.inkSubtleOf(context)),
                    prefixIcon: Icon(Symbols.search_rounded,
                        size: 16, color: AppDesignTokens.inkSubtleOf(context)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                        borderSide:
                            BorderSide(color: AppDesignTokens.dividerOf(context))),
                    enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                        borderSide:
                            BorderSide(color: AppDesignTokens.dividerOf(context))),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              _ViewToggle(
                grid: _grid,
                onGrid: () => setState(() => _grid = true),
                onList: () => setState(() => _grid = false),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(l10n.noMatchingEpisodes,
                  style: TextStyle(fontSize: 13, color: AppDesignTokens.inkSubtleOf(context))),
            )
          else if (_grid)
            _buildGrid(context, items, video)
          else
            _buildList(context, items, video),
        ],
      ),
    );
  }

  Widget _buildGrid(BuildContext context, List<VideoCard> items, VideoDetail video) {
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      final cols = w >= 1000 ? 5 : (w >= 760 ? 4 : 3);
      return GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: items.length,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          crossAxisSpacing: 12,
          mainAxisSpacing: 14,
          childAspectRatio: 1.45,
        ),
        itemBuilder: (context, i) {
          final item = items[i];
          final selected = item.id == video.id;
          final img = item.coverUrl.isNotEmpty ? item.coverUrl : (video.coverUrl ?? '');
          return PressScale(
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              onTap: () => widget.onSelected(item),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          // 格子宽度由 GridView 按列数均分，必须取实际约束：
                          // 写死常量的话窗口拉宽后封面会糊。
                          LayoutBuilder(
                            builder: (context, constraints) => AppCachedNetworkImage(
                              imageUrl: img,
                              fit: BoxFit.cover,
                              // 不给的话退回 1280 的兜底档，剧集格子会超采样 3 倍以上。
                              memCacheWidth: DecodeSize.forCard(
                                constraints.maxWidth,
                                MediaQuery.devicePixelRatioOf(context),
                              ),
                              errorWidget: (context, url, error) =>
                                  ColoredBox(color: AppDesignTokens.fieldFillOf(context)),
                            ),
                          ),
                          Positioned(
                            left: 6,
                            top: 6,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: .55),
                                  borderRadius: BorderRadius.circular(AppRadius.xs)),
                              child: Text('${i + 1}'.padLeft(2, '0'),
                                  style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white)),
                            ),
                          ),
                          if (selected)
                            Positioned.fill(
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(AppRadius.sm),
                                    border: Border.all(
                                        color: AppDesignTokens.accentDeep, width: 2),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(cleanDisplayTitle(item.title),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12.5,
                          color: selected
                              ? AppDesignTokens.accentDeep
                              : AppDesignTokens.inkOf(context))),
                ],
              ),
            ),
          );
        },
      );
    });
  }

  Widget _buildList(BuildContext context, List<VideoCard> items, VideoDetail video) {
    return Column(
      children: [
        for (var i = 0; i < items.length; i++)
          Builder(builder: (context) {
            final item = items[i];
            final selected = item.id == video.id;
            final img = item.coverUrl.isNotEmpty ? item.coverUrl : (video.coverUrl ?? '');
            return PressScale(
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadius.sm),
                onTap: () => widget.onSelected(item),
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: selected
                        ? AppDesignTokens.accentDeep.withValues(alpha: .16)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(AppRadius.xs),
                        child: SizedBox(
                          width: 96,
                          height: 54,
                          child: AppCachedNetworkImage(
                            imageUrl: img,
                            fit: BoxFit.cover,
                            // 剧集列表行首的封面写死 96 宽，不随窗口变。
                            // 不给的话退回 1280 的兜底档，超采样 10.7 倍。
                            memCacheWidth: DecodeSize.forCard(
                              96,
                              MediaQuery.devicePixelRatioOf(context),
                            ),
                            errorWidget: (context, url, error) =>
                                ColoredBox(color: AppDesignTokens.fieldFillOf(context)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text('${i + 1}'.padLeft(2, '0'),
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: selected
                                  ? AppDesignTokens.accentDeep
                                  : AppDesignTokens.inkSubtleOf(context))),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(cleanDisplayTitle(item.title),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 13, color: AppDesignTokens.inkOf(context))),
                      ),
                      if (selected)
                        Icon(Symbols.play_arrow_rounded,
                            size: 18, color: AppDesignTokens.accentDeep),
                    ],
                  ),
                ),
              ),
            );
          }),
      ],
    );
  }
}

class _ViewToggle extends StatelessWidget {
  const _ViewToggle({required this.grid, required this.onGrid, required this.onList});
  final bool grid;
  final VoidCallback onGrid;
  final VoidCallback onList;

  @override
  Widget build(BuildContext context) => Row(children: [
        _seg(context, Symbols.grid_view_rounded, grid, onGrid),
        const SizedBox(width: 6),
        _seg(context, Symbols.view_list_rounded, !grid, onList),
      ]);

  Widget _seg(BuildContext context, IconData icon, bool active, VoidCallback tap) =>
      PressScale(
        child: InkWell(
          onTap: tap,
          borderRadius: BorderRadius.circular(AppRadius.xs),
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: active ? AppDesignTokens.accentDeep : AppDesignTokens.fieldFillOf(context),
              borderRadius: BorderRadius.circular(AppRadius.xs),
            ),
            child: Icon(icon,
                size: 18,
                color: active ? Colors.white : AppDesignTokens.inkSubtleOf(context)),
          ),
        ),
      );
}

/// 去掉简介里混进来的「署名/元数据」行（Title/Brand/Release/File size/链接等），
/// 只保留剧情文字，避免 hero 简介显示成站点署名信息。
String _plainDescription(String raw) {
  final keep = <String>[];
  for (final line in raw.split('\n')) {
    final t = line.trim();
    if (t.isEmpty) continue;
    final l = t.toLowerCase();
    var isMeta = false;
    for (final k in const [
      'title', 'タイトル', 'brand', 'ブランド', 'release', '販売日', 'file size',
      'ファイル容量', 'http', 'support the author', 'circle', 'サークル', 'ジャンル',
    ]) {
      if (l.startsWith(k) || l.contains('$k /') || l.contains('$k:') || l.contains('$k：')) {
        isMeta = true;
        break;
      }
    }
    if (isMeta) continue;
    keep.add(t);
  }
  return keep.join('\n');
}

/// 沉浸式 Hero：模糊放大的封面作背景，竖版海报压在左侧，右侧是标题/标签/操作。
class _Hero extends ConsumerWidget {
  const _Hero({
    required this.video,
    required this.onBack,
    required this.onPlay,
  });

  final VideoDetail video;
  final VoidCallback onBack;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final descPlain = _plainDescription(video.description ?? '');
    final actions = videoActionsFor(context, ref, video);
    final primary = actions.isNotEmpty ? actions.first : null;
    // 按 kind 取，不用 label 匹配：label 是本地化后的成品字符串，换语言就取不到。
    VideoAction? actionOf(VideoActionKind kind) {
      for (final a in actions) {
        if (a.kind == kind) return a;
      }
      return null;
    }

    final favorite = actionOf(VideoActionKind.favorite);
    final download = actionOf(VideoActionKind.download);
    return LayoutBuilder(
      builder: (context, viewport) {
        final wide = !AppResponsive.isCompact(viewport.maxWidth);
        final heroHeight = AppResponsive.scaled(context, wide ? 520 : 400);
        // 顶部导航半透明浮在 hero 上，hero 内容（返回/标题）要下移让位。
        final topPad = AppResponsive.scaled(context, 20) + 64;
        final bottomPad = AppResponsive.scaled(context, 24);
        final titleGap = AppResponsive.scaled(context, 20);
        final gutter = AppResponsive.gutterFor(viewport.maxWidth);
        return SizedBox(
          height: heroHeight,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  topPad,
                  gutter,
                  bottomPad,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        BackPillButton(onTap: onBack),

                      ],
                    ),
                    SizedBox(height: titleGap),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Spacer(),
                          if ((video.genre ?? '').isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Text(
                                video.genre!,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1,
                                  color: heroGenreInkOf(context),
                                ),
                              ),
                            ),
                          Text(
                            video.displayTitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: wide ? 34 : 26,
                              height: 1.12,
                              fontWeight: FontWeight.w900,
                              color: heroInkOf(context),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            [
                              if ((video.rating ?? '').isNotEmpty)
                                '${l10n.rating} ${video.rating}',
                              if (video.uploadDate != null) video.uploadDate!,
                              if (video.artist != null) video.artist!,
                              if (video.playlist.isNotEmpty)
                                l10n.totalEpisodeCount(video.playlist.length),
                              if (video.duration != null) video.duration!,
                            ].join('   ·   '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: heroInkSubtleOf(context),
                            ),
                          ),
                          if (video.tags.isNotEmpty)
                            _HeroTags(tags: video.tags),
                          if (descPlain.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Text(
                              descPlain,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.5,
                                color: heroInkSubtleOf(context),
                              ),
                            ),
                          ],
                          SizedBox(height: AppResponsive.scaled(context, 16)),
                          Row(
                            children: [
                              if (primary != null)
                                _HeroButton(
                                  label: primary.label,
                                  dark: true,
                                  icon: Symbols.add_rounded,
                                  onTap: primary.onPressed,
                                ),
                              const SizedBox(width: 12),
                              _HeroButton(
                                label: l10n.startWatching,
                                dark: false,
                                icon: Symbols.play_arrow_rounded,
                                onTap: onPlay,
                              ),
                              const SizedBox(width: 16),
                              _HeroIconButton(
                                icon: Symbols.favorite_rounded,
                                tooltip: l10n.favorite,
                                filled: favorite?.filled ?? false,
                                onTap: favorite?.onPressed,
                              ),
                              const SizedBox(width: 10),
                              _HeroIconButton(
                                icon: Symbols.download_rounded,
                                tooltip: l10n.download,
                                onTap: download?.onPressed,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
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
              : const [
                  Color(0xFFD8D9E4),
                  Color(0xFFECECF3),
                  Color(0xFFFFFFFF),
                ],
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
      // IntrinsicWidth：Wrap 给子项的是无界宽度，不约束就会把每颗标签撑满整行
      // （宽窗口下见过一次），按钮和评分会被挤出 Hero。
      for (final tag in tags.take(6))
        IntrinsicWidth(
          child: PressScale(
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              onTap: () {
                final url = Uri(
                  path: '/search',
                  queryParameters: {'tags[]': tag.name},
                ).toString();
                context.push(url, extra: SearchRouteRequest(initialUrl: url));
              },
              child: Container(
                height: 28,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: heroTagFillOf(context),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  border: border == null ? null : Border.all(color: border),
                ),
                child: Text(
                  tag.name,
                  style: TextStyle(
                    fontSize: 12,
                    color: AppDesignTokens.inkOf(context),
                  ),
                ),
              ),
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
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: PressScale(
          child: InkWell(
            onTap: onTap,
            customBorder: const CircleBorder(),
            child: Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                // 压在 hero 上的控件底必须不透明：白玻璃压浅色封面、深色插图压深玻璃，
                // 图标的对比度都会跟着封面走。与信息胶囊同一套底色。
                color: heroChipFillOf(context),
                shape: BoxShape.circle,
                border: heroIsDark(context)
                    ? null
                    : Border.all(color: heroFieldBorderOf(context)),
              ),
              child: Icon(icon, size: 20, color: heroInkOf(context), fill: filled ? 1 : 0),
            ),
          ),
        ),
      );
}

class _HeroButton extends StatelessWidget {
  const _HeroButton({
    required this.label,
    required this.dark,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final bool dark;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    // 两颗按钮的底都是固定的（深灰 / 白），前景也必须跟着固定：随主题的墨色
    // 在浅色主题压不住深底、在深色主题压不住白底，两头都会让标签消失。
    final foreground = dark
        ? Colors.white
        : AppDesignTokens.inkOnFixedWhite;
    return PressScale(
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: onTap,
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(
            color: dark ? const Color(0xFF1B1B1F) : Colors.white,
            // 浅色 hero 偏白，白底按钮要靠一圈细边立住轮廓；深色下不需要。
            border: dark || heroIsDark(context)
                ? null
                : Border.all(color: heroFieldBorderOf(context)),
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: foreground),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: foreground,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 概览 Tab：左剧情简介、右基本信息。
class _OverviewTab extends StatelessWidget {
  const _OverviewTab({required this.video});

  final VideoDetail video;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppResponsive.gutterFor(MediaQuery.sizeOf(context).width),
        AppResponsive.scaled(context, 24),
        AppResponsive.gutterFor(MediaQuery.sizeOf(context).width),
        AppResponsive.scaled(context, 24),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.description,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppDesignTokens.inkOf(context),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  video.description ?? '',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.55,
                    color: AppDesignTokens.inkSubtleOf(context),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 32),
          Expanded(
            flex: 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.basicInfo,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppDesignTokens.inkOf(context),
                  ),
                ),
                const SizedBox(height: 12),
                _InfoList(video: video),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 基本信息的键值列表。
class _InfoList extends StatelessWidget {
  const _InfoList({required this.video});

  final VideoDetail video;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final rows = <(String, String)>[
      if (video.views != null) (l10n.views, video.views!),
      if (video.rating != null) (l10n.rating, video.rating!),
      if (video.commentCount != null) (l10n.commentCount, '${video.commentCount}'),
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
                  width: 88,
                  child: Text(
                    row.$1,
                    // 标签承载的是信息（与右侧的值成对出现），用次级正文；
                    // 「说明文字」那一档在白底上只有约 3.4:1。
                    style: TextStyle(
                      fontSize: 12,
                      color: AppDesignTokens.inkSubtleOf(context),
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    row.$2,
                    style: TextStyle(
                      fontSize: 12,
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
            style: TextStyle(fontSize: 12, color: AppDesignTokens.inkSubtleOf(context)),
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
          24),
      child: LayoutBuilder(builder: (context, constraints) {
        const gap = 16.0;
        final minCardWidth = AppResponsive.scaled(context, 220);
        final cardWidth = AppResponsive.cardWidthFor(
          availableWidth: constraints.maxWidth,
          minCardWidth: minCardWidth,
          gap: gap,
        );
        final cols = ((constraints.maxWidth + gap) / (cardWidth + gap)).floor();
        final perPage = cols < 1 ? 1 : cols * 2;
        final pageCountRaw = (video.related.length + perPage - 1) ~/ perPage;
        final pageCount = pageCountRaw < 1 ? 1 : pageCountRaw;
        final p = _page < 0 ? 0 : (_page > pageCount - 1 ? pageCount - 1 : _page);
        final shown = video.related.skip(p * perPage).take(perPage).toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(AppLocalizations.of(context)!.relatedVideos,
                    style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppDesignTokens.inkOf(context))),
                const Spacer(),
                _RailArrow(
                  icon: Symbols.chevron_left_rounded,
                  onTap: p > 0 ? () => setState(() => _page = p - 1) : null,
                ),
                const SizedBox(width: 8),
                _RailArrow(
                  icon: Symbols.chevron_right_rounded,
                  onTap: p < pageCount - 1 ? () => setState(() => _page = p + 1) : null,
                ),
              ],
            ),
            const SizedBox(height: 16),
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
      }),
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
            child: Icon(icon,
                size: 20,
                color: onTap == null
                    ? AppDesignTokens.inkSubtleOf(context).withValues(alpha: .4)
                    : AppDesignTokens.inkOf(context)),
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
    final completer = Completer<ui.Image>();
    late ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        if (!completer.isCompleted) completer.complete(info.image);
        stream.removeListener(listener);
      },
      onError: (Object error, StackTrace? stack) {
        if (!completer.isCompleted) completer.completeError(error);
      },
    );
    stream.addListener(listener);
    final image = await completer.future.timeout(const Duration(seconds: 8));
    final ratio = image.width / image.height;
    _coverAspectCache[url] = ratio;
    return ratio;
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
                  if (item.tags.isEmpty && item.rating == null && item.artist != null)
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
