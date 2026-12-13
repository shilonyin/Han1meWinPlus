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
      _controller.value = 1;
      return;
    }
    if (_controller.isDismissed) _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final heroHeight = AppResponsive.scaled(
      context,
      AppResponsive.isCompact(width) ? 400 : 520,
    );
    final surface = AppDesignTokens.fieldFillOf(context);

    /// 宽传 null 表示由父级 Expanded 决定。
    Widget block(double? w, double h) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
    );

    return FadeTransition(
      key: const ValueKey('video-detail-skeleton'),
      opacity: Tween<double>(begin: .35, end: .6).animate(_controller),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Hero：与真实布局同高，里面左下角是标题与操作按钮的占位。
          SizedBox(
            height: heroHeight,
            child: Stack(
              children: [
                Positioned.fill(child: block(null, heroHeight)),
                Positioned(
                  left: 24,
                  right: 24,
                  bottom: 24,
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
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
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
          // 简介区：几行长短不一的文字。
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                block(160, 16),
                const SizedBox(height: 12),
                block(null, 12),
                const SizedBox(height: 8),
                block(null, 12),
                const SizedBox(height: 8),
                block(260, 12),
              ],
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}
