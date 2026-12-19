import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../data/local/download_repository.dart';
import '../../domain/models/download.dart';
import 'download_layout.dart';
import '../shared/coast_landscape.dart';
import '../shared/press_scale.dart';
import 'cache_cards.dart';
import 'cache_format.dart';
import 'download_group_page.dart';
import '../../core/app_dialog.dart';
import '../shared/app_top_bar.dart';

class CacheFolderPage extends ConsumerStatefulWidget {
  const CacheFolderPage({super.key, required this.groupId, this.preferList});
  final bool? preferList;

  final String groupId;

  @override
  ConsumerState<CacheFolderPage> createState() => _CacheFolderPageState();
}

class _CacheFolderPageState extends ConsumerState<CacheFolderPage> {
  final _selected = <String>{};
  late bool? _preferList = widget.preferList;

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
      error: (error, _) => Scaffold(
        appBar: AppTopBar(),
        body: Center(child: Text('$error')),
      ),
      data: (state) {
        final group = state.groups
            .where((item) => item.id == widget.groupId)
            .firstOrNull;
        // 分组可能在别处被删掉了，这时直接把这一页收起来。
        if (group == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && Navigator.of(context).canPop())
              Navigator.of(context).pop();
          });
          return Scaffold(appBar: AppTopBar(), body: const SizedBox.shrink());
        }
        final members = state.tasks
            .where((task) => _inGroup(task, group))
            .toList(growable: false);
        final tasks = sortTasks(members, group.sort);
        // 按首页的顺序选已完成分集的封面，修改分组排序不改变封面。
        final cover = MediaQuery.sizeOf(context).width < 720
            ? null
            : folderCoverImage(
                    members
                        .where((t) => t.status == DownloadStatus.completed)
                        .toList(growable: false),
                  ) ??
                  folderCoverImage(members);
        final name = localizedGroupName(group, l10n);
        final gutter = AppResponsive.gutterFor(
          MediaQuery.sizeOf(context).width,
        );
        final asList = _preferList ?? !tasks.any(hasDownloadCover);
        final ids = tasks.map((t) => t.id).toSet();
        final selected = ids.intersection(_selected);
        final selecting = selected.isNotEmpty;
        final canStart = tasks.any(
          (t) =>
              selected.contains(t.id) &&
              (t.status == DownloadStatus.paused ||
                  t.status == DownloadStatus.failed),
        );
        final canPause = tasks.any(
          (t) =>
              selected.contains(t.id) &&
              (t.status == DownloadStatus.downloading ||
                  t.status == DownloadStatus.queued),
        );
        final controller = ref.read(downloadProvider.notifier);
        void clear() => setState(_selected.clear);
        void selectAll() => setState(() => _selected.addAll(ids));
        final compact =
            MediaQuery.sizeOf(context).width <
            640 * AppResponsive.textScaleOf(context);
        return Scaffold(
          backgroundColor: AppDesignTokens.pageBackgroundOf(context),
          appBar: AppBar(
            backgroundColor: AppDesignTokens.pageBackgroundOf(context),
            automaticallyImplyLeading: false,
            leadingWidth: gutter + 40,
            leading: Align(
              alignment: Alignment.centerRight,
              child: CacheAction(
                label: selecting
                    ? l10n.cancel
                    : MaterialLocalizations.of(context).backButtonTooltip,
                icon: selecting
                    ? Symbols.close_rounded
                    : Symbols.arrow_back_rounded,
                onPressed: selecting
                    ? clear
                    : () => Navigator.of(context).maybePop(),
              ),
            ),
            centerTitle: false,
            titleSpacing: 8,
            title: Text(
              selecting ? l10n.selectedItems(selected.length) : name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: AppDesignTokens.inkOf(context),
              ),
            ),
            actions: [
              if (selecting) ...[
                CacheAction(
                  icon: Symbols.select_all_rounded,
                  label: l10n.selectAll,
                  onPressed: selectAll,
                ),
                if (canPause)
                  CacheAction(
                    icon: Symbols.pause_rounded,
                    label: l10n.pauseAll,
                    onPressed: () => _run(controller.pauseTasks(selected)),
                  ),
                CacheAction(
                  icon: Symbols.play_arrow_rounded,
                  label: l10n.startAll,
                  onPressed: canStart
                      ? () => _run(controller.resumeTasks(selected))
                      : null,
                ),
                CacheAction(
                  icon: Symbols.drive_file_move_rounded,
                  label: l10n.cacheMoveToGroup,
                  tonal: true,
                  showLabel: !compact,
                  onPressed: () => _move(selected),
                ),
                CacheAction(
                  icon: Symbols.delete_rounded,
                  label: l10n.deleteSelectedCache,
                  danger: true,
                  onPressed: () => _deleteSelected(selected),
                ),
              ],
              SizedBox(width: gutter),
            ],
          ),
          body: CallbackShortcuts(
            bindings: {
              if (tasks.isNotEmpty)
                const SingleActivator(LogicalKeyboardKey.keyA, control: true):
                    selectAll,
              if (selecting)
                const SingleActivator(LogicalKeyboardKey.escape): clear,
            },
            child: Focus(
              autofocus: true,
              skipTraversal: true,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final contentWidth = (constraints.maxWidth - gutter * 2)
                      .clamp(0.0, double.infinity);
                  final columns = (contentWidth / 240)
                      .floor()
                      .clamp(contentWidth < 340 ? 1 : 2, 6);
                  final width =
                      (contentWidth - 20 * (columns - 1)) / columns;
                  Widget buildEpisode(BuildContext context, int index) {
                    final task = tasks[index];
                    return Builder(
                      builder: (anchor) => CacheEpisodeCard(
                        key: ValueKey(task.id),
                        task: task,
                        asRow: asList,
                        selected: selected.contains(task.id),
                        selecting: selecting,
                        onTap: () => selecting
                            ? _toggle(task.id)
                            : task.status == DownloadStatus.completed
                            ? _open(task)
                            : _showTaskMenu(task, anchor),
                        onLongPress: () => _toggle(task.id),
                        onMenu: (anchor, position) =>
                            _showTaskMenu(task, anchor, position),
                      ),
                    );
                  }

                  return CustomScrollView(
                    slivers: [
                      SliverToBoxAdapter(
                        child: Stack(
                          children: [
                            const Positioned.fill(
                              child: IgnorePointer(
                                child: CoastLandscape(harbor: true, quiet: true),
                              ),
                            ),
                            Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: gutter,
                                vertical: 16,
                              ),
                              child: _FolderHeader(
                                name: name,
                                cover: cover,
                                tasks: tasks,
                                onPlayAll: _playAll,
                                onToggleAll: () => _toggleAll(tasks),
                                selecting: selecting,
                                allSelected:
                                    tasks.isNotEmpty &&
                                    selected.length == tasks.length,
                              ),
                            ),
                          ],
                        ),
                      ),
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(gutter, 12, gutter, 12),
                        sliver: SliverToBoxAdapter(
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  l10n.mainEpisodes,
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                              ),
                              if (tasks.isNotEmpty)
                                CacheAction(
                                  icon: asList
                                      ? Symbols.grid_view_rounded
                                      : Symbols.view_list_rounded,
                                  label: asList
                                      ? l10n.switchToGrid
                                      : l10n.switchToList,
                                  onPressed: () =>
                                      setState(() => _preferList = !asList),
                                ),
                              CacheAction(
                                icon: Symbols.tune_rounded,
                                label: l10n.groupSettings,
                                showLabel: !compact,
                                tonal: true,
                                onPressed: () => showGroupEditor(
                                  context,
                                  ref,
                                  groupId: group.id,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (tasks.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: _EmptyFolder(name: name),
                        )
                      else
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            gutter,
                            0,
                            gutter,
                            24 + MediaQuery.paddingOf(context).bottom,
                          ),
                          sliver: asList
                              ? SliverList.separated(
                                  itemCount: tasks.length,
                                  itemBuilder: buildEpisode,
                                  separatorBuilder: (context, index) => Divider(
                                    height: 1,
                                    indent: 8,
                                    endIndent: 8,
                                    color: AppDesignTokens.dividerOf(context),
                                  ),
                                )
                              : SliverGrid.builder(
                                  gridDelegate:
                                      SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: columns,
                                        mainAxisSpacing: 20,
                                        crossAxisSpacing: 20,
                                        mainAxisExtent:
                                            width * 9 / 16 +
                                            cacheCardFooter(context),
                                      ),
                                  itemCount: tasks.length,
                                  itemBuilder: buildEpisode,
                                ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }

  void _toggle(String id) => setState(
    () => _selected.contains(id) ? _selected.remove(id) : _selected.add(id),
  );

  void _toggleAll(List<DownloadTask> tasks) => setState(() {
    final ids = tasks.map((task) => task.id).toSet();
    ids.every(_selected.contains)
        ? _selected.removeAll(ids)
        : _selected.addAll(ids);
  });

  /// 「播放全部」：从第一条已下完的开始播。
  ///
  /// 只挑已完成的 —— 没下完的没有本地文件，点了也播不了。
  Future<void> _playAll() async {
    final state = ref.read(downloadProvider).valueOrNull;
    if (state == null) return;
    final group = state.groups
        .where((item) => item.id == widget.groupId)
        .firstOrNull;
    if (group == null) return;
    final completed = sortTasks(
      state.tasks.where(
        (task) =>
            _inGroup(task, group) && task.status == DownloadStatus.completed,
      ),
      group.sort,
    );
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

  Future<void> _move(Set<String> ids) async {
    final moved = await moveCachedVideos(
      context,
      ref,
      ids,
      fromGroup: widget.groupId,
    );
    if (moved && mounted) setState(_selected.clear);
  }

  Future<void> _showTaskMenu(
    DownloadTask task,
    BuildContext anchor, [
    Offset? position,
  ]) async {
    final l10n = AppLocalizations.of(context)!;
    final controller = ref.read(downloadProvider.notifier);
    await showCacheCardMenu(anchor, [
      if (task.status == DownloadStatus.completed)
        (
          label: l10n.play,
          icon: Symbols.play_arrow_rounded,
          onTap: () => _open(task),
          danger: false,
        ),
      if (task.status == DownloadStatus.downloading ||
          task.status == DownloadStatus.queued)
        (
          label: l10n.pause,
          icon: Symbols.pause_rounded,
          onTap: () => controller.pauseTasks({task.id}),
          danger: false,
        ),
      if (task.status == DownloadStatus.paused)
        (
          label: l10n.resume,
          icon: Symbols.play_arrow_rounded,
          onTap: () => controller.resumeTasks({task.id}),
          danger: false,
        ),
      if (task.status == DownloadStatus.failed)
        (
          label: l10n.retry,
          icon: Symbols.refresh_rounded,
          onTap: () => controller.retry(task.id),
          danger: false,
        ),
      (
        label: l10n.select,
        icon: Symbols.check_circle_rounded,
        onTap: () => _toggle(task.id),
        danger: false,
      ),
      (
        label: l10n.cacheMoveToGroup,
        icon: Symbols.drive_file_move_rounded,
        onTap: () => _move({task.id}),
        danger: false,
      ),
      (
        label: l10n.deleteCache,
        icon: Symbols.delete_rounded,
        onTap: () => _deleteOne(task),
        danger: true,
      ),
    ], position: position);
  }

  Future<void> _deleteOne(DownloadTask task) async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.deleteCache),
        content: Text(l10n.deleteCacheConfirmation(task.title)),
        actions: [
          PressScale(
            child: TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(l10n.cancel),
            ),
          ),
          PressScale(
            child: FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(l10n.delete),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(downloadProvider.notifier).deleteTasks({task.id});
  }

  Future<void> _deleteSelected(Set<String> ids) async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.deleteSelectedCache),
        content: Text(l10n.deleteSelectedCacheConfirmation(ids.length)),
        actions: [
          PressScale(
            child: TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(l10n.cancel),
            ),
          ),
          PressScale(
            child: FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(l10n.delete),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(downloadProvider.notifier).deleteTasks(ids);
    if (mounted) setState(_selected.clear);
  }
}

