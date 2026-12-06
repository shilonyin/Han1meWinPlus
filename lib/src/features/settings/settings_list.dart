import 'package:flutter/material.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import '../shared/glass/glass_panel.dart';
import '../shared/press_scale.dart';
import 'settings_glass_controls.dart';

/// Settings list primitives.
///
/// Layout follows the flat, grouped style: every tile is its own surface with a
/// small gap between rows, only the outermost corners of a group get the large
/// radius. Content is centred with a maximum width so settings do not stretch
/// across a wide desktop window.
const double settingsListMaxWidth = 1000;
/// Scrollable list of [SettingsSection]s.
class SettingsList extends StatelessWidget {
  const SettingsList({
    super.key,
    required this.sections,
    this.contentPadding,
    this.shrinkWrap = false,
    this.physics,
    this.maxWidth = settingsListMaxWidth,
  });

  final List<Widget> sections;
  final EdgeInsetsGeometry? contentPadding;
  final bool shrinkWrap;
  final ScrollPhysics? physics;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => ListView.builder(
    shrinkWrap: shrinkWrap,
    physics: physics,
    padding: contentPadding ?? const EdgeInsets.symmetric(vertical: 12),
    itemCount: sections.length,
    itemBuilder: (context, index) => Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: sections[index],
      ),
    ),
  );
}

/// A titled group of tiles.
class SettingsSection extends StatelessWidget {
  const SettingsSection({
    super.key,
    required this.tiles,
    this.title,
    this.bottomInfo,
    this.margin,
    this.rowPadding = 2,
  });

  final List<Widget> tiles;
  final Widget? title;
  final Widget? bottomInfo;
  final EdgeInsetsGeometry? margin;

  /// 行内上下留白（见 [SettingsTile.rowPadding]）。
  ///
  /// **设置页统一传 3**（行高 = 36 + 3 × 2 = 42）。以前各页自己定 4/5/10，
  /// 同一类设置项在主题页 40、播放页 44、布局页 56，翻页时疏密明显不同。
  final double rowPadding;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      // 设计稿的白卡实测在 x424~1251，而内容区左边界是 385 —— 左右各留 39 / 29。
      // 原来写 16/16：卡片比设计稿宽出一大截，右边缘几乎顶到窗口。
      padding: margin ?? const EdgeInsets.fromLTRB(40, 0, 32, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 标题的样式统一由 `_SplitListGroup` 给（中性灰 12 号），这里不再套一层 ——
          // 套了两层时外层的墨色 13 粗体会盖住内层的灰字，分组标题就又变成满屏重点。
          _SplitListGroup(
            rowPadding: rowPadding,
            title: title == null
                ? null
                : Semantics(header: true, child: title!),
            // 把 rowPadding 往下传：`SettingsTile` 自己不去分析
            // 「这个页面该多松」，统一由所在分组决定（主题页 4、布局页 10）。
            children: [
              for (final tile in tiles)
                _RowPaddingScope(rowPadding: rowPadding, child: tile),
            ],
          ),
          if (bottomInfo != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: DefaultTextStyle.merge(
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
                child: bottomInfo!,
              ),
            ),
          // 分组之间的细分隔线（对应 shadcn/ui 的 `FieldSeparator`）。
          //
          // 平铺后分组之间只有留白，一页三四组看起来是一片连续的文字，
          // 分不出哪里是一组的开头。加一条细线后每段的边界才清楚。
          // 贴在分组底部，所以与下一组之间的距离由这条线到下一组标题的留白决定。
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Divider(
              height: 1,
              thickness: 1,
              color: AppDesignTokens.dividerOf(context),
            ),
          ),
        ],
      ),
    );
  }
}

/// A single settings row.
/// 行内上下留白的传递：`SettingsSection.rowPadding` → 每个 tile。
///
/// 用 `InheritedWidget` 而不是给 30 多个调用点各加一个参数：
/// 松紧是**整页**的属性（设计稿主题页 40 行高、布局页 56），
/// 在分组上声明一次就够，不该让每个条目自己知道。
class _RowPaddingScope extends InheritedWidget {
  const _RowPaddingScope({required this.rowPadding, required super.child});

