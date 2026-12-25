import 'package:flutter/material.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/loading_indicators.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../../core/app_radius.dart';
import '../../core/app_design_tokens.dart';
import '../../data/local/comic_store.dart';
import '../../data/local/watch_repository.dart';
import '../../data/local/webdav_sync_service.dart';
import '../../data/local/library_repository.dart';
import '../../core/settings.dart';
import '../comics/comic_pages.dart' show readingStoreProvider;
import '../shared/app_toast.dart';
import '../shared/press_scale.dart';
import 'settings_card_list.dart';
import 'settings_controller.dart';
import '../shared/hero_theme.dart';
import 'settings_sub_page.dart';
import 'settings_pane_scope.dart';
import '../shared/app_top_bar.dart';

class WebDavSettingsPage extends ConsumerStatefulWidget {
  const WebDavSettingsPage({super.key});

  @override
  ConsumerState<WebDavSettingsPage> createState() => _WebDavSettingsPageState();
}

class _WebDavSettingsPageState extends ConsumerState<WebDavSettingsPage> {
  /// 二级页在右侧内容区里切换显示，而不是 push 一个全屏路由（见 [SettingsSubPageScope]）。
  var _showConfiguration = false;
  var _syncing = false;

  @override
  Widget build(BuildContext context) {
    if (_showConfiguration) {
      return SettingsSubPageScope(
        onBack: () => setState(() => _showConfiguration = false),
        child: const WebDavConfigurationPage(),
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
          : AppBar(
              leading: settingsSubPageBack(context),
              title: Text(l10n.webDavSettings),
            ),
      body: SettingsSubPageBody(
        child: ListView(
          children: [
            // 设计稿顶部的「已连接」状态卡：一眼看出连的是哪台服务器、上次同步什么时候。
            // 没配置时显示「未配置」，引导去填地址 —— 比一个孤零零的开关有用得多。
            _WebDavStatusCard(settings: settings),
            // 这五项的卡不带小标题（页头已经写着「WebDAV 设置」，再加一行「WebDAV」只是重复）。
            SettingsCardList(
              children: [
                SettingsCardItem(
                  title: l10n.webDavSync,
                  trailing: Switch(
                    value: settings.webDavEnabled,
                    onChanged: (value) => controller.saveChanges(
                      (current) => current.copyWith(
                        webDavEnabled: value,
                        webDavHistorySync: value
                            ? current.webDavHistorySync
                            : false,
                        webDavFavoriteSync: value
                            ? current.webDavFavoriteSync
                            : false,
                      ),
                    ),
                  ),
                ),
                SettingsCardItem(
                  title: l10n.watchHistorySync,
                  trailing: Switch(
                    value: settings.webDavHistorySync,
                    onChanged: settings.webDavEnabled
                        ? (value) => controller.saveChanges(
                            (current) =>
                                current.copyWith(webDavHistorySync: value),
                          )
                        : null,
                  ),
                ),
                SettingsCardItem(
                  title: l10n.favoriteSync,
                  trailing: Switch(
                    value: settings.webDavFavoriteSync,
                    onChanged: settings.webDavEnabled
                        ? (value) => controller.saveChanges(
                            (current) =>
                                current.copyWith(webDavFavoriteSync: value),
                          )
                        : null,
                  ),
                ),
                SettingsCardItem(
                  title: Localizations.localeOf(context).languageCode == 'en'
                      ? 'Sync comic progress & library'
                      : '同步漫画阅读进度与书库',
                  trailing: Switch(
                    value: settings.webDavComicSync,
                    onChanged: settings.webDavEnabled
                        ? (value) => controller.saveChanges(
                            (current) =>
                                current.copyWith(webDavComicSync: value),
                          )
                        : null,
                  ),
                ),
                SettingsCardItem(
                  title: Localizations.localeOf(context).languageCode == 'en'
                      ? 'Auto-sync on startup'
                      : '启动时自动静默同步',
                  trailing: Switch(
                    value: settings.webDavAutoSync,
                    onChanged: settings.webDavEnabled
                        ? (value) => controller.saveChanges(
                            (current) =>
                                current.copyWith(webDavAutoSync: value),
                          )
                        : null,
                  ),
                ),
                SettingsCardItem(
                  title: l10n.webDavConfiguration,
                  trailing: const Icon(Symbols.chevron_right_rounded),
                  onTap: () => setState(() => _showConfiguration = true),
                ),
                SettingsCardItem(
                  title: l10n.syncWatchHistoryNow,
                  trailing: _syncing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : null,
                  onTap: _syncing ? null : () => _sync(context, ref, settings),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _sync(
    BuildContext context,
    WidgetRef ref,
    AppSettings settings,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    if (!settings.webDavEnabled) {
      showAppToast(context, l10n.webDavDisabled, icon: Symbols.info_rounded);
      return;
    }
    setState(() => _syncing = true);
    final dio = Dio();
    try {
      final service = WebDavSyncService(dio);
      if (settings.webDavHistorySync) {
        final local = await ref.read(watchProvider.future);
        final merged = await service.syncWatchState(settings, local);
        await ref.read(watchProvider.notifier).replace(merged);
      }
      if (settings.webDavFavoriteSync) {
        final local = await ref.read(libraryProvider.future);
        final merged = await service.syncFavorites(settings, local.favorites);
        await ref.read(libraryProvider.notifier).replaceFavorites(merged);
      }
      if (settings.webDavComicSync) {
        final readerStore = ComicReaderStore();
        final localReader = await readerStore.load();
        final mergedReader = await service.syncComicReaderState(
          settings,
          localReader,
        );
        await readerStore.save(mergedReader);
        ref.invalidate(readingStoreProvider);
        final localComicLib = await ref.read(comicLibraryProvider.future);
        final mergedComicLib = await service.syncComicLibrary(
          settings,
          localComicLib,
        );
        for (final item in mergedComicLib.favorites) {
          await ref.read(comicLibraryProvider.notifier).setFavorite(item, true);
        }
        for (final item in mergedComicLib.watchLater) {
          await ref
              .read(comicLibraryProvider.notifier)
              .setWatchLater(item, true);
        }
      }
      await ref.read(settingsProvider.notifier).saveChanges(
        (current) => current.copyWith(
          lastWebDavSyncAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      if (context.mounted) {
        showAppToast(
          context,
          isEn ? 'WebDAV sync completed' : 'WebDAV 同步完成',
          icon: Symbols.cloud_done_rounded,
        );
      }
    } catch (error) {
      if (context.mounted) {
        final detail = error is DioException && error.response?.statusCode != null
            ? '${l10n.loadFailed(l10n.webDav)} (HTTP ${error.response!.statusCode})'
            : (error is FormatException
                  ? '${l10n.loadFailed(l10n.webDav)}: ${error.message}'
                  : l10n.loadFailed(l10n.webDav));
        showAppToast(context, detail, icon: Symbols.error_rounded);
      }
    } finally {
      dio.close(force: true);
      if (mounted) setState(() => _syncing = false);
    }
  }
}

/// 设计稿顶部的 WebDAV 状态卡：已连接 / 未配置 + 服务器地址 + 上次同步说明。
///
/// 状态只看「有没有填地址 + 同步开关是否打开」，不发请求 —— 进设置页时去打一次
/// 服务器既慢又会在离线时卡住；真正验证连通性由「立即同步」负责。
class _WebDavStatusCard extends StatelessWidget {
  const _WebDavStatusCard({required this.settings});

  final AppSettings settings;

  String _formatSyncTime(int? ms, bool isEn) {
    if (ms == null || ms <= 0) return isEn ? 'Never synced' : '尚未同步';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    String pad2(int n) => n.toString().padLeft(2, '0');
    final stamp =
        '${dt.year}-${pad2(dt.month)}-${pad2(dt.day)} ${pad2(dt.hour)}:${pad2(dt.minute)}';
    return isEn ? 'Last synced: $stamp' : '上次同步：$stamp';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    final configured = settings.webDavUrl.trim().isNotEmpty;
    final connected = configured && settings.webDavEnabled;
    final accent = connected
        ? AppDesignTokens.accentOf(context)
        : AppDesignTokens.inkSubtleOf(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      decoration: heroCardDecorationOf(
        context,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: accent,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  connected
                      ? l10n.wdConnected
                      : (configured
                            ? l10n.wdConfiguredNotSyncing
                            : l10n.wdNotConfigured),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                ),
              ),
            ],
          ),
          if (configured) ...[
            const SizedBox(height: 6),
            Text(
              settings.webDavUrl,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: AppDesignTokens.inkSubtleOf(context),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              _formatSyncTime(settings.lastWebDavSyncAt, isEn),
              style: TextStyle(
                fontSize: 11.5,
                color: AppDesignTokens.inkMutedOf(context),
              ),
            ),
          ] else ...[
            const SizedBox(height: 6),
            Text(
              l10n.wdSetupHint,
              style: TextStyle(
                fontSize: 12,
                color: AppDesignTokens.inkSubtleOf(context),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class WebDavConfigurationPage extends ConsumerStatefulWidget {
  const WebDavConfigurationPage({super.key});

  @override
  ConsumerState<WebDavConfigurationPage> createState() =>
      _WebDavConfigurationPageState();
}

class _WebDavConfigurationPageState
    extends ConsumerState<WebDavConfigurationPage> {
  late final TextEditingController _url;
  late final TextEditingController _username;
  late final TextEditingController _password;
  var _testing = false;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(settingsProvider).valueOrNull;
    _url = TextEditingController(text: settings?.webDavUrl);
    _username = TextEditingController(text: settings?.webDavUsername);
    _password = TextEditingController(text: settings?.webDavPassword);
  }

  @override
  void dispose() {
    _url.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppTopBar(
        leading: settingsSubPageBack(context),
        title: Text(l10n.webDavConfiguration),
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            TextField(
              controller: _url,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(labelText: l10n.webDavUrl),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _username,
              decoration: InputDecoration(labelText: l10n.username),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _password,
              obscureText: true,
              decoration: InputDecoration(labelText: l10n.password),
            ),
            const Spacer(),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                PressScale(
                  child: OutlinedButton.icon(
                    onPressed: _testing ? null : _testConnection,
                    icon: _testing
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Symbols.wifi_find_rounded, size: 18),
                    label: Text(
                      Localizations.localeOf(context).languageCode == 'en'
                          ? 'Test connection'
                          : '测试连接',
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                PressScale(
                  child: FilledButton(onPressed: _save, child: Text(l10n.save)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _testConnection() async {
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    setState(() => _testing = true);
    final dio = Dio();
    try {
      final candidate = (ref.read(settingsProvider).valueOrNull ??
              const AppSettings())
          .copyWith(
            webDavUrl: _url.text.trim(),
            webDavUsername: _username.text.trim(),
            webDavPassword: _password.text,
          );
      final code = await WebDavSyncService(dio).testConnection(candidate);
      if (!mounted) return;
      showAppToast(
        context,
        isEn
            ? 'Connection succeeded (HTTP $code)'
            : 'WebDAV 连接测试成功（HTTP $code）',
        icon: Symbols.check_circle_rounded,
      );
    } catch (error) {
      if (!mounted) return;
      final msg = error is DioException && error.response?.statusCode != null
          ? 'HTTP ${error.response!.statusCode}'
          : '$error';
      showAppToast(
        context,
        isEn ? 'Connection failed: $msg' : '连接测试失败：$msg',
        icon: Symbols.error_rounded,
      );
    } finally {
      dio.close(force: true);
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _save() async {
    await ref
        .read(settingsProvider.notifier)
        .saveChanges(
          (current) => current.copyWith(
            webDavUrl: _url.text.trim(),
            webDavUsername: _username.text.trim(),
            webDavPassword: _password.text,
          ),
        );
    if (!mounted) return;
    final subPageBack = SettingsSubPageScope.maybeOnBack(context);
    if (subPageBack != null) {
      subPageBack();
    } else {
      Navigator.pop(context);
    }
  }
}
