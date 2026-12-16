import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import 'hero_theme.dart';

/// 页头也是配色预览。日夜和天际线跟随当前主题，不依赖缓存中的封面或网络。
class CoastLandscape extends StatelessWidget {
  const CoastLandscape({super.key, this.harbor = false, this.quiet = false});

  /// 二级页只留远景，让标题和控件在不同分类之间保持位置。
  final bool quiet;

  final bool harbor;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      painter: _CoastPainter(
        harbor: harbor,
        quiet: quiet,
        dark: heroIsDark(context),
        accent: AppDesignTokens.accentOf(context),
        background: AppDesignTokens.pageBackgroundOf(context),
      ),
    ),
  );
}

class _CoastPainter extends CustomPainter {
  const _CoastPainter({
    required this.dark,
    required this.harbor,
    required this.quiet,
    required this.accent,
    required this.background,
  });

  final bool dark;
  final bool quiet;
  final bool harbor;
  final Color accent;
  final Color background;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final w = size.width;
    final h = size.height;
    // 展宽时控制图案的跨度，文字区保持页面原色。
    final span = math.min(w, h * 9);
    final sun = Offset(w - span * (harbor ? .28 : .34), h * .43);
    final horizon = h * .64;
    final sky = dark ? const Color(0xff26334a) : const Color(0xffa9d1e6);
    final haze = Color.lerp(
      dark ? const Color(0xff747f9b) : const Color(0xffe2ebf5),
      accent,
      dark ? .20 : .10,
    )!;
    final dusk = Color.lerp(const Color(0xffffd7ad), accent, dark ? .34 : .12)!;
    final silhouette = dark ? const Color(0xff191934) : const Color(0xff505989);
    final light = dark ? const Color(0xfffff1ce) : Colors.white;
    final random = math.Random(23);
    final brush = Paint();
    void fill(Gradient gradient) {
      canvas.drawRect(rect, Paint()..shader = gradient.createShader(rect));
    }

