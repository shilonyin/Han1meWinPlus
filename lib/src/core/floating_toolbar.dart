import 'package:flutter/material.dart';

import 'app_motion.dart';

/// 视频页右侧那组「收藏 / 稍后看 / 下载 / 分享」浮动工具栏，以及它随滚动收起的行为。
///
/// ## 为什么自己写
///
/// 原来用的是 `m3e_core` 的 `M3EVerticalFloatingToolbar` 与 `M3EHorizontalFloatingToolbar`，
/// 配套的滚动行为是 `M3EFloatingToolbarScrollBehavior`。
/// m3e 依赖 `material_ui`，而后者只为给 m3e 喂主题就被拉了进来。
/// 控件层统一到 `shadcn_ui` 之后，shadcn 没有浮动工具栏，所以在这里按同样的形态重写一份。
///
/// 外观沿用 m3e 的默认值：容器 64、药丸形、内边距 8、阴影 2，底色 `surfaceContainer`、
/// 前景 `onSurface`。
/// 项目里只用到 `expanded` 与 `content` 两个参数。
/// 展开 / 收起时的阴影过渡与无障碍回调没有用到，这里不还原。
///
/// ## 滚动收起怎么工作
///
/// [M3EFloatingToolbarScrollWrapper] 监听子级滚动视图的滚动通知：
///
/// - 滚动时按滚动增量平移工具栏（[M3EFloatingToolbarState.offset]），滚到底就是收起；
/// - 停止时按速度判定去向 —— 速度够大就顺着方向走完，否则看当前收起比例过没过半，
///   过半就收起、没过半就弹回展开。
///
/// 弹回动画走 [AppMotion] 令牌（`settle` 曲线），系统「减少动画」打开时直接到位。

/// 工具栏的滚动状态：当前平移量、累计滚动量，以及「收起了多少」。
///
/// 三个值都是 [ChangeNotifier]，工具栏自己监听 [offset] 做平移。
class M3EFloatingToolbarState extends ChangeNotifier {
  double _offsetLimit = 0;

  /// 收起时最多平移多少（负数，表示往屏幕外走）。0 表示不收起。
  double get offsetLimit => _offsetLimit;
  set offsetLimit(double value) {
    if (_offsetLimit == value) return;
    _offsetLimit = value;
    // 上限变了，当前值要重新夹一次。
    offset = _offset;
    notifyListeners();
  }

  double _offset = 0;

  /// 当前平移量，夹在 `[offsetLimit, 0]` 之间。
  double get offset => _offset;
  set offset(double value) {
    final coerced = _offsetLimit <= 0
        ? value.clamp(_offsetLimit, 0.0)
        : value.clamp(0.0, _offsetLimit);
    if (_offset == coerced) return;
    _offset = coerced;
    notifyListeners();
  }

  double _contentOffset = 0;

  /// 子级滚动视图累计滚过的距离（只用于诊断，不参与平移）。
  double get contentOffset => _contentOffset;
  set contentOffset(double value) {
    if (_contentOffset == value) return;
    _contentOffset = value;
    notifyListeners();
  }

  /// 收起的比例：0 是完全展开，1 是完全收起。
  double get collapsedFraction => _offsetLimit == 0 ? 0 : _offset / _offsetLimit;
}

/// 工具栏往哪个方向退出屏幕。
enum M3EFloatingToolbarExitDirection { start, end, top, bottom }

/// 把滚动事件接到 [M3EFloatingToolbarState] 上的配置。
class M3EFloatingToolbarScrollBehavior {
  M3EFloatingToolbarScrollBehavior({
    required this.exitDirection,
    required this.state,
  });

  /// 工具栏往哪个方向退出屏幕。
  final M3EFloatingToolbarExitDirection exitDirection;

  /// 被更新的滚动状态。
  final M3EFloatingToolbarState state;

  /// 滚动时工具栏总是收起（项目里只有这一种用法）。
  factory M3EFloatingToolbarScrollBehavior.exitAlways({
    required M3EFloatingToolbarExitDirection exitDirection,
    M3EFloatingToolbarState? state,
  }) => M3EFloatingToolbarScrollBehavior(
    exitDirection: exitDirection,
    state: state ?? M3EFloatingToolbarState(),
  );
}