  final double rowPadding;

  static double of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_RowPaddingScope>()
          ?.rowPadding ??
      // 没有 scope 时（比如单独测试一个 tile）用设计稿的**紧凑档 2**：
      // 主题页（8 行满页）就是这个密度，也是绝大多数设置页的样子。
      2;

  @override
  bool updateShouldNotify(_RowPaddingScope oldWidget) =>
      oldWidget.rowPadding != rowPadding;
}

/// A single settings row.
class SettingsTile<T> extends StatelessWidget {
  const SettingsTile({
    super.key,
    required this.title,
    this.leading,
    this.description,
    this.value,
    this.trailing,
    this.bottom,
    this.onPressed,
    this.enabled = true,
    this.rowPadding = 2,
  }) : initialValue = null,
       onToggle = null,
       toggled = null,
       radioValue = null,
       groupValue = null,
       onChanged = null;

  const SettingsTile.navigation({
    super.key,
    required this.title,
    this.leading,
    this.description,
    this.value,
    this.onPressed,
    this.enabled = true,
    this.rowPadding = 2,
  }) : trailing = null,
       bottom = null,
       initialValue = null,
       onToggle = null,
       toggled = null,
       radioValue = null,
       groupValue = null,
       onChanged = null;

  /// Row taps report a null value; the switch itself reports the new one.
  const SettingsTile.switchTile({
    super.key,
    required this.title,
    required this.initialValue,
    required this.onToggle,
    this.toggled,
    this.leading,
    this.description,
    this.enabled = true,
    this.rowPadding = 2,
  }) : value = null,
       trailing = null,
       bottom = null,
       onPressed = null,
       radioValue = null,
       groupValue = null,
       onChanged = null;

  const SettingsTile.radioTile({
    super.key,
    required this.title,
    required T this.radioValue,
    required this.groupValue,
    this.onChanged,
    this.leading,
    this.description,
    this.enabled = true,
    this.rowPadding = 2,
  }) : value = null,
       trailing = null,
       bottom = null,
       onPressed = null,
       initialValue = null,
       onToggle = null,
       toggled = null;

  /// 行的上下留白。设计稿两种行高：
  ///   · 主题页 40 → 传 4（内容 36 + 4）
  ///   · 布局页 56 → 传 10（内容 36 + 20）
  /// 由 `SettingsCardList` 的 `rowPadding` 一路传下来。
  final double rowPadding;

  final Widget title;
  final Widget? leading;
  final Widget? description;
  final Widget? value;
  final Widget? trailing;

  /// Rendered under the row, inside the same surface (used by slider tiles).
  final Widget? bottom;

  final void Function(BuildContext context)? onPressed;
  final void Function(bool? value)? onToggle;
  final bool? initialValue;

  /// 开关的当前状态，只用来补无障碍语义（`Semantics.toggled`）。
  ///
  /// [initialValue] 是「初始值」，语义上不该拿来当状态读；而这个组件又把传进来的
  /// `Switch` 拆成了 [onToggle]，读屏于是只看到「一行 + 一段文字」——既没有开关角色，
  /// 也念不出当前是开还是关。这个字段专门把状态交还给语义层，不影响任何绘制。
  final bool? toggled;
  final T? radioValue;
  final T? groupValue;
  final ValueChanged<T?>? onChanged;
  final bool enabled;

