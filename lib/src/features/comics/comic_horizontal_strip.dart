import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

import '../../core/app_motion.dart';
import '../../core/app_scroll_behavior.dart';
import '../../core/scroll_tuning.dart';

/// 横向连续模式专用滚动行为：为鼠标拖动保留平滑、限幅的惯性滑行，
/// 避免此前直接归零导致的「拖一点动一点、松手即死停」生涩手感，
/// 同时抑制 Windows 鼠标偶发瞬时速度毛刺引发的失控甩飞。
class _StripScrollBehavior extends AppScrollBehavior {
  const _StripScrollBehavior();

  @override
  GestureVelocityTrackerBuilder velocityTrackerBuilder(BuildContext context) {
    final defaultTracker = super.velocityTrackerBuilder(context);
    return (event) => event.kind == PointerDeviceKind.mouse
        ? _SmoothMouseVelocityTracker()
        : defaultTracker(event);
  }
}

/// 面向桌面鼠标拖动的平滑速度估算器。
///
/// - 低于 [_minFlingSpeed] 的慢速微调视为精确定位，松手即稳停不乱漂；
/// - 正常至快速拖动施加柔和增益并限幅在 [_maxFlingSpeed] 内，确保松手后自然滑行 1–3 页；
/// - 仅信任采样数充足且有真实位移时间跨度的拖动，过滤瞬时跳点。
class _SmoothMouseVelocityTracker extends VelocityTracker {
  _SmoothMouseVelocityTracker() : super.withKind(PointerDeviceKind.mouse);

  static const double _minFlingSpeed = 120.0;
  static const double _maxFlingSpeed = 4200.0;
  static const double _speedGain = 1.15;

  int _sampleCount = 0;
  Duration? _firstTimestamp;
  Duration? _lastTimestamp;

  @override
  void addPosition(Duration time, Offset position) {
    _sampleCount++;
    _firstTimestamp ??= time;
    _lastTimestamp = time;
    super.addPosition(time, position);
  }

  @override
  VelocityEstimate? getVelocityEstimate() {
    final estimate = super.getVelocityEstimate();
    if (estimate == null) return null;
    final elapsedMs = _firstTimestamp == null || _lastTimestamp == null
        ? 0
        : (_lastTimestamp! - _firstTimestamp!).inMilliseconds;
    // 极短单步脉冲（如无时间跨度的瞬时偏移）不触发误甩动。
    if (_sampleCount < 3 || elapsedMs < 16) return null;
    final vx = estimate.pixelsPerSecond.dx;
    if (vx.abs() < _minFlingSpeed) return null;
    final clampedVx = (vx * _speedGain).clamp(-_maxFlingSpeed, _maxFlingSpeed);
    return VelocityEstimate(
      pixelsPerSecond: Offset(clampedVx.toDouble(), 0),
      confidence: estimate.confidence,
      duration: estimate.duration,
      offset: estimate.offset,
    );
  }
}

/// 横向连续漫画阅读专用惯性物理：降低起步阈值并使用更柔顺的低阻尼滑行衰减，
/// 边界处保持干净贴合不生硬弹跳。
class _HorizontalStripScrollPhysics extends ClampingScrollPhysics {
  const _HorizontalStripScrollPhysics({super.parent});

  /// 桌面横向滑行的摩擦系数（低于默认的 0.135，减速收尾更悠长丝滑）。
  static const double _dragFriction = 0.085;

  @override
  _HorizontalStripScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      _HorizontalStripScrollPhysics(parent: buildParent(ancestor));

  @override
  double get minFlingVelocity => 120.0;

  @override
  double get maxFlingVelocity => 4800.0;

  @override
  double? get dragStartDistanceMotionThreshold => 3.5;

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    final tolerance = toleranceFor(position);
    if (position.outOfRange) {
      return super.createBallisticSimulation(position, velocity);
    }
    if (velocity.abs() < tolerance.velocity ||
        (velocity > 0.0 && position.pixels >= position.maxScrollExtent) ||
        (velocity < 0.0 && position.pixels <= position.minScrollExtent)) {
      return null;
    }
    return FrictionSimulation(
      _dragFriction,
      position.pixels,
      velocity,
      tolerance: tolerance,
    );
  }
}

/// 把起始页作为双向列表的原点。前面各页的宽度未知，也能直接恢复到指定页。
class ComicHorizontalStrip extends StatefulWidget {
  const ComicHorizontalStrip({
    super.key,
    required this.pageCount,
    required this.initialPage,
    required this.reverse,
    required this.itemBuilder,
    required this.onPageChanged,
    required this.onEnd,
    this.dragEnabled = true,
  });

  final int pageCount;
  final int initialPage;
  final bool reverse;
  final bool dragEnabled;
  final IndexedWidgetBuilder itemBuilder;
  final ValueChanged<int> onPageChanged;
  final VoidCallback onEnd;

  @override
  State<ComicHorizontalStrip> createState() => _ComicHorizontalStripState();
}

