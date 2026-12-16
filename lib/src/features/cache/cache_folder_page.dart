import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:g1455/g1455.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../data/local/download_repository.dart';
import '../../domain/models/download.dart';
import '../shared/app_image_cache.dart';
import '../shared/press_scale.dart';
import 'cache_cards.dart';
import 'cache_format.dart';
import 'download_group_page.dart';
import '../../core/app_dialog.dart';
import '../shared/app_top_bar.dart';

/// 进入某个分组（系列）后的集合内页，对应离线缓存里点开文件夹的那一层。
///
/// 版式按离线缓存做成三段：**头部**（大封面 + 集合名 + 「播放全部」）、
/// **分段标题**（「正片」）、**剧集卡片网格**（封面带体积/时长角标，标题下一行）。
/// 原来的横排列表在只有一两条内容时下方会空出一大片，也没有「播放全部」这种
/// 集合级动作；网格 + 头部信息把这一页填满，也更接近用户的直觉。
class CacheFolderPage extends ConsumerStatefulWidget {
  const CacheFolderPage({super.key, required this.groupId});

  final String groupId;

  @override
  ConsumerState<CacheFolderPage> createState() => _CacheFolderPageState();
}

class _CacheFolderPageState extends ConsumerState<CacheFolderPage> {
  final _selected = <String>{};

