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
    this.memCacheWidth = defaultDecodeWidth,
    this.showMask = true,
    this.cornerVignette = true,
    this.bottomFadeStart = 0,
    this.alignment = Alignment.centerRight,
    this.httpHeaders,
    this.fallback,
    this.posterFraction,
    super.key,
  });

  final String imageUrl;
  final Color? background;
  static const defaultDecodeWidth = 1440;
  final int memCacheWidth;
  final bool showMask;

  /// 是否启用清透暗角遮罩（[HeroCinemaScrim]）：左侧轻透暗角 + 左下聚暗 + 底部 32 阶
  /// smoothstep，与「我的」页和「作者」页保持像素级一致。
  /// 阅读页（竖版右侧海报）显式设为 false，继续沿用原有的高不透明度左侧实底薄纱。
  final bool cornerVignette;

  /// 下沿渐隐的起点占封面高度的比例，详情页把画面中部留给主体。
  final double bottomFadeStart;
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
      fadeInDuration: Duration.zero,
      fadeOutDuration: Duration.zero,
      // 内存缓存已命中（wasSynchronouslyLoaded）时 0ms 直出零合成开销；
      // 网络异步刚拉回的高清首帧做 150ms 柔和淡入，消除生硬跳切。
      imageBuilder: (context, provider) => Image(
        image: provider,
        fit: BoxFit.cover,
        alignment: alignment,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded) return child;
          return AnimatedOpacity(
            opacity: frame == null ? 0 : 1,
            duration: motionDuration(context, AppMotion.brief),
            curve: AppMotion.enter,
            child: child,
          );
        },
      ),
      placeholder: fallback == null ? null : (_, __) => fallback!,
      errorWidget: (_, __, ___) => fallback ?? ColoredBox(color: bg),
    );
    // 整块 Hero 在滚动中只是位移：切一层独立图层，滚动时只改图层偏移，
    // 不必每帧把整屏大图 + 渐变重新光栅化。全屏时面积翻四倍，这一步省得最多。
    return RepaintBoundary(
      child: ColoredBox(
      color: bg,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (imageUrl.isNotEmpty || fallback != null)
            posterFraction == null
                ? image
                : _PosterArea(
                    fraction: posterFraction!,
                    bgColor: bg,
                    image: image,
                  ),
          if (showMask)
            if (cornerVignette)
              HeroCinemaScrim(
                background: bg,
                isDark: Theme.of(context).brightness == Brightness.dark,
                bottomFadeStart: bottomFadeStart,
              )
            else ...[
              // 阅读页沿用原有高浓度左侧薄纱，稳稳盖住竖版海报左侧留白。
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [
                      for (final alpha
                          in heroVeilAlphasOf(Theme.of(context).brightness))
                        bg.withValues(alpha: alpha),
                    ],
                    stops: heroVeilStops,
                  ),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment(
                      0,
                      2 * bottomFadeStart.clamp(0.0, 1.0) - 1,
                    ),
                    end: Alignment.bottomCenter,
                    colors: _smoothMask(bg),
                    stops: _smoothStops,
                  ),
                ),
              ),
            ],
        ],
      ),
      ),
    );
  }
}

/// 全站清透 Hero 统一遮罩（主页 / 分类页 / 视频详情 / 预告详情 / 我的页 / 作者页共用）。
///
/// 由三层柔和渐变合成：
/// 1. 左侧水平轻暗角（浅色柔白薄纱），不糊死左上画幅，中右保持 100% 通透；
/// 2. 左下局部径向聚暗，精准托住大标题、头像、数据行与按钮排；
/// 3. 底部 32 阶 smoothstep 羽化，从画面中上部以下才开始缓落到 [background]。
class HeroCinemaScrim extends StatelessWidget {
  const HeroCinemaScrim({
    required this.background,
    required this.isDark,
    this.bottomFadeStart = 0,
    super.key,
  });

  final Color background;
  final bool isDark;

  /// 下沿渐隐的最小起点比例（0..1）；未高于默认起点时采用统一清透起点。
  final double bottomFadeStart;

  /// 左侧水平轻暗角（深/浅各自对应左缘到中线的渐隐）。
  static List<double> sideAlphasOf(bool isDark) => isDark
      ? const [0.84, 0.64, 0.34, 0.10, 0.0]
      : const [0.92, 0.76, 0.44, 0.14, 0.0];

  static const List<double> sideStops = [0.0, 0.15, 0.30, 0.45, 0.56];

  @override
  Widget build(BuildContext context) {
    final defaultBeginY = isDark ? -0.35 : -0.45;
    final requestedBeginY = 2 * bottomFadeStart.clamp(0.0, 1.0) - 1;
    final beginY = requestedBeginY > defaultBeginY
        ? requestedBeginY
        : defaultBeginY;
    final sideAlphas = sideAlphasOf(isDark);

    return Stack(
      key: const Key('hero_cinema_scrim'),
      fit: StackFit.expand,
      children: [
        // 1. 左侧水平轻暗角：左端稳住层次，中右画面 100% 通透。
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              stops: sideStops,
              colors: [
                for (final alpha in sideAlphas)
                  background.withValues(alpha: alpha),
              ],
            ),
          ),
        ),
        // 2. 左下局部柔和聚暗：精准托住左侧文案、头像与操作钮。
        DecoratedBox(
          key: const Key('hero_left_corner_vignette'),
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(-0.74, 0.62),
              radius: 1.05,
              colors: [
                background.withValues(alpha: isDark ? .76 : .88),
                background.withValues(alpha: isDark ? .34 : .44),
                background.withValues(alpha: 0),
              ],
              stops: const [0.0, 0.48, 1.0],
            ),
          ),
        ),
        // 3. 底部 32 阶 smoothstep 羽化：上半段通透饱满，下半段无痕融进底色。
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment(0, beginY),
              end: Alignment.bottomCenter,
              colors: HeroBannerBackdrop._smoothMask(background),
              stops: HeroBannerBackdrop._smoothStops,
            ),
          ),
        ),
      ],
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
    required this.image,
    required this.bgColor,
  });

  final double fraction;

  /// 页面底色：羽化带用它从全不透明渐变到全透明，替代原先的 ShaderMask。
  final Color bgColor;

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
                // 原来用 ShaderMask(dstIn) 做羽化：那是必然的离屏层，
                // 海报区又贴着首屏，滚到它时整个合成会抖一下。
                // 改成同色渐变直接盖上去，视觉一致，但只是普通绘制。
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: [bgColor, bgColor.withValues(alpha: 0)],
                      stops: const [1 / 255, 1],
                    ),
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