/// 监听 [child] 的滚动通知，驱动 [behavior] 里的状态让工具栏滑出屏幕。
class M3EFloatingToolbarScrollWrapper extends StatefulWidget {
  const M3EFloatingToolbarScrollWrapper({
    super.key,
    required this.behavior,
    required this.child,
  });

  final M3EFloatingToolbarScrollBehavior behavior;
  final Widget child;

  @override
  State<M3EFloatingToolbarScrollWrapper> createState() =>
      _M3EFloatingToolbarScrollWrapperState();
}

class _M3EFloatingToolbarScrollWrapperState
    extends State<M3EFloatingToolbarScrollWrapper>
    with SingleTickerProviderStateMixin {
  late final AnimationController _settle;
  double _begin = 0;
  double _target = 0;

  @override
  void initState() {
    super.initState();
    _settle = AnimationController(vsync: this, duration: AppMotion.emphasis)
      ..addListener(_applyOffset);
  }

  void _applyOffset() {
    widget.behavior.state.offset = _begin + (_target - _begin) * AppMotion.settle.transform(_settle.value);
  }

  @override
  void didUpdateWidget(M3EFloatingToolbarScrollWrapper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.behavior.state != widget.behavior.state) _settle.stop();
  }

  /// 速度超过这个值就顺着方向走完，不到就看收起比例过半与否。
  static const double _flingVelocity = 150;

  @override
  void dispose() {
    _settle.dispose();
    super.dispose();
  }

  void _settleTo(double velocity) {
    _settle.stop();
    final state = widget.behavior.state;
    if (state.offset == 0 || state.offset == state.offsetLimit) return;

    final target = velocity.abs() > _flingVelocity
        ? (velocity > 0 ? state.offsetLimit : 0.0)
        : (state.collapsedFraction < .5 ? 0.0 : state.offsetLimit);

    // 减少动画：直接到位，不走过渡。
    if (!motionEnabledOf(context)) {
      state.offset = target;
      return;
    }

    _begin = state.offset;
    _target = target;
    _settle.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollNotification>(
    onNotification: (notification) {
      if (notification is ScrollStartNotification) {
        _settle.stop();
      } else if (notification is ScrollUpdateNotification) {
        // 回弹动画进行中时不再跟随滚动，否则两路都在改 offset。
        if (!_settle.isAnimating) {
          final delta = notification.scrollDelta ?? 0;
          if (delta != 0) {
            final state = widget.behavior.state;
            state.contentOffset += delta;
            state.offset -= delta;
          }
        }
      } else if (notification is ScrollEndNotification) {
        _settleTo(notification.dragDetails?.primaryVelocity ?? 0);
      }
      return false;
    },
    child: widget.child,
  );
}

/// 竖排浮动工具栏：一条 64 宽的药丸形容器，内容竖排。
class M3EVerticalFloatingToolbar extends StatelessWidget {
  const M3EVerticalFloatingToolbar({
    super.key,
    required this.expanded,
    required this.content,
  });

  /// 是否展开。收起态（阴影 0）项目里没有用到，这里只影响阴影。
  final bool expanded;
  final Widget content;

  @override
  Widget build(BuildContext context) => _FloatingToolbarShell(
    expanded: expanded,
    width: 64,
    child: Column(mainAxisSize: MainAxisSize.min, children: [content]),
  );
}

/// 横排浮动工具栏：一条 64 高的药丸形容器，内容横排。
class M3EHorizontalFloatingToolbar extends StatelessWidget {
  const M3EHorizontalFloatingToolbar({
    super.key,
    required this.expanded,
    required this.content,
  });

  final bool expanded;
  final Widget content;

  @override
  Widget build(BuildContext context) => _FloatingToolbarShell(
    expanded: expanded,
    height: 64,
    child: Row(mainAxisSize: MainAxisSize.min, children: [content]),
  );
}

/// 两个工具栏共用的容器：尺寸、药丸形、内边距、阴影与配色。
class _FloatingToolbarShell extends StatelessWidget {
  const _FloatingToolbarShell({
    required this.expanded,
    required this.child,
    this.width,
    this.height,
  });

  final bool expanded;
  final Widget child;
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      height: height,
      child: Material(
        color: scheme.surfaceContainer,
        textStyle: TextStyle(color: scheme.onSurface),
        elevation: expanded ? 2 : 0,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: IconTheme.merge(
            data: IconThemeData(color: scheme.onSurface),
            child: Center(child: child),
          ),
        ),
      ),
    );
  }
}
