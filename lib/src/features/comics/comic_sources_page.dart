// ignore_for_file: unused_element, prefer_interpolation_to_compose_strings
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import '../../data/local/comic_source_store.dart';
import '../../data/local/preferences_store.dart';
import '../../data/remote/comic_source_config.dart';
import '../shared/press_scale.dart';
import 'comic_source_manager.dart';
import 'venerax_js_engine.dart';
import 'comic_pages.dart' show comicHomeProvider;

/// 配置化漫画源仓库（参照 Cmbok 的「漫画源仓库」布局）。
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
    // 参考 VeneraX：进入仓库页时确保源管理器已扫描过磁盘。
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
    try {
      const typeGroup = XTypeGroup(label: 'JSON', extensions: ['json']);
      final file = await openFile(acceptedTypeGroups: const [typeGroup]);
      if (file == null) return;
      await _importFromText(await file.readAsString());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('读取文件失败：$error')),
      );
    }
  }

  Future<void> _showImportSheet() async {
    final controller = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('添加漫画源'),
        content: SizedBox(
          width: (MediaQuery.sizeOf(context).width * .70).clamp(320.0, 640.0),
          height: (MediaQuery.sizeOf(context).height * .60).clamp(300.0, 430.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '粘贴 sources.json（整份文件、裸数组或单个源对象都可以）。\n'
                '重复的源会被跳过，不会覆盖已有配置。',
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
            child: const Text('取消'),
          )),
          PressScale(child: FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: const Text('导入'),
          )),
        ],
      ),
    );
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
          tooltip: '返回',
          onPressed: () => _goBack(context),
          icon: const Icon(Symbols.arrow_back_rounded),
        )),
        title: const Text('漫画源仓库'),
      ),
      // 数据源已统一为本机 VeneraX 的 33 个 JS 源，不再提供 Cmbok 导入入口。
      body: sources.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text('读取失败：$error')),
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
                                const Icon(Symbols.search_rounded, size: 20),
                            hintText: '筛选漫画源',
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
                          const SizedBox(height: 12),
                          Text(list.isEmpty ? '还没有导入漫画源' : '没有匹配的源'),
                          const SizedBox(height: 6),
                          const Text(
                            '在阅读页的数据源栏可切换漫画源',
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
          const Row(
            children: [
              Icon(Symbols.grid_view_rounded, size: 20),
              SizedBox(width: 8),
              Text('添加漫画源',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _sourceUrlController,
            decoration: InputDecoration(
              isDense: true,
              hintText: '漫画源脚本 URL（.js）',
              suffixIcon: PressScale(child: IconButton(
                tooltip: '添加',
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
                icon: const Icon(Symbols.collections_bookmark_rounded, size: 18),
                label: const Text('来源库'),
              )),
              PressScale(child: OutlinedButton.icon(
                onPressed: _addFromFile,
                icon: const Icon(Symbols.file_open_rounded, size: 18),
                label: const Text('使用配置文件'),
              )),
              PressScale(child: OutlinedButton.icon(
                onPressed: _checkUpdates,
                icon: const Icon(Symbols.refresh_rounded, size: 18),
                label: const Text('检查更新'),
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
    if (!mounted) return false;
    return await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('确认远程漫画源'),
        content: Text(
          '来源：${update.key}\n地址：${update.url}\nSHA-256：${update.sha256}\n\n远程 JS 可发起网络请求并访问该源保存的数据。只有信任此来源与摘要时才继续。',
        ),
        actions: [
          PressScale(child: TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          )),
          PressScale(child: FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('信任并继续'),
          )),
        ],
      ),
    ) ?? false;
  }

  Future<void> _addFromUrl() async {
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
      _toast('已添加漫画源：$name');
    } catch (error) {
      _toast('添加失败：$error');
    }
  }

  Future<void> _addFromFile() async {
    try {
      const typeGroup = XTypeGroup(label: 'JS', extensions: ['js']);
      final file = await openFile(acceptedTypeGroups: const [typeGroup]);
      if (file == null) return;
      final name = await ComicSourceManager.instance
          .addSourceFromText(await file.readAsString(), file.name);
      ref.invalidate(comicSourcesProvider);
      _toast('已添加漫画源：$name');
    } catch (error) {
      _toast('添加失败：$error');
    }
  }

  Future<void> _checkUpdates() async {
    _toast('正在检查更新…');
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
    final controller = TextEditingController(
      text: await PreferencesStore.instance
              .getString('comic_source_library_url') ??
          '',
    );
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('来源库'),
        content: SizedBox(
          width: (MediaQuery.sizeOf(context).width * .60).clamp(320.0, 560.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('输入来源库 index.json 地址，可批量浏览并添加漫画源。'),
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
            child: const Text('取消'),
          )),
          PressScale(child: FilledButton(
            onPressed: () async {
              final url = controller.text.trim();
              if (url.isEmpty) return;
              await PreferencesStore.instance
                  .setString('comic_source_library_url', url);
              if (!dialogContext.mounted) return;
              Navigator.pop(dialogContext);
              await _openLibraryList(url);
            },
            child: const Text('打开'),
          )),
        ],
      ),
    );
  }

  Future<void> _openLibraryList(String url) async {
    List<dynamic> entries;
    try {
      final decoded = jsonDecode(
          await VeneraJsEngine.instance.downloadText(url));
      if (decoded is! List) throw StateError('来源库格式不正确');
      entries = decoded;
    } catch (error) {
      _toast('来源库加载失败：$error');
      return;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('来源库'),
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
                  '未命名';
              final version = entry['version']?.toString() ?? '';
              final sourceUrl = entry['url']?.toString() ?? '';
              return ListTile(
                dense: true,
                title: Text(name),
                subtitle: version.isEmpty ? null : Text('版本 $version'),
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
                            _toast('已添加漫画源：$added');
                            ref.invalidate(comicSourcesProvider);
                          } catch (error) {
                            _toast('添加失败：$error');
                          }
                        },
                  child: const Text('添加'),
                )),
              );
            },
          ),
        ),
        actions: [
          PressScale(child: TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('关闭'),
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
            const Text('云端仓库',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text('导入按地址合并去重，不会覆盖已有源',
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
                    icon: const Icon(Symbols.upload_file_rounded, size: 18),
                    label: const Text('导入文件'),
                  )),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: PressScale(child: FilledButton.icon(
                    onPressed: () => _importFromUrl(),
                    icon: const Icon(Symbols.cloud_download_rounded, size: 18),
                    label: const Text('从云端更新'),
                  )),
                ),
              ],
            ),
          ],
        ),
      );

  Future<void> _importFromUrl() async {
    final url = _urlController.text.trim();
    if (url.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('先填一个 sources.json 的地址')),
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
        SnackBar(content: Text('拉取失败：$error')),
      );
    } finally {
      client.close(force: true);
    }
  }

  /// 需要登录的源：弹出账号密码框，调用 VeneraX 源的 account.login，
  /// 登录态由 saveData 写回 VeneraX 的源数据文件（与 VeneraX 本体共用）。
  Future<void> _showLoginDialog(
    ComicSourceConfig source,
    ComicSourceManager manager,
  ) async {
    final accountController = TextEditingController();
    final passwordController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('登录 ' + source.name),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: accountController,
              decoration: const InputDecoration(labelText: '账号 / 邮箱'),
            ),
            TextField(
              controller: passwordController,
              obscureText: true,
              decoration: const InputDecoration(labelText: '密码'),
            ),
          ],
        ),
        actions: [
          PressScale(child: TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          )),
          PressScale(child: FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('登录'),
          )),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final error = await manager.login(
      source.id,
      accountController.text.trim(),
      passwordController.text,
    );
    accountController.dispose();
    passwordController.dispose();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(error ?? '登录成功，已保存到本机'),
      ),
    );
    setState(() {});
  }

  Widget _sourceTile(ComicSourceConfig source, Color surface, Color ink) {
    final manager = ComicSourceManager.instance;
    final active = manager.isActive(source.id);
    final enabled = manager.isEnabled(source.id);
    final managed = ManagedComicSource(source);
    final canLogin = managed.isVenera && manager.hasLogin(source.id);
    final loggedIn = canLogin && manager.loggedIn(source.id);
    return ListenableBuilder(
      listenable: manager,
      builder: (context, _) {
    return PressScale(
      feedbackRadius: AppRadius.all(AppRadius.md),
      child: InkWell(
        borderRadius: AppRadius.all(AppRadius.md),
        onTap: managed.isVenera
            ? () async {
                await manager.setActive(source.id);
                ref.invalidate(comicHomeProvider);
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
                          const SizedBox(width: 6),
                          Text('当前',
                              style: TextStyle(
                                  fontSize: 10,
                                  color: AppDesignTokens.accentOf(context))),
                        ],
                        if (!enabled) ...[
                          const SizedBox(width: 6),
                          const Text('已停用', style: TextStyle(fontSize: 10)),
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
                                      ? const Color(0xFF7BD88F)
                                      : Colors.orange,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  loggedIn ? '已登录' : '未登录',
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
                    const SizedBox(height: 2),
                    Text(
                      managed.capabilityLabel,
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
                  tooltip: '登录',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _showLoginDialog(source, manager),
                  icon: const Icon(Symbols.login_rounded, size: 18),
                ),
              if (!active)
                IconButton(
                  tooltip: '设为当前源',
                  visualDensity: VisualDensity.compact,
                  onPressed: source.canBrowse
                      ? () async {
                          await manager.setActive(source.id);
                          ref.invalidate(comicHomeProvider);
                          if (mounted) setState(() {});
                        }
                      : null,
                  icon: const Icon(Symbols.radio_button_unchecked_rounded,
                      size: 18),
                ),
              IconButton(
                tooltip: enabled ? '停用' : '启用',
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
                  tooltip: '删除',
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
        message: '连接异常，点击重新检测',
        child: PressScale(child: IconButton(
          visualDensity: VisualDensity.compact,
          onPressed: () => manager.checkSource(key),
          icon: const Icon(Symbols.warning_amber_rounded,
              size: 18, color: Colors.redAccent),
        )),
      );
    }
    return PressScale(child: IconButton(
      tooltip: health == true ? '连接正常，点击重新检测' : '检测连接',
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
