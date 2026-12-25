import 'package:flutter/services.dart';
import 'download_layout.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/loading_indicators.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_responsive.dart';
import '../../core/app_shell.dart';
import '../../data/local/download_repository.dart';
import '../../data/local/local_media_repository.dart';
import '../../domain/models/download.dart';
import '../shared/app_error.dart';
import '../shared/app_page_transition.dart';
import '../shared/press_scale.dart';
import 'cache_cards.dart';
import 'comic_downloads_view.dart';
import '../video/play_window.dart';
import 'cache_folder_page.dart';
import 'cache_format.dart';
import 'download_group_page.dart';
import '../video/video_page.dart';
import '../../core/app_dialog.dart';
import '../shared/app_top_bar.dart';
import '../settings/settings_controller.dart';

class CachePage extends ConsumerStatefulWidget {
  const CachePage({super.key, this.initialTab = 0});

  /// 初始页签：0 = 已缓存视频，1 = 正在缓存。
  ///
  /// 独立播放窗口把用户送到缓存页时（点「下载」或「我的下载」）默认落在「正在缓存」：
  /// 用户刚加进队列的东西就在那一页，停在「已缓存视频」会让人以为没生效。
  final int initialTab;

  @override
  ConsumerState<CachePage> createState() => _CachePageState();
}

