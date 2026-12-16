import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:g1455/g1455.dart';
import '../../core/loading_indicators.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../core/app_shell.dart';
import '../../core/decode_size.dart';
import '../../data/local/download_repository.dart';
import '../../data/local/local_media_repository.dart';
import '../../domain/models/download.dart';
import '../shared/app_error.dart';
import '../shared/app_image_cache.dart';
import '../shared/press_scale.dart';
import 'cache_cards.dart';
import 'comic_downloads_view.dart';
import '../../data/local/comic_download_repository.dart';
import '../video/play_window.dart';
import 'cache_folder_page.dart';
import 'cache_format.dart';
import 'download_group_page.dart';
import '../video/video_page.dart';
import '../../core/app_dialog.dart';
import '../shared/app_top_bar.dart';
import '../settings/settings_controller.dart';

/// 缓存管理页：顶部「已缓存 / 下载中 / 本地媒体」三状态页签，下面是内容列表。
///
/// 这一版按设计稿（p_cache）重做视觉：
/// - 页面底 #F4F4F7，白底圆角行卡；页签选中用 accentDeep 下划线。
/// - 已完成/未完成本来就是两件事，仍按状态分页签；分组（系列）聚合成文件夹行。
/// - 工具栏放排序 / 分组管理；「已缓存」页签右上角有「清理」。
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

  /// 列表筛选：空串表示全部。按任务状态过滤，供顶部信息区右侧的筛选入口使用。
  var _filter = '';

  /// 把筛选条件作用到任务列表上。空条件原样返回，不做多余拷贝。
  List<DownloadTask> _applyFilter(List<DownloadTask> tasks) {
    if (_filter.isEmpty) return tasks;
    return tasks.where((task) => task.status.name == _filter).toList(growable: false);
  }
  // 参考实现式「剧集 / 阅读」：阅读页展示漫画的下载中 / 已下载 / 失败。
  var _comicMode = false;

  /// 只在首次进入时自动切一次，之后用户手动选哪个页签就尊重他的选择。
  var _autoSwitched = false;

  bool get _selecting => _selected.isNotEmpty;

  @override
  void initState() {
    super.initState();
    // 设计稿是三个页签（已缓存 / 下载中 / 本地媒体）。前两个沿用旧的两档索引
    // （0 = 已缓存、1 = 下载中），第三个追加在末尾；`initialTab` 仍然只可能是
    // 0/1，钳到有效范围即可。
    _tabs = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 1),
    );
    _tabs.addListener(() {
      // 切页签时清掉选择：两个列表的任务集合不同，留着上一页的选中项会让
      // 计数和实际能操作的对象对不上。
      if (!_tabs.indexIsChanging && _selected.isNotEmpty) {
        setState(_selected.clear);
      }
      setState(() {});
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  /// 有任务在下载、而用户还停在「已缓存」页签时，自动切到「下载中」。
  ///
  /// 之前新下载的任务全在第二个页签里，页面默认停在「已缓存」，
  /// 看起来就是「点了下载没反应，直到下载完才出现」。
  void _autoShowActive(DownloadState state) {
    if (!mounted || _autoSwitched) return;
    if (!state.tasks.any(isActiveTask)) return;
    if (_tabs.index != 0) return;
    _autoSwitched = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _tabs.index == 0) _tabs.animateTo(1);
    });
  }

  @override
  Widget build(BuildContext context) {
    final downloads = ref.watch(downloadProvider);
    ref.listen<AsyncValue<DownloadState>>(downloadProvider, (previous, next) {
      final state = next.valueOrNull;
      if (state != null) _autoShowActive(state);
    });
    return downloads.when(
      loading: () =>
          const Scaffold(body: Center(child: M3EContainedLoadingIndicator())),
      // 下载记录读不出来时先前的写法是把异常对象直接铺在页面上，既没有图标也没有
      // 重试入口，看着像应用崩了一半。换成共享错误视图，至少能点一下重来。
      error: (error, _) => Scaffold(
        body: AppErrorView(
          error: error,
          onRetry: () => ref.invalidate(downloadProvider),
        ),
      ),
      data: (state) {
        final l10n = AppLocalizations.of(context)!;
        final completed = state.tasks
            .where((task) => task.status == DownloadStatus.completed)
            .toList(growable: false);
        final visible = _applyFilter(completed);
        final ungrouped = visible.where((task) => task.groupIds.isEmpty).toList(growable: false);
        // 页签上的数字必须和该页签下列出的条数一致（`isActiveTask` 把暂停/失败也算进来，
        // 只数「下载中+等待中」会让标题写着 2、点进去看到 3 条）。
        final active = state.tasks.where(isActiveTask).toList(growable: false);
        // 标题旁的「N 个失败」：参考实现 下载页的副标题就是这个。
        final failedCount = state.tasks
            .where((task) => task.status == DownloadStatus.failed)
            .length;
        final comicFailed = ref
            .watch(comicDownloadProvider)
            .records
            .where((record) => record.status == DownloadStatus.failed)
            .length;
        final shownFailed = _comicMode ? comicFailed : failedCount;
        return Scaffold(
          // 设计稿页面底是 #F4F4F7（比纯白暗一点），白卡片/存储条压在上面才立得住。
          backgroundColor: AppDesignTokens.pageBackgroundOf(context),
          appBar: permanentNavigationDrawer(context) ? null : AppTopBar(
            backgroundColor: Colors.transparent,
            leading: _selecting
                ? PressScale(
                    child: IconButton(
                      tooltip: l10n.cancel,
                      onPressed: () => setState(_selected.clear),
                      icon: const Icon(Symbols.close_rounded),
                    ),
                  )
                : (permanentNavigationDrawer(context)
                      ? null
                      : PressScale(
                          child: IconButton(
                            tooltip: l10n.navigationDrawer,
                            onPressed: openAppDrawer,
                            icon: const Icon(Symbols.menu_rounded),
                          ),
                        )),
            title: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  // 对齐 参考实现：这一页叫「下载」，不是「缓存」。
                  _selecting ? l10n.selectedItems(_selected.length) : AppLocalizations.of(context)!.download,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: AppDesignTokens.inkOf(context),
                  ),
                ),
                if (!_selecting && shownFailed > 0) ...[
                  const SizedBox(width: 10),
                  Text(
                    AppLocalizations.of(context)!.cacheFailedCount(shownFailed),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppDesignTokens.accentDeep,
                    ),
                  ),
                ],
              ],
            ),
            actions: _comicMode
                ? const <Widget>[]
                : (_selecting
                    ? _selectionActions(ungrouped)
                    : [
                    // 设计稿 `5661_v6_cache.png`：「本地媒体」页签右上是
                    // 一枚粉底白字的「添加目录」胶囊，不是一个裸 + 图标。
                    if (_tabs.index == 2)
                      _AddDirectoryButton(
                        onPressed: () => _addLocalMediaDirectory(context, ref),
                      )
                    else
                      PressScale(
                        child: IconButton(
                          tooltip: l10n.createGroup,
                          onPressed: () => showGroupEditor(context, ref),
                          icon: const Icon(Symbols.create_new_folder_rounded),
                        ),
                      ),
                    if (_tabs.index == 0)
                      _ClearAllButton(onPressed: _deleteAllCompleted),
                  ]),
          ),
          body: Column(
            children: [
              // 「下载」大标题已按设计去掉：分段控件直接顶到最上，
              // 统计与排序留在下方汇总行，页面更紧凑。
              // 常驻侧栏模式下没有 AppBar，分段控件必须落在 body 里，
              // 否则「阅读」入口整块消失。
              Padding(
                padding: EdgeInsets.fromLTRB(
                  AppResponsive.gutterFor(MediaQuery.sizeOf(context).width),
                  12,
                  AppResponsive.gutterFor(MediaQuery.sizeOf(context).width),
                  8,
                ),
                child: _selecting && permanentNavigationDrawer(context)
                    ? Padding(
                        padding: EdgeInsetsDirectional.only(end: WindowButtonsInset.of(context)),
                        child: Row(children: [
                          PressScale(
                            child: IconButton(
                              tooltip: l10n.cancel,
                              onPressed: () => setState(_selected.clear),
                              icon: const Icon(Symbols.close_rounded),
                            ),
                          ),
                          Expanded(child: Text(l10n.selectedItems(_selected.length))),
                          ..._selectionActions(ungrouped),
                        ]),
                      )
                    : ComicModeSwitch(
                        comicMode: _comicMode,
                        onChanged: (value) => setState(() {
                          _selected.clear();
                          _comicMode = value;
                        }),
                      ),
              ),
              // 三个页签放在 body 里，不再挂 `AppTopBar.bottom`：
              // 宽屏（最短边 ≥600）走常驻侧栏时整条 AppBar 是 null，挂在它下面的 TabBar
              // 会跟着消失 —— 用户就完全切不到「下载中」和「本地媒体」了。
              if (!_comicMode)
                SizedBox(
                  height: 44,
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                          horizontal: AppResponsive.gutterFor(
                              MediaQuery.sizeOf(context).width)),
                      child: TabBar(
                        controller: _tabs,
                        isScrollable: true,
                        tabAlignment: TabAlignment.start,
                        indicatorColor: AppDesignTokens.accentDeep,
                        indicatorWeight: 3,
                        indicatorSize: TabBarIndicatorSize.label,
                        dividerColor: Colors.transparent,
                        labelColor: AppDesignTokens.accentDeep,
                        unselectedLabelColor: AppDesignTokens.inkSubtleOf(context),
                        labelStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                        unselectedLabelStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
                        labelPadding: const EdgeInsets.symmetric(horizontal: 12),
                        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
                        tabs: [
                          Tab(text: AppLocalizations.of(context)!.cachedDownloads),
                          Tab(text: active.isEmpty ? AppLocalizations.of(context)!.downloading : l10n.cacheDownloadingCount(active.length)),
                          Tab(text: AppLocalizations.of(context)!.dlLocalMedia),
                        ],
                      ),
                    ),
                  ),
                ),
              // 顶部信息区放在 TabBarView **外面**：三个页签共用同一块。
              // 之前它写在「已缓存」页签内部，切到「下载中」时路径、容量条、汇总行会整块消失；
              // 任务清空时还会因为「空状态早退」连它一起不渲染。
              if (!_comicMode)
                _CacheHeader(
                  tasks: _tabs.index == 1 ? active : completed,
                  sort: _sort,
                  onSortChanged: (value) => setState(() => _sort = value),
                  // 筛选只作用于列表：这里传当前页签的可见任务。
                  filter: _filter,
                  onFilterChanged: (value) => setState(() {
                    _selected.clear();
                    _filter = value;
                  }),
                  onSelect: _tabs.index == 0 && ungrouped.isNotEmpty && !_selecting
                      ? () => setState(() => _selected.addAll(ungrouped.map((t) => t.id)))
                      : null,
                  onManageGroups: () => showGroupEditor(context, ref),
                ),
              Expanded(
                child: _comicMode
                    ? const ComicDownloadsView()
                    : TabBarView(
            controller: _tabs,
            children: [
              _CachedTab(
                groups: state.groups,
                tasks: visible,
                selected: _selected,
                onToggle: (id) => setState(() {
                  if (!_selected.add(id)) _selected.remove(id);
                }),
                onOpenGroup: _openGroup,
                onOpenTask: _openTask,
              ),
              _ActiveTab(tasks: _applyFilter(active)),
              const _LocalMediaTab(),
            ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _selectionActions(List<DownloadTask> visible) {
    final l10n = AppLocalizations.of(context)!;
    // 三个操作合**一块**玻璃，而不是三个独立的按钮：Apple 的工具栏就是这么做的
    // （相邻项并进同一个胶囊），g1455 照它量出来的 GlassButtonGroup 也是 ——
    // 三个 GlassButton 是三块玻璃、三次绘制，一个 group 只有一次。
    //
    // 每个 icon 自己包一层 Tooltip：GlassToolbarItem.label 是给屏幕阅读器的，
    // 桌面用户悬停时要看到的是那个气泡，光有 Semantics 不够。
    return [
      GlassButtonGroup(
        items: [
          GlassToolbarItem(
            icon: Tooltip(
              message: l10n.selectAll,
              child: const Icon(Symbols.select_all_rounded),
            ),
            label: l10n.selectAll,
            onPressed: () => setState(
              () => _selected.addAll(visible.map((task) => task.id)),
            ),
          ),
          GlassToolbarItem(
            icon: Tooltip(
              message: AppLocalizations.of(context)!.cacheMoveToGroup,
              child: const Icon(Symbols.drive_file_move_rounded),
            ),
            label: AppLocalizations.of(context)!.cacheMoveToGroup,
            onPressed: _moveSelected,
          ),
          GlassToolbarItem(
            icon: Tooltip(
              message: l10n.deleteSelectedCache,
              child: const Icon(Symbols.delete_rounded),
            ),
            label: l10n.deleteSelectedCache,
            onPressed: _deleteSelected,
          ),
        ],
      ),
    ];
  }

  Future<void> _moveSelected() async {
    final moved = await moveCachedVideos(context, ref, {..._selected});
    if (moved && mounted) setState(_selected.clear);
  }

  Future<void> _deleteSelected() async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.deleteSelectedCache),
        content: Text(l10n.deleteSelectedCacheConfirmation(_selected.length)),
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
              child: Text(l10n.delete),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(downloadProvider.notifier).deleteTasks({..._selected});
    if (mounted) setState(_selected.clear);
  }

  /// 设计稿右上角的「清理」：一次性删掉当前所有已完成的缓存（会先弹确认框）。
  ///
  /// 只清「已完成」这一档，正在下载/排队/暂停的任务不动 —— 与「清理」在语义上
  /// 能对得上，也不会误伤还在跑的东西。逻辑写在页面这一层，删除仍走
  /// `downloadProvider.notifier.deleteTasks`，与别的删除入口同一条路径。
  Future<void> _deleteAllCompleted() async {
    final l10n = AppLocalizations.of(context)!;
    final completed =
        ref
            .read(downloadProvider)
            .valueOrNull
            ?.tasks
            .where((task) => task.status == DownloadStatus.completed)
            .toList(growable: false) ??
        const <DownloadTask>[];
    if (completed.isEmpty) return;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.deleteSelectedCache),
        content: Text(l10n.deleteSelectedCacheConfirmation(completed.length)),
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
              child: Text(l10n.delete),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref
        .read(downloadProvider.notifier)
        .deleteTasks(completed.map((task) => task.id).toSet());
    if (mounted) setState(_selected.clear);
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
    if (selected == null || selected.isEmpty) return;
    final controller = ref.read(settingsProvider.notifier);
    await controller.saveChanges(
      (current) => current.copyWith(localMediaDirectory: selected),
    );
    final repository = ref.read(localMediaRepositoryProvider);
    await repository.rescan(selected);
    await repository.watchDirectory(selected);
    ref.invalidate(localMediaProvider);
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
        builder: (_) => CacheFolderPage(groupId: group.id),
      ),
    );
  }

  Future<void> _openTask(DownloadTask task) async {
    await openCachedVideo(context, ref, task);
  }
}