  VoidCallback? _tapHandler(BuildContext context) {
    if (!enabled) return null;
    if (onToggle != null) return () => onToggle!(null);
    if (onPressed != null) return () => onPressed!(context);
    if (onChanged != null && radioValue != null) {
      return () => onChanged!(radioValue);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    // 次要文字/图标色。**必须走面板可读性兜底**：实测浅色玻璃面板下
    // `onSurfaceVariant` 只有 4.2 左右，够不到正文所需的 4.5（深色下没问题，7 以上）。
    // 兜底只推明度、保住色相，所以次要文字仍是"次要"的样子，不会变成正文色。
    // 禁用态（38% 透明度）刻意**不走**兜底：它本来就该显得弱，强行拉到达标线
    // 会让"不可用"看起来像"可用"。
    final secondary = enabled
        ? GlassPanelTextColor.resolve(context)
        : colorScheme.onSurface.withValues(alpha: 0.38);
    // 悬停/按下不再铺底色块，改为把图标与标题染成主题色
    // （与主侧栏、设置分类栏一套规矩：底色块比图标还抢眼）。
    return SettingsHoverTracker(
      enabled: enabled,
      // 开关行的语义**必须**在这儿补：卡片把传进来的 `Switch` 拆成了 onToggle（见
      // settings_card_list），真开关由 SettingsSwitch 重建，于是读屏只看到
      // 「一行 + 一段文字」——没有开关角色，也念不出当前是开还是关。
      // `toggled` 就是为这个传进来的状态；标题由子节点自己报，所以这里不写 label，
      // 免得念两遍。
      //
      // **整行不做按下缩放**：这一行的宽度能到 1200+px，缩到 0.96 时
      // 内容以**行中心**为锚点向内收，左边文字因此右移十几像素、右侧开关左移
      // 十几像素 —— 看起来就是「点一下，整行文字跳了一下」。实测（1400 宽时）
      // 标题左边缘 256 → 274、开关 1102 → 1086，位移肉眼可见。
      //
      // 行内本来就有的反馈已经够了：悬停/按下把标题与图标染成主题色
      // （见 `_TileLabel` 的 `hovered`）。缩放留给真正的小按钮
      // （`IconButton` / `FilledButton` 那些，见 `press_scale.dart`）。
      child: Semantics(
        container: true,
        toggled: toggled,
        enabled: enabled,
        // 行 InkWell 悬停时会走 Material.of(context)!；设置页的分栏布局
        // 是自定义 Container，没有 Material 祖先，鼠标一停在这行上就抛空断言
        // （日志里的 Material.of / handleMouseEnter）。transparency 不画东西，
        // 只补 Material 上下文。
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
          onTap: _tapHandler(context),
          onHighlightChanged: _SplitListRow.pressReporterOf(context),
          // 平铺后行与行之间没有卡片边界，靠留白分不出「这是一行」。
          // 悬停铺一层极淡的主题色底，行的范围才看得出来、也才像能点。
          hoverColor: colorScheme.primary.withValues(alpha: .06),
          // 按下再深一档，与悬停区分开。
          highlightColor: colorScheme.primary.withValues(alpha: .10),
          splashColor: Colors.transparent,
          // 焦点标记：键盘 Tab 过来时整行要有持续可见的变化。
          focusColor: colorScheme.primary.withValues(alpha: .16),
          // 圆角与悬停底色配套：底色铺出来是一块圆角面，不是直角条。
          borderRadius: BorderRadius.circular(AppRadius.sm),
          child: Padding(
            // 行的上下留白：整行高 = 内容 36 + rowPadding × 2。
            //
            // 设计稿实测（`17828_v6_hotkey.png` 卡片二的分隔线）：
            //   230 / 292 / 334 / 376 / 418 / 460 / 502 / 544
            // 除第一条 62（标题区）外，**严格等差 42** —— 所以快捷键页
            // 传 `rowPadding: 3`，36 + 3 × 2 = 42。
            //
            // 主题页行高 40 同理传 4；布局页 56 传 10。
            padding: EdgeInsets.symmetric(
              horizontal: 16,
              // 显式传了 `rowPadding` 就用它，否则沿用所在分组的松紧
              // （`SettingsSection.rowPadding` → `_RowPaddingScope`）。
              vertical: rowPadding != 2
                  ? rowPadding
                  : _RowPaddingScope.of(context),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ConstrainedBox(
                  // 内容高 **36**；再高就看右侧控件（开关 30、键帽 22 都
                  // 装得下，所以常规行就是这个数）。
                  constraints: const BoxConstraints(minHeight: 36),
                  child: Row(
                    children: [
                      Expanded(
                        child: _TileLabel(
                          title: title,
                          leading: leading,
                          description: description,
                          secondary: secondary,
                        ),
                      ),
                      if (value != null) ...[
                        const SizedBox(width: 12),
                        DefaultTextStyle.merge(
                          style: textTheme.bodyMedium?.copyWith(
                            color: secondary,
                          ),
                          child: value!,
                        ),
                      ],
                      if (trailing != null) ...[
                        const SizedBox(width: 8),
                        IconTheme.merge(
                          data: IconThemeData(color: secondary),
                          child: trailing!,
                        ),
                      ],
                      if (onToggle != null) ...[
                        const SizedBox(width: 12),
                        // 缩放只给**开关本身**：它只有 56×30，缩到 0.96 时
                        // 内容最多位移 1px，看不出跳动；而整行 1200+ 宽时
                        // 缩放会让文字和开关各向中心收十几像素。
                        PressScale(
                          enabled: enabled,
                          child: SettingsSwitch(
                            value: initialValue ?? false,
                            onChanged: enabled ? onToggle : null,
                          ),
                        ),
                      ],
                      if (radioValue != null) ...[
                        const SizedBox(width: 12),
                        _RadioDot(
                          selected: radioValue == groupValue,
                          enabled: enabled,
                        ),
                      ],
                    ],
                  ),
                ),
                if (bottom != null) ...[const SizedBox(height: 4), bottom!],
              ],
            ),
          ),
          ),
        ),
      ),
    );
  }
}

