import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:dio/dio.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_dialog.dart';
import '../../core/app_identity.dart';
import '../../core/app_info.dart';
import '../../core/app_radius.dart';
import '../../data/remote/update_checker.dart';
import '../../data/local/update_installer.dart';
import '../shared/app_logo_lockup.dart';
import '../shared/app_toast.dart';
import '../shared/press_scale.dart';
import '../shared/release_notes_view.dart';
import 'settings_pane_scope.dart';
import 'settings_sub_page.dart';
import 'settings_controller.dart';
import 'settings_card_list.dart';
import '../shared/hero_theme.dart';

/// 关于页样式锚点。颜色统一取 [AppDesignTokens] 与主题，
/// 文字灰只用 ink / inkSubtle / inkMuted 三种。
class AboutPage extends ConsumerWidget {
  const AboutPage({super.key});

  Future<void> _open(String url) =>
      launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final version = ref.watch(packageInfoProvider).valueOrNull?.version ?? '';
    final settings = ref.watch(settingsProvider).valueOrNull;

    final project = SettingsCardList(
      children: [
        SettingsCardItem(
          leading: const Icon(Symbols.balance_rounded),
          trailing: const Icon(Symbols.open_in_new_rounded),
          title: AppLocalizations.of(context)!.aboutLicense,
          subtitle: 'GNU AGPL-3.0',
          onTap: () => _open('$repoUrl/blob/HEAD/LICENSE'),
        ),
        SettingsCardItem(
          leading: const Icon(Symbols.public_rounded),
          trailing: const Icon(Symbols.open_in_new_rounded),
          title: AppLocalizations.of(context)!.aboutHomepage,
          subtitle: repoUrl.replaceFirst('https://', ''),
          onTap: () => _open(repoUrl),
        ),
        SettingsCardItem(
          leading: const Icon(Symbols.account_tree_rounded),
          trailing: const Icon(Symbols.open_in_new_rounded),
          title: AppLocalizations.of(context)!.aboutUpstream,
          subtitle: 'Han1mePlus',
          onTap: () => _open(upstreamRepoUrl),
        ),
        SettingsCardItem(
          leading: const Icon(Symbols.bug_report_rounded),
          trailing: const Icon(Symbols.open_in_new_rounded),
          title: AppLocalizations.of(context)!.aboutReportIssue,
          subtitle: 'GitHub Issues',
          onTap: () => _open('$repoUrl/issues/new/choose'),
        ),
      ],
    );
    return Scaffold(
      backgroundColor: AppDesignTokens.pageBackgroundOf(context),
      appBar: embeddedInSettingsPanes(context)
          ? null
          : AppBar(title: Text(l10n.aboutTitle)),
      body: SettingsSubPageBody(
        child: ListView(
          children: [
            _AboutHeader(
              version: version,
              onCheckUpdate: () =>
                  _checkUpdate(context, ref, settings?.useUpdateMirror ?? true),
            ),
            const SizedBox(height: 16),
            project,
            const _DisclaimerCard(),
            const _DeveloperModeCard(),
            const _CopyrightFooter(),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  // ignore: unused_element
  Future<void> _showChangelog(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) async {
    final release = await ref.read(updateCheckerProvider).latestRelease();
    if (!context.mounted) return;
    if (release == null) {
      showAppToast(
        context,
        l10n.changelogUnavailable,
        icon: Symbols.error_rounded,
      );
      return;
    }
    final notes = release.body.trim();
    await showAppDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('${l10n.changelog} · ${release.tagName}'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 400),
          child: SingleChildScrollView(
            child: Text(notes.isEmpty ? l10n.changelogUnavailable : notes),
          ),
        ),
        actions: [
          PressScale(
            child: TextButton(
              onPressed: () => launchUrl(
                Uri.parse(release.htmlUrl),
                mode: LaunchMode.externalApplication,
              ),
              child: Text(l10n.githubRepository),
            ),
          ),
          PressScale(
            child: FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(
                MaterialLocalizations.of(dialogContext).closeButtonLabel,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ignore: unused_element
  Future<void> _showAcknowledgements(
    BuildContext context,
    AppLocalizations l10n,
  ) => showAppDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l10n.acknowledgements),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Text(l10n.acknowledgementsBody),
      ),
      actions: [
        PressScale(
          child: TextButton(
            onPressed: () => launchUrl(
              Uri.parse(upstreamRepoUrl),
              mode: LaunchMode.externalApplication,
            ),
            child: Text(l10n.upstreamProject),
          ),
        ),
        PressScale(
          child: FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(
              MaterialLocalizations.of(dialogContext).closeButtonLabel,
            ),
          ),
        ),
      ],
    ),
  );

  Future<void> _checkUpdate(
    BuildContext context,
    WidgetRef ref,
    bool useUpdateMirror,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final checker = ref.read(updateCheckerProvider);
    final update = await checker.check();
    if (!context.mounted) return;
    if (update == null) {
      // 网络不可用或额度用尽时会拿不到任何数据，不能把它说成「已是最新版本」。
      if (checker.lastCallFailed) {
        showAppToast(
          context,
          l10n.updateCheckFailed,
          icon: Symbols.error_rounded,
        );
      } else {
        showAppToast(
          context,
          l10n.latestVersion,
          icon: Symbols.check_circle_rounded,
        );
      }
      return;
    }
    await showAppDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.newVersionAvailable(update.tagName)),
        // 与启动自检共用同一套结构化渲染：两处原本都直接 `Text(body)`，
        // 只改一处会让「设置 → 关于」里看到的还是旧的挤成一团的排版。
        content: ReleaseNotesBody(
          body: update.body,
          fallbackText: update.downloadUrl.isEmpty
              ? l10n.noInstallableApk
              : l10n.newVersionReleased,
        ),
        actions: [
          PressScale(
            child: TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(l10n.later),
            ),
          ),
          PressScale(
            child: FilledButton(
              onPressed: update.downloadUrl.isEmpty
                  ? null
                  : () async {
                      Navigator.pop(dialogContext);
                      await UpdateInstaller(Dio()).downloadAndInstall(
                        update.downloadUrl,
                        (_) {},
                        useMirror: useUpdateMirror,
                        expectedSha256: update.sha256,
                      );
                    },
              child: Text(l10n.updateNow),
            ),
          ),
        ],
      ),
    );
  }
}

