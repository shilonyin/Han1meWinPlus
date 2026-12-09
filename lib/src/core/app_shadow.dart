import 'package:flutter/material.dart';

/// 全应用统一的阴影（光影）规范层。
///
/// ## 为什么需要它。
///
/// 这套界面曾经把立体感**全部关掉**：卡片零海拔、浮层阴影压到 10% 不透明度、
/// 全局无水波纹，只靠 1px 描边分层。理由是「浅色平底 + 白卡，重投影会糊出脏边」，
/// 但代价是整屏读不出层次 —— 深色主题下 1px 描边几乎不可见，界面显得平、单调。
///
/// 现在的取舍：**阴影回来了，但只用来表达「离地高度」这一件事**，不靠它做装饰。
/// 描边仍然保留，两者分工不同，
///
/// - 描边：把一个面的**边界**画出来（同一平面上区分相邻的两块）。
/// - 阴影：说明这一块**浮在上面**（不同高度）。
///
/// ## 为什么按明暗分别给值。
///
/// 深色底上阴影本来就难看清（底色已经接近黑），同样的 alpha 在浅色底上刚好、
/// 在深色底上就完全读不出来。所以深色要给更高的不透明度、更大的模糊半径，
/// 这不是「深色更重」，而是**补偿底色吃掉的那部分对比**。
///
/// 参考 `GlassPanel` 里已有的同一处决定（亮 4% / 深 22%），这里把那一对值，
/// 收拢成三档语义，避免各组件各写一份后漂移。
abstract final class AppShadow {
  /// 贴地：卡片、列表行、输入框。
  ///
  /// 只够「把卡片和页面底分开」，不再是零。浅色下 4% 的黑已经能看出边界。
  static List<BoxShadow> flat(Brightness brightness) => [
    BoxShadow(
      color: Colors.black.withValues(alpha: brightness == Brightness.dark ? .30 : .05),
      blurRadius: 3,
      offset: const Offset(0, 1),
    ),
  ];

  /// 悬浮：下拉菜单、tooltip、悬浮工具条。
  ///
  /// 两层：一层贴身的小阴影定边界，一层大而淡的托出高度。
  /// 单层大阴影会让边缘发虚，看不出东西到底浮多高。
  static List<BoxShadow> raised(Brightness brightness) => [
    BoxShadow(
      color: Colors.black.withValues(alpha: brightness == Brightness.dark ? .40 : .08),
      blurRadius: 2,
      offset: const Offset(0, 1),
    ),
    BoxShadow(
      color: Colors.black.withValues(alpha: brightness == Brightness.dark ? .34 : .10),
      blurRadius: 12,
      offset: const Offset(0, 4),
    ),
  ];

  /// 浮空：对话框、底部弹层、播放器的悬浮控制条。
  ///
  /// 模糊半径最大 —— 这类东西是「盖在内容之上」的层，阴影要能说明，
  /// 它下面还有东西（弹层盖住列表时，一圈淡阴影比任何描边都直观）。
  static List<BoxShadow> overlay(Brightness brightness) => [
    BoxShadow(
      color: Colors.black.withValues(alpha: brightness == Brightness.dark ? .46 : .10),
      blurRadius: 3,
      offset: const Offset(0, 1),
    ),
    BoxShadow(
      color: Colors.black.withValues(alpha: brightness == Brightness.dark ? .42 : .16),
      blurRadius: 24,
      offset: const Offset(0, 8),
    ),
  ];

  /// 卡片顶光：压在卡片上边缘的一道极淡高光。
  ///
  /// 深色主题下靠它给出「这块面是凸起来的」暗示 —— 纯平的面在暗背景上，
  /// 缺少受光方向，读起来像一张纸而不是一个块。
  static List<BoxShadow> highlight(Brightness brightness) => [
    BoxShadow(
      color: Colors.white.withValues(alpha: brightness == Brightness.dark ? .05 : .60),
      blurRadius: 0,
      spreadRadius: 0,
      offset: const Offset(0, 1),
    ),
  ];
}