class _FolderHeader extends StatelessWidget {
  final CoverImage? cover;
  const _FolderHeader({
    required this.cover,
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
    final completed = tasks
        .where((task) => task.status == DownloadStatus.completed)
        .length;
    final total = totalBytesOf(tasks);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (cover != null) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: SizedBox(
              width: 184,
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: DownloadArtwork(
                  cover: cover,
                  icon: Symbols.folder_rounded,
                ),
              ),
            ),
          ),
          const SizedBox(width: 20),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.sizeOf(context).width * .58,
                ),
                child: Tooltip(
                  message: name,
                  child: Text(
                    name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '${l10n.folderContents(tasks.length)} · ${l10n.folderSize(formatBytes(total))}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  // 「播放全部」是集合级的主操作，用实心按钮突出（同款处理）。
                  PressScale(
                    child: FilledButton.icon(
                      onPressed: completed == 0 ? null : onPlayAll,
                      icon: const Icon(Symbols.play_arrow_rounded, size: 20),
                      label: Text(l10n.playAll),
                    ),
                  ),
                  PressScale(
                    child: OutlinedButton.icon(
                      onPressed: tasks.isEmpty ? null : onToggleAll,
                      icon: Icon(
                        Symbols.check_circle_rounded,
                        fill: selecting && allSelected ? 1 : 0,
                        size: 18,
                      ),
                      label: Text(l10n.selectAll),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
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
          Icon(
            Symbols.folder_open_rounded,
            size: 48,
            color: theme.colorScheme.onSurfaceVariant.withValues(alpha: .6),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Text(
              name,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            AppLocalizations.of(context)!.emptyCacheHint,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

bool _inGroup(DownloadTask task, DownloadGroup group) =>
    group.id == 'default' || task.groupIds.contains(group.id);

/// 按分组自己的排序设置排一遍任务。
List<DownloadTask> sortTasks(
  Iterable<DownloadTask> source,
  DownloadGroupSort sort,
) {
  final tasks = source.toList();
  switch (sort) {
    case DownloadGroupSort.recentlyUpdated:
      tasks.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    case DownloadGroupSort.name:
      tasks.sort(
        (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      );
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
