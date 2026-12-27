import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/loading_indicators.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import 'settings_controller.dart';
import 'keyframes_page.dart';
import 'player_settings_page.dart';
import 'settings_card_list.dart';
import 'settings_sub_page.dart';
import 'settings_pane_scope.dart';

class PlaybackSettingsPage extends ConsumerStatefulWidget {
  const PlaybackSettingsPage({super.key});

  @override
  ConsumerState<PlaybackSettingsPage> createState() =>
      _PlaybackSettingsPageState();
}

class _PlaybackSettingsPageState extends ConsumerState<PlaybackSettingsPage> {
  /// 二级页在右侧内容区里切换显示，而不是 push 一个全屏路由（见 [SettingsSubPageScope]）：
  /// push 会把左侧分类栏整个盖住，退出后还得重新点一次分类才能回来。
  String? _subPage;

  @override
  Widget build(BuildContext context) {
    if (_subPage == 'player') {
      return SettingsSubPageScope(
        onBack: () => setState(() => _subPage = null),
        child: const PlayerSettingsPage(),
      );
    }
    if (_subPage == 'keyframes') {
      return SettingsSubPageScope(
        onBack: () => setState(() => _subPage = null),
        child: const KeyframesPage(),
      );
    }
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
          : AppBar(title: Text(l10n.playbackSettings)),
      body: SettingsSubPageBody(child: ListView(
        children: [
          SettingsCardList(
            children: [
              SettingsCardItem(
                title: l10n.playerSettings,
                trailing: const Icon(Symbols.chevron_right_rounded),
                onTap: () => setState(() => _subPage = 'player'),
              ),
              SettingsMenuItem(
                title: l10n.preferredQuality,
                value: settings.preferredQuality,
                options: const [480, 720, 1080, 2160],
                label: (value) => value == 2160 ? '4K' : '${value}p',
                onSelected: (value) => controller.saveChanges(
                  (current) => current.copyWith(preferredQuality: value),
                ),
              ),
              SettingsCardItem(
                title: l10n.resumePlayback,
                subtitle: l10n.resumePlaybackDescription,
                trailing: Switch(
                  value: settings.resumePlayback,
                  onChanged: (value) => controller.saveChanges(
                    (current) => current.copyWith(resumePlayback: value),
                  ),
                ),
              ),
              SettingsCardItem(
                title: l10n.autoPlayOnOpen,
                trailing: Switch(
                  value: settings.autoPlayOnOpen,
                  onChanged: (value) => controller.saveChanges(
                    (current) => current.copyWith(autoPlayOnOpen: value),
                  ),
                ),
              ),
              SettingsCardItem(
                title: l10n.incognitoPlayback,
                trailing: Switch(
                  value: settings.incognitoPlayback,
                  onChanged: (value) => controller.saveChanges(
                    (current) => current.copyWith(incognitoPlayback: value),
                  ),
                ),
              ),
              SettingsCardItem(
                title: l10n.psAutoNext,
                trailing: Switch(
                  value: settings.autoPlayNext,
                  onChanged: (value) => controller.saveChanges(
                    (current) => current.copyWith(autoPlayNext: value),
                  ),
                ),
              ),
              SettingsCardItem(
                title: l10n.loopPlayback,
                trailing: Switch(
                  value: settings.loopPlayback,
                  onChanged: (value) => controller.saveChanges(
                    (current) => current.copyWith(loopPlayback: value),
                  ),
                ),
              ),
              SettingsMenuItem(
                title: l10n.defaultPlaybackSpeed,
                value: settings.defaultPlaybackSpeed,
                options: const [.5, .75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0],
                label: (value) =>
                    '${value.toStringAsFixed(value == value.roundToDouble() ? 1 : 2)}×',
                onSelected: (value) => controller.saveChanges(
                  (current) => current.copyWith(defaultPlaybackSpeed: value),
                ),
              ),
              SettingsMenuItem(
                title: l10n.longPressPlaybackSpeed,
                value: settings.longPressPlaybackSpeed,
                options: const [1.0, 1.5, 2.0, 2.5, 3.0],
                label: (value) =>
                    '${value.toStringAsFixed(value == value.roundToDouble() ? 1 : 2)}×',
                onSelected: (value) => controller.saveChanges(
                  (current) => current.copyWith(longPressPlaybackSpeed: value),
                ),
              ),
              SettingsMenuItem(
                title: l10n.seekSensitivity,
                value: settings.seekSensitivity,
                options: const [.1, .2, .3, .4, .5, .6, .7, .8, .9, 1.0],
                label: (value) =>
                    l10n.seekSensitivityValue((value * 100).round()),
                onSelected: (value) => controller.saveChanges(
                  (current) => current.copyWith(seekSensitivity: value),
                ),
              ),
              SettingsCardItem(
                title: l10n.keyframesEnabled,
                trailing: Switch(
                  value: settings.keyframesEnabled,
                  onChanged: (value) => controller.saveChanges(
                    (current) => current.copyWith(keyframesEnabled: value),
                  ),
                ),
              ),
            ],
          ),
          SettingsCardList(
            title: l10n.pbControlsBar,
            children: [
              SettingsMenuItem(
                title: l10n.playerControlsTimeout,
                value: settings.playerControlsTimeoutSeconds,
                options: const [2, 3, 4, 5, 6, 8, 10, 15],
                label: (value) => l10n.seconds(value),
                onSelected: (value) => controller.saveChanges(
                  (current) =>
                      current.copyWith(playerControlsTimeoutSeconds: value),
                ),
              ),
            ],
          ),
        ],
      )),
    );
  }
}
