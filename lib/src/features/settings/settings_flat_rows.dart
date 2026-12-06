import 'package:flutter/material.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import '../shared/press_scale.dart';

/// 设置页的平铺行组件：无卡片边框，靠 [SettingsHeading] 分组。
///
/// 卡片（白底 + 圆角 + 1px 分隔线）把每个分组框成一块，视觉上「块」比「内容」更抢眼。
/// 一屏下来是三四个盒子，而不是一列设置项。
/// 平铺行只靠小标题分组，行的层级由「标题粗 / 副标题灰 / 控件在右」表达。
/// 与参考实现（Stream Goat 的 `SwitchRow` / `Heading` / `ChoiceChips`）一致。
///
/// 三种行共用同一套排布，所以同一页里开关行、选项行、跳转行的行高与留白一致。

/// 分组小标题：accent 色，标记下面几行属于同一组。
///
/// 上下留白 20 / 8：标题要跟上一组拉开距离、又不能离自己这组太远。
class SettingsHeading extends StatelessWidget {
  const SettingsHeading(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: AppDesignTokens.accentOf(context),
        letterSpacing: 0.2,
      ),
    ),
  );
}

/// 灰字说明：补充一行文字讲清某个设置的作用或副作用。
class SettingsHint extends StatelessWidget {
  const SettingsHint(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 12,
        height: 1.4,
        color: AppDesignTokens.inkMutedOf(context),
      ),
    ),
  );
}

/// 平铺行的骨架：整行可点，左侧「标题 + 副标题」竖排，右侧放控件。
///
/// 整行点击与右侧控件**不重复触发**：控件自己的 onChanged 留着，行点击走 [onTap]。
/// 开关行传 `onTap` 即可（点整行切开关），选项行不用传（点行弹菜单）。
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.enabled = true,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final ink = enabled
        ? AppDesignTokens.inkOf(context)
        : AppDesignTokens.inkMutedOf(context);
    final sub = enabled
        ? AppDesignTokens.inkSubtleOf(context)
        : AppDesignTokens.inkMutedOf(context);
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: ink,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: TextStyle(fontSize: 12, height: 1.35, color: sub),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
        ],
      ),
    );
    if (onTap == null || !enabled) return content;
    return PressScale(
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.sm),
          hoverColor: AppDesignTokens.navSelectedWash,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          child: content,
        ),
      ),
    );
  }
}

/// 开关行：整行可点切换，右侧是开关。
///
/// 开关本身 `onChanged` 传 null —— 状态与切换都由行的 [onTap] 驱动。
/// 否则点开关会连同行点击触发两次（切过去又切回来）。
class SettingsSwitchRow extends StatelessWidget {
  const SettingsSwitchRow({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) => SettingsRow(
    title: title,
    subtitle: subtitle,
    enabled: enabled,
    onTap: () => onChanged(!value),
    trailing: Switch(
      value: value,
      onChanged: enabled ? onChanged : null,
    ),
  );
}

/// 胶囊选项组：一组互斥的值横排，选中项铺 accent 底。
///
/// 适合选项少的设置（主题模式、语言、文字大小）；选项多的（清晰度、解码器）
/// 仍用 [SettingsMenuRow] 的「值 + 箭头」，否则胶囊会铺满好几行。
class SettingsChoiceChips<T> extends StatelessWidget {
  const SettingsChoiceChips({
    super.key,
    required this.options,
    required this.label,
    required this.selected,
    required this.onSelected,
    this.enabled = true,
  });

  final List<T> options;
  final String Function(T value) label;
  final bool Function(T value) selected;
  final ValueChanged<T> onSelected;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
    child: Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final option in options)
          SettingsChip(
            label: label(option),
            selected: selected(option),
            enabled: enabled,
            onTap: () => onSelected(option),
          ),
      ],
    ),
  );
}

/// 单个胶囊：选中态 accent 底 + 反白文字，未选中是描边。
class SettingsChip extends StatelessWidget {
  const SettingsChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.enabled = true,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final accent = AppDesignTokens.accentOf(context);
    return PressScale(
      child: Material(
        color: selected ? accent : Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(AppRadius.pill),
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.pill),
              border: Border.all(
                color: selected ? accent : AppDesignTokens.strokeOf(context),
              ),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected
                    ? Theme.of(context).colorScheme.onPrimary
                    : AppDesignTokens.inkSubtleOf(context),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 选项行：右侧显示当前值 + 箭头，点行弹菜单。
///
/// 选项多（清晰度、解码器）时用它，比 [SettingsChoiceChips] 省空间。
class SettingsMenuRow<T> extends StatelessWidget {
  const SettingsMenuRow({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.options,
    required this.label,
    required this.onSelected,
    this.enabled = true,
  });

  final String title;
  final String? subtitle;
  final T value;
  final List<T> options;
  final String Function(T value) label;
  final ValueChanged<T> onSelected;
  final bool enabled;

  Future<void> _showMenu(BuildContext context) async {
    final renderBox = context.findRenderObject()! as RenderBox;
    final position = renderBox.localToGlobal(Offset.zero) & renderBox.size;
    final selected = await showMenu<T>(
      context: context,
      initialValue: value,
      position: RelativeRect.fromRect(
        position,
        Offset.zero & MediaQuery.sizeOf(context),
      ),
      items: [
        for (final option in options)
          PopupMenuItem(value: option, child: Text(label(option))),
      ],
    );
    if (selected != null) onSelected(selected);
  }

  @override
  Widget build(BuildContext context) => SettingsRow(
    title: title,
    subtitle: subtitle,
    enabled: enabled,
    onTap: () => _showMenu(context),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label(value),
          style: TextStyle(
            fontSize: 13,
            color: AppDesignTokens.inkMutedOf(context),
          ),
        ),
        const SizedBox(width: 4),
        Icon(
          Icons.chevron_right_rounded,
          size: 18,
          color: AppDesignTokens.inkSubtleOf(context),
        ),
      ],
    ),
  );
}

/// 滑块行：标题 + 副标题在上，滑块与数值在标题右侧。
class SettingsSliderRow extends StatelessWidget {
  const SettingsSliderRow({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.divisions,
    this.label,
    this.enabled = true,
  });

  final String title;
  final String? subtitle;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final String? label;
  final ValueChanged<double> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) => SettingsRow(
    title: title,
    subtitle: subtitle,
    enabled: enabled,
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 180,
          child: Slider(
            value: value,
            min: min,
            max: max,
            divisions: divisions,
            onChanged: enabled ? onChanged : null,
          ),
        ),
        if (label != null) ...[
          const SizedBox(width: 8),
          Text(
            label!,
            style: TextStyle(
              fontSize: 13,
              color: AppDesignTokens.inkMutedOf(context),
            ),
          ),
        ],
      ],
    ),
  );
}
