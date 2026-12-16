import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as path;
import 'package:flutter/material.dart';
import '../../core/loading_indicators.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../../core/app_radius.dart';
import '../../core/app_design_tokens.dart';
import '../../core/cache_cleaner.dart';
import '../../core/disk_space.dart';
import '../../core/settings.dart';
import '../../core/platform_paths.dart';
import '../../data/local/download_repository.dart';
import '../../data/local/video_meta_cache.dart';
import '../library/local_media_page.dart';
import '../shared/app_toast.dart';
import '../shared/hero_theme.dart';
import '../shared/press_scale.dart';
import '../shared/staggered_entrance.dart';
import 'backup_settings_page.dart';
import 'settings_controller.dart';
import 'settings_card_list.dart';
import 'settings_sub_page.dart';
import 'settings_pane_scope.dart';
import '../../core/app_dialog.dart';

final _downloadUsageProvider = FutureProvider.autoDispose
    .family<({int bytes, DiskSpace? disk}), String>((ref, configured) async {
      final directory = configured.isEmpty
          ? await downloadStorageDirectory()
          : Directory(await normalizeDownloadPath(configured));
      return (
        bytes: await settingsDownloadBytes(directory),
        disk: DiskSpace.of(directory),
      );
    });

/// 自定义下载目录可能和别的应用共用。只计入下载器写有 detail.json 的一级视频目录，
/// 不递归扫描用户的文档或其它目录，也不跟随符号链接。
@visibleForTesting
Future<int> settingsDownloadBytes(Directory directory) async {
  if (!await directory.exists()) return 0;
  var total = 0;
  await for (final item in directory.list(followLinks: false)) {
    if (item is! Directory ||
        !await File(path.join(item.path, 'detail.json')).exists())
      continue;
    try {
      await for (final file in item.list(followLinks: false)) {
        if (file is File) total += await file.length();
      }
    } on FileSystemException {
      // 下载任务可能在统计期间被移除。
    }
  }
  return total;
}

/// 「存储」：下载、缓存与备份 —— 磁盘相关的设置都收在这里。
class StorageSettingsPage extends ConsumerStatefulWidget {
  const StorageSettingsPage({super.key});

  @override
  ConsumerState<StorageSettingsPage> createState() =>
      _StorageSettingsPageState();
}

class _StorageSettingsPageState extends ConsumerState<StorageSettingsPage> {
  /// 缓存占用（字节）。为 null 表示还在读取。
  int? _cacheSize;

