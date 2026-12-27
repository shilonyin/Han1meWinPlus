import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/loading_indicators.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../core/app_design_tokens.dart';
import '../../core/spring_motion.dart';
import '../../../l10n/app_localizations.dart';
import '../../domain/models/check_in.dart';
import '../shared/motion_widgets.dart';
import '../shared/press_scale.dart';
import 'check_in_controller.dart';
import '../../core/app_dialog.dart';
import '../shared/app_page_transition.dart';
import '../shared/app_top_bar.dart';
import '../shared/fade_slide_in.dart';

/// 类型对应的线性图标。
///
/// 原来这里用 emoji 当图标：和全项目统一的
/// `material_symbols_icons` 混在一套界面里，既不是同一套笔画粗细，也没法
/// 跟随文字颜色。换成一套 18px 的单色线性图标，与设置行、日历里的图标一致。
const Map<String, IconData> _typeIcon = {
  'masturbation': Symbols.front_hand_rounded,
  'wetDream': Symbols.bedtime_rounded,
  'sex': Symbols.group_rounded,
  'oral': Symbols.sentiment_satisfied_rounded,
  'other': Symbols.help_outline_rounded,
};

String _typeLabel(AppLocalizations l10n, String id) => switch (id) {
  'masturbation' => l10n.checkInTypeMasturbation,
  'wetDream' => l10n.checkInTypeWetDream,
  'sex' => l10n.checkInTypeSex,
  'oral' => l10n.checkInTypeOral,
  _ => l10n.other,
};

/// 打卡类型分布图表的固定语义色盘（明暗双档，不随单色白色主题褪成灰白）。
Color _typeColorOf(BuildContext context, String id) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return switch (id) {
    'masturbation' => AppDesignTokens.brandHeatOf(context),
    'wetDream' => isDark ? const Color(0xFF9B8AFF) : const Color(0xFF6246EA),
    'sex' => isDark ? const Color(0xFFFF8A5B) : const Color(0xFFD4511E),
    'oral' => isDark ? const Color(0xFF38D3B8) : const Color(0xFF0F8C78),
    _ => isDark ? const Color(0xFFF5BD4F) : const Color(0xFFB87A0B),
  };
}

