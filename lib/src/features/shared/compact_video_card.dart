import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../core/app_radius.dart';
import 'press_scale.dart';
import 'app_image_cache.dart';
import 'hover_zoom.dart';

import '../../domain/models/video.dart';
import '../video/play_window.dart';
import 'video_card.dart';

const compactVideoCardsPerRow = 3;

class CompactVideoCard extends ConsumerWidget {
  const CompactVideoCard({super.key, required this.video, this.onTap});

  final VideoCard video;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final cacheWidth = videoCardCacheWidth(constraints.maxWidth, MediaQuery.devicePixelRatioOf(context));
        return CardHover(
          builder: (context, hovered) => Material(
            color: Colors.transparent,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.sm)),
            clipBehavior: Clip.antiAlias,
            child: PressScale(
              isolateRepaint: false,
              child: InkWell(
              // 统一入口：Windows 上按设置弹出独立播放窗口，其余平台窗口内跳转。
              onTap: onTap ?? (video.id.isEmpty ? null : () => openVideo(context, ref, video.id)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 网格给的是固定高度，封面吃掉剩余空间（图片裁切而不是溢出）
                  Expanded(child: _cover(theme, cacheWidth, hovered)),
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 40,
                    child: Text(
                      video.displayTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            )),
          ),
        );
      },
    );
  }

  Widget _cover(ThemeData theme, int cacheWidth, bool hovered) => ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ZoomOnHover(
              hovered: hovered,
              child: AppCachedNetworkImage(
                imageUrl: video.coverUrl,
                fit: BoxFit.cover,
                memCacheWidth: cacheWidth,
                faceFocus: true,
                fadeInDuration: Duration.zero,
                fadeOutDuration: Duration.zero,
                placeholder: (context, url) => ColoredBox(
                  color: theme.colorScheme.surfaceContainerHighest,
                ),
                errorWidget: (context, url, error) => ColoredBox(
                  color: theme.colorScheme.surfaceContainerHighest,
                  child: const Center(child: Icon(Symbols.broken_image_rounded)),
                ),
              ),
            ),
            if (video.duration != null)
              Positioned(right: 6, bottom: 6, child: _OverlayText(text: video.duration!)),
            // 同 `video_card.dart`：贴边的封面补 1px 内描边，浅色 black/10、深色 white/10。
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: (theme.brightness == Brightness.dark ? Colors.white : Colors.black)
                          .withValues(alpha: .10),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
}

class CompactVideoCardGrid extends StatelessWidget {
  const CompactVideoCardGrid({super.key, required this.videos, this.itemBuilder, this.cardsPerRow, this.rowsPerScreen});

  final List<VideoCard> videos;
  final Widget Function(BuildContext context, int index, VideoCard video)? itemBuilder;

  /// 指定每行几个（为空时用默认值）。
  final int? cardsPerRow;

  /// 指定一屏显示几行（卡片高度按可用高度反推）。
  final int? rowsPerScreen;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const horizontalPadding = 24.0;
        const crossAxisSpacing = 10.0;
        const mainAxisSpacing = 12.0;
        final perRow = cardsPerRow ?? compactVideoCardsPerRow;
        final cardWidth = (constraints.maxWidth - horizontalPadding - crossAxisSpacing * (perRow - 1)) / perRow;
        final rows = rowsPerScreen;
        final cardHeight = rows != null && constraints.hasBoundedHeight
            ? ((constraints.maxHeight - 36 - MediaQuery.paddingOf(context).bottom - mainAxisSpacing * (rows - 1)) / rows).clamp(96.0, 460.0)
            : cardWidth * 4 / 3 + 46;
        return GridView.builder(
          padding: EdgeInsets.fromLTRB(12, 12, 12, 24 + MediaQuery.paddingOf(context).bottom),
          scrollCacheExtent: const ScrollCacheExtent.pixels(720),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: perRow,
            mainAxisSpacing: mainAxisSpacing,
            crossAxisSpacing: crossAxisSpacing,
            mainAxisExtent: cardHeight,
          ),
          itemCount: videos.length,
          itemBuilder: (context, index) =>
              itemBuilder?.call(context, index, videos[index]) ?? CompactVideoCard(video: videos[index]),
        );
      },
    );
  }
}

class _OverlayText extends StatelessWidget {
  const _OverlayText({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
      );
}
