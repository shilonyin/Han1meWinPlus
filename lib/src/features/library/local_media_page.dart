import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/loading_indicators.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../../core/app_radius.dart';
import '../../core/app_design_tokens.dart';
import '../../core/format_bytes.dart';
import '../../data/local/local_media_repository.dart';
import '../../core/local_media_scanner.dart';
import '../shared/glass/glass_scroll_edge_bar.dart';
import '../settings/settings_controller.dart';
import '../settings/settings_sub_page.dart';
import '../shared/press_scale.dart';
import '../video/video_page.dart';

/// 本地媒体库：扫描用户指定的目录，把里面的视频列出来直接播放。
///
/// 与在线视频是两条独立的来源——本地文件没有封面 / 作者 / 标签，
/// 列表只显示文件名解析出的标题，点开后走同一个播放页（传 localVideo）。
///
/// 视觉按 `p_localmedia` 设计稿重做：页头 19 Bold + 副标题、目录信息卡白底圆角 16、
/// 全部视频区标题与计数、白底圆角列表行（深色封面块 + 标题 + 元数据 + 播放圆钮）。
/// 目录扫描 / 文件打开逻辑保持原样，只改颜色、间距与排版。
class LocalMediaPage extends ConsumerStatefulWidget {
  const LocalMediaPage({super.key});

  @override
  ConsumerState<LocalMediaPage> createState() => _LocalMediaPageState();
}

class _LocalMediaPageState extends ConsumerState<LocalMediaPage> {
  var _scanning = false;

  Future<void> _pickDirectory() async {
    final l10n = AppLocalizations.of(context)!;
    final selected = await FilePicker.platform.getDirectoryPath(dialogTitle: l10n.localMediaDirectory);
    if (selected == null) return;
    await _rescan(selected);
  }

