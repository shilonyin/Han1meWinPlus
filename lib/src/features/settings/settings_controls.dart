import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../shared/press_scale.dart';
import '../shared/hero_theme.dart';

class SettingsSwitch extends StatelessWidget {
  const SettingsSwitch({
    required this.value,
    required this.onChanged,
    super.key,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Switch(
      value: value,
      onChanged: onChanged,
      activeTrackColor: onChanged == null ? null : scheme.primary,
      activeThumbColor: onChanged == null ? null : scheme.onPrimary,
      inactiveTrackColor: AppDesignTokens.switchTrackOffOf(context),
      inactiveThumbColor: Colors.white,
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
  }
}

/// 保留 Material 的键盘步进和读屏增减操作，轨道随主题色变化。
class SettingsSlider extends StatelessWidget {
  const SettingsSlider({
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
    this.divisions,
    super.key,
  });

  final double value;
  final ValueChanged<double>? onChanged;
  final double min;
  final double max;
  final int? divisions;

  @override
  Widget build(BuildContext context) {
    final accent = AppDesignTokens.accentOf(context);
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 5,
        trackShape: const RoundedRectSliderTrackShape(),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
        tickMarkShape: SliderTickMarkShape.noTickMark,
        activeTrackColor: accent,
        inactiveTrackColor: AppDesignTokens.strokeOf(context),
        thumbColor: accent,
        overlayColor: accent.withValues(alpha: .14),
      ),
      child: Slider(
        value: value.clamp(min, max),
        min: min,
        max: max,
        divisions: divisions,
        onChanged: onChanged,
      ),
    );
  }
}

/// 分段按本地化文案排版，放大文字时整项换行，保留完整的选项名。
class SettingsSegments<T> extends StatelessWidget {
  const SettingsSegments({
    required this.options,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final List<(T, String, IconData)> options;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(AppRadius.xs);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppDesignTokens.fieldFillOf(context),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final (option, label, icon) in options)
              Semantics(
                button: true,
                selected: option == value,
                child: AnimatedContainer(
                  duration: motionDuration(context, AppMotion.brief),
                  curve: AppMotion.settle,
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    color: option == value
                        ? Color.alphaBlend(
                            scheme.primary.withValues(
                              alpha: heroIsDark(context) ? .12 : 0,
                            ),
                            AppDesignTokens.surfaceRaisedOf(context),
                          )
                        : Colors.transparent,
                    border: Border.all(
                      color: option == value
                          ? AppDesignTokens.strokeOf(context)
                          : Colors.transparent,
                    ),
                  ),
                  child: PressScale(
                    scale: .98,
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        borderRadius: radius,
                        onTap: () {
                          if (value != option) onChanged(option);
                        },
                        focusColor: scheme.primary.withValues(alpha: .14),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                icon,
                                size: 17,
                                color: option == value
                                    ? scheme.primary
                                    : scheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  label,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: option == value
                                        ? scheme.primary
                                        : scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 单选项保留完整说明，选中和焦点各用独立的视觉提示。
class SettingsChoice extends StatelessWidget {
  const SettingsChoice({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    required this.selected,
    required this.onTap,
    this.compact = false,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final bool selected;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = scheme.primary;
    final radius = BorderRadius.circular(AppRadius.sm);
    return Semantics(
      checked: selected,
      inMutuallyExclusiveGroup: true,
      child: AnimatedContainer(
        duration: motionDuration(context, AppMotion.brief),
        curve: AppMotion.settle,
        decoration: BoxDecoration(
          color: accent.withValues(
            alpha: selected ? (compact ? .09 : .055) : 0,
          ),
          borderRadius: radius,
        ),
        child: PressScale(
          scale: compact ? .99 : .997,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              borderRadius: radius,
              hoverColor: accent.withValues(alpha: .055),
              focusColor: accent.withValues(alpha: .16),
              child: Padding(
                padding: compact
                    ? const EdgeInsets.symmetric(horizontal: 12, vertical: 10)
                    : const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: compact ? 24 : 40),
                  child: Row(
                    children: [
                      if (icon != null) ...[
                        Icon(
                          icon,
                          size: 22,
                          color: selected
                              ? accent
                              : AppDesignTokens.inkSubtleOf(context),
                        ),
                        const SizedBox(width: 16),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: TextStyle(
                                color: AppDesignTokens.inkOf(context),
                                fontSize: compact ? 14 : 15,
                                fontWeight: selected
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                            ),
                            if (subtitle != null &&
                                subtitle!.isNotEmpty &&
                                subtitle != title) ...[
                              const SizedBox(height: 4),
                              Text(
                                subtitle!,
                                style: TextStyle(
                                  color: AppDesignTokens.inkSubtleOf(context),
                                  fontSize: 13,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      if (selected)
                        Icon(Symbols.check_rounded, color: accent, size: 20)
                      else
                        const SizedBox.square(dimension: 20),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
