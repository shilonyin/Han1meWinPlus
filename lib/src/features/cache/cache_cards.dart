import 'dart:io';

import 'package:flutter/material.dart';
import '../../domain/models/video_title.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_dialog.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../core/decode_size.dart';
import '../../data/local/download_repository.dart';
import '../../domain/models/download.dart';
import '../shared/app_image_cache.dart';
import '../shared/hover_zoom.dart';
import '../shared/motion_icon.dart';
import '../shared/motion_widgets.dart';
import '../shared/press_scale.dart';
import '../video/play_window.dart';
import 'cache_format.dart';

/// 网格卡 ⋮ 菜单里的一条动作。danger 用于「删除」这类不可逆操作的红色文案。
typedef CacheCardMenuEntry = ({
  String label,
  IconData icon,
  VoidCallback onTap,
  bool danger,
});

/// 剧集、漫画和本地媒体共用同一张卡，进度队列另用横向布局。
class CacheGridCard extends StatelessWidget {
  const CacheGridCard({
    super.key,
    this.cover,
    this.networkCoverUrl,
    this.fallbackIcon = Symbols.movie_rounded,
    required this.title,
    required this.statusLabel,
    this.bytes = 0,
    this.count = 1,
    required this.onTap,
    this.menu = const [],
    this.countLabel,
    this.coverAspectRatio = 16 / 9,
    this.selecting = false,
    this.selected = false,
    this.onSelect,
    this.group = false,
    this.detail,
    this.badge,
    this.onMenu,
    this.progress,
    this.menuLabel,
    this.asRow = false,
  });

  final String title;
  final String statusLabel;
  final String? countLabel;
  final double coverAspectRatio;
  final String? detail;
  final String? badge;
  final String? menuLabel;
  final bool asRow;
  final bool selecting;
  final bool selected;
  final bool group;
  final int bytes;
  final int count;
  final double? progress;
  final CoverImage? cover;
  final String? networkCoverUrl;
  final IconData fallbackIcon;
  final VoidCallback onTap;
  final VoidCallback? onSelect;
  final List<CacheCardMenuEntry> menu;
  final void Function(BuildContext, Offset?)? onMenu;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final accent = AppDesignTokens.accentOf(context);
    final muted = AppDesignTokens.inkSubtleOf(context);
    final ink = AppDesignTokens.inkOf(context);
    final showMenu = !selecting && (menu.isNotEmpty || onMenu != null);
    final interactive = !selecting || onSelect != null;
    final countText = countLabel ?? l.folderContents(count);
    final size = bytes > 0 ? formatBytes(bytes) : '';
    final radius = BorderRadius.circular(AppRadius.sm);
    void openMenu(BuildContext anchor, {Offset? position}) {
      if (onMenu != null) {
        onMenu!(anchor, position);
        return;
      }
      showCacheCardMenu(anchor, menu, position: position);
    }