class _CachePageState extends ConsumerState<CachePage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  final _selected = <String>{};
  var _sort = DownloadGroupSort.defaultOrder;
  bool? _preferList;

  DownloadStatus? _filter;
  bool _comicMode = false;
  bool _opening = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 1),
    );
    _tabs.addListener(() {
      setState(() {
        if (_tabs.index != 0) _selected.clear();
        if (_tabs.index != 1) _filter = null;
      });
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final downloads = ref.watch(downloadProvider);
    final pushed = Navigator.canPop(context);
    final shell = permanentNavigationDrawer(context);
    void switchMode(bool next) => setState(() {
      _selected.clear();
      _filter = null;
      _comicMode = next;
    });
    return Scaffold(
      backgroundColor: AppDesignTokens.pageBackgroundOf(context),
      appBar: shell && !pushed
          ? null
          : AppTopBar(
              leading: pushed
                  ? null
                  : CacheAction(
                      icon: Symbols.menu_rounded,
                      label: l.navigationDrawer,
                      onPressed: openAppDrawer,
                    ),
              title: Text(l.download),
            ),
      body: AppContentSwitcher(
        direction: _comicMode ? 1 : -1,
        child: KeyedSubtree(
          key: ValueKey<bool>(_comicMode),
          child: _comicMode
              ? ComicDownloadsView(onModeChanged: switchMode)
              : downloads.when(
              loading: () =>
                  const Center(child: M3EContainedLoadingIndicator()),
              error: (error, _) => AppErrorView(
                error: error,
                onRetry: () => ref.invalidate(downloadProvider),
              ),
              data: (state) {
                final cached = state.tasks
                    .where((t) => t.status == DownloadStatus.completed)
                    .toList(growable: false);
                final loose = {
                  for (final task in cached)
                    if (task.groupIds.isEmpty) task.id,
                };
                final allActive = state.tasks
                    .where(isActiveTask)
                    .toList(growable: false);
                final failed = allActive
                    .where((task) => task.status == DownloadStatus.failed)
                    .length;
                // 只在首批数据到达时定位下载队列，用户切回已缓存后不随进度跳页。
                if (_opening) {
                  _opening = false;
                  if (_tabs.index == 0 &&
                      allActive.any(
                        (t) =>
                            t.status == DownloadStatus.downloading ||
                            t.status == DownloadStatus.queued,
                      )) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted &&
                          !_comicMode &&
                          _tabs.index == 0 &&
                          _selected.isEmpty)
                        _tabs.animateTo(1);
                    });
                  }
                }
                final active = allActive
                    .where((task) => _filter == null || task.status == _filter)
                    .toList(growable: false);
                final running = {
                  for (final t in active)
                    if (t.status == DownloadStatus.queued ||
                        t.status == DownloadStatus.downloading)
                      t.id,
                };
                final paused = {
                  for (final t in active)
                    if (t.status == DownloadStatus.paused) t.id,
                };
                final failedIds = {
                  for (final t in active)
                    if (t.status == DownloadStatus.failed) t.id,
                };
                final isEn = Localizations.localeOf(context).languageCode == 'en';
                final controller = ref.read(downloadProvider.notifier);
                final selected = _selected.intersection(loose);
                final canLabel =
                    MediaQuery.sizeOf(context).width >=
                    1100 * AppResponsive.textScaleOf(context);
                final list = _preferList ?? !cached.any(hasDownloadCover);
                final actions = <Widget>[
                  if (_tabs.index == 0) ...[
                    CacheAction(
                      icon: Symbols.create_new_folder_rounded,
                      label: l.groups,
                      tooltip: l.groupSettings,
                      showLabel: canLabel,
                      tonal: true,
                      onPressed: () => showGroupEditor(context, ref),
                    ),
                    if (cached.isNotEmpty)
                      CacheAction(
                        icon: list
                            ? Symbols.grid_view_rounded
                            : Symbols.view_list_rounded,
                        label: list ? l.switchToGrid : l.switchToList,
                        onPressed: () => setState(() => _preferList = !list),
                      ),
                    if (loose.isNotEmpty)
                      CacheAction(
                        icon: Symbols.select_all_rounded,
                        label: l.selectUngrouped,
                        onPressed: () =>
                            setState(() => _selected.addAll(loose)),
                      ),
                    if (cached.isNotEmpty)
                      CacheAction(
                        icon: Symbols.cleaning_services_rounded,
                        label: l.cacheCleanUp,
                        onPressed: _deleteAllCompleted,
                      ),
                  ] else if (_tabs.index == 1) ...[
                    if (running.isNotEmpty)
                      CacheAction(
                        icon: Symbols.pause_rounded,
                        label: l.pauseAll,
                        showLabel: canLabel,
                        onPressed: _busy
                            ? null
                            : () => _run(() => controller.pauseTasks(running)),
                      ),
                    if (paused.isNotEmpty)
                      CacheAction(
                        icon: Symbols.play_arrow_rounded,
                        label: l.startAll,
                        showLabel: canLabel,
                        tonal: true,
                        onPressed: _busy
                            ? null
                            : () => _run(() => controller.resumeTasks(paused)),
                      ),
                    if (failedIds.isNotEmpty)
                      CacheAction(
                        icon: Symbols.refresh_rounded,
                        label: isEn ? 'Retry failed' : '重试失败',
                        showLabel: canLabel,
                        onPressed: _busy
                            ? null
                            : () =>
                                _run(() => controller.resumeTasks(failedIds)),
                      ),
                    if (failedIds.isNotEmpty)
                      CacheAction(
                        icon: Symbols.delete_sweep_rounded,
                        label: isEn ? 'Clear failed' : '清理失败',
                        showLabel: canLabel,
                        onPressed: _busy
                            ? null
                            : () =>
                                _run(() => controller.deleteTasks(failedIds)),
                      ),
                  ] else
                    CacheAction(
                      icon: Symbols.create_new_folder_rounded,
                      label: l.cacheAddFolder,
                      showLabel: true,
                      tonal: true,
                      onPressed: () => _addLocalMediaDirectory(context, ref),
                    ),
                ];
                final contentBytes =
                    totalBytesOf(cached) +
                    allActive.fold<int>(0, (n, t) => n + t.downloadedBytes);
                final speed = active
                    .where((t) => t.status == DownloadStatus.downloading)
                    .fold<int>(0, (n, t) => n + t.speedBytesPerSecond);
                final subtitle = switch (_tabs.index) {
                  1 => [
                    groupSummaryLine(l, active),
                    if (speed > 0) formatSpeed(speed),
                  ].join('   ·   '),
                  2 => l.localMediaDirectory,
                  _ => groupSummaryLine(l, cached),
                };
                void clear() => setState(_selected.clear);
                void toggleAll() => setState(() {
                  if (loose.every(_selected.contains)) {
                    _selected.clear();
                  } else {
                    _selected.addAll(loose);
                  }
                });
                return CallbackShortcuts(
                  bindings: {
                    if (_tabs.index == 0 && loose.isNotEmpty)
                      const SingleActivator(
                        LogicalKeyboardKey.keyA,
                        control: true,
                      ): () =>
                          setState(() => _selected.addAll(loose)),
                    if (selected.isNotEmpty)
                      const SingleActivator(LogicalKeyboardKey.escape): clear,
                  },
                  child: Focus(
                    autofocus: true,
                    skipTraversal: true,
                    child: DownloadLayout(
                      comic: false,
                      onModeChanged: switchMode,
                      tabs: _tabs,
                      summary: subtitle,
                      usage: [
                        '${l.cacheVideoSection}  ${formatBytes(contentBytes)}',
                      ],
                      active: allActive.length,
                      failed: failed,
                      sort: _sort,
                      onSort: (v) => setState(() => _sort = v),
                      filter: _filter,
                      onFilter: (v) => setState(() => _filter = v),
                      actions: actions,
                      selection: selected.isEmpty
                          ? null
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                CacheAction(
                                  icon: Symbols.close_rounded,
                                  label: l.cancel,
                                  onPressed: clear,
                                ),
                                Text(
                                  l.selectedItems(selected.length),
                                  style: TextStyle(
                                    color: AppDesignTokens.accentOf(context),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                CacheAction(
                                  icon: Symbols.select_all_rounded,
                                  label: l.selectAll,
                                  onPressed: toggleAll,
                                ),
                                CacheAction(
                                  icon: Symbols.drive_file_move_rounded,
                                  label: l.cacheMoveToGroup,
                                  tonal: true,
                                  showLabel: canLabel,
                                  onPressed: () => _moveSelected(selected),
                                ),
                                CacheAction(
                                  icon: Symbols.delete_rounded,
                                  label: l.deleteSelectedCache,
                                  danger: true,
                                  onPressed: () => _deleteSelected(selected),
                                ),
                              ],
                            ),
                      children: [
                        _CachedTab(
                          groups: state.groups,
                          tasks: cached,
                          asList: list,
                          sort: _sort,
                          selected: selected,
                          onToggle: (id) => setState(() {
                            if (!_selected.add(id)) _selected.remove(id);
                          }),
                          onOpenGroup: _openGroup,
                          onOpenTask: _openTask,
                        ),
                        _ActiveTab(
                          tasks: active,
                          sort: _sort,
                          reset: _filter == null
                              ? null
                              : () => setState(() => _filter = null),
                        ),
                        const _LocalMediaTab(),
                      ],
                    ),
                  ),
                );
              },
            ),
        ),
      ),
    );
  }

  Future<void> _moveSelected(Set<String> ids) async {
    final moved = await moveCachedVideos(context, ref, ids);
    if (moved && mounted) setState(_selected.clear);
  }

  Future<void> _deleteSelected(Set<String> ids) async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.deleteSelectedCache),
        content: Text(l10n.deleteSelectedCacheConfirmation(ids.length)),
        actions: [
          PressScale(
            child: TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l10n.cancel),
            ),
          ),
          PressScale(
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError,
              ),
              onPressed: () => Navigator.pop(context, true),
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

  /// 先冻结已完成项，弹窗停留期间刚下载完的任务不在确认范围内。
  Future<void> _deleteAllCompleted() async {
    final tasks =
        ref.read(downloadProvider).valueOrNull?.tasks ?? const <DownloadTask>[];
    final ids = {
      for (final task in tasks)
        if (task.status == DownloadStatus.completed) task.id,
    };
    if (ids.isNotEmpty) await _deleteSelected(ids);
  }

  /// 「本地媒体」页签的「添加目录」：选一个目录写进设置并重新扫描。
  ///
  /// 与 `local_media_page.dart` 的 `_rescan` 同一套路径。
  /// 这样避免两处各写一份保存/监听逻辑。
  /// 选完 invalidate `localMediaProvider` 让列表立即刷新。
  Future<void> _addLocalMediaDirectory(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final selected = await FilePicker.platform.getDirectoryPath(
      dialogTitle: l10n.localMediaDirectory,
    );
    if (selected == null || selected.isEmpty || !context.mounted) return;
    final controller = ref.read(settingsProvider.notifier);
    await controller.saveChanges(
      (current) => current.copyWith(localMediaDirectory: selected),
    );
    if (!context.mounted) return;
    final repository = ref.read(localMediaRepositoryProvider);
    await repository.rescan(selected);
    await repository.watchDirectory(selected);
    if (context.mounted) ref.invalidate(localMediaProvider);
  }

  /// 打开文件夹：进到分组页看分集列表。
  ///
  /// 即使分组里只有一条也照样进这一层，不做"只有一条就直接播"的捷径：
  /// 卡片画的是文件夹（叠层 + 「N 个内容」角标），点下去却直接开始播放，
  /// 与它给人的预期不符；而且分组里随时可能再多一集，行为保持一致更好。
  void _openGroup(DownloadGroup group) {
    // 在 shell 分支导航内 push（而非 root）：保留顶部主导航栏（logo/分栏/搜索/头像），
    // 与主页/下载页同一条融合式导航，合集页只在其下追加返回+标题行。
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            CacheFolderPage(groupId: group.id, preferList: _preferList),
      ),
    );
  }

  Future<void> _openTask(DownloadTask task) async {
    await openCachedVideo(context, ref, task);
  }
}