/// 行内悬停状态：子节点（标题/图标）据此变色。
/// 目前只有一种反馈方式 —— 变主题色，不铺底色块。
class SettingsHoverScope extends InheritedWidget {
  const SettingsHoverScope({
    required this.hovered,
    required super.child,
    super.key,
  });

  final bool hovered;

  static bool of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<SettingsHoverScope>()
          ?.hovered ??
      false;

  @override
  bool updateShouldNotify(SettingsHoverScope oldWidget) =>
      oldWidget.hovered != hovered;
}

/// 把鼠标悬停状态广播给子树（见 [SettingsHoverScope]）。
class SettingsHoverTracker extends StatefulWidget {
  const SettingsHoverTracker({
    required this.enabled,
    required this.child,
    super.key,
  });

  final bool enabled;
  final Widget child;

  @override
  State<SettingsHoverTracker> createState() => _SettingsHoverTrackerState();
}

class _SettingsHoverTrackerState extends State<SettingsHoverTracker> {
  var _hovered = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return MouseRegion(
      // 与设置页导航一致：命中区按原始矩形算，不随 `PressScale`
      // 的按下缩放而收缩，否则悬停色会跟着闪。
      opaque: true,
      hitTestBehavior: HitTestBehavior.opaque,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: SettingsHoverScope(hovered: _hovered, child: widget.child),
    );
  }
}

class _TileLabel extends StatelessWidget {
  const _TileLabel({
    required this.title,
    this.leading,
    this.description,
    required this.secondary,
  });

  final Widget title;
  final Widget? leading;
  final Widget? description;
  final Color secondary;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    // 悬停时图标与标题染主题色 —— 这是行内唯一的交互反馈。
    final hovered = SettingsHoverScope.of(context);
    return Row(
      children: [
        if (leading != null) ...[
          IconTheme.merge(
            data: IconThemeData(
              size: 24,
              color: hovered ? colorScheme.primary : secondary,
            ),
            child: leading!,
          ),
          const SizedBox(width: 16),
        ],
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DefaultTextStyle.merge(
                // 设计稿设置项标题是 14、行高 1.3（`stT*` 约 18 高）；原来用的
                // `bodyLarge` 是 16px、行高约 24，两行加起来比设计稿高 12px，
                // 一列 8 项就差出 96px —— 这是「比设计稿松」的主要原因。
                //
                // `height` 写 `18 / 14`（= 1.2857）而不是 1.3：1.3 × 14 = 18.2，
                // 那个 0.2 会让行盒在 18 与 19 之间取整抖动，一列下行距就在
                // 42/44 之间跳（实测快捷键页 8 行的基线间距 42,44,42,44…）。
                // 精确到整数像素，行距才稳定成「内容高 + rowPadding × 2」。
                style: textTheme.bodyLarge?.copyWith(
                  fontSize: 14,
                  height: 18 / 14,
                  color: hovered ? colorScheme.primary : colorScheme.onSurface,
                ),
                child: title,
              ),
              if (description != null) ...[
                // 标题 → 副标题的间距 4：两行之间要留一口气，
                // 贴着的话一列看下来是一整块密实的文字。
                const SizedBox(height: 4),
                DefaultTextStyle.merge(
                  // 副标题 12、行高 1.45、0.1 字距 —— 中文小字在这个组合下最舒展。
                  //
                  // 同样锁到整数：1.45 × 12 = 17.4 → 写成 `17 / 12`。
                  style: textTheme.bodySmall?.copyWith(
                    fontSize: 12,
                    height: 17 / 12,
                    letterSpacing: 0.1,
                    color: secondary,
                  ),
                  child: description!,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Hand-drawn so the tile does not depend on the deprecated Radio parameters.
class _RadioDot extends StatelessWidget {
  const _RadioDot({required this.selected, required this.enabled});

  final bool selected;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final active = selected ? colorScheme.primary : colorScheme.outline;
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: enabled ? active : active.withValues(alpha: 0.38),
          width: selected ? 6 : 2,
        ),
      ),
    );
  }
}

class _SplitListGroup extends StatelessWidget {
  const _SplitListGroup({
    required this.children,
    required this.rowPadding,
    this.title,
  });

