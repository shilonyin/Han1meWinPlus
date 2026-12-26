import 'package:flutter/material.dart';

import 'app_motion.dart';
import 'app_radius.dart';

/// 全应用统一的弹窗入口：**遮罩全透明**，浮窗出现时页面不变暗。
///
/// 各处原来直接调 `showDialog`，默认遮罩是 `Colors.black54` —— 一弹窗整页就压暗一层。
/// 这套界面是浅色渐变 + 半透明卡片，压暗之后观感很闷，也和 morrow 那种
/// "浮窗浮在原亮度的页面上"不一致。
///
/// 需要**真正聚焦**的弹窗（例如全屏看图要有黑底衬托）继续直接用 `showDialog`
/// 并自己指定 `barrierColor`，不要走这里。
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
  Offset? anchorPoint,
  TraversalEdgeBehavior? traversalEdgeBehavior,
}) => showGeneralDialog<T>(
  context: context,
  barrierColor: Colors.transparent,
  barrierDismissible: barrierDismissible,
  barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
  useRootNavigator: useRootNavigator,
  routeSettings: routeSettings,
  anchorPoint: anchorPoint,
  transitionDuration: motionDuration(context, AppMotion.emphasis),
  pageBuilder: (dialogContext, _, __) => DefaultTextStyle.merge(
    style: const TextStyle(decoration: TextDecoration.none),
    child: builder(dialogContext),
  ),
  transitionBuilder: (dialogContext, animation, _, child) {
    final isReversing = animation.status == AnimationStatus.reverse;
    final motion = CurveTween(
      curve: isReversing ? AppMotion.crispExit : AppMotion.silk,
    ).animate(animation);
    final opacity = CurveTween(
      curve: isReversing
          ? AppMotion.crispExit
          : const Interval(0.0, 0.75, curve: AppMotion.settle),
    ).animate(animation);
    // RepaintBoundary 把弹窗内容缓存成独立位图，动画帧只做合成器变换，避免 4K 下每帧重绘文字与阴影。
    return FadeTransition(
      opacity: opacity,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.014),
          end: Offset.zero,
        ).animate(motion),
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.975, end: 1).animate(motion),
          child: RepaintBoundary(child: child),
        ),
      ),
    );
  },
);

/// 居中卡片弹层：替代 `showModalBottomSheet`，内容按需定宽、四周留白。
///
/// 为什么不用底部弹层：它是一条贴底的长条，宽度铺满、高度随内容伸缩，短内容时
/// 看着像「从屏幕底下伸出来的一条」，和这套界面的浮窗风格不一致。居中卡片按内容
/// 定宽，短内容就是一张小卡片。
///
/// [maxHeightRatio] 限制卡片最高占屏高的比例 —— 内容超出时卡片内部滚动，不会在
/// 列表很长时把整屏撑满。原先底部弹层靠 `isScrollControlled` + 固定比例高度做这件事。
///
/// 内容自己带 `SafeArea` / `ListView(shrinkWrap: true)` 时不用改：外面这层只负责
/// 居中、限高、圆角、阴影与细描边。
Future<T?> showAppSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double maxHeightRatio = .7,
  double maxWidth = 520,
  bool barrierDismissible = true,
}) => showAppDialog<T>(
  context: context,
  barrierDismissible: barrierDismissible,
  builder: (dialogContext) {
    final theme = Theme.of(dialogContext);
    final size = MediaQuery.sizeOf(dialogContext);
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: maxWidth.clamp(0.0, size.width - 32),
          maxHeight: size.height * maxHeightRatio,
        ),
        child: Material(
          color: theme.colorScheme.surface,
          elevation: 16,
          shadowColor: Colors.black.withValues(
            alpha: theme.brightness == Brightness.dark ? .50 : .18,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            side: BorderSide(color: theme.colorScheme.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: builder(dialogContext),
        ),
      ),
    );
  },
);
