import 'package:flutter/material.dart';

import 'app_image_cache.dart';
import 'hero_theme.dart';

/// 全应用视觉 hero 的统一背景：一张图配左侧与底部二维渐变。
/// 使用 Flutter 原生渐变合成，不创建运行时 shader 离屏层，滚动时不会残留蒙版。
class HeroBannerBackdrop extends StatelessWidget {
  const HeroBannerBackdrop({
    required this.imageUrl,
    this.background,
    this.memCacheWidth = 1920,
    this.showMask = true,
    this.alignment = Alignment.centerRight,
    this.httpHeaders,
    this.fallback,
    super.key,
  });

  final String imageUrl;
  final Color? background;
  final int memCacheWidth;
  final bool showMask;
  final Alignment alignment;
  final Map<String, String>? httpHeaders;

  /// 加载失败或图片为空时的占位；同样覆盖统一渐变。
  final Widget? fallback;

  static const int _samples = 32;

  /// 等间距采样点，配合 [_smoothMask] 使用。
  static final List<double> _smoothStops = [
    for (var i = 0; i <= _samples; i++) i / _samples,
  ];

  /// smoothstep(t)=t²(3-2t)：两端导数为 0 的 S 曲线，PS 平滑渐变的形式。
  static List<Color> _smoothMask(Color bg) => [
        for (var i = 0; i <= _samples; i++)
          () {
            final t = i / _samples;
            final a = t * t * (3 - 2 * t);
            return bg.withValues(alpha: a);
          }(),
      ];

  @override
  Widget build(BuildContext context) {
    final bg = background ?? heroScrimOf(context);
    final image = AppCachedNetworkImage(
      imageUrl: imageUrl,
      httpHeaders: httpHeaders,
      fit: BoxFit.cover,
      alignment: alignment,
      memCacheWidth: memCacheWidth,
      fadeInDuration: Duration.zero,
      placeholder: fallback == null ? null : (_, __) => fallback!,
      errorWidget: (_, __, ___) => fallback ?? ColoredBox(color: bg),
    );
    return ColoredBox(
      color: bg,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (imageUrl.isNotEmpty || fallback != null) image,
          if (showMask) ...[
            // 左侧平滑化入页面底色，右侧保留画面。
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  // 薄纱各档的厚薄随主题变（浅色更厚），见 heroVeilAlphasOf。
                  colors: [
                    for (final alpha
                        in heroVeilAlphasOf(Theme.of(context).brightness))
                      bg.withValues(alpha: alpha),
                  ],
                  stops: heroVeilStops,
                ),
              ),
            ),
            // 对齐 PS 的平滑渐变：smoothstep 两端导数为 0，
            // 从透明一路缓到全底色，起点/终点都没有斜率突变，
            // 过渡带宽柔，不会像线性那样在两端露出硬边。
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: _smoothMask(bg),
                  stops: _smoothStops,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}