  bool get _selecting => _selected.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final downloads = ref.watch(downloadProvider);
    return downloads.when(
      // 加载态也挂 AppBar：这一页是 push 进来的，没有顶栏用户就退不出去
      // （错误态与数据态都有 `AppTopBar()`）。
      loading: () => Scaffold(
        appBar: AppTopBar(),
        body: const Center(child: CircularProgressIndicator()),
      ),
      error: (error, _) => Scaffold(appBar: AppTopBar(), body: Center(child: Text('$error'))),
      data: (state) {
        final group = state.groups.where((item) => item.id == widget.groupId).firstOrNull;
        // 分组可能在别处被删掉了，这时直接把这一页收起来。
        if (group == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && Navigator.of(context).canPop()) Navigator.of(context).pop();
          });
          return Scaffold(appBar: AppTopBar(), body: const SizedBox.shrink());
        }
        final tasks = sortTasks(state.tasks.where((task) => _inGroup(task, group)), group.sort);
        final name = localizedGroupName(group, l10n);
        final gutter = AppResponsive.gutterFor(MediaQuery.sizeOf(context).width);
        return Scaffold(
          backgroundColor: AppDesignTokens.pageBackgroundOf(context),
          // 在 shell 分支内渲染：顶部主导航栏已由壳让位，这里用普通 AppBar，
          // 不再叠加 AppTopBar 的窗口按钮让位，避免导航与返回行之间空出一段。
          appBar: AppBar(
            // 与主页顶栏一致：无独立底色块、无底部分界线，与页面背景融为一体。
            backgroundColor: AppDesignTokens.pageBackgroundOf(context),
            elevation: 0,
            centerTitle: false,
            // 返回入口与标题垂直居中（AppBar 默认），左缘对齐页面留白。
            automaticallyImplyLeading: false,
            leadingWidth: gutter + 40,
            leading: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: EdgeInsets.only(left: gutter - 12),
                child: PressScale(
                  child: IconButton(
                    tooltip: _selecting
                        ? l10n.cancel
                        : MaterialLocalizations.of(context).backButtonTooltip,
                    onPressed: _selecting
                        ? () => setState(_selected.clear)
                        : () => Navigator.of(context).maybePop(),
                    icon: Icon(_selecting
                        ? Symbols.close_rounded
                        : Symbols.arrow_back_rounded),
                  ),
                ),
              ),
            ),
            titleSpacing: 4,
            // 超长系列名省略不换行，避免把右侧操作挤掉。
            title: Text(
              _selecting ? l10n.selectedItems(_selected.length) : name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: AppDesignTokens.inkOf(context),
                  ),
            ),
            actions: [
              Padding(
                padding: EdgeInsets.only(right: gutter - 12),
                child: _selecting
                    ? GlassButtonGroup(
                        items: [
                          GlassToolbarItem(icon: Tooltip(message: l10n.selectAll, child: const Icon(Symbols.select_all_rounded)), label: l10n.selectAll, onPressed: () => setState(() => _selected.addAll(tasks.map((task) => task.id)))),
                          GlassToolbarItem(icon: Tooltip(message: l10n.startAll, child: const Icon(Symbols.play_arrow_rounded)), label: l10n.startAll, onPressed: () => _run(ref.read(downloadProvider.notifier).resumeTasks({..._selected}))),
                          GlassToolbarItem(
                            icon: Tooltip(message: l10n.cacheMoveToGroup, child: const Icon(Symbols.drive_file_move_rounded)),
                            label: l10n.cacheMoveToGroup,
                            onPressed: () => _move({..._selected}),
                          ),
                          GlassToolbarItem(icon: Tooltip(message: l10n.deleteSelectedCache, child: const Icon(Symbols.delete_rounded)), label: l10n.deleteSelectedCache, onPressed: _deleteSelected),
                        ],
                      )
                    // 分组设置已下移到「正片」标题行右端（与网格右缘对齐），
                    // 导航栏右侧不再放按钮；多选态仍保留玻璃工具组。
                    : const SizedBox.shrink(),
              ),
            ],
          ),
          body: tasks.isEmpty
              ? _EmptyFolder(name: name)
              : ListView(
                  // 左右留白与主页同一套 gutterFor，网格在剩余额度里重新均分。
                  padding: EdgeInsets.fromLTRB(gutter, 12, gutter, 24 + MediaQuery.paddingOf(context).bottom),
                  children: [
                    _FolderHeader(
                      name: name,
                      tasks: tasks,
                      onPlayAll: _playAll,
                      onToggleAll: () => _toggleAll(tasks),
                      selecting: _selecting,
                      allSelected: tasks.isNotEmpty && tasks.every((task) => _selected.contains(task.id)),
                    ),
                    const SizedBox(height: 24),
                    // 分段标题行：「正片」放大到与右端「分组设置」按钮文字同一字号
                    // （titleMedium）；按钮右缘与下方网格最右列对齐（同一 ListView 留白）。
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            l10n.mainEpisodes,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              color: AppDesignTokens.accentOf(context),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        PressScale(
                          child: OutlinedButton.icon(
                            onPressed: () =>
                                showGroupEditor(context, ref, groupId: group.id),
                            icon: const Icon(Symbols.tune_rounded, size: 18),
                            label: Text(
                              l10n.groupSettings,
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w500),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _EpisodeGrid(
                      tasks: tasks,
                      selected: _selected,
                      selecting: _selecting,
                      onTap: (task) => _selecting ? _toggle(task.id) : _open(task),
                      onToggle: (task) => _toggle(task.id),
                      onMenu: (task, anchor) => _showTaskMenu(task, anchor),
                    ),
                  ],
                ),
        );
      },
    );
  }

  void _toggle(String id) => setState(() => _selected.contains(id) ? _selected.remove(id) : _selected.add(id));

  void _toggleAll(List<DownloadTask> tasks) => setState(() {
        final ids = tasks.map((task) => task.id).toSet();
        ids.every(_selected.contains) ? _selected.removeAll(ids) : _selected.addAll(ids);
      });

  /// 「播放全部」：从第一条已下完的开始播。
  ///
  /// 只挑已完成的 —— 没下完的没有本地文件，点了也播不了。
  Future<void> _playAll() async {
    final state = ref.read(downloadProvider).valueOrNull;
    if (state == null) return;
    final group = state.groups.where((item) => item.id == widget.groupId).firstOrNull;
    if (group == null) return;
    final completed = sortTasks(state.tasks.where((task) => _inGroup(task, group) && task.status == DownloadStatus.completed), group.sort);
    if (completed.isEmpty) return;
    // 直达播放器并按 playlist 顺序连播整组，不经过详情页。
    await openCachedPlaylist(context, ref, completed);
  }

  Future<void> _open(DownloadTask task) async {
    if (task.status != DownloadStatus.completed) return;
    await openCachedVideo(context, ref, task);
  }

  Future<void> _run(Future<void> future) async {
    await future;
    if (mounted) setState(_selected.clear);
  }

  /// 卡片右下角的 ⋮：复用外侧「更多」同一套 [showCacheCardMenu]
  /// （OverlayEntry 精确锚定 ⋮、水平居中、顶距 4px、边缘收进），统一样式。
  Future<void> _move(Set<String> ids) async {
    final moved = await moveCachedVideos(context, ref, ids, fromGroup: widget.groupId);
    if (moved && mounted) setState(_selected.clear);
  }

  Future<void> _showTaskMenu(DownloadTask task, BuildContext anchor) async {
    final l10n = AppLocalizations.of(context)!;
    final controller = ref.read(downloadProvider.notifier);
    await showCacheCardMenu(anchor, [
      if (task.status == DownloadStatus.completed)
        (label: l10n.play, icon: Symbols.play_arrow_rounded, onTap: () => _open(task), danger: false),
      if (task.status == DownloadStatus.downloading || task.status == DownloadStatus.queued)
        (label: l10n.pause, icon: Symbols.pause_rounded, onTap: () => controller.pauseTasks({task.id}), danger: false),
      if (task.status == DownloadStatus.paused)
        (label: l10n.resume, icon: Symbols.play_arrow_rounded, onTap: () => controller.resumeTasks({task.id}), danger: false),
      if (task.status == DownloadStatus.failed)
        (label: l10n.retry, icon: Symbols.refresh_rounded, onTap: () => controller.retry(task.id), danger: false),
      (label: l10n.select, icon: Symbols.check_circle_rounded, onTap: () => _toggle(task.id), danger: false),
      (label: l10n.cacheMoveToGroup, icon: Symbols.drive_file_move_rounded, onTap: () => _move({task.id}), danger: false),
      (label: l10n.deleteCache, icon: Symbols.delete_rounded, onTap: () => _deleteOne(task), danger: true),
    ]);
  }

  Future<void> _deleteOne(DownloadTask task) async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.deleteCache),
        content: Text(l10n.deleteCacheConfirmation(task.title)),
        actions: [
          PressScale(child: TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(l10n.cancel))),
          PressScale(child: FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: Text(l10n.delete))),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(downloadProvider.notifier).deleteTasks({task.id});
  }

  Future<void> _deleteSelected() async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.deleteSelectedCache),
        content: Text(l10n.deleteSelectedCacheConfirmation(_selected.length)),
        actions: [
          PressScale(child: TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(l10n.cancel))),
          PressScale(child: FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: Text(l10n.delete))),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(downloadProvider.notifier).deleteTasks({..._selected});
    if (mounted) setState(_selected.clear);
  }
}