    final more = showMenu
        ? Builder(
            builder: (anchor) => PressScale(
              child: IconButton(
                tooltip: menuLabel ?? l.moreActions,
                iconSize: 19,
                visualDensity: VisualDensity.compact,
                onPressed: () => openMenu(anchor),
                icon: Icon(Symbols.more_horiz_rounded, color: muted),
              ),
            ),
          )
        : null;
    final artwork = DownloadArtwork(
      cover: cover,
      url: networkCoverUrl,
      icon: group ? Symbols.folder_rounded : fallbackIcon,
    );
    final name = Tooltip(
      message: title,
      triggerMode: TooltipTriggerMode.manual,
      child: Text(
        cleanDisplayTitle(title),
        style: TextStyle(
          fontWeight: group || selected ? FontWeight.w600 : FontWeight.w500,
          fontSize: asRow ? 15 : 14,
          height: 1.4,
          color: selected ? accent : ink,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
    final hintStyle = TextStyle(
      fontSize: 12.5,
      height: 1.4,
      color: muted,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    Widget hint(String text) => Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: hintStyle,
    );

    Widget check({bool overImage = false}) => PressScale(
      child: IconButton(
        tooltip: l.select,
        visualDensity: VisualDensity.compact,
        onPressed: onSelect,
        style: IconButton.styleFrom(
          overlayColor: Colors.transparent,
          backgroundColor: selected
              ? accent
              : asRow && !overImage
              ? Colors.transparent
              : Colors.black54,
          foregroundColor: selected
              ? Theme.of(context).colorScheme.onPrimary
              : asRow && !overImage
              ? muted
              : Colors.white,
        ),
        icon: PulseOnChange(
          active: selected,
          peakScale: 1.08,
          child: MotionStateIcon(
            icon: selected
                ? Symbols.check_rounded
                : Symbols.radio_button_unchecked_rounded,
            size: 18,
          ),
        ),
      ),
    );

    Widget fileRow(bool showCheck) => LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 620 * AppResponsive.textScaleOf(context);
        final hasPreview = cover != null || networkCoverUrl?.isNotEmpty == true;
        final note = [
          if (detail != null) detail! else countText,
          if (!wide && badge != null) badge!,
          if (!wide && size.isNotEmpty) size,
          if (progress != null && progress! > 0)
            '${(progress!.clamp(0, 1) * 100).floor()}%',
        ].join(' · ');
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
          child: Row(
            children: [
              SizedBox(
                width: hasPreview ? 80 : 40,
                height: hasPreview ? 46 : 40,
                child: hasPreview
                    ? Stack(
                        fit: StackFit.expand,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(AppRadius.xs),
                            child: artwork,
                          ),
                          if (showCheck) Center(child: check(overImage: true)),
                        ],
                      )
                    : showCheck
                    ? Center(child: check())
                    : Icon(
                        group ? Symbols.folder_rounded : fallbackIcon,
                        fill: group ? 1 : 0,
                        size: group ? 26 : 23,
                        color: group ? accent : muted,
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    name,
                    if (!wide) ...[const SizedBox(height: 4), hint(note)],
                  ],
                ),
              ),
              if (wide) ...[
                const SizedBox(width: 16),
                SizedBox(
                  width: AppResponsive.scaled(context, 132),
                  child: hint(note),
                ),
                SizedBox(
                  width: AppResponsive.scaled(context, 96),
                  child: hint(badge ?? ''),
                ),
                SizedBox(
                  width: AppResponsive.scaled(context, 96),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: hint(size),
                  ),
                ),
                const SizedBox(width: 24),
              ],
              more ?? const SizedBox.square(dimension: 32),
            ],
          ),
        );
      },
    );
    Widget poster(bool hovered, bool showCheck) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AspectRatio(
          aspectRatio: coverAspectRatio,
          child: ClipRRect(
            borderRadius: radius,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ZoomOnHover(hovered: hovered && interactive, child: artwork),
                if (group || badge != null)
                  Positioned(
                    left: 8,
                    bottom: 8,
                    child: CacheCoverBadge(
                      icon: group ? Symbols.folder_rounded : null,
                      text: group ? countText : badge!,
                    ),
                  ),
                if (showCheck) Positioned(top: 6, left: 6, child: check()),
                if (progress != null)
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: LinearProgressIndicator(
                      value: progress!.clamp(0, 1),
                      minHeight: 4,
                      color: accent,
                    ),
                  ),
                if (selected)
                  IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: radius,
                        border: Border.all(width: 2, color: accent),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  name,
                  const SizedBox(height: 2),
                  if (countLabel != null)
                    Row(
                      children: [
                        Flexible(child: hint(countText)),
                        const SizedBox(width: 8),
                        Flexible(child: hint(statusLabel)),
                        if (size.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Flexible(child: hint(size)),
                        ],
                      ],
                    )
                  else
                    hint(
                      [
                        if (detail != null && detail!.isNotEmpty)
                          detail!
                        else if (!group)
                          countText,
                        if (size.isNotEmpty) size,
                        if (group || (detail == null && size.isEmpty))
                          statusLabel,
                      ].join(' · '),
                    ),
                ],
              ),
            ),
            if (more != null) more,
          ],
        ),
      ],
    );
    return CardHover(
      enabled: interactive,
      builder: (context, hovered) {
        final showCheck = onSelect != null && (hovered || selecting);
        return Semantics(
          selected: selecting && onSelect != null ? selected : null,
          button: interactive,
          child: Material(
            color: asRow && selected
                ? accent.withValues(alpha: .08)
                : Colors.transparent,
            borderRadius: radius,
            child: PressScale(
              enabled: interactive,
              scale: asRow ? .997 : .985,
              child: InkWell(
                onTap: selecting ? onSelect : onTap,
                onLongPress: onSelect,
                onSecondaryTapDown: showMenu
                    ? (details) =>
                          openMenu(context, position: details.globalPosition)
                    : null,
                borderRadius: radius,
                focusColor: accent.withValues(alpha: .14),
                hoverColor: accent.withValues(alpha: asRow ? .065 : .035),
                child: asRow ? fileRow(showCheck) : poster(hovered, showCheck),
              ),
            ),
          ),
        );
      },
    );
  }
}

class DownloadArtwork extends StatelessWidget {
  const DownloadArtwork({super.key, this.cover, this.url, required this.icon});
  final CoverImage? cover;
  final String? url;

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    if (cover != null) {
      return FaceAlignedImage(
        provider: cover!.image,
        faceUrl: cover!.faceUrl,
        fit: BoxFit.cover,
      );
    }
    if (url != null && url!.isNotEmpty) {
      return LayoutBuilder(
        builder: (context, box) => AppCachedNetworkImage(
          imageUrl: url!,
          fit: BoxFit.cover,
          memCacheWidth: DecodeSize.forCard(
            box.maxWidth,
            MediaQuery.devicePixelRatioOf(context),
          ),
          errorWidget: (_, __, ___) => _fallback(context),
        ),
      );
    }
    return _fallback(context);
  }

  Widget _fallback(BuildContext context) => ColoredBox(
    color: AppDesignTokens.fieldFillOf(context),
    child: Center(
      child: Icon(icon, color: AppDesignTokens.inkSubtleOf(context), size: 28),
    ),
  );
}

