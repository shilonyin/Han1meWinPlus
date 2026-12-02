import 'dart:io' show Platform;

import 'package:flutter/widgets.dart';

import 'app_logger.dart';

/// 拖拽手感探针：只在环境变量 HAN1ME_SCROLL_PROBE=1 时记录。
///
/// 用来定位「按住内容拖拽时黏手、延迟」这类凭观感说不清的问题。
/// 一次手势记三行：按下到内容真正开始动的迟滞、拖拽帧与惯性帧的分布、松手后的总位移。
/// 迟滞接近一帧（16ms）说明是正常调度；几十毫秒说明手势 slop 吃掉了位移，
/// 零位移帧多说明内容在等布局或等图，不是帧率问题。
abstract final class ScrollProbe {
  static bool get enabled =>
      Platform.environment['HAN1ME_SCROLL_PROBE'] == '1';

  static Stopwatch? _gesture;
  static double _startPixels = 0;
  static int _firstMoveDelayMs = -1;
  static int _dragFrames = 0;
  static int _ballisticFrames = 0;
  static int _zeroDeltaFrames = 0;
  static double _moved = 0;

  /// 只统计拖拽阶段的位移：跟手比不能用总位移，否则惯性段会把比值抬到 2 到 8。
  static double _dragMoved = 0;

  /// 指针自身移动的距离：和内容位移相除就是跟手比，理想值是 1。
  static double _pointerMoved = 0;
  static Offset? _lastPointer;

  /// 挂在 `NotificationListener<ScrollNotification>` 的 onNotification 里。
  static bool handle(ScrollNotification notification) {
    if (!enabled) return false;
    // 只统计最外层滚动：内层网格、横向 rail 的滚动不算。
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification) {
      _gesture = Stopwatch()..start();
      _startPixels = notification.metrics.pixels;
      _firstMoveDelayMs = -1;
      _dragFrames = 0;
      _ballisticFrames = 0;
      _zeroDeltaFrames = 0;
      _moved = 0;
      _dragMoved = 0;
      _pointerMoved = 0;
      _lastPointer = notification.dragDetails?.globalPosition;
      final pos = notification.dragDetails?.globalPosition;
      final posText = pos == null
          ? '-'
          : '${pos.dx.toStringAsFixed(0)},${pos.dy.toStringAsFixed(0)}';
      AppLogger.instance.info(
        '[scroll] start pixels=${_startPixels.toStringAsFixed(1)} pos=$posText 拖拽=${notification.dragDetails != null}',
        tag: 'perf',
      );
    } else if (notification is ScrollUpdateNotification) {
      final elapsed = _gesture?.elapsedMilliseconds ?? 0;
      if (_firstMoveDelayMs < 0) _firstMoveDelayMs = elapsed;
      final delta = notification.scrollDelta ?? 0;
      _moved += delta.abs();
      if (delta == 0) _zeroDeltaFrames++;
      final pointer = notification.dragDetails?.globalPosition;
      if (pointer != null) {
        final last = _lastPointer;
        if (last != null) _pointerMoved += (pointer - last).distance;
        _lastPointer = pointer;
        _dragMoved += delta.abs();
        _dragFrames++;
      } else {
        _ballisticFrames++;
      }
    } else if (notification is ScrollEndNotification) {
      final elapsed = _gesture?.elapsedMilliseconds ?? 0;
      final speed = elapsed > 0 ? (_moved / elapsed).toStringAsFixed(2) : '-';
      final fling = notification.dragDetails?.velocity.pixelsPerSecond.dy;
      AppLogger.instance.info(
        '[scroll] end 总位移=${_moved.toStringAsFixed(0)}px 跟手比=${_pointerMoved > 1 ? (_dragMoved / _pointerMoved).toStringAsFixed(2) : "-"} 耗时=${elapsed}ms 首帧迟滞=${_firstMoveDelayMs}ms 拖拽帧=$_dragFrames 惯性帧=$_ballisticFrames 零位移帧=$_zeroDeltaFrames 平均速度=${speed}px/ms 松手速度=${fling?.toStringAsFixed(0) ?? "-"}px/s',
        tag: 'perf',
      );
      _gesture = null;
    }
    return false;
  }
}