/// 头部：左封面（叠两层纸的文件夹观感）+ 右侧集合名与操作。
class _FolderHeader extends StatelessWidget {
  const _FolderHeader({
    required this.name,
    required this.tasks,
    required this.onPlayAll,
    required this.onToggleAll,
    required this.selecting,
    required this.allSelected,
  });

  final String name;
  final List<DownloadTask> tasks;
  final VoidCallback onPlayAll;
  final VoidCallback onToggleAll;
  final bool selecting;
  final bool allSelected;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final completed = tasks.where((task) => task.status == DownloadStatus.completed).length;
    final total = totalBytesOf(tasks);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _HeaderCover(tasks: tasks),
        const SizedBox(width: 20),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Text(
                '${l10n.folderContents(tasks.length)} · ${l10n.folderSize(formatBytes(total))}',
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  // 「播放全部」是集合级的主操作，用实心按钮突出（同款处理）。
                  PressScale(child: FilledButton.icon(
                    onPressed: completed == 0 ? null : onPlayAll,
                    icon: const Icon(Symbols.play_arrow_rounded, size: 20),
                    label: Text(l10n.playAll),
                  )),
                  PressScale(child: OutlinedButton.icon(
                    onPressed: tasks.isEmpty ? null : onToggleAll,
                    icon: Icon(Symbols.check_circle_rounded, fill: selecting && allSelected ? 1 : 0, size: 18),
                    label: Text(l10n.selectAll),
                  )),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 头部的集合封面：与文件夹卡同一套"叠纸"观感，右下角标内容数。
class _HeaderCover extends StatelessWidget {
  const _HeaderCover({required this.tasks});

  final List<DownloadTask> tasks;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final cover = folderCoverImage(tasks);
    const width = 200.0;
    const height = 124.0;
    return SizedBox(
      width: width,
      height: height,
      child: Stack(
        children: [
          Positioned(left: 10, right: 10, top: 0, bottom: 10, child: _sheet(theme.colorScheme.surfaceContainerHighest.withValues(alpha: .55))),
          Positioned(left: 5, right: 5, top: 5, bottom: 5, child: _sheet(theme.colorScheme.surfaceContainerHighest.withValues(alpha: .8))),
          Positioned(
            left: 0,
            right: 0,
            top: 10,
            bottom: 0,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (cover != null)
                    FaceAlignedImage(provider: cover.image, faceUrl: cover.faceUrl, fit: BoxFit.cover)
                  else
                    ColoredBox(color: theme.colorScheme.surfaceContainerHighest, child: Icon(Symbols.folder_rounded, size: 40, color: theme.colorScheme.onSurfaceVariant)),
                  Positioned(right: 8, bottom: 8, child: CacheCoverBadge(icon: Symbols.folder_rounded, text: l10n.folderContents(tasks.length))),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sheet(Color color) => DecoratedBox(decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(AppRadius.md)));
}

/// 剧集卡片网格。
class _EpisodeGrid extends StatelessWidget {
  const _EpisodeGrid({required this.tasks, required this.selected, required this.selecting, required this.onTap, required this.onToggle, required this.onMenu});

  final List<DownloadTask> tasks;
  final Set<String> selected;
  final bool selecting;
  final ValueChanged<DownloadTask> onTap;
  final ValueChanged<DownloadTask> onToggle;
  final void Function(DownloadTask task, BuildContext anchorContext) onMenu;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // 与主页/缓存列表同一套网格节奏：内容宽推列数（每行最多 6）、列间距 20 均分。
        final columns = (constraints.maxWidth / 240).floor().clamp(2, 6);
        final width = (constraints.maxWidth - 20 * (columns - 1)) / columns;
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 20,
            crossAxisSpacing: 20,
            // 卡片 = 16:9 封面 + 标题一行（6 间距 + 24 行高）+ 2 富余。
            mainAxisExtent: width * 9 / 16 + 32,
          ),
          itemCount: tasks.length,
          itemBuilder: (context, index) {
            final task = tasks[index];
            return CacheEpisodeCard(
              task: task,
              selected: selected.contains(task.id),
              selecting: selecting,
              onTap: () => onTap(task),
              onLongPress: () => onToggle(task),
              onMenu: (anchor) => onMenu(task, anchor),
            );
          },
        );
      },
    );
  }
}

