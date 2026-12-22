// ignore_for_file: unused_element, prefer_interpolation_to_compose_strings
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_dialog.dart';
import '../../../l10n/app_localizations.dart';
import '../../core/app_radius.dart';
import '../../data/local/comic_source_store.dart';
import '../../data/local/preferences_store.dart';
import '../../data/remote/comic_source_config.dart';
import '../shared/press_scale.dart';
import 'comic_source_manager.dart';
import 'venerax_js_engine.dart';

/// 配置化漫画源仓库（参照 参考实现 的「漫画源仓库」布局）。
///
/// 顶部是「云端仓库」导入区，下面是统计 + 筛选 + 源列表；
/// **添加入口用右下角悬浮胶囊**，不占顶部右上角，避免和窗口按钮叠在一起。
class ComicSourcesPage extends ConsumerStatefulWidget {
  const ComicSourcesPage({super.key});

  @override
  ConsumerState<ComicSourcesPage> createState() => _ComicSourcesPageState();
}

class _ComicSourcesPageState extends ConsumerState<ComicSourcesPage> {
  @override
  void initState() {
    super.initState();
    // 参照参考实现：进入仓库页时确保源管理器已扫描过磁盘。
    ComicSourceManager.instance.ensureInit();
  }

  final _urlController = TextEditingController();
  final _sourceUrlController = TextEditingController();
  final _filterController = TextEditingController();
  var _filter = '';

  @override
  void dispose() {
    _urlController.dispose();
    _sourceUrlController.dispose();
    _filterController.dispose();
    super.dispose();
  }

