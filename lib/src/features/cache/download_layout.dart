import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:file_picker/file_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import '../shared/app_toast.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../core/disk_space.dart';
import '../../core/platform_paths.dart';
import '../../data/local/comic_download_repository.dart';
import '../../domain/models/download.dart';
import '../comics/comic_download_service.dart';
import '../settings/settings_controller.dart';
import '../settings/settings_controls.dart';
import '../shared/coast_landscape.dart';
import '../shared/hero_theme.dart';
import '../shared/press_scale.dart';
import 'cache_format.dart';

/// 只在目录变化或定时刷新时查询磁盘，避免下载进度回调造成同步查盘。
final _volume = FutureProvider.autoDispose.family<DiskSpace?, String>((
  ref,
  path,
) {
  if (path.isEmpty) return null;
  final timer = Timer(const Duration(seconds: 30), ref.invalidateSelf);
  ref.onDispose(timer.cancel);
  return _readVolume(path);
});

// 新的漫画根目录可能尚未创建，向上找到同一卷的现存目录。
Future<DiskSpace?> _readVolume(String path) => Isolate.run(() {
  var current = Directory(path);
  while (!current.existsSync() && current.parent.path != current.path) {
    current = current.parent;
  }
  return DiskSpace.of(current);
});

final _folder = FutureProvider.autoDispose.family<String, bool>((
  ref,
  comic,
) async {
  final path = ref.watch(
    settingsProvider.select(
      (s) => comic
          ? s.valueOrNull?.comicDownloadPath
          : s.valueOrNull?.downloadPath,
    ),
  );
  if (comic) return (await ComicDownloadService.instance.rootDir()).path;
  return path == null ? '' : normalizeDownloadPath(path);
});

class DownloadLayout extends StatelessWidget {
  const DownloadLayout({
    super.key,
    required this.comic,
    required this.onModeChanged,
    required this.tabs,
    required this.summary,
    required this.active,
    required this.failed,
    required this.sort,
    required this.onSort,
    required this.filter,
    required this.onFilter,
    required this.actions,
    required this.children,
    required this.usage,
    this.selection,
  });

