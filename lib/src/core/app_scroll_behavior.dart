import 'dart:ui';

import 'package:flutter/material.dart';

/// 全局滚动行为：启用桌面端悬停渐显极细滚动条，并保留鼠标与触控板拖动。
///
/// 具体外观由 `appTheme` 中的 `scrollbarTheme` 统一为 6px 极细圆角半透明指示条，
/// 不常驻占位；个别不需要滚动条的局部区域（例如设置页左栏）通过局部
/// `ScrollConfiguration(...copyWith(scrollbars: false))` 关闭。
class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
    ...super.dragDevices,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
  };
}