  /// 能回退就 pop；preview 直达（栈空）时回阅读分区，别让用户困在页面里。
  void _goBack(BuildContext context) {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    } else {
      context.go('/reading');
    }
  }

  Future<void> _importFromText(String text) async {
    if (text.trim().isEmpty) return;
    final outcome = await ComicSourceStore().importJson(text);
    if (!mounted) return;
    ref.invalidate(comicSourcesProvider);
    ComicSourceManager.instance.reload();
    // 分情况说清楚：语法错 / 没有有效条目 / 全重复 / 成功一部分。
    final String message;
    if (outcome.encrypted) {
      message = '这是加密的源包（CMS1），不是 JSON，本应用无法解密。\n'
          '请先在原应用里导出明文配置后再导入；'
          '或直接使用明文 sources.json。';
    } else if (outcome.syntaxError != null) {
      message = 'JSON 格式错误：${outcome.syntaxError}';
    } else if (outcome.candidates == 0) {
      message = '没有识别到有效的源：每个源至少要有 name，'
          '网页源还要有 url（api 源用 base）';
    } else if (outcome.added.isEmpty && outcome.duplicates > 0) {
      message = '这 ${outcome.duplicates} 个源都已经导入过，没有新增';
    } else if (outcome.added.isEmpty) {
      message = '解析到 ${outcome.candidates} 个条目，但没有可新增的源';
    } else {
      message = '已导入 ${outcome.added.length} 个源：'
          '${outcome.added.map((s) => s.name).join('、')}'
          '${outcome.duplicates > 0 ? '（跳过 ${outcome.duplicates} 个重复）' : ''}';
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  /// 真正的文件导入：选 .json 文件读文本，再走同一套解析。
  Future<void> _importFromFile() async {
    // 文案在第一个 await 之前取好，后面回调里不再碰 context。
    final l10n = AppLocalizations.of(context)!;
    try {
      const typeGroup = XTypeGroup(label: 'JSON', extensions: ['json']);
      final file = await openFile(acceptedTypeGroups: const [typeGroup]);
      if (file == null) return;
      await _importFromText(await file.readAsString());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.srcReadFailed('$error'))),
      );
    }
  }

  Future<void> _showImportSheet() async {
    // 文案在第一个 await 之前取好，后面回调里不再碰 context。
    final l10n = AppLocalizations.of(context)!;
    final controller = TextEditingController();
    String? text;
    try {
      text = await showAppDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(l10n.srcAddTitle),
          content: SizedBox(
            width: (MediaQuery.sizeOf(context).width * .70).clamp(320.0, 640.0),
            height: (MediaQuery.sizeOf(context).height * .60).clamp(300.0, 430.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '粘贴 sources.json（整份文件、裸数组或单个源对象都可以）。\n'
                  '${l10n.srcImportDuplicateHint}',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: TextField(
                    controller: controller,
                    maxLines: null,
                    expands: true,
                    textAlignVertical: TextAlignVertical.top,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      hintText: '{ "version": 1, "sources": [ ... ] }',
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            PressScale(child: TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(l10n.cancel),
            )),
            PressScale(child: FilledButton(
              onPressed: () => Navigator.pop(dialogContext, controller.text),
              child: Text(l10n.srcImportAction),
            )),
          ],
        ),
      );
    } finally {
      controller.dispose();
    }
    if (text != null) await _importFromText(text);
  }

  Future<void> _remove(ComicSourceConfig source) async {
    await ComicSourceStore().remove(source.id);
    if (!mounted) return;
    ref.invalidate(comicSourcesProvider);
    ComicSourceManager.instance.reload();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已删除 ${source.name}')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sources = ref.watch(comicSourcesProvider);
    final ink = AppDesignTokens.inkOf(context);
    final surface = AppDesignTokens.surfaceOf(context);
    return Scaffold(
      appBar: AppBar(
        // 显式给返回键：这个页面挂在根路由，--preview 直达时栈是空的，
        // AppBar 的自动返回箭头（依赖 canPop）会直接消失。
        leading: PressScale(child: IconButton(
          tooltip: AppLocalizations.of(context)!.comicBack,
          onPressed: () => _goBack(context),
          icon: Icon(Symbols.arrow_back_rounded),
        )),
        title: Text(AppLocalizations.of(context)!.srcRepository),
      ),
      // 数据源已统一为本机 参考实现 的 33 个 JS 源，不再提供 参考实现 导入入口。
      body: sources.when(
        loading: () => Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text(AppLocalizations.of(context)!.srcLoadFailed('$error'))),
        data: (list) {
          final filtered = _filter.isEmpty
              ? list
              : list
                  .where((source) =>
                      source.name.toLowerCase().contains(_filter.toLowerCase()) ||
                      source.id.toLowerCase().contains(_filter.toLowerCase()))
                  .toList();
          return LayoutBuilder(
            builder: (context, constraints) {
              // 宽屏多列网格：不再一行一个源占满整页。
              final columns = constraints.maxWidth >= 1500
                  ? 3
                  : constraints.maxWidth >= 900
                      ? 2
                      : 1;
              final cardWidth =
                  (constraints.maxWidth - 48 - (columns - 1) * 12) / columns;
              return ListView(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 96),
                children: [
                  _addSourcePanel(surface, ink),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Text('共 ${list.length} 个漫画源',
                          style: TextStyle(fontSize: 12, color: ink)),
                      const SizedBox(width: 16),
                      Expanded(
                        child: TextField(
                          controller: _filterController,
                          onChanged: (value) =>
                              setState(() => _filter = value.trim()),
                          decoration: InputDecoration(
                            isDense: true,
                            prefixIcon:
                                Icon(Symbols.search_rounded, size: 20),
                            hintText: AppLocalizations.of(context)!.srcFilter,
                            border: OutlineInputBorder(
                              borderRadius: AppRadius.all(AppRadius.pill),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (filtered.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 64),
                      child: Column(
                        children: [
                          Icon(Symbols.travel_explore_rounded,
                              size: 44, color: ink),
                          SizedBox(height: 12),
                          Text(list.isEmpty ? AppLocalizations.of(context)!.srcEmpty : AppLocalizations.of(context)!.srcNoMatch),
                          SizedBox(height: 6),
                          Text(
                            AppLocalizations.of(context)!.srcEmptyHint,
                            style: TextStyle(fontSize: 12),
                          ),
                        ],
                      ),
                    )
                  else
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        for (final source in filtered)
                          SizedBox(
                            width: cardWidth,
                            child: _sourceTile(source, surface, ink),
                          ),
                      ],
                    ),
                ],
              );
            },
          );
        },
      ),
    );
  }


  /// 添加漫画源：URL + 来源库 / 使用配置文件 / 检查更新。
  Widget _addSourcePanel(Color surface, Color ink) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: AppRadius.all(AppRadius.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Symbols.grid_view_rounded, size: 20),
              SizedBox(width: 8),
              Text(AppLocalizations.of(context)!.srcAddTitle,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            ],
          ),
          SizedBox(height: 12),
          TextField(
            controller: _sourceUrlController,
            decoration: InputDecoration(
              isDense: true,
              hintText: AppLocalizations.of(context)!.srcScriptUrl,
              suffixIcon: PressScale(child: IconButton(
                tooltip: AppLocalizations.of(context)!.add,
                icon: const Icon(Symbols.check_rounded, size: 20),
                onPressed: _addFromUrl,
              )),
              border: OutlineInputBorder(
                borderRadius: AppRadius.all(AppRadius.md),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            children: [
              PressScale(child: FilledButton.tonalIcon(
                onPressed: _showLibrary,
                icon: Icon(Symbols.collections_bookmark_rounded, size: 18),
                label: Text(AppLocalizations.of(context)!.srcIndexLibrary),
              )),
              PressScale(child: OutlinedButton.icon(
                onPressed: _addFromFile,
                icon: Icon(Symbols.file_open_rounded, size: 18),
                label: Text(AppLocalizations.of(context)!.srcUseConfigFile),
              )),
              PressScale(child: OutlinedButton.icon(
                onPressed: _checkUpdates,
                icon: Icon(Symbols.refresh_rounded, size: 18),
                label: Text(AppLocalizations.of(context)!.srcCheckUpdates),
              )),
            ],
          ),
        ],
      ),
    );
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<bool> _confirmSourceUpdate(ComicSourceUpdate update) async {
    // 文案在第一个 await 之前取好，后面回调里不再碰 context。
    final l10n = AppLocalizations.of(context)!;
    if (!mounted) return false;
    return await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.srcConfirmRemote),
        content: Text(
          '来源：${update.key}\n地址：${update.url}\nSHA-256：${update.sha256}\n\n远程 JS 可发起网络请求并访问该源保存的数据。只有信任此来源与摘要时才继续。',
        ),
        actions: [
          PressScale(child: TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.cancel),
          )),
          PressScale(child: FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.srcTrustContinue),
          )),
        ],
      ),
    ) ?? false;
  }

  Future<void> _addFromUrl() async {
    // 文案在第一个 await 之前取好，后面回调里不再碰 context。
    final l10n = AppLocalizations.of(context)!;
    final url = _sourceUrlController.text.trim();
    if (url.isEmpty) return;
    try {
      final name =
          await ComicSourceManager.instance.addSourceFromUrl(
            url,
            confirm: _confirmSourceUpdate,
          );
      _sourceUrlController.clear();
      ref.invalidate(comicSourcesProvider);
      _toast(l10n.srcAdded(name));
    } catch (error) {
      _toast(l10n.srcAddFailed('$error'));
    }
  }

  Future<void> _addFromFile() async {
    // 文案在第一个 await 之前取好，后面回调里不再碰 context。
    final l10n = AppLocalizations.of(context)!;
    try {
      const typeGroup = XTypeGroup(label: 'JS', extensions: ['js']);
      final file = await openFile(acceptedTypeGroups: const [typeGroup]);
      if (file == null) return;
      final name = await ComicSourceManager.instance
          .addSourceFromText(await file.readAsString(), file.name);
      ref.invalidate(comicSourcesProvider);
      _toast(l10n.srcAdded(name));
    } catch (error) {
      _toast(l10n.srcAddFailed('$error'));
    }
  }

  Future<void> _checkUpdates() async {
    // 文案在第一个 await 之前取好，后面回调里不再碰 context。
    final l10n = AppLocalizations.of(context)!;
    _toast(l10n.srcCheckingUpdates);
    try {
      _toast(await ComicSourceManager.instance.checkUpdates(
        confirm: _confirmSourceUpdate,
      ));
      ref.invalidate(comicSourcesProvider);
    } catch (error) {
      _toast(error.toString().replaceFirst('Bad state: ', ''));
    }
  }

  /// 来源库：一个 index.json 地址，列出可添加的源并保存地址供检查更新。
  Future<void> _showLibrary() async {
    // 文案在第一个 await 之前取好，后面回调里不再碰 context。
    final l10n = AppLocalizations.of(context)!;
    final initialUrl =
        await PreferencesStore.instance.getString('comic_source_library_url') ??
        '';
    if (!mounted) return;
    final controller = TextEditingController(text: initialUrl);
    String? openedUrl;
    try {
      await showAppDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(l10n.srcIndexLibrary),
          content: SizedBox(
            width: (MediaQuery.sizeOf(context).width * .60).clamp(320.0, 560.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(l10n.srcIndexHint),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: 'https://example.com/index.json',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            PressScale(child: TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(l10n.cancel),
            )),
            PressScale(child: FilledButton(
              onPressed: () async {
                final url = controller.text.trim();
                if (url.isEmpty) return;
                await PreferencesStore.instance
                    .setString('comic_source_library_url', url);
                openedUrl = url;
                if (!dialogContext.mounted) return;
                Navigator.pop(dialogContext);
              },
              child: Text(l10n.srcOpen),
            )),
          ],
        ),
      );
    } finally {
      controller.dispose();
    }
    if (openedUrl != null && mounted) {
      await _openLibraryList(openedUrl!);
    }
  }

  Future<void> _openLibraryList(String url) async {
    // 文案在第一个 await 之前取好，后面回调里不再碰 context。
    final l10n = AppLocalizations.of(context)!;
    List<dynamic> entries;
    try {
      final decoded = jsonDecode(
          await VeneraJsEngine.instance.downloadText(url));
      if (decoded is! List) throw StateError(l10n.srcIndexInvalid);
      entries = decoded;
    } catch (error) {
      _toast(l10n.srcIndexFailed('$error'));
      return;
    }
    if (!mounted) return;
    await showAppDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.srcIndexLibrary),
        content: SizedBox(
          width: (MediaQuery.sizeOf(context).width * .60).clamp(320.0, 560.0),
          height: (MediaQuery.sizeOf(context).height * .62).clamp(320.0, 460.0),
          child: ListView.separated(
            itemCount: entries.length,
            separatorBuilder: (_, __) => const SizedBox(height: 6),
            itemBuilder: (context, index) {
              final entry = entries[index];
              if (entry is! Map) return const SizedBox.shrink();
              final name = entry['name']?.toString() ??
                  entry['key']?.toString() ??
                  l10n.srcUnnamed;
              final version = entry['version']?.toString() ?? '';
              final sourceUrl = entry['url']?.toString() ?? '';
              return ListTile(
                dense: true,
                title: Text(name),
                subtitle: version.isEmpty ? null : Text(l10n.srcVersion(version)),
                trailing: PressScale(child: TextButton(
                  onPressed: sourceUrl.isEmpty
                      ? null
                      : () async {
                          try {
                            final added = await ComicSourceManager.instance
                                .addSourceFromUrl(
                                  sourceUrl,
                                  confirm: _confirmSourceUpdate,
                                );
                            _toast(l10n.srcAddedCount(added));
                            ref.invalidate(comicSourcesProvider);
                          } catch (error) {
                            _toast(l10n.srcAddFailed('$error'));
                          }
                        },
                  child: Text(l10n.add),
                )),
              );
            },
          ),
        ),
        actions: [
          PressScale(child: TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(l10n.close),
          )),
        ],
      ),
    );
  }

  /// 顶部「云端仓库」：导入地址 + 导入文件 / 从云端更新。
  Widget _cloudPanel(Color surface, Color ink) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: AppRadius.all(AppRadius.lg),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(AppLocalizations.of(context)!.srcCloudRepository,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
            SizedBox(height: 4),
            Text(AppLocalizations.of(context)!.srcMergeHint,
                style: TextStyle(fontSize: 11, color: ink)),
            const SizedBox(height: 12),
            TextField(
              controller: _urlController,
              decoration: InputDecoration(
                isDense: true,
                hintText: 'https://example.com/sources.json',
                border: OutlineInputBorder(
                  borderRadius: AppRadius.all(AppRadius.md),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: PressScale(child: OutlinedButton.icon(
                    onPressed: _importFromFile,
                    icon: Icon(Symbols.upload_file_rounded, size: 18),
                    label: Text(AppLocalizations.of(context)!.srcImportFile),
                  )),
                ),
                SizedBox(width: 12),
                Expanded(
                  child: PressScale(child: FilledButton.icon(
                    onPressed: () => _importFromUrl(),
                    icon: Icon(Symbols.cloud_download_rounded, size: 18),
                    label: Text(AppLocalizations.of(context)!.srcUpdateFromCloud),
                  )),
                ),
              ],
            ),
          ],
        ),
      );

  Future<void> _importFromUrl() async {
    // 文案在第一个 await 之前取好，后面回调里不再碰 context。
    final l10n = AppLocalizations.of(context)!;
    final url = _urlController.text.trim();
    if (url.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.srcNeedSourcesUrl)),
      );
      return;
    }
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse(url));
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      await _importFromText(body);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.srcFetchFailed('$error'))),
      );
    } finally {
      client.close(force: true);
    }
  }

  /// 需要登录的源：弹出账号密码框，调用 参考实现 源的 account.login，
  /// 登录态由 saveData 写回 参考实现 的源数据文件（与 参考实现 本体共用）。
  Future<void> _showLoginDialog(
    ComicSourceConfig source,
    ComicSourceManager manager,
  ) async {
    // 文案在第一个 await 之前取好，后面回调里不再碰 context。
    final l10n = AppLocalizations.of(context)!;
    final accountController = TextEditingController();
    final passwordController = TextEditingController();
    bool? confirmed;
    String account = '';
    String password = '';
    try {
      confirmed = await showAppDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(l10n.diagnosticLogin + source.name),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: accountController,
                decoration: InputDecoration(labelText: l10n.srcAccountOrEmail),
              ),
              TextField(
                controller: passwordController,
                obscureText: true,
                decoration: InputDecoration(labelText: l10n.password),
              ),
            ],
          ),
          actions: [
            PressScale(child: TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(l10n.cancel),
            )),
            PressScale(child: FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(l10n.diagnosticLogin),
            )),
          ],
        ),
      );
      account = accountController.text.trim();
      password = passwordController.text;
    } finally {
      accountController.dispose();
      passwordController.dispose();
    }
    if (confirmed != true || !mounted) return;
    final error = await manager.login(source.id, account, password);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(error ?? l10n.srcLoginSuccess),
      ),
    );
    setState(() {});
  }

  Widget _sourceTile(ComicSourceConfig source, Color surface, Color ink) {
    final manager = ComicSourceManager.instance;
    final managed = ManagedComicSource(source);
    return ListenableBuilder(
      listenable: manager,
      builder: (context, _) {
        final active = manager.isActive(source.id);
        final enabled = manager.isEnabled(source.id);
        final canLogin = managed.isVenera && manager.hasLogin(source.id);
        final loggedIn = canLogin && manager.loggedIn(source.id);
    return PressScale(
      feedbackRadius: AppRadius.all(AppRadius.md),
      child: InkWell(
        hoverColor: Colors.transparent,
        highlightColor: Colors.transparent,
        borderRadius: AppRadius.all(AppRadius.md),
        onTap: managed.isVenera
            ? () async {
                await manager.setActive(source.id);
                if (context.mounted) context.pop();
              }
            : (source.canBrowse
                ? () => context.push('/comics/source-feed', extra: source)
                : null),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: active
                ? AppDesignTokens.accentOf(context).withValues(alpha: .12)
                : surface,
            borderRadius: AppRadius.all(AppRadius.md),
            border: Border.all(
              color: active
                  ? AppDesignTokens.accentOf(context).withValues(alpha: .5)
                  : Colors.transparent,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color:
                      AppDesignTokens.accentOf(context).withValues(alpha: .18),
                  borderRadius: AppRadius.all(AppRadius.sm),
                ),
                child: Text(
                  source.name.isEmpty ? '?' : source.name.substring(0, 1),
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            source.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                        ),
                        if (active) ...[
                          SizedBox(width: 6),
                          Text(AppLocalizations.of(context)!.comicCurrentSource,
                              style: TextStyle(
                                  fontSize: 10,
                                  color: AppDesignTokens.accentOf(context))),
                        ],
                        if (!enabled) ...[
                          SizedBox(width: 6),
                          Text(AppLocalizations.of(context)!.srcDisabled, style: TextStyle(fontSize: 10)),
                        ],
                        if (canLogin) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: loggedIn
                                  ? const Color(0xFF4CAF50)
                                      .withValues(alpha: .22)
                                  : Colors.orange.withValues(alpha: .18),
                              borderRadius: AppRadius.all(AppRadius.xs),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  loggedIn
                                      ? Symbols.check_circle_rounded
                                      : Symbols.lock_rounded,
                                  size: 10,
                                  color: loggedIn
                                      ? Color(0xFF7BD88F)
                                      : Colors.orange,
                                ),
                                SizedBox(width: 4),
                                Text(
                                  loggedIn ? AppLocalizations.of(context)!.signedIn : AppLocalizations.of(context)!.signedOut,
                                  style: TextStyle(
                                    fontSize: 9,
                                    color: loggedIn
                                        ? const Color(0xFF7BD88F)
                                        : Colors.orange,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                    SizedBox(height: 2),
                    Text(
                      managed.capabilityLabelWith(AppLocalizations.of(context)!),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10, color: ink),
                    ),
                  ],
                ),
              ),
              _healthIndicator(manager, source.id),
              if (managed.isVenera && manager.hasLogin(source.id))
                IconButton(
                  tooltip: AppLocalizations.of(context)!.diagnosticLogin,
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _showLoginDialog(source, manager),
                  icon: Icon(Symbols.login_rounded, size: 18),
                ),
              if (!active)
                IconButton(
                  tooltip: AppLocalizations.of(context)!.srcSetCurrent,
                  visualDensity: VisualDensity.compact,
                  onPressed: source.canBrowse
                      ? () async {
                          await manager.setActive(source.id);
                          if (mounted) setState(() {});
                        }
                      : null,
                  icon: Icon(Symbols.radio_button_unchecked_rounded,
                      size: 18),
                ),
              IconButton(
                tooltip: enabled ? AppLocalizations.of(context)!.srcDisable : AppLocalizations.of(context)!.srcEnable,
                visualDensity: VisualDensity.compact,
                onPressed: () async {
                  await manager.setEnabled(source.id, !enabled);
                  if (mounted) setState(() {});
                },
                icon: Icon(
                  enabled
                      ? Symbols.visibility_rounded
                      : Symbols.visibility_off_rounded,
                  size: 18,
                ),
              ),
              if (!managed.isVenera)
                IconButton(
                  tooltip: AppLocalizations.of(context)!.delete,
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _remove(source),
                  icon: const Icon(Symbols.delete_rounded, size: 18),
                ),
            ],
          ),
        ),
      ),
    );
    });
  }

  /// 连接状态：异常红色警告，正常绿色对勾，未检测可点击检测。
  Widget _healthIndicator(ComicSourceManager manager, String key) {
    final health = manager.healthOf(key);
    if (manager.isChecking(key)) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 8),
        child: SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (health == false) {
      return Tooltip(
        message: AppLocalizations.of(context)!.srcConnectionAbnormal,
        child: PressScale(child: IconButton(
          visualDensity: VisualDensity.compact,
          onPressed: () => manager.checkSource(key),
          icon: const Icon(Symbols.warning_amber_rounded,
              size: 18, color: Colors.redAccent),
        )),
      );
    }
    return PressScale(child: IconButton(
      tooltip: health == true ? AppLocalizations.of(context)!.srcConnectionOk : AppLocalizations.of(context)!.srcCheckConnection,
      visualDensity: VisualDensity.compact,
      onPressed: () => manager.checkSource(key),
      icon: Icon(
        health == true
            ? Symbols.check_circle_rounded
            : Symbols.wifi_tethering_rounded,
        size: 18,
        color: health == true
            ? const Color(0xFF7BD88F)
            : AppDesignTokens.inkOf(context),
      ),
    ));
  }
}