  final List<Widget> children;

  /// 行内上下留白，用于算卡片首尾的补偿差额（见 `_cardEdgePadding`）。
  final double rowPadding;

  /// 卡片内部的标题（设计稿的 `配色方案` / `外观与显示`）。为空时卡片只有条目。
  final Widget? title;

  @override
  Widget build(BuildContext context) {
    // 平铺分组：**没有卡片底、没有行间分隔线**，靠 accent 色小标题分组。
    //
    // 原来这里是一整张白色圆角卡（GlassPanel）+ 行间 1px 分隔线。卡片把每个分组
    // 框成一块，一屏下来是三四个盒子而不是一列设置项 —— 视觉上「块」比「内容」
    // 更抢眼。
    //
    // 分组形式参照 shadcn/ui 的 FieldSet：标题用**中性灰小字**（不是 accent 色），
    // 分组之间用一条细分隔线隔开。原来标题用 accent 色，一页里三四个分组标题
    // 全是主题色，满屏重点等于没有重点 —— accent 留给开关、滑块这些交互控件，
    // 标题只要能区分分组就够。
    //
    // 仍要包一层 `GlassPanelScope`：`SettingsTile` 的次要文字靠它把对比度兜到
    // AA，去掉这个作用域描述文字在浅色底上会不足。底色传页面底（不是白卡）。
    return GlassPanelScope(
      surfaceColor: AppDesignTokens.pageBackgroundOf(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            // 分组小标题：中性灰、12 号、字重 600。
            //
            // 上 24 是为了跟上一组拉开距离，下 8 贴近自己这组。
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 24, 4, 8),
              child: DefaultTextStyle.merge(
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppDesignTokens.inkMutedOf(context),
                  letterSpacing: 0.2,
                ),
                child: title!,
              ),
            ),
          for (final child in children) _SplitListRow(child: child),
        ],
      ),
    );
  }
}

class _SplitListRow extends StatelessWidget {
  const _SplitListRow({required this.child});

  final Widget child;

  /// Tiles forward their InkWell highlight here so the row can animate its
  /// shape as well as its colour.
  static ValueChanged<bool>? pressReporterOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_SplitRowScope>()
      ?.onPressChanged;

  @override
  Widget build(BuildContext context) {
    // 行本身不再是一张带底色的卡（底色由整组那张卡统一提供），只保留 InkWell 的
    // 按下反馈作用域。悬停/按下靠文字与图标变色表达。
    return Material(
      type: MaterialType.transparency,
      child: _SplitRowScope(onPressChanged: (_) {}, child: child),
    );
  }
}

class _SplitRowScope extends InheritedWidget {
  const _SplitRowScope({required this.onPressChanged, required super.child});

  final ValueChanged<bool> onPressChanged;

  @override
  bool updateShouldNotify(_SplitRowScope oldWidget) => false;
}