  final bool comic;
  final ValueChanged<bool> onModeChanged;
  final TabController tabs;
  final String summary;
  final int active;
  final int failed;
  final DownloadGroupSort sort;
  final ValueChanged<DownloadGroupSort> onSort;
  final DownloadStatus? filter;
  final ValueChanged<DownloadStatus?> onFilter;
  final List<Widget> actions;
  final List<Widget> children;
  final List<String> usage;
  final Widget? selection;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final size = MediaQuery.sizeOf(context);
    final gutter = AppResponsive.gutterFor(size.width);
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final compact = size.height < 650 || scale > 1.4;
    final mode = SettingsSegments<bool>(
      value: comic,
      onChanged: onModeChanged,
      options: [
        (false, l.dlTypeSeries, Symbols.video_library_rounded),
        (true, l.read, Symbols.menu_book_rounded),
      ],
    );
    final hero = Stack(
      alignment: Alignment.centerLeft,
      children: [
        const Positioned.fill(
          child: IgnorePointer(child: CoastLandscape(harbor: true)),
        ),
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: gutter,
            vertical: compact ? 8 : 12,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: double.infinity,
              minHeight: compact ? 60 : 92,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 24,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (size.width >= 550 * scale)
                      Semantics(
                        header: true,
                        child: Text(
                          l.downloadManage,
                          style: TextStyle(
                            fontSize: compact ? 22 : 27,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                            color: heroInkOf(context),
                          ),
                        ),
                      ),
                    mode,
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  summary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    color: heroInkSubtleOf(context),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
    final labels = [
      l.cachedDownloads,
      active == 0 ? l.downloading : l.cacheDownloadingCount(active),
      l.dlLocalMedia,
    ];
    final tabBar = TabBar(
      controller: tabs,
      isScrollable: true,
      tabAlignment: TabAlignment.start,
      dividerColor: Colors.transparent,
      labelColor: AppDesignTokens.inkOf(context),
      unselectedLabelColor: AppDesignTokens.inkSubtleOf(context),
      labelStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
      unselectedLabelStyle: const TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w500,
      ),
      labelPadding: const EdgeInsets.only(right: 24),
      splashBorderRadius: BorderRadius.circular(AppRadius.sm),
      indicatorColor: AppDesignTokens.accentOf(context),
      indicatorWeight: 2,
      indicatorSize: TabBarIndicatorSize.label,
      tabs: [
        for (final label in labels)
          Tab(text: label, height: 44 * scale.clamp(1.0, 2.0)),
      ],
    );
    final menu =
        selection ??
        Wrap(
          spacing: 4,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (failed > 0 &&
                tabs.index != 2 &&
                filter != DownloadStatus.failed)
              CacheAction(
                icon: Symbols.error_outline_rounded,
                label: l.cacheFailedCount(failed),
                danger: true,
                showLabel: true,
                onPressed: () {
                  if (tabs.index != 1) tabs.animateTo(1);
                  onFilter(DownloadStatus.failed);
                },
              ),
            ...actions,
            if (tabs.index == 1)
              _ToolbarMenu<DownloadStatus?>(
                tooltip: l.filter,
                icon: Symbols.filter_list_rounded,
                selected: filter,
                highlighted: filter != null,
                entries: [
                  (null, l.all),
                  for (final status in DownloadStatus.values)
                    if (status != DownloadStatus.completed)
                      (status, taskStatusLabel(l, status)),
                ],
                onChanged: onFilter,
              ),
            if (tabs.index != 2)
              _ToolbarMenu<DownloadGroupSort>(
                tooltip: l.taskSort,
                icon: Symbols.sort_rounded,
                selected: sort,
                highlighted: sort != DownloadGroupSort.defaultOrder,
                entries: [
                  (DownloadGroupSort.defaultOrder, l.sortByDefault),
                  (DownloadGroupSort.recentlyUpdated, l.sortByRecent),
                  (DownloadGroupSort.name, l.sortByName),
                ],
                onChanged: onSort,
              ),
          ],
        );
    return LayoutBuilder(
      builder: (context, constraints) {
        final stack =
            constraints.maxWidth < 940 * scale ||
            selection != null && constraints.maxWidth < 1100 * scale;
        return Column(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: constraints.maxHeight * (stack ? .44 : .48),
              ),
              child: SingleChildScrollView(
                primary: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    hero,
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: gutter),
                      child: _DownloadOverview(comic: comic, usage: usage),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 8),
              child: stack
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        tabBar,
                        if (tabs.index != 2 || actions.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          SingleChildScrollView(
                            primary: false,
                            scrollDirection: Axis.horizontal,
                            child: menu,
                          ),
                        ],
                      ],
                    )
                  : Row(
                      children: [
                        Expanded(child: tabBar),
                        if (tabs.index != 2 || actions.isNotEmpty)
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth:
                                  (constraints.maxWidth - gutter * 2) * .63,
                            ),
                            child: menu,
                          ),
                      ],
                    ),
            ),
            Expanded(
              child: TabBarView(controller: tabs, children: children),
            ),
          ],
        );
      },
    );
  }
}

class _DownloadOverview extends ConsumerWidget {
  const _DownloadOverview({required this.comic, required this.usage});
  final bool comic;
  final List<String> usage;

  Future<void> _open(BuildContext context, String path) async {
    final error = AppLocalizations.of(context)!.loadFailed(path);
    try {
      if (await Directory(path).exists() &&
          await launchUrl(
            Uri.directory(path, windows: true),
            mode: LaunchMode.externalApplication,
          ))
        return;
    } catch (_) {
      // 路径可能指向刚拔出的移动硬盘。
    }
    if (context.mounted) showAppToast(context, error);
  }