/// 「冲了么」：纯本地的每日打卡日历（连续签到横幅 + 月历热力图 + 侧栏统计）。
///
/// 视觉按 p_checkin.png 设计稿重做，全部颜色取自 [AppDesignTokens]。
/// 逻辑、数据、路由与原有交互均未改动。
class CheckInPage extends ConsumerWidget {
  const CheckInPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final async = ref.watch(checkInProvider);
    return Scaffold(
      // AppBar 主题本身是透明的（页面底色由 AppShell 的 #F4F4F7 提供），
      // 这里沿用同一个 AppBar，标题字号压到设计稿的 19-20 Bold。
      // 页面不再显示顶栏标题；只保留给窗口按钮（最小化/最大化/关闭）让位的那段高度，
      // 否则内容会顶到按钮下面。
      appBar: AppTopBar(
        automaticallyImplyLeading: false,
        toolbarHeight: 0,
      ),
      body: async.when(
        loading: () => const Center(child: M3EContainedLoadingIndicator()),
        error: (error, _) =>
            Center(
          child: Text(
            l10n.loadFailed('$error'),
            style: TextStyle(color: AppDesignTokens.inkSubtleOf(context)),
          ),
        ),
        data: (state) => LayoutBuilder(
          builder: (context, constraints) {
            final viewHeight = MediaQuery.sizeOf(context).height;
            // 单列时日历靠父高度摊开格子，高度随文字缩放，避免放大后格子被压扁。
            // 上限取视口高，窗口变矮时不让单块内容高过一屏。
            final mainHeight = AppResponsive.scaled(context, 620).clamp(0.0, viewHeight);
            final statsHeight = AppResponsive.scaled(context, 600).clamp(0.0, viewHeight);
            // 侧栏基准宽随文字缩放，放大后统计文字不被挤窄。
            // 主区用 Expanded 吃掉剩余，窗口变宽时不会把侧栏一起拉宽。
            final statsWidth = AppResponsive.scaled(context, 300);
            final main = Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FadeSlideIn(
                  order: 0,
                  child: _TodayCard(state: state),
                ),
                const SizedBox(height: 16),
                // 月历自身返回 Expanded（在 Column 里吃剩余高度）；不能再包一层
                // 普通 widget，否则 Expanded 找不到 flex 父级、整块塌成灰。
                _MonthCalendar(state: state),
              ],
            );
            if (constraints.maxWidth < 900) {
              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                child: Column(
                  children: [
                    SizedBox(height: mainHeight, child: main),
                    const SizedBox(height: 16),
                    SizedBox(height: statsHeight, child: _StatsColumn(state: state)),
                  ],
                ),
              );
            }
            // 影院式大屏：内容限宽居中，不把两栏铺满整块超宽窗口。
            // 以正常窗口下的 1180 宽为设计基准，整块等比缩放到窗口：
            // 固定 1180 设计宽，按可用空间等比缩放并水平垂直居中。
            // 尺寸必须由 LayoutBuilder 显式给出：Scaffold body 给的是 loose 约束，
            // Center/SizedBox.expand 在这种约束下会收缩到子自身宽度并贴左上。
            return SizedBox(
              width: constraints.maxWidth,
              height: constraints.maxHeight,
              child: FittedBox(
                fit: BoxFit.contain,
                alignment: Alignment.center,
                child: SizedBox(
                width: AppDesignTokens.checkInDesignWidth,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 10, 24, 20),
                  child: Stack(
                    children: [
                      // 左栏决定 Stack 的高度；右栏只占位，不参与定高（GridView 没有可靠固有高度）。
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: main),
                          const SizedBox(width: 16),
                          SizedBox(width: statsWidth),
                        ],
                      ),
                      // 标题留在右栏顶部。
                      Positioned(
                        top: 0,
                        right: 0,
                        width: statsWidth,
                        // 与 _TodayCard 的 height 一致，标题底边才和今日卡底边齐。
                        height: 78,
                        child: Align(
                          alignment: Alignment.bottomLeft,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                l10n.checkInHeaderTitle,
                                style: TextStyle(
                                  fontSize: 28,
                                  fontWeight: FontWeight.w700,
                                  color: AppDesignTokens.inkOf(context),
                                ),
                              ),
                              Text(
                                l10n.checkInHeaderSubtitle,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w400,
                                  color: AppDesignTokens.inkMutedOf(context),
                                ),
                              ),
                            ],
                          ),
                        ),
                        ),
                      ),
                      // 四张统计卡整体贴底，底部与日历齐平。
                      Positioned(
                        top: 0,
                        bottom: 0,
                        right: 0,
                        width: statsWidth,
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: FadeSlideIn(
                            order: 2,
                            child: _StatsColumn(state: state),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 今日打卡条使用浅粉底，与下方白色日历形成两个层级。
class _TodayCard extends ConsumerWidget {
  const _TodayCard({required this.state});

  final CheckInState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final today = DateTime.now();
    final count = state.todayCount;
    final isMaxed = count >= maxCheckInsPerDay;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = AppDesignTokens.accentOf(context);
    final heat = AppDesignTokens.brandHeatOf(context);
    return Container(
      height: 78,
      decoration: BoxDecoration(
        color: heat.withValues(alpha: isDark ? .14 : .10),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(
          color: heat.withValues(alpha: isDark ? .26 : .22),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.checkInDateLabel('${today.month}/${today.day}'),
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: heat,
                  ),
                ),
                const SizedBox(height: 4),
                RollingNumber(
                  text: l10n.checkInTimes(count),
                  style: TextStyle(
                    fontSize: 12,
                    color: AppDesignTokens.inkSubtleOf(context),
                  ),
                ),
              ],
            ),
          ),
          if (count > 0)
            PressScale(
              child: TextButton(
                onPressed: () =>
                    ref.read(checkInProvider.notifier).clearDate(today),
                child: Text(
                  l10n.clear,
                  style: TextStyle(
                    fontSize: 12,
                    color: heat,
                  ),
                ),
              ),
            ),
          PressScale(
            child: FilledButton(
              onPressed: isMaxed
                  ? null
                  : () => _addCheckIn(context, ref, today),
              style: FilledButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: AppDesignTokens.onAccentOf(context),
                minimumSize: const Size(104, 34),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                textStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: Text(l10n.checkInNow),
            ),
          ),
        ],
      ),
    );
  }
}

