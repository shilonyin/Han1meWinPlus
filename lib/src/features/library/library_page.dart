import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import '../../domain/models/video_title.dart';
import '../../core/loading_indicators.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../core/decode_size.dart';
import '../../core/app_design_tokens.dart';
import '../../../l10n/app_localizations.dart';

import '../../data/local/library_repository.dart';
import '../../data/local/watch_repository.dart';
import '../../core/app_shell.dart';
import '../../data/han1me_repository.dart';
import '../../domain/models/library.dart';
import '../../domain/models/search_query.dart';
import '../../domain/models/video.dart';
import '../shared/ink_action.dart';
import '../shared/press_scale.dart';
import '../shared/hover_zoom.dart';
import '../shared/video_card.dart';
import '../shared/app_image_cache.dart';
import '../shared/app_toast.dart';
import '../../core/app_logger.dart';
import '../account/account_controller.dart';
import '../navigation/app_shell.dart';
import '../settings/settings_controller.dart';
import '../video/play_window.dart';
import 'remote_library_controller.dart';
import '../../core/app_dialog.dart';
import '../shared/app_top_bar.dart';
import '../shared/sub_page_back_button.dart';

/// 选中角标：白色对勾垫在一个半透明黑圆上。
///
/// 对勾是直接压在封面上的，封面亮的时候纯白图标会整片消失——垫一层深色圆底，
/// 无论封面深浅都能读出来。
class _SelectionCheck extends StatelessWidget {
  const _SelectionCheck();

  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
    child: Padding(
      padding: EdgeInsets.all(2),
      child: Icon(Symbols.check_circle_rounded, color: Colors.white),
    ),
  );
}

/// 「我的清单」的顶栏：被 push 进来的二级页用统一返回键；作为主导航分栏直接打开时照旧。
PreferredSizeWidget? _libraryAppBar(BuildContext context, AppLocalizations l10n, int tab) {
  final title = Text(_tabTitle(l10n, tab));
  final actions = tab == 4
      ? [
          PressScale(
            child: IconButton(
              tooltip: l10n.statistics,
              onPressed: () => context.push('/stats'),
              icon: const Icon(Symbols.bar_chart_rounded),
            ),
          ),
        ]
      : null;
  if (Navigator.of(context).canPop()) {
    return subPageAppBar(context, title: title, actions: actions);
  }
  if (permanentNavigationDrawer(context)) return null;
  return AppTopBar(
    leading: PressScale(
      child: IconButton(
        tooltip: l10n.navigationDrawer,
        onPressed: openAppDrawer,
        icon: const Icon(Symbols.menu_rounded),
      ),
    ),
    title: title,
    actions: actions,
  );
}

class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final account = ref.watch(accountProvider).valueOrNull;
    if (account?.id != null)
      return _RemoteLibrary(initialTab: widget.initialTab);
    return Scaffold(
      appBar: _libraryAppBar(context, l10n, widget.initialTab),
      body: LibraryTabView(index: widget.initialTab),
    );
  }
}

/// 单个清单页签的内容（清单页与「我的」页共用）：自己取数据，因此可以直接嵌进别的页面。
class LibraryTabView extends ConsumerStatefulWidget {
  const LibraryTabView({super.key, required this.index});

  /// 0 稍后观看 / 1 喜欢的影片 / 2 播放清单 / 3 我的订阅 / 4 观看历史。
  final int index;

  @override
  ConsumerState<LibraryTabView> createState() => _LibraryTabViewState();
}

class _LibraryTabViewState extends ConsumerState<LibraryTabView> {
  /// 订阅页里选中的作者（本地订阅用）。
  String? _artistId;

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(accountProvider).valueOrNull;
    final l10n = AppLocalizations.of(context)!;
    // 观看历史始终读本地播放记录：它不依赖站点，远端拉取失败时也能显示，
    // 而且条数与「我的」页的「已看」用的是同一份数据。
    if (widget.index == 4) return const _LocalHistory();
    if (account?.id != null) {
      return ref
          .watch(remoteLibraryProvider)
          .when(
            loading: () => const Center(child: M3EContainedLoadingIndicator()),
            // 远端拉不到（站点 403 / 超时 / 断网）时退回本地缓存，而不是只给一个
            // 「重新加载」按钮：用户攒的清单本地都有，站点抽风不该让整页变成空白。
            // 失败原因已经在 `remoteLibraryProvider` 里记进日志，这里不重复报。
            error: (error, stackTrace) => ref
                .watch(libraryProvider)
                .when(
                  loading: () => const Center(child: M3EContainedLoadingIndicator()),
                  error: (error, stackTrace) => Center(
                    child: PressScale(
                      child: FilledButton(
                        onPressed: () => ref.invalidate(remoteLibraryProvider),
                        child: Text(l10n.reload),
                      ),
                    ),
                  ),
                  data: (library) => _localTabContent(
                    context,
                    library,
                    widget.index,
                    _artistId,
                    (artist) => setState(() => _artistId = artist),
                  ),
                ),
            data: (library) => _remoteTabContent(
              context,
              library,
              widget.index,
              account?.csrfToken,
            ),
          );
    }
    return ref
        .watch(libraryProvider)
        .when(
          loading: () => const Center(child: M3EContainedLoadingIndicator()),
          error: (error, stackTrace) => Center(child: Text('$error')),
          data: (library) => _localTabContent(
            context,
            library,
            widget.index,
            _artistId,
            (artist) => setState(() => _artistId = artist),
          ),
        );
  }
}

Widget _localTabContent(
  BuildContext context,
  LibraryState library,
  int index,
  String? artistId,
  ValueChanged<String?> onSelectedArtist,
) {
  final l10n = AppLocalizations.of(context)!;
  return switch (index) {
    0 => _SelectableVideos(
      videos: library.watchLater,
      emptyMessage: l10n.noWatchLater,
      remover: (ref, ids) =>
          ref.read(libraryProvider.notifier).removeWatchLater(ids),
    ),
    1 => _SelectableVideos(
      videos: library.favorites,
      emptyMessage: l10n.noFavoriteVideos,
      remover: (ref, ids) =>
          ref.read(libraryProvider.notifier).removeFavorites(ids),
    ),
    2 => _LocalPlaylists(playlists: library.playlists),
    3 => _LocalSubscriptions(
      artists: library.artists,
      videos: library.subscriptionVideos,
      selectedArtist: artistId,
      onSelected: onSelectedArtist,
    ),
    _ => const _LocalHistory(),
  };
}

class _RemoteLibrary extends ConsumerWidget {
  const _RemoteLibrary({required this.initialTab});

  final int initialTab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: _libraryAppBar(context, l10n, initialTab),
      body: LibraryTabView(index: initialTab),
    );
  }
}

Widget _remoteTabContent(
  BuildContext context,
  RemoteLibrary library,
  int index,
  String? accountToken,
) {
  final l10n = AppLocalizations.of(context)!;
  return switch (index) {
    0 => _SelectableVideos(
      videos: library.watchLater,
      emptyMessage: l10n.noWatchLater,
      remover: (ref, ids) async {
        final account = ref.read(accountProvider).valueOrNull;
        final userId = account?.id;
        final token = library.csrfToken ?? accountToken;
        if (userId == null || token == null) return;
        final settings = await ref.read(settingsProvider.future);
        final repository = ref.read(han1meRepositoryProvider);
        for (final id in ids) {
          await repository.saveToPlaylist(
            settings.resolvedBaseUrl,
            token,
            'save',
            id,
            false,
          );
        }
        ref.invalidate(remoteLibraryProvider);
      },
    ),
    1 => _SelectableVideos(
      videos: library.favorites,
      emptyMessage: l10n.noFavoriteVideos,
      remover: (ref, ids) async {
        final account = ref.read(accountProvider).valueOrNull;
        final userId = account?.id;
        final token = library.csrfToken ?? accountToken;
        if (userId == null || token == null) return;
        final settings = await ref.read(settingsProvider.future);
        final repository = ref.read(han1meRepositoryProvider);
        for (final id in ids) {
          await repository.setFavorite(
            settings.resolvedBaseUrl,
            token,
            userId,
            id,
            false,
          );
        }
        ref.invalidate(remoteLibraryProvider);
      },
    ),
    2 => _Playlists(
      playlists: library.playlists,
      token: library.csrfToken ?? accountToken,
    ),
    3 => _RemoteSubscriptions(
      artists: library.subscriptionArtists,
      videos: library.subscriptions,
    ),
    // 观看历史以本地播放记录为准，与「我的」页的「已看」数字一致。
    _ => const _LocalHistory(),
  };
}

String _tabTitle(AppLocalizations l10n, int index) => switch (index) {
  0 => l10n.watchLater,
  1 => l10n.favoriteVideos,
  2 => l10n.playlists,
  3 => l10n.subscriptions,
  _ => l10n.watchHistory,
};

class _LocalHistory extends ConsumerStatefulWidget {
  const _LocalHistory();

  @override
  ConsumerState<_LocalHistory> createState() => _LocalHistoryState();
}

class _LocalHistoryState extends ConsumerState<_LocalHistory> {
  final _search = TextEditingController();
  String _keyword = '';

