import 'package:flutter/material.dart';

import '../../core/app_motion.dart';
import '../../core/spring_motion.dart';

/// 统一的按压反馈：按下缩到 [scale]，松开按弹簧回弹。
///
/// 可选叠加 hover 提亮 / 按下压暗的颜色态。
///
/// 为什么用 [Listener] 而不是 [GestureDetector]：Listener 只「听」指针、不进手势。
/// 竞技场，包在任何按钮外面都不会把按钮自己的点击吃掉。
/// GestureDetector 会争抢，包住按钮后按钮就不响应了。
///
/// 颜色反馈为什么要可选：[feedbackRadius] 为空时保持纯缩放。
/// 文本按钮、圆形头像等无法统一裁圆角，传了圆角才启用裁剪后的颜色层。
/// 这样「同一套反馈」只需一处定义，不会在调用点各写一份 hover / press。
///
/// 为什么缩放用弹簧而不是固定时长：快速连点时固定时长会**从当前值硬切到新轨迹**，
/// 看着像抖了一下。弹簧从当前的位移和速度继续，按下中途松手也自然衔接。
/// 回弹用 [AppSpring.press]（刚度 2350、阻尼比 0.95）—— 几乎不过冲，按压要「脆」。
///
/// 系统开了「减少动画」时不建控制器，缩放与着色都直接跳变。
class PressScale extends StatefulWidget {
  const PressScale({
    super.key,
    required this.child,
    this.scale = .96,
    this.enabled = true,
    this.feedbackRadius,
    this.isolateRepaint = true,
  });

  final Widget child;

  /// 按下时的缩放比例。
  final double scale;

  /// 关掉后完全不响应按下与悬停。
  ///
  /// 禁用的按钮必须传 `false`：不然按下去照样缩一下。
  /// 等于给了一个「点了有反应」的假信号，用起来就是「悬停不动、点了却会动」。
  /// 比完全没反馈更让人以为它其实是能点的。
  final bool enabled;

  /// 传了才启用 hover 提亮 / 按下压暗；圆角同时决定颜色层的裁切形状。
  final BorderRadius? feedbackRadius;

  /// 是否为按下缩放切出独立的 `RepaintBoundary`。
  /// 默认开启以保留原有行为；网格 / 列表卡片可以关掉，
  /// 因为外层 `GridView` 的 item 本身就是独立绘制边界，
  /// 内层再切一层不增加缓存收益，只多一个合成节点、多一次裁剪状态切换。
  final bool isolateRepaint;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale>
    with SingleTickerProviderStateMixin {
  late final AnimationController _press = AnimationController.unbounded(vsync: this);
  bool _pressed = false;
  bool _hovered = false;
  bool _animationsOff = false;

  @override
  void dispose() {
    _press.dispose();
    super.dispose();
  }

  void _setPressed(bool value) {
    if (_pressed == value) return;
    _pressed = value;
    // 指针事件可能晚于 dispose 到达（鼠标按下、卡片同时被滚出列表销毁）：
    // 这时 setState 会抛「Null check operator used on a null value」，
    // animateWith 也会碰到已释放的 controller。两者都要先看 mounted。
    if (!mounted) return;
    // 颜色层（_overlay）依赖这个字段，必须 setState 让 TweenAnimationBuilder
    // 拿到新目标；缩放本身由 springTo 驱动，不需要重建。
    setState(() {});
    if (_animationsOff) return;
    // 弹簧从当前的位移和速度继续 —— 中途改目标不会跳变。
    springTo(_press, value ? 1 : 0, AppSpring.press);
  }

  void _setHovered(bool value) {
    if (_hovered == value) return;
    if (!mounted) return;
    setState(() => _hovered = value);
  }

  /// hover 用白玻璃提亮、按下用暗幕压暗：亮底和暗底卡片上方向都一致。
  /// 且两者互斥，不会出现「按下去反而更亮」。
  Color get _overlay {
    if (_pressed) return Colors.black.withValues(alpha: .14);
    if (_hovered) return Colors.white.withValues(alpha: .10);
    return Colors.transparent;
  }

  @override
  Widget build(BuildContext context) {
    final interactive = widget.enabled;
    final radius = widget.feedbackRadius;
    // 「减少动画」打开时不让控制器跑：缩放直接按终态取值。
    final animationsOff = !motionEnabledOf(context);
    if (animationsOff != _animationsOff) {
      _animationsOff = animationsOff;
      if (animationsOff) {
        _press.stop();
        _press.value = _pressed ? 1 : 0;
      }
    }
    // 两条约束同时成立才算对：
    //   ① 缩放只缩**绘制**、不缩命中区（`transformHitTests: false`）；
    //   ② `Listener` / `MouseRegion` 的命中区严格等于**子组件自己的矩形**。
    //
    // 第 ② 条是修掉「点按钮、别处文字跟着缩」的关键：把命中监听放在
    // `Transform` **里面**，缩放包在外面只管画。
    return AnimatedBuilder(
      animation: _press,
      builder: (context, child) => Transform.scale(
        scale: 1 + (widget.scale - 1) * _press.value.clamp(0.0, 1.0),
        transformHitTests: false,
        child: child,
      ),
      // `RepaintBoundary` 必须有：`Transform` 会把它包住的绘制结果整体重放，
      // 而 `PressScale` 大多嵌在 `ListView` 里。没有独立图层时，缩放期间的
      // 旧帧不会被裁掉，滚动列表会留下一份缩小版的**重影**。
      child: _maybeBoundary(
        MouseRegion(
          onEnter: interactive && radius != null ? (_) => _setHovered(true) : null,
          onExit: interactive && radius != null ? (_) => _setHovered(false) : null,
          child: Listener(
            onPointerDown: interactive ? (_) => _setPressed(true) : null,
            onPointerUp: interactive ? (_) => _setPressed(false) : null,
            onPointerCancel: interactive ? (_) => _setPressed(false) : null,
            child: radius == null
                ? widget.child
                : ClipRRect(
                    borderRadius: radius,
                    child: Stack(
                      fit: StackFit.passthrough,
                      children: [
                        widget.child,
                        // 颜色层只画不接事件，避免抢掉卡片自身的点击与内嵌收藏按钮。
                        Positioned.fill(
                          child: IgnorePointer(
                            child: TweenAnimationBuilder<Color?>(
                              tween: ColorTween(end: _overlay),
                              duration: motionDuration(context, AppMotion.instant),
                              curve: AppMotion.standardCurve,
                              builder: (context, color, _) =>
                                  ColoredBox(color: color ?? Colors.transparent),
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

  /// 卡片密集时省掉一层合成节点：外层网格的 item 已经是独立边界。
  /// 需要严格隔离旧帧的地方（大图、轮播、转场）在调用点传 `true`。
  Widget _maybeBoundary(Widget child) =>
      widget.isolateRepaint ? RepaintBoundary(child: child) : child;
}
