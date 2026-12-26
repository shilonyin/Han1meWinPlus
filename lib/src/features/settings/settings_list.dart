import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../shared/hero_theme.dart';
import '../shared/glass/glass_panel.dart';
import '../shared/press_scale.dart';
import 'settings_controls.dart';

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
    this.rowPadding = 8,
  });

  final List<Widget> tiles;
  final Widget? title;
  final Widget? bottomInfo;
  final EdgeInsetsGeometry? margin;

  final double rowPadding;

  @override
  Widget build(BuildContext context) {
    final base = AppDesignTokens.pageBackgroundOf(context);
    final surface = Color.alphaBlend(heroCardFillOf(context), base);
    return Padding(
      padding: margin ?? const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: GlassPanelScope(
        surfaceColor: surface,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 8, 0, 10),
                child: Semantics(
                  header: true,
                  child: DefaultTextStyle.merge(
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: AppDesignTokens.inkOf(context),
                    ),
                    child: title!,
                  ),
                ),
              ),
            DecoratedBox(
              decoration: BoxDecoration(
                color: heroCardFillOf(context),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: _RowPaddingScope(
                rowPadding: rowPadding,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (index, tile) in tiles.indexed) ...[
                        if (index > 0)
                          Divider(
                            height: 1,
                            thickness: 1,
                            indent: 16,
                            endIndent: 16,
                            color: AppDesignTokens.dividerOf(context),
                          ),
                        tile,
                      ],
                    ],
                  ),
                ),
              ),
            ),
            if (bottomInfo != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: DefaultTextStyle.merge(
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AppDesignTokens.inkSubtleOf(context),
                  ),
                  child: bottomInfo!,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _RowPaddingScope extends InheritedWidget {
  const _RowPaddingScope({required this.rowPadding, required super.child});

  final double rowPadding;

  static double of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_RowPaddingScope>()
          ?.rowPadding ??
      8;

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
    this.rowPadding,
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
    this.rowPadding,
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
    this.onPressed,
    this.leading,
    this.description,
    this.enabled = true,
    this.rowPadding,
  }) : value = null,
       trailing = null,
       bottom = null,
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
    this.rowPadding,
  }) : value = null,
       trailing = null,
       bottom = null,
       onPressed = null,
       initialValue = null,
       onToggle = null,
       toggled = null;

  final double? rowPadding;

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
    if (onPressed != null) return () => onPressed!(context);
    if (onToggle != null) return () => onToggle!(null);
    if (onChanged != null && radioValue != null) {
      return () => onChanged!(radioValue);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final onTap = _tapHandler(context);
    final secondary = enabled
        ? GlassPanelTextColor.resolve(
            context,
            candidate: AppDesignTokens.inkSubtleOf(context),
          )
        : scheme.onSurface.withValues(alpha: .38);
    final label = _TileLabel(
      title: title,
      leading: leading,
      description: description,
      secondary: secondary,
      enabled: enabled,
    );
    // 有独立详情的开关行保留两个焦点。普通开关整行只有一个 Tab 停靠点。
    final hasSwitch = onToggle != null;
    final singleToggle = hasSwitch && onPressed == null;
    return SettingsHoverTracker(
      enabled: onTap != null && !hasSwitch,
      child: Semantics(
        container: true,
        toggled: singleToggle ? toggled : null,
        enabled: enabled,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            // 保留整行的点击范围，开关自己负责悬停和按压反馈。
            hoverColor: hasSwitch ? Colors.transparent : scheme.onSurface.withValues(alpha: .035),
            highlightColor: hasSwitch ? Colors.transparent : scheme.onSurface.withValues(alpha: .06),
            splashFactory: hasSwitch ? NoSplash.splashFactory : null,
            focusColor: hasSwitch ? Colors.transparent : scheme.primary.withValues(alpha: .16),
            borderRadius: BorderRadius.circular(AppRadius.md),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 16,
                vertical: rowPadding ?? _RowPaddingScope.of(context),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 36),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final narrow =
                            constraints.maxWidth <
                            AppResponsive.scaled(context, 360);
                        final control = value == null
                            ? null
                            : IconTheme.merge(
                                data: IconThemeData(color: secondary, size: 20),
                                child: DefaultTextStyle.merge(
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: secondary,
                                  ),
                                  child: switch (value) {
                                    Icon(icon: Symbols.chevron_right_rounded) => _NavigationArrow(child: value!),
                                    _ => value!,
                                  },
                                ),
                              );
                        if (narrow &&
                            control != null &&
                            value is! Icon &&
                            trailing == null) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              label,
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerRight,
                                child: control,
                              ),
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(child: label),
                            if (control != null) ...[
                              const SizedBox(width: 12),
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: constraints.maxWidth * .54,
                                ),
                                child: control,
                              ),
                            ],
                            if (trailing != null) ...[
                              const SizedBox(width: 8),
                              IconTheme.merge(
                                data: IconThemeData(color: secondary),
                                child: trailing!,
                              ),
                            ],
                            if (hasSwitch) ...[
                              const SizedBox(width: 12),
                              if (!singleToggle) ...[
                                _RowActionFocus(
                                  child: Icon(
                                    Symbols.chevron_right_rounded,
                                    size: 18,
                                    color: secondary,
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],
                              if (singleToggle)
                                _RowActionFocus(
                                  child: ExcludeFocus(
                                    child: ExcludeSemantics(child: _switch()),
                                  ),
                                )
                              else
                                _switch(),
                            ],
                            if (radioValue != null) ...[
                              const SizedBox(width: 12),
                              _RadioDot(
                                selected: radioValue == groupValue,
                                enabled: enabled,
                              ),
                            ],
                          ],
                        );
                      },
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

  Widget _switch() => PressScale(
    enabled: enabled,
    child: SettingsSwitch(
      value: initialValue ?? false,
      onChanged: enabled ? onToggle : null,
    ),
  );
}