    canvas.save();
    canvas.clipRect(rect);
    fill(
      LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [sky, haze, dusk, haze, sky],
        stops: const [0, .44, .64, .84, 1],
      ),
    );
    fill(
      RadialGradient(
        center: Alignment(2 * sun.dx / w - 1, -.14),
        radius: .88,
        colors: [
          light.withValues(alpha: .95),
          dusk.withValues(alpha: .54),
          dusk.withValues(alpha: 0),
        ],
        stops: const [0, .36, 1],
      ),
    );
    if (!quiet) canvas.drawCircle(sun, h * .114, brush..color = light);
    if (dark && !quiet) {
      final stars = math.Random(42);
      for (var i = 0; i < 40; i++) {
        final point = Offset(
          stars.nextDouble() * w,
          stars.nextDouble() * h * .43,
        );
        canvas.drawCircle(
          point,
          .3 + stars.nextDouble() * .65,
          brush
            ..color = Colors.white.withValues(alpha: stars.nextDouble() * .85),
        );
      }
    }

    // 云带用细碎的平行笔触，远近山脊的起伏按高度取样，宽屏不会拉扁太阳。
    for (var i = 0; i < 10; i++) {
      final x = w - random.nextDouble() * span;
      final y = (.12 + random.nextDouble() * .42) * h;
      for (var j = 0; j < 6; j++) {
        final center = Offset(
          x + random.nextDouble() * h * .55,
          y + random.nextDouble() * h * .04,
        );
        canvas.drawOval(
          Rect.fromCenter(
            center: center,
            width: h * (.15 + random.nextDouble() * .9),
            height: .6 + random.nextDouble() * 2,
          ),
          brush..color = light.withValues(alpha: dark ? .12 : .29),
        );
      }
    }

    for (var layer = 0; layer < 3; layer++) {
      final path = Path()..moveTo(0, horizon);
      for (var x = 0.0; x <= w + 3; x += 3) {
        final t = (x - sun.dx) / h;
        final ridge =
            .12 +
            .06 * math.sin(4 * t + layer * 2) +
            .025 * math.sin(12 * t - layer) +
            .018 * random.nextDouble();
        final height =
            (ridge + .04 - layer * .04) * (t.abs() * .85).clamp(.08, 1);
        path.lineTo(x, horizon - height * h + layer * h * .016);
      }
      path.lineTo(w, horizon + layer * h * .022);
      path.lineTo(0, horizon + layer * h * .022);
      canvas.drawPath(
        path,
        brush..color = Color.lerp(haze, silhouette, .18 + layer * .26)!,
      );
    }
    if (!quiet) {
      for (var i = 0; i < 40; i++) {
        final depth = random.nextDouble();
        final p = Offset(
          sun.dx + (random.nextDouble() - .5) * h * (.12 + depth * .46),
          horizon + depth * h * .33,
        );
        canvas.drawLine(
          p,
          p + Offset(2 + random.nextDouble() * .14 * h, 0),
          brush
            ..color = light.withValues(alpha: .8 - depth * .6)
            ..strokeWidth = 1,
        );
      }

      // 海边列车只在右侧取景，车窗、架空线和电杆使用同一个比例。
      canvas.save();
      canvas.translate(w, horizon + .07 * h);
      canvas.scale(math.min(h / 150, w / 860));
      if (harbor) {
        _paintHarbor(canvas, silhouette, haze, light);
      } else {
        // 栈桥向左在水面消失，避免在反光中截断。
        final deck = Path()
          ..moveTo(-302, 4)
          ..lineTo(-232, 0)
          ..lineTo(0, 0)
          ..lineTo(0, 5)
          ..close();
        canvas.drawPath(deck, brush..color = silhouette);

        for (var x = -260.0; x <= 0; x += 48) {
          canvas.drawRect(Rect.fromLTWH(x, 5, 6, 60), brush);
        }
        final car = Color.lerp(silhouette, haze, .14)!;
        for (var x = -156.0; x < 0; x += 68) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(x, -19, 67, 18),
              Radius.circular(AppRadius.xs / 2),
            ),
            brush..color = car,
          );
          canvas.drawRect(Rect.fromLTWH(x, -7, 67, 1.5), brush..color = accent);
          for (var i = 0; i < 9; i++) {
            canvas.drawRect(
              Rect.fromLTWH(x + 3 + 7 * i, -15, 5, i % 4 == 1 ? 11 : 6),
              brush
                ..color = Color.lerp(light, haze, random.nextDouble() * .58)!,
            );
          }
        }
        for (var x = -208.0; x < 0; x += 110) {
          canvas.drawRect(
            Rect.fromLTWH(x, -55, 2, 55),
            brush..color = silhouette,
          );
          canvas.drawRect(Rect.fromLTWH(x - 5, -49, 18, 1.5), brush);
          for (final y in [-48.0, -40.0]) {
            canvas.drawPath(
              Path()
                ..moveTo(x, y)
                ..quadraticBezierTo(x + 55, y + 10, x + 110, y),
              Paint()
                ..color = silhouette
                ..style = PaintingStyle.stroke
                ..strokeWidth = .7,
            );
          }
        }
      }
      canvas.restore();

      for (final (x, y, span) in const [
        (.52, .36, 6.0),
        (.54, .30, 4.0),
        (.56, .39, 3.0),
      ]) {
        canvas.drawPath(
          Path()
            ..moveTo(w * x - span, h * y - span * .45)
            ..quadraticBezierTo(w * x, h * y - span * .25, w * x, h * y + 1)
            ..quadraticBezierTo(
              w * x,
              h * y - span * .35,
              w * x + span,
              h * y - span * .7,
            ),
          Paint()
            ..color = silhouette
            ..strokeWidth = 1.1
            ..style = PaintingStyle.stroke,
        );
      }
    }
    // 只在右侧保留景深。淡出终点按实际画幅决定，超宽窗上也不会出现横贯页面的色带。
    final left = 1 - span / w;
    fill(
      LinearGradient(
        colors: [
          for (final alpha in heroVeilAlphasOf(
            dark ? Brightness.dark : Brightness.light,
          ))
            background.withValues(alpha: alpha),
        ],
        stops: [for (final stop in heroVeilStops) left + (1 - left) * stop],
      ),
    );
    fill(
      LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          background,
          background.withValues(
            alpha: quiet
                ? .64
                : dark
                ? .32
                : .18,
          ),
          background.withValues(
            alpha: quiet
                ? .54
                : dark
                ? .22
                : .16,
          ),
          background,
        ],
        stops: const [0, .34, .60, 1],
      ),
    );
    canvas.restore();
  }

  void _paintHarbor(Canvas canvas, Color ink, Color haze, Color light) {
    final paint = Paint();
    final shade = Color.lerp(ink, haze, .3)!;
    void block(double x, double y, double w, double h, Color color) =>
        canvas.drawRect(Rect.fromLTWH(x, y, w, h), paint..color = color);
    final cape = Path()
      ..moveTo(-198, 6)
      ..lineTo(-152, -1)
      ..lineTo(-128, -12)
      ..lineTo(-78, -14)
      ..lineTo(-65, -9)
      ..lineTo(-18, -24)
      ..lineTo(0, -24)
      ..lineTo(0, 8)
      ..close();
    canvas.drawPath(cape, paint..color = ink);
    for (final x in [-58.0, -38.0, -19.0]) {
      final y = -24 + (x + 19).abs() * .25;
      block(x, y - 7, 16, 12, shade);
      canvas.drawPath(
        Path()
          ..moveTo(x - 2, y - 7)
          ..lineTo(x + 8, y - 14)
          ..lineTo(x + 18, y - 7)
          ..close(),
        paint..color = ink,
      );
      block(x + 3, y - 5, 3, 4, light);
      block(x + 10, y - 5, 3, 4, light);
    }
    // 塔身和照明使用同一个局部坐标，窄窗按比例收进右侧山岬。
    canvas.translate(-105, -12);
    final tower = Path()
      ..moveTo(-10, 0)
      ..lineTo(-6, -48)
      ..lineTo(6, -48)
      ..lineTo(10, 0)
      ..close();
    canvas.drawPath(tower, paint..color = Color.lerp(light, haze, .36)!);
    canvas.save();
    canvas.clipPath(tower);
    block(-10, -36, 20, 9, shade);
    block(-10, -16, 20, 9, shade);
    block(2, -48, 8, 48, ink.withValues(alpha: .35));
    canvas.restore();
    block(-10, -50, 20, 3, ink);
    block(-6, -60, 12, 10, ink);
    block(-4, -59, 8, 8, light);
    block(-.5, -72, 1, 8, ink);
    canvas.drawPath(
      Path()
        ..moveTo(-9, -60)
        ..lineTo(0, -68)
        ..lineTo(9, -60)
        ..close(),
      paint..color = ink,
    );
    final glow = Paint()
      ..shader = RadialGradient(
        colors: [light.withValues(alpha: .66), light.withValues(alpha: 0)],
      ).createShader(Rect.fromCircle(center: const Offset(0, -55), radius: 22));
    canvas.drawCircle(const Offset(0, -55), 22, glow);
    for (final (x, y, scale) in const [
      (-120.0, 28.0, 1.0),
      (-165.0, 18.0, .56),
    ]) {
      canvas.save();
      canvas.translate(x, y);
      canvas.scale(scale);
      canvas.drawPath(
        Path()
          ..moveTo(-18, 0)
          ..lineTo(16, 0)
          ..lineTo(10, 5)
          ..lineTo(-11, 5)
          ..close(),
        paint..color = ink,
      );
      block(0, -38, 1, 38, ink);
      canvas.drawPath(
        Path()
          ..moveTo(-2, -36)
          ..lineTo(-15, -4)
          ..lineTo(-2, -4)
          ..close(),
        paint..color = light,
      );
      canvas.drawPath(
        Path()
          ..moveTo(3, -30)
          ..lineTo(14, -6)
          ..lineTo(3, -4)
          ..close(),
        paint..color = shade,
      );
      block(-16, 8, 32, 1, shade);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_CoastPainter oldDelegate) =>
      oldDelegate.dark != dark ||
      oldDelegate.quiet != quiet ||
      oldDelegate.harbor != harbor ||
      oldDelegate.accent != accent ||
      oldDelegate.background != background;
}