  Future<void> _pick(WidgetRef ref, String title) async {
    final selected = await FilePicker.platform.getDirectoryPath(
      dialogTitle: title,
    );
    if (selected == null || selected.isEmpty || !ref.context.mounted) return;
    await ref
        .read(settingsProvider.notifier)
        .saveChanges(
          (s) => comic
              ? s.copyWith(comicDownloadPath: selected)
              : s.copyWith(downloadPath: selected),
        );
    if (comic) await ComicDownloadStore.instance.rescan();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context)!;
    final path = ref.watch(_folder(comic)).valueOrNull ?? '';
    final disk = ref.watch(_volume(path)).valueOrNull;
    final accent = AppDesignTokens.accentOf(context);
    final subtle = AppDesignTokens.inkSubtleOf(context);
    final titleStyle = TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      color: AppDesignTokens.inkOf(context),
    );
    final hintStyle = TextStyle(fontSize: 12.5, color: subtle);
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final compact = MediaQuery.sizeOf(context).width < 850 * scale;
    final folder = Row(
      children: [
        Expanded(
          child: Tooltip(
            message: path.isEmpty ? l.cacheNotSet : '${l.openFolder}  $path',
            child: PressScale(
              scale: .995,
              enabled: path.isNotEmpty,
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: path.isEmpty ? null : () => _open(context, path),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Icon(
                          Symbols.folder_open_rounded,
                          size: 21,
                          color: subtle,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                l.cacheDownloadFolder,
                                style: titleStyle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                path.isEmpty ? l.cacheNotSet : path,
                                style: hintStyle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        CacheAction(
          icon: Symbols.drive_folder_upload_rounded,
          label: l.cacheChangeFolder,
          showLabel: !compact,
          onPressed: () => _pick(ref, l.dlChooseFolder),
        ),
      ],
    );
    final used = l.cacheUsedSpace(disk == null ? '—' : formatBytes(disk.used));
    final free = l.cacheFreeSpace(disk == null ? '—' : formatBytes(disk.free));
    final meter = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                used,
                style: titleStyle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Flexible(
              child: Align(
                alignment: Alignment.centerRight,
                child: Text(
                  free,
                  style: hintStyle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        DecoratedBox(
          decoration: BoxDecoration(
            color: AppDesignTokens.strokeOf(context),
            borderRadius: BorderRadius.circular(AppRadius.pill),
          ),
          child: SizedBox(
            width: double.infinity,
            height: 4,
            child: disk == null || disk.total <= 0
                ? null
                : FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: (disk.used / disk.total).clamp(0.0, 1.0),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: accent,
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                      ),
                    ),
                  ),
          ),
        ),
        if (usage.isNotEmpty && (!compact || comic)) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 16,
            runSpacing: 4,
            children: [for (final item in usage) Text(item, style: hintStyle)],
          ),
        ],
      ],
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: AppDesignTokens.strokeOf(context)),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: compact ? 8 : 12),
        child: compact
            ? Column(children: [folder, const SizedBox(height: 12), meter])
            : Row(
                children: [
                  Expanded(flex: 7, child: folder),
                  Container(
                    width: 1,
                    height: 44,
                    margin: const EdgeInsets.symmetric(horizontal: 24),
                    color: AppDesignTokens.strokeOf(context),
                  ),
                  Expanded(flex: 4, child: meter),
                ],
              ),
      ),
    );
  }
}

