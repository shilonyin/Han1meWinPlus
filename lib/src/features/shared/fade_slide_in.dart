import 'dart:async';
import 'package:flutter/material.dart';

import '../../core/app_motion.dart';

/// 最多错开两档，内容较多的页面不用逐块等待。
class FadeSlideIn extends StatefulWidget {
  const FadeSlideIn({
    super.key,
    required this.child,
    this.order = 0,
    this.offset = 4,
  });

  final Widget child;

  /// 在同组里是第几个（从 0 起），用来把入场先后错开。
  /// 用序号而不是裸 Duration：错开量由组件内部算，减少动画时统一归零。
  final int order;

  /// 起始下移的像素，到位后归 0。
  final double offset;

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: AppMotion.standard,
    value: 0,
  );
  bool _played = false;
  Timer? _delay;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!motionEnabledOf(context)) {
      _delay?.cancel();
      _played = true;
      _c.value = 1;
      return;
    }
    if (_played) return;
    _played = true;
    final step = AppMotion.instant * widget.order.clamp(0, 2);
    if (step == Duration.zero) {
      _c.forward();
      return;
    }
    _delay = Timer(step, () => _c.forward());
  }

  @override
  void dispose() {
    _delay?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final t = AppMotion.settle.transform(_c.value);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, widget.offset * (1 - t)),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}
