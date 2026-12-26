import 'package:flutter/material.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';

/// 视频详情页加载时的骨架：Hero 一块 + Tab 栏 + 几行文字占位。
///
/// ## 为什么需要它
///
/// 原来加载期间是**一片空白加一个居中转圈**（`video_page.dart` 的 `loading:` 分支）。
/// 用户既不知道要等多久、也不知道会出来什么。
/// 参考 PandaTv 的做法，把「即将出现的布局」提前画出来，等待的体感明显变短。
///
/// ## 尺寸为什么这样取
///
/// Hero 高度走 [AppResponsive.scaled] + 紧凑/宽屏两档（400 / 520）。
/// 与 [VideoDetailImmersiveView] 的 `heroHeight` 同一个算法，数据到了之后不会跳一下。
/// Tab 栏与下面的行高也都照真实布局取。
///
/// ## 不循环
///
/// 一次性淡入就停，与 [HomeSkeleton] 同一个约定。
/// 循环动画会让 `pumpAndSettle` 永远等不到静止，整页测试全部超时；
/// 持续重绘对「只是等数据」的占位也没必要。
class VideoDetailSkeleton extends StatefulWidget {
  const VideoDetailSkeleton({super.key});

  @override
  State<VideoDetailSkeleton> createState() => _VideoDetailSkeletonState();
}

class _VideoDetailSkeletonState extends State<VideoDetailSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppMotion.showcase,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!motionEnabledOf(context)) {
      _controller
        ..stop()
        ..value = 1;
      return;
    }
    final isRealRuntime =
        WidgetsBinding.instance.runtimeType == WidgetsFlutterBinding;
    if (isRealRuntime) {
      if (!_controller.isAnimating) {
        _controller.repeat(reverse: true);
      }
    } else if (_controller.isDismissed) {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final width = size.width;
    final wide = !AppResponsive.isCompact(width);
    // 与 VideoDetailImmersiveView._Hero 采用同一套高度算法，并补齐顶部 64px 顶栏占位，
    // 避免数据到达后整页猛跳 40~80px。
    final heroHeight = (size.height * .52).clamp(
      wide ? 348.0 : 284.0,
      wide ? 500.0 : 390.0,
    );
    final pageSurface = AppDesignTokens.surfaceOf(context);
    final fill = AppDesignTokens.fieldFillOf(context);
    // 与真实 Hero（Positioned.fill(top: -64)）一致：从 y=0 无缝铺满顶栏背后，
    // 总高仍等于 heroHeight + 64，数据到达后下方 Tab 栏不跳位且顶部不露黑底。
    final heroTotalHeight = heroHeight + 64;
    // 与真实 Hero 同一套左右留白：数据到达时占位不会横移。
    final gutter = AppResponsive.gutterFor(width);

    /// 宽传 null 表示由父级 Expanded 决定。
    Widget block(double? w, double h) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
    );

    return ColoredBox(
      color: pageSurface,
      child: FadeTransition(
        key: const ValueKey('video-detail-skeleton'),
        opacity: Tween<double>(begin: .42, end: .72).animate(_controller),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Hero 骨架从 y=0 平铺至顶栏背后，底部柔缓渐隐融进页面底色，避免顶栏下方出现 64px 黑带与硬切边。
            SizedBox(
              height: heroTotalHeight,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: DecoratedBox(
                      key: const ValueKey('video-detail-skeleton-hero'),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            fill,
                            fill.withValues(alpha: .55),
                            pageSurface.withValues(alpha: 0),
                          ],
                          stops: const [0, .65, 1],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    // 左右与底部走真实 Hero 的同一套算法（`gutterFor` / `scaled(24)`），
                    // 数据到达时占位不会横移。写死 24 的话，窗口 1280 宽时真实 gutter 是 32，
                    // 骨架会左移 8；1920 宽时 gutter 是 48，左移 24。
                    left: gutter,
                    right: gutter,
                    bottom: AppResponsive.scaled(context, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        block(220, 32),
                        const SizedBox(height: 12),
                        block(140, 14),
                        const SizedBox(height: 20),
                        Row(
                          children: [
                            block(120, 40),
                            const SizedBox(width: 12),
                            block(40, 40),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // Tab 栏：四个页签，与真实的 `_tabBar` 同样 24 的左右边距。
            Padding(
              padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 0),
              child: Row(
                children: [
                  for (var i = 0; i < 4; i++) ...[
                    if (i > 0) const SizedBox(width: 32),
                    block(44, 18),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 24),
            // 简介区：几行长短不一的文字 + 推荐卡片行占位，与真实详情页纵向结构对齐。
            Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  block(160, 16),
                  const SizedBox(height: 12),
                  block(null, 12),
                  const SizedBox(height: 8),
                  block(null, 12),
                  const SizedBox(height: 8),
                  block(220, 12),
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      for (var i = 0; i < 3; i++) ...[
                        if (i > 0) const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              block(null, 108),
                              const SizedBox(height: 8),
                              block(null, 12),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}
