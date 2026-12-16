import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'window_chrome.dart';

/// 标记与标题栏重叠的输入区，让拖选和双击选词留在输入框里。
class WindowDragExclusion extends MetaData {
  const WindowDragExclusion({super.key, required super.child})
    : super(metaData: WindowDragExclusion);
}

/// 顶部的拖拽带：拖窗口 + 双击最大化，但**不抢下面控件的点击**。
///
/// ## 为什么不用 GestureDetector
///
/// 这条带子通常与顶部导航栏等高、位置也在最上面，会盖住 logo、页签、搜索框、
/// 下载与头像（或播放窗口标题栏里那一排按钮）。
/// `GestureDetector` 的两个识别器都会干扰下面的点击：
///
/// - `PanGestureRecognizer` 先进竞技场，鼠标移动 1px 就赢。
///   下面控件的 tap 被判 rejected —— 用户看到的就是「点不动，要点几次」。
/// - `DoubleTapGestureRecognizer` 会 `hold` 住指针 300ms 等第二击，单击至少慢 300ms。
///   300ms 内再点一次就判成双击，触发的是最大化而不是用户想点的按钮。
///
/// [Listener] 不进手势竞技场：这里自己看指针事件，**只有真的拖动或双击**才动作。
///
/// 代价是竞技场原本附带的保护也没了，得自己补回来：
///
/// - 点在带子里的控件上时，事件照样传到这里。不认出来的话，快速连点两个导航项
///   会被判成双击、窗口突然最大化。
/// - 双击要两次落在同一处、间隔在时限内，和 [DoubleTapGestureRecognizer] 一个口径。
class DragBand extends StatefulWidget {
  const DragBand({
    super.key,
    required this.height,
    required this.child,
    this.onDoubleTap,
  });

  final double height;
  final Widget child;

  /// 双击时的动作。留空用 [WindowChrome.toggleMaximize]。
  ///
  /// 播放窗口标题栏要传自己的：它在最大化后还要把 `_maximized` 同步回本地状态。
  /// 见 `play_window_title_bar.dart` 的 `_toggleMaximize`。
  final VoidCallback? onDoubleTap;

  @override
  State<DragBand> createState() => _DragBandState();
}

class _DragBandState extends State<DragBand> {
  /// 指针按下后移动超过这个距离才算拖动，低于它只是手抖。
  static const double _dragSlop = 4;

  /// 带子自己那层 Listener，做命中测试时用来认出「已经走到带子自己」。
  final _bandKey = GlobalKey();

  Offset? _downAt;
  bool _dragging = false;

  /// 这次按下落在带子里的控件上（按钮、导航项）：控件自己会响应点击，
  /// 带子不把这次点击算进去。
  bool _downOnControl = false;

  /// 上一次点在带子空白处的松手时刻与位置，构成一次双击的依据。
  Duration? _lastTapAt;
  Offset? _lastTapPosition;

  // 主窗口的拖拽带和导航是 Stack 里的兄弟节点，只检查带子自身会漏掉下面的输入框。
  bool _excluded(PointerEvent event) {
    final hit = HitTestResult();
    RendererBinding.instance.hitTestInView(hit, event.position, event.viewId);
    return hit.path.any((entry) {
      final target = entry.target;
      return target is RenderMetaData && target.metaData == WindowDragExclusion;
    });
  }

  /// [event] 是否落在带子里的控件上。
  bool _landsOnControl(PointerEvent event) {
    final band = _bandKey.currentContext?.findRenderObject();
    if (band is! RenderBox || !band.hasSize) return false;
    final result = BoxHitTestResult();
    band.hitTest(result, position: event.localPosition);
    // 命中路径由深到浅：走到带子自己之前，只要出现一个响应指针的对象就是点在控件上。
    for (final entry in result.path) {
      if (identical(entry.target, band)) return false;
      if (entry.target is RenderPointerListener) return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: widget.height,
    child: Listener(
      key: _bandKey,
      // translucent：自己收到事件，同时不挡住下面的控件参与命中测试。
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        if (_excluded(event)) {
          _downAt = null;
          _lastTapAt = null;
          _lastTapPosition = null;
          return;
        }
        _downAt = event.position;
        _dragging = false;
        _downOnControl = _landsOnControl(event);
      },
      onPointerMove: (event) {
        final down = _downAt;
        if (down == null || _dragging) return;
        if ((event.position - down).distance < _dragSlop) return;
        _dragging = true;
        WindowChrome.startDragging();
      },
      onPointerUp: (event) {
        if (_downAt == null) return;
        // 没有拖动过才算一次点击；拖动之后松手不该再触发双击最大化。
        if (_dragging || _downOnControl) {
          // 拖动与点在控件上都会打断双击，和竞技场里内层 tap 赢了之后外层双击被拒一致。
          _lastTapAt = null;
          _lastTapPosition = null;
        } else {
          final lastAt = _lastTapAt;
          final lastPosition = _lastTapPosition;
          final isDoubleTap =
              lastAt != null &&
              lastPosition != null &&
              event.timeStamp - lastAt < kDoubleTapTimeout &&
              (event.position - lastPosition).distance <= kDoubleTapSlop;
          if (isDoubleTap) {
            (widget.onDoubleTap ?? WindowChrome.toggleMaximize)();
            _lastTapAt = null;
            _lastTapPosition = null;
          } else {
            _lastTapAt = event.timeStamp;
            _lastTapPosition = event.position;
          }
        }
        _downAt = null;
        _dragging = false;
        _downOnControl = false;
      },
      onPointerCancel: (_) {
        _downAt = null;
        _dragging = false;
        _downOnControl = false;
      },
      child: widget.child,
    ),
  );
}