/// 键盘聚焦整行时只圈出按回车会触发的控件。带详情的行对应右箭头。
class _RowActionFocus extends StatelessWidget {
  const _RowActionFocus({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final focused = Focus.of(context).hasPrimaryFocus;
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: StadiumBorder(
          side: focused
              ? BorderSide(
                  color: AppDesignTokens.accentOf(context),
                  width: 2,
                  strokeAlign: BorderSide.strokeAlignOutside,
                )
              : BorderSide.none,
        ),
      ),
      child: child,
    );
  }
}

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

class _NavigationArrow extends StatelessWidget {
  const _NavigationArrow({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final hovered = SettingsHoverScope.of(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: hovered ? 1.0 : 0.0),
      duration: motionDuration(context, AppMotion.brief),
      curve: AppMotion.glide,
      child: child,
      builder: (context, progress, child) => Transform.translate(
        offset: Offset(3 * progress, 0),
        transformHitTests: false,
        child: IconTheme.merge(
          data: IconThemeData(
            color: Color.lerp(
              IconTheme.of(context).color,
              AppDesignTokens.accentOf(context),
              progress,
            ),
          ),
          child: child!,
        ),
      ),
    );
  }
}

class _TileLabel extends StatelessWidget {
  const _TileLabel({
    required this.title,
    required this.leading,
    required this.description,
    required this.secondary,
    required this.enabled,
  });

  final Widget title;
  final Widget? leading;
  final Widget? description;
  final Color secondary;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final accent = AppDesignTokens.accentOf(context);
    final hovered = SettingsHoverScope.of(context);
    return Row(
      children: [
        if (leading != null) ...[
          TweenAnimationBuilder<double>(
            tween: Tween(end: hovered ? 1.0 : 0.0),
            duration: motionDuration(context, AppMotion.quick),
            curve: AppMotion.settle,
            builder: (context, progress, child) => IconTheme.merge(
              data: IconThemeData(
                size: 21,
                color: Color.lerp(secondary, accent, progress),
              ),
              child: child!,
            ),
            child: leading!,
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DefaultTextStyle.merge(
                style: TextStyle(
                  fontSize: 14,
                  height: 20 / 14,
                  fontWeight: FontWeight.w500,
                  color: enabled ? AppDesignTokens.inkOf(context) : secondary,
                ),
                child: title,
              ),
              if (description != null) ...[
                const SizedBox(height: 2),
                DefaultTextStyle.merge(
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.45,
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
    final color = enabled ? active : active.withValues(alpha: 0.38);
    final dur = motionDuration(context, AppMotion.standard);
    return AnimatedContainer(
      duration: dur,
      curve: AppMotion.settle,
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: color, width: 2),
      ),
      alignment: Alignment.center,
      child: AnimatedScale(
        scale: selected ? 1.0 : 0.0,
        duration: dur,
        curve: selected ? AppMotion.glide : AppMotion.crispExit,
        child: Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        ),
      ),
    );
  }
}