class _CachedTab extends ConsumerWidget {
  const _CachedTab({
    required this.asList,
    required this.sort,
    required this.selected,
    required this.onToggle,
    required this.groups,
    required this.tasks,
    required this.onOpenGroup,
    required this.onOpenTask,
  });

  final bool asList;
  final List<DownloadGroup> groups;
  final List<DownloadTask> tasks;
  final DownloadGroupSort sort;
  final Set<String> selected;
  final ValueChanged<String> onToggle;
  final ValueChanged<DownloadGroup> onOpenGroup;
  final ValueChanged<DownloadTask> onOpenTask;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 空状态只占列表区域，顶部信息区由外层统一渲染 —— 否则任务一清空，
    // 下载文件夹路径、容量占用、汇总行会跟着整块消失（issue 反馈的第 2、3 条）。
    if (tasks.isEmpty) return const _EmptyCache();
    // 网格里的每一项要么是一个分组（系列）的文件夹，要么是一条没归组的影片。
    //
    // 注意这里**不**把 `default` 当成一个文件夹：在本应用的数据模型里
    // `default` 的语义是"全部任务"（见 `_inGroup`），拿它当文件夹会把每一条
    // 内容再算一遍，网格上就会出现"文件夹里装着另一张同样的卡"。
    // 所以：有归属的聚成文件夹，没归属的单铺一张卡 —— 与离线缓存的形态一致。
    final byGroup = <String, List<DownloadTask>>{};
    for (final task in tasks) {
      for (final id in task.groupIds) {
        (byGroup[id] ??= []).add(task);
      }
    }
    final entries = <_CacheEntry>[
      for (final group in groups)
        if (group.id != 'default' && byGroup.containsKey(group.id))
          _CacheEntry.folder(group: group, members: byGroup[group.id]!),
      for (final task in tasks)
        if (task.groupIds.isEmpty) _CacheEntry.video(task),
    ];
    if (sort != DownloadGroupSort.defaultOrder) {
      entries.sort((a, b) {
        final cmp = sort == DownloadGroupSort.name
            ? a.name.compareTo(b.name)
            : b.updated.compareTo(a.updated);
        return cmp != 0 ? cmp : a.name.compareTo(b.name);
      });
    }
    return AppContentSwitcher(
      direction: 0,
      child: KeyedSubtree(
        key: ValueKey<bool>(asList),
        child: CacheCoverGrid(
          asList: asList,
          itemCount: entries.length,
          itemBuilder: (context, index) {
        final l10n = AppLocalizations.of(context)!;
        final entry = entries[index];
        if (entry.group != null) {
          final group = entry.group!;
          final members = entry.members!;
          return CacheGridCard(
            key: ValueKey('group-${group.id}'),
            group: true,
            asRow: asList,
            selecting: selected.isNotEmpty,
            cover: folderCoverImage(members),
            title: group.name,
            statusLabel: l10n.completed,
            bytes: totalBytesOf(members),
            count: members.length,
            onTap: () => onOpenGroup(group),
            menu: [
              (
                label: l10n.groupSettings,
                icon: Symbols.tune_rounded,
                onTap: () => showGroupEditor(context, ref, groupId: group.id),
                danger: false,
              ),
              (
                label: AppLocalizations.of(context)!.cachePlayAll,
                icon: Symbols.play_arrow_rounded,
                onTap: () => openCachedPlaylist(
                  context,
                  ref,
                  sortTasks(members, group.sort),
                ),
                danger: false,
              ),
              (
                label: AppLocalizations.of(context)!.dlOnlineDetail,
                icon: Symbols.open_in_new_rounded,
                onTap: () => openVideo(context, ref, members.first.videoCode),
                danger: false,
              ),
              (
                label: AppLocalizations.of(context)!.delete,
                icon: Symbols.delete_rounded,
                onTap: () => _confirmDeleteTasks(
                  context,
                  ref,
                  members.map((t) => t.id).toSet(),
                  group.name,
                ),
                danger: true,
              ),
            ],
          );
        }
        final task = entry.task!;
        return CacheGridCard(
          key: ValueKey('task-${task.id}'),
          asRow: asList,
          detail: task.duration?.isNotEmpty == true ? task.duration : null,
          badge: task.quality.isEmpty ? null : task.quality,
          cover: localCoverImage(task),
          title: task.title,
          statusLabel: l10n.completed,
          bytes: task.totalBytes > 0 ? task.totalBytes : task.downloadedBytes,
          count: 1,
          onTap: () => onOpenTask(task),
          selecting: selected.isNotEmpty,
          selected: selected.contains(task.id),
          onSelect: () => onToggle(task.id),
          menu: [
            (
              label: l10n.cacheMoveToGroup,
              icon: Symbols.drive_file_move_rounded,
              onTap: () => moveCachedVideos(context, ref, {task.id}),
              danger: false,
            ),
            (
              label: AppLocalizations.of(context)!.cachePlayAll,
              icon: Symbols.play_arrow_rounded,
              onTap: () => openCachedPlaylist(context, ref, [task]),
              danger: false,
            ),
            (
              label: AppLocalizations.of(context)!.dlOnlineDetail,
              icon: Symbols.open_in_new_rounded,
              onTap: () => openVideo(context, ref, task.videoCode),
              danger: false,
            ),
            (
              label: AppLocalizations.of(context)!.delete,
              icon: Symbols.delete_rounded,
              onTap: () =>
                  _confirmDeleteTasks(context, ref, {task.id}, task.title),
              danger: true,
            ),
          ],
        );
      },
        ),
      ),
    );
  }
}

