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
                  colors: [
                    bg,
                    bg.withValues(alpha: .94),
                    bg.withValues(alpha: .68),
                    bg.withValues(alpha: .28),
                    bg.withValues(alpha: 0),
                    bg.withValues(alpha: 0),
                  ],
                  stops: const [0.0, 0.16, 0.32, 0.45, 0.56, 1.0],
                ),
              ),
            ),
            // 底部平滑收尾到同一底色，容器边界不再露出裁切线。
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    bg.withValues(alpha: 0),
                    bg.withValues(alpha: 0),
                    bg.withValues(alpha: .12),
                    bg.withValues(alpha: .55),
                    bg,
                    bg,
                  ],
                  stops: const [0.0, 0.58, 0.70, 0.84, 0.96, 1.0],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}