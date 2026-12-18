import 'package:flutter/material.dart';

import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import 'hover_zoom.dart';
import 'press_scale.dart';

/// 导航和工具栏的悬停只改变前景。选中标记由调用方绘制，键盘焦点单独描边。
class InkAction extends StatefulWidget {
  const InkAction({
    super.key,
    required this.onTap,
    required this.color,
    required this.child,
    this.hoverColor,
    this.onHover,
    this.onFocusChange,
    this.focusNode,
    this.scale = .98,
    this.lift = false,
    this.radius = AppRadius.xs,
  });

  final VoidCallback? onTap;
  final Color color;
  final Color? hoverColor;
  final ValueChanged<bool>? onHover;
  final ValueChanged<bool>? onFocusChange;
  final FocusNode? focusNode;
  final double scale;

  /// 只用于 Hero 内已有实底的操作，文字颜色由按钮底色决定。
  final bool lift;

  final double radius;
  final Widget child;

  @override
  State<InkAction> createState() => _InkActionState();
}

class _InkActionState extends State<InkAction> {
  bool _hovered = false;
  bool _focused = false;
  bool _focusFromTap = false;

  void _activate() {
    // 侧栏点选后仍要接收方向键。鼠标点选已有选中标记，键盘移入才显示焦点框。
    final node = widget.focusNode;
    if (node != null && !node.hasFocus) {
      _focusFromTap = true;
      node.requestFocus();
    }
    widget.onTap?.call();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final accent = Theme.of(context).colorScheme.primary;
    final ink = enabled && _hovered
        ? widget.hoverColor ?? accent
        : widget.color;
    return PressScale(
      enabled: enabled,
      scale: widget.scale,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: enabled ? _activate : null,
          focusNode: widget.focusNode,
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          onHover: (value) {
            setState(() => _hovered = value);
            widget.onHover?.call(value);
          },
          onFocusChange: (value) {
            setState(() => _focused = value && !_focusFromTap);
            _focusFromTap = false;
            widget.onFocusChange?.call(value);
          },
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.radius),
              border: enabled && _focused
                  ? Border.all(color: widget.hoverColor ?? accent, width: 1.5)
                  : null,
            ),
            child: TweenAnimationBuilder<Color?>(
              tween: ColorTween(end: ink),
              duration: motionDuration(context, AppMotion.quick),
              curve: AppMotion.settle,
              builder: (context, color, child) => IconTheme.merge(
                data: IconThemeData(color: color),
                child: DefaultTextStyle.merge(
                  style: TextStyle(color: color),
                  child: child!,
                ),
              ),
              child: widget.lift
                  ? AnimatedSlide(
                      offset: enabled && _hovered && motionEnabledOf(context)
                          ? const Offset(0, -.04)
                          : Offset.zero,
                      curve: AppMotion.settle,
                      duration: motionDuration(context, AppMotion.quick),
                      child: widget.child,
                    )
                  : widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

/// TabBar 继续处理键盘、手势和滑动指示器，颜色过渡只作用在标签内容上。
class InkTab extends Tab {
  const InkTab({super.key, super.text, super.child, super.height});

  @override
  Widget build(BuildContext context) {
    final label = super.build(context);
    final base = DefaultTextStyle.of(context).style.color;
    final accent = Theme.of(context).colorScheme.primary;
    return CardHover(
      builder: (context, hovered) => TweenAnimationBuilder<double>(
        tween: Tween(end: hovered ? 1.0 : 0.0),
        duration: motionDuration(context, AppMotion.quick),
        curve: AppMotion.settle,
        child: label,
        builder: (context, progress, child) => DefaultTextStyle.merge(
          style: TextStyle(color: Color.lerp(base, accent, progress)),
          child: child!,
        ),
      ),
    );
  }
}