/// 弹出路由负责窗口边缘避让、焦点和 Esc，右键跟随鼠标，按钮跟随锚点。
Future<void> showCacheCardMenu(
  BuildContext anchorContext,
  List<CacheCardMenuEntry> entries, {
  Offset? position,
}) async {
  if (entries.isEmpty) return;
  final box = anchorContext.findRenderObject();
  final overlay = Overlay.of(anchorContext).context.findRenderObject();
  if (box is! RenderBox || overlay is! RenderBox) return;
  final point = overlay.globalToLocal(
    position ?? box.localToGlobal(box.size.bottomLeft(Offset.zero)),
  );
  final scheme = Theme.of(anchorContext).colorScheme;
  final result = await showMenu<int>(
    context: anchorContext,
    position: RelativeRect.fromSize(point & Size.zero, overlay.size),
    menuPadding: const EdgeInsets.symmetric(vertical: 4),
    popUpAnimationStyle: AnimationStyle(
      duration: motionDuration(anchorContext, AppMotion.quick),
      reverseDuration: motionDuration(anchorContext, AppMotion.instant),
      curve: AppMotion.settle,
      reverseCurve: AppMotion.unsettle,
    ),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadius.md),
      side: BorderSide(color: AppDesignTokens.strokeOf(anchorContext)),
    ),
    color: AppDesignTokens.surfaceRaisedOf(anchorContext),
    items: [
      for (final (index, item) in entries.indexed)
        PopupMenuItem<int>(
          value: index,
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Icon(
                item.icon,
                size: 16,
                color: item.danger ? scheme.error : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  item.label,
                  style: TextStyle(
                    fontSize: 13,
                    color: item.danger ? scheme.error : scheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
    ],
  );
  if (result != null && anchorContext.mounted) entries[result].onTap();
}

double cacheCardFooter(BuildContext context) =>
    24 + MediaQuery.textScalerOf(context).scale(38);

/// 队列每项单独布局。错误原因可悬停取全文，进度未知时不伪造百分比。
class DownloadQueueRow extends StatelessWidget {
  const DownloadQueueRow({
    super.key,
    required this.title,
    required this.status,
    required this.progress,
    required this.info,
    required this.artwork,
    required this.onTap,
    required this.menu,
    this.action,
    this.tag,
    this.error,
  });
  final String title;
  final DownloadStatus status;
  final double? progress;
  final String info;
  final String? tag;
  final String? error;
  final Widget? artwork;
  final Widget? action;
  final VoidCallback onTap;
  final List<CacheCardMenuEntry> menu;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final accent = AppDesignTokens.accentOf(context);
    final muted = AppDesignTokens.inkSubtleOf(context);
    final failed = status == DownloadStatus.failed;
    final color = failed
        ? Theme.of(context).colorScheme.error
        : status == DownloadStatus.downloading
        ? accent
        : muted;
    final value = progress?.clamp(0.0, 1.0);
    final text = failed && error?.isNotEmpty == true ? error! : info;
    final statusLabel = taskStatusLabel(l, status);
    final radius = BorderRadius.circular(AppRadius.lg);
    return LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxWidth < 620 * AppResponsive.textScaleOf(context);
        final label = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                statusLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ),
            if (tag != null && tag!.isNotEmpty) ...[
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  tag!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: muted),
                ),
              ),
            ],
          ],
        );
        final name = Tooltip(
          message: title,
          child: Text(
            cleanDisplayTitle(title),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: AppDesignTokens.inkOf(context),
            ),
          ),
        );
        final details = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!failed) ...[
              TweenAnimationBuilder<double>(
                tween: Tween<double>(end: (value ?? 0).clamp(0.0, 1.0)),
                duration: motionDuration(context, AppMotion.standard),
                curve: AppMotion.silk,
                builder: (context, animatedValue, _) => LinearProgressIndicator(
                  value: animatedValue,
                  minHeight: 5,
                  color: color,
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                  backgroundColor: AppDesignTokens.strokeOf(context),
                ),
              ),
              const SizedBox(height: 6),
            ],
            Row(
              children: [
                Expanded(
                  child: Tooltip(
                    message: text,
                    child: Text(
                      text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: failed ? color : muted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
                if (value != null && !failed) ...[
                  const SizedBox(width: 12),
                  Text(
                    '${(value * 100).floor()}%',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: color,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ],
            ),
          ],
        );
        return Material(
          type: MaterialType.transparency,
          child: PressScale(
            scale: .996,
            child: InkWell(
              onTap: onTap,
              borderRadius: radius,
              onSecondaryTapDown: (event) => showCacheCardMenu(
                context,
                menu,
                position: event.globalPosition,
              ),
              hoverColor: accent.withValues(alpha: .05),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: compact ? 12 : 16,
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        if (artwork != null && box.maxWidth > 340) ...[
                          ClipRRect(
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                            child: SizedBox(
                              width: compact ? 80 : 120,
                              height: compact ? 48 : 68,
                              child: artwork,
                            ),
                          ),
                          SizedBox(width: compact ? 12 : 20),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (compact) ...[
                                name,
                                const SizedBox(height: 4),
                                label,
                              ] else ...[
                                Row(
                                  children: [
                                    Expanded(child: name),
                                    const SizedBox(width: 12),
                                    Flexible(
                                      child: Align(
                                        alignment: Alignment.centerRight,
                                        child: label,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 16),
                                details,
                              ],
                            ],
                          ),
                        ),
                        SizedBox(width: compact ? 8 : 24),
                        if (action != null) action!,
                        const SizedBox(width: 4),
                        Builder(
                          builder: (anchor) => PressScale(
                            child: IconButton(
                              tooltip: l.moreActions,
                              onPressed: () => showCacheCardMenu(anchor, menu),
                              icon: Icon(
                                Symbols.more_horiz_rounded,
                                color: muted,
                                size: 20,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (compact) ...[const SizedBox(height: 12), details],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class DownloadQueue extends StatelessWidget {
  const DownloadQueue({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
  });
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  @override
  Widget build(BuildContext context) {
    final gutter = AppResponsive.gutterFor(MediaQuery.sizeOf(context).width);
    return ListView.separated(
      padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 24),
      itemCount: itemCount,
      itemBuilder: itemBuilder,
      separatorBuilder: (context, index) =>
          Divider(height: 1, color: AppDesignTokens.dividerOf(context)),
    );
  }
}

class CacheCoverGrid extends StatelessWidget {
  const CacheCoverGrid({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.coverAspectRatio = 16 / 9,
    this.minCardWidth = 240,
    this.maxColumns = 6,
    this.asList = false,
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  /// 封面宽高比：剧集 16:9，漫画竖版传 .68（与 [CacheGridCard] 同一个值）。
  final double coverAspectRatio;

  /// 推列数用的单卡目标宽：竖版封面窄，同样的行宽能多排几列。
  final double minCardWidth;
  final int maxColumns;
  final bool asList;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // 与主页 VideoCardGrid 同一套节奏：先扣留白得内容宽，再按内容宽推列数
        // （每行最多 6 张）与卡宽，列间距 20 均分，宽屏不会把一行拉得过长。
        final gutter = AppResponsive.gutterFor(
          MediaQuery.sizeOf(context).width,
        );
        if (asList)
          return ListView.separated(
            padding: EdgeInsets.fromLTRB(
              gutter,
              0,
              gutter,
              24 + MediaQuery.paddingOf(context).bottom,
            ),
            itemBuilder: itemBuilder,
            itemCount: itemCount,
            separatorBuilder: (context, index) => Divider(
              height: 1,
              indent: 8,
              endIndent: 8,
              color: AppDesignTokens.dividerOf(context),
            ),
          );
        final contentWidth = (constraints.maxWidth - gutter * 2).clamp(
          0.0,
          double.infinity,
        );
        final columns = (contentWidth / minCardWidth).floor().clamp(
          contentWidth < 340 ? 1 : 2,
          maxColumns,
        );
        final width = (contentWidth - 20 * (columns - 1)) / columns;
        return GridView.builder(
          padding: EdgeInsets.fromLTRB(
            gutter,
            4,
            gutter,
            24 + MediaQuery.paddingOf(context).bottom,
          ),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 20,
            crossAxisSpacing: 20,
            // 标题和信息行随字号增高，封面保持原比例。
            mainAxisExtent: width / coverAspectRatio + cacheCardFooter(context),
          ),
          itemCount: itemCount,
          itemBuilder: itemBuilder,
        );
      },
    );
  }
}

/// 缓存卡片右下角的角标（时长 / 体积这类叠在封面上的信息）。
class CacheCoverBadge extends StatelessWidget {
  const CacheCoverBadge({super.key, this.icon, required this.text});

  final IconData? icon;
  final String text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: .55),
      borderRadius: BorderRadius.circular(AppRadius.xs),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: Colors.white),
            const SizedBox(width: 4),
          ],
          Text(
            text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              height: 1.2,
            ),
          ),
        ],
      ),
    ),
  );
}