  /// 二级页在右侧内容区里切换显示，而不是 push 一个全屏路由（见 [SettingsSubPageScope]）。
  var _showBackup = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadUsage());
  }

  /// 只展示能取到的项目，单项读取失败不阻止另一项显示。
  Future<void> _loadUsage() async {
    try {
      final cache = await CacheCleaner.size();
      if (!mounted) return;
      setState(() => _cacheSize = cache);
    } catch (_) {
      // 缓存目录不可用时显示占位。
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_showBackup) {
      return SettingsSubPageScope(
        onBack: () => setState(() => _showBackup = false),
        child: const BackupSettingsPage(),
      );
    }
    final settings = ref.watch(settingsProvider).valueOrNull;
    if (settings == null) {
      return const Scaffold(
        body: Center(child: M3EContainedLoadingIndicator()),
      );
    }
    final usage = ref
        .watch(_downloadUsageProvider(settings.downloadPath))
        .valueOrNull;
    final controller = ref.read(settingsProvider.notifier);
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: embeddedInSettingsPanes(context)
          ? null
          : AppBar(title: Text(l10n.storage)),
      body: SettingsSubPageBody(
        child: ListView(
          children: [
            // 设计稿顶部那张「存储空间」总览卡。
            StaggeredEntrance(
              index: 0,
              child: _StorageOverviewCard(
                videoSize: usage?.bytes,
                cacheSize: _cacheSize,
                disk: usage?.disk,
              ),
            ),
            // 设计稿这张卡一共 **6 行**，每行右侧都有当前值：
            //   下载路径 D:\Downloads / 下载速度限制 不限速 / 同时下载数 3 /
            //   本地媒体目录 D:\Videos\动画 / 清除缓存 已用 12.4 GB /
            //   导出数据备份 设置、收藏与订阅
            // 原来多出「导出下载项」一行，且除去两项下拉外右侧全是光秃秃的箭头，
            // 和设计稿那种「一眼就能读出当前配置」的密度差得最明显。
            StaggeredEntrance(
              index: 1,
              child: SettingsCardList(
                title: l10n.stDownloadsAndStorage,
                children: [
                  SettingsCardItem(
                    title: l10n.downloadPath,
                    subtitle: null,
                    trailing: _pathValue(settings.downloadPath),
                    onTap: () =>
                        _editDownloadPath(context, settings, controller),
                  ),
                  SettingsMenuItem<double>(
                    title: l10n.downloadSpeedLimit,
                    value: settings.downloadSpeedLimitMbps,
                    options: const [
                      0.0,
                      1.0,
                      2.0,
                      3.0,
                      4.0,
                      5.0,
                      6.0,
                      8.0,
                      10.0,
                      15.0,
                      20.0,
                    ],
                    label: (value) => value == 0
                        ? l10n.unlimited
                        : '${value.toStringAsFixed(value == value.roundToDouble() ? 0 : 1)} MB/s',
                    onSelected: (value) => controller.saveChanges(
                      (current) =>
                          current.copyWith(downloadSpeedLimitMbps: value),
                    ),
                  ),
                  SettingsMenuItem<int>(
                    title: l10n.stConcurrentDownloads,
                    value: settings.concurrentDownloads,
                    options: const [1, 2, 3, 4, 5],
                    label: (value) => '$value',
                    onSelected: (value) => controller.saveChanges(
                      (current) => current.copyWith(concurrentDownloads: value),
                    ),
                  ),
                  SettingsCardItem(
                    title: l10n.localMediaDirectory,
                    subtitle: null,
                    trailing: _pathValue(settings.localMediaDirectory),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const LocalMediaPage(),
                      ),
                    ),
                  ),
                  SettingsCardItem(
                    title: l10n.clearCache,
                    subtitle: null,
                    trailing: _ValueChevron(
                      value: _cacheSize == null
                          ? null
                          : l10n.stCacheUsed(
                              CacheCleaner.formatSize(_cacheSize!),
                            ),
                    ),
                    onTap: () => unawaited(_clearCache()),
                  ),
                  SettingsCardItem(
                    title: l10n.exportDataBackup,
                    subtitle: null,
                    trailing: _ValueChevron(
                      value: l10n.stSettingsFavouritesSubs,
                    ),
                    onTap: () => setState(() => _showBackup = true),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pathValue(String value) {
    if (value.isEmpty) return const _ValueChevron();
    final parts = path.split(value);
    return Tooltip(
      message: value,
      child: _ValueChevron(
        value: parts.length <= 2
            ? value
            : path.join(parts[parts.length - 2], parts.last),
      ),
    );
  }

  Future<void> _editDownloadPath(
    BuildContext context,
    AppSettings settings,
    SettingsController controller,
  ) async {
    if (Platform.isAndroid || Platform.isIOS) {
      final path = await resolveDefaultDownloadPath();
      await controller.saveChanges(
        (current) => current.copyWith(downloadPath: path),
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context)!.privateDownloadPath),
          ),
        );
      }
      return;
    }
    final path = await showAppDialog<String>(
      context: context,
      builder: (_) => _PathDialog(
        title: AppLocalizations.of(context)!.downloadPath,
        initialPath: settings.downloadPath,
      ),
    );
    if (path == null) return;
    await controller.saveChanges(
      (current) => current.copyWith(downloadPath: path),
    );
  }

  /// 导出下载项。设计稿的「下载与存储」卡里没有这一行，方法暂时不挂在界面上，
  /// 但**不能删**：Android 私有目录的下载只能靠它导出到 SAF 目录，
  /// 删掉等于移动端用户再也拿不到自己下载的文件。
  // ignore: unused_element
  Future<void> _exportDownloads(BuildContext context, WidgetRef ref) async {
    if (Platform.isAndroid) {
      final exported = await ref
          .read(downloadProvider.notifier)
          .exportCompletedWithPicker();
      if (!exported) return;
    } else {
      final path = await FilePicker.platform.getDirectoryPath(
        dialogTitle: AppLocalizations.of(context)!.exportDownloads,
      );
      if (path == null || path.isEmpty) return;
      await ref.read(downloadProvider.notifier).exportCompleted(path);
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context)!.exportCompleted)),
      );
    }
  }

  /// 清缓存：封面图的磁盘/内存缓存 + 列表卡片补全用的元数据缓存。
  Future<void> _clearCache() async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.clearCache),
        content: Text(l10n.clearCacheDescription),
        actions: [
          PressScale(
            child: TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l10n.cancel),
            ),
          ),
          PressScale(
            child: FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.clear),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final freed = await CacheCleaner.size();
    await CacheCleaner.clearImages();
    await ref.read(videoMetaCacheProvider).clear();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    if (!mounted) return;
    await _loadUsage();
    if (!mounted) return;
    showAppToast(context, l10n.cacheCleared(CacheCleaner.formatSize(freed)));
  }
}

class _PathDialog extends StatefulWidget {
  const _PathDialog({required this.title, required this.initialPath});
  final String title;
  final String initialPath;
  @override
  State<_PathDialog> createState() => _PathDialogState();
}