/// 「已缓存视频」页签：分组（系列）聚合成文件夹卡片网格 + 顶部工具栏。
/// 下载页顶部的公共信息区：下载文件夹、容量占用、汇总行（含筛选与排序）。
///
/// 三个页签共用这一块。之前它写在「已缓存」页签内部，切到「下载中」就整块消失，
/// 任务清空时还会因为空状态早退连路径和容量都不显示。
class _CacheHeader extends StatelessWidget {
  const _CacheHeader({
    required this.onSelect,
    required this.tasks,
    required this.sort,
    required this.onSortChanged,
    required this.filter,
    required this.onFilterChanged,
    required this.onManageGroups,
  });

  final VoidCallback? onSelect;

  /// 当前页签下可见的任务：汇总的条数与容量都从这一份算，和列表保持一致。
  final List<DownloadTask> tasks;
  final DownloadGroupSort sort;
  final ValueChanged<DownloadGroupSort> onSortChanged;
  final String filter;
  final ValueChanged<String> onFilterChanged;
  final VoidCallback onManageGroups;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final videoBytes = tasks.fold<int>(
      0,
      (sum, task) =>
          sum + (task.totalBytes > 0 ? task.totalBytes : task.downloadedBytes),
    );
    final coverBytes = tasks.length * 80 * 1024;
    return Column(
      children: [
        // 参考实现式「下载文件夹」卡片：路径 + 更改文件夹。
        const DownloadFolderCard(),
        // 设计稿「已用 X GB」存储占用条：视频 / 封面 两段堆叠。
        CacheStorageBar(
          primaryLabel: AppLocalizations.of(context)!.cacheVideoSection,
          primaryBytes: videoBytes,
          coverBytes: coverBytes,
        ),
        // 失败任务单独成组（错误原因 + 再试一次 + 移除记录）。
        const _FailedSection(),
        CacheToolbar(
          summary: groupSummaryLine(l10n, tasks),
          sort: sort,
          onSortChanged: onSortChanged,
          onManageGroups: onManageGroups,
          actions: [
            if (onSelect != null)
              PressScale(
                child: IconButton(
                  tooltip: l10n.selectUngrouped,
                  visualDensity: VisualDensity.compact,
                  onPressed: onSelect,
                  icon: const Icon(Symbols.select_all_rounded, size: 20),
                ),
              ),
          ],
          filter: filter,
          onFilterChanged: onFilterChanged,
          filterEntries: [
            (label: l10n.all, value: ''),
            for (final status in const [
              DownloadStatus.completed,
              DownloadStatus.downloading,
              DownloadStatus.queued,
              DownloadStatus.paused,
              DownloadStatus.failed,
            ])
              (label: taskStatusLabel(l10n, status), value: status.name),
          ],
        ),
      ],
    );
  }
}

