import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

/// 物理弹簧动效的基础设施。
///
/// ## 为什么需要它
///
/// [AppMotion] 里的时长 + 曲线是「在 X 毫秒内从 A 走到 B」—— 轨迹完全由时长
/// 决定，中途被打断时只能硬切到新轨迹，控件会跳一下。弹簧则由质量、刚度、
/// 阻尼决定轨迹，**能从当前的位移和速度继续**，所以按压中途松手、弹窗展开
/// 到一半被关掉、拖拽释放时都能自然衔接。
///
/// 参数不是拍脑袋定的：每一组都标了来源（iOS 27 实测 / 模拟器实测），
/// 改编自 `prism_ui`（GPL-3.0）的 `lib/motion.dart` 与各组件，
/// 那里每个弹簧都有对应的实测记录。
///
/// ## 什么时候用弹簧、什么时候用时长
///
/// - 位置 / 尺寸 / 圆角这类**会被打断**的变化 → 弹簧。
/// - 淡入淡出这类**纯透明度**过渡 → 时长 + 曲线就够了，
///   透明度没有「过冲」可言（超过 1 会被裁掉）。
///
/// ## 与无障碍开关的关系
///
/// 弹簧是曲线（[Curve]），时长由调用方的 [AnimationController] 决定。
/// 所以「减少动画」打开时仍要走 [motionDuration] 把时长归零 —— 归零后
/// [SpringCurve.transform] 只被取 `t=0` 和 `t=1` 两端，控件直接跳到终态。
/// 这一点和 [AppMotion] 的固定曲线完全一致。

/// 把 [spring] 播放在动画的前 [seconds] 秒，剩余残差线性收尾，
/// 保证曲线**恰好**停在 1 —— 否则弹窗会停在过冲位置、挡住下层点击。
///
/// ```dart
/// AnimationController(duration: Duration(milliseconds: 404), vsync: this)
///   ..forward();
/// final curved = CurvedAnimation(parent: controller, curve: springCurve);
/// ```
class SpringCurve extends Curve {
  SpringCurve(SpringDescription spring, {required this.seconds})
      : _simulation = SpringSimulation(spring, 0, 1, 0);

  /// 弹簧播放在 [seconds] 秒内，之后线性收尾。
  final double seconds;

  final SpringSimulation _simulation;

  /// 弹簧在 [seconds] 时离 1 还差多少 —— 之后用这部分线性补齐。
  late final double _residual = 1 - _simulation.x(seconds);

  @override
  double transformInternal(double t) =>
      _simulation.x(t * seconds) + _residual * t;
}

/// 让 [simulation] 在越过 [end] 时就结束，而不是等它自己停下。
///
/// [AnimationController.animateWith] 遇到「已到终点」就停，
/// 而弹簧会过冲 —— 于是控制器停在 1.03 这类位置，下层的点击被挡住。
/// 包一层后它一越过终点就算完成。
class ArrivingSimulation extends Simulation {
  ArrivingSimulation(this.simulation, {required this.end})
      : _start = simulation.x(0),
        super(tolerance: simulation.tolerance);

  final Simulation simulation;

  /// 目标值：越过它就算完成。
  final double end;

  final double _start;

  @override
  double x(double time) => simulation.x(time);

  @override
  double dx(double time) => simulation.dx(time);

  @override
  bool isDone(double time) =>
      simulation.isDone(time) ||
      (_start != end && (x(time) - end) * (_start - end) <= 0);
}

/// 全应用的弹簧语义令牌。
///
/// 与 [AppMotion] 的分工：[AppMotion] 管**时长**（给 [AnimationController]），
/// 这里管**轨迹**（给 [CurvedAnimation] 的 `curve`）。两者配对使用：
///
/// ```dart
/// final controller = AnimationController(
///   duration: motionDuration(context, AppMotion.dialog),  // 时长
///   vsync: this,
/// );
/// final curved = CurvedAnimation(
///   parent: controller,
///   curve: AppSpring.dialog,                              // 轨迹
/// );
/// ```
///
/// 每组参数的来源写在常量旁的注释里 —— 改参数时先看来源，别把实测值当随手值。
abstract final class AppSpring {
  // ---- 整块界面进出 ----

  /// 页面推入 / 弹出：临界阻尼（不过冲），300ms。
  ///
  /// 来源：iOS 27 实测（模拟器），配 [pageLaunchSpeed] 使用。
  static final Curve page = SpringCurve(
    SpringDescription.withDurationAndBounce(
      duration: const Duration(milliseconds: 300),
    ),
    seconds: 0.3,
  );