/// 大日历卡片包含月份导航、星期和日期。
/// 日期格铺满七列，打卡次数直接显示在日期下方。
/// 两次及以上使用品红底，一次使用浅粉底。
class _MonthCalendar extends ConsumerStatefulWidget {
  const _MonthCalendar({required this.state});

  final CheckInState state;

  @override
  ConsumerState<_MonthCalendar> createState() => _MonthCalendarState();
}

class _MonthCalendarState extends ConsumerState<_MonthCalendar> {
  late DateTime _lastMonth = widget.state.month;
  int _monthDirection = 0;

  @override
  void didUpdateWidget(covariant _MonthCalendar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.state.month;
    if (next.year != _lastMonth.year || next.month != _lastMonth.month) {
      final prevOrdinal = _lastMonth.year * 12 + _lastMonth.month;
      final nextOrdinal = next.year * 12 + next.month;
      _monthDirection = nextOrdinal > prevOrdinal ? 1 : -1;
      _lastMonth = next;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final material = MaterialLocalizations.of(context);
    final month = state.month;
    final firstDay = DateTime(month.year, month.month, 1);
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final firstDayOfWeek = material.firstDayOfWeekIndex;
    // DateTime.weekday 是 1..7（周一..周日），换算成「周日=0」的下标后再按语言的一周起始偏移。
    final leading = (firstDay.weekday % 7 - firstDayOfWeek + 7) % 7;
    final rows = ((leading + daysInMonth) / 7).ceil();
    final totalCells = rows * 7;
    final todayKey = checkInDateKey(DateTime.now());
    final monthKey = ValueKey<int>(month.year * 12 + month.month);

    return Container(
        decoration: BoxDecoration(
          color: AppDesignTokens.surfaceOf(context),
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          children: [
            SizedBox(
              height: 26,
              child: Row(
                children: [
                  AppContentSwitcher(
                    direction: _monthDirection,
                    expand: false,
                    child: Text(
                      '${month.year} / ${month.month.toString().padLeft(2, '0')}',
                      key: monthKey,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppDesignTokens.inkOf(context),
                      ),
                    ),
                  ),
                  const Spacer(),
                  _NavIconButton(
                    icon: Symbols.chevron_left_rounded,
                    onTap: () =>
                        ref.read(checkInProvider.notifier).previousMonth(),
                  ),
                  const SizedBox(width: 12),
                  _NavIconButton(
                    icon: Symbols.chevron_right_rounded,
                    onTap: () => ref.read(checkInProvider.notifier).nextMonth(),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                for (var i = 0; i < 7; i++)
                  Expanded(
                    child: Center(
                      child: Text(
                        material.narrowWeekdays[(firstDayOfWeek + i) % 7],
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: i >= 5
                              ? AppDesignTokens.brandHeatOf(context)
                              : AppDesignTokens.inkSubtleOf(context),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, cell) => AppContentSwitcher(
                direction: _monthDirection,
                expand: false,
                child: Center(
                  key: monthKey,
                  child: GridView.builder(
                    padding: EdgeInsets.zero,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 7,
                      // 格子按宽度定成正方形：最大化时主区限宽 1180、高度却吃满整屏，
                      // 若按高度均分，格子会被拉成长条（实测宽 ~150、高 ~350）。
                      mainAxisExtent: (cell.maxWidth - 12 * 6) / 7,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                    ),
                  itemCount: totalCells,
                  itemBuilder: (context, index) {
                    final day = DateTime(
                      month.year,
                      month.month,
                      index - leading + 1,
                    );
                    final inMonth = day.month == month.month;
                    final count = state.countFor(checkInDateKey(day));
                    final isToday = checkInDateKey(day) == todayKey;
                    final intense = count >= 2 || (isToday && count > 0);
                    final isDark =
                        Theme.of(context).brightness == Brightness.dark;
                    final heat = AppDesignTokens.brandHeatOf(context);
                    final heatSolid = AppDesignTokens.brandHeatSolidOf(context);
                    final bg = !inMonth
                        ? Colors.transparent
                        : intense
                        ? heatSolid
                        : count == 1
                        ? heat.withValues(alpha: isDark ? .34 : .20)
                        : AppDesignTokens.pageBackgroundOf(context);
                    final cardSurface = AppDesignTokens.surfaceOf(context);
                    final fg = !inMonth
                        ? AppDesignTokens.inkMutedOf(context).withValues(alpha: .55)
                        : count > 0
                        ? AppDesignTokens.onColor(
                            Color.alphaBlend(bg, cardSurface),
                          )
                        : AppDesignTokens.inkSubtleOf(context);
                    final cellDecoration = BoxDecoration(
                      color: bg,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      border: isToday && inMonth && count == 0
                          ? Border.all(
                              color: heat.withValues(alpha: .65),
                              width: 1.5,
                            )
                          : null,
                    );
                    return _CalendarDayCell(
                      day: day.day,
                      count: count,
                      decoration: cellDecoration,
                      foreground: fg,
                      onTap: () => _openDay(context, ref, day),
                    );
                  },
                ),
                ),
              ),
            ),
          ],
        ),
    );
  }
}

/// 日历单个日期格，包含打卡微脉冲、按下缩放与背景平滑过渡。
class _CalendarDayCell extends StatelessWidget {
  const _CalendarDayCell({
    required this.day,
    required this.count,
    required this.decoration,
    required this.foreground,
    required this.onTap,
  });

  final int day;
  final int count;
  final BoxDecoration decoration;
  final Color foreground;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => PulseOnChange(
    active: count > 0,
    peakScale: 1.06,
    child: PressScale(
      child: AnimatedContainer(
        duration: motionDuration(context, AppMotion.standard),
        curve: AppMotion.silk,
        decoration: decoration,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadius.md),
            onTap: onTap,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '$day',
                  style: TextStyle(
                    fontSize: 16,
                    height: 1.1,
                    fontWeight: FontWeight.w700,
                    color: foreground,
                  ),
                ),
                if (count > 0) ...[
                  const SizedBox(height: 4),
                  RollingNumber(
                    text: 'x$count',
                    style: TextStyle(
                      fontSize: 9,
                      height: 1,
                      color: foreground.withValues(alpha: .85),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// 月份箭头只保留图标，与日历标题右对齐。
class _NavIconButton extends StatelessWidget {
  const _NavIconButton({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => PressScale(
    child: InkResponse(
      onTap: onTap,
      radius: 18,
      child: SizedBox(
        width: 20,
        height: 28,
        child: Icon(icon, size: 14, color: AppDesignTokens.inkMutedOf(context)),
      ),
    ),
  );
}

/// 右栏统计与图例，数据全部由本地记录派生。
class _StatsColumn extends StatelessWidget {
  const _StatsColumn({required this.state});

  final CheckInState state;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final totalDays = state.records.map((r) => r.date).toSet().length;
    final counts = <String, int>{for (final id in checkInTypeIds) id: 0};
    for (final record in state.records.where(
      (r) => r.date.startsWith(state.monthKey),
    )) {
      counts[record.type] = (counts[record.type] ?? 0) + 1;
    }
    final maxType = counts.values.fold<int>(1, (a, b) => a > b ? a : b);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SideCard(
          title: l10n.checkInMonthSection,
          child: Column(
            children: [
              _StatRow(label: l10n.checkInMonthDays, value: l10n.daysCountShort(state.monthDays)),
              const SizedBox(height: 16),
              _StatRow(label: l10n.checkInMonthTotal, value: l10n.timesCountShort(state.monthTotal)),
              const SizedBox(height: 16),
              _StatRow(label: l10n.checkInBestStreak, value: l10n.daysCountShort(state.bestStreak)),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _SideCard(
          title: l10n.checkInCumulative,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    RollingNumber(
                      text: '$totalDays',
                      style: TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.w700,
                        color: AppDesignTokens.brandHeatOf(context),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      l10n.checkInCumulativeHint,
                      style: TextStyle(
                        fontSize: 10,
                        color: AppDesignTokens.inkMutedOf(context),
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  RollingNumber(
                    text: l10n.timesCountShort(state.records.length),
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                      color: AppDesignTokens.inkOf(context),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    l10n.checkInCumulativeCount,
                    style: TextStyle(
                      fontSize: 10,
                      color: AppDesignTokens.inkMutedOf(context),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        SizedBox(height: 16),
        _SideCard(
          title: l10n.checkInLegend,
          child: Column(
            children: [
              _LegendRow(
                color: AppDesignTokens.brandHeatSolidOf(context),
                label: l10n.checkInLegendTwice,
              ),
              const SizedBox(height: 12),
              _LegendRow(
                color: AppDesignTokens.brandHeatOf(context).withValues(
                  alpha: Theme.of(context).brightness == Brightness.dark
                      ? .34
                      : .20,
                ),
                label: l10n.checkInLegendOnce,
              ),
              const SizedBox(height: 12),
              _LegendRow(
                color: AppDesignTokens.pageBackgroundOf(context),
                label: l10n.checkInLegendNone,
                muted: true,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _SideCard(
            title: l10n.checkInTypeSection,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                for (final id in checkInTypeIds)
                  _TypeDistributionRow(
                    icon: _typeIcon[id] ?? Symbols.help_outline_rounded,
                    label: _typeLabel(AppLocalizations.of(context)!, id),
                    count: counts[id] ?? 0,
                    fraction: (counts[id] ?? 0) / maxType,
                    color: _typeColorOf(context, id),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _SideCard extends StatelessWidget {
  const _SideCard({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
    decoration: BoxDecoration(
      color: AppDesignTokens.surfaceOf(context),
      borderRadius: BorderRadius.circular(AppRadius.lg),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: AppDesignTokens.inkOf(context),
          ),
        ),
        const SizedBox(height: 16),
        child,
      ],
    ),
  );
}

class _StatRow extends StatelessWidget {
  const _StatRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Text(
        label,
        style: TextStyle(fontSize: 11, color: AppDesignTokens.inkSubtleOf(context)),
      ),
      const Spacer(),
      RollingNumber(
        text: value,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: AppDesignTokens.brandHeatOf(context),
        ),
      ),
    ],
  );
}

class _LegendRow extends StatelessWidget {
  const _LegendRow({
    required this.color,
    required this.label,
    this.muted = false,
  });

  final Color color;
  final String label;
  final bool muted;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(
        width: 20,
        height: 20,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(AppRadius.xs),
        ),
      ),
      const SizedBox(width: 12),
      Text(
        label,
        style: TextStyle(
          fontSize: 10,
          color: muted ? AppDesignTokens.inkMutedOf(context) : AppDesignTokens.inkSubtleOf(context),
        ),
      ),
    ],
  );
}

class _TypeDistributionRow extends StatelessWidget {
  const _TypeDistributionRow({
    required this.icon,
    required this.label,
    required this.count,
    required this.fraction,
    required this.color,
  });

  final IconData icon;
  final String label;
  final int count;
  final double fraction;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(
        icon,
        size: 18,
        color: count > 0 ? color : AppDesignTokens.inkMutedOf(context),
      ),
      const SizedBox(width: 10),
      SizedBox(
        width: 44,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            color: AppDesignTokens.inkSubtleOf(context),
          ),
        ),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.pill),
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(end: count == 0 ? 0 : fraction.clamp(0.0, 1.0)),
            duration: motionDuration(context, AppMotion.emphasis),
            curve: AppSpring.gentle,
            builder: (context, animatedValue, _) => LinearProgressIndicator(
              value: animatedValue.clamp(0.0, 1.0),
              minHeight: 7,
              backgroundColor: AppDesignTokens.fieldFillOf(context),
              valueColor: AlwaysStoppedAnimation(color),
            ),
          ),
        ),
      ),
      const SizedBox(width: 12),
      RollingNumber(
        text: AppLocalizations.of(context)!.timesCountShort(count),
        style: TextStyle(
          fontSize: 12,
          fontWeight: count > 0 ? FontWeight.w600 : FontWeight.w400,
          color: count > 0 ? color : AppDesignTokens.inkMutedOf(context),
        ),
      ),
    ],
  );
}

/// 选择类型后写入一条记录（今天或补记某天）。
Future<void> _addCheckIn(
  BuildContext context,
  WidgetRef ref,
  DateTime date,
) async {
  final l10n = AppLocalizations.of(context)!;
  final type = await showAppDialog<String>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(l10n.checkInType),
      children: [
        for (final id in checkInTypeIds)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, id),
            child: Row(
              children: [
                Icon(
                  _typeIcon[id] ?? Symbols.help_outline_rounded,
                  size: 18,
                  color: AppDesignTokens.inkSubtleOf(context),
                ),
                const SizedBox(width: 12),
                Text(_typeLabel(l10n, id)),
              ],
            ),
          ),
      ],
    ),
  );
  if (type == null) return;
  await ref.read(checkInProvider.notifier).addFor(date, type);
}

/// 单日详情：明细 + 补记 + 清除。
Future<void> _openDay(
  BuildContext context,
  WidgetRef ref,
  DateTime date,
) async {
  final l10n = AppLocalizations.of(context)!;
  final state = ref.read(checkInProvider).valueOrNull;
  if (state == null) return;
  final dateKey = checkInDateKey(date);
  final count = state.countFor(dateKey);
  final grouped = <String, int>{};
  for (final record in state.records.where(
    (record) => record.date == dateKey,
  )) {
    grouped[record.type] = (grouped[record.type] ?? 0) + 1;
  }
  final isToday = dateKey == checkInDateKey(DateTime.now());
  final action = await showAppDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(
        isToday
            ? '${l10n.checkInToday} · ${date.month}/${date.day}'
            : '${date.month}/${date.day}',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(count == 0 ? l10n.checkInNotYet : l10n.checkInTimes(count)),
          if (grouped.isNotEmpty) const SizedBox(height: 12),
          for (final entry in grouped.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _typeIcon[entry.key] ?? Symbols.help_outline_rounded,
                    size: 16,
                    color: AppDesignTokens.inkSubtleOf(context),
                  ),
                  const SizedBox(width: 8),
                  Text('${_typeLabel(l10n, entry.key)} × ${entry.value}'),
                ],
              ),
            ),
        ],
      ),
      actions: [
        if (count > 0)
          PressScale(
            child: TextButton(
              onPressed: () => Navigator.pop(context, 'clear'),
              child: Text(l10n.clear),
            ),
          ),
        PressScale(
          child: TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.cancel),
          ),
        ),
        if (count < maxCheckInsPerDay)
          PressScale(
            child: FilledButton(
              onPressed: () => Navigator.pop(context, 'add'),
              child: Text(l10n.checkInNow),
            ),
          ),
      ],
    ),
  );
  if (action == 'add') {
    if (!context.mounted) return;
    await _addCheckIn(context, ref, date);
  } else if (action == 'clear') {
    await ref.read(checkInProvider.notifier).clearDate(date);
  }
}
