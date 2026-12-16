import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_motion.dart';

/// 仅首帧安排入场。切到后台或打开减少动画时，取消等待并直接显示内容。
class StaggeredEntrance extends StatefulWidget {
  const StaggeredEntrance({
    super.key,
    required this.index,
    required this.child,
    this.roundDelay = 10,
    this.axis = Axis.vertical,
    this.distance = 6.0,
  });

  final int index;
  final Widget child;
  final int roundDelay;

  /// 位移方向。默认纵向（从下往上浮入），横向可用于从右滑入的侧栏块。
  final Axis axis;

  /// 位移距离（逻辑像素）。
  final double distance;

  @override
  State<StaggeredEntrance> createState() => _StaggeredEntranceState();
}

class _StaggeredEntranceState extends State<StaggeredEntrance>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: AppMotion.brief,
  );
  late final _animation = _controller.drive(
    CurveTween(curve: AppMotion.standardCurve),
  );
  Timer? _delay;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!motionEnabledOf(context)) {
      _delay?.cancel();
      _started = true;
      _controller.value = 1;
      return;
    }
    if (_started) return;
    _started = true;
    final delay =
        AppMotion.instant * (widget.index % widget.roundDelay).clamp(0, 2);
    if (delay == Duration.zero) {
      _controller.forward();
    } else {
      _delay = Timer(delay, () => _controller.forward());
    }
  }

  @override
  void dispose() {
    _delay?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _animation,
      child: widget.child,
      builder: (context, child) {
        final t = 1.0 - _animation.value;
        final offset = widget.axis == Axis.vertical
            ? Offset(0, widget.distance * t)
            : Offset(widget.distance * t, 0);
        return Transform.translate(
          offset: offset,
          child: Opacity(opacity: _animation.value, child: child),
        );
      },
    );
  }
}
