import 'package:flutter/material.dart';

import '../../core/app_design_tokens.dart';

/// 应用内页面统一使用的顶栏。
///
/// **存在的理由**：窗口按钮（最小化 / 最大化 / 关闭）是**悬浮**在内容之上的，
/// 64 高、贴右上，压在所有页面之上（见 `AppWindowFrame`）。页面自己的 AppBar 有两处
/// 会撞上它，让 35 个页面各自处理一遍不现实（漏一个就又是一处重叠），统一收在这里：
///
/// - 标题与返回按钮：整条工具栏下移 [controlsInset]。
/// - 右侧的操作按钮：窗口按钮有 46×64 的命中区域、又浮在最上层，叠在它底下的控件
///   点不到 —— 点投屏页的「断开投屏」，接走点击的是「关闭」。
///   所以窗口按钮露着时，右侧的控件要排到按钮左边，宽度由 [WindowButtonsInset] 告诉这里。
///
/// 首页不吃这一套：它自绘顶栏，由 `_HomeFeedBody` 自己按 `topBarChromeHeight` 让位。
class AppTopBar extends StatelessWidget implements PreferredSizeWidget {
  const AppTopBar({
    super.key,
    this.title,
    this.leading,
    this.actions,
    this.bottom,
    this.backgroundColor,
    this.elevation,
    this.surfaceTintColor,
    this.automaticallyImplyLeading = true,
    this.leadingWidth,
    this.titleSpacing,
    this.centerTitle,
    this.toolbarHeight,
    this.shape,
    this.flexibleSpace,
    this.scrolledUnderElevation,
    this.foregroundColor,
  });

  /// 顶部让出的高度：整条工具栏从窗口最上沿往下这么多开始。
  ///
  /// 取值沿用合并标题栏时那条窄带的高度（`appTitleBarHeight` 28）。
  /// 右上角的窗口按钮不归它管，见 [WindowButtonsInset]。
  static const double controlsInset = AppDesignTokens.windowControlsHeight;

  final Widget? title;
  final Widget? leading;
  final List<Widget>? actions;
  final PreferredSizeWidget? bottom;
  final Color? backgroundColor;
  final double? elevation;
  final Color? surfaceTintColor;
  final bool automaticallyImplyLeading;
  final double? leadingWidth;
  final double? titleSpacing;
  final bool? centerTitle;

  /// 调用方自定义的工具栏高度（**不含**顶部让位）。内部会在其之上叠加 [controlsInset]。
  final double? toolbarHeight;
  final ShapeBorder? shape;
  final Widget? flexibleSpace;

  /// 内容滚到顶栏下方时的抬升阴影。默认沿用主题（本项目是 0，要那条「滚动边缘」
  /// 由页面自己画），这里放出来只是为了让个别页面能显式覆盖。
  final double? scrolledUnderElevation;

  /// 顶栏前景色（标题与图标）。播放窗口那条是照参考实现的固定深色，需要单独指定。
  final Color? foregroundColor;

  @override
  Size get preferredSize {
    final bar = toolbarHeight ?? kToolbarHeight;
    final extra = bottom?.preferredSize.height ?? 0;
    return Size.fromHeight(controlsInset + bar + extra);
  }

  @override
  Widget build(BuildContext context) {
    final reserve = WindowButtonsInset.of(context);
    final actions = this.actions;
    return Padding(
      padding: const EdgeInsets.only(top: controlsInset),
      child: AppBar(
        title: title,
        leading: leading,
        // 右上角露着窗口按钮时，右侧的控件排到按钮左边。
        actions: actions == null || reserve <= 0
            ? actions
            : [...actions, SizedBox(width: reserve)],
        bottom: bottom,
        backgroundColor: backgroundColor,
        elevation: elevation,
        surfaceTintColor: surfaceTintColor,
        automaticallyImplyLeading: automaticallyImplyLeading,
        leadingWidth: leadingWidth,
        titleSpacing: titleSpacing,
        centerTitle: centerTitle,
        toolbarHeight: toolbarHeight,
        shape: shape,
        flexibleSpace: flexibleSpace,
        scrolledUnderElevation: scrolledUnderElevation,
        foregroundColor: foregroundColor,
      ),
    );
  }
}

/// 右上角正被窗口按钮占着：告诉下面页面的顶栏，右侧要给按钮让出多宽。
///
/// 由 `AppWindowFrame` 在窗口按钮确实露出来时提供。系统标题栏模式下没有窗口按钮、
/// 阅读器会把按钮收起来，那两种情况 [of] 得到 0，页面顶栏的按钮照常贴右。
class WindowButtonsInset extends InheritedWidget {
  const WindowButtonsInset({
    required this.reserveRight,
    required super.child,
    super.key,
  });

  /// 右侧要留出的宽度；0 表示右上角没有窗口按钮。
  final double reserveRight;

  /// 右上角此刻被窗口按钮占着的宽度。
  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WindowButtonsInset>()?.reserveRight ??
      0;

  @override
  bool updateShouldNotify(WindowButtonsInset oldWidget) =>
      reserveRight != oldWidget.reserveRight;
}
