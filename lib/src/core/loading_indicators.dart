import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'app_motion.dart';
import 'app_radius.dart';
import 'app_design_tokens.dart';

/// 加载指示器：三种形态，全应用统一从这里取。
///
/// ## 为什么自己写
///
/// 原来用的是 `m3e_core` 的三个组件（容器式、裸指示器、线性进度）。
/// 那个包依赖 `material_ui`，而 `material_ui` 只为给 m3e 喂主题就被拉了进来。
/// 现在控件层统一到 `shadcn_ui`，m3e 的这三个组件 shadcn 都没有对应物，
/// 所以在这里按同样的形态重写一份。
///
/// 三个类名与参数沿用 m3e 的写法，调用点（39 处）不用改。
///
/// ## 画的是什么
///
/// 一个随时间在几种形状之间变形的指示器（Android 15 加载指示器的形态）。
/// 整体匀速旋转，每隔一段在两个形状之间做一次变形过渡。
/// 形状用正多边形加圆角近似，不追求与 m3e 逐像素一致 —— 它只是「正在加载」的信号。
///
/// 系统「减少动画」打开时变形与旋转都停住，直接画终态的第一个形状（见 [_LoadingShape]）。

/// 容器式加载指示器：指示器装在一个圆角容器里。
///
/// 默认容器是 `primaryContainer`、指示器是 `onPrimaryContainer`。
class M3EContainedLoadingIndicator extends StatelessWidget {
  const M3EContainedLoadingIndicator({
    super.key,
    this.containerColor,
    this.indicatorColor,
    this.padding,
    this.width,
    this.height,
  });

  final Color? containerColor;
  final Color? indicatorColor;
  final EdgeInsetsGeometry? padding;
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: width,
      height: height,
      padding: padding ?? const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: containerColor ?? scheme.primaryContainer,
        // 容器是圆的：圆角取药丸档。
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: M3ELoadingIndicator(color: indicatorColor ?? scheme.onPrimaryContainer),
    );
  }
}

/// 裸加载指示器：没有容器，直接画形状。
class M3ELoadingIndicator extends StatefulWidget {
  const M3ELoadingIndicator({
    super.key,
    this.color,
    this.size = 48,
    this.value,
  });

  /// 指示器颜色。留空用主题的 `primary`。
  final Color? color;

  /// 整体边长。
  final double size;

  /// 0~1 的确定进度；留空表示不确定（一直转）。
  final double? value;

  @override
  State<M3ELoadingIndicator> createState() => _M3ELoadingIndicatorState();
}

class _M3ELoadingIndicatorState extends State<M3ELoadingIndicator>
    with TickerProviderStateMixin {
  /// 形状序列的边数：五边形 → 七边形 → 四边形 → 六边形，循环变形。
  static const List<int> _sides = [5, 7, 4, 6];

  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: AppMotion.showcase,
  );
  late final AnimationController _morph = AnimationController(
    vsync: this,
    duration: AppMotion.page,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 减少动画：停住，画终态的第一个形状。
    if (!motionEnabledOf(context)) {
      _spin.stop();
      _morph.stop();
      return;
    }
    if (widget.value == null) {
      if (!_spin.isAnimating) _spin.repeat();
      if (!_morph.isAnimating) _morph.repeat();
    }
  }

  @override
  void didUpdateWidget(M3ELoadingIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value && widget.value != null) {
      _spin.stop();
      _morph.stop();
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    _morph.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? AppDesignTokens.accentOf(context);
    return RepaintBoundary(
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: AnimatedBuilder(
          animation: Listenable.merge([_spin, _morph]),
          builder: (context, _) {
            final progress = widget.value;
            final t = progress ?? _morph.value;
            final total = _sides.length;
            // 位置落在第几段：整段数是当前形状，小数部分是这一段的变形进度。
            final scaled = t * total;
            final from = progress == null ? scaled.floor() % total : scaled.floor().clamp(0, total - 1);
            final to = (from + 1) % total;
            final fraction = progress == null ? scaled - scaled.floor() : (scaled - scaled.floor()).clamp(0.0, 1.0);
            return Transform.rotate(
              angle: _spin.value * 2 * math.pi,
              child: CustomPaint(
                painter: _LoadingShapePainter(
                  fromSides: _sides[from],
                  toSides: _sides[to],
                  t: AppMotion.standardCurve.transform(fraction),
                  color: color,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 线性进度条：确定进度与不确定进度两种。
class M3ELinearProgressIndicator extends StatelessWidget {
  const M3ELinearProgressIndicator({
    super.key,
    this.value,
    this.color,
    this.backgroundColor,
    this.minHeight = 4,
  });

  /// 0~1 的进度；留空表示不确定。
  final double? value;
  final Color? color;
  final Color? backgroundColor;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LinearProgressIndicator(
      value: value,
      color: color ?? scheme.primary,
      backgroundColor: backgroundColor,
      minHeight: minHeight,
    );
  }
}

/// 画一个「正在从 [fromSides] 边形变形到 [toSides] 边形」的圆角多边形。
///
/// 变形用顶点插值：两个多边形各自按同样的角度均匀取点，逐点按 [t] 过渡。
/// 边数不同的两个多边形点的位置不一样，插值时形状会经过一个不规则的中间态。
/// 指示器要的正是这种「形状在变」的感觉。
class _LoadingShapePainter extends CustomPainter {
  const _LoadingShapePainter({
    required this.fromSides,
    required this.toSides,
    required this.t,
    required this.color,
  });

  final int fromSides;
  final int toSides;
  final double t;
  final Color color;

  /// 取多边形上第 [i] 个点（[count] 等分），从正上方开始顺时针。
  static Offset _point(int count, int i, double radius) {
    final angle = -math.pi / 2 + 2 * math.pi * i / count;
    return Offset(radius * math.cos(angle), radius * math.sin(angle));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final radius = size.shortestSide / 2;
    final center = Offset(size.width / 2, size.height / 2);
    // 两个多边形各取同样多的点（取较大边数的那一侧），逐点插值。
    final count = fromSides > toSides ? fromSides : toSides;
    final path = Path();
    for (var i = 0; i < count; i++) {
      final a = _point(fromSides, i, radius * .78);
      final b = _point(toSides, i, radius * .78);
      final p = Offset.lerp(a, b, t)!;
      if (i == 0) {
        path.moveTo(center.dx + p.dx, center.dy + p.dy);
      } else {
        path.lineTo(center.dx + p.dx, center.dy + p.dy);
      }
    }
    path.close();
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.fill
        // 圆角：让多边形的棱角变钝，接近 m3e 那种软形状。
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = radius * .3,
    );
  }

  @override
  bool shouldRepaint(_LoadingShapePainter oldDelegate) =>
      oldDelegate.fromSides != fromSides ||
      oldDelegate.toSides != toSides ||
      oldDelegate.t != t ||
      oldDelegate.color != color;
}
