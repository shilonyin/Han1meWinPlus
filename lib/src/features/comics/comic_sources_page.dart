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
import '../../data/remote/comic_source_config.dart';
import '../shared/press_scale.dart';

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
  final _urlController = TextEditingController();
  final _filterController = TextEditingController();
  var _filter = '';

  @override
  void dispose() {
    _urlController.dispose();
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
    // 分情况说清楚：语法错 / 没有有效条目 / 全重复 / 成功一部分。
    final String message;
    if (outcome.encrypted) {
      message = '这是 Cmbok 的加密源包（CMS1），不是 JSON，本应用无法解密。\n'
          '请用 Cmbok 的「漫画源仓库 → 导入文件」载入它，再从数据库导出明文；'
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
          width: 640,
          height: 430,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '粘贴 Cmbok 的 sources.json（整份文件、裸数组或单个源对象都可以）。\n'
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
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: const Text('导入'),
          ),
        ],
      ),
    );
    if (text != null) await _importFromText(text);
  }

  Future<void> _remove(ComicSourceConfig source) async {
    await ComicSourceStore().remove(source.id);
    if (!mounted) return;
    ref.invalidate(comicSourcesProvider);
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
        leading: IconButton(
          tooltip: '返回',
          onPressed: () => _goBack(context),
          icon: const Icon(Symbols.arrow_back_rounded),
        ),
        title: const Text('漫画源仓库'),
      ),
      // 右下角悬浮胶囊：放在这里就不会和标题栏右上角的窗口按钮抢位置。
      floatingActionButton: sources.maybeWhen(
        data: (_) => FloatingActionButton.extended(
          onPressed: _showImportSheet,
          icon: const Icon(Symbols.add_rounded),
          label: const Text('添加源'),
        ),
        orElse: () => const SizedBox.shrink(),
      ),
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
          return ListView(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 96),
            children: [
              _cloudPanel(surface, ink),
              const SizedBox(height: 20),
              Text('共 ${list.length} 个', style: TextStyle(fontSize: 12, color: ink)),
              const SizedBox(height: 8),
              TextField(
                controller: _filterController,
                onChanged: (value) => setState(() => _filter = value.trim()),
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: const Icon(Symbols.search_rounded, size: 20),
                  hintText: '筛选已注册的漫画源',
                  border: OutlineInputBorder(
                    borderRadius: AppRadius.all(AppRadius.pill),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (filtered.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 60),
                  child: Column(
                    children: [
                      Icon(Symbols.travel_explore_rounded, size: 44, color: ink),
                      const SizedBox(height: 12),
                      Text(list.isEmpty ? '还没有导入漫画源' : '没有匹配的源'),
                      const SizedBox(height: 6),
                      const Text(
                        '点右下角「添加源」粘贴 Cmbok 的 sources.json',
                        style: TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                )
              else
                for (final source in filtered) ...[
                  _sourceTile(source, surface, ink),
                  const SizedBox(height: 8),
                ],
            ],
          );
        },
      ),
    );
  }

  /// 顶部「云端仓库」：导入地址 + 导入文件 / 从云端更新。
  Widget _cloudPanel(Color surface, Color ink) => Container(
        padding: const EdgeInsets.all(18),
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
                  child: OutlinedButton.icon(
                    onPressed: _importFromFile,
                    icon: const Icon(Symbols.upload_file_rounded, size: 18),
                    label: const Text('导入文件'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => _importFromUrl(),
                    icon: const Icon(Symbols.cloud_download_rounded, size: 18),
                    label: const Text('从云端更新'),
                  ),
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

  Widget _sourceTile(ComicSourceConfig source, Color surface, Color ink) {
    final fields = [
      source.categoryListDom,
      source.comicNameDom,
      source.chapterLinkDom,
      source.imgDom,
    ].whereType<String>().where((value) => value.isNotEmpty).length;
    return PressScale(
      feedbackRadius: AppRadius.all(AppRadius.md),
      child: InkWell(
        borderRadius: AppRadius.all(AppRadius.md),
        onTap: source.canBrowse
            ? () => context.push('/comics/source-feed', extra: source)
            : null,
        child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: AppRadius.all(AppRadius.md),
      ),
      child: Row(
        children: [
          Icon(Symbols.drag_indicator_rounded, size: 18, color: ink),
          const SizedBox(width: 10),
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppDesignTokens.accentOf(context).withValues(alpha: .18),
              borderRadius: AppRadius.all(AppRadius.sm),
            ),
            child: Text(
              source.name.isEmpty ? '?' : source.name.substring(0, 1),
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(width: 12),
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
                            fontSize: 14, fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (!source.canBrowse) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: AppDesignTokens.surfaceOf(context),
                          borderRadius: AppRadius.all(AppRadius.xs),
                        ),
                        child: const Text('仅保存',
                            style: TextStyle(fontSize: 9)),
                      ),
                    ],
                    if (source.needsMagic) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: AppDesignTokens.accentOf(context)
                              .withValues(alpha: .16),
                          borderRadius: AppRadius.all(AppRadius.xs),
                        ),
                        child: const Text('needsMagic',
                            style: TextStyle(fontSize: 9)),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  source.id,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: ink),
                ),
              ],
            ),
          ),
          Text('$fields/4', style: TextStyle(fontSize: 11, color: ink)),
          if (source.canBrowse)
            const Padding(
              padding: EdgeInsets.only(left: 6),
              child: Icon(Symbols.chevron_right_rounded, size: 16),
            ),
          IconButton(
            tooltip: '删除',
            onPressed: () => _remove(source),
            icon: const Icon(Symbols.delete_rounded, size: 20),
          ),
        ],
      ),
        ),
      ),
    );
  }
}
