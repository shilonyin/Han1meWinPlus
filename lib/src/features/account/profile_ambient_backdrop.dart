import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 「我的」页面默认艺术 Hero 背景：深色主题呈现星夜极光与远山剪影，
/// 浅色主题呈现晴空流云与青岚远山；构图重心居右，左侧留白承接个人资料，
/// 底部通过 32 阶 smoothstep 无缝融进 [pageBackground]。
///
/// 全静态矢量绘制并由外层 `RepaintBoundary` 缓存为单张 GPU 纹理，
/// 零网络依赖、零后台动画开销。
class ProfileAmbientBackdrop extends StatelessWidget {
  const ProfileAmbientBackdrop({
    required this.isDark,
    required this.accent,
    required this.pageBackground,
    super.key,
  });

  final bool isDark;
  final Color accent;
  final Color pageBackground;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        painter: _ProfileAmbientPainter(
          isDark: isDark,
          accent: accent,
          pageBackground: pageBackground,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _ProfileAmbientPainter extends CustomPainter {
  const _ProfileAmbientPainter({
    required this.isDark,
    required this.accent,
    required this.pageBackground,
  });

  final bool isDark;
  final Color accent;
  final Color pageBackground;

  static const int _smoothSamples = 32;

  static final List<double> _smoothStops = [
    for (var i = 0; i <= _smoothSamples; i++) i / _smoothSamples,
  ];

  static List<Color> _smoothFadeColors(Color bg) => [
    for (var i = 0; i <= _smoothSamples; i++)
      () {
        final t = i / _smoothSamples;
        final alpha = t * t * (3 - 2 * t);
        return bg.withValues(alpha: alpha);
      }(),
  ];

  /// 限制强调色在天幕里的饱和度与亮度，避免直接把亮粉/亮黄糊在暗底上发灰发脏。
  Color _tunedAccent({required double saturationCap, required double lightness}) {
    final hsl = HSLColor.fromColor(accent);
    // 白色主题色几乎无色相，落回沉静星海蓝紫调，保证天幕始终有丰富色彩层次。
    if (hsl.saturation < 0.08) {
      return HSLColor.fromAHSL(1, 224, saturationCap, lightness).toColor();
    }
    return HSLColor.fromAHSL(
      1,
      hsl.hue,
      hsl.saturation.clamp(0.28, saturationCap).toDouble(),
      lightness,
    ).toColor();
  }

  /// 计算色环邻近冷色，用来与主题色形成清澈通透的双色极光/霞光层次。
  Color _companionHue({required double shiftDegrees, required double lightness}) {
    final hsl = HSLColor.fromColor(accent);
    final baseHue = hsl.saturation < 0.08 ? 224.0 : hsl.hue;
    final shiftedHue = (baseHue + shiftDegrees) % 360.0;
    return HSLColor.fromAHSL(
      1,
      shiftedHue < 0 ? shiftedHue + 360.0 : shiftedHue,
      0.56,
      lightness,
    ).toColor();
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    canvas.save();
    canvas.clipRect(rect);

    if (isDark) {
      _paintStarryNight(canvas, size, rect);
    } else {
      _paintClearDaylight(canvas, size, rect);
    }

    // 底部 32 阶 smoothstep 羽化：无论深浅主题与 AMOLED 纯黑，都无痕落回页面底色。
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment(0, isDark ? 0.10 : 0.02),
          end: Alignment.bottomCenter,
          colors: _smoothFadeColors(pageBackground),
          stops: _smoothStops,
        ).createShader(rect),
    );

    canvas.restore();
  }

