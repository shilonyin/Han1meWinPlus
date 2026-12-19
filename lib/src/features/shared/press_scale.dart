import 'package:flutter/gestures.dart' show kPrimaryButton;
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
/// 系统开了「减少动画」时直接切到按下或松开的状态。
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
  /// 直接包裹 Material 按钮时自动识别禁用态，组合控件需显式传入。
  final bool enabled;

  /// 传了才启用 hover 提亮 / 按下压暗；圆角同时决定颜色层的裁切形状。
  final BorderRadius? feedbackRadius;

  /// 是否为按下缩放切出独立的 `RepaintBoundary`。
  /// 默认开启以保留原有行为；网格 / 列表卡片可以关掉，
  /// 因为外层 `GridView` 的 item 本身就是独立绘制边界，
  /// 内层再切一层不增加缓存收益，只多一个合成节点、多一次裁剪状态切换。
  final bool isolateRepaint;

  // 异步操作常在按下后禁用按钮。同步读取直接子按钮的状态，避免禁用后仍能按动。
  bool get _interactive => enabled && switch (child) {
    ButtonStyleButton button => button.enabled,
    IconButton button => button.onPressed != null,
    _ => true,
  };

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale>
    with SingleTickerProviderStateMixin {
  /// 惰性初始化：滚动列表里的卡片绝大多数不会被按下，未按压时不分配控制器与 Ticker。
  AnimationController? _press;
  /// 从第一帧就存在的监听值，保证第一次按下时不替换命中测试树。
  ///
  /// 如果按下时才把 `Transform` 换成 `AnimatedBuilder`，Flutter 会重建鼠标命中路径，
  /// 当前手势可能在按钮回调触发前被取消，表现为第一次点击像只完成了激活，第二次才生效。
  final _pressValue = ValueNotifier<double>(0);
  int? _pointer;
  bool _hovered = false;
  bool _overlayEngaged = false;
  bool _animationsOff = false;

  AnimationController _ensureController() {
    final existing = _press;
    if (existing != null) return existing;
    final controller = AnimationController.unbounded(vsync: this);
    controller.addListener(() => _pressValue.value = controller.value);
    _press = controller;
    return controller;
  }

  @override
  void dispose() {
    _press?.dispose();
    _pressValue.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(PressScale oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget._interactive && oldWidget._interactive) {
      _pointer = null;
      _hovered = false;
      _press?.value = 0;
      _pressValue.value = 0;
    }
  }

  void _down(PointerDownEvent event) {
    if (!mounted || _pointer != null || event.buttons != kPrimaryButton) return;
    _pointer = event.pointer;
    if (widget.feedbackRadius != null) _overlayEngaged = true;
    _animatePress(1);
  }

  void _release(PointerEvent event) {
    if (!mounted || _pointer != event.pointer) return;
    _pointer = null;
    _animatePress(0);
  }

  void _animatePress(double target) {
    final needRebuild =
        widget.feedbackRadius != null || (_press == null && widget.scale != 1);
    if (widget.scale != 1) {
      final controller = _ensureController();
      if (_animationsOff) {
        controller.value = target;
        _pressValue.value = target;
      } else {
        springTo(controller, target, AppSpring.press);
      }
    }
    if (needRebuild) setState(() {});
  }

  void _setHovered(bool value) {
    if (_hovered == value) return;
    if (!mounted) return;
    setState(() {
      _hovered = value;
      if (value) _overlayEngaged = true;
    });
  }

  /// hover 用白玻璃提亮、按下用暗幕压暗：亮底和暗底卡片上方向都一致。
  /// 且两者互斥，不会出现「按下去反而更亮」。
  Color get _overlay {
    if (_pointer != null) return Colors.black.withValues(alpha: .14);
    if (_hovered) return Colors.white.withValues(alpha: .10);
    return Colors.transparent;
  }

  @override
  Widget build(BuildContext context) {
    final interactive = widget._interactive;
    final radius = widget.feedbackRadius;
    // 「减少动画」打开时不让控制器跑：缩放直接按终态取值。
    final animationsOff = !motionEnabledOf(context);
    if (animationsOff != _animationsOff) {
      _animationsOff = animationsOff;
      if (animationsOff) {
        _press?.value = _pointer == null ? 0 : 1;
        _pressValue.value = _pointer == null ? 0 : 1;
      }
    }
    // 两条约束同时成立才算对：
    //   ① 缩放只缩**绘制**、不缩命中区（`transformHitTests: false`）；
    //   ② `Listener` / `MouseRegion` 的命中区严格等于**子组件自己的矩形**。
    //
    // 第 ② 条是修掉「点按钮、别处文字跟着缩」的关键：把命中监听放在
    // `Transform` **里面**，缩放包在外面只管画。
    final body = _maybeBoundary(
      MouseRegion(
        onEnter: interactive && radius != null ? (_) => _setHovered(true) : null,
        onExit: interactive && radius != null ? (_) => _setHovered(false) : null,
        child: Listener(
          onPointerDown: interactive ? _down : null,
          onPointerUp: interactive ? _release : null,
          onPointerCancel: interactive ? _release : null,
          child: radius == null
              ? widget.child
              : ClipRRect(
                  borderRadius: radius,
                  child: Stack(
                    fit: StackFit.passthrough,
                    children: [
                      widget.child,
                      // 颜色层只画不接事件，避免抢掉卡片自身的点击与内嵌收藏按钮。
                      // 未曾 hover/按压过时直接用常量透明层，省掉滚动期每张卡的 TweenAnimationBuilder 控制器。
                      Positioned.fill(
                        child: IgnorePointer(
                          child: _overlayEngaged
                              ? TweenAnimationBuilder<Color?>(
                                  tween: ColorTween(end: _overlay),
                                  duration: motionDuration(context, AppMotion.quick),
                                  curve: AppMotion.settle,
                                  builder: (context, color, _) =>
                                      ColoredBox(color: color ?? Colors.transparent),
                                )
                              : const ColoredBox(color: Colors.transparent),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
    // 这个监听层从第一帧就存在。按下时只改变数值，不替换渲染树，
    // 否则鼠标第一次按下会因为命中路径重建而取消按钮自己的 tap。
    return ValueListenableBuilder<double>(
      valueListenable: _pressValue,
      builder: (context, value, child) => Transform.scale(
        scale: 1 + (widget.scale - 1) * value.clamp(0.0, 1.0),
        transformHitTests: false,
        child: child,
      ),
      // `RepaintBoundary` 必须有：`Transform` 会把它包住的绘制结果整体重放，
      // 而 `PressScale` 大多嵌在 `ListView` 里。没有独立图层时，缩放期间的
      // 旧帧不会被裁掉，滚动列表会留下一份缩小版的**重影**。
      child: body,
    );
  }

  /// 卡片密集时省掉一层合成节点：外层网格的 item 已经是独立边界。
  /// 需要严格隔离旧帧的地方（大图、轮播、转场）在调用点传 `true`。
  Widget _maybeBoundary(Widget child) =>
      widget.isolateRepaint ? RepaintBoundary(child: child) : child;
}