class _ComicHorizontalStripState extends State<ComicHorizontalStrip> {
  final _scroll = ScrollController(keepScrollOffset: false);
  final _center = GlobalKey();
  final _pages = <int, GlobalKey>{};
  late final int _start = widget.initialPage;
  late int _visible = _start;
  bool _scheduled = false;
  bool _dragging = false;
  double? _wheelTarget;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _reportPage() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted || !_scroll.hasClients) return;
      final viewport = context.findRenderObject()! as RenderBox;
      final edge = widget.reverse ? viewport.size.width - 1 : 1.0;
      _pages.removeWhere((_, key) => key.currentContext == null);
      for (final entry in _pages.entries) {
        final box =
            entry.value.currentContext?.findRenderObject() as RenderBox?;
        if (box == null || !box.attached || !box.hasSize) continue;
        final left = box.localToGlobal(Offset.zero, ancestor: viewport).dx;
        if (left <= edge && edge < left + box.size.width) {
          if (_visible != entry.key) {
            _visible = entry.key;
            widget.onPageChanged(_visible);
          }
          break;
        }
      }
    });
  }

  /// 对常见桌面鼠标单格滚轮刻度（40–160px）施加 1.8x 步幅增益，
  /// 触控板微步与大步跳转保持原值，兼顾顺滑翻阅与精确控制。
  static double _scaledWheelDelta(double dy) {
    final abs = dy.abs();
    if (abs >= 40 && abs <= 160) return dy * 1.8;
    return dy;
  }

  void _wheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent ||
        event.scrollDelta.dy == 0 ||
        event.scrollDelta.dx.abs() > event.scrollDelta.dy.abs()) {
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      final step = _scaledWheelDelta(event.scrollDelta.dy);
      final target = ((_wheelTarget ?? position.pixels) + step)
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      if (target == position.pixels &&
          event.scrollDelta.dy > 0 &&
          position.extentAfter < 1 &&
          _visible == widget.pageCount - 1) {
        widget.onEnd();
        return;
      }
      final duration = motionDuration(context, AppMotion.standard);
      if (duration == Duration.zero) {
        _scroll.jumpTo(target);
        return;
      }
      _wheelTarget = target;
      _scroll
          .animateTo(target, duration: duration, curve: AppMotion.settle)
          .whenComplete(() {
            if (_wheelTarget == target) _wheelTarget = null;
          });
    });
  }

  @override
  Widget build(BuildContext context) {
    const behavior = _StripScrollBehavior();
    return LayoutBuilder(
      builder: (context, constraints) {
        Widget page(BuildContext context, int index) {
          final child = widget.itemBuilder(context, index);
          // 最后一页也能滚到阅读起点，避免多个窄页同屏时末页永远无法定位。
          return SizedBox(
            key: _pages.putIfAbsent(index, GlobalKey.new),
            child: index != widget.pageCount - 1
                ? child
                : ConstrainedBox(
                    constraints: BoxConstraints(minWidth: constraints.maxWidth),
                    child: Align(
                      alignment: widget.reverse
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      widthFactor: 1,
                      child: child,
                    ),
                  ),
          );
        }

        return NotificationListener<ScrollNotification>(
          onNotification: (event) {
            if (event is ScrollStartNotification && event.dragDetails != null) {
              _wheelTarget = null;
              if (!_dragging) setState(() => _dragging = true);
            } else if (event is ScrollEndNotification && _dragging) {
              setState(() => _dragging = false);
            }
            if (event is ScrollUpdateNotification ||
                event is ScrollEndNotification) {
              _reportPage();
            }
            if (event is OverscrollNotification &&
                event.overscroll > 0 &&
                _visible == widget.pageCount - 1)
              widget.onEnd();
            return false;
          },
          child: MouseRegion(
            cursor: !widget.dragEnabled
                ? MouseCursor.defer
                : _dragging
                ? SystemMouseCursors.grabbing
                : SystemMouseCursors.grab,
            child: Listener(
              onPointerSignal: _wheel,
              child: ScrollConfiguration(
                behavior: behavior.copyWith(
                  scrollbars: false,
                  dragDevices: widget.dragEnabled
                      ? {...behavior.dragDevices, PointerDeviceKind.mouse}
                      : const <PointerDeviceKind>{},
                ),
                child: CustomScrollView(
                  controller: _scroll,
                  center: _center,
                  scrollDirection: Axis.horizontal,
                  reverse: widget.reverse,
                  dragStartBehavior: ScrollTuning.dragStartBehavior,
                  // 提前预构建左右各 1.5 屏漫画页，快速惯性滑行不卡顿、不闪白。
                  scrollCacheExtent: const ScrollCacheExtent.viewport(1.5),
                  physics: const _HorizontalStripScrollPhysics(),
                  slivers: [
                    if (_start > 0)
                      SliverList.builder(
                        itemCount: _start,
                        itemBuilder: (context, i) =>
                            page(context, _start - 1 - i),
                      ),
                    SliverList.builder(
                      key: _center,
                      itemCount: widget.pageCount - _start,
                      itemBuilder: (context, i) => page(context, _start + i),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