  Future<void> _rescan(String directory) async {
    final controller = ref.read(settingsProvider.notifier);
    setState(() => _scanning = true);
    try {
      if (directory.isNotEmpty) await controller.saveChanges((current) => current.copyWith(localMediaDirectory: directory));
      await ref.read(localMediaRepositoryProvider).rescan(directory);
      await ref.read(localMediaRepositoryProvider).watchDirectory(directory);
      ref.invalidate(localMediaProvider);
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final settings = ref.watch(settingsProvider).valueOrNull;
    final directory = settings?.localMediaDirectory ?? '';
    final entries = ref.watch(localMediaProvider).valueOrNull ?? const [];
    final bar = AppBar(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      leading: settingsSubPageBack(context),
      title: Text(l10n.localMedia),
    );
    // 列表头部（页头 / 目录卡 / 分段标题）是固定几块，先建好；
    // 下面的视频条目交给 ListView.builder 按视口懒构建 —— 目录里有几百个视频时，
    // 不会一次性把所有 _MediaRow（每个含封面、按钮与菜单）都建出来。
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    final accent = AppDesignTokens.accentOf(context);
    final listHeader = <Widget>[
      Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(l10n.localMedia, style: TextStyle(fontSize: 19.5, fontWeight: FontWeight.w700, color: AppDesignTokens.inkOf(context))),
          const SizedBox(width: 10),
          Text(
            isEn ? 'Videos added from this PC' : '从本机添加的视频',
            style: TextStyle(fontSize: 12, color: AppDesignTokens.inkMutedOf(context)),
          ),
          const Spacer(),
          _AccentButton(icon: Symbols.add_rounded, label: l10n.localMediaPickDirectory, onPressed: _scanning ? null : _pickDirectory),
        ],
      ),
      const SizedBox(height: 16),
      Container(
        decoration: BoxDecoration(color: AppDesignTokens.surfaceOf(context), borderRadius: BorderRadius.circular(AppRadius.lg)),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: accent.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(AppRadius.sm)),
              child: Icon(Symbols.folder_rounded, size: 20, color: accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(directory.isEmpty ? l10n.localMediaHint : directory, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppDesignTokens.inkOf(context))),
                  const SizedBox(height: 4),
                  Text(_metaLabel(l10n, entries, isEn), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: AppDesignTokens.inkMutedOf(context))),
                ],
              ),
            ),
            const SizedBox(width: 12),
            _SoftButton(icon: Symbols.refresh_rounded, label: l10n.localMediaRescan, onPressed: _scanning || directory.isEmpty ? null : () => _rescan(directory)),
          ],
        ),
      ),
      const SizedBox(height: 20),
      Row(
        children: [
          Text(
            isEn ? 'All videos' : '全部视频',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppDesignTokens.inkOf(context)),
          ),
          const SizedBox(width: 8),
          Text(
            isEn ? '${entries.length} items' : '共 ${entries.length} 个',
            style: TextStyle(fontSize: 11.5, color: AppDesignTokens.inkMutedOf(context)),
          ),
        ],
      ),
      const SizedBox(height: 12),
    ];
    final tailCount = _scanning || entries.isEmpty ? 1 : entries.length;
    return Scaffold(
      backgroundColor: AppDesignTokens.pageBackgroundOf(context),
      // 顶栏挂 g1455 的 scroll edge：列表滚到它下面时被模糊淡出。
      extendBodyBehindAppBar: true,
      appBar: glassScrollEdgeAppBar(bar),
      body: ListView.builder(
        padding: EdgeInsets.fromLTRB(24, barExtent(bar) + 16, 24, 24),
        itemCount: listHeader.length + tailCount,
        itemBuilder: (context, index) {
          if (index < listHeader.length) return listHeader[index];
          if (_scanning) {
            return const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: M3EContainedLoadingIndicator()),
            );
          }
          if (entries.isEmpty) {
            return _EmptyState(onPick: _pickDirectory, l10n: l10n);
          }
          final entry = entries[index - listHeader.length];
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _MediaRow(
              entry: entry,
              onOpen: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => VideoPage(
                    id: entry.id,
                    localVideo: entry.toVideoDetail(),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// 目录卡副行：`128 个视频 · 42.6 GB`；未选目录时退化为提示语。
  static String _metaLabel(AppLocalizations l10n, List<LocalMediaEntry> entries, bool isEn) {
    if (entries.isEmpty) return l10n.localMediaHint;
    final total = entries.fold<int>(0, (sum, entry) => sum + entry.fileSize);
    return isEn
        ? '${entries.length} videos · ${formatBytes(total)}'
        : '${entries.length} 个视频 · ${formatBytes(total)}';
  }
}

/// 单个本地视频行：白底圆角 16，深色封面块 + 标题/元数据 + 右侧播放圆钮。
class _MediaRow extends StatelessWidget {
  const _MediaRow({required this.entry, required this.onOpen});

  final LocalMediaEntry entry;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final name = entry.path.split(RegExp(r'[\\/]')).last;
    final dot = name.lastIndexOf('.');
    final ext = dot <= 0 ? '' : name.substring(dot + 1).toUpperCase();
    return Material(
      color: AppDesignTokens.surfaceOf(context),
      borderRadius: BorderRadius.circular(AppRadius.lg),
      clipBehavior: Clip.antiAlias,
      child: PressScale(child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              // 封面块：使用自适应场底 + 墨色播放图标，深浅色均保持高对比，避免深色下白底白图标隐身。
              Container(
                width: 88,
                height: 50,
                decoration: BoxDecoration(
                  color: AppDesignTokens.fieldFillOf(context),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Icon(
                  Symbols.play_arrow_rounded,
                  size: 22,
                  color: AppDesignTokens.inkOf(context),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(entry.title.isNotEmpty ? entry.title : name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppDesignTokens.inkOf(context))),
                    const SizedBox(height: 4),
                    Text('${formatBytes(entry.fileSize)} · ${_formatDate(entry.modifiedAt)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: AppDesignTokens.inkMutedOf(context))),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              if (ext.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(color: AppDesignTokens.fieldFillOf(context), borderRadius: BorderRadius.circular(AppRadius.xs)),
                  child: Text(ext, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: AppDesignTokens.inkMutedOf(context))),
                ),
              const SizedBox(width: 12),
              PressScale(
                child: Material(
                  color: AppDesignTokens.accentOf(context),
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: onOpen,
                    child: SizedBox(
                      width: 32,
                      height: 32,
                      child: Icon(
                        Symbols.play_arrow_rounded,
                        size: 18,
                        color: AppDesignTokens.onAccentOf(context),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
    )));
  }
}

/// 空状态：图标 + 说明 + 选目录按钮，居中且友好。
class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onPick, required this.l10n});

  final VoidCallback? onPick;
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(color: AppDesignTokens.surfaceOf(context), borderRadius: BorderRadius.circular(AppRadius.lg)),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(color: AppDesignTokens.fieldFillOf(context), borderRadius: BorderRadius.circular(AppRadius.lg)),
            child: Icon(Symbols.video_library_rounded, size: 30, color: AppDesignTokens.inkMutedOf(context)),
          ),
          const SizedBox(height: 16),
          Text(l10n.localMediaEmpty, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: AppDesignTokens.inkSubtleOf(context))),
          const SizedBox(height: 16),
          _AccentButton(icon: Symbols.folder_open_rounded, label: l10n.localMediaPickDirectory, onPressed: onPick),
        ],
      ),
    );
  }
}

/// 主按钮：accent 实底、白字、圆角 10。
class _AccentButton extends StatelessWidget {
  const _AccentButton({required this.icon, required this.label, required this.onPressed});

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final accent = AppDesignTokens.accentOf(context);
    final onAccent = AppDesignTokens.onAccentOf(context);
    return PressScale(
      enabled: enabled,
      child: Material(
        color: enabled ? accent : AppDesignTokens.fieldFillOf(context),
        borderRadius: BorderRadius.circular(AppRadius.sm),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 16, color: enabled ? onAccent : AppDesignTokens.inkMutedOf(context)),
                const SizedBox(width: 6),
                Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: enabled ? onAccent : AppDesignTokens.inkMutedOf(context))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 次按钮：fieldFill 底、inkSubtle 字、无描边，与设计稿「重新扫描」一致。
class _SoftButton extends StatelessWidget {
  const _SoftButton({required this.icon, required this.label, required this.onPressed});

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final fg = enabled ? AppDesignTokens.inkSubtleOf(context) : AppDesignTokens.inkMutedOf(context);
    return PressScale(
      enabled: enabled,
      child: Material(
        color: AppDesignTokens.fieldFillOf(context),
        borderRadius: BorderRadius.circular(AppRadius.sm),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 16, color: fg),
                const SizedBox(width: 6),
                Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: fg)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 修改时间：MM-DD。
String _formatDate(DateTime time) {
  final month = time.month.toString().padLeft(2, '0');
  final day = time.day.toString().padLeft(2, '0');
  return '$month-$day';
}
