import 'package:flutter/material.dart';

/// 全应用统一的动效规范层。
///
/// 这里不发明新的时长／曲线，只是把 Flutter 自带的 Material 3 token
/// （[Durations] 与 [Easing]，由 Material Design token 数据库代码生成）
/// 收拢成一处业务语义命名，让页面里不再出现 `Duration(milliseconds: 180)`
/// 这类随手写的字面量。
///
/// 迁移时按语义就近替换即可：
/// - 50/100/150/200 → short1..short4
/// - 250/300/350/400 → medium1..medium4
/// - 450..600 → long1..long4
/// - 700..1000 → extralong1..extralong4
///
/// 偏离规范的历史值（如 180、170、220、260、320）统一归到最接近的一档，
/// 避免同一个动作在页面间快慢不一。
abstract final class AppMotion {
  // ---- 时长：直接引用官方 token ----

  /// 极短反馈（按压、hover 高亮）：50ms。
  static const Duration instant = Durations.short1;

  /// 短反馈（图标切换、tooltip 淡入）：100ms。
  static const Duration quick = Durations.short2;

  /// 短过渡（控件展开／收起、焦点态）：150ms。
  static const Duration brief = Durations.short3;

  /// 标准过渡（页面内小幅位移、卡片状态变化）：200ms。
  static const Duration standard = Durations.short4;

  /// 中等过渡（面板展开、底部弹层）：250ms。
  static const Duration emphasis = Durations.medium1;

  /// 中长过渡（对话框进出）：300ms。
  static const Duration dialog = Durations.medium2;

  /// 长过渡（整页切换）：400ms。
  static const Duration page = Durations.medium4;

  /// 指针在工具上停稳后再显示提示，避免横扫工具栏时依次弹出。
  static const Duration tooltipDelay = Durations.medium4;

  /// 短提示自动停留时间（超时后优雅收起）。
  static const Duration toastHold = Duration(milliseconds: 1700);

  /// 超长（启动动画、进度扫光）：700ms。
  static const Duration showcase = Durations.extralong1;

  // ---- 曲线：直接引用官方 token ----

  /// 进入屏幕的元素（减速收尾）。
  static const Curve enter = Easing.emphasizedDecelerate;

  /// 离开屏幕的元素（加速离场）。
  static const Curve exit = Easing.emphasizedAccelerate;

  /// 标准缓动，多数过渡的默认选择。
  static const Curve standardCurve = Easing.standard;

  /// 线性，用于连续动画（进度、扫光）。
  static const Curve linear = Easing.linear;

  /// 「减速收尾」的通用替代：进入视野、位移到位、淡入。
  ///
  /// 对应 `Curves.easeOutCubic`。它不是 M3 token，但全仓有 11 处用它做同类过渡 ——
  /// 收在这里是为了让「进入用哪条曲线」只有一个答案。与 [enter] 的分工：
  /// [enter] 用于整块界面进出（强调减速），[settle] 用于控件级的小幅过渡，
  /// 两者数值不同（emphasizedDecelerate 的起始斜率更缓），别混用。
  static const Curve settle = Curves.easeOutCubic;

  /// 配合 [settle] 的反向曲线：退出视野、收起。
  static const Curve unsettle = Curves.easeInCubic;

  /// 丝滑流体曲线（EaseOutExpo，Linear / macOS 桌面手感）：0 延迟起手、冰面滑行般柔和刹停，绝对零过冲。
  static const Curve glide = Cubic(0.16, 1.0, 0.30, 1.0);

  /// 温润柔滑曲线（EaseOutQuint）：从容浮现、柱状图舒展、卡片与弹窗的丝绸收尾，绝对零过冲。
  static const Curve silk = Cubic(0.22, 1.0, 0.36, 1.0);

  /// 利落退场曲线：用于弹窗、Toast 与提示的干脆消散。
  static const Curve crispExit = Cubic(0.40, 0.0, 1.0, 1.0);
}

