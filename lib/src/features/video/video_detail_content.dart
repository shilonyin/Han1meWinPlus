import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../core/app_radius.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_responsive.dart';
import '../../core/app_dialog.dart';
import '../../core/decode_size.dart';

import '../../../l10n/app_localizations.dart';
import '../../data/assets/search_option_catalog.dart';
import '../../data/han1me_repository.dart';
import '../../data/local/download_requests.dart';
import '../../data/local/library_repository.dart';
import '../../domain/models/search_query.dart';
import '../../domain/models/video.dart';
import '../account/account_controller.dart';
import '../library/remote_library_controller.dart';
import '../settings/settings_controller.dart';
import '../shared/press_scale.dart';
import '../shared/video_card.dart';
import '../shared/app_image_cache.dart';
import 'play_window.dart';
import 'video_actions.dart';
import 'video_controller.dart';
import '../../core/app_motion.dart';

class VideoDescriptionView extends ConsumerStatefulWidget {
  const VideoDescriptionView({super.key, required this.video});

  final VideoDetail video;

  @override
  ConsumerState<VideoDescriptionView> createState() =>
      _VideoDescriptionViewState();
}

/// 简介默认收起（整块详情都不显示），点标题旁的「展开」才展示
class _VideoDescriptionViewState extends ConsumerState<VideoDescriptionView>
    with AutomaticKeepAliveClientMixin {
  var _descriptionExpanded = false;

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final video = widget.video;
    final description = video.description ?? '';
    final related = visibleRelatedVideos(ref, video.related);
    // 作者 / 上传者 / 简介内容都算「详情」，收起时整块一起隐藏
    final hasDetails =
        description.isNotEmpty ||
        video.uploader != null ||
        video.captionTitle != null;
    void toggleDescription() =>
        setState(() => _descriptionExpanded = !_descriptionExpanded);
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 侧栏内容顺序：作者 → 标题（带展开/收起）→ 数据 → 简介 → 标签 → 系列
              _ArtistRow(video: video),
              _TitleBlock(
                video: video,
                hasDetails: hasDetails,
                expanded: _descriptionExpanded,
                onToggleDescription: toggleDescription,
              ),
              // 操作排放在标题/数据下面
              VideoActionRow(video: video),
              if (_descriptionExpanded) _Description(video: video),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: _TagList(video: video),
              ),
              if (video.playlist.isNotEmpty)
                _SeriesVideos(videos: video.playlist, currentVideoId: video.id),
            ],
          ),
        ),
        // 相关推荐并进简介里滚动（不再单独占一个标签页）
        if (related.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Text(
                AppLocalizations.of(context)!.relatedVideos,
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        SliverList.builder(
          itemCount: related.length,
          itemBuilder: (context, index) => Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: _RelatedVideoTile(video: related[index]),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 96)),
      ],
    );
  }
}

/// 相关推荐列表需要应用的推荐过滤规则（原来在独立的「相关推荐」标签页里）
List<VideoCard> visibleRelatedVideos(WidgetRef ref, List<VideoCard> videos) {
  final settings = ref.watch(settingsProvider).valueOrNull;
  if (settings?.applyRecommendationFiltersToRelated != true) return videos;
  final authors = settings?.blockedAuthors ?? const <String>[];
  final titles = settings?.blockedVideoTitleKeywords ?? const <String>[];
  final tags = settings?.blockedVideoTags ?? const <String>[];
  return videos
      .where(
        (video) =>
            !titles.any(
              (keyword) =>
                  video.title.toLowerCase().contains(keyword.toLowerCase()),
            ) &&
            !authors.any(
              (author) => (video.artist ?? '').toLowerCase().contains(
                author.toLowerCase(),
              ),
            ) &&
            !tags.any(
              (blockedTag) => video.tags.any(
                (tag) => tag.toLowerCase().contains(blockedTag.toLowerCase()),
              ),
            ),
      )
      .toList();
}

