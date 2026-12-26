import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_responsive.dart';
import '../shared/motion_widgets.dart';
import 'settings_controls.dart';
import 'settings_list.dart';
import 'settings_select.dart';

class SettingsCardList extends StatelessWidget {
  const SettingsCardList({
    super.key,
    required this.children,
    this.title,
    this.padding = EdgeInsets.zero,
    this.rowPadding = 8,
  });

  final List<Widget> children;
  final String? title;
  final EdgeInsetsGeometry padding;

  final double rowPadding;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    // 滚动由页面持有，整组直接保留 Focus、监听器等外层包装和原顺序。
    return Padding(
      padding: padding,
      child: SettingsSection(
        margin: const EdgeInsets.only(bottom: 16),
        rowPadding: rowPadding,
        title: title == null ? null : Text(title!),
        tiles: children,
      ),
    );
  }
}

class SettingsCardItem extends StatelessWidget {
  const SettingsCardItem({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.enabled = true,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool enabled;

  SettingsTile get tile {
    if (trailing case final Switch toggle) {
      return SettingsTile.switchTile(
        initialValue: toggle.value,
        onToggle: (value) => toggle.onChanged?.call(value ?? !toggle.value),
        // 带详情的行（如 DoH）点击标题进入配置，开关单独负责启停。
        onPressed: onTap == null ? null : (_) => onTap!(),
        leading: leading,
        title: Text(title),
        description: subtitle == null ? null : Text(subtitle!),
        enabled: enabled && toggle.onChanged != null,
        toggled: toggle.value,
      );
    }
    return SettingsTile.navigation(
      onPressed: onTap == null ? null : (_) => onTap!(),
      leading: leading,
      title: Text(title),
      description: subtitle == null ? null : Text(subtitle!),
      value:
          trailing ??
          (onTap == null ? null : const Icon(Symbols.chevron_right_rounded)),
      enabled: enabled,
    );
  }

  @override
  Widget build(BuildContext context) => tile;
}

class SettingsSliderItem extends SettingsCardItem {
  const SettingsSliderItem({
    super.key,
    required super.title,
    super.subtitle,
    super.leading,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.label,
    required this.onChanged,
  });

  final double value;
  final double min;
  final double max;
  final int divisions;
  final String label;
  final ValueChanged<double> onChanged;

  @override
  SettingsTile get tile => SettingsTile(
    title: Text(title),
    leading: leading,
    description: subtitle == null ? null : Text(subtitle!),
    value: LayoutBuilder(
      builder: (context, constraints) => SizedBox(
        width: math.min(
          AppResponsive.scaled(context, 352),
          constraints.maxWidth,
        ),
        child: Row(
          children: [
            Expanded(
              child: SettingsSlider(
                value: value,
                min: min,
                max: max,
                divisions: divisions,
                label: label,
                onChanged: onChanged,
              ),
            ),
            const SizedBox(width: 8),
            RollingNumber(
              text: label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppDesignTokens.accentOf(context),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class SettingsMenuItem<T> extends SettingsCardItem {
  const SettingsMenuItem({
    super.key,
    required super.title,
    super.subtitle,
    super.leading,
    super.enabled,
    required this.value,
    required this.options,
    required this.label,
    required this.onSelected,
  });

  final T value;
  final List<T> options;
  final String Function(T value) label;
  final ValueChanged<T> onSelected;

  @override
  SettingsTile get tile => SettingsTile.navigation(
    leading: leading,
    title: Text(title),
    description: subtitle == null ? null : Text(subtitle!),
    value: SettingsSelect<T>(
      value: value,
      options: options,
      label: label,
      onSelected: onSelected,
      enabled: enabled,
    ),
    enabled: enabled,
  );
}
