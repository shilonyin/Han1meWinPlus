import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';

// IconButton.color 会同时生成白色悬停底，显式指定透明遮罩才能只保留图标动效。
final playerOverlayIconStyle = IconButton.styleFrom(
  foregroundColor: Colors.white,
  overlayColor: Colors.transparent,
);

/// 画面上的选中项使用同一色相，浅色主题的深主色也要能在视频上辨认。
Color playerSelectionColorOf(BuildContext context) {
  final accent = HSLColor.fromColor(AppDesignTokens.accentOf(context));
  return accent
      .withSaturation(accent.saturation.clamp(.8, 1.0))
      .withLightness(.84)
      .toColor();
}

/// 每块浮层只采样圆角内的画面，菜单项和按钮共用外层的模糊结果。
class PlayerOverlaySurface extends StatelessWidget {
  const PlayerOverlaySurface({
    required this.child,
    this.radius = AppRadius.xl,
    this.padding = EdgeInsets.zero,
    double? blurSigma,
    this.dense = false,
    super.key,
  }) : blurSigma = blurSigma ?? (dense ? 7 : 5);

  // 底栏只在按钮下方加深，不对字幕所在的画面采样。
  const PlayerOverlaySurface.bottomBar({required this.child, super.key})
    : radius = 0,
      padding = EdgeInsets.zero,
      blurSigma = 0,
      dense = false;

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final double blurSigma;

  /// 多行菜单与设置面板需要更强的散焦，避免字幕和画面细节穿过小字。
  final bool dense;

  // 将亮度压到四成，保留八成色差。字幕和雪景下白字仍可读，彩色画面也能透过磨砂层。
  // 亮度近似 0.2 R + 0.7 G + 0.1 B，各通道取 0.8 倍原色减去 0.4 倍亮度，抬高暗部。
  static const _glassColor = ColorFilter.matrix(<double>[
    .72,
    -.28,
    -.04,
    0,
    14,
    -.08,
    .52,
    -.04,
    0,
    14,
    -.08,
    -.28,
    .76,
    0,
    14,
    0,
    0,
    0,
    1,
    0,
  ]);

  static const _controls = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0x29181D26), Color(0x380D1016)],
  );
  static const _panel = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0x36171A22), Color(0x4010131B)],
  );

  @override
  Widget build(BuildContext context) {
    if (blurSigma == 0) {
      return DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.transparent, Colors.black38, Colors.black54],
          ),
        ),
        child: child,
      );
    }
    final glass = BackdropFilter(
      filter: ImageFilter.compose(
        outer: _glassColor,
        inner: ImageFilter.blur(
          sigmaX: blurSigma,
          sigmaY: blurSigma,
          tileMode: TileMode.clamp,
        ),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(gradient: dense ? _panel : _controls),
        child: Padding(padding: padding, child: child),
      ),
    );
    if (radius == 0) return ClipRect(child: glass);

    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(radius),
    );
    return DecoratedBox(
      // 在滤镜之后画边缘，亮线保持清晰，深色画面上也能辨认轮廓。
      position: DecorationPosition.foreground,
      decoration: ShapeDecoration(
        shape: shape.copyWith(
          side: BorderSide(color: Colors.white.withValues(alpha: .16)),
        ),
      ),
      child: ClipPath(
        clipper: ShapeBorderClipper(shape: shape),
        child: glass,
      ),
    );
  }
}
