import 'package:flutter/material.dart';

import 'app_radius.dart';
import 'app_shadow.dart';

/// 卡片/面板的**质感装饰**生成器。
///
/// ## 为什么需要它
///
/// 项目里的卡片装饰高度分散 —— `GlassPanel`、Material `Card`、`_cardDecoration`，
/// 与各类 `Cache*Card` 各写一份 `color + borderRadius + border`。给卡片加质感，
/// （顶光、渐变描边）如果逐处改，就是几十处重复、而且必然漂移。
///
/// 这里把它们收成一处：调用方传底色与圆角，拿回一个带质感的 [BoxDecoration]。
///
/// ## 两层质感
///
/// - **顶光**：上缘一道极淡的亮，往下 60% 内淡出。纯平的面在暗背景上缺少
///   受光方向，读起来像一张纸。这是一次 linear gradient fill —— Skia 下没有，
///   离屏层（`docs/performance.md` 第 5 条列的那些才有）。
/// - **受光描边**：左上亮 → 中段透明 → 右下淡。1px，画在像素中心。
///   单色 `Border` 表达不了「光从哪来」，所以描边由 [AppSurfaceDecoration]，
///   单独画一层（`CustomPaint`），这里只管填充。
///
/// ## 为什么描边不放在 decoration 里
///
/// `BoxDecoration.border` 只接 `BorderSide`（单色）。渐变描边要 `CustomPaint`。
/// [surfaceDecoration] 给填充与常规描边，[edgeHighlight] 给受光层，
/// 两者配合使用：
///
/// ```dart
/// CustomPaint(
///   painter: AppSurface.edgeHighlight(radius, brightness),
///   child: DecoratedBox(decoration: AppSurface.surfaceDecoration(...), child: child),
/// )
/// ```
abstract final class AppSurface {
  /// 卡片填充装饰：底色 + 顶光渐变 + 常规描边 + 投影。
  ///
  /// [stroke] 为 null 时不描边（很多卡片靠投影分层，不画边）。
  static BoxDecoration surfaceDecoration({
    required Color color,
    required double radius,
    required Brightness brightness,
    Color? stroke,
    List<BoxShadow>? shadow,
  }) {
    // 深色底上顶光要更克制（底色本来就黑，再高就发灰）；
    // 浅色底上卡片已经接近白，叠 50% 才多 6 级亮度 —— 真正的观感来自
    // 「上缘比下缘亮」这个梯度，而不是绝对亮度。
    final topLight = brightness == Brightness.dark ? .10 : .60;
    return BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(radius),
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.white.withValues(alpha: topLight),
          Colors.white.withValues(alpha: 0),
        ],
        stops: const [0, .6],
      ),
      border: stroke == null ? null : Border.all(color: stroke),
      boxShadow: shadow ?? AppShadow.flat(brightness),
    );
  }

  /// 受光描边的画笔（左上亮 → 中段透明 → 右下淡）。
  ///
  /// 1px 画在像素中心（`deflate(.5)`），否则外侧一半会被裁掉。
  /// 深色底上描边要更亮才看得见；浅色底上太亮会糊成白边。
  static CustomPainter edgeHighlight(double radius, Brightness brightness) =>
      _EdgeHighlightPainter(radius, brightness);
}

class _EdgeHighlightPainter extends CustomPainter {
  const _EdgeHighlightPainter(this.radius, this.brightness);

  final double radius;
  final Brightness brightness;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius)).deflate(.5);
    final peak = brightness == Brightness.dark ? .30 : .90;
    final tail = brightness == Brightness.dark ? .08 : .35;
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: peak),
            Colors.white.withValues(alpha: 0),
            Colors.white.withValues(alpha: tail),
          ],
          stops: const [0, .55, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_EdgeHighlightPainter oldDelegate) =>
      oldDelegate.radius != radius || oldDelegate.brightness != brightness;
}

/// 带质感的卡片容器：填充 + 顶光 + 受光描边一起给。
///
/// 传 [stroke] 时描边用它的颜色、受光层不叠（免得和选中态主色边框冲突）。
class AppSurfaceCard extends StatelessWidget {
  const AppSurfaceCard({
    super.key,
    required this.child,
    this.radius = AppRadius.lg,
    this.color,
    this.stroke,
    this.shadow,
    this.margin,
    this.padding,
  });

  final Widget child;
  final double radius;

  /// 底色；省略时用 `colorScheme.surface`。
  final Color? color;

  /// 常规描边（单色）。给了它就不再叠受光描边。
  final Color? stroke;

  final List<BoxShadow>? shadow;
  final EdgeInsetsGeometry? margin;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final surface = color ?? Theme.of(context).colorScheme.surface;
    final decoration = AppSurface.surfaceDecoration(
      color: surface,
      radius: radius,
      brightness: brightness,
      stroke: stroke,
      shadow: shadow,
    );
    return Container(
      margin: margin,
      padding: padding,
      decoration: decoration,
      child: stroke == null
          ? CustomPaint(
              painter: AppSurface.edgeHighlight(radius, brightness),
              child: child,
            )
          : child,
    );
  }
}