/// 判断是否应当播放动画：系统「减少动画」或祖先 [TickerMode] 关闭时跳过。
///
/// 与 `MediaQuery.disableAnimationsOf` + `TickerMode.valuesOf` 一致，
/// 收在一处是为了避免各处写法不一。
bool motionEnabledOf(BuildContext context) =>
    !MediaQuery.disableAnimationsOf(context) &&
    TickerMode.valuesOf(context).enabled;

/// 按 [enabled] 返回时长；关闭动效时归零，控件直接跳到终态。
Duration motionDuration(BuildContext context, Duration duration) =>
    motionEnabledOf(context) ? duration : Duration.zero;

/// 顶部主导航 6 项的切换方向记录。
///
/// 顶栏从左到右依次为「主页 / 新番 / 里番 / 泡面番 / 阅读 / 签到」。
/// 记录最近一次由顶栏触发的切换方向（`+1` 向右、`-1` 向左、`0` 非水平切换），
/// 让外壳分栏、分类页互切与跨路由转场都能朝同一方向轻柔滑入。
abstract final class TopNavTransition {
  static int _direction = 0;

  /// 最近一次顶部导航切换的方向：`+1` 表示向右切换，`-1` 表示向左切换，`0` 表示无水平方向。
  static int get direction => _direction;

  /// 把路由 URI 映射为顶部导航栏从左到右的视觉序号，不属于顶栏项时返回 null。
  static int? visualOrderOf(Uri? uri) {
    if (uri == null) return null;
    final path = uri.path;
    if (path == '/' || path.isEmpty) return 0;
    if (path == '/category/previews') return 1;
    if (path == '/category/hentai') return 2;
    if (path == '/category/short') return 3;
    if (path == '/search') {
      final genre = uri.queryParameters['genre'] ?? '';
      if (genre == '新番預告' || genre == '新番预告') return 1;
      if (genre == '里番' || genre == '裏番') return 2;
      if (genre == '泡面番' || genre == '泡麵番') return 3;
      return null;
    }
    if (path == '/reading') return 4;
    if (path == '/check-in') return 5;
    return null;
  }

  /// 把主导航壳分支序号映射为界面从左到右的视觉序号。
  ///
  /// 顶栏 6 项位于左中区（0..5），右侧下载按钮与头像菜单入口位于右区（6..8），
  /// 任意两个分支互切都按真实空间左右位置推导滑入方向。
  static int branchVisualOrder(int branchIndex) => switch (branchIndex) {
    0 => 0, // 主页
    6 => 1, // 新番
    7 => 2, // 里番
    8 => 3, // 泡面番
    4 => 4, // 阅读
    5 => 5, // 签到
    2 => 6, // 下载缓存（顶栏右侧图标）
    1 => 7, // 我的清单（右侧账号入口）
    9 => 7, // 我的页（右侧头像菜单）
    3 => 8, // 设置（右侧头像菜单）
    _ => branchIndex,
  };

  /// 根据起止分支号推导视觉切换方向：`+1` 向右、`-1` 向左、`0` 相同。
  static int directionBetweenBranches(int from, int to) {
    if (from == to) return 0;
    final fromOrder = branchVisualOrder(from);
    final toOrder = branchVisualOrder(to);
    if (fromOrder == toOrder) return 0;
    return toOrder > fromOrder ? 1 : -1;
  }

  /// 在顶部导航点击跳转前登记起止页面方向。
  static void noteNavigation({required Uri? from, required Uri? to}) {
    final fromOrder = visualOrderOf(from);
    final toOrder = visualOrderOf(to);
    if (fromOrder == null || toOrder == null || fromOrder == toOrder) {
      _direction = 0;
      return;
    }
    _direction = toOrder > fromOrder ? 1 : -1;
  }

  /// 清除记录的方向，避免后续非顶栏跳转误用水平位移。
  static void reset() => _direction = 0;
}
