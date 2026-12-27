import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../domain/models/library.dart';
import '../../domain/models/video.dart';
import '../library/library_page.dart';
import '../shared/app_image_cache.dart';
import '../shared/hover_zoom.dart';
import '../shared/press_scale.dart';
import '../shared/video_card.dart';

String _homeTr(BuildContext context, String zh, String tw, String en) {
  final locale = Localizations.localeOf(context);
  if (locale.languageCode == 'en') return en;
  final isTw =
      locale.scriptCode == 'Hant' ||
      const {'TW', 'HK', 'MO'}.contains(locale.countryCode);
  return isTw ? tw : zh;
}

/// 官网个人主页同款「首页」多分类聚合面板。
///
/// 纵向依次呈现「观看记录」「点赞的视频」「稍后观看」「播放清单」等区块，
/// 每个区块右侧提供药丸描边「查看更多 ›」按钮一键切入对应完整页签，
/// 复用本地与远端已拉取的数据，首屏即刻渲染且支持页签栏的实时搜索过滤。
class AccountHomeOverviewPanel extends StatelessWidget {
  const AccountHomeOverviewPanel({
    super.key,
    required this.historyVideos,
    required this.likedVideos,
    required this.watchLaterVideos,
    required this.playlists,
    required this.isRemotePlaylists,
    required this.onOpenHistory,
    required this.onOpenLikes,
    required this.onOpenWatchLater,
    required this.onOpenPlaylists,
    this.searchQuery = '',
  });

  final List<VideoCard> historyVideos;
  final List<VideoCard> likedVideos;
  final List<VideoCard> watchLaterVideos;
  final List<Playlist> playlists;
  final bool isRemotePlaylists;
  final VoidCallback onOpenHistory;
  final VoidCallback onOpenLikes;
  final VoidCallback onOpenWatchLater;
  final VoidCallback onOpenPlaylists;
  final String searchQuery;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final needle = searchQuery.trim().toLowerCase();

    List<VideoCard> filterVideos(List<VideoCard> items) {
      if (needle.isEmpty) return items;
      return items
          .where(
            (v) =>
                v.title.toLowerCase().contains(needle) ||
                (v.artist?.toLowerCase().contains(needle) ?? false),
          )
          .toList(growable: false);
    }

    final history = filterVideos(historyVideos);
    final likes = filterVideos(likedVideos);
    final watchLater = filterVideos(watchLaterVideos);
    final filteredPlaylists = needle.isEmpty
        ? playlists
        : playlists
              .where((p) => p.title.toLowerCase().contains(needle))
              .toList(growable: false);

    final hasAny =
        history.isNotEmpty ||
        likes.isNotEmpty ||
        watchLater.isNotEmpty ||
        filteredPlaylists.isNotEmpty;

    if (!hasAny) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 40),
        child: Center(
          child: Column(
            children: [
              Icon(
                Symbols.video_library_rounded,
                size: 36,
                color: AppDesignTokens.inkMutedOf(context),
              ),
              const SizedBox(height: 12),
              Text(
                needle.isNotEmpty
                    ? _homeTr(
                        context,
                        '没有匹配的内容',
                        '沒有符合的內容',
                        'No matching items',
                      )
                    : _homeTr(
                        context,
                        '暂无观看记录、点赞或播放清单',
                        '暫無觀看紀錄、按讚或播放清單',
                        'No history, likes, or playlists yet',
                      ),
                style: TextStyle(
                  fontSize: 13,
                  color: AppDesignTokens.inkSubtleOf(context),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final viewMoreLabel = _homeTr(context, '查看更多', '查看更多', 'View more');

    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = AppResponsive.columnsFor(
          availableWidth: constraints.maxWidth,
          minCardWidth: 240,
          maxColumns: 6,
        );
        // 与官网个人主页一致：每个视频分区最多展示 2 排（如 5 列 × 2 排 = 10 部），避免整页无限拉长。
        final videoPreviewLimit = columns * 2;
        final playlistColumns = AppResponsive.columnsFor(
          availableWidth: constraints.maxWidth,
          minCardWidth: 220,
          maxColumns: 5,
        );

        final blocks = <Widget>[
          if (history.isNotEmpty)
            _OverviewVideoSection(
              sectionKey: const Key('account_home_section_history'),
              title: _homeTr(context, '观看记录', '觀看紀錄', 'Watch History'),
              viewMoreLabel: viewMoreLabel,
              videos: history.take(videoPreviewLimit).toList(growable: false),
              columns: columns,
              onViewMore: onOpenHistory,
            ),
          if (likes.isNotEmpty)
            _OverviewVideoSection(
              sectionKey: const Key('account_home_section_likes'),
              title: _homeTr(context, '点赞的视频', '按讚的影片', 'Liked Videos'),
              viewMoreLabel: viewMoreLabel,
              videos: likes.take(videoPreviewLimit).toList(growable: false),
              columns: columns,
              onViewMore: onOpenLikes,
            ),
          if (watchLater.isNotEmpty)
            _OverviewVideoSection(
              sectionKey: const Key('account_home_section_watch_later'),
              title: l10n.watchLater,
              viewMoreLabel: viewMoreLabel,
              videos: watchLater
                  .take(videoPreviewLimit)
                  .toList(growable: false),
              columns: columns,
              onViewMore: onOpenWatchLater,
            ),
          if (filteredPlaylists.isNotEmpty)
            _OverviewPlaylistsSection(
              sectionKey: const Key('account_home_section_playlists'),
              title: l10n.playlists,
              viewMoreLabel: viewMoreLabel,
              playlists: filteredPlaylists
                  .take(playlistColumns)
                  .toList(growable: false),
              columns: playlistColumns,
              isRemote: isRemotePlaylists,
              onViewMore: onOpenPlaylists,
            ),
        ];

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < blocks.length; i++) ...[
              if (i > 0) const SizedBox(height: 32),
              blocks[i],
            ],
          ],
        );
      },
    );
  }
}

