import 'package:flutter/material.dart';

import '../core/app_motion.dart';
import '../core/app_radius.dart';

// 前景层只包住内容，留白仍交给 Material 处理命中和键盘激活。
const desktopTextButtonStyle = ButtonStyle(
  overlayColor: WidgetStatePropertyAll(Colors.transparent),
  shape: WidgetStatePropertyAll(
    RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(AppRadius.xs)),
    ),
  ),
  foregroundBuilder: _link,
  backgroundBuilder: _focusFrame,
);

const desktopIconButtonStyle = ButtonStyle(
  overlayColor: WidgetStatePropertyAll(Colors.transparent),
  foregroundBuilder: _icon,
  backgroundBuilder: _focusFrame,
);

Widget _focusFrame(
  BuildContext context,
  Set<WidgetState> states,
  Widget? child,
) {
  final focused =
      states.contains(WidgetState.focused) &&
      !states.contains(WidgetState.disabled);
  return DecoratedBox(
    position: DecorationPosition.foreground,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(AppRadius.xs),
      border: focused
          ? Border.all(color: Theme.of(context).colorScheme.primary, width: 1.5)
          : null,
    ),
    child: child,
  );
}

bool _hovered(Set<WidgetState> states) =>
    states.contains(WidgetState.hovered) &&
    !states.contains(WidgetState.disabled);

Widget _icon(BuildContext context, Set<WidgetState> states, Widget? child) {
  final hover = _hovered(states) && !states.contains(WidgetState.pressed);
  return AnimatedScale(
    scale: hover ? 1.1 : 1,
    duration: motionDuration(context, AppMotion.quick),
    curve: AppMotion.settle,
    child: child,
  );
}

Widget _link(BuildContext context, Set<WidgetState> states, Widget? child) {
  final hover = _hovered(states);
  return TweenAnimationBuilder<double>(
    tween: Tween(end: hover ? 1.0 : 0.0),
    duration: motionDuration(context, AppMotion.quick),
    curve: AppMotion.settle,
    child: child,
    builder: (context, progress, label) {
      // 在按钮内部读取实际前景色，保留删除操作的警示色和深色浮层的浅色文字。
      final color =
          DefaultTextStyle.of(context).style.color ??
          Theme.of(context).colorScheme.primary;
      return CustomPaint(
        foregroundPainter: progress > 0 ? _LinkLine(color, progress) : null,
        child: label,
      );
    },
  );
}

class _LinkLine extends CustomPainter {
  const _LinkLine(this.color, this.progress);

  final Color color;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height + 1);
    final half = Offset(size.width.clamp(0.0, 96.0) * progress / 2, 0);
    canvas.drawLine(
      center - half,
      center + half,
      Paint()
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round
        ..color = color.withValues(alpha: color.a * .85 * progress),
    );
  }

  @override
  bool shouldRepaint(_LinkLine oldDelegate) =>
      color != oldDelegate.color || progress != oldDelegate.progress;
}
