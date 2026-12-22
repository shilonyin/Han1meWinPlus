import 'package:flutter/material.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../core/home_rail_fill.dart';
import '../shared/hero_theme.dart';

/// 首页首屏的骨架：Hero 一块 + 两个横排 rail（标题 + 一行占位卡）。
///
/// ## 为什么需要它
///
/// 首屏实测 2.5 秒（`[home] first paint: 2507ms`），其中网络占 2475ms。
/// 站点把 `hanime1.com` 301 到 `hanime1.me`，每个请求多一跳，
/// 叠加代理后首字节就在 500ms 量级。
/// 这 2.5 秒在压网络上没有多少空间可挖。
/// 页面级 `_docCache` 与 `_dartBlockedOrigins` 已经在做了。
/// 但原来这期间用户看到的是**一片空白加一个居中转圈**：
/// 不知道是要等多久、也不知道会出来什么。
///
/// 骨架把「即将出现的布局」提前画出来，用户一眼能看出在加载什么、大概多大一片，
/// 等待时间的体感明显变短。
///
/// ## 尺寸为什么这样取
///
/// rail 卡宽走 [HomeRailFill.railCardWidthFor] —— 与真实布局同一个算法，
/// 数据到了之后卡片不会跳一下。横版比例（214/260）与首页 rail 一致。
/// 只画两个 rail：首屏能看到的量，画更多反而让人以为加载了很多内容。
class HomeSkeleton extends StatefulWidget {
  const HomeSkeleton({super.key});

  @override
  State<HomeSkeleton> createState() => _HomeSkeletonState();
}

class _HomeSkeletonState extends State<HomeSkeleton>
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
    // 真实桌面端以单一动画控制器做轻柔呼吸（零 ShaderMask 离屏开销）；
    // 单元测试环境保持一次性淡入终态，确保 pumpAndSettle 能正常静止。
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
    final width = MediaQuery.sizeOf(context).width;
    // 与首页真实布局同一个 gutter（[homeGutterFor] 就是它的包装）。
    final gutter = AppResponsive.pageGutterFor(width);
    final surface = AppDesignTokens.fieldFillOf(context);
    final available = (width - gutter * 2).clamp(1.0, double.infinity);
    final cardWidth = HomeRailFill.railCardWidthFor(available);
    final cardHeight = cardWidth * 214 / 260;
    // 一行放几张：按目标卡宽能排几列算，夹在 2–4。窄窗口（520 宽只放得下 1 列）
    // 取下限 2 —— 首屏骨架至少要让人看出「这是一排卡片」。
    final columns = ((available + HomeRailFill.railGap) /
            (HomeRailFill.railTargetCardWidth + HomeRailFill.railGap))
        .floor()
        .clamp(2, 4);

    /// 宽传 null 表示由父级 Expanded 决定。
    Widget block(double? w, double h) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
    );

    Widget rail() => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 分区标题：一行短文字的高度。
        block(140, 18),
        const SizedBox(height: 12),
        SizedBox(
          height: cardHeight,
          // 用 Expanded 而不是固定宽度：占位块数量按「目标卡宽能放几列」算，
          // 窄窗口放不下 4 张时靠 flex 均分，不会溢出（实测 520 宽固定 4 张会溢出 308px）。
          child: Row(
            children: [
              for (var i = 0; i < columns; i++) ...[
                if (i > 0) const SizedBox(width: HomeRailFill.railGap),
                Expanded(child: block(null, cardHeight)),
              ],
            ],
          ),
        ),
      ],
    );

    return FadeTransition(
      key: const ValueKey('home-skeleton'),
      opacity: Tween<double>(begin: .35, end: .6).animate(_controller),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Hero：**通栏**、高度走 [cinemaHeroHeight] —— 与真实首页同一个算法。
          //
          // 原来这里把 Hero 放在 `Padding(horizontal: gutter)` 里、按宽度算高度并封顶 420，
          // 两处都和真实布局对不上：真实 Hero 是 `Positioned(left: 0, right: 0)` 铺满整宽，
          // 高度按视口高度算（1920×1080 时约 572，骨架只有 420，矮 152px）。
          // 数据到达时第一排卡片会整体往上跳。
          Container(
            width: double.infinity,
            height: cinemaHeroHeight(MediaQuery.sizeOf(context)),
            color: surface,
          ),
          // 真实布局里 Hero 之后接着 `_homeHeroOverflow`（50）的渐隐延伸 + rail 的
          // `padding top: 24`，合计 72。
          // 这里用同一串数字卡住节奏，骨架与真实内容的第一排卡片才落在同一条线上。
          Padding(
            padding: EdgeInsets.symmetric(horizontal: gutter),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 72),
                rail(),
                const SizedBox(height: 32),
                rail(),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