/// 顶部信息卡：横版锁标 + 版本说明 + 「检查更新」按钮 —— 白卡承载。
///
/// 设计稿（`7330_v6_about.png`）的结构：
///   ① 第一行：横版锁标（图标 + 字标，约 190×44）
///   ② 第二行：**版本 1.1.28+39 · Windows 桌面端**（12 号灰字，与锁标左对齐）
///   ③ 右侧：淡粉底、粉字的「检查更新」胶囊按钮
///
/// 原来把版本写在同一行右侧，按钮又是实心主题色 —— 和设计稿比，
/// 前者让锁标那一行挤在一起、后者视觉上过重（整页只有这一个按钮，
/// 用淡色胶囊就够醒目了）。
class _AboutHeader extends StatelessWidget {
  const _AboutHeader({required this.version, required this.onCheckUpdate});

  final String version;
  final VoidCallback onCheckUpdate;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: heroCardDecorationOf(
        context,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Wrap(
        spacing: 20,
        runSpacing: 12,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppLogoLockup(height: 40, semanticsLabel: appName),
              const SizedBox(height: 10),
              Text(
                '${version.isEmpty ? l10n.aboutVersionNone : l10n.aboutVersion(version)} · ${l10n.thirdPartyClient}',
                style: TextStyle(
                  fontSize: 13,
                  color: AppDesignTokens.inkSubtleOf(context),
                ),
              ),
            ],
          ),
          PressScale(
            child: FilledButton.tonalIcon(
              onPressed: onCheckUpdate,
              icon: const Icon(Symbols.update_rounded, size: 18),
              label: Text(l10n.checkUpdates),
            ),
          ),
        ],
      ),
    );
  }
}

class _DisclaimerCard extends StatelessWidget {
  const _DisclaimerCard();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return SettingsCardList(
      title: l10n.aboutDisclaimer,
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            [
              l10n.aboutDisclaimerContent,
              l10n.aboutDisclaimerRisk,
              l10n.aboutDisclaimerBody,
            ].join('\n'),
            style: TextStyle(
              fontSize: 13,
              height: 1.7,
              color: AppDesignTokens.inkSubtleOf(context),
            ),
          ),
        ),
      ],
    );
  }
}

class _DeveloperModeCard extends ConsumerWidget {
  const _DeveloperModeCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final settings = ref.watch(settingsProvider).valueOrNull;
    final controller = ref.read(settingsProvider.notifier);
    return SettingsCardList(
      title: l10n.aboutDeveloperOptions,
      children: [
        SettingsCardItem(
          leading: const Icon(Symbols.code_rounded),
          title: l10n.developerMode,
          subtitle: l10n.developerModeDescription,
          trailing: Switch(
            value: settings?.developerMode ?? false,
            onChanged: (value) => controller.saveChanges(
              (current) => current.copyWith(developerMode: value),
            ),
          ),
        ),
      ],
    );
  }
}

/// 页脚版权行（设计稿最底部那行居中灰字）。
class _CopyrightFooter extends StatelessWidget {
  const _CopyrightFooter();

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: EdgeInsets.symmetric(vertical: 8),
      child: Text(
        AppLocalizations.of(context)!.aboutFooter,
        style: TextStyle(
          fontSize: 11,
          color: AppDesignTokens.inkMutedOf(context),
        ),
      ),
    ),
  );
}