class _OverviewSectionHeader extends StatelessWidget {
  const _OverviewSectionHeader({
    required this.title,
    required this.viewMoreLabel,
    required this.onViewMore,
  });

  final String title;
  final String viewMoreLabel;
  final VoidCallback onViewMore;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: AppDesignTokens.inkOf(context),
            ),
          ),
        ),
        const SizedBox(width: 12),
        PressScale(
          scale: 0.96,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.pill),
              onTap: onViewMore,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                  border: Border.all(
                    color: AppDesignTokens.strokeOf(context),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      viewMoreLabel,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppDesignTokens.inkSubtleOf(context),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Symbols.chevron_right_rounded,
                      size: 16,
                      color: AppDesignTokens.inkSubtleOf(context),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _OverviewVideoSection extends StatelessWidget {
  const _OverviewVideoSection({
    required this.sectionKey,
    required this.title,
    required this.viewMoreLabel,
    required this.videos,
    required this.columns,
    required this.onViewMore,
  });

  final Key sectionKey;
  final String title;
  final String viewMoreLabel;
  final List<VideoCard> videos;
  final int columns;
  final VoidCallback onViewMore;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: sectionKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _OverviewSectionHeader(
          title: title,
          viewMoreLabel: viewMoreLabel,
          onViewMore: onViewMore,
        ),
        const SizedBox(height: 16),
        VideoCardGrid(
          videos: videos,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          usePageGutter: false,
          cardsPerRow: columns,
          itemBuilder: (context, index, video, horizontal) =>
              VideoCardTile(video: video, horizontal: horizontal),
        ),
      ],
    );
  }
}

class _OverviewPlaylistsSection extends StatelessWidget {
  const _OverviewPlaylistsSection({
    required this.sectionKey,
    required this.title,
    required this.viewMoreLabel,
    required this.playlists,
    required this.columns,
    required this.isRemote,
    required this.onViewMore,
  });

  final Key sectionKey;
  final String title;
  final String viewMoreLabel;
  final List<Playlist> playlists;
  final int columns;
  final bool isRemote;
  final VoidCallback onViewMore;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      key: sectionKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _OverviewSectionHeader(
          title: title,
          viewMoreLabel: viewMoreLabel,
          onViewMore: onViewMore,
        ),
        const SizedBox(height: 16),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: playlists.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: 16,
            mainAxisSpacing: 16,
            childAspectRatio: 1.32,
          ),
          itemBuilder: (context, index) {
            final playlist = playlists[index];
            return CardHover(
              builder: (context, hovered) => DecoratedBox(
                decoration: BoxDecoration(
                  color: AppDesignTokens.surfaceOf(context),
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                  border: Border.all(color: AppDesignTokens.strokeOf(context)),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                  child: Material(
                    type: MaterialType.transparency,
                    child: PressScale(
                      child: InkWell(
                        onTap: () => isRemote
                            ? unawaited(openRemotePlaylistPage(context, playlist))
                            : unawaited(showLocalPlaylistSheet(context, playlist)),
                        hoverColor: Colors.transparent,
                        highlightColor: Colors.transparent,
                        splashColor: Colors.transparent,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(
                                    AppRadius.md,
                                  ),
                                  child: SizedBox(
                                    width: double.infinity,
                                    child: playlist.coverUrl?.isNotEmpty == true
                                        ? ZoomOnHover(
                                            hovered: hovered,
                                            child: AppCachedNetworkImage(
                                              imageUrl: playlist.coverUrl!,
                                              fit: BoxFit.cover,
                                              memCacheWidth: 480,
                                              faceFocus: true,
                                              errorWidget:
                                                  (context, url, error) =>
                                                      ColoredBox(
                                                        color: AppDesignTokens
                                                            .fieldFillOf(
                                                              context,
                                                            ),
                                                        child: Icon(
                                                          Symbols
                                                              .playlist_play_rounded,
                                                          size: 32,
                                                          color: AppDesignTokens
                                                              .inkMutedOf(
                                                                context,
                                                              ),
                                                        ),
                                                      ),
                                            ),
                                          )
                                        : ColoredBox(
                                            color: AppDesignTokens.fieldFillOf(
                                              context,
                                            ),
                                            child: Icon(
                                              Symbols.playlist_play_rounded,
                                              size: 32,
                                              color: AppDesignTokens.inkMutedOf(
                                                context,
                                              ),
                                            ),
                                          ),
                                  ),
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    playlist.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: AppDesignTokens.inkOf(context),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    l10n.videoCount(playlist.count),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                      color: AppDesignTokens.accentOf(context),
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
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