  /// 当前筛选的时间分组。null 表示不筛选，显示全部。
  String? _group;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final all = ref.watch(
      watchProvider.select((async) => async.valueOrNull?.histories),
    ) ?? const <WatchHistory>[];
    final continueItems = ref.watch(
      watchProvider.select((async) => async.valueOrNull?.continueItems),
    ) ?? const <WatchProgress>[];
    final progressByCode = <String, double>{
      for (final item in continueItems)
        if (item.durationMs > 0)
          item.videoCode: (item.positionMs / item.durationMs).clamp(0.0, 1.0),
    };
    // 站点上的观看历史：没有观看时间（接口解析时 addedAt 固定为 0），也没有本地记录 id，
    // 所以不混进下面的分组与「清空历史」，单独一块放在上面。
    final remote = ref.watch(
      remoteLibraryProvider.select((async) => async.valueOrNull?.history),
    ) ?? const <FollowingVideo>[];
    final coverDecodeWidth = DecodeSize.forCard(
      88,
      MediaQuery.devicePixelRatioOf(context),
    );
    final fixedRowExtent =
        MediaQuery.textScalerOf(context).scale(1.0) <= 1.2 ? 90.0 : null;
    // 关键字只规范化一次：下面两处过滤都用它，上千条历史时省掉的是同等次数的
    // `trim().toLowerCase()`。
    final keyword = _keyword.trim().toLowerCase();
    final remoteShown = keyword.isEmpty
        ? remote
        : remote.where((item) => item.title.toLowerCase().contains(keyword)).toList(growable: false);
    // 新的在前；搜索时按标题过滤。
    var items = all.reversed.toList(growable: false);
    if (keyword.isNotEmpty) {
      items = items
          .where((item) => item.title.toLowerCase().contains(keyword))
          .toList(growable: false);
    }
    String dateKey(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final now = DateTime.now();
    final todayKey = dateKey(now);
    final yesterdayKey = dateKey(now.subtract(const Duration(days: 1)));
    // 三个分组名提到 build 顶部：`groupOf` 会被 items 与 shown 各扫一遍，
    // 原来每次都 `AppLocalizations.of(context)!` —— 历史上千条时就是数千次查询。
    final todayLabel = l10n.libToday;
    final yesterdayLabel = l10n.timeYesterday;
    final earlierLabel = l10n.libEarlier;
    String groupOf(WatchHistory item) => item.date == todayKey
        ? todayLabel
        : (item.date == yesterdayKey ? yesterdayLabel : earlierLabel);
    final counts = <String, int>{todayLabel: 0, yesterdayLabel: 0, earlierLabel: 0};
    for (final item in items) {
      final key = groupOf(item);
      counts[key] = (counts[key] ?? 0) + 1;
    }
    final shown = _group == null
        ? items
        : items
              .where((item) => groupOf(item) == _group)
              .toList(growable: false);
    String fmtDuration(int ms) {
      final total = (ms / 1000).round();
      final m = total ~/ 60;
      final s = total % 60;
      return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 页头：标题 + 条数 + 搜索 + 清空历史；使用 Wrap 适配窄窗口不溢出。
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
          child: Wrap(
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    l10n.watchHistory,
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      color: AppDesignTokens.inkOf(context),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    l10n.libTotalCount(all.length),
                    style: TextStyle(
                      fontSize: 12,
                      color: AppDesignTokens.inkMutedOf(context),
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 220,
                    height: 34,
                    child: TextField(
                      controller: _search,
                      onChanged: (v) => setState(() => _keyword = v),
                      style: TextStyle(
                        fontSize: 13,
                        color: AppDesignTokens.inkOf(context),
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: AppLocalizations.of(context)!.libSearchHistory,
                        hintStyle: TextStyle(
                          fontSize: 12,
                          color: AppDesignTokens.inkMutedOf(context),
                        ),
                        filled: true,
                        fillColor: AppDesignTokens.fieldFillOf(context),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        prefixIcon: Icon(
                          Symbols.search_rounded,
                          size: 16,
                          color: AppDesignTokens.inkMutedOf(context),
                        ),
                        prefixIconConstraints: const BoxConstraints(
                          minWidth: 34,
                          minHeight: 34,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                          borderSide: BorderSide.none,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  PressScale(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                      onTap: all.isEmpty
                          ? null
                          : () async {
                              final isEn =
                                  Localizations.localeOf(context).languageCode ==
                                  'en';
                              final confirmed = await showAppDialog<bool>(
                                context: context,
                                builder: (dialogContext) => AlertDialog(
                                  title: Text(l10n.libClearHistory),
                                  content: Text(
                                    isEn
                                        ? 'Clear all ${all.length} local watch history entries?'
                                        : '确定清空全部 ${all.length} 条本地观看历史吗？此操作无法撤销。',
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.pop(dialogContext, false),
                                      child: Text(l10n.cancel),
                                    ),
                                    FilledButton(
                                      onPressed: () =>
                                          Navigator.pop(dialogContext, true),
                                      child: Text(l10n.confirm),
                                    ),
                                  ],
                                ),
                              );
                              if (confirmed != true) return;
                              await ref
                                  .read(watchProvider.notifier)
                                  .deleteHistories({for (final h in all) h.id});
                            },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        child: Text(
                          AppLocalizations.of(context)!.libClearHistory,
                          style: TextStyle(
                            fontSize: 12,
                            color: all.isEmpty
                                ? AppDesignTokens.inkMutedOf(context)
                                : AppDesignTokens.accentOf(context),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        // 时间分组 chips：点一次筛选，再点一次取消。
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
          child: Row(
            children: [
              for (final key in [l10n.libToday, l10n.timeYesterday, l10n.libEarlier])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _LibraryFilter(
                    label: l10n.libGroupCount(key, counts[key] ?? 0),
                    selected: _group == key,
                    onTap: () =>
                        setState(() => _group = _group == key ? null : key),
                  ),
                ),
            ],
          ),
        ),
        if (remoteShown.isNotEmpty)
          _RemoteHistoryBlock(
            items: remoteShown,
            onDelete: (videoCode) async {
              try {
                await deleteRemoteHistory(ref, videoCode);
              } catch (error, stack) {
                AppLogger.instance.error('删除在线观看历史失败', tag: 'library', error: error, stackTrace: stack);
                if (context.mounted) showAppToast(context, l10n.loadFailed(error.toString()));
              }
            },
          ),
        Expanded(
          child: shown.isEmpty
              ? Center(
                  child: Text(
                    l10n.noWatchHistory,
                    style: TextStyle(
                      fontSize: 13,
                      color: AppDesignTokens.inkMutedOf(context),
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
                  itemCount: shown.length,
                  itemExtent: fixedRowExtent,
                  scrollCacheExtent: const ScrollCacheExtent.pixels(900),
                  itemBuilder: (context, index) {
                    final item = shown[index];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _HistoryRow(
                        item: item,
                        duration: fmtDuration(item.watchedMs),
                        progress: progressByCode[item.videoCode],
                        coverDecodeWidth: coverDecodeWidth,
                        continueLabel: l10n.libContinue,
                        deleteLabel: l10n.delete,
                        onDelete: () => ref
                            .read(watchProvider.notifier)
                            .deleteHistories({item.id}),
                        onOpen: () => openVideo(
                          context,
                          ref,
                          item.videoCode,
                          autoPlay: true,
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// 站点上的观看历史：横排封面网格，每张右上角一个删除钮。
///
/// 与下面的本地记录分开放：站点接口没给观看时间，也没有本地记录 id，
/// 混进「今天/昨天/更早」分组与「清空历史」都对不上。
class _RemoteHistoryBlock extends ConsumerWidget {
  const _RemoteHistoryBlock({required this.items, required this.onDelete});

  final List<FollowingVideo> items;

  /// 删掉站点上的这一条；失败由调用方提示。
  final Future<void> Function(String videoCode) onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(l10n.watchHistory, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppDesignTokens.inkOf(context))),
              const SizedBox(width: 8),
              Text('${items.length}', style: TextStyle(fontSize: 12, color: AppDesignTokens.inkMutedOf(context))),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 148,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              scrollCacheExtent: const ScrollCacheExtent.pixels(600),
              itemCount: items.length,
              separatorBuilder: (context, index) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final item = items[index];
                return SizedBox(
                  width: 208,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: PressScale(
                          isolateRepaint: false,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                            onTap: () => openVideo(context, ref, item.videoCode),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(AppRadius.sm),
                              child: AppCachedNetworkImage(
                                imageUrl: item.coverUrl ?? '',
                                fit: BoxFit.cover,
                                // 站点历史卡写死 208 宽，不随窗口变。
                                // 不给的话退回 1280 的兜底档，超采样 4.9 倍。
                                memCacheWidth: DecodeSize.forCard(
                                  208,
                                  MediaQuery.devicePixelRatioOf(context),
                                ),
                                placeholder: (context, url) => ColoredBox(color: AppDesignTokens.fieldFillOf(context)),
                                errorWidget: (context, url, error) => ColoredBox(color: AppDesignTokens.fieldFillOf(context)),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        right: 4,
                        top: 4,
                        child: PressScale(
                          isolateRepaint: false,
                          child: IconButton(
                            tooltip: MaterialLocalizations.of(context).deleteButtonTooltip,
                            style: IconButton.styleFrom(
                              overlayColor: Colors.transparent,
                              backgroundColor: Colors.black.withValues(alpha: .55),
                              foregroundColor: Colors.white,
                              minimumSize: const Size(28, 28),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              padding: EdgeInsets.zero,
                            ),
                            icon: const Icon(Symbols.close_rounded, size: 16),
                            onPressed: () => onDelete(item.videoCode),
                          ),
                        ),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(8, 16, 8, 6),
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.transparent, Color(0xB3000000)],
                            ),
                          ),
                          child: Text(
                            cleanDisplayTitle(item.title),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, color: Colors.white),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// 历史分组与关注筛选共用选中底色和文字悬停反馈。
class _LibraryFilter extends StatelessWidget {
  const _LibraryFilter({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = AppDesignTokens.accentOf(context);
    return Semantics(
      selected: selected,
      button: true,
      child: InkAction(
        radius: AppRadius.sm,
        onTap: onTap,
        color: selected ? accent : AppDesignTokens.inkSubtleOf(context),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? accent.withValues(alpha: .10) : Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          child: Text(
            label,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }
}

/// 单条历史记录行：白底圆角、封面 + 标题/时长 + 日期 + 继续按钮 + 菜单。
class _HistoryRow extends StatelessWidget {
  const _HistoryRow({
    required this.item,
    required this.duration,
    required this.coverDecodeWidth,
    required this.continueLabel,
    required this.deleteLabel,
    required this.onDelete,
    required this.onOpen,
    this.progress,
  });

  final WatchHistory item;
  final String duration;
  final double? progress;
  final int coverDecodeWidth;
  final String continueLabel;
  final String deleteLabel;
  final VoidCallback onDelete;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final cover = item.coverUrl;
    return Container(
      decoration: BoxDecoration(
        color: AppDesignTokens.surfaceOf(context),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: SizedBox(
              width: 88,
              height: 58,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // 封面：88×58 为横版小缩略图，不开人脸识别避免长列表滚屏触发数百次取景重建。
                  if (cover != null && cover.isNotEmpty)
                    AppCachedNetworkImage(
                      imageUrl: cover,
                      fit: BoxFit.cover,
                      memCacheWidth: coverDecodeWidth,
                      placeholder: (context, url) =>
                          ColoredBox(color: AppDesignTokens.fieldFillOf(context)),
                      errorWidget: (context, url, error) =>
                          ColoredBox(color: AppDesignTokens.fieldFillOf(context)),
                    )
                  else
                    ColoredBox(color: AppDesignTokens.fieldFillOf(context)),
                  if (progress != null && progress! > 0)
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: SizedBox(
                        height: 3,
                        child: LinearProgressIndicator(
                          value: progress,
                          backgroundColor: const Color(0x59000000),
                          color: AppDesignTokens.accentOf(context),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  cleanDisplayTitle(item.title),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppDesignTokens.inkOf(context),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '$duration · ${item.date}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: AppDesignTokens.inkSubtleOf(context),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            item.date,
            style: TextStyle(
              fontSize: 11,
              color: AppDesignTokens.inkMutedOf(context),
            ),
          ),
          const SizedBox(width: 12),
          PressScale(
            isolateRepaint: false,
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              onTap: onOpen,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: AppDesignTokens.accentOf(context).withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Text(
                  continueLabel,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppDesignTokens.accentOf(context),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          PopupMenuButton<String>(
            icon: Icon(
              Symbols.more_horiz_rounded,
              size: 18,
              color: AppDesignTokens.inkMutedOf(context),
            ),
            onSelected: (value) => onDelete(),
            itemBuilder: (context) => [
              PopupMenuItem<String>(
                value: 'delete',
                child: Text(deleteLabel),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RemoteSubscriptions extends StatefulWidget {
  const _RemoteSubscriptions({required this.artists, required this.videos});

  final List<SubscribedArtist> artists;
  final List<FollowingVideo> videos;

  @override
  State<_RemoteSubscriptions> createState() => _RemoteSubscriptionsState();
}

class _RemoteSubscriptionsState extends State<_RemoteSubscriptions> {
  String? _artist;
  String _filter = 'all';

  @override
  Widget build(BuildContext context) {
    final selected = widget.artists.any((artist) => artist.name == _artist)
        ? _artist
        : null;
    return _SubscriptionsLayout(
      artists: widget.artists,
      updatesOf: (artist) => widget.videos
          .where((video) => video.artistName == artist.name)
          .toList(growable: false),
      selectedKey: selected,
      keyOf: (artist) => artist.name,
      onSelected: (key) => setState(() => _artist = key),
      filter: _filter,
      onFilterChanged: (value) => setState(() => _filter = value),
      emptyMessage: AppLocalizations.of(context)!.noSubscriptionVideos,
    );
  }
}

class _LocalSubscriptions extends StatelessWidget {
  const _LocalSubscriptions({
    required this.artists,
    required this.videos,
    required this.selectedArtist,
    required this.onSelected,
  });

  final List<SubscribedArtist> artists;
  final Map<String, List<FollowingVideo>> videos;
  final String? selectedArtist;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    if (artists.isEmpty) return Center(child: Text(l10n.noSubscriptionVideos));
    return _SubscriptionsLayout(
      artists: artists,
      updatesOf: (artist) => videos[artist.id] ?? const <FollowingVideo>[],
      selectedKey: selectedArtist,
      keyOf: (artist) => artist.id,
      onSelected: onSelected,
      filter: 'all',
      onFilterChanged: (_) {},
      emptyMessage: l10n.noSubscriptionVideos,
    );
  }
}

/// 关注页统一样式骨架：页头工具条 + 筛选胶囊 + 作者卡片网格。
///
/// 本地 / 远程两种数据源共用同一套视觉，只把「作者 → 作品」的取法抽成回调。
class _SubscriptionsLayout extends StatefulWidget {
  const _SubscriptionsLayout({
    required this.artists,
    required this.updatesOf,
    required this.selectedKey,
    required this.keyOf,
    required this.onSelected,
    required this.filter,
    required this.onFilterChanged,
    required this.emptyMessage,
  });

  final List<SubscribedArtist> artists;
  final List<FollowingVideo> Function(SubscribedArtist artist) updatesOf;
  final String? selectedKey;
  final String Function(SubscribedArtist artist) keyOf;
  final ValueChanged<String?> onSelected;
  final String filter;
  final ValueChanged<String> onFilterChanged;
  final String emptyMessage;

  @override
  State<_SubscriptionsLayout> createState() => _SubscriptionsLayoutState();
}

class _SubscriptionsLayoutState extends State<_SubscriptionsLayout> {
  final _search = TextEditingController();
  String _keyword = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final allArtists = widget.artists;
    final updateCount = allArtists
        .where((artist) => widget.updatesOf(artist).isNotEmpty)
        .length;
    final keyword = _keyword.trim().toLowerCase();
    var shown = allArtists;
    if (widget.selectedKey != null) {
      shown = shown
          .where((artist) => widget.keyOf(artist) == widget.selectedKey)
          .toList(growable: false);
    }
    if (widget.filter == 'updated') {
      shown = shown
          .where((artist) => widget.updatesOf(artist).isNotEmpty)
          .toList(growable: false);
    }
    if (keyword.isNotEmpty) {
      shown = shown
          .where((artist) => artist.name.toLowerCase().contains(keyword))
          .toList(growable: false);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SubscriptionHeader(
          total: allArtists.length,
          updated: updateCount,
          search: _search,
          onSearchChanged: (value) => setState(() => _keyword = value),
        ),
        _SubscriptionFilters(
          filter: widget.filter,
          total: allArtists.length,
          updated: updateCount,
          onChanged: widget.onFilterChanged,
        ),
        Expanded(
          child: shown.isEmpty
              ? Center(
                  child: Text(
                    widget.emptyMessage,
                    style: TextStyle(
                      fontSize: 13,
                      color: AppDesignTokens.inkMutedOf(context),
                    ),
                  ),
                )
              : GridView.builder(
                  padding: EdgeInsets.fromLTRB(
                      AppResponsive.gutterFor(MediaQuery.sizeOf(context).width),
                      4,
                      AppResponsive.gutterFor(MediaQuery.sizeOf(context).width),
                      24),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: MediaQuery.sizeOf(context).width >= 1400
                        ? 6
                        : (MediaQuery.sizeOf(context).width >= 1100 ? 5 : 4),
                    mainAxisSpacing: 16,
                    crossAxisSpacing: 16,
                    mainAxisExtent: 196,
                  ),
                  itemCount: shown.length,
                  itemBuilder: (context, index) {
                    final artist = shown[index];
                    return _FollowingArtistCard(
                      artist: artist,
                      updates: widget.updatesOf(artist),
                      // 作者页的路由只认 query 参数（`path: 'author'`，无 `:name` 段），
                      // 写成路径参数会匹配失败、点不进去。全库另外三处都是 query 形式。
                      onTap: () => context.push(
                        Uri(path: '/author', queryParameters: {'name': artist.name}).toString(),
                      ),
                      onToggle: () => widget.onSelected(
                        widget.keyOf(artist) == widget.selectedKey
                            ? null
                            : widget.keyOf(artist),
                      ),
                      onLongPress: () {
                        final url = Uri(
                          path: '/search',
                          queryParameters: {'query': artist.name},
                        ).toString();
                        context.push(
                          url,
                          extra: SearchRouteRequest(initialUrl: url),
                        );
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// 关注页页头：标题 + 计数 + 搜索框 + 排序胶囊。
class _SubscriptionHeader extends StatelessWidget {
  const _SubscriptionHeader({
    required this.total,
    required this.updated,
    required this.search,
    required this.onSearchChanged,
  });

  final int total;
  final int updated;
  final TextEditingController search;
  final ValueChanged<String> onSearchChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 12),
      child: Row(
        children: [
          Text(
            AppLocalizations.of(context)!.libFollow,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              color: AppDesignTokens.inkOf(context),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            AppLocalizations.of(context)!.libAuthorSummary('$total', '$updated'),
            style: TextStyle(
              fontSize: 12,
              color: AppDesignTokens.inkMutedOf(context),
            ),
          ),
          const Spacer(),
          SizedBox(
            width: 220,
            height: 34,
            child: TextField(
              controller: search,
              onChanged: onSearchChanged,
              style: TextStyle(fontSize: 13, color: AppDesignTokens.inkOf(context)),
              decoration: InputDecoration(
                isDense: true,
                hintText: AppLocalizations.of(context)!.libSearchAuthors,
                hintStyle: TextStyle(
                  fontSize: 12,
                  color: AppDesignTokens.inkMutedOf(context),
                ),
                filled: true,
                fillColor: AppDesignTokens.fieldFillOf(context),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                prefixIcon: Icon(
                  Symbols.search_rounded,
                  size: 16,
                  color: AppDesignTokens.inkMutedOf(context),
                ),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 34,
                  minHeight: 34,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: AppDesignTokens.surfaceOf(context),
              borderRadius: BorderRadius.circular(AppRadius.sm),
              border: Border.all(color: AppDesignTokens.strokeOf(context)),
            ),
            child: Row(
              children: [
                Text(
                  AppLocalizations.of(context)!.libRecentlyUpdated,
                  style: TextStyle(
                    fontSize: 12,
                    color: AppDesignTokens.inkSubtleOf(context),
                  ),
                ),
                SizedBox(width: 4),
                Icon(
                  Symbols.keyboard_arrow_down_rounded,
                  size: 16,
                  color: AppDesignTokens.inkSubtleOf(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 关注页筛选胶囊：全部 / 有更新 / 最近收藏。
class _SubscriptionFilters extends StatelessWidget {
  const _SubscriptionFilters({
    required this.filter,
    required this.total,
    required this.updated,
    required this.onChanged,
  });

  final String filter;
  final int total;
  final int updated;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
      child: Row(
        children: [
          _LibraryFilter(
            label: AppLocalizations.of(context)!.libAllCount('$total'),
            selected: filter == 'all',
            onTap: () => onChanged('all'),
          ),
          const SizedBox(width: 8),
          _LibraryFilter(
            label: AppLocalizations.of(context)!.libUpdatedCount('$updated'),
            selected: filter == 'updated',
            onTap: () => onChanged('updated'),
          ),
        ],
      ),
    );
  }
}

/// 关注页作者卡片：上方淡粉头像区 + 白底信息区 + 状态胶囊。
class _FollowingArtistCard extends StatelessWidget {
  const _FollowingArtistCard({
    required this.artist,
    required this.updates,
    required this.onTap,
    required this.onToggle,
    required this.onLongPress,
  });

  final SubscribedArtist artist;
  final List<FollowingVideo> updates;
  final VoidCallback onTap;
  final VoidCallback onToggle;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final hasAvatar = artist.avatarUrl?.isNotEmpty == true;
    final hasUpdates = updates.isNotEmpty;
    return PressScale(
      child: GestureDetector(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          decoration: BoxDecoration(
            color: AppDesignTokens.surfaceOf(context),
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(color: AppDesignTokens.dividerOf(context)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: 72,
                // 原来是一条淡粉→淡灰紫的色相渐变。订阅卡片是列表内容，
                // 不是承载颜色的「亮点时刻」：按项目自己的中性面规范
                // （三档灰 + 单一强调色）换成一层纯中性底，让头像和名字
                // 自己说话，也避免和卡片白底之间再夹一层彩色。
                color: AppDesignTokens.fieldFillOf(context),
                alignment: Alignment.center,
                child: CircleAvatar(
                  radius: 24,
                  backgroundColor: AppDesignTokens.surfaceOf(context),
                  backgroundImage: hasAvatar
                      ? appNetworkImage(artist.avatarUrl!)
                      : null,
                  child: hasAvatar
                      ? null
                      : Text(
                          artist.name.isNotEmpty
                              ? artist.name.characters.first
                              : '?',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                            color: AppDesignTokens.accentOf(context),
                          ),
                        ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text(
                        artist.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: AppDesignTokens.inkOf(context),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _subtitle(l10n, artist, updates),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11,
                          color: AppDesignTokens.inkMutedOf(context),
                        ),
                      ),
                      const Spacer(),
                      GestureDetector(
                        onTap: onToggle,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: hasUpdates
                                ? AppDesignTokens.accentOf(context)
                                : AppDesignTokens.fieldFillOf(context),
                            borderRadius: BorderRadius.circular(AppRadius.md),
                          ),
                          child: Text(
                            hasUpdates ? l10n.libNewWorks(updates.length) : l10n.libFollowed,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: hasUpdates
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: hasUpdates
                                  ? AppDesignTokens.onAccentOf(context)
                                  : AppDesignTokens.inkSubtleOf(context),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _subtitle(AppLocalizations l10n, SubscribedArtist artist, List<FollowingVideo> updates) {
    final genre = artist.genre?.trim();
    if (genre != null && genre.isNotEmpty)
      return l10n.libWorksCountWithGenre(updates.length, genre);
    return l10n.libWorksCount(updates.length);
  }
}

class _LocalPlaylists extends StatelessWidget {
  const _LocalPlaylists({required this.playlists});

  final List<Playlist> playlists;

  @override
  Widget build(BuildContext context) =>
      _LocalPlaylistList(playlists: playlists);
}

class _LocalPlaylistList extends StatelessWidget {
  const _LocalPlaylistList({required this.playlists});

  final List<Playlist> playlists;

  @override
  Widget build(BuildContext context) {
    if (playlists.isEmpty) {
      return Center(
        child: Text(
          AppLocalizations.of(context)!.noPlaylists,
          style: TextStyle(fontSize: 13, color: AppDesignTokens.inkMutedOf(context)),
        ),
      );
    }
    return GridView.builder(
      padding: EdgeInsets.fromLTRB(
        12,
        12,
        12,
        12 + MediaQuery.paddingOf(context).bottom,
      ),
      itemCount: playlists.length,
      // 白卡留呼吸：行/列间距比旧版(10)略松，卡片高度多给一行标题 + 元数据。
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        childAspectRatio: 1.32,
      ),
      itemBuilder: (context, index) =>
          _LocalPlaylistCard(playlist: playlists[index]),
    );
  }
}

class _LocalPlaylistCard extends StatelessWidget {
  const _LocalPlaylistCard({required this.playlist});

  final Playlist playlist;

  @override
  Widget build(BuildContext context) => _PlaylistGridCard(
    playlist: playlist,
    onTap: () => showAppSheet<void>(
      context: context,
      builder: (context) => _LocalPlaylistItemsSheet(playlist: playlist),
    ),
  );
}

class _Playlists extends ConsumerWidget {
  const _Playlists({required this.playlists, required this.token});
  final List<Playlist> playlists;
  final String? token;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    return Stack(
      children: [
        playlists.isEmpty
            ? Center(
                child: Text(
                  l10n.noPlaylists,
                  style: TextStyle(
                    fontSize: 13,
                    color: AppDesignTokens.inkMutedOf(context),
                  ),
                ),
              )
            : GridView.builder(
                padding: EdgeInsets.fromLTRB(
                  12,
                  12,
                  12,
                  12 + MediaQuery.paddingOf(context).bottom,
                ),
                itemCount: playlists.length,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  childAspectRatio: 1.32,
                ),
                itemBuilder: (context, index) =>
                    _PlaylistCard(playlist: playlists[index]),
              ),
        Positioned(
          right: 16,
          bottom: 16 + MediaQuery.paddingOf(context).bottom,
          child: FloatingActionButton(
            tooltip: l10n.newPlaylist,
            onPressed: token == null
                ? null
                : () => _createPlaylist(context, ref, token!),
            child: const Icon(Symbols.playlist_add_rounded),
          ),
        ),
      ],
    );
  }

  Future<void> _createPlaylist(
    BuildContext context,
    WidgetRef ref,
    String token,
  ) async {
    final result = await showAppDialog<(String, String)>(
      context: context,
      builder: (_) => const _CreatePlaylistDialog(),
    );
    if (result == null || result.$1.isEmpty) return;
    final settings = await ref.read(settingsProvider.future);
    await ref
        .read(han1meRepositoryProvider)
        .createPlaylist(
          settings.resolvedBaseUrl,
          token,
          '',
          result.$1,
          result.$2,
        );
    ref.invalidate(remoteLibraryProvider);
  }
}

class _CreatePlaylistDialog extends StatefulWidget {
  const _CreatePlaylistDialog();

  @override
  State<_CreatePlaylistDialog> createState() => _CreatePlaylistDialogState();
}

class _CreatePlaylistDialogState extends State<_CreatePlaylistDialog> {
  final _title = TextEditingController();
  final _description = TextEditingController();

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AlertDialog(
      title: Text(l10n.newPlaylist),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _title,
            autofocus: true,
            decoration: InputDecoration(labelText: l10n.name),
          ),
          TextField(
            controller: _description,
            decoration: InputDecoration(labelText: l10n.description),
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
            onPressed: () => Navigator.pop(context, (
              _title.text.trim(),
              _description.text.trim(),
            )),
            child: Text(l10n.create),
          ),
        ),
      ],
    );
  }
}

class _PlaylistCard extends ConsumerStatefulWidget {
  const _PlaylistCard({required this.playlist});
  final Playlist playlist;
  @override
  ConsumerState<_PlaylistCard> createState() => _PlaylistCardState();
}

class _PlaylistCardState extends ConsumerState<_PlaylistCard> {
  Future<void> _delete() async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.deletePlaylist),
        content: Text(l10n.deletePlaylistConfirmation(widget.playlist.title)),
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
    final account = ref.read(accountProvider).valueOrNull;
    if (confirmed != true || account?.csrfToken == null) return;
    final settings = await ref.read(settingsProvider.future);
    await ref
        .read(han1meRepositoryProvider)
        .deletePlaylist(
          settings.resolvedBaseUrl,
          account!.csrfToken!,
          widget.playlist.id,
        );
    ref.invalidate(remoteLibraryProvider);
  }

  @override
  Widget build(BuildContext context) => _PlaylistGridCard(
    playlist: widget.playlist,
    onTap: () => openRemotePlaylistPage(context, widget.playlist),
    onLongPress: _delete,
  );
}

class _PlaylistGridCard extends StatelessWidget {
  const _PlaylistGridCard({
    required this.playlist,
    required this.onTap,
    this.onLongPress,
  });

  final Playlist playlist;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return CardHover(
      builder: (context, hovered) => DecoratedBox(
        // 白底 + 大圆角 + 一圈极细描边，不铺重阴影：卡片靠描边从页面底上立起来，
        // 观感与「稍后看/收藏」的影片网格一致。
        decoration: BoxDecoration(
          color: AppDesignTokens.surfaceOf(context),
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: AppDesignTokens.strokeOf(context), width: 1),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          child: Material(
            type: MaterialType.transparency,
            child: PressScale(
              child: InkWell(
                onTap: onTap,
                onLongPress: onLongPress,
                hoverColor: Colors.transparent,
                highlightColor: Colors.transparent,
                splashColor: Colors.transparent,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 封面在卡片内也切圆角，而不是贴着卡片的直角边：白卡 + 圆角封面
                    // 是设计稿里「卡片」的统一做法。
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          child: SizedBox(
                            width: double.infinity,
                            child: playlist.coverUrl?.isNotEmpty == true
                                ? ZoomOnHover(
                                    hovered: hovered,
                                    child: AppCachedNetworkImage(
                                      imageUrl: playlist.coverUrl!,
                                      fit: BoxFit.cover,
                                      memCacheWidth: 480,
                                      faceFocus: true,
                                      // 封面加载失败（网络/缓存写盘失败）时给个占位图标，
                                      // 别把异常原文画在卡片上。
                                      errorWidget: (context, url, error) =>
                                          ColoredBox(
                                            color: AppDesignTokens.fieldFillOf(context),
                                            child: Icon(
                                              Symbols.playlist_play_rounded,
                                              size: 40,
                                              color: AppDesignTokens.inkMutedOf(context),
                                            ),
                                          ),
                                    ),
                                  )
                                : ColoredBox(
                                    color: AppDesignTokens.fieldFillOf(context),
                                    child: Icon(
                                      Symbols.playlist_play_rounded,
                                      size: 40,
                                      color: AppDesignTokens.inkMutedOf(context),
                                    ),
                                  ),
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                      child: Text(
                        playlist.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: AppDesignTokens.inkOf(context),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                      child: Text(
                        l10n.videoCount(playlist.count),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: AppDesignTokens.accentOf(context),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 打开云端播放清单详情页（供「我的清单」与「我的」页内嵌播放清单页签共用）。
///
/// 优先走根级 GoRouter 路由 `/playlist/:id`，既保留全站常驻顶部导航栏并允许从顶栏任意跳转，
/// 又继承全站统一过渡动画；在无 GoRouter 的单元测试环境优雅退回根导航器推页。
Future<void> openRemotePlaylistPage(BuildContext context, Playlist playlist) {
  final router = GoRouter.maybeOf(context);
  if (router != null) {
    return router.push<void>(
      '/playlist/${Uri.encodeComponent(playlist.id)}',
      extra: playlist,
    );
  }
  return Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => RemotePlaylistPage(playlist: playlist),
    ),
  );
}

/// 弹出本地播放清单内容面板（未登录或离线降级时使用）。
Future<void> showLocalPlaylistSheet(BuildContext context, Playlist playlist) =>
    showAppSheet<void>(
      context: context,
      builder: (context) => _LocalPlaylistItemsSheet(playlist: playlist),
    );

class _LocalPlaylistItemsSheet extends StatelessWidget {
  const _LocalPlaylistItemsSheet({required this.playlist});

  final Playlist playlist;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SizedBox(
      height: MediaQuery.sizeOf(context).height * .78,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                playlist.title,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
          ),
          Expanded(
            child: playlist.videos.isEmpty
                ? Center(
                    child: Text(AppLocalizations.of(context)!.playlistEmpty),
                  )
                : _Videos(
                    videos: playlist.videos,
                    message: AppLocalizations.of(context)!.playlistEmpty,
                  ),
          ),
        ],
      ),
    ),
  );
}

/// 官网同款云端播放清单详情页：桌面宽屏保留全站顶部导航栏 + 左侧封面氛围渐变信息卡 + 右侧横排视频列表。
class RemotePlaylistPage extends ConsumerStatefulWidget {
  const RemotePlaylistPage({super.key, required this.playlist});

  final Playlist playlist;

  @override
  ConsumerState<RemotePlaylistPage> createState() => _RemotePlaylistPageState();
}

class _RemotePlaylistPageState extends ConsumerState<RemotePlaylistPage> {
  var _sort = 'latest';
  var _editing = false;
  final _removedItemIds = <String>{};
  final _removingItemIds = <String>{};
  final _extraVideos = <FollowingVideo>[];
  var _loadedPage = 1;
  var _loadingMore = false;
  var _requestToken = 0;
  late Future<PlaylistDetail> _playlist = _load();

  Future<PlaylistDetail> _load() async {
    final settings = await ref.read(settingsProvider.future);
    return ref
        .read(han1meRepositoryProvider)
        .playlist(settings.resolvedBaseUrl, widget.playlist.id, _sort, page: 1);
  }

  Future<void> _loadMore(PlaylistDetail base) async {
    if (_loadingMore || _loadedPage >= base.totalPages) return;
    final token = ++_requestToken;
    final requestSort = _sort;
    setState(() => _loadingMore = true);
    try {
      final repo = ref.read(han1meRepositoryProvider);
      final settings = await ref.read(settingsProvider.future);
      final next = await repo.playlist(
        settings.resolvedBaseUrl,
        widget.playlist.id,
        requestSort,
        page: _loadedPage + 1,
      );
      if (!mounted || token != _requestToken || _sort != requestSort) return;
      final seen = <String>{
        for (final v in base.videos) v.videoCode,
        for (final v in _extraVideos) v.videoCode,
      };
      setState(() {
        for (final item in next.videos) {
          if (seen.add(item.videoCode)) _extraVideos.add(item);
        }
        _loadedPage = next.page;
        _loadingMore = false;
      });
    } catch (error) {
      if (!mounted || token != _requestToken || _sort != requestSort) return;
      setState(() => _loadingMore = false);
      showAppToast(
        context,
        AppLocalizations.of(context)!.loadFailed('$error'),
      );
    }
  }

  Future<void> _copyShareLink(PlaylistDetail playlist) async {
    final settings = await ref.read(settingsProvider.future);
    final url =
        '${settings.resolvedBaseUrl}/playlist?list=${playlist.playlist.id}';
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    showAppToast(
      context,
      _playlistTr(
        context,
        '已复制播放清单链接',
        '已複製播放清單連結',
        'Playlist link copied',
      ),
    );
  }

  Future<void> _removeSingleItem(FollowingVideo video) async {
    final itemId = video.playlistItemId;
    if (itemId == null || itemId.isEmpty) return;
    if (_removingItemIds.contains(itemId)) return;
    final account = ref.read(accountProvider).valueOrNull;
    final token = account?.csrfToken;
    if (token == null || token.isEmpty) {
      showAppToast(
        context,
        _playlistTr(context, '请先登录账号', '請先登入帳號', 'Please sign in first'),
      );
      return;
    }
    setState(() {
      _removedItemIds.add(itemId);
      _removingItemIds.add(itemId);
    });
    final repo = ref.read(han1meRepositoryProvider);
    final settingsFuture = ref.read(settingsProvider.future);
    try {
      final settings = await settingsFuture;
      await repo.removePlaylistItem(settings.resolvedBaseUrl, token, itemId);
      if (!mounted) return;
      ref.invalidate(remoteLibraryProvider);
      setState(() => _removingItemIds.remove(itemId));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _removedItemIds.remove(itemId);
        _removingItemIds.remove(itemId);
      });
      showAppToast(
        context,
        AppLocalizations.of(context)!.loadFailed('$error'),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final account = ref.watch(accountProvider).valueOrNull;
    final pageBg = AppDesignTokens.pageBackgroundOf(context);
    final showTopNav = permanentNavigationDrawer(context);
    final canPop = Navigator.of(context).canPop();

    final content = FutureBuilder<PlaylistDetail>(
      future: _playlist,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(child: Text(l10n.loadFailed('${snapshot.error}')));
        }
        if (!snapshot.hasData) {
          return const Center(child: M3EContainedLoadingIndicator());
        }
        final playlist = snapshot.data!;
        final rawVideos = _extraVideos.isEmpty
            ? playlist.videos
            : <FollowingVideo>[...playlist.videos, ..._extraVideos];
        final visibleVideos = _removedItemIds.isEmpty
            ? rawVideos
            : rawVideos
                  .where(
                    (v) =>
                        v.playlistItemId == null ||
                        !_removedItemIds.contains(v.playlistItemId),
                  )
                  .toList(growable: false);
        final displayCount = (playlist.playlist.count - _removedItemIds.length)
            .clamp(0, 1 << 30);
        final hasMore = _loadedPage < playlist.totalPages;
        final loadMoreLabel = _playlistTr(
          context,
          '加载更多',
          '載入更多',
          'Load more',
        );
        final canEditItems =
            account?.csrfToken != null &&
            account!.csrfToken!.isNotEmpty &&
            visibleVideos.any((v) => v.playlistItemId?.isNotEmpty == true);

        final infoCard = _PlaylistInfoSidebarCard(
          playlist: playlist,
          displayCount: displayCount,
          fallbackCoverUrl: visibleVideos.isNotEmpty
              ? visibleVideos.first.coverUrl
              : null,
          canPlayAll: visibleVideos.isNotEmpty,
          canEditMeta: account?.csrfToken != null,
          onPlayAll: () => openVideo(
            context,
            ref,
            visibleVideos.first.videoCode,
          ),
          onEditMeta: () => _edit(playlist),
          onCopyShare: () => _copyShareLink(playlist),
        );

        final toolbar = _PlaylistToolbar(
          sort: _sort,
          editing: _editing,
          showBackButton: showTopNav && canPop,
          showEditButton: canEditItems || _editing,
          onBack: () => Navigator.of(context).maybePop(),
          onSelectSort: _changeSort,
          onToggleEdit: () => setState(() => _editing = !_editing),
        );

        return LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 840;
            if (wide) {
              // 对齐顶部主导航栏左右视觉轨道，全屏舒展不留两侧巨宽黑边。
              final gutter = AppResponsive.pageGutterFor(constraints.maxWidth);
              final usableWidth = (constraints.maxWidth - gutter * 2).clamp(
                640.0,
                double.infinity,
              );
              final sidebarWidth = (usableWidth * 0.23).clamp(300.0, 368.0);
              return Padding(
                padding: EdgeInsets.fromLTRB(gutter, 16, gutter, 0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: sidebarWidth,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 24),
                        child: infoCard,
                      ),
                    ),
                    const SizedBox(width: 32),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          toolbar,
                          const SizedBox(height: 16),
                          Expanded(
                            child: _buildVideoList(
                              context: context,
                              l10n: l10n,
                              playlist: playlist,
                              videos: visibleVideos,
                              hasMore: hasMore,
                              loadMoreLabel: loadMoreLabel,
                              compact: false,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                infoCard,
                const SizedBox(height: 20),
                toolbar,
                const SizedBox(height: 12),
                if (visibleVideos.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Center(child: Text(l10n.playlistEmpty)),
                  )
                else ...[
                  for (final video in visibleVideos)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _PlaylistVideoRowTile(
                        video: video,
                        compact: true,
                        editing: _editing,
                        onTap: () => openVideo(context, ref, video.videoCode),
                        onRemove: video.playlistItemId?.isNotEmpty == true
                            ? () => _removeSingleItem(video)
                            : null,
                      ),
                    ),
                  if (hasMore || _loadingMore)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Center(
                        child: _loadingMore
                            ? const SizedBox.square(
                                dimension: 24,
                                child: M3EContainedLoadingIndicator(),
                              )
                            : PressScale(
                                child: OutlinedButton(
                                  onPressed: () => _loadMore(playlist),
                                  child: Text(loadMoreLabel),
                                ),
                              ),
                      ),
                    ),
                ],
              ],
            );
          },
        );
      },
    );

    if (showTopNav) {
      return Scaffold(
        backgroundColor: pageBg,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const AppTopNavBar(overlay: false),
            Expanded(child: content),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: pageBg,
      appBar: subPageAppBar(context, title: Text(widget.playlist.title)),
      body: content,
    );
  }

  Widget _buildVideoList({
    required BuildContext context,
    required AppLocalizations l10n,
    required PlaylistDetail playlist,
    required List<FollowingVideo> videos,
    required bool hasMore,
    required String loadMoreLabel,
    required bool compact,
  }) {
    if (videos.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(l10n.playlistEmpty),
        ),
      );
    }
    final footerCount = (hasMore || _loadingMore) ? 1 : 0;
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 32),
      itemCount: videos.length + footerCount,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        if (index >= videos.length) {
          return Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Center(
              child: _loadingMore
                  ? const SizedBox.square(
                      dimension: 24,
                      child: M3EContainedLoadingIndicator(),
                    )
                  : PressScale(
                      child: OutlinedButton(
                        onPressed: () => _loadMore(playlist),
                        child: Text(loadMoreLabel),
                      ),
                    ),
            ),
          );
        }
        final video = videos[index];
        return _PlaylistVideoRowTile(
          video: video,
          compact: compact,
          editing: _editing,
          onTap: () => openVideo(context, ref, video.videoCode),
          onRemove: video.playlistItemId?.isNotEmpty == true
              ? () => _removeSingleItem(video)
              : null,
        );
      },
    );
  }

  void _changeSort(String value) {
    if (_sort == value) return;
    ++_requestToken;
    setState(() {
      _sort = value;
      _removedItemIds.clear();
      _removingItemIds.clear();
      _extraVideos.clear();
      _loadedPage = 1;
      _loadingMore = false;
      _playlist = _load();
    });
  }

  Future<void> _edit(PlaylistDetail playlist) async {
    final result = await showAppDialog<(String, String, bool)>(
      context: context,
      builder: (_) => _PlaylistEditDialog(playlist: playlist),
    );
    if (result == null || !mounted) return;
    final account = ref.read(accountProvider).valueOrNull;
    if (account?.csrfToken == null) return;
    final repo = ref.read(han1meRepositoryProvider);
    final settingsFuture = ref.read(settingsProvider.future);
    try {
      final settings = await settingsFuture;
      await repo.updatePlaylist(
        settings.resolvedBaseUrl,
        account!.csrfToken!,
        playlist.playlist.id,
        result.$1,
        result.$2,
        result.$3,
      );
      if (!mounted) return;
      if (result.$3) {
        Navigator.pop(context);
        ref.invalidate(remoteLibraryProvider);
        return;
      }
      ++_requestToken;
      setState(() {
        _removedItemIds.clear();
        _removingItemIds.clear();
        _extraVideos.clear();
        _loadedPage = 1;
        _loadingMore = false;
        _playlist = _load();
      });
      ref.invalidate(remoteLibraryProvider);
    } catch (error) {
      if (!mounted) return;
      showAppToast(
        context,
        AppLocalizations.of(context)!.loadFailed('$error'),
      );
    }
  }
}

/// 播放清单详情页三语轻量翻译辅助。
String _playlistTr(
  BuildContext context,
  String zhHans,
  String zhHant,
  String en,
) {
  final locale = Localizations.localeOf(context);
  if (locale.languageCode == 'en') return en;
  if (locale.scriptCode == 'Hant' ||
      const {'TW', 'HK', 'MO'}.contains(locale.countryCode)) {
    return zhHant;
  }
  return zhHans;
}

/// 官网同款左侧柔和渐变播放清单信息卡。
class _PlaylistInfoSidebarCard extends StatelessWidget {
  const _PlaylistInfoSidebarCard({
    required this.playlist,
    required this.displayCount,
    required this.fallbackCoverUrl,
    required this.canPlayAll,
    required this.canEditMeta,
    required this.onPlayAll,
    required this.onEditMeta,
    required this.onCopyShare,
  });

  final PlaylistDetail playlist;
  final int displayCount;
  final String? fallbackCoverUrl;
  final bool canPlayAll;
  final bool canEditMeta;
  final VoidCallback onPlayAll;
  final VoidCallback onEditMeta;
  final VoidCallback onCopyShare;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = AppDesignTokens.accentOf(context);
    final pageBg = AppDesignTokens.pageBackgroundOf(context);
    // 复刻官网左侧渐变氛围卡：顶部柔和浸染主题色，向下平滑消融进页面底色，告别下半截硬切空黑块。
    final topTint = Color.lerp(
      scheme.surfaceContainerHigh,
      accent,
      isDark ? 0.14 : 0.08,
    )!;
    final midTint = Color.lerp(
      scheme.surfaceContainer,
      accent,
      isDark ? 0.06 : 0.03,
    )!;
    final bottomTint = pageBg;
    final coverUrl = (playlist.playlist.coverUrl?.isNotEmpty == true)
        ? playlist.playlist.coverUrl!
        : (fallbackCoverUrl ?? '');
    final author = playlist.author?.trim() ?? '';
    final primaryFill = isDark ? Colors.white : accent;
    final primaryInk = isDark
        ? Colors.black
        : AppDesignTokens.onAccentOf(context);
    final secondaryFill = AppDesignTokens.fieldFillOf(context);
    final secondaryInk = AppDesignTokens.inkOf(context);

    return ClipRRect(
      key: const Key('playlist_info_sidebar_card'),
      borderRadius: BorderRadius.circular(AppRadius.xl),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [topTint, midTint, bottomTint],
            stops: const [0.0, 0.55, 1.0],
          ),
        ),
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            // 复刻官网封面色调柔和晕染背景：用静态 RepaintBoundary 缓存柔和模糊层，零滚动重绘开销。
            if (coverUrl.isNotEmpty)
              Positioned.fill(
                child: IgnorePointer(
                  child: RepaintBoundary(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Opacity(
                          opacity: isDark ? 0.34 : 0.16,
                          child: ImageFiltered(
                            imageFilter: ImageFilter.blur(
                              sigmaX: 48,
                              sigmaY: 48,
                            ),
                            child: AppCachedNetworkImage(
                              imageUrl: coverUrl,
                              fit: BoxFit.cover,
                              memCacheWidth: 160,
                              errorWidget: (_, _, _) => const SizedBox.shrink(),
                            ),
                          ),
                        ),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                pageBg.withValues(alpha: isDark ? 0.18 : 0.12),
                                pageBg.withValues(alpha: isDark ? 0.56 : 0.45),
                                pageBg,
                              ],
                              stops: const [0.0, 0.52, 1.0],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: coverUrl.isNotEmpty
                          ? AppCachedNetworkImage(
                              imageUrl: coverUrl,
                              fit: BoxFit.cover,
                              memCacheWidth: 720,
                              faceFocus: true,
                              errorWidget: (context, url, error) => ColoredBox(
                                color: AppDesignTokens.fieldFillOf(context),
                                child: Icon(
                                  Symbols.playlist_play_rounded,
                                  size: 48,
                                  color: AppDesignTokens.inkMutedOf(context),
                                ),
                              ),
                            )
                          : ColoredBox(
                              color: AppDesignTokens.fieldFillOf(context),
                              child: Icon(
                                Symbols.playlist_play_rounded,
                                size: 48,
                                color: AppDesignTokens.inkMutedOf(context),
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    playlist.playlist.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: AppDesignTokens.inkOf(context),
                    ),
                  ),
                  if (author.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        CircleAvatar(
                          radius: 12,
                          backgroundColor: secondaryFill,
                          child: Text(
                            author.characters.first,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: secondaryInk,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            l10n.playlistCreatedBy(author),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(
                                  color: AppDesignTokens.inkSubtleOf(context),
                                  fontWeight: FontWeight.w500,
                                ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    l10n.playlistStats(displayCount, playlist.viewCount ?? 0),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: AppDesignTokens.inkMutedOf(context),
                    ),
                  ),
                  if (playlist.description?.trim().isNotEmpty == true) ...[
                    const SizedBox(height: 12),
                    Text(
                      playlist.description!.trim(),
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppDesignTokens.inkSubtleOf(context),
                        height: 1.5,
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: PressScale(
                          child: FilledButton.icon(
                            key: const Key('playlist_play_all_button'),
                            onPressed: canPlayAll ? onPlayAll : null,
                            style: FilledButton.styleFrom(
                              backgroundColor: primaryFill,
                              foregroundColor: primaryInk,
                              minimumSize: const Size(0, 40),
                              shape: const StadiumBorder(),
                            ),
                            icon: const Icon(
                              Symbols.play_arrow_rounded,
                              size: 20,
                              fill: 1,
                            ),
                            label: Text(
                              l10n.playAll,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      PressScale(
                        child: IconButton(
                          key: const Key('playlist_edit_meta_button'),
                          tooltip: l10n.edit,
                          onPressed: canEditMeta ? onEditMeta : null,
                          style: IconButton.styleFrom(
                            backgroundColor: secondaryFill,
                            foregroundColor: secondaryInk,
                            minimumSize: const Size(40, 40),
                            fixedSize: const Size(40, 40),
                            shape: const CircleBorder(),
                          ),
                          icon: const Icon(Symbols.edit_rounded, size: 18),
                        ),
                      ),
                      const SizedBox(width: 8),
                      PressScale(
                        child: IconButton(
                          key: const Key('playlist_share_button'),
                          tooltip: _playlistTr(
                            context,
                            '复制链接',
                            '複製連結',
                            'Copy link',
                          ),
                          onPressed: onCopyShare,
                          style: IconButton.styleFrom(
                            backgroundColor: secondaryFill,
                            foregroundColor: secondaryInk,
                            minimumSize: const Size(40, 40),
                            fixedSize: const Size(40, 40),
                            shape: const CircleBorder(),
                          ),
                          icon: const Icon(Symbols.share_rounded, size: 18),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 官网同款播放清单右侧排序与编辑工具栏。
class _PlaylistToolbar extends StatelessWidget {
  const _PlaylistToolbar({
    required this.sort,
    required this.editing,
    required this.showBackButton,
    required this.showEditButton,
    required this.onBack,
    required this.onSelectSort,
    required this.onToggleEdit,
  });

  final String sort;
  final bool editing;
  final bool showBackButton;
  final bool showEditButton;
  final VoidCallback onBack;
  final ValueChanged<String> onSelectSort;
  final VoidCallback onToggleEdit;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final doneEditLabel = _playlistTr(context, '完成编辑', '完成編輯', 'Done');
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = AppDesignTokens.accentOf(context);
    final editFill = editing
        ? (isDark ? Colors.white : accent)
        : Colors.transparent;
    final editInk = editing
        ? (isDark ? Colors.black : AppDesignTokens.onAccentOf(context))
        : AppDesignTokens.inkSubtleOf(context);

    return Row(
      children: [
        if (showBackButton) ...[
          Tooltip(
            message: MaterialLocalizations.of(context).backButtonTooltip,
            waitDuration: AppMotion.tooltipDelay,
            child: PressScale(
              scale: 0.94,
              child: Material(
                color: AppDesignTokens.fieldFillOf(context),
                borderRadius: BorderRadius.circular(AppRadius.sm),
                child: InkWell(
                  key: const Key('playlist_back_button'),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  onTap: onBack,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Icon(
                      Symbols.arrow_back_rounded,
                      size: 18,
                      color: AppDesignTokens.inkOf(context),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final item in [
              ('latest', l10n.latest),
              ('popular', l10n.popular),
              ('oldest', l10n.oldest),
            ])
              _PlaylistSortPill(
                buttonKey: Key('playlist_sort_${item.$1}'),
                label: item.$2,
                selected: sort == item.$1,
                onTap: () => onSelectSort(item.$1),
              ),
          ],
        ),
        const Spacer(),
        if (showEditButton)
          PressScale(
            scale: 0.96,
            child: Material(
              color: editFill,
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: InkWell(
                key: const Key('playlist_edit_items_button'),
                borderRadius: BorderRadius.circular(AppRadius.sm),
                onTap: onToggleEdit,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    border: Border.all(
                      color: editing
                          ? editFill
                          : AppDesignTokens.strokeOf(context),
                    ),
                  ),
                  child: Text(
                    editing ? doneEditLabel : l10n.edit,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: editing ? FontWeight.w700 : FontWeight.w500,
                      color: editInk,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 播放清单排序块状切换按钮（与个人页排序按钮风格完全统一）。
class _PlaylistSortPill extends StatelessWidget {
  const _PlaylistSortPill({
    this.buttonKey,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final Key? buttonKey;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = AppDesignTokens.accentOf(context);
    final fill = selected
        ? (isDark ? Colors.white : accent)
        : AppDesignTokens.fieldFillOf(context);
    final ink = selected
        ? (isDark ? Colors.black : AppDesignTokens.onAccentOf(context))
        : AppDesignTokens.inkSubtleOf(context);
    return PressScale(
      scale: 0.96,
      child: Material(
        color: fill,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: InkWell(
          key: buttonKey,
          borderRadius: BorderRadius.circular(AppRadius.sm),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: ink,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 官网同款播放清单右侧横排影片条目：悬停柔和整行高亮、角标统计与编辑态单条移除。
class _PlaylistVideoRowTile extends StatefulWidget {
  const _PlaylistVideoRowTile({
    required this.video,
    required this.compact,
    required this.editing,
    required this.onTap,
    this.onRemove,
  });

  final FollowingVideo video;
  final bool compact;
  final bool editing;
  final VoidCallback onTap;
  final VoidCallback? onRemove;

  @override
  State<_PlaylistVideoRowTile> createState() => _PlaylistVideoRowTileState();
}

class _PlaylistVideoRowTileState extends State<_PlaylistVideoRowTile> {
  var _hovered = false;

  @override
  Widget build(BuildContext context) {
    final video = widget.video;
    final thumbWidth = widget.compact ? 140.0 : 216.0;
    final metaParts = <String>[
      if (video.genre?.trim().isNotEmpty == true) video.genre!.trim(),
      if (video.uploadTime?.trim().isNotEmpty == true) video.uploadTime!.trim(),
    ];
    final hasStats =
        (video.rating?.isNotEmpty == true) || (video.views?.isNotEmpty == true);
    final removeTooltip = _playlistTr(context, '移出播放清单', '移出播放清單', 'Remove');

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: motionDuration(context, AppMotion.brief),
        curve: AppMotion.standardCurve,
        decoration: BoxDecoration(
          color: _hovered
              ? AppDesignTokens.fieldFillOf(context)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: PressScale(
          scale: 0.99,
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadius.md),
            overlayColor: const WidgetStatePropertyAll(Colors.transparent),
            onTap: widget.editing ? null : widget.onTap,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: thumbWidth,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      child: AspectRatio(
                        aspectRatio: 16 / 9,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (video.coverUrl?.isNotEmpty == true)
                              AppCachedNetworkImage(
                                imageUrl: video.coverUrl!,
                                fit: BoxFit.cover,
                                memCacheWidth: 480,
                                faceFocus: true,
                                errorWidget: (_, _, _) => ColoredBox(
                                  color: AppDesignTokens.fieldFillOf(context),
                                ),
                              )
                            else
                              ColoredBox(
                                color: AppDesignTokens.fieldFillOf(context),
                              ),
                            if (video.duration?.isNotEmpty == true)
                              Positioned(
                                top: 4,
                                left: 4,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.72),
                                    borderRadius: BorderRadius.circular(
                                      AppRadius.xs,
                                    ),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 4,
                                    ),
                                    child: Text(
                                      video.duration!,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.white,
                                        height: 1.0,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            if (hasStats)
                              Positioned(
                                right: 4,
                                bottom: 4,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.72),
                                    borderRadius: BorderRadius.circular(
                                      AppRadius.xs,
                                    ),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (video.rating?.isNotEmpty == true) ...[
                                          const Icon(
                                            Symbols.thumb_up_rounded,
                                            size: 11,
                                            color: Colors.white,
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            video.rating!,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                              color: Colors.white,
                                              height: 1.0,
                                            ),
                                          ),
                                        ],
                                        if (video.rating?.isNotEmpty == true &&
                                            video.views?.isNotEmpty == true)
                                          const SizedBox(width: 8),
                                        if (video.views?.isNotEmpty == true)
                                          Text(
                                            video.views!,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w500,
                                              color: Colors.white,
                                              height: 1.0,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          video.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: AppDesignTokens.inkOf(context),
                          ),
                        ),
                        if (video.artistName?.trim().isNotEmpty == true) ...[
                          const SizedBox(height: 8),
                          Text(
                            video.artistName!.trim(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: AppDesignTokens.inkSubtleOf(context),
                                ),
                          ),
                        ],
                        if (metaParts.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            metaParts.join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: AppDesignTokens.inkMutedOf(context),
                                ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (widget.editing && widget.onRemove != null) ...[
                    const SizedBox(width: 8),
                    Tooltip(
                      message: removeTooltip,
                      waitDuration: AppMotion.tooltipDelay,
                      child: PressScale(
                        scale: 0.92,
                        child: IconButton(
                          key: Key(
                            'playlist_remove_${video.playlistItemId ?? video.videoCode}',
                          ),
                          onPressed: widget.onRemove,
                          style: IconButton.styleFrom(
                            backgroundColor: Colors.black.withValues(alpha: 0.72),
                            foregroundColor: Colors.white,
                            minimumSize: const Size(32, 32),
                            fixedSize: const Size(32, 32),
                            padding: EdgeInsets.zero,
                            shape: const CircleBorder(),
                          ),
                          icon: const Icon(Symbols.close_rounded, size: 16),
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

class _PlaylistEditDialog extends StatefulWidget {
  const _PlaylistEditDialog({required this.playlist});

  final PlaylistDetail playlist;

  @override
  State<_PlaylistEditDialog> createState() => _PlaylistEditDialogState();
}

class _PlaylistEditDialogState extends State<_PlaylistEditDialog> {
  late final _title = TextEditingController(
    text: widget.playlist.playlist.title,
  );
  late final _description = TextEditingController(
    text: widget.playlist.description ?? '',
  );
  var _delete = false;

  @override
  void initState() {
    super.initState();
    _title.addListener(_onTitleChanged);
  }

  void _onTitleChanged() => setState(() {});

  @override
  void dispose() {
    _title.removeListener(_onTitleChanged);
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AlertDialog(
      title: Text(l10n.edit),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _title,
            decoration: InputDecoration(labelText: l10n.name),
          ),
          TextField(
            controller: _description,
            minLines: 3,
            maxLines: 5,
            decoration: InputDecoration(labelText: l10n.description),
          ),
          Theme(
            data: Theme.of(context).copyWith(hoverColor: Colors.transparent),
            child: CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _delete,
              onChanged: (value) => setState(() => _delete = value ?? false),
              title: Text(l10n.deletePlaylist),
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
            onPressed: _title.text.trim().isEmpty
                ? null
                : () => Navigator.pop(context, (
                    _title.text.trim(),
                    _description.text.trim(),
                    _delete,
                  )),
            child: Text(l10n.confirm),
          ),
        ),
      ],
    );
  }
}

class _Videos extends StatelessWidget {
  const _Videos({required this.videos, required this.message});

  final List<FollowingVideo> videos;
  final String message;

  @override
  Widget build(BuildContext context) {
    if (videos.isEmpty)
      return Center(
        child: Text(message, style: Theme.of(context).textTheme.bodyLarge),
      );
    return VideoCardGrid(
      videos: videos.map(_videoCard).toList(growable: false),
      cardsPerRow: 4,
    );
  }
}

class _SelectableVideos extends ConsumerStatefulWidget {
  const _SelectableVideos({
    required this.videos,
    required this.emptyMessage,
    required this.remover,
  });

  final List<FollowingVideo> videos;
  final String emptyMessage;
  final Future<void> Function(WidgetRef ref, Set<String> videoCodes) remover;

  @override
  ConsumerState<_SelectableVideos> createState() => _SelectableVideosState();
}

class _SelectableVideosState extends ConsumerState<_SelectableVideos> {
  final _selected = <String>{};
  var _selectionMode = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Stack(
      children: [
        widget.videos.isEmpty
            ? Center(
                child: Text(
                  widget.emptyMessage,
                  style: TextStyle(
                    fontSize: 13,
                    color: AppDesignTokens.inkMutedOf(context),
                  ),
                ),
              )
            : VideoCardGrid(
                videos: widget.videos.map(_videoCard).toList(growable: false),
                cardsPerRow: 4,
                itemBuilder: (context, index, video, horizontal) {
                  final selected = _selected.contains(video.id);
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      DecoratedBox(
                        // 选中态用设计稿主色描一圈（与封面圆角同档），不铺底色。
                        decoration: selected
                            ? BoxDecoration(
                                border: Border.all(
                                  color: AppDesignTokens.accentOf(context),
                                  width: 2,
                                ),
                                borderRadius: BorderRadius.circular(
                                  videoCardRadius,
                                ),
                              )
                            : const BoxDecoration(),
                        child: VideoCardTile(
                          video: video,
                          horizontal: horizontal,
                          onTap: _selectionMode
                              ? () => _toggle(video.id)
                              : null,
                          onLongPress: () => _startSelection(video.id),
                        ),
                      ),
                      if (selected)
                        const Positioned(
                          top: 6,
                          right: 6,
                          child: _SelectionCheck(),
                        ),
                    ],
                  );
                },
              ),
        Positioned(
          right: 16,
          bottom: 16 + MediaQuery.paddingOf(context).bottom,
          child: FloatingActionButton(
            tooltip: _selectionMode ? l10n.delete : l10n.select,
            onPressed: _selectionMode
                ? (_selected.isEmpty ? _exitSelection : _deleteSelected)
                : _enterSelection,
            child: Icon(
              _selectionMode
                  ? Symbols.delete_rounded
                  : Symbols.checklist_rounded,
            ),
          ),
        ),
      ],
    );
  }

  void _toggle(String id) => setState(
    () => _selected.contains(id) ? _selected.remove(id) : _selected.add(id),
  );
  void _enterSelection() => setState(() => _selectionMode = true);
  void _startSelection(String id) => setState(() {
    _selectionMode = true;
    _selected.add(id);
  });
  void _exitSelection() => setState(() {
    _selectionMode = false;
    _selected.clear();
  });

  Future<void> _deleteSelected() async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.delete),
        content: Text(l10n.selectedItems(_selected.length)),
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
    if (confirmed != true || !mounted) return;
    await widget.remover(ref, _selected);
    if (mounted)
      setState(() {
        _selectionMode = false;
        _selected.clear();
      });
  }
}

VideoCard _videoCard(FollowingVideo video) => VideoCard(
  id: video.videoCode,
  title: video.title,
  coverUrl: video.coverUrl ?? '',
  artist: video.artistName,
  duration: video.duration,
  views: video.views,
  rating: video.rating,
  uploadTime: video.uploadTime,
);