class CacheAction extends StatelessWidget {
  const CacheAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.showLabel = false,
    this.tonal = false,
    this.danger = false,
    this.tooltip,
  });
  final IconData icon;
  final String label;
  final String? tooltip;
  final VoidCallback? onPressed;
  final bool showLabel;
  final bool tonal;
  final bool danger;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = danger
        ? scheme.error
        : tonal
        ? scheme.primary
        : AppDesignTokens.inkSubtleOf(context);
    final radius = BorderRadius.circular(AppRadius.sm);
    return Tooltip(
      message: tooltip ?? label,
      child: PressScale(
        enabled: onPressed != null,
        child: Material(
          color: tonal && !showLabel
              ? color.withValues(alpha: .08)
              : Colors.transparent,
          borderRadius: radius,
          child: InkWell(
            onTap: onPressed,
            focusColor: scheme.primary.withValues(alpha: .14),
            hoverColor: color.withValues(alpha: .065),
            borderRadius: radius,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: showLabel ? 12 : 8,
                vertical: 8,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: 20,
                    color: onPressed == null
                        ? Theme.of(context).disabledColor
                        : color,
                  ),
                  if (showLabel) ...[
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: onPressed == null
                              ? Theme.of(context).disabledColor
                              : color,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolbarMenu<T> extends StatelessWidget {
  const _ToolbarMenu({
    required this.tooltip,
    required this.icon,
    required this.selected,
    required this.highlighted,
    required this.entries,
    required this.onChanged,
  });
  final String tooltip;
  final IconData icon;
  final T selected;
  final bool highlighted;
  final List<(T, String)> entries;
  final ValueChanged<T> onChanged;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final current = entries.firstWhere((item) => item.$1 == selected).$2;
    return MenuAnchor(
      alignmentOffset: const Offset(0, 4),
      style: MenuStyle(
        padding: const WidgetStatePropertyAll(EdgeInsets.all(4)),
        backgroundColor: WidgetStatePropertyAll(
          AppDesignTokens.surfaceRaisedOf(context),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
        ),
      ),
      menuChildren: [
        for (final (value, label) in entries)
          MenuItemButton(
            leadingIcon: value == selected
                ? Icon(Symbols.check_rounded, size: 18, color: scheme.primary)
                : const SizedBox.square(dimension: 18),
            onPressed: () => onChanged(value),
            child: Text(label),
          ),
      ],
      builder: (context, controller, _) => CacheAction(
        icon: icon,
        label: current,
        tooltip: tooltip,
        showLabel: highlighted,
        tonal: highlighted || controller.isOpen,
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
      ),
    );
  }
}

class DownloadAction extends StatefulWidget {
  const DownloadAction({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
  });
  final String label;
  final IconData icon;
  final Future<void> Function() onPressed;
  @override
  State<DownloadAction> createState() => _DownloadActionState();
}

class _DownloadActionState extends State<DownloadAction> {
  bool busy = false;
  Future<void> _run() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await widget.onPressed();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => CacheAction(
    icon: busy ? Symbols.hourglass_top_rounded : widget.icon,
    label: widget.label,
    tonal: true,
    onPressed: busy ? null : _run,
  );
}

int compareQueued(
  DownloadGroupSort sort,
  DownloadStatus a,
  DownloadStatus b,
  String titleA,
  String titleB,
  int createdA,
  int createdB,
  int updatedA,
  int updatedB,
) {
  int rank(DownloadStatus s) => switch (s) {
    DownloadStatus.downloading => 0,
    DownloadStatus.queued => 1,
    DownloadStatus.paused => 2,
    DownloadStatus.failed => 3,
    DownloadStatus.completed => 4,
  };
  final result = switch (sort) {
    DownloadGroupSort.defaultOrder => rank(a).compareTo(rank(b)),
    DownloadGroupSort.name => titleA.toLowerCase().compareTo(
      titleB.toLowerCase(),
    ),
    DownloadGroupSort.recentlyUpdated => updatedB.compareTo(updatedA),
  };
  return result != 0 ? result : createdB.compareTo(createdA);
}

class CacheEmptyState extends StatelessWidget {
  const CacheEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.hint,
    this.reset,
    this.comic = false,
  });
  final bool comic;
  final IconData icon;
  final String title;
  final String hint;
  final VoidCallback? reset;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final muted = AppDesignTokens.inkSubtleOf(context);
    return Center(
      child: SingleChildScrollView(
        primary: false,
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (reset == null) ...[
              Icon(icon, size: 32, color: muted),
              const SizedBox(height: 12),
            ],
            Text(
              reset == null
                  ? title
                  : comic
                  ? l.comicNoMatch
                  : l.noMatchingEpisodes,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: AppDesignTokens.inkOf(context),
              ),
            ),
            const SizedBox(height: 8),
            if (reset != null)
              CacheAction(
                icon: Symbols.filter_list_off_rounded,
                label: l.viewAll,
                tonal: true,
                showLabel: true,
                onPressed: reset,
              )
            else
              Text(
                hint,
                textAlign: TextAlign.center,
                style: TextStyle(
                  height: 1.5,
                  fontSize: 13,
                  color: AppDesignTokens.inkSubtleOf(context),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