  /// 页面弹簧从静止出发时的初速度，是「距离」的多少倍每秒。
  ///
  /// 来源同上：iOS 27 实测为 9 —— 没有这个初速度，页面是「先慢后快」地滑进去，
  /// 而 iOS 是「一开始就冲出去、最后刹住」。
  static const double pageLaunchSpeed = 9.0;

  /// 警告框 / 对话框进出：275ms 的弹簧，总时长 404ms。
  ///
  /// 来源：prism_ui 的 `_alertSpring`。
  static final Curve dialog = SpringCurve(
    SpringDescription.withDurationAndBounce(
      duration: const Duration(milliseconds: 275),
    ),
    seconds: 0.404,
  );

  /// 弹层展开（底部弹层、菜单）：stiffness 400、阻尼比 0.754 —— 略微过冲。
  ///
  /// 来源：iOS 27 实测（prism_ui `.agents/architecture.md` 的 Popup Motion）。
  /// 0.754 的阻尼比意味着会过冲约 2-3% 再回弹，这是「活」的来源；
  /// 临界阻尼（1.0）就只剩顺滑没有弹性。
  static final SpringDescription sheet = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 400,
    ratio: 0.754,
  );

  /// 弹层圆角从胶囊变方：stiffness 324、阻尼比 0.75。
  ///
  /// 来源同 [sheet]。与 [sheet] 错开 [sheetCornerDelay] 使用 ——
  /// 先鼓起来、再把角收方，两个动作错峰才像手在操作。
  static final SpringDescription sheetCorner =
      SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 324,
    ratio: 0.75,
  );

  /// [sheetCorner] 相对 [sheet] 的延迟。
  static const Duration sheetCornerDelay = Duration(milliseconds: 70);

  // ---- 控件级 ----

  /// 按压回弹（按钮、卡片按下后松开）：stiffness 2350、阻尼比 0.95。
  ///
  /// 来源：prism_ui 的 `_markSlide`。刚度很高所以回弹快（不拖泥带水），
  /// 0.95 的阻尼比几乎不过冲 —— 按压反馈要「脆」，过冲会显得廉价。
  static final SpringDescription press = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 2350,
    ratio: 0.95,
  );

  /// 菜单 / 折叠区展开：420ms、带 0.15 的回弹。
  static final SpringDescription unfold =
      SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 420),
    bounce: 0.15,
  );

  /// 菜单 / 折叠区收起：340ms、无回弹。
  ///
  /// 收起要干脆 —— 带过冲的收起会先弹出去一点再回来，看着像 bug。
  static final SpringDescription fold =
      SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 340),
  );

  /// 丝滑流体曲线（零过冲）：0 延迟起手、柔和刹停，终点精确收敛于 1。
  ///
  /// 用于分段滑块、页签指示器、Toast 滑入、菜单展开与对勾显现等高频桌面控件。
  static const Curve snappy = Cubic(0.16, 1.0, 0.30, 1.0);

  /// 克制灵动曲线（零过冲）：略微提前到达、温和舒缓收尾，避免桌面大屏的倒车抖动。
  ///
  /// 用于收藏/点赞微脉冲与打卡反馈等轻量状态强调。
  static const Curve bouncy = Cubic(0.20, 1.0, 0.32, 1.0);

  /// 温润舒展曲线（零过冲）：从容平顺的减速收尾，适合弹窗浮现、柱状图与拖拽落位。
  static const Curve gentle = Cubic(0.22, 1.0, 0.36, 1.0);

  /// 开关圆钮物理阻尼：刚度 520、临界阻尼（ratio 1.0），连续拨动平滑换向且零过冲倒车。
  static final SpringDescription switchThumb =
      SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 520,
    ratio: 1.0,
  );

  /// 分段滑块与浮标位置物理阻尼：刚度 420、临界阻尼（ratio 1.0），平滑跟踪不晃眼。
  static final SpringDescription indicator =
      SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 420,
    ratio: 1.0,
  );
}

/// 把 [controller] 用弹簧推向 [target]，从当前的位移和速度继续。
///
/// 中途改目标不会跳变 —— 这正是弹簧相对「固定时长曲线」的核心优势。
/// 收敛后按 [arrived] 收尾，避免控制器停在过冲位置挡住下层点击。
TickerFuture springTo(
  AnimationController controller,
  double target,
  SpringDescription spring, {
  bool arrived = true,
}) {
  final simulation = SpringSimulation(
    spring,
    controller.value,
    target,
    controller.velocity,
  );
  return controller.animateWith(
    arrived
        ? ArrivingSimulation(simulation, end: target)
        : simulation,
  );
}