class _TitleBlock extends StatelessWidget {
  const _TitleBlock({
    required this.video,
    required this.hasDetails,
    required this.expanded,
    required this.onToggleDescription,
  });

  final VideoDetail video;
  final bool hasDetails;
  final bool expanded;
  final VoidCallback onToggleDescription;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _TitleText(
                  text: video.displayTitle,
                  style:
                      theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ) ??
                      const TextStyle(),
                  expanded: expanded,
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    if (video.views != null)
                      _MetaText(
                        icon: Symbols.visibility_rounded,
                        label: video.views!,
                      ),
                    if (video.commentCount != null)
                      _MetaText(
                        icon: Symbols.mode_comment_rounded,
                        label: '${video.commentCount}',
                      ),
                    if (video.uploadDate != null)
                      _MetaText(
                        icon: Symbols.calendar_today_rounded,
                        label: video.uploadDate!,
                      ),
                    if (video.genre != null)
                      _MetaText(
                        icon: Symbols.local_offer_rounded,
                        label: video.genre!,
                      ),
                  ],
                ),
              ],
            ),
          ),
          // 标题右侧的展开/收起（收起后整块详情都不占位置）
          if (hasDetails)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: PressScale(
                child: TextButton(
                  onPressed: onToggleDescription,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(expanded ? l10n.collapse : l10n.expand),
                      Icon(
                        expanded
                            ? Symbols.expand_less_rounded
                            : Symbols.expand_more_rounded,
                        size: 18,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ArtistRow extends ConsumerWidget {
  const _ArtistRow({required this.video});

  final VideoDetail video;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if ((video.artist ?? '').isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final account = ref.watch(accountProvider).valueOrNull;
    final remote = watchCachedRemoteLibrary(ref, account?.id);
    final library = ref.watch(libraryProvider).value ?? const LibraryState();
    final persisted = (remote?.subscriptionArtists ?? library.artists).any(
      (item) => item.name == video.artist,
    );
    final subscribed =
        ref.watch(subscriptionOverrideProvider(video.id)) ?? persisted;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Material(
        type: MaterialType.transparency,
        child: PressScale(
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            // 条件同时写进 URL：`extra` 在路由重建后可能丢掉（go_router 不保证），
            // 那时作者页会退化成「没有作者名」的空页，看起来就是点了作者没内容。
            //
            // 播放窗口里改走信箱投递：就地 push 会把作者页整页盖在正在播的画面上
            // （用户报的就是这个——点作者头像后视频被挡住）。交给主窗口打开，
            // 播放窗口继续放。
            onTap: () {
              if (isPlayWindowProcess) {
                unawaited(postOpenAuthorRequest(video.artist!));
                return;
              }
              context.push(
                Uri(
                  path: '/author',
                  queryParameters: {
                    'name': video.artist!,
                    if ((video.artistId ?? '').trim().isNotEmpty)
                      'artistId': video.artistId!.trim(),
                  },
                ).toString(),
              );
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: theme.colorScheme.surfaceContainerHighest,
                    backgroundImage: video.artistAvatarUrl == null
                        ? null
                        : appNetworkImage(video.artistAvatarUrl!),
                    child: video.artistAvatarUrl == null
                        ? Text(
                            video.artist!.characters.first,
                            style: theme.textTheme.titleMedium,
                          )
                        : null,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(video.artist!, style: theme.textTheme.titleSmall),
                        Text(
                          AppLocalizations.of(context)!.studio,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.outline,
                          ),
                        ),
                      ],
                    ),
                  ),
                  PressScale(
                    child: FilledButton.tonal(
                      onPressed: account == null
                          ? () => ref
                                .read(libraryProvider.notifier)
                                .setSubscription(video, !subscribed)
                          : video.artistId == null ||
                                (video.csrfToken ?? account.csrfToken) ==
                                    null ||
                                (video.subscriptionUserId ??
                                        video.currentUserId ??
                                        account.id) ==
                                    null
                          ? null
                          : () => _setSubscription(
                              ref,
                              video.csrfToken ?? account.csrfToken!,
                              video.subscriptionUserId ??
                                  video.currentUserId ??
                                  account.id!,
                              video.artistId!,
                              !subscribed,
                            ),
                      child: Text(
                        subscribed
                            ? AppLocalizations.of(context)!.subscribed
                            : AppLocalizations.of(context)!.subscribe,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _setSubscription(
    WidgetRef ref,
    String token,
    String userId,
    String artistId,
    bool enabled,
  ) async {
    final overrideNotifier =
        ref.read(subscriptionOverrideProvider(video.id).notifier);
    final repo = ref.read(han1meRepositoryProvider);
    final settingsFuture = ref.read(settingsProvider.future);
    overrideNotifier.state = enabled;
    try {
      final settings = await settingsFuture;
      await repo.setSubscription(
        settings.resolvedBaseUrl,
        token,
        userId,
        artistId,
        enabled,
      );
      if (ref.context.mounted) {
        ref.invalidate(remoteLibraryProvider);
      }
    } catch (_) {
      overrideNotifier.state = !enabled;
    }
  }
}

class _Description extends StatelessWidget {
  const _Description({required this.video});
  final VideoDetail video;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final description = video.description?.trim() ?? '';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: SelectionArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (video.uploader case final uploader?)
              Text(
                '${l.uploader}  $uploader',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            if (video.captionTitle case final title?)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  title,
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            if (description.isNotEmpty)
              Text(
                description,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.65,
                  color: AppDesignTokens.inkSubtleOf(context),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TagList extends ConsumerStatefulWidget {
  const _TagList({required this.video});

  final VideoDetail video;

  @override
  ConsumerState<_TagList> createState() => _TagListState();
}

class _TagListState extends ConsumerState<_TagList> {
  bool _expanded = false;

  Future<void> _editTags(String mode) async {
    await context.push('/video/${widget.video.id}/tags/$mode');
    ref.invalidate(videoDetailProvider(widget.video.id));
  }

  void _openTagScoped(int index) {
    final tags = widget.video.tags;
    final href = tags[index].href;
    final uri = href == null
        ? Uri(path: '/search', queryParameters: {'tags[]': tags[index].name})
        : Uri.parse(href);
    final url = Uri(
      path: uri.path,
      queryParameters: uri.queryParameters.isEmpty
          ? {'tags[]': tags[index].name}
          : uri.queryParameters,
    ).toString();
    context.push(url, extra: SearchRouteRequest(initialUrl: url));
  }

  String _chipLabel(int index) {
    final tags = widget.video.tags;
    final catalog = ref.watch(searchOptionCatalogProvider).valueOrNull;
    final localeKey = searchOptionLocaleKey(Localizations.localeOf(context));
    final name =
        catalog?.localizeTag(tags[index].name, localeKey) ?? tags[index].name;
    return tags[index].count == null ? name : '$name (${tags[index].count})';
  }

  Widget _chip(int index) {
    // 用 IntrinsicWidth 按内容自然撑宽：展开态用 Wrap 时父级是无界宽度约束，
    // 直接放 PressScale/Container 会被撑满整行（标签竖排成列的 bug）；写死宽度又
    // 会把文字挤成省略号。IntrinsicWidth 正好取两者之间——按文字实际宽度排。
    return IntrinsicWidth(
      child: SizedBox(
        height: AppResponsive.scaled(context, 28),
        child: PressScale(
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            onTap: () => _openTagScoped(index),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppDesignTokens.fieldFillOf(context),
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
              child: Text(
                _chipLabel(index),
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontSize: 11,
                  color: AppDesignTokens.inkSubtleOf(context),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 精确测量一颗 chip 的宽度（11px 字号 + 水平 padding 20）。
  double _chipWidth(int index) {
    final tp = TextPainter(
      text: TextSpan(
        text: _chipLabel(index),
        style: const TextStyle(fontSize: 11),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final w = tp.width + 20; // 左右各 10 的 padding
    tp.dispose();
    return w;
  }

  /// 标签行：默认单行，能放几颗放几颗（撑满整行），多余的隐藏，末尾给「⋯」；
  /// 点「⋯」在**原位展开成多排**显示全部，再点收起。
  @override
  Widget build(BuildContext context) {
    final tags = widget.video.tags;
    final account = ref.watch(accountProvider).valueOrNull;
    final enabled =
        account != null &&
        (widget.video.csrfToken ?? account.csrfToken) != null;
    if (tags.isEmpty && !enabled) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 6.0;

        // 展开态：多排 Wrap 显示全部 + 收起按钮。
        if (_expanded) {
          return Wrap(
            spacing: gap,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (var i = 0; i < tags.length; i++) _chip(i),
              _collapseButton(),
            ],
          );
        }

        // 收起态：单行。算出这一行放得下几颗，给末尾「⋯」留位置。
        final maxWidth = constraints.maxWidth;
        final widths = [for (var i = 0; i < tags.length; i++) _chipWidth(i)];
        const moreWidth = 28.0; // 「⋯」按钮
        var used = 0.0;
        var visible = 0;
        for (var i = 0; i < widths.length; i++) {
          final add = widths[i] + (i == 0 ? 0 : gap);
          final hasMore = (i + 1) < widths.length || enabled;
          final reserve = hasMore ? moreWidth + gap : 0;
          if (used + add + reserve > maxWidth) break;
          used += add;
          visible++;
        }

        final hidden = tags.length - visible;

        return Row(
          children: [
            Expanded(
              child: ClipRect(
                child: Row(
                  children: [
                    for (var i = 0; i < visible; i++)
                      Padding(
                        padding: EdgeInsets.only(
                          right: i == visible - 1 ? 0 : gap,
                        ),
                        child: _chip(i),
                      ),
                  ],
                ),
              ),
            ),
            if (hidden > 0)
              PressScale(
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  onTap: () => setState(() => _expanded = true),
                  child: Container(
                    width: 28,
                    height: AppResponsive.scaled(context, 28),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AppDesignTokens.fieldFillOf(context),
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                    ),
                    child: Icon(
                      Symbols.more_horiz_rounded,
                      size: 16,
                      color: AppDesignTokens.inkSubtleOf(context),
                    ),
                  ),
                ),
              )
            else if (enabled)
              PressScale(
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  onTap: () => _editTags('add'),
                  child: Container(
                    width: 28,
                    height: AppResponsive.scaled(context, 28),
                    alignment: Alignment.center,
                    child: Icon(
                      Symbols.add_rounded,
                      size: 16,
                      color: AppDesignTokens.inkMutedOf(context),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _collapseButton() => PressScale(
    child: InkWell(
      borderRadius: BorderRadius.circular(AppRadius.sm),
      onTap: () => setState(() => _expanded = false),
      child: Container(
        width: 28,
        height: AppResponsive.scaled(context, 28),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppDesignTokens.fieldFillOf(context),
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        child: Icon(
          Symbols.keyboard_arrow_up_rounded,
          size: 16,
          color: AppDesignTokens.inkSubtleOf(context),
        ),
      ),
    ),
  );
}

class _SeriesVideos extends StatefulWidget {
  const _SeriesVideos({required this.videos, required this.currentVideoId});

  final List<VideoCard> videos;
  final String currentVideoId;

  @override
  State<_SeriesVideos> createState() => _SeriesVideosState();
}

class _SeriesVideosState extends State<_SeriesVideos> {
  final _controller = ScrollController();

  /// 鼠标是否在这一排上（决定左右翻页箭头显示）
  var _hovered = false;
  var _canBack = false;
  var _canForward = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_syncArrows);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncArrows());
  }

  @override
  void dispose() {
    _controller.removeListener(_syncArrows);
    _controller.dispose();
    super.dispose();
  }

  void _syncArrows() {
    if (!_controller.hasClients) return;
    final position = _controller.position;
    // 与首页 _CinemaRail 同一类空值：布局没完成时 maxScrollExtent 还是 null。
    if (!position.hasContentDimensions) return;
    final canBack = position.pixels > 1;
    final canForward = position.pixels < position.maxScrollExtent - 1;
    if (canBack != _canBack || canForward != _canForward) {
      setState(() {
        _canBack = canBack;
        _canForward = canForward;
      });
    }
  }

  /// 整页翻动（按可视宽度滚动）
  void _page(int direction) {
    if (!_controller.hasClients) return;
    final position = _controller.position;
    if (!position.hasContentDimensions) return;
    final target = (position.pixels + direction * position.viewportDimension)
        .clamp(0.0, position.maxScrollExtent);
    if (!motionEnabledOf(context)) {
      _controller.jumpTo(target);
      return;
    }
    _controller.animateTo(
      target,
      duration: AppMotion.emphasis,
      curve: AppMotion.settle,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  l10n.seriesVideos,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              PressScale(
                child: TextButton(
                  onPressed: () => _showAll(context),
                  child: Text(l10n.more),
                ),
              ),
            ],
          ),
        ),
        MouseRegion(
          // 鼠标移进这一排（图片附近）才显示翻页箭头，移开自动淡出
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: SizedBox(
            height: 120,
            child: Stack(
              children: [
                ListView.separated(
                  controller: _controller,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  scrollDirection: Axis.horizontal,
                  itemCount: widget.videos.length,
                  separatorBuilder: (context, index) =>
                      const SizedBox(width: 8),
                  itemBuilder: (context, index) => SizedBox(
                    width: 90,
                    child: VideoCardTile(
                      video: widget.videos[index],
                      horizontal: true,
                      dense: true,
                      selected:
                          widget.videos[index].id == widget.currentVideoId,
                    ),
                  ),
                ),
                Positioned(
                  left: 4,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _SeriesPageArrow(
                      icon: Symbols.chevron_left_rounded,
                      tooltip: l10n.previousPage,
                      visible: _hovered && _canBack,
                      onPressed: () => _page(-1),
                    ),
                  ),
                ),
                Positioned(
                  right: 4,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _SeriesPageArrow(
                      icon: Symbols.chevron_right_rounded,
                      tooltip: l10n.nextPage,
                      visible: _hovered && _canForward,
                      onPressed: () => _page(1),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // 系列影片面板：内容是整屏网格，原先靠固定 78% 屏高的底部弹层装它。
  // 现在走居中卡片，高度交给 showAppSheet 的 maxHeightRatio 限高、超出内部滚动。
  Future<void> _showAll(BuildContext context) => showAppSheet<void>(
    context: context,
    maxHeightRatio: .78,
    maxWidth: 720,
    builder: (context) => Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 12),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              AppLocalizations.of(context)!.seriesVideos,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
        ),
        Expanded(
          child: VideoCardGrid(
            videos: widget.videos,
            itemBuilder: (context, index, video, horizontal) => VideoCardTile(
              video: video,
              horizontal: horizontal,
              selected: video.id == widget.currentVideoId,
            ),
          ),
        ),
      ],
    ),
  );
}

/// 系列影片左右翻页箭头：半透明圆角，鼠标移开自动隐藏（参考侧栏手把）
class _SeriesPageArrow extends StatelessWidget {
  const _SeriesPageArrow({
    required this.icon,
    required this.tooltip,
    required this.visible,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final bool visible;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    opacity: visible ? 1 : 0,
    duration: AppMotion.standard,
    child: Tooltip(
      message: tooltip,
      child: Material(
        color: const Color(0x73000000),
        borderRadius: BorderRadius.circular(AppRadius.sm),
        clipBehavior: Clip.antiAlias,
        child: PressScale(
          child: InkWell(
            // 隐藏时（visible 为假）不响应：AnimatedOpacity(0) 只影响绘制、
            // 不影响命中测试，鼠标移开后这个箭头照样能被点中，
            // 用户会在看不见的情况下翻系列 / 换集。
            onTap: visible ? onPressed : null,
            child: SizedBox(
              width: 32,
              height: 56,
              child: Icon(icon, size: 22, color: Colors.white),
            ),
          ),
        ),
      ),
    ),
  );
}

class _RelatedVideoTile extends StatelessWidget {
  const _RelatedVideoTile({required this.video});

  final VideoCard video;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      type: MaterialType.transparency,
      child: PressScale(
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          onTap: video.id.isEmpty
              ? null
              : () => context.push('/video/${video.id}'),
          child: Padding(
            // 设计稿 relCard 72 高、缩略图 114×64，上下各留 4。
            padding: const EdgeInsets.all(4),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  child: SizedBox(
                    width: 114,
                    height: 64,
                    child: AppCachedNetworkImage(
                      imageUrl: video.coverUrl,
                      fit: BoxFit.cover,
                      faceFocus: true,
                      // 相关影片行首的缩略图写死 114 宽（设计稿 relCard），
                      // 不随窗口变。不给的话退回 1280 的兜底档，超采样 9 倍。
                      memCacheWidth: DecodeSize.forCard(
                        114,
                        MediaQuery.devicePixelRatioOf(context),
                      ),
                      placeholder: (context, url) => ColoredBox(
                        color: theme.colorScheme.surfaceContainerHighest,
                      ),
                      errorWidget: (context, url, error) => const Center(
                        child: Icon(Symbols.broken_image_rounded),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        video.displayTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      if (video.artist != null)
                        Text(
                          video.artist!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.outline,
                          ),
                        ),
                      if (video.views != null)
                        Text(
                          video.views!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.outline,
                          ),
                        ),
                    ],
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

/// 标题最多两行；放不下就从中间截断（保留首尾、用「……」连接），比只在末尾省略更容易认出标题
class _TitleText extends StatelessWidget {
  const _TitleText({
    required this.text,
    required this.style,
    required this.expanded,
  });

  /// 标题最多显示两行。原来是个可传参数，但唯一调用点从没传过值 ——
  /// 留着只会让后来人以为「这里能调」，收成常量后语义不变。
  static const int _maxLines = 2;

  final String text;
  final TextStyle style;

  /// 展开详情时标题显示完整，不再中间省略
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    if (expanded) return Text(text, style: style);
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth <= 0)
          return Text(
            text,
            maxLines: _maxLines,
            overflow: TextOverflow.ellipsis,
            style: style,
          );
        final scaler = MediaQuery.textScalerOf(context);
        final direction = Directionality.of(context);
        bool fits(String candidate) {
          final painter = TextPainter(
            text: TextSpan(text: candidate, style: style),
            maxLines: _maxLines,
            textDirection: direction,
            textScaler: scaler,
          )..layout(maxWidth: constraints.maxWidth);
          final ok = !painter.didExceedMaxLines;
          painter.dispose();
          return ok;
        }

        if (fits(text))
          return Text(
            text,
            maxLines: _maxLines,
            overflow: TextOverflow.ellipsis,
            style: style,
          );
        const marker = '……';
        final characters = text.characters.toList();
        var low = 0;
        var high = characters.length;
        var best = marker;
        // 二分找「开头 + …… + 结尾」能塞进两行的最长结果（开头多留一点）
        while (low <= high) {
          final total = (low + high) ~/ 2;
          final head = (total * .6).ceil();
          final tail = total - head;
          final candidate =
              '${characters.take(head).join()}$marker${tail > 0 ? characters.skip(characters.length - tail).join() : ''}';
          if (fits(candidate)) {
            best = candidate;
            low = total + 1;
          } else {
            high = total - 1;
          }
        }
        return Text(
          best,
          maxLines: _maxLines,
          overflow: TextOverflow.ellipsis,
          style: style,
        );
      },
    );
  }
}

class _MetaText extends StatelessWidget {
  const _MetaText({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(
        icon,
        size: 14,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
      const SizedBox(width: 4),
      Text(label, style: Theme.of(context).textTheme.bodySmall),
    ],
  );
}