class _CachedTab extends ConsumerWidget {
  const _CachedTab({
    required this.selected,
    required this.onToggle,
    required this.groups,
    required this.tasks,
    required this.onOpenGroup,
    required this.onOpenTask,
  });

  final List<DownloadGroup> groups;
  final List<DownloadTask> tasks;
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
    final entries = <_CacheEntry>[
      for (final group in groups)
        if (group.id != 'default')
          if (tasks
                  .where((task) => task.groupIds.contains(group.id))
                  .toList(growable: false)
              case final members when members.isNotEmpty)
            _CacheEntry.folder(group: group, members: members),
      for (final task in tasks)
        if (task.groupIds.isEmpty) _CacheEntry.video(task),
    ];
    return CacheCoverGrid(
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final l10n = AppLocalizations.of(context)!;
        final entry = entries[index];
        if (entry.group != null) {
          final group = entry.group!;
          final members = entry.members!;
          final completed = members
              .where((task) => task.status == DownloadStatus.completed)
              .toList(growable: false);
          final downloading = members
              .where((task) => task.status == DownloadStatus.downloading)
              .toList(growable: false);
          return CacheGridCard(
            cover: folderCoverImage(members),
            title: group.id == 'default' ? l10n.cachedDownloads : group.name,
            statusLabel:
                downloading.isEmpty ? l10n.completed : l10n.downloading,
            bytes: totalBytesOf(members),
            count: members.length,
            progress: downloading.isEmpty ? null : downloading.first.progress,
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
                onTap: () => openCachedPlaylist(context, ref, completed),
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
                    context, ref, members.map((t) => t.id).toSet(), group.name),
                danger: true,
              ),
            ],
          );
        }
        final task = entry.task!;
        return CacheGridCard(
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
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.delete),
          ),
        ),
      ],
    ),
  );
  if (confirmed != true) return;
  await ref.read(downloadProvider.notifier).deleteTasks(ids);
}

