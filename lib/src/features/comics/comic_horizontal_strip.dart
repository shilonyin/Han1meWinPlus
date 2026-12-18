import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../core/app_motion.dart';
import '../../core/app_scroll_behavior.dart';

// 鼠标快速拖动时 Windows 上报的末段速度很大，放开后应停在指针拖到的位置。
// 只移除鼠标甩动，触控板、触屏和滚轮沿用各自的滚动行为。
class _StripScrollBehavior extends AppScrollBehavior {
  const _StripScrollBehavior();

  @override
  GestureVelocityTrackerBuilder velocityTrackerBuilder(BuildContext context) {
    final defaultTracker = super.velocityTrackerBuilder(context);
    return (event) => event.kind == PointerDeviceKind.mouse
        ? _MouseDragTracker()
        : defaultTracker(event);
  }
}

class _MouseDragTracker extends VelocityTracker {
  _MouseDragTracker() : super.withKind(PointerDeviceKind.mouse);

  @override
  VelocityEstimate? getVelocityEstimate() => null;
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

  void _wheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent ||
        event.scrollDelta.dy == 0 ||
        event.scrollDelta.dx.abs() > event.scrollDelta.dy.abs()) {
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      final target = ((_wheelTarget ?? position.pixels) + event.scrollDelta.dy)
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      if (target == position.pixels &&
          event.scrollDelta.dy > 0 &&
          position.extentAfter < 1 &&
          _visible == widget.pageCount - 1) {
        widget.onEnd();
        return;
      }
      final duration = motionDuration(context, AppMotion.brief);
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
                physics: const ClampingScrollPhysics(),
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
        );
      },
    );
  }
}
