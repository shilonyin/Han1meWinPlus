import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/app_localizations.dart';
import 'settings_controls.dart';
import 'settings_list.dart';
import '../../core/app_design_tokens.dart';
import '../../core/settings.dart';
import 'settings_controller.dart';
import 'settings_pane_scope.dart';
import 'settings_sub_page.dart';

class LanguageSettingsPage extends ConsumerWidget {
  const LanguageSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final current =
        ref.watch(settingsProvider).valueOrNull?.language ?? AppLanguage.system;

    final options = [
      (AppLanguage.system, l10n.systemDefault, l10n.followSystem),
      (
        AppLanguage.simplifiedChinese,
        l10n.simplifiedChinese,
        l10n.languageSimplifiedNative,
      ),
      (
        AppLanguage.traditionalChinese,
        l10n.traditionalChinese,
        l10n.languageTraditionalNative,
      ),
      (AppLanguage.english, l10n.english, l10n.languageEnglishNative),
    ];
    return Scaffold(
      appBar: embeddedInSettingsPanes(context)
          ? null
          : AppBar(title: Text(l10n.languageSettings)),
      body: SettingsSubPageBody(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            SettingsSection(
              margin: const EdgeInsets.only(bottom: 12),
              tiles: [
                for (final (language, title, subtitle) in options)
                  SettingsChoice(
                    title: title,
                    subtitle: subtitle,

                    selected: current == language,
                    onTap: () => _select(ref, language),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                l10n.languageSwitchHint,
                style: TextStyle(
                  color: AppDesignTokens.inkSubtleOf(context),
                  fontSize: 13,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _select(WidgetRef ref, AppLanguage next) {
    ref
        .read(settingsProvider.notifier)
        .saveChanges((settings) => settings.copyWith(language: next));
  }
}