class _EmptyFolder extends StatelessWidget {
  const _EmptyFolder({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Symbols.folder_open_rounded, size: 48, color: theme.colorScheme.onSurfaceVariant.withValues(alpha: .6)),
          const SizedBox(height: 12),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 32), child: Text(name, textAlign: TextAlign.center, style: theme.textTheme.titleMedium)),
          const SizedBox(height: 6),
          Text(AppLocalizations.of(context)!.emptyCacheHint, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}

bool _inGroup(DownloadTask task, DownloadGroup group) => group.id == 'default' || task.groupIds.contains(group.id);

/// 按分组自己的排序设置排一遍任务。
List<DownloadTask> sortTasks(Iterable<DownloadTask> source, DownloadGroupSort sort) {
  final tasks = source.toList();
  switch (sort) {
    case DownloadGroupSort.recentlyUpdated:
      tasks.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    case DownloadGroupSort.name:
      tasks.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    case DownloadGroupSort.defaultOrder:
      // 默认序：正在下的排前面，然后按加入时间倒序 —— 刚下的先看到。
      tasks.sort((a, b) {
        final activeA = a.status == DownloadStatus.downloading ? 0 : 1;
        final activeB = b.status == DownloadStatus.downloading ? 0 : 1;
        if (activeA != activeB) return activeA - activeB;
        return b.createdAt.compareTo(a.createdAt);
      });
  }
  return tasks;
}
