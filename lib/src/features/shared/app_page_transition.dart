import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/app_motion.dart';

/// 全站统一的页面与内容切换过渡规范。
///
/// 主导航壳分栏互切、全局路由进出、页面内部 Tab／模式／面板切换全部复用
/// 同一组时长、缓动曲线与轻移幅度，让整套应用的转场手感一致且克制。
abstract final class AppPageTransition {
  /// 统一过渡时长（250ms）。
  static const Duration duration = AppMotion.emphasis;

  /// 进场减速收尾曲线。
  static const Curve enterCurve = AppMotion.settle;

  /// 退场加速离场曲线。
  static const Curve exitCurve = AppMotion.unsettle;

  /// 水平方向进场轻移比例（占视口宽度 2.4%）。
  static const double horizontalEnterSlide = 0.024;

  /// 水平方向退场轻移比例（占视口宽度 1.6%）。
  static const double horizontalExitSlide = 0.016;

  /// 垂直方向进场轻移比例（占视口高度 1.8%）。
  static const double verticalEnterSlide = 0.018;

  /// 垂直方向退场轻移比例（占视口高度 1.2%）。
  static const double verticalExitSlide = 0.012;

  /// 交叉过渡时退场页淡净的归一化时间点（前 36% 利落退清，消除双影叠字）。
  static const double exitFadeEnd = 0.36;

  /// 交叉过渡时进场页开始浮现的归一化时间点（紧接旧页尾声，兼顾防闪空底与画面通透）。
  static const double enterFadeStart = 0.22;

  /// 按方向与轴向构造进场起始偏移。
  static Offset enterOffset({required int direction, Axis axis = Axis.horizontal}) {
    final sign = direction == 0 ? 1.0 : direction.sign.toDouble();
    return axis == Axis.horizontal
        ? Offset(sign * horizontalEnterSlide, 0)
        : Offset(0, sign * verticalEnterSlide);
  }

  /// 按方向与轴向构造退场终止偏移。
  static Offset exitOffset({required int direction, Axis axis = Axis.horizontal}) {
    final sign = direction == 0 ? 1.0 : direction.sign.toDouble();
    return axis == Axis.horizontal
        ? Offset(-sign * horizontalExitSlide, 0)
        : Offset(0, -sign * verticalExitSlide);
  }
}

/// 由主导航壳向下传递的顶部让位上下文。
///
/// [AnimatedBranchContainer] 读取该上下文为每个常驻分支各自独立保留顶部让位：
/// 从全屏 Hero 分支（主页／新番／里番／泡面番／阅读）切到让位分支（签到／缓存／
/// 设置／清单）时，退场与进场分支各守各自高度，不产生 64px 整体跳位。
class ShellLayoutScope extends InheritedWidget {
  const ShellLayoutScope({
    super.key,
    required this.applyTopInset,
    required this.navBarHeight,
    required this.comicMode,
    required this.currentPath,
    required super.child,
  });

  /// 宽屏且非漫画模式时由分支容器逐分支计算顶部让位。
  final bool applyTopInset;

  /// 顶部导航栏高度。
  final double navBarHeight;

  /// 是否处于漫画模式。
  final bool comicMode;

  /// 当前路由 path，用于判断当前分支是否全屏铺满。
  final String? currentPath;

  static ShellLayoutScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ShellLayoutScope>();

  @override
  bool updateShouldNotify(covariant ShellLayoutScope oldWidget) =>
      applyTopInset != oldWidget.applyTopInset ||
      navBarHeight != oldWidget.navBarHeight ||
      comicMode != oldWidget.comicMode ||
      currentPath != oldWidget.currentPath;
}

/// 全分支懒激活、永久保活且支持真实交叉过渡的主导航容器。
///
/// 用于 `StatefulShellRoute(navigatorContainerBuilder: ...)` 替代默认的
/// `IndexedStack`：
/// 1. 懒激活：仅在首次切到某分支时挂载，冷启动不提前创建未访问页面。
/// 2. 永久保活：激活过的分支保持固定槽位与同构子树，往返切换不重建 State、
///    不重发首屏请求、完整保留滚动位置与页内筛选状态。
/// 3. 零闪空底：切换时旧分支留在底层反向轻退淡出，新分支顺视觉方向轻滑淡入，
///    消除 `IndexedStack` 瞬切叠加外层淡入造成的空底闪屏感。
/// 4. 后台零开销：非活跃且未在退场的分支通过 `Offstage(true)` 与
///    `TickerMode(false)` 暂停绘制和动画。
class AnimatedBranchContainer extends StatefulWidget {
  const AnimatedBranchContainer({
    super.key,
    required this.navigationShell,
    required this.children,
    required this.isFullBleed,
  });