/// 删除缓存的统一确认流程：单条与整组共用，避免各写一份弹窗。
Future<void> _confirmDeleteTasks(
  BuildContext context,
  WidgetRef ref,
  Set<String> ids,
  String title,
) async {
  final l10n = AppLocalizations.of(context)!;
  final confirmed = await showAppDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l10n.deleteCache),
      content: Text(l10n.deleteCacheConfirmation(title)),
      actions: [
        PressScale(
          child: TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.cancel),
          ),
        ),
        PressScale(
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.delete),
          ),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  await ref.read(downloadProvider.notifier).deleteTasks(ids);
}

class _CacheEntry {
  _CacheEntry.folder({
    required DownloadGroup this.group,
    required List<DownloadTask> this.members,
  }) : task = null;

  _CacheEntry.video(DownloadTask this.task) : group = null, members = null;

  final DownloadGroup? group;
  final List<DownloadTask>? members;
  final DownloadTask? task;
  String get name => (group?.name ?? task!.title).toLowerCase();
  late final int updated =
      task?.updatedAt ??
      members!.fold<int>(0, (n, t) => n > t.updatedAt ? n : t.updatedAt);
}

class _ActiveTab extends ConsumerWidget {
  const _ActiveTab({required this.tasks, required this.sort, this.reset});
  final List<DownloadTask> tasks;
  final DownloadGroupSort sort;
  final VoidCallback? reset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context)!;
    if (tasks.isEmpty)
      return CacheEmptyState(
        icon: Symbols.download_done_rounded,
        title: l.cacheEmptyActive,
        hint: l.emptyCacheHint,
        reset: reset,
      );
    final sorted = [...tasks]
      ..sort(
        (a, b) => compareQueued(
          sort,
          a.status,
          b.status,
          a.title,
          b.title,
          a.createdAt,
          b.createdAt,
          a.updatedAt,
          b.updatedAt,
        ),
      );
    final controller = ref.read(downloadProvider.notifier);
    return DownloadQueue(
      itemCount: sorted.length,
      itemBuilder: (context, index) {
        final task = sorted[index];
        final downloading = task.status == DownloadStatus.downloading;
        final paused = task.status == DownloadStatus.paused;
        final failed = task.status == DownloadStatus.failed;
        final info = [
          if (downloading) formatSpeed(task.speedBytesPerSecond),
          if (task.totalBytes > 0)
            '${formatBytes(task.downloadedBytes)} / ${formatBytes(task.totalBytes)}'
          else
            formatBytes(task.downloadedBytes),
        ].join('   ·   ');
        final label = paused
            ? l.startCache
            : failed
            ? l.retry
            : l.pause;
        final icon = paused
            ? Symbols.play_arrow_rounded
            : failed
            ? Symbols.refresh_rounded
            : Symbols.pause_rounded;
        Future<void> act() => paused
            ? controller.resumeTasks({task.id})
            : failed
            ? controller.retry(task.id)
            : controller.pauseTasks({task.id});
        return DownloadQueueRow(
          key: ValueKey(task.id),
          title: task.title,
          tag: task.quality,
          status: task.status,
          progress: task.totalBytes > 0 || task.progress > 0
              ? task.progress
              : null,
          artwork: !hasDownloadCover(task)
              ? null
              : DownloadArtwork(
                  cover: localCoverImage(task),
                  icon: Symbols.movie_rounded,
                ),
          info: info,
          error: task.errorMessage,
          onTap: () => openVideo(context, ref, task.videoCode),
          action: DownloadAction(label: label, icon: icon, onPressed: act),
          menu: [
            (
              label: paused ? l.resume : label,
              icon: icon,
              onTap: act,
              danger: false,
            ),
            (
              label: l.dlOnlineDetail,
              icon: Symbols.open_in_new_rounded,
              onTap: () => openVideo(context, ref, task.videoCode),
              danger: false,
            ),
            (
              label: l.delete,
              icon: Symbols.delete_rounded,
              onTap: () =>
                  _confirmDeleteTasks(context, ref, {task.id}, task.title),
              danger: true,
            ),
          ],
        );
      },
    );
  }
}