  void _paintStarryNight(Canvas canvas, Size size, Rect rect) {
    final w = size.width;
    final h = size.height;
    final primaryGlow = _tunedAccent(saturationCap: 0.62, lightness: 0.56);
    final secondaryGlow = _companionHue(shiftDegrees: -52, lightness: 0.54);
    final zenith = Color.lerp(const Color(0xFF070C1B), primaryGlow, 0.08)!;
    final midSky = Color.lerp(const Color(0xFF101833), secondaryGlow, 0.14)!;
    final horizonSky = Color.lerp(const Color(0xFF1A2242), primaryGlow, 0.18)!;

    // 1. 深邃清澈的午夜天幕基底（冷暖平衡、绝不发褐）。
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          stops: const [0.0, 0.52, 0.84, 1.0],
          colors: [zenith, midSky, horizonSky, pageBackground],
        ).createShader(rect),
    );

    // 2. 右侧大尺度柔光星云 / 极光丝带（双色邻近色叠出通透丝绸感）。
    _paintAuroraRibbon(
      canvas,
      size,
      yStart: h * 0.66,
      yMid: h * 0.24,
      yEnd: h * 0.38,
      thickness: h * 0.26,
      colorA: secondaryGlow.withValues(alpha: 0.30),
      colorB: primaryGlow.withValues(alpha: 0.22),
      blurSigma: h * 0.12,
    );
    _paintAuroraRibbon(
      canvas,
      size,
      yStart: h * 0.78,
      yMid: h * 0.42,
      yEnd: h * 0.16,
      thickness: h * 0.18,
      colorA: primaryGlow.withValues(alpha: 0.28),
      colorB: const Color(0xFF7DD3FC).withValues(alpha: 0.16),
      blurSigma: h * 0.09,
    );

    // 3. 右上方一轮静谧柔光弦月与月华光晕，与左侧资料区形成视觉平衡。
    final moonCenter = Offset(w * 0.79, h * 0.30);
    final moonRadius = (h * 0.068).clamp(18.0, 32.0);
    canvas.drawCircle(
      moonCenter,
      moonRadius * 4.8,
      Paint()
        ..shader = RadialGradient(
          colors: [
            const Color(0xFFFFF7E6).withValues(alpha: 0.30),
            primaryGlow.withValues(alpha: 0.16),
            primaryGlow.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.38, 1.0],
        ).createShader(
          Rect.fromCircle(center: moonCenter, radius: moonRadius * 4.8),
        ),
    );
    // 月牙本体用差集裁出纤柔新月轮廓，比实心圆球更灵动优雅。
    final moonDisc = Path()
      ..addOval(Rect.fromCircle(center: moonCenter, radius: moonRadius));
    final moonCut = Path()
      ..addOval(
        Rect.fromCircle(
          center: moonCenter + Offset(-moonRadius * 0.38, -moonRadius * 0.22),
          radius: moonRadius * 0.92,
        ),
      );
    final crescent = Path.combine(PathOperation.difference, moonDisc, moonCut);
    canvas.drawPath(
      crescent,
      Paint()..color = const Color(0xFFFFF8EA).withValues(alpha: 0.94),
    );

    // 4. 漫天繁星 + 少数带十字星芒的亮星。
    final rng = math.Random(202612);
    final starPaint = Paint()..style = PaintingStyle.fill;
    for (var i = 0; i < 84; i++) {
      // 星星整体偏中上与右侧疏密有致，避免左下文字区杂乱。
      final x = rng.nextDouble() * w;
      final y = math.pow(rng.nextDouble(), 1.35).toDouble() * h * 0.74;
      final radius = 0.55 + rng.nextDouble() * 1.15;
      final alpha = (0.18 + rng.nextDouble() * 0.72) * (1 - y / (h * 0.95));
      starPaint.color = i % 5 == 0
          ? const Color(0xFFBAE6FD).withValues(alpha: alpha)
          : (i % 7 == 0
                ? const Color(0xFFFFEDD5).withValues(alpha: alpha)
                : Colors.white.withValues(alpha: alpha));
      canvas.drawCircle(Offset(x, y), radius, starPaint);
    }

    // 点缀几颗柔和十字星芒的星辰。
    for (final (fx, fy, r) in const [
      (0.62, 0.22, 6.5),
      (0.71, 0.42, 5.0),
      (0.89, 0.24, 5.5),
      (0.46, 0.18, 4.5),
      (0.55, 0.36, 4.0),
    ]) {
      _paintStarSparkle(
        canvas,
        Offset(w * fx, h * fy),
        r,
        Colors.white.withValues(alpha: 0.85),
      );
    }

    // 5. 两道纤细优雅的斜划流星尾迹。
    _paintShootingStar(
      canvas,
      start: Offset(w * 0.67, h * 0.14),
      end: Offset(w * 0.57, h * 0.27),
      color: const Color(0xFFE0F2FE),
    );
    _paintShootingStar(
      canvas,
      start: Offset(w * 0.88, h * 0.34),
      end: Offset(w * 0.82, h * 0.42),
      color: const Color(0xFFFFF7ED),
    );

    // 6. 远近三层静谧群山剪影（右高左低，左侧自然下沉把舞台让给资料区）。
    final horizon = h * 0.79;
    final ridgeColors = [
      Color.lerp(const Color(0xFF17203A), primaryGlow, 0.16)!.withValues(alpha: 0.72),
      Color.lerp(const Color(0xFF0E1426), secondaryGlow, 0.12)!.withValues(alpha: 0.88),
      Color.lerp(pageBackground, const Color(0xFF0A0F1D), 0.55)!,
    ];
    for (var layer = 0; layer < 3; layer++) {
      final path = _buildRidgePath(
        w: w,
        h: h,
        baseY: horizon + layer * h * 0.042,
        amplitude: h * (0.13 - layer * 0.025),
        phase: layer * 1.9 + 0.6,
        freq: 2.6 + layer * 1.1,
      );
      canvas.drawPath(path, Paint()..color = ridgeColors[layer]);
      // 第一层远山脊描一丝极细月光高光线，勾出插画层次。
      if (layer == 0) {
        final crest = _buildRidgeCrestPath(
          w: w,
          h: h,
          baseY: horizon,
          amplitude: h * 0.13,
          phase: 0.6,
          freq: 2.6,
        );
        canvas.drawPath(
          crest,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0
            ..shader = LinearGradient(
              colors: [
                Colors.white.withValues(alpha: 0.0),
                const Color(0xFFE0F2FE).withValues(alpha: 0.24),
                primaryGlow.withValues(alpha: 0.28),
                Colors.white.withValues(alpha: 0.06),
              ],
              stops: const [0.0, 0.48, 0.78, 1.0],
            ).createShader(rect),
        );
      }
    }

    // 7. 左下角微弱护字压暗，确保白字与数据行在任何主题色下对比度始终稳健。
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.75, 0.75),
          radius: 0.95,
          colors: [
            pageBackground.withValues(alpha: 0.60),
            pageBackground.withValues(alpha: 0.0),
          ],
        ).createShader(rect),
    );
  }

  void _paintClearDaylight(Canvas canvas, Size size, Rect rect) {
    final w = size.width;
    final h = size.height;
    final accentTint = _tunedAccent(saturationCap: 0.45, lightness: 0.62);
    final skyTop = Color.lerp(const Color(0xFF9AC5EA), accentTint, 0.18)!;
    final skyMid = Color.lerp(const Color(0xFFD5E6F6), accentTint, 0.12)!;
    final skyGlow = Color.lerp(const Color(0xFFFCEFE4), accentTint, 0.08)!;

    // 1. 晴朗通透的蓝天暖光基底。
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0.0, 0.48, 0.78, 1.0],
          colors: [skyTop, skyMid, skyGlow, pageBackground],
        ).createShader(rect),
    );

    // 2. 右上温暖日晕光斑。
    final sunCenter = Offset(w * 0.78, h * 0.28);
    final sunRadius = (h * 0.42).clamp(110.0, 210.0);
    canvas.drawCircle(
      sunCenter,
      sunRadius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            Colors.white.withValues(alpha: 0.85),
            const Color(0xFFFFF4E0).withValues(alpha: 0.42),
            Colors.white.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.35, 1.0],
        ).createShader(Rect.fromCircle(center: sunCenter, radius: sunRadius)),
    );

    // 3. 高空柔和流云笔触。
    final rng = math.Random(108);
    final cloudPaint = Paint();
    for (var i = 0; i < 12; i++) {
      final cx = w * (0.28 + rng.nextDouble() * 0.72);
      final cy = h * (0.16 + rng.nextDouble() * 0.40);
      final cw = h * (0.28 + rng.nextDouble() * 0.48);
      final ch = h * (0.045 + rng.nextDouble() * 0.055);
      cloudPaint.color = Colors.white.withValues(
        alpha: 0.24 + rng.nextDouble() * 0.24,
      );
      canvas.drawOval(
        Rect.fromCenter(center: Offset(cx, cy), width: cw, height: ch),
        cloudPaint,
      );
    }

    // 4. 青岚远山三层层峦。
    final horizon = h * 0.77;
    final ridgeColors = [
      Color.lerp(const Color(0xFF93ADC9), accentTint, 0.16)!.withValues(alpha: 0.56),
      Color.lerp(const Color(0xFF728CAE), accentTint, 0.14)!.withValues(alpha: 0.66),
      Color.lerp(pageBackground, const Color(0xFF5D7394), 0.32)!,
    ];
    for (var layer = 0; layer < 3; layer++) {
      final path = _buildRidgePath(
        w: w,
        h: h,
        baseY: horizon + layer * h * 0.042,
        amplitude: h * (0.12 - layer * 0.024),
        phase: layer * 1.9 + 0.6,
        freq: 2.6 + layer * 1.1,
      );
      canvas.drawPath(path, Paint()..color = ridgeColors[layer]);
    }

    // 5. 几只掠过右侧晴空的极简飞鸟剪影。
    final birdPaint = Paint()
      ..color = const Color(0xFF475569).withValues(alpha: 0.55)
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (final (bx, by, span) in const [
      (0.64, 0.34, 7.0),
      (0.67, 0.29, 5.0),
      (0.70, 0.37, 4.2),
    ]) {
      final x = w * bx;
      final y = h * by;
      canvas.drawPath(
        Path()
          ..moveTo(x - span, y - span * 0.35)
          ..quadraticBezierTo(x - span * 0.3, y - span * 0.6, x, y)
          ..quadraticBezierTo(x + span * 0.3, y - span * 0.6, x + span, y - span * 0.42),
        birdPaint,
      );
    }

    // 6. 左侧柔白轻纱托住浅色模式的墨色大标题与数据行。
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.78, 0.72),
          radius: 1.0,
          colors: [
            pageBackground.withValues(alpha: 0.88),
            pageBackground.withValues(alpha: 0.42),
            pageBackground.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.48, 1.0],
        ).createShader(rect),
    );
  }

  void _paintAuroraRibbon(
    Canvas canvas,
    Size size, {
    required double yStart,
    required double yMid,
    required double yEnd,
    required double thickness,
    required Color colorA,
    required Color colorB,
    required double blurSigma,
  }) {
    final w = size.width;
    final path = Path()
      ..moveTo(w * 0.14, yStart)
      ..cubicTo(w * 0.42, yMid - thickness * 0.6, w * 0.68, yMid + thickness * 0.4, w * 1.06, yEnd)
      ..lineTo(w * 1.06, yEnd + thickness)
      ..cubicTo(w * 0.68, yMid + thickness * 1.35, w * 0.40, yMid + thickness * 0.45, w * 0.14, yStart + thickness * 0.7)
      ..close();
    final paint = Paint()
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, blurSigma)
      ..shader = LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [
          colorA.withValues(alpha: 0.0),
          colorA,
          colorB,
          colorB.withValues(alpha: 0.0),
        ],
        stops: const [0.0, 0.34, 0.76, 1.0],
      ).createShader(Offset.zero & size);
    canvas.drawPath(path, paint);
  }

  void _paintStarSparkle(Canvas canvas, Offset center, double radius, Color color) {
    final path = Path()
      ..moveTo(center.dx, center.dy - radius)
      ..quadraticBezierTo(center.dx, center.dy, center.dx + radius, center.dy)
      ..quadraticBezierTo(center.dx, center.dy, center.dx, center.dy + radius)
      ..quadraticBezierTo(center.dx, center.dy, center.dx - radius, center.dy)
      ..quadraticBezierTo(center.dx, center.dy, center.dx, center.dy - radius)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
    canvas.drawCircle(
      center,
      radius * 1.4,
      Paint()
        ..color = color.withValues(alpha: 0.18)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
  }

  void _paintShootingStar(
    Canvas canvas, {
    required Offset start,
    required Offset end,
    required Color color,
  }) {
    final paint = Paint()
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round
      ..shader = LinearGradient(
        begin: Alignment.topRight,
        end: Alignment.bottomLeft,
        colors: [color.withValues(alpha: 0.0), color.withValues(alpha: 0.72)],
      ).createShader(Rect.fromPoints(start, end));
    canvas.drawLine(start, end, paint);
    canvas.drawCircle(end, 1.5, Paint()..color = color.withValues(alpha: 0.92));
  }

  Path _buildRidgePath({
    required double w,
    required double h,
    required double baseY,
    required double amplitude,
    required double phase,
    required double freq,
  }) {
    final path = Path()..moveTo(0, h);
    for (var x = 0.0; x <= w + 8; x += 8) {
      final nx = x / w;
      final y = _ridgeY(
        nx: nx,
        baseY: baseY,
        amplitude: amplitude,
        phase: phase,
        freq: freq,
      );
      path.lineTo(x, y);
    }
    path
      ..lineTo(w, h)
      ..close();
    return path;
  }

  Path _buildRidgeCrestPath({
    required double w,
    required double h,
    required double baseY,
    required double amplitude,
    required double phase,
    required double freq,
  }) {
    final path = Path();
    for (var x = 0.0; x <= w + 8; x += 8) {
      final nx = x / w;
      final y = _ridgeY(
        nx: nx,
        baseY: baseY,
        amplitude: amplitude,
        phase: phase,
        freq: freq,
      );
      if (x == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    return path;
  }

  double _ridgeY({
    required double nx,
    required double baseY,
    required double amplitude,
    required double phase,
    required double freq,
  }) {
    // 左侧自然收低，右侧山势舒展起伏，形成经典的「左文右景」黄金构图。
    final weight = (0.28 + 0.72 * math.pow(nx.clamp(0.0, 1.0), 1.2)).toDouble();
    final wave =
        0.52 +
        0.30 * math.sin(nx * math.pi * freq + phase) +
        0.18 * math.cos(nx * math.pi * (freq * 1.9) - phase * 0.7);
    return baseY - wave * amplitude * weight;
  }

  @override
  bool shouldRepaint(_ProfileAmbientPainter oldDelegate) =>
      oldDelegate.isDark != isDark ||
      oldDelegate.accent != accent ||
      oldDelegate.pageBackground != pageBackground;
}
