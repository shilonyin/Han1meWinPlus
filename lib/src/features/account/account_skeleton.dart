import 'package:flutter/material.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_motion.dart';

/// 资料还没回来时的占位条：一条低对比的灰色圆角条，缓慢地明暗交替。
///
/// 用在名字、胶囊这些位置上，代替写死的「已登录」：账号确实登录了，只是资料还没拿到。
/// 系统「减少动画」时它是一根静止的灰条。
class AccountSkeleton extends StatefulWidget {
  const AccountSkeleton({super.key, this.width, this.height = 14, this.radius});

  /// 条的宽度；为空时占满父级给的宽度。
  final double? width;

  final double height;

  /// 圆角；为空时按高度取半圆，和一行胶囊一个形状。
  final double? radius;

  @override
  State<AccountSkeleton> createState() => _AccountSkeletonState();
}

class _AccountSkeletonState extends State<AccountSkeleton> with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  Animation<double>? _opacity;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final duration = motionDuration(context, AppMotion.showcase);
    if (duration == Duration.zero) {
      _controller?.dispose();
      _controller = null;
      _opacity = null;
      return;
    }
    if (_controller?.duration == duration) return;
    _controller?.dispose();
    final controller = AnimationController(vsync: this, duration: duration);
    _controller = controller;
    _opacity = Tween<double>(begin: .45, end: 1).animate(CurvedAnimation(parent: controller, curve: AppMotion.standardCurve));
    controller.repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final height = widget.height;
    final bar = Container(
      width: widget.width,
      height: height,
      decoration: BoxDecoration(
        color: AppDesignTokens.inkMutedOf(context),
        borderRadius: BorderRadius.circular(widget.radius ?? height / 2),
      ),
    );
    final opacity = _opacity;
    if (opacity == null) return Opacity(opacity: 1, child: bar);
    return FadeTransition(opacity: opacity, child: bar);
  }
}