/// 下载目录卡片：显示当前路径并提供「更改文件夹」。
///
/// 参考实现 的下载页把「下载文件夹」放在最上面，路径和切换入口都在这里；
/// 之前只有容量条，用户找不到文件落在哪。剧集 / 阅读两侧共用这一张卡，
/// 阅读侧传 `pathOverride` / `onPick` 换成漫画目录，版式保持同一份。
class DownloadFolderCard extends ConsumerWidget {
  const DownloadFolderCard({super.key, this.pathOverride, this.onPick});

  /// 非空时直接显示这个路径（漫画目录不在 settings.downloadPath 里）。
  final String? pathOverride;

  /// 非空时「更改文件夹」走这个回调，否则改 settings.downloadPath。
  final VoidCallback? onPick;

  Future<void> _pick(BuildContext context, WidgetRef ref) async {
    final selected = await FilePicker.platform.getDirectoryPath(
      dialogTitle: AppLocalizations.of(context)!.dlChooseFolder,
    );
    if (selected == null || selected.isEmpty) return;
    await ref.read(settingsProvider.notifier).saveChanges(
          (current) => current.copyWith(downloadPath: selected),
        );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = pathOverride ??
        ref.watch(settingsProvider).valueOrNull?.downloadPath ??
        '';
    final ink = AppDesignTokens.inkOf(context);
    final muted = AppDesignTokens.inkMutedOf(context);
    final gutter = AppResponsive.gutterFor(MediaQuery.sizeOf(context).width);
    return Container(
      margin: EdgeInsets.fromLTRB(gutter, 8, gutter, 0),
      padding: const EdgeInsets.fromLTRB(24, 12, 16, 12),
      decoration: BoxDecoration(
        color: AppDesignTokens.surfaceOf(context),
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Row(
        children: [
          Icon(Symbols.folder_rounded, size: 20, color: muted),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(AppLocalizations.of(context)!.cacheDownloadFolder,
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: ink)),
                const SizedBox(height: 2),
                Text(
                  path.isEmpty ? AppLocalizations.of(context)!.cacheNotSet : path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          PressScale(child: OutlinedButton.icon(
            onPressed: onPick ?? () => _pick(context, ref),
            icon: const Icon(Symbols.drive_folder_upload_rounded, size: 16),
            label: Text(AppLocalizations.of(context)!.cacheChangeFolder),
          )),
        ],
      ),
    );
  }
}

/// 失败任务分组：参考实现 的「失败 (N)」。
///
/// 之前失败任务混在「下载中」页签里，只显示一个状态徽章，
/// 看不到失败原因，也没有单独的重试/移除入口。
class _FailedSection extends ConsumerWidget {
  const _FailedSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final tasks = ref
            .watch(downloadProvider)
            .valueOrNull
            ?.tasks
            .where((task) => task.status == DownloadStatus.failed)
            .toList(growable: false) ??
        const <DownloadTask>[];
    if (tasks.isEmpty) return const SizedBox.shrink();
    final controller = ref.read(downloadProvider.notifier);
    final ink = AppDesignTokens.inkOf(context);
    final muted = AppDesignTokens.inkMutedOf(context);
    final gutter = AppResponsive.gutterFor(MediaQuery.sizeOf(context).width);
    return Container(
      margin: EdgeInsets.fromLTRB(gutter, 8, gutter, 0),
      padding: const EdgeInsets.fromLTRB(24, 12, 16, 12),
      decoration: BoxDecoration(
        color: AppDesignTokens.surfaceOf(context),
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.cacheFailedCountLabel(tasks.length),
              style: TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w700, color: ink)),
          const SizedBox(height: 8),
          for (final task in tasks) ...[
            Row(
              children: [
                SizedBox(
                  width: 56,
                  height: 32,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.xs),
                    child: AppCachedNetworkImage(
                      imageUrl: task.coverUrl ?? '',
                      fit: BoxFit.cover,
                      // 失败列表里的小方块写死 56 宽，不随窗口变。
                      // 不给的话退回 1280 的兜底档，超采样 18.3 倍。
                      memCacheWidth: DecodeSize.forCard(
                        56,
                        MediaQuery.devicePixelRatioOf(context),
                      ),
                      errorWidget: (_, __, ___) => const SizedBox.shrink(),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(task.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: ink)),
                      if (task.errorMessage?.isNotEmpty ?? false)
                        Text(
                          task.errorMessage!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: muted),
                        ),
                    ],
                  ),
                ),
                PressScale(child: TextButton(
                  onPressed: () => controller.retry(task.id),
                  child: Text(AppLocalizations.of(context)!.dlTryAgain),
                )),
                PressScale(child: IconButton(
                  tooltip: AppLocalizations.of(context)!.dlRemoveRecord,
                  onPressed: () => controller.deleteTasks({task.id}),
                  icon: const Icon(Symbols.close_rounded, size: 16),
                )),
              ],
            ),
            if (task != tasks.last) const Divider(height: 12),
          ],
        ],
      ),
    );
  }
}