class _PathDialogState extends State<_PathDialog> {
  late final _controller = TextEditingController(text: widget.initialPath);
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _browse() async {
    final selected = await FilePicker.platform.getDirectoryPath(
      dialogTitle: widget.title,
      initialDirectory: _controller.text.trim().isEmpty
          ? null
          : _controller.text.trim(),
    );
    if (mounted && selected != null)
      setState(() => _controller.text = selected);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AlertDialog(
      title: Text(widget.title),
      content: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: TextField(
              controller: _controller,
              onSubmitted: (value) => Navigator.pop(context, value.trim()),
              autofocus: true,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: l10n.downloadPath,
                hintText: platformDownloadPathHint(l10n.defaultDownloadPath),
              ),
            ),
          ),
          const SizedBox(width: 8),
          PressScale(
            child: IconButton(
              tooltip: l10n.chooseFolder,
              onPressed: _browse,
              icon: const Icon(Symbols.folder_open_rounded),
            ),
          ),
        ],
      ),
      actions: [
        PressScale(
          child: TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.cancel),
          ),
        ),
        PressScale(
          child: FilledButton(
            onPressed: () => Navigator.pop(context, _controller.text.trim()),
            child: Text(l10n.save),
          ),
        ),
      ],
    );
  }
}

/// 环和图例只汇总下载与缓存。读取未完成或合计为零时保留空环。
class _StorageOverviewCard extends StatelessWidget {
  const _StorageOverviewCard({
    required this.videoSize,
    required this.cacheSize,
    required this.disk,
  });

  /// 下载视频目录占用；null 表示还在读。
  final int? videoSize;

  /// 图片 + 元数据缓存占用；null 表示还在读。
  final int? cacheSize;

  /// 卷容量（真实值，来自 `GetDiskFreeSpaceExW`）；null 表示拿不到。
  final DiskSpace? disk;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final total = videoSize == null || cacheSize == null
        ? null
        : videoSize! + cacheSize!;
    final accent = AppDesignTokens.accentOf(context);
    final neutral = AppDesignTokens.inkSubtleOf(context);
    final cacheColor = Color.lerp(accent, neutral, .72)!;
    String sizeOf(int? bytes) =>
        bytes == null ? '—' : CacheCleaner.formatSize(bytes);
    final ring = SizedBox.square(
      dimension: 96,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ExcludeSemantics(
            child: CircularProgressIndicator(
              value: total == null || total == 0 ? 0 : videoSize! / total,
              strokeWidth: 8,
              strokeAlign: CircularProgressIndicator.strokeAlignInside,
              strokeCap: StrokeCap.butt,
              color: accent,
              backgroundColor: total == null || total == 0
                  ? AppDesignTokens.strokeOf(context)
                  : cacheColor,
            ),
          ),
          Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  sizeOf(total),
                  semanticsLabel:
                      '${l10n.stCacheAndDownloads} ${sizeOf(total)}',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: heroInkOf(context),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          l10n.stStorageSpace,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: heroInkOf(context),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          disk == null
              ? l10n.stCacheAndDownloads
              : l10n.stDiskSummary(sizeOf(disk!.total), sizeOf(disk!.free)),
          style: TextStyle(fontSize: 13, color: neutral),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 40,
          runSpacing: 12,
          children: [
            _LegendItem(
              color: accent,
              label: l10n.download,
              value: sizeOf(videoSize),
            ),
            _LegendItem(
              color: cacheColor,
              label: l10n.cache,
              value: sizeOf(cacheSize),
            ),
          ],
        ),
      ],
    );
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: heroCardFillOf(context),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) =>
            constraints.maxWidth < MediaQuery.textScalerOf(context).scale(360)
            ? Column(children: [ring, const SizedBox(height: 16), info])
            : Row(
                children: [
                  ring,
                  const SizedBox(width: 32),
                  Expanded(child: info),
                ],
              ),
      ),
    );
  }
}

/// 行右侧的「当前值 + 箭头」：设计稿每张设置行都把值写在箭头左边，
/// 不是只有一个光秃秃的 `>`。
class _ValueChevron extends StatelessWidget {
  const _ValueChevron({this.value});

  final String? value;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (value != null) ...[
        Flexible(
          child: Text(
            value!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              color: AppDesignTokens.inkSubtleOf(context),
            ),
          ),
        ),
        const SizedBox(width: 4),
      ],
      Icon(
        Symbols.chevron_right_rounded,
        size: 18,
        color: AppDesignTokens.inkMutedOf(context),
      ),
    ],
  );
}

/// 图例项：色点 + 标签 + 数值。
class _LegendItem extends StatelessWidget {
  const _LegendItem({
    required this.color,
    required this.label,
    required this.value,
  });

  final Color color;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 8),
      Flexible(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: AppDesignTokens.inkSubtleOf(context),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: heroInkOf(context),
              ),
            ),
          ],
        ),
      ),
    ],
  );
}
