import 'package:flutter/material.dart';

import 'app_image_cache.dart';
import 'hero_theme.dart';

/// 首页 / 分类页 hero 的视觉底层：横版背景图铺满，底部与左侧各压一层页面底色
/// 渐变（overlay 盖色，图片仍在下方）。这是「hero 主题改造前」的那版效果。
///
/// 两层渐变的颜色取调用方的页面底色：浅色把左侧洗白、深色把左侧压暗，
/// 所以同一套结构在明暗主题下都成立。
class HeroBannerBackdrop extends StatelessWidget {
  const HeroBannerBackdrop({
    required this.imageUrl,
    this.background,
    this.memCacheWidth = 1600,
    super.key,
  });

  final String imageUrl;
  final Color? background;
  final int memCacheWidth;

  @override
  Widget build(BuildContext context) {
    final bg = background ?? heroScrimOf(context);
    return ColoredBox(
      color: bg,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (imageUrl.isNotEmpty)
            HeroBannerImage(
              imageUrl: imageUrl,
              background: bg,
              memCacheWidth: memCacheWidth,
            ),
          HeroBannerScrims(background: bg),
        ],
      ),
    );
  }
}

/// 单张 hero 背景图：铺满，主体居中。
class HeroBannerImage extends StatelessWidget {
  const HeroBannerImage({
    required this.imageUrl,
    this.background,
    this.memCacheWidth = 1600,
    super.key,
  });

  final String imageUrl;
  final Color? background;
  final int memCacheWidth;

  @override
  Widget build(BuildContext context) => AppCachedNetworkImage(
    imageUrl: imageUrl,
    fit: BoxFit.cover,
    alignment: Alignment.center,
    memCacheWidth: memCacheWidth,
    fadeInDuration: Duration.zero,
    errorWidget: (_, __, ___) =>
        ColoredBox(color: background ?? Colors.transparent),
  );
}

/// 两层底色渐变，顺序与上游 Anix 一致：先底部整宽，再左侧 80%。
class HeroBannerScrims extends StatelessWidget {
  const HeroBannerScrims({required this.background, super.key});

  final Color background;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Stack(
      fit: StackFit.expand,
      children: [
        // 底部：95% → 55% → 透明。
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [
                background.withValues(alpha: .95),
                background.withValues(alpha: .55),
                background.withValues(alpha: 0),
              ],
            ),
          ),
        ),
        // 左侧：宽 80%，90% → 65% → 透明。
        Align(
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: .8,
            heightFactor: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    background.withValues(alpha: .90),
                    background.withValues(alpha: .65),
                    background.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