class _EmptyCache extends StatelessWidget {
  const _EmptyCache();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return CacheEmptyState(
      icon: Symbols.video_library_rounded,
      title: l10n.noCache,
      hint: l10n.emptyCacheHint,
    );
  }
}

class _LocalMediaTab extends ConsumerWidget {
  const _LocalMediaTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final entries = ref.watch(localMediaProvider).valueOrNull ?? const [];
    if (entries.isEmpty) {
      return CacheEmptyState(
        icon: Symbols.video_library_rounded,
        title: l10n.localMediaEmpty,
        hint: l10n.localMediaHint,
      );
    }
    return CacheCoverGrid(
      asList: true,
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final l10n = AppLocalizations.of(context)!;
        final entry = entries[index];
        void open() => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                VideoPage(id: entry.id, localVideo: entry.toVideoDetail()),
          ),
        );
        return CacheGridCard(
          asRow: true,
          detail: l10n.cacheLocalSection,
          bytes: entry.fileSize,
          badge: formatDate(entry.modifiedAt.millisecondsSinceEpoch),
          fallbackIcon: Symbols.video_library_rounded,
          title: entry.title,
          statusLabel: AppLocalizations.of(context)!.cacheLocalSection,
          count: 1,
          onTap: open,
          menu: [
            (
              label: l10n.play,
              icon: Symbols.play_arrow_rounded,
              onTap: open,
              danger: false,
            ),
          ],
        );
      },
    );
  }
}