  final StatefulNavigationShell navigationShell;
  final List<Widget> children;

  /// 判断某分支在给定路径下是否铺满到窗口顶端（不让出顶栏高度）。
  final bool Function({
    required String? path,
    required int branchIndex,
    required bool comicMode,
  }) isFullBleed;

  @override
  State<AnimatedBranchContainer> createState() =>
      _AnimatedBranchContainerState();
}

class _AnimatedBranchContainerState extends State<AnimatedBranchContainer>
    with SingleTickerProviderStateMixin {
  static const Animation<Offset> _zeroOffset =
      AlwaysStoppedAnimation<Offset>(Offset.zero);

  late int _currentIndex;
  int? _previousIndex;
  int _direction = 0;

  /// 已访问过的分支下标集合；首次访问后即常驻保活。
  late final Set<int> _activated;

  /// 各分支最近一次激活时的满屏标记，供退场期间锁定顶部让位不跳变。
  final Map<int, bool> _branchFullBleed = <int, bool>{};

  late final AnimationController _controller;
  late final Animation<double> _enterOpacity;
  late final Animation<double> _exitOpacity;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.navigationShell.currentIndex;
    _activated = <int>{_currentIndex};
    _controller = AnimationController(
      vsync: this,
      duration: AppPageTransition.duration,
      value: 1,
    )..addStatusListener(_onAnimationStatus);
    _enterOpacity = CurveTween(
      curve: const Interval(
        AppPageTransition.enterFadeStart,
        1,
        curve: AppPageTransition.enterCurve,
      ),
    ).animate(_controller);
    // 退场使用先快后缓曲线在前 36% 利落退净，避免与进场页产生长时间叠字重影。
    _exitOpacity = Tween<double>(begin: 1, end: 0).animate(
      CurveTween(
        curve: const Interval(
          0,
          AppPageTransition.exitFadeEnd,
          curve: AppPageTransition.enterCurve,
        ),
      ).animate(_controller),
    );
  }

  void _onAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _previousIndex != null) {
      setState(() => _previousIndex = null);
    }
  }

  @override
  void didUpdateWidget(covariant AnimatedBranchContainer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextIndex = widget.navigationShell.currentIndex;
    if (nextIndex == _currentIndex) return;
    final fromIndex = _currentIndex;
    _activated.add(nextIndex);
    _currentIndex = nextIndex;
    _direction = TopNavTransition.directionBetweenBranches(
      fromIndex,
      nextIndex,
    );
    final duration = motionDuration(context, AppPageTransition.duration);
    if (duration == Duration.zero) {
      _previousIndex = null;
      _controller.value = 1;
    } else {
      _previousIndex = fromIndex;
      _controller.duration = duration;
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_onAnimationStatus);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = ShellLayoutScope.maybeOf(context);
    final applyTopInset = scope?.applyTopInset ?? false;
    final navBarHeight = scope?.navBarHeight ?? 0.0;
    final comicMode = scope?.comicMode ?? false;
    final currentPath = scope?.currentPath;

    // 实时记录当前分支的满屏状态；退场分支沿用缓存值，避免跨类型切换时跳位 64px。
    final currentFullBleed = widget.isFullBleed(
      path: currentPath,
      branchIndex: _currentIndex,
      comicMode: comicMode,
    );
    _branchFullBleed[_currentIndex] = currentFullBleed;

    final isAnimating = _previousIndex != null && _controller.isAnimating;
    final enterSlide = Tween<Offset>(
      begin: AppPageTransition.enterOffset(direction: _direction),
      end: Offset.zero,
    ).animate(
      CurveTween(curve: AppPageTransition.enterCurve).animate(_controller),
    );
    final exitSlide = Tween<Offset>(
      begin: Offset.zero,
      end: AppPageTransition.exitOffset(direction: _direction),
    ).animate(
      CurveTween(curve: AppPageTransition.exitCurve).animate(_controller),
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        for (var i = 0; i < widget.children.length; i++)
          _buildBranchSlot(
            index: i,
            child: widget.children[i],
            isAnimating: isAnimating,
            applyTopInset: applyTopInset,
            navBarHeight: navBarHeight,
            enterSlide: enterSlide,
            exitSlide: exitSlide,
          ),
      ],
    );
  }

  Widget _buildBranchSlot({
    required int index,
    required Widget child,
    required bool isAnimating,
    required bool applyTopInset,
    required double navBarHeight,
    required Animation<Offset> enterSlide,
    required Animation<Offset> exitSlide,
  }) {
    if (!_activated.contains(index)) {
      return KeyedSubtree(
        key: ValueKey<int>(index),
        child: const SizedBox.shrink(),
      );
    }
    final isCurrent = index == _currentIndex;
    final isLeaving = isAnimating && index == _previousIndex;
    final isOffstage = !isCurrent && !isLeaving;

    final Animation<double> opacity;
    final Animation<Offset> slide;
    if (isCurrent) {
      opacity = isAnimating ? _enterOpacity : kAlwaysCompleteAnimation;
      slide = isAnimating ? enterSlide : _zeroOffset;
    } else if (isLeaving) {
      opacity = _exitOpacity;
      slide = exitSlide;
    } else {
      opacity = kAlwaysDismissedAnimation;
      slide = _zeroOffset;
    }

    final fullBleed = _branchFullBleed[index] ?? false;
    final topInset = applyTopInset && !fullBleed ? navBarHeight : 0.0;

    // 激活后的分支始终维持完全同构的嵌套层级，避免动效结束时重建分支子树。
    return KeyedSubtree(
      key: ValueKey<int>(index),
      child: Offstage(
        offstage: isOffstage,
        child: IgnorePointer(
          ignoring: !isCurrent,
          child: FadeTransition(
            opacity: opacity,
            child: SlideTransition(
              position: slide,
              child: TickerMode(
                enabled: isCurrent,
                child: Padding(
                  padding: EdgeInsets.only(top: topInset),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 全站统一的页面内部内容切换器（Tab／模式／左右分栏面板）。
///
/// 复用 [AppPageTransition] 的时长、曲线与方向轻移幅度：
/// 进场内容沿切换方向柔和滑入淡入，退场内容反向轻退淡出并自动屏蔽点击；
/// 系统开启「减少动画」时时长自动归零，首帧直接就位。
class AppContentSwitcher extends StatelessWidget {
  const AppContentSwitcher({
    super.key,
    required this.child,
    this.direction = 0,
    this.axis = Axis.horizontal,
    this.expand = true,
    this.duration = AppPageTransition.duration,
  });

  /// 带明确 [Key] 的当前视图内容。
  final Widget child;

  /// 切换方向：`+1` 正向（向右或向下），`-1` 反向（向左或向上），`0` 轻柔淡切。
  final int direction;

  /// 滑动轴向：横向 Tab／模式用水平，纵向侧栏面板（如设置页）用垂直。
  final Axis axis;

  /// 是否在 Stack 内强制撑满父级约束；在滚动列表或自适应高度区传 false。
  final bool expand;

  /// 切换时长，默认使用全站统一的 [AppPageTransition.duration]。
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final effectiveDuration = motionDuration(context, duration);
    final enterBegin = direction == 0
        ? const Offset(0, AppPageTransition.verticalEnterSlide)
        : AppPageTransition.enterOffset(direction: direction, axis: axis);
    final exitEnd = direction == 0
        ? const Offset(0, -AppPageTransition.verticalExitSlide)
        : AppPageTransition.exitOffset(direction: direction, axis: axis);
    final targetKey = child.key;

    return AnimatedSwitcher(
      duration: effectiveDuration,
      reverseDuration: effectiveDuration,
      switchInCurve: AppMotion.linear,
      switchOutCurve: AppMotion.linear,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        fit: expand ? StackFit.expand : StackFit.loose,
        alignment: expand ? AlignmentDirectional.topStart : Alignment.topCenter,
        children: [
          ...previousChildren,
          if (currentChild != null) currentChild,
        ],
      ),
      transitionBuilder: (current, animation) {
        final isEntering = current.key == targetKey;
        // 与主导航分支容器保持完全一致的时序：退场前 36% 利落退清，进场自 22% 起顺滑浮现，
        // 避免新旧内容长时间半透明重叠产生叠字。
        final opacity = isEntering
            ? CurveTween(
                curve: const Interval(
                  AppPageTransition.enterFadeStart,
                  1,
                  curve: AppPageTransition.enterCurve,
                ),
              ).animate(animation)
            : CurveTween(
                curve: const Interval(
                  1 - AppPageTransition.exitFadeEnd,
                  1,
                  curve: AppPageTransition.exitCurve,
                ),
              ).animate(animation);
        final slide = Tween<Offset>(
          begin: isEntering ? enterBegin : exitEnd,
          end: Offset.zero,
        ).animate(
          CurveTween(
            curve: isEntering
                ? AppPageTransition.enterCurve
                : AppPageTransition.exitCurve,
          ).animate(animation),
        );
        return IgnorePointer(
          ignoring: !isEntering,
          child: FadeTransition(
            opacity: opacity,
            child: SlideTransition(
              position: slide,
              child: current,
            ),
          ),
        );
      },
      child: child,
    );
  }
}

/// 用于 `CustomScrollView` 中 Sliver 级页签切换的统一柔和淡入包装器。
///
/// Box 级的 [AppContentSwitcher] 无法直接包裹 Sliver；本组件在 [transitionKey]
/// 变化时使用全站统一的 [AppPageTransition.duration] 与 [AppPageTransition.enterCurve]
/// 驱动 `SliverFadeTransition`，不破坏任何 Sliver 滚动布局约束。
class AppSliverFadeTransition extends StatefulWidget {
  const AppSliverFadeTransition({
    super.key,
    required this.transitionKey,
    required this.sliver,
  });

  /// 变化时触发新一轮柔和淡入的标识键（如当前页签序号）。
  final Object transitionKey;

  /// 被包裹的 Sliver 内容。
  final Widget sliver;

  @override
  State<AppSliverFadeTransition> createState() =>
      _AppSliverFadeTransitionState();
}

class _AppSliverFadeTransitionState extends State<AppSliverFadeTransition>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: AppPageTransition.duration,
      value: 1,
    );
    _opacity = CurveTween(curve: AppPageTransition.enterCurve).animate(
      _controller,
    );
  }

  @override
  void didUpdateWidget(covariant AppSliverFadeTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.transitionKey == oldWidget.transitionKey) return;
    final duration = motionDuration(context, AppPageTransition.duration);
    if (duration == Duration.zero) {
      _controller.value = 1;
    } else {
      _controller.duration = duration;
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SliverFadeTransition(
    opacity: _opacity,
    sliver: widget.sliver,
  );
}

/// 懒激活、永久保活且复用全站统一交叉过渡的多页签／多面板容器。
///
/// 适用于设置页分类面板、下载页多 Tab、阅读器设置 Tab 等固定面板组：
/// 1. 懒构建：仅在首次切到某槽位时调用 [itemBuilder]，不提前构建未访问面板。
/// 2. 永久保活：访问过的面板切走后以 `Offstage(true)` + `TickerMode(false)` 驻留，
///    再次切回时原地恢复滚动位置与输入状态，不重载、不回顶。
/// 3. 统一过渡：与主导航 [AnimatedBranchContainer] 使用完全相同的 250ms 方向微滑与
///    前 36% 利落退场／22% 起顺滑进场曲线，兼容系统「减少动画」模式。
class AppTabStack extends StatefulWidget {
  const AppTabStack({
    super.key,
    required this.index,
    required this.itemCount,
    required this.itemBuilder,
    this.axis = Axis.horizontal,
  });

  /// 当前激活的槽位索引。
  final int index;

  /// 总槽位数。
  final int itemCount;

  /// 懒构建指定槽位的面板内容。
  final IndexedWidgetBuilder itemBuilder;

  /// 切换滑动轴向：横向 Tab 用水平，纵向侧栏面板（如设置页）用垂直。
  final Axis axis;

  @override
  State<AppTabStack> createState() => _AppTabStackState();
}

class _AppTabStackState extends State<AppTabStack>
    with SingleTickerProviderStateMixin {
  static const Animation<Offset> _zeroOffset =
      AlwaysStoppedAnimation<Offset>(Offset.zero);

  late int _currentIndex;
  int? _previousIndex;
  int _direction = 0;
  late final Set<int> _activated;

  late final AnimationController _controller;
  late final Animation<double> _enterOpacity;
  late final Animation<double> _exitOpacity;

  int _safeIndex(int raw, int count) =>
      count <= 0 ? 0 : raw.clamp(0, count - 1);

  @override
  void initState() {
    super.initState();
    _currentIndex = _safeIndex(widget.index, widget.itemCount);
    _activated = widget.itemCount > 0 ? <int>{_currentIndex} : <int>{};
    _controller = AnimationController(
      vsync: this,
      duration: AppPageTransition.duration,
      value: 1,
    )..addStatusListener(_onStatus);
    _enterOpacity = CurveTween(
      curve: const Interval(
        AppPageTransition.enterFadeStart,
        1,
        curve: AppPageTransition.enterCurve,
      ),
    ).animate(_controller);
    _exitOpacity = Tween<double>(begin: 1, end: 0).animate(
      CurveTween(
        curve: const Interval(
          0,
          AppPageTransition.exitFadeEnd,
          curve: AppPageTransition.enterCurve,
        ),
      ).animate(_controller),
    );
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _previousIndex != null) {
      setState(() => _previousIndex = null);
    }
  }

  @override
  void didUpdateWidget(covariant AppTabStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.itemCount != oldWidget.itemCount) {
      _activated.removeWhere((i) => i >= widget.itemCount);
      if (_previousIndex != null && _previousIndex! >= widget.itemCount) {
        _previousIndex = null;
      }
    }
    if (widget.itemCount <= 0) return;
    final nextIndex = _safeIndex(widget.index, widget.itemCount);
    if (nextIndex == _currentIndex) {
      _activated.add(_currentIndex);
      return;
    }
    final fromIndex = _currentIndex;
    _activated.add(nextIndex);
    _currentIndex = nextIndex;
    _direction = nextIndex > fromIndex ? 1 : -1;
    final duration = motionDuration(context, AppPageTransition.duration);
    if (duration == Duration.zero) {
      _previousIndex = null;
      _controller.value = 1;
    } else {
      _previousIndex = fromIndex < widget.itemCount ? fromIndex : null;
      _controller.duration = duration;
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_onStatus);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.itemCount <= 0) return const SizedBox.shrink();
    final isAnimating = _previousIndex != null && _controller.isAnimating;
    final enterSlide = Tween<Offset>(
      begin: AppPageTransition.enterOffset(
        direction: _direction,
        axis: widget.axis,
      ),
      end: Offset.zero,
    ).animate(
      CurveTween(curve: AppPageTransition.enterCurve).animate(_controller),
    );
    final exitSlide = Tween<Offset>(
      begin: Offset.zero,
      end: AppPageTransition.exitOffset(
        direction: _direction,
        axis: widget.axis,
      ),
    ).animate(
      CurveTween(curve: AppPageTransition.exitCurve).animate(_controller),
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        for (var i = 0; i < widget.itemCount; i++)
          _buildSlot(
            context: context,
            index: i,
            isAnimating: isAnimating,
            enterSlide: enterSlide,
            exitSlide: exitSlide,
          ),
      ],
    );
  }

  Widget _buildSlot({
    required BuildContext context,
    required int index,
    required bool isAnimating,
    required Animation<Offset> enterSlide,
    required Animation<Offset> exitSlide,
  }) {
    if (!_activated.contains(index)) {
      return KeyedSubtree(
        key: ValueKey<int>(index),
        child: const SizedBox.shrink(),
      );
    }
    final isCurrent = index == _currentIndex;
    final isLeaving = isAnimating && index == _previousIndex;
    final isOffstage = !isCurrent && !isLeaving;

    final Animation<double> opacity;
    final Animation<Offset> slide;
    if (isCurrent) {
      opacity = isAnimating ? _enterOpacity : kAlwaysCompleteAnimation;
      slide = isAnimating ? enterSlide : _zeroOffset;
    } else if (isLeaving) {
      opacity = _exitOpacity;
      slide = exitSlide;
    } else {
      opacity = kAlwaysDismissedAnimation;
      slide = _zeroOffset;
    }

    return KeyedSubtree(
      key: ValueKey<int>(index),
      child: Offstage(
        offstage: isOffstage,
        child: IgnorePointer(
          ignoring: !isCurrent,
          child: FadeTransition(
            opacity: opacity,
            child: SlideTransition(
              position: slide,
              child: TickerMode(
                enabled: isCurrent,
                child: widget.itemBuilder(context, index),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