/// 单条已完成缓存的卡片：与文件夹卡同一套版式，只是没有叠层、角标显示时长。
///
/// 没有归入任何分组的影片用这张卡直接铺在网格里（对应离线缓存里那些不属于
/// 任何合集的单个视频），点一下就能播；归入分组的则聚成 [CacheFolderCard]。
class CacheVideoCard extends StatelessWidget {
  const CacheVideoCard({
    super.key,
    required this.task,
    required this.onTap,
    this.onLongPress,
  });

  final DownloadTask task;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cover = localCoverImage(task);
    final bytes = task.totalBytes > 0 ? task.totalBytes : task.downloadedBytes;
    final duration = task.duration;
    return CardHover(
      // InkWell 必须有 Material 祖先才能画水波纹：缺了它，鼠标一悬停就走
      // Material.of(context) 的空值分支，release 下直接抛异常（与主页卡同一处理）。
      builder: (context, hovered) => Material(
        type: MaterialType.transparency,
        child: PressScale(
          child: InkWell(
            // 之前这里是 `GestureDetector(onLongPress: ...)` 且**没有** onTap ——
            // 传入的播放回调被完全忽略，卡片点上去毫无反应（长按却能进多选）。
            borderRadius: BorderRadius.circular(AppRadius.md),
            onTap: onTap,
            onLongPress: onLongPress,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // 推近只包图，角标留在外面：角标跟着放大会糊，还会溢出卡边。
                        ZoomOnHover(
                          hovered: hovered,
                          child: cover != null
                              ? FaceAlignedImage(
                                  provider: cover.image,
                                  faceUrl: cover.faceUrl,
                                  fit: BoxFit.cover,
                                )
                              : ColoredBox(
                                  color:
                                      theme.colorScheme.surfaceContainerHighest,
                                  child: Icon(
                                    Symbols.movie_rounded,
                                    size: 32,
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                        ),
                        if (bytes > 0)
                          Positioned(
                            left: 6,
                            bottom: 6,
                            child: CacheCoverBadge(
                              icon: Symbols.save_alt_rounded,
                              text: formatBytes(bytes),
                            ),
                          ),
                        if (duration != null && duration.isNotEmpty)
                          Positioned(
                            right: 6,
                            bottom: 6,
                            child: CacheCoverBadge(text: duration),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  cleanDisplayTitle(task.title),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  task.quality.isEmpty
                      ? formatBytes(bytes)
                      : '${task.quality} · ${formatBytes(bytes)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.outline,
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

/// 一张卡片的封面：可能是本地已经下好的文件，也可能是网络封面。
///
/// [faceUrl] 是这张封面「来自哪张网络图」，人脸取景（[FaceAlignedImage]）要用它
/// 去查检测结果；本地文件没有可查的来源时为 null，按居中处理。
@immutable
class CoverImage {
  const CoverImage({required this.image, this.faceUrl});

  final ImageProvider image;
  final String? faceUrl;
}

/// `File.existsSync()` 的短期记忆化。
///
/// 这两个封面函数在 `build` / `itemBuilder` 里被调用（`cache_cards.dart` 四处、
/// `cache_page.dart` 三处、`cache_folder_page.dart` 一处），而 `existsSync` 是
/// **同步系统调用** —— 列表滚动时每个卡片每次重建都做一次 stat；
/// `folderCoverImage` 更糟：`.where(...).firstOrNull` 会对组内**每个任务**逐个 stat，
/// 一个文件夹几十集就是几十次同步 IO 串行跑在 build 里。
///
/// 带 TTL 而不是永久缓存：`deleteTasks` 会连文件一起删，永久缓存会让已删的封面
/// 仍然被当成存在（`FileImage` 拿不到图就显示破图）。30 秒足够覆盖一次滚动。
final _fileExistsCache = <String, ({bool exists, DateTime at})>{};
const _fileExistsTtl = Duration(seconds: 30);

bool _existsCached(String path) {
  final now = DateTime.now();
  final cached = _fileExistsCache[path];
  if (cached != null && now.difference(cached.at) < _fileExistsTtl) {
    return cached.exists;
  }
  final exists = File(path).existsSync();
  _fileExistsCache[path] = (exists: exists, at: now);
  return exists;
}

// 根据已有记录选初始视图，避免对整个片库同步查盘。
bool hasDownloadCover(DownloadTask task) =>
    (task.localCoverPath?.isNotEmpty ?? false) ||
    (task.coverUrl?.isNotEmpty ?? false);

/// 取一条任务可用的本地封面（没有本地图就退回网络封面）。
CoverImage? localCoverImage(DownloadTask task) {
  final local = task.localCoverPath;
  if (local != null && _existsCached(local)) {
    return CoverImage(image: FileImage(File(local)), faceUrl: task.coverUrl);
  }
  final remote = task.coverUrl;
  if (remote == null || remote.isEmpty) return null;
  return CoverImage(image: appCachedImage(remote), faceUrl: remote);
}

/// 一组任务可用的封面：优先本地已下好的图，否则退回第一条的网络封面。
///
/// 文件夹卡与集合内页的头部封面都要这个判断，抽出来共用。
CoverImage? folderCoverImage(List<DownloadTask> tasks) {
  final localTask = tasks
      .where((task) => task.localCoverPath != null)
      .where((task) => _existsCached(task.localCoverPath!))
      .firstOrNull;
  final remote = tasks
      .map((task) => task.coverUrl)
      .whereType<String>()
      .where((url) => url.isNotEmpty)
      .firstOrNull;
  if (localTask != null) {
    return CoverImage(
      image: FileImage(File(localTask.localCoverPath!)),
      faceUrl: localTask.coverUrl,
    );
  }
  return remote == null
      ? null
      : CoverImage(image: appCachedImage(remote), faceUrl: remote);
}

class CacheEpisodeCard extends StatelessWidget {
  const CacheEpisodeCard({
    this.asRow = false,
    super.key,
    required this.task,
    required this.selected,
    required this.selecting,
    required this.onTap,
    required this.onLongPress,
    required this.onMenu,
  });

  final bool asRow;
  final DownloadTask task;
  final bool selected;

  /// 多选时只切换选中状态。
  final bool selecting;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  /// ⋮ 菜单回调，带上按钮自身的 context 供 [showCacheCardMenu] 精确锚定。
  final void Function(BuildContext anchorContext, Offset? position) onMenu;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return CacheGridCard(
      asRow: asRow,
      title: task.title,
      statusLabel: taskStatusLabel(l, task.status),
      cover: localCoverImage(task),
      badge: asRow
          ? task.quality
          : task.duration?.isNotEmpty == true
          ? task.duration
          : null,
      bytes: task.status == DownloadStatus.completed
          ? totalBytesOf([task])
          : task.downloadedBytes,
      detail: [
        if (task.status != DownloadStatus.completed)
          taskStatusLabel(l, task.status),
        if (asRow) task.duration ?? '' else task.quality,
      ].where((v) => v.isNotEmpty).join(' · '),
      selecting: selecting,
      selected: selected,
      onSelect: onLongPress,
      progress: task.status == DownloadStatus.completed ? null : task.progress,
      onTap: onTap,
      menuLabel: l.more,
      onMenu: onMenu,
    );
  }
}

/// 「剧集聚合」文件夹卡片：一个分组（通常是一个系列）聚成一张卡。
///
/// 这是参考离线缓存的「文件夹」形态：封面叠一摞纸的厚度感、右下角标总体积、
/// 标题下一行写「N 个内容」，点进去才是分集列表。分组内的进度也会汇总显示，
/// 这样在网格上一眼能看出这个系列下了多少。
class CacheFolderCard extends StatelessWidget {
  const CacheFolderCard({
    super.key,
    required this.group,
    required this.tasks,
    required this.onTap,
    this.onLongPress,
  });

  final DownloadGroup group;
  final List<DownloadTask> tasks;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final cover = folderCoverImage(tasks);
    final bytes = totalBytesOf(tasks);
    final active = tasks
        .where((task) => task.status == DownloadStatus.downloading)
        .toList();
    final progress = active.isEmpty ? null : active.first.progress;
    return CardHover(
      // InkWell 必须有 Material 祖先才能画水波纹：缺了它，鼠标一悬停就走
      // Material.of(context) 的空值分支，release 下直接抛异常（与主页卡同一处理）。
      builder: (context, hovered) => Material(
        type: MaterialType.transparency,
        child: PressScale(
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadius.md),
            onTap: onTap,
            onLongPress: onLongPress,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Stack(
                    children: [
                      // 底下错开的两层"纸"：做出文件夹里叠着多份内容的感觉（同款处理）。
                      Positioned(
                        left: 8,
                        right: 8,
                        top: 0,
                        bottom: 8,
                        child: _StackSheet(
                          color: theme.colorScheme.surfaceContainerHighest
                              .withValues(alpha: .55),
                        ),
                      ),
                      Positioned(
                        left: 4,
                        right: 4,
                        top: 4,
                        bottom: 4,
                        child: _StackSheet(
                          color: theme.colorScheme.surfaceContainerHighest
                              .withValues(alpha: .8),
                        ),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        top: 8,
                        bottom: 0,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              // 只推近最上面那张图；底下两层"纸"不动，否则文件夹的厚度
                              // 会跟着放大，看着像整摞都被拉伸了。
                              ZoomOnHover(
                                hovered: hovered,
                                child: cover != null
                                    ? FaceAlignedImage(
                                        provider: cover.image,
                                        faceUrl: cover.faceUrl,
                                        fit: BoxFit.cover,
                                      )
                                    : ColoredBox(
                                        color: theme
                                            .colorScheme
                                            .surfaceContainerHighest,
                                        child: Icon(
                                          Symbols.folder_rounded,
                                          size: 36,
                                          color: theme
                                              .colorScheme
                                              .onSurfaceVariant,
                                        ),
                                      ),
                              ),
                              if (progress != null)
                                Align(
                                  alignment: Alignment.bottomCenter,
                                  child: LinearProgressIndicator(
                                    value: progress <= 0 ? null : progress,
                                    minHeight: 3,
                                  ),
                                ),
                              Positioned(
                                right: 6,
                                bottom: 8,
                                child: CacheCoverBadge(
                                  icon: Symbols.folder_rounded,
                                  text: l10n.folderContents(tasks.length),
                                ),
                              ),
                              if (bytes > 0)
                                Positioned(
                                  left: 6,
                                  bottom: 8,
                                  child: CacheCoverBadge(
                                    icon: Symbols.save_alt_rounded,
                                    text: formatBytes(bytes),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  group.id == 'default' ? l10n.cachedDownloads : group.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  // 有任务在跑时显示进度，否则显示体积（与封面角标互补）。
                  active.isEmpty
                      ? formatBytes(bytes)
                      : '${(progress! * 100).clamp(0, 100).toStringAsFixed(0)}%',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.outline,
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

class _StackSheet extends StatelessWidget {
  const _StackSheet({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(AppRadius.md),
    ),
  );
}

/// 缓存在下载中的任务是否是「暂停/失败」这类**需要用户再点一下才会动**的状态。
///
/// 只有这两种状态才在封面中央压一个主操作按钮（「开始缓存」/「重试」）：
/// 正在跑和排队中的任务封面保持干净，进度本身已经说明了它在动。
bool _needsPrimaryAction(DownloadStatus status) =>
    status == DownloadStatus.paused || status == DownloadStatus.failed;

/// 「正在缓存」页签里的单条任务卡片（离线缓存那套版式）。
///
/// 与「已缓存视频」的网格卡不同，这一版把**操作直接压在封面上**：
/// 右上角「前往详情页」是去影片页的入口，封面中央是当前状态的主操作
/// （暂停中显示「开始缓存」、失败显示「重试」），标题右侧的 ⋮ 收着
/// 暂停 / 继续 / 重试 / 删除。卡片底部一条细进度条 + 一行状态文字。
///
/// 之所以从横排列表换成网格卡：横排只在"一屏盯一条"时好读，而缓存页经常同时
/// 挂着好几条任务，横排的封面小到看不清是哪个片子，网格卡能一眼认出封面。
class CacheTaskCard extends ConsumerWidget {
  const CacheTaskCard({
    super.key,
    required this.task,
    required this.selected,
    required this.selecting,
    required this.onSelect,
  });

  final DownloadTask task;
  final bool selected;

  /// 多选态：此时候封面上的浮层按钮换成勾选圈，点卡片是切换选中而不是进详情。
  final bool selecting;

  /// 切换这一条的选中状态（长按、或多选态下点整张卡）。
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final cover = localCoverImage(task);
    final controller = ref.read(downloadProvider.notifier);
    // 主操作按状态分派：暂停/失败时封面中央那个按钮点下去就是"继续跑起来"。
    final primary = !_needsPrimaryAction(task.status)
        ? null
        : switch (task.status) {
            DownloadStatus.paused => (
              label: l10n.startCache,
              action: () => controller.resumeTasks({task.id}),
            ),
            DownloadStatus.failed => (
              label: l10n.retry,
              action: () => controller.retry(task.id),
            ),
            _ => null,
          };
    return CardHover(
      // 多选态下不给悬停反馈：这时点卡片是「勾选」而不是「进去看」。
      enabled: !selecting,
      builder: (context, hovered) => Material(
        color: selected
            ? theme.colorScheme.secondaryContainer.withValues(alpha: .5)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadius.md),
        clipBehavior: Clip.antiAlias,
        child: PressScale(
          child: InkWell(
            onTap: selecting
                ? onSelect
                : () => openVideo(context, ref, task.videoCode),
            onLongPress: onSelect,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 封面自己守住 16:9：格子高度是按宽度估的，字号或状态行一变就不准。
                // 让 AspectRatio 直接定高，文字紧跟在下面，比例永远是准的；
                // 格子给的那点富余高度留在卡片底部，不至于把画面拉扁。
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // 封面推近，压在封面上的胶囊按钮与勾选圈不跟着放大。
                        ZoomOnHover(
                          hovered: hovered,
                          child: cover != null
                              ? FaceAlignedImage(
                                  provider: cover.image,
                                  faceUrl: cover.faceUrl,
                                  fit: BoxFit.cover,
                                )
                              : ColoredBox(
                                  color:
                                      theme.colorScheme.surfaceContainerHighest,
                                  child: Icon(
                                    Symbols.movie_rounded,
                                    size: 32,
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                        ),
                        if (selecting)
                          Positioned(
                            right: 8,
                            top: 8,
                            child: Icon(
                              selected
                                  ? Symbols.check_circle_rounded
                                  : Symbols.radio_button_unchecked_rounded,
                              fill: selected ? 1 : 0,
                              size: 22,
                              color: Colors.white,
                            ),
                          )
                        else
                          // 有中央主操作时，右上角只留一个箭头图标：网格里一张卡可能只有
                          // 一百多逻辑像素宽，两个胶囊并排会直接叠在一起（实测过）。
                          Positioned(
                            right: 8,
                            top: 8,
                            child: _CoverChip(
                              icon: Symbols.chevron_right_rounded,
                              label: primary == null ? l10n.goToDetail : null,
                              tooltip: l10n.goToDetail,
                              onTap: () =>
                                  openVideo(context, ref, task.videoCode),
                            ),
                          ),
                        if (!selecting && primary != null)
                          Center(
                            child: _CoverChip(
                              label: primary.label,
                              onTap: primary.action,
                              prominent: true,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        cleanDisplayTitle(task.title),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    // ⋮ 把单条操作收起来，标题不至于被一排按钮挤短（与文件夹内页一致）。
                    SizedBox(
                      width: 28,
                      height: 24,
                      child: _TaskMenu(task: task),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  _statusLine(l10n),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: task.status == DownloadStatus.failed
                        ? theme.colorScheme.error
                        : task.status == DownloadStatus.queued
                        ? theme.colorScheme.outline
                        : theme.colorScheme.primary,
                  ),
                ),
                if (task.status == DownloadStatus.downloading ||
                    task.status == DownloadStatus.paused) ...[
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.xs),
                    child: LinearProgressIndicator(
                      value: task.progress <= 0 ? null : task.progress,
                      minHeight: 3,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 状态行：正在跑的带速度与已下/总量，暂停的只报已下/总量。
  String _statusLine(AppLocalizations l10n) => switch (task.status) {
    DownloadStatus.downloading => l10n.downloadProgressFull(
      formatSpeed(task.speedBytesPerSecond),
      formatBytes(task.downloadedBytes),
      task.totalBytes > 0 ? formatBytes(task.totalBytes) : '--',
    ),
    DownloadStatus.paused => l10n.paused,
    DownloadStatus.queued => l10n.queued,
    DownloadStatus.failed => task.errorMessage ?? l10n.failed,
    DownloadStatus.completed => l10n.completed,
  };
}

/// 封面上的浮层胶囊：半透明黑底 + 白字，带可选图标。
///
/// 两种尺寸：普通（「前往详情页」，右上角）与 [prominent]（「开始缓存」，封面中央）——
/// 后者是这一条当前唯一该做的动作，做得更大更亮，一眼能找到。
///
/// [label] 可以为空：窄卡上两个胶囊并排会叠字，此时右上角退化成只有箭头的圆钮，
/// 文案改由 [tooltip] 承担。
class _CoverChip extends StatelessWidget {
  const _CoverChip({
    required this.onTap,
    this.label,
    this.icon,
    this.tooltip,
    this.prominent = false,
  });

  final String? label;
  final VoidCallback onTap;
  final IconData? icon;
  final String? tooltip;
  final bool prominent;

  @override
  Widget build(BuildContext context) {
    // 和全应用其它按钮一样包一层 PressScale：封面上的胶囊也是按钮，
    // 按下时同样该缩到 .96（test/press_scale_test.dart 会把裸 InkWell 挑出来）。
    final chip = PressScale(
      child: Material(
        color: Colors.black.withValues(alpha: prominent ? .52 : .42),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: prominent ? 20 : 10,
              vertical: prominent ? 10 : 5,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (label != null)
                  Text(
                    label!,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: prominent ? 14 : 12,
                      fontWeight: prominent ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                if (icon != null) ...[
                  if (label != null) const SizedBox(width: 2),
                  Icon(icon, size: prominent ? 18 : 14, color: Colors.white),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    return tooltip == null ? chip : Tooltip(message: tooltip!, child: chip);
  }
}

/// 单条任务右侧的 ⋮ 菜单：按状态给出「暂停 / 继续 / 重试 / 删除」。
///
/// 从原来"直接铺在行尾的一排按钮"收成菜单：缓存页常常同时有好几条任务，
/// 每行都摆着播放/暂停两个圆钮时，右边会挤成一条按钮链，标题被压得只剩几个字。
class _TaskMenu extends ConsumerWidget {
  const _TaskMenu({required this.task});

  final DownloadTask task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final controller = ref.read(downloadProvider.notifier);
    return PopupMenuButton<void>(
      tooltip: l10n.moreActions,
      padding: EdgeInsets.zero,
      iconSize: 18,
      icon: const Icon(Symbols.more_vert_rounded),
      itemBuilder: (context) => [
        if (task.status == DownloadStatus.downloading ||
            task.status == DownloadStatus.queued)
          PopupMenuItem<void>(
            height: 40,
            onTap: () => controller.pauseTasks({task.id}),
            child: Row(
              children: [
                const Icon(Symbols.pause_rounded, size: 18),
                const SizedBox(width: 10),
                Text(l10n.pause),
              ],
            ),
          ),
        if (task.status == DownloadStatus.paused)
          PopupMenuItem<void>(
            height: 40,
            onTap: () => controller.resumeTasks({task.id}),
            child: Row(
              children: [
                const Icon(Symbols.play_arrow_rounded, size: 18),
                const SizedBox(width: 10),
                Text(l10n.resume),
              ],
            ),
          ),
        if (task.status == DownloadStatus.failed)
          PopupMenuItem<void>(
            height: 40,
            onTap: () => controller.retry(task.id),
            child: Row(
              children: [
                const Icon(Symbols.refresh_rounded, size: 18),
                const SizedBox(width: 10),
                Text(l10n.retry),
              ],
            ),
          ),
        PopupMenuItem<void>(
          height: 40,
          onTap: () => _confirmDelete(context, ref),
          child: Row(
            children: [
              Icon(
                Symbols.delete_rounded,
                size: 18,
                color: theme.colorScheme.error,
              ),
              const SizedBox(width: 10),
              Text(
                l10n.deleteCache,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.deleteCache),
        content: Text(l10n.deleteCacheConfirmation(task.title)),
        actions: [
          PressScale(
            child: TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(l10n.cancel),
            ),
          ),
          PressScale(
            child: FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(l10n.delete),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(downloadProvider.notifier).deleteTasks({task.id});
  }
}
