import 'package:flutter/material.dart';

import '../../core/app_motion.dart';
import 'app_image_cache.dart';
import 'hero_theme.dart';

/// 全应用视觉 hero 的统一背景：一张图配左侧与底部二维渐变。
/// 使用 Flutter 原生渐变合成，不创建运行时 shader 离屏层，滚动时不会残留蒙版。
///
/// 默认图片铺满整块，适合横版大图。竖版封面（漫画）走 [posterFraction]：
/// 只占右侧一块，左缘羽化进页面底色。
class HeroBannerBackdrop extends StatelessWidget {
  const HeroBannerBackdrop({
    required this.imageUrl,
    this.background,
    // 1920 时每张背景解码后约 8MB，轮播里同时挂着几张，滑页时解码 + 合成
    // 很容易掉帧。1440 在桌面全屏下肉眼几乎无差别，内存却少掉四成多。
    this.memCacheWidth = 1440,
    this.showMask = true,
    this.alignment = Alignment.centerRight,
    this.httpHeaders,
    this.fallback,
    this.posterFraction,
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

  /// 右侧「海报区」占整块宽度的比例；为 null 时图片铺满整块。
  ///
  /// 漫画封面是竖版小图：铺满横框要按宽度放大 2.5 倍以上（拷贝漫画封面实测
  /// 768×768），整张都是糊的。收进右侧一块后按高度适配，放大倍数降到 1.3 左右；
  /// 左边留给文案，都是页面底色。放大倍数只取决于封面自身尺寸和这一块的比例，
  /// 与封面来自哪个数据源、地址长什么样都无关。
  final double? posterFraction;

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
      // 原来是 Duration.zero：换图时新图「啪」地直接顶上来，完全没有过渡，
      // 观感上就像轮播没有动效。用统一令牌给一段淡入，换页柔和很多。
      fadeInDuration: AppMotion.page,
      placeholder: fallback == null ? null : (_, __) => fallback!,
      errorWidget: (_, __, ___) => fallback ?? ColoredBox(color: bg),
    );
    return ColoredBox(
      color: bg,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (imageUrl.isNotEmpty || fallback != null)
            posterFraction == null
                ? image
                : _PosterArea(
                    fraction: posterFraction!,
                    // 羽化必须和图绑在同一个盒子里：各算各的位置，一条贴左缘、
                    // 一条贴右缘，结果是海报左缘一条硬边、右半张被底色压白。
                    feather: ColoredBox(color: bg),
                    image: image,
                  ),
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

/// 靠右的海报区：图铺满这一块，左缘向页面底色羽化。
///
/// 羽化用一层从左到右的透明度遮罩盖在同色的底上：左端是纯底色，和左半边
/// 无缝相接，向右逐渐露出画面。
class _PosterArea extends StatelessWidget {
  const _PosterArea({
    required this.fraction,
    required this.feather,
    required this.image,
  });

  final double fraction;

  /// 与页面底色同色的一块，给遮罩当底。
  final Widget feather;

  final Widget image;

  /// 羽化带占海报区宽度的比例。
  static const _featherShare = .4;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: FractionallySizedBox(
        widthFactor: fraction,
        heightFactor: 1,
        child: Stack(
          fit: StackFit.expand,
          children: [
            image,
            Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: _featherShare,
                heightFactor: 1,
                child: ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (bounds) => const LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    // 起点留一点不透明的余量：渐变在 0 处的采样会混进
                    // 右邻的透明色，左端就压不实。
                    colors: [Colors.white, Color(0x00FFFFFF)],
                    stops: [1 / 255, 1],
                  ).createShader(bounds),
                  child: feather,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
