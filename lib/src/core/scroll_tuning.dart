import 'dart:io' show Platform;

import 'package:flutter/gestures.dart' show DragStartBehavior;

/// 滚动手感的调节开关。
///
/// 桌面默认用 `DragStartBehavior.start`：鼠标要先拖过一段手势阈值，
/// 这段位移不会转成滚动，而且识别出来还有几毫秒延迟。
/// 滚动探针实测这一段是 6 逻辑像素加 5ms，每拖一次、每次反向都要重付一次。
/// 所以默认改用 `down`：从按下点开始算位移，起步迟滞归零。
/// 想回到系统默认（`start`）就设环境变量 `HAN1ME_SCROLL_FIX=0`。
abstract final class ScrollTuning {
  static final bool fix = Platform.environment['HAN1ME_SCROLL_FIX'] != '0';

  /// 主滚动视图统一用这个，免得各页面各写一份。
  static DragStartBehavior get dragStartBehavior =>
      fix ? DragStartBehavior.down : DragStartBehavior.start;
}