import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/loading_indicators.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../../core/app_radius.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_motion.dart';
import '../../core/color_contrast.dart';
import '../../core/app_notifications.dart';
import '../../core/settings.dart';
import '../../core/system_tray.dart';
import '../../core/window_backdrop.dart';
import '../../core/window_chrome.dart';
import '../../app/app_theme.dart';
import '../shared/hover_zoom.dart';
import '../shared/press_scale.dart';
import '../shared/hero_theme.dart';
import 'color_compass_dialog.dart';
import 'option_settings_dialog.dart';
import 'settings_controller.dart';
import 'settings_controls.dart';
import 'settings_card_list.dart';
import 'settings_sub_page.dart';
import 'settings_pane_scope.dart';

class ThemeSettingsPage extends ConsumerStatefulWidget {
  const ThemeSettingsPage({super.key});

  @override
  ConsumerState<ThemeSettingsPage> createState() => _ThemeSettingsPageState();
}

class _ThemeSettingsPageState extends ConsumerState<ThemeSettingsPage> {
  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider).valueOrNull;
    if (settings == null) {
      return const Scaffold(
        body: Center(child: M3EContainedLoadingIndicator()),
      );
    }
    final controller = ref.read(settingsProvider.notifier);
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: embeddedInSettingsPanes(context)
          ? null
          : AppBar(title: Text(l10n.themeAndColor)),
      body: SettingsSubPageBody(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            if (!embeddedInSettingsPanes(context))
              const Padding(
                padding: EdgeInsets.only(bottom: 16),
                child: ThemeSelectionSummary(),
              ),
            _ColorSchemeCard(
              settings: settings,
              onMode: (mode) => controller.saveChanges(
                (current) => current.copyWith(themeMode: mode),
              ),
              onPick: (color) => controller.saveChanges(
                (current) =>
                    current.copyWith(useMonetColors: false, themeColor: color),
              ),
              onCustom: () => _pickThemeColor(context, controller, settings),
            ),
            SettingsCardList(
              title: l10n.appearanceAndDisplay,
              children: [
                SettingsCardItem(
                  title: l10n.dynamicColor,
                  subtitle: l10n.thMonetHint,
                  trailing: Switch(
                    value: settings.useMonetColors,
                    onChanged: (value) => controller.saveChanges(
                      (current) => current.copyWith(useMonetColors: value),
                    ),
                  ),
                ),
                SettingsCardItem(
                  title: l10n.amoledMode,
                  subtitle: l10n.amoledModeDescription,
                  trailing: Switch(
                    value: settings.amoledMode,
                    onChanged: (value) => controller.saveChanges(
                      (current) => current.copyWith(amoledMode: value),
                    ),
                  ),
                ),
                SettingsSliderItem(
                  title: l10n.textSize,
                  value: settings.textScale,
                  min: .8,
                  // 上限 2.0 是 WCAG 1.4.4（调整文本大小）要求的下限：文字要能放大到 200%。
                  // 原来封顶 1.4，低视力用户没有可用的放大余量。下限仍是 .8（可缩小），
                  // 档位从 6 加到 12 —— 区间翻倍还保持原来的步长（0.1），手感不变。
                  max: 2.0,
                  divisions: 12,
                  label: '${(settings.textScale * 100).round()}%',
                  onChanged: (value) => controller.saveChanges(
                    (current) => current.copyWith(textScale: value),
                  ),
                ),
                if (WindowChrome.isSupported) ...[
                  if (SystemTray.isSupported)
                    SettingsCardItem(
                      title: l10n.minimizeToTray,
                      subtitle: l10n.minimizeToTrayDescription,
                      trailing: Switch(
                        value: settings.minimizeToTray,
                        onChanged: (value) => controller.saveChanges(
                          (current) => current.copyWith(minimizeToTray: value),
                        ),
                      ),
                    ),
                  if (AppNotifications.isSupported)
                    SettingsCardItem(
                      title: l10n.notifications,
                      subtitle: l10n.notificationsDescription,
                      trailing: Switch(
                        value: settings.notificationsEnabled,
                        onChanged: (value) => controller.saveChanges(
                          (current) =>
                              current.copyWith(notificationsEnabled: value),
                        ),
                      ),
                    ),
                  if (WindowBackdropEffect.isSupported)
                    SettingsCardItem(
                      title: l10n.windowBackdrop,
                      subtitle: _backdropLabel(l10n, settings.windowBackdrop),
                      trailing: const Icon(Symbols.chevron_right_rounded),
                      onTap: () =>
                          _pickWindowBackdrop(context, controller, settings),
                    ),
                ],
                // 「主题模式」那一节（材质 / 染色 / 渲染 / 波纹 / 对比度）已删除：
                // 玻璃停用后这些选项无处生效，决策见 `docs/ui-polish.md`。
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 窗口材质三档（Windows 系统材质）：走统一的选项弹层。
  Future<void> _pickWindowBackdrop(
    BuildContext context,
    SettingsController controller,
    AppSettings settings,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final selected = await showOptionSettingsDialog<WindowBackdrop>(
      context: context,
      title: l10n.windowBackdrop,
      current: settings.windowBackdrop,
      options: WindowBackdrop.values,
      label: (backdrop) => _backdropLabel(l10n, backdrop),
    );
    if (selected == null || selected == settings.windowBackdrop) return;
    await controller.saveChanges(
      (current) => current.copyWith(windowBackdrop: selected),
    );
  }

  /// 配色方案：直接打开调色罗盘 —— 里面既有预设色板也有色轮，
  /// 不用像原来那样先弹一个只放预设的弹层、再点「自定义」进罗盘（中间白跑一趟）。
  Future<void> _pickThemeColor(
    BuildContext context,
    SettingsController controller,
    AppSettings settings,
  ) async {
    final result = await showColorCompassDialog(
      context,
      initial: AppThemeColor.custom.swatchColor(settings.customThemeColor),
      customHex: settings.customThemeColor,
      currentPreset: settings.useMonetColors ? null : settings.themeColor,
    );
    switch (result) {
      case ColorPresetResult(:final preset):
        await controller.saveChanges(
          (current) =>
              current.copyWith(useMonetColors: false, themeColor: preset),
        );
      case CustomColorResult(:final color):
        final hex = color
            .toARGB32()
            .toRadixString(16)
            .padLeft(8, '0')
            .substring(2)
            .toUpperCase();
        await controller.saveChanges(
          (current) => current.copyWith(
            useMonetColors: false,
            themeColor: AppThemeColor.custom,
            customThemeColor: hex,
          ),
        );
      case null:
        break;
    }
  }
}

class ThemeSelectionSummary extends ConsumerWidget {
  const ThemeSelectionSummary({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider).valueOrNull;
    if (settings == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context)!;
    final name = settings.useMonetColors
        ? l10n.thDynamicColor
        : themeColorLabel(l10n, settings.themeColor);
    final swatch = settings.useMonetColors
        ? AppDesignTokens.accentOf(context)
        : settings.themeColor.swatchColor(settings.customThemeColor);
    final hex = swatch.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase();
    return Wrap(
      spacing: 10,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: swatch,
                shape: BoxShape.circle,
                border: Border.all(color: heroInkOf(context).withValues(alpha: .20)),
              ),
              child: const SizedBox.square(dimension: 10),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                name,
                style: TextStyle(
                  color: heroInkOf(context),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        Text(
          '#$hex',
          style: TextStyle(
            fontSize: 13,
            color: heroInkSubtleOf(context),
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _ColorSchemeCard extends StatelessWidget {
  const _ColorSchemeCard({
    required this.settings,
    required this.onMode,
    required this.onPick,
    required this.onCustom,
  });

  final AppSettings settings;
  final ValueChanged<AppThemeMode> onMode;
  final ValueChanged<AppThemeColor> onPick;
  final VoidCallback onCustom;

  static const _presets = [
    AppThemeColor.white,
    AppThemeColor.rose,
    AppThemeColor.pink,
    AppThemeColor.orange,
    AppThemeColor.amber,
    AppThemeColor.green,
    AppThemeColor.teal,
    AppThemeColor.blue,
    AppThemeColor.indigo,
    AppThemeColor.purple,
  ];

  @override
  Widget build(BuildContext context) {
    final current = settings.useMonetColors ? null : settings.themeColor;
    final l10n = AppLocalizations.of(context)!;
    final titleStyle = TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w500,
      color: AppDesignTokens.inkOf(context),
    );
    return Container(
      decoration: BoxDecoration(
        color: heroCardFillOf(context),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 8,
            children: [
              Text(l10n.themeMode, style: titleStyle),
              SettingsSegments(
                options: [
                  (
                    AppThemeMode.system,
                    l10n.followSystem,
                    Symbols.desktop_windows_rounded,
                  ),
                  (AppThemeMode.light, l10n.light, Symbols.light_mode_rounded),
                  (AppThemeMode.dark, l10n.dark, Symbols.dark_mode_rounded),
                ],
                value: settings.themeMode,
                onChanged: onMode,
              ),
            ],
          ),
          Divider(
            height: 24,
            thickness: 1,
            color: heroInkOf(context).withValues(alpha: .075),
          ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 8,
            children: [
              Text(l10n.thColorScheme, style: titleStyle),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 4,
                runSpacing: 6,
                children: [
                  for (final preset in _presets)
                    _ColorChoice(
                      name: themeColorLabel(l10n, preset),
                      color: preset.swatchColor(settings.customThemeColor),
                      selected: preset == current,
                      onTap: () => onPick(preset),
                    ),
                  if (current == AppThemeColor.custom)
                    _ColorChoice(
                      name: l10n.colorCustom,
                      color: AppThemeColor.custom.swatchColor(settings.customThemeColor),
                      selected: true,
                      onTap: onCustom,
                    ),
                  PressScale(
                    child: TextButton.icon(
                      onPressed: onCustom,
                      icon: const Icon(Symbols.colorize_rounded, size: 18),
                      label: Text(l10n.thCustom),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ColorChoice extends StatelessWidget {
  const _ColorChoice({
    required this.name,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String name;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final duration = motionDuration(context, AppMotion.brief);
    final accent = AppDesignTokens.accentOf(context);
    return Tooltip(
      message: name,
      excludeFromSemantics: true,
      child: Semantics(
        label: name,
        selected: selected,
        button: true,
        child: CardHover(
          builder: (context, hovered) => PressScale(
            child: Material(
              type: MaterialType.transparency,
              child: InkResponse(
                onTap: onTap,
                radius: 20,
                focusColor: accent.withValues(alpha: .25),
                hoverColor: Colors.transparent,
                highlightColor: Colors.transparent,
                child: AnimatedContainer(
                  duration: duration,
                  curve: AppMotion.settle,
                  width: 36,
                  height: 36,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: selected
                          ? accent
                          : heroInkOf(context).withValues(alpha: hovered ? .28 : 0),
                      width: 2,
                    ),
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: heroInkOf(context).withValues(alpha: .16),
                      ),
                      color: color,
                    ),
                    child: AnimatedScale(
                      duration: duration,
                      curve: AppMotion.settle,
                      scale: selected ? 1 : 0,
                      child: Icon(
                        Symbols.check_rounded,
                        size: 16,
                        weight: 700,
                        color: resolveReadableTextColor(
                          candidate: Colors.white,
                          background: color,
                          fallback: Colors.black,
                          minimumContrast: accessibleUiMinContrast,
                        ),
                      ),
                    ),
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

String _backdropLabel(AppLocalizations l10n, WindowBackdrop backdrop) =>
    switch (backdrop) {
      WindowBackdrop.none => l10n.windowBackdropOff,
      WindowBackdrop.mica => l10n.windowBackdropMica,
      WindowBackdrop.acrylic => l10n.windowBackdropAcrylic,
    };