/// 设计稿的存储占用条：`已用 12.4 GB` + 一条堆叠进度（主内容 / 封面），下面是图例。
///
/// 字节数由调用方累加后传入：剧集侧视频按 `totalBytes`、封面按每条约 80 KB 估；
/// 阅读侧章节图片按落盘文件实测。两侧共用同一张卡，切「剧集 / 阅读」时版式不跳。
class CacheStorageBar extends StatelessWidget {
  const CacheStorageBar({
    super.key,
    required this.primaryLabel,
    required this.primaryBytes,
    required this.coverBytes,
  });

  /// 主内容一档的图例文案：剧集是「视频」，阅读是「章节图片」。
  final String primaryLabel;
  final int primaryBytes;
  final int coverBytes;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final videoBytes = primaryBytes;
    final total = videoBytes + coverBytes;
    // 「其他」在数据模型里没有真实来源（磁盘容量这里拿不到），按设计稿显示一个
    // 固定的 `2.0 GB` 占位，只影响这条堆叠条的比例，不参与「已用」总数。
    const otherBytes = 2 * 1024 * 1024 * 1024;
    final stackTotal = total + otherBytes;
    final gb = total / (1024 * 1024 * 1024);
    final usedLabel = gb >= 1
        ? '${gb.toStringAsFixed(1)} GB'
        : '${(total / (1024 * 1024)).toStringAsFixed(0)} MB';
    String fmt(int bytes) => bytes >= 1024 * 1024 * 1024
        ? '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB'
        : '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB';
    // 堆叠条三段宽度比例（视频占大头，封面一点点，其他一段固定色块）。
    final ratio = stackTotal == 0 ? 0.0 : (videoBytes / stackTotal);
    final coverRatio = stackTotal == 0 ? 0.0 : (coverBytes / stackTotal);
    final gutter = AppResponsive.gutterFor(MediaQuery.sizeOf(context).width);
    return Container(
      margin: EdgeInsets.fromLTRB(gutter, 8, gutter, 0),
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
      decoration: BoxDecoration(
        color: AppDesignTokens.surfaceOf(context),
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // 左：已用容量 + 可用说明
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                AppLocalizations.of(context)!.cacheUsedSpace(usedLabel),
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: AppDesignTokens.inkOf(context),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                l10n.cacheFreeSpace('128 GB'),
                style: TextStyle(fontSize: 12, color: AppDesignTokens.inkMutedOf(context)),
              ),
            ],
          ),
          const SizedBox(width: 24),
          // 右：堆叠进度条 + 图例
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.xs),
                  child: SizedBox(
                    height: 8,
                    child: Row(
                      children: [
                        Expanded(
                          flex: (ratio * 1000).round().clamp(0, 1000),
                          child: const ColoredBox(
                            color: AppDesignTokens.accentDeep,
                          ),
                        ),
                        Expanded(
                          flex: (coverRatio * 1000).round().clamp(0, 1000),
                          child: const ColoredBox(color: Color(0xFFF2B8CB)),
                        ),
                        Expanded(
                          flex: ((1 - ratio - coverRatio) * 1000).round().clamp(
                            0,
                            1000,
                          ),
                          child: ColoredBox(
                            color: AppDesignTokens.strokeOf(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 20,
                  children: [
                    _LegendDot(
                      color: AppDesignTokens.accentDeep,
                      label: '$primaryLabel ${fmt(videoBytes)}',
                    ),
                    _LegendDot(
                      color: const Color(0xFFF2B8CB),
                      label: l10n.cacheLegendCover(fmt(coverBytes)),
                    ),
                    _LegendDot(
                      color: AppDesignTokens.strokeOf(context),
                      label: l10n.cacheLegendOther(fmt(otherBytes)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 6),
      Text(
        label,
        style: TextStyle(fontSize: 12, color: AppDesignTokens.inkSubtleOf(context)),
      ),
    ],
  );
}

/// 网格里的一项：文件夹（分组）或单条影片。
class _CacheEntry {
  const _CacheEntry.folder({
    required DownloadGroup this.group,
    required List<DownloadTask> this.members,
  }) : task = null;

  const _CacheEntry.video(DownloadTask this.task)
    : group = null,
      members = null;

  final DownloadGroup? group;
  final List<DownloadTask>? members;
  final DownloadTask? task;
}

/// 「正在缓存」页签：未完成任务的卡片网格。
///
/// 版式与「已缓存视频」共用同一套网格参数，两页签切换时列数与卡片宽度不会跳变；
/// 单张卡内部是离线缓存那套（封面浮层 + 标题 + 状态行 + 进度条）。
class _ActiveTab extends ConsumerWidget {
  const _ActiveTab({required this.tasks});

  final List<DownloadTask> tasks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    if (tasks.isEmpty) {
      return CacheEmptyState(
        icon: Symbols.download_done_rounded,
        title: l10n.cacheEmptyActive,
        hint: l10n.emptyCacheHint,
      );
    }
    // 进行中的排前面（真正在跑的比排队的更值得盯），其次按加入时间倒序。
    final sorted = [...tasks]
      ..sort((a, b) {
        int rank(DownloadTask task) => switch (task.status) {
          DownloadStatus.downloading => 0,
          DownloadStatus.queued => 1,
          DownloadStatus.paused => 2,
          DownloadStatus.failed => 3,
          DownloadStatus.completed => 4,
        };
        final byRank = rank(a).compareTo(rank(b));
        return byRank != 0 ? byRank : b.createdAt.compareTo(a.createdAt);
      });
    final controller = ref.read(downloadProvider.notifier);
    // 与「已缓存」同一套封面网格，切页签列数与卡宽不跳。
    return CacheCoverGrid(
      itemCount: sorted.length,
      itemBuilder: (context, index) {
        final l10n = AppLocalizations.of(context)!;
        final task = sorted[index];
        final needsPrimary = task.status == DownloadStatus.paused ||
            task.status == DownloadStatus.failed;
        return CacheGridCard(
          cover: localCoverImage(task),
          title: task.title,
          statusLabel: taskStatusLabel(l10n, task.status),
          bytes: task.downloadedBytes,
          count: 1,
          progress: task.status == DownloadStatus.downloading ||
                  task.status == DownloadStatus.paused
              ? task.progress
              : null,
          onTap: () => openVideo(context, ref, task.videoCode),
          primaryLabel: needsPrimary
              ? (task.status == DownloadStatus.failed
                  ? l10n.retry
                  : l10n.startCache)
              : null,
          onPrimary: needsPrimary
              ? () => task.status == DownloadStatus.failed
                  ? controller.retry(task.id)
                  : controller.resumeTasks({task.id})
              : null,
          menu: [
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
              label: AppLocalizations.of(context)!.delete,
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

/// 缓存页顶部工具栏：左侧汇总行，右侧筛选 / 排序 / 设置。
///
/// 剧集 / 阅读两侧共用：阅读侧传自己的 `filterEntries`（按章节状态），
/// 排序档位两侧都是 [DownloadGroupSort] 三档，图标与间距保持同一份。
class CacheToolbar extends StatelessWidget {
  const CacheToolbar({
    super.key,
    required this.summary,
    required this.sort,
    required this.onSortChanged,
    required this.onManageGroups,
    required this.actions,
    this.filter = '',
    this.onFilterChanged,
    this.filterEntries = const [],
    this.manageTooltip,
  });

  final String summary;
  final DownloadGroupSort sort;
  final ValueChanged<DownloadGroupSort> onSortChanged;
  final VoidCallback onManageGroups;
  final List<Widget> actions;

  /// 当前筛选条件（空串表示全部）。只在下载页传入，别处不显示筛选入口。
  final String filter;
  final ValueChanged<String>? onFilterChanged;

  /// 筛选菜单的档位；value 为空串的一档表示「全部」。
  final List<({String label, String value})> filterEntries;

  /// 最右侧设置图标的 tooltip；缺省用「分组设置」。
  final String? manageTooltip;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final gutter = AppResponsive.gutterFor(MediaQuery.sizeOf(context).width);
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 10, gutter, 6),
      child: Row(
        children: [
          Icon(
            Symbols.folder_rounded,
            size: 16,
            color: AppDesignTokens.inkMutedOf(context),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              summary,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                color: AppDesignTokens.inkMutedOf(context),
              ),
            ),
          ),
          ...actions,
          // 筛选：按状态过滤当前列表，档位由调用方给（剧集按任务状态，阅读按章节状态）。
          if (onFilterChanged != null)
            _ToolbarMenu(
              tooltip: l10n.filter,
              icon: filter.isEmpty
                  ? Symbols.filter_list_rounded
                  : Symbols.filter_list_off_rounded,
              entries: [
                for (final entry in filterEntries)
                  (
                    label: entry.label,
                    selected: filter == entry.value,
                    onTap: () => onFilterChanged!(
                        filter == entry.value ? '' : entry.value),
                  ),
              ],
            ),
          _ToolbarMenu(
            tooltip: l10n.taskSort,
            icon: Symbols.sort_rounded,
            entries: [
              for (final value in DownloadGroupSort.values)
                (
                  label: _sortLabel(l10n, value),
                  selected: value == sort,
                  onTap: () => onSortChanged(value),
                ),
            ],
          ),
          PressScale(
            child: IconButton(
              tooltip: manageTooltip ?? l10n.groupSettings,
              visualDensity: VisualDensity.compact,
              onPressed: onManageGroups,
              icon: Icon(
                Symbols.tune_rounded,
                size: 20,
                color: AppDesignTokens.inkSubtleOf(context),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _sortLabel(AppLocalizations l10n, DownloadGroupSort value) =>
      switch (value) {
        DownloadGroupSort.defaultOrder => l10n.sortByDefault,
        DownloadGroupSort.recentlyUpdated => l10n.sortByRecent,
        DownloadGroupSort.name => l10n.sortByName,
      };
}

/// 工具栏上的下拉菜单（离线缓存那种「任务排序 ⌄」按钮）。
class _ToolbarMenu extends StatelessWidget {
  const _ToolbarMenu({
    required this.tooltip,
    required this.icon,
    required this.entries,
  });

  final String tooltip;
  final IconData icon;
  final List<({String label, bool selected, VoidCallback onTap})> entries;

  @override
  Widget build(BuildContext context) => PopupMenuButton<void>(
    tooltip: tooltip,
    icon: Icon(icon, size: 20),
    itemBuilder: (context) => [
      for (final entry in entries)
        PopupMenuItem<void>(
          height: 40,
          onTap: entry.onTap,
          child: Row(
            children: [
              SizedBox(
                width: 20,
                child: entry.selected
                    ? const Icon(
                        Symbols.check_rounded,
                        size: 16,
                        color: AppDesignTokens.accentDeep,
                      )
                    : null,
              ),
              const SizedBox(width: 8),
              Text(entry.label),
            ],
          ),
        ),
    ],
  );
}

/// 列表区的空状态：图标 + 标题 + 一句引导。剧集 / 阅读共用同一套字号与间距。
class CacheEmptyState extends StatelessWidget {
  const CacheEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.hint,
  });

  final IconData icon;
  final String title;
  final String hint;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 56,
            color: AppDesignTokens.inkMutedOf(context).withValues(alpha: .8),
          ),
          const SizedBox(height: 16),
          Text(
            title,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: AppDesignTokens.inkOf(context),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            hint,
            style: TextStyle(
              fontSize: 13,
              color: AppDesignTokens.inkMutedOf(context),
            ),
          ),
        ],
      ),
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

/// 设计稿右上角的「清理」按钮：灰底胶囊文字按钮，左侧带一枚文件夹图标。
class _ClearAllButton extends StatelessWidget {
  const _ClearAllButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => PressScale(
    child: Material(
      color: AppDesignTokens.fieldFillOf(context),
      borderRadius: BorderRadius.circular(AppRadius.pill),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Symbols.folder_off_rounded,
                size: 15,
                color: AppDesignTokens.inkSubtleOf(context),
              ),
              SizedBox(width: 6),
              Text(
                AppLocalizations.of(context)!.cacheCleanUp,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppDesignTokens.inkSubtleOf(context),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// 「本地媒体」页签的「添加目录」：粉底白字胶囊。
class _AddDirectoryButton extends StatelessWidget {
  const _AddDirectoryButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => PressScale(
    child: Material(
      color: AppDesignTokens.accentDeep,
      borderRadius: BorderRadius.circular(AppRadius.pill),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Symbols.create_new_folder_rounded,
                size: 15,
                color: Colors.white,
              ),
              SizedBox(width: 6),
              Text(
                AppLocalizations.of(context)!.cacheAddFolder,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// 「本地媒体」页签：复用 `localMediaProvider` 的本地视频索引，按设计稿行卡列出。
///
/// 没有扫描到目录/视频时给一句说明并引导去「设置 → 本地媒体」，保证切换不崩。
class _LocalMediaTab extends ConsumerWidget {
  const _LocalMediaTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final entries = ref.watch(localMediaProvider).valueOrNull ?? const [];
    if (entries.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Symbols.video_library_rounded,
              size: 48,
              color: AppDesignTokens.inkMutedOf(context).withValues(alpha: .8),
            ),
            const SizedBox(height: 12),
            Text(
              l10n.localMediaEmpty,
              style: TextStyle(
                fontSize: 14,
                color: AppDesignTokens.inkSubtleOf(context),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              l10n.localMediaHint,
              style: TextStyle(
                fontSize: 12,
                color: AppDesignTokens.inkMutedOf(context),
              ),
            ),
          ],
        ),
      );
    }
    return CacheCoverGrid(
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final l10n = AppLocalizations.of(context)!;
        final entry = entries[index];
        void open() => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => VideoPage(
                  id: entry.id,
                  localVideo: entry.toVideoDetail(),
                ),
              ),
            );
        return CacheGridCard(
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
