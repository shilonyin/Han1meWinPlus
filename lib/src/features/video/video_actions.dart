import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/floating_toolbar.dart';
import 'package:share_plus/share_plus.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../../core/app_radius.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_responsive.dart';
import '../../core/video_player_shutdown.dart';
import '../../data/han1me_repository.dart';
import '../../data/local/cached_video_lookup.dart';
import '../../data/local/download_requests.dart';
import '../../data/local/download_repository.dart';
import '../../data/local/library_repository.dart';
import '../../domain/models/download.dart';
import '../../domain/models/library.dart';
import '../../domain/models/video.dart';
import '../../domain/series_name.dart';
import '../account/account_controller.dart';
import '../library/remote_library_controller.dart';
import '../settings/settings_controller.dart';
import '../shared/app_toast.dart';
import '../shared/motion_widgets.dart';
import '../shared/press_scale.dart';
import 'download_picker_sheet.dart';
import 'download_queue.dart';
import 'play_window.dart';
import 'video_controller.dart';
import '../../core/app_dialog.dart';

/// 动作的稳定标识。
///
/// 调用方要按语义取某个动作时按它匹配。
/// 曾经靠 label 字符串匹配（「收藏」「订阅」「下载」），切到英文或繁体界面就取不到。
enum VideoActionKind { playlist, favorite, download, share, dislike }

/// 一个操作项（图标 / 文案 / 回调），悬浮工具条和侧栏操作排都用它
class VideoAction {
  const VideoAction(
    this.kind,
    this.icon,
    this.label,
    this.onPressed, {
    this.filled = false,
  });

  final VideoActionKind kind;
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  /// 已生效的操作（比如已收藏）画成实心，和未生效的描边态区分开。
  final bool filled;
}

/// 播放页侧栏里的操作排（图标在上、文案在下一排平铺）
class VideoActionRow extends ConsumerWidget {
  const VideoActionRow({super.key, required this.video});

  final VideoDetail video;

  // 恢复 v1.1.28（上个发布版本）的播放页侧栏操作排：**图标在上、文字在下的等宽平铺**，
  // 收藏 / 下载 / 分享等各占一等分。d4acbed 之后被改成了「加入清单大按钮 + 3 方块」的
  // v6 稿样式，和上个发布版本不一致。
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final actions = videoActionsFor(context, ref, video);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (video.versions.length > 1)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: VideoVersionChips(video: video, compact: true),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
          child: Row(
            children: [
              for (final action in actions)
                Expanded(
                  child: PressScale(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                      onTap: action.onPressed,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            PulseOnChange(
                              active: action.filled,
                              peakScale: 1.10,
                              child: Icon(
                                action.icon,
                                size: 18,
                                color: action.onPressed == null
                                    ? theme.colorScheme.outline
                                    : action.filled
                                    ? AppDesignTokens.accentOf(context)
                                    : theme.colorScheme.onSurface,
                                fill: action.filled ? 1 : 0,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              action.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class VideoActionBar extends ConsumerWidget {
  const VideoActionBar({super.key, required this.video, this.vertical = false});

  final VideoDetail video;
  final bool vertical;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final actions = [
      for (final action in videoActionsFor(context, ref, video))
        PressScale(
          child: IconButton(
            tooltip: action.label,
            icon: Icon(action.icon),
            onPressed: action.onPressed,
          ),
        ),
    ];
    return vertical
        ? M3EVerticalFloatingToolbar(
            expanded: true,
            content: Column(mainAxisSize: MainAxisSize.min, children: actions),
          )
        : M3EHorizontalFloatingToolbar(
            expanded: true,
            content: Row(mainAxisSize: MainAxisSize.min, children: actions),
          );
  }
}

/// 收藏 / 稍后看 / 下载 / 分享这几个操作
/// 详情页可用的动作（加入清单 / 收藏 / 下载 / 分享）。
///
/// 公开出来是为了让右栏顶部那三个圆形图标也能复用同一组动作，
/// 而不是另写一套"看着能点、点下去没反应"的装饰。
List<VideoAction> videoActionsFor(
  BuildContext context,
  WidgetRef ref,
  VideoDetail video,
) {
  final library = ref.watch(libraryProvider).value ?? const LibraryState();
  final account = ref.watch(accountProvider).valueOrNull;
  final remote = watchCachedRemoteLibrary(ref, account?.id);
  final inWatchLater = (remote?.watchLater ?? library.watchLater).any(
    (item) => item.videoCode == video.id,
  );
  final persistedFavorite = (remote?.favorites ?? library.favorites).any(
    (item) => item.videoCode == video.id,
  );
  final inFavorites =
      ref.watch(favoriteOverrideProvider(video.id)) ?? persistedFavorite;
  final disliked = ref.watch(dislikeOverrideProvider(video.id)) ?? false;
  final l10n = AppLocalizations.of(context)!;
  final isEn = Localizations.localeOf(context).languageCode == 'en';
  final isTw =
      Localizations.localeOf(context).scriptCode == 'Hant' ||
      const {'TW', 'HK', 'MO'}.contains(
        Localizations.localeOf(context).countryCode,
      );
  final dislikeLabel = isEn ? 'Dislike' : (isTw ? '倒讚' : '点踩');
  return [
    VideoAction(
      VideoActionKind.playlist,
      inWatchLater
          ? Symbols.playlist_add_check_rounded
          : Symbols.playlist_add_rounded,
      l10n.addToPlaylist,
      () => account == null
          ? _pickLocalPlaylist(context, ref, video, library)
          : _pickPlaylist(
              context,
              ref,
              video,
              video.csrfToken ?? remote?.csrfToken ?? account.csrfToken,
              remote,
            ),
    ),
    VideoAction(
      VideoActionKind.favorite,
      Symbols.favorite_rounded,
      l10n.favorite,
      () => _toggleFavorite(
        ref,
        video,
        account == null ? null : video.csrfToken ?? account.csrfToken,
        account == null ? null : video.currentUserId ?? account.id,
        !inFavorites,
      ),
      filled: inFavorites,
    ),
    if (account != null)
      VideoAction(
        VideoActionKind.dislike,
        Symbols.thumb_down_rounded,
        dislikeLabel,
        () => _toggleDislike(
          ref,
          video,
          video.csrfToken ?? remote?.csrfToken ?? account.csrfToken,
          video.currentUserId ?? account.id,
          !disliked,
        ),
        filled: disliked,
      ),
    VideoAction(
      VideoActionKind.download,
      Symbols.download_rounded,
      l10n.download,
      video.sources.any((item) => !_isStreamPlaylist(item))
          ? () => _showDownloadPicker(context, ref, video)
          : null,
    ),
    VideoAction(
      VideoActionKind.share,
      Symbols.share_rounded,
      l10n.share,
      () {
        final baseUrl =
            ref.read(settingsProvider).valueOrNull?.resolvedBaseUrl ??
            'https://hanime1.me';
        final url = '$baseUrl/watch?v=${video.id}';
        Clipboard.setData(ClipboardData(text: url));
        final isEn = Localizations.localeOf(context).languageCode == 'en';
        showAppToast(
          context,
          isEn ? 'Link copied: $url' : '已复制视频链接：$url',
          icon: Symbols.link_rounded,
        );
        Share.share('${video.title}\n$url', subject: video.title);
      },
    ),
  ];
}

Future<void> _toggleFavorite(
  WidgetRef ref,
  VideoDetail video,
  String? token,
  String? userId,
  bool enabled,
) async {
  // 在首个 await 前捕获 notifier 与依赖，避免请求返回前退出详情页后访问已销毁 WidgetRef 抛 StateError。
  final overrideNotifier = ref.read(favoriteOverrideProvider(video.id).notifier);
  final dislikeNotifier = ref.read(dislikeOverrideProvider(video.id).notifier);
  final libraryNotifier = ref.read(libraryProvider.notifier);
  final repository = ref.read(han1meRepositoryProvider);
  final settingsFuture = ref.read(settingsProvider.future);
  overrideNotifier.state = enabled;
  if (enabled) dislikeNotifier.state = false;
  try {
    if (token == null || userId == null) {
      await libraryNotifier.setFavorite(video, enabled);
      return;
    }
    final settings = await settingsFuture;
    await repository.setFavorite(
      settings.resolvedBaseUrl,
      token,
      userId,
      video.id,
      enabled,
    );
    if (ref.context.mounted) {
      ref.invalidate(remoteLibraryProvider);
    }
  } catch (_) {
    try {
      overrideNotifier.state = !enabled;
    } catch (_) {}
  }
}

Future<void> _toggleDislike(
  WidgetRef ref,
  VideoDetail video,
  String? token,
  String? userId,
  bool enabled,
) async {
  if (token == null || userId == null) return;
  final dislikeNotifier = ref.read(dislikeOverrideProvider(video.id).notifier);
  final favoriteNotifier = ref.read(favoriteOverrideProvider(video.id).notifier);
  final repository = ref.read(han1meRepositoryProvider);
  final settingsFuture = ref.read(settingsProvider.future);
  dislikeNotifier.state = enabled;
  if (enabled) favoriteNotifier.state = false;
  try {
    final settings = await settingsFuture;
    await repository.setVideoDislike(
      settings.resolvedBaseUrl,
      token,
      userId,
      video.id,
      enabled,
    );
  } catch (_) {
    try {
      dislikeNotifier.state = !enabled;
    } catch (_) {}
  }
}

/// 多版本影片切换胶囊条（详情 Hero 与播放侧栏共用）。
class VideoVersionChips extends ConsumerWidget {
  const VideoVersionChips({
    super.key,
    required this.video,
    this.compact = false,
  });

  final VideoDetail video;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (video.versions.length < 2) return const SizedBox.shrink();
    final selectedKey = ref.watch(videoVersionProvider(video.id));
    final activeKey = selectedKey.isNotEmpty
        ? selectedKey
        : (video.activeVersionKey ?? video.versions.first.key);
    final accent = AppDesignTokens.accentOf(context);
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    final heading = isEn ? 'Version' : '影片版本';
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Symbols.layers_rounded,
              size: 16,
              color: AppDesignTokens.inkSubtleOf(context),
            ),
            const SizedBox(width: 4),
            Text(
              heading,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppDesignTokens.inkSubtleOf(context),
              ),
            ),
          ],
        ),
        for (final version in video.versions)
          _VersionChip(
            label: version.label,
            selected: version.key == activeKey,
            accent: accent,
            compact: compact,
            onTap: () {
              if (version.key == activeKey) return;
              ref.read(videoVersionProvider(video.id).notifier).state =
                  version.key;
            },
          ),
      ],
    );
  }
}

class _VersionChip extends StatelessWidget {
  const _VersionChip({
    required this.label,
    required this.selected,
    required this.accent,
    required this.compact,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color accent;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fill = selected
        ? accent.withValues(alpha: 0.16)
        : AppDesignTokens.fieldFillOf(context);
    final borderColor = selected ? accent : AppDesignTokens.dividerOf(context);
    return PressScale(
      scale: 0.96,
      child: Material(
        color: fill,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.pill),
          onTap: onTap,
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 10 : 12,
              vertical: compact ? 4 : 6,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.pill),
              border: Border.all(color: borderColor),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? accent : AppDesignTokens.inkOf(context),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _pickLocalPlaylist(
  BuildContext context,
  WidgetRef ref,
  VideoDetail video,
  LibraryState library,
) async {
  final selected = await _choosePlaylist(
    context,
    library.playlists,
    '__watch_later__',
  );
  if (selected == null || !context.mounted) return;
  final controller = ref.read(libraryProvider.notifier);
  if (selected == '__watch_later__') {
    await controller.setWatchLater(video, true);
    return;
  }
  if (selected != '__create__') {
    await controller.saveToPlaylist(video, selected);
    return;
  }
  if (!context.mounted) return;
  final result = await _newPlaylist(context, remote: false);
  if (result == null || !context.mounted) return;
  await controller.createPlaylist(video, result.$1);
}

Future<void> _pickPlaylist(
  BuildContext context,
  WidgetRef ref,
  VideoDetail video,
  String? token,
  RemoteLibrary? library,
) async {
  var resolvedLibrary = library;
  if (resolvedLibrary == null) {
    try {
      resolvedLibrary = await ref.read(remoteLibraryProvider.future);
    } catch (_) {
      resolvedLibrary = null;
    }
    if (!context.mounted) return;
  }
  final effectiveToken = token ?? resolvedLibrary?.csrfToken;
  if (effectiveToken == null) return;
  final selected = await _choosePlaylist(
    context,
    resolvedLibrary?.playlists ?? const <Playlist>[],
    'save',
  );
  if (selected == null || !context.mounted) return;
  final settings = await ref.read(settingsProvider.future);
  if (!context.mounted) return;
  if (selected == '__create__') {
    final result = await _newPlaylist(context, remote: true);
    if (result == null || !context.mounted) return;
    await ref
        .read(han1meRepositoryProvider)
        .createPlaylist(
          settings.resolvedBaseUrl,
          effectiveToken,
          video.id,
          result.$1,
          result.$2,
        );
  } else {
    await ref
        .read(han1meRepositoryProvider)
        .saveToPlaylist(
          settings.resolvedBaseUrl,
          effectiveToken,
          selected,
          video.id,
          true,
        );
  }
  if (context.mounted) {
    ref.invalidate(remoteLibraryProvider);
  }
}

/// HLS/播放列表源不能当成普通文件下载（那只会存到一个清单），下载入口只对渐进式片源开放。
bool _isStreamPlaylist(VideoSource source) => isStreamPlaylistSource(source);

Future<void> _showDownloadPicker(
  BuildContext context,
  WidgetRef ref,
  VideoDetail video,
) async {
  final downloadable = video.sources
      .where((item) => !_isStreamPlaylist(item))
      .toList(growable: false);
  if (downloadable.isEmpty) return;
  final settings = await ref.read(settingsProvider.future);
  if (!context.mounted) return;
  // 播放窗口只读索引。在另一个进程创建下载控制器会让两边互相覆盖任务。
  final downloads = isPlayWindowProcess
      ? await loadDownloadStateFromDisk()
      : await ref.read(downloadProvider.future);
  if (!context.mounted) return;
  final groups = downloads?.groups ?? const <DownloadGroup>[];
  Set<String> completedIds(DownloadState? snapshot) => {
    for (final task in snapshot?.tasks ?? const <DownloadTask>[])
      if (task.status == DownloadStatus.completed) task.videoCode,
  };
  final cachedIds = completedIds(downloads);
  final seen = {video.id};
  final episodes = <VideoCard>[
    VideoCard(id: video.id, title: video.title, coverUrl: video.coverUrl ?? ''),
    ...video.playlist.where((item) => item.id.isNotEmpty && seen.add(item.id)),
  ];

  final seriesName = inferSeriesName(video.title);
  final suggested = suggestGroupName(
    title: video.title,
    seriesName: seriesName,
    useSeriesName: settings.groupNameFromSeries,
  );

  // 弹窗本体与遮罩配置都在 showDownloadPickerSheet 里（透明遮罩，
  // 不要改回 showModalBottomSheet —— 那会多出一层铺满中间的底板）。
  final picked = await showDownloadPickerSheet(
    context,
    sources: downloadable,
    episodes: episodes,
    currentId: video.id,
    suggestedGroupName: suggested,
    initialAutoGroup: settings.autoGroupDownloads,
    initialNameFromSeries: settings.groupNameFromSeries,
    initialTraditional: settings.groupNameTraditional,
    groupNames: {
      for (final group in groups)
        if (group.id != 'default') group.name,
    },
    cachedIds: cachedIds,
    readCachedIds: () async {
      final latest = isPlayWindowProcess
          ? await loadDownloadStateFromDisk()
          : ref.read(downloadProvider).valueOrNull;
      return latest == null ? cachedIds : completedIds(latest);
    },
  );
  if (picked == null) return;

  // 独立播放窗口里的两个按钮都**不**在本进程执行：
  //
  // 下载调度器（DownloadController）持有内存状态并写回 download_store.json，而播放
  // 窗口是另一个进程。以前在这里就地建任务，结果是「下载内容只出现在点它的那个
  // 窗口」——主窗口的进度页签永远是空的，反过来也一样。所以这里只把意图投进信箱，
  // 由主窗口取走执行（见 download_requests.dart 与 download_queue.dart）。
  if (isPlayWindowProcess) {
    await postDownloadRequest(
      DownloadRequest(
        kind: picked.openDownloads
            ? DownloadRequestKind.openDownloads
            : DownloadRequestKind.download,
        episodes: picked.openDownloads
            ? const []
            : episodes
                  .where((episode) => picked.episodeIds.contains(episode.id))
                  .toList(growable: false),
        quality: picked.source.quality,
        groupName: picked.groupName,
        // 同系列的旧任务也要一并归组，所以要带上整个 playlist 的 id。
        seriesIds: video.playlist
            .map((item) => item.id)
            .toList(growable: false),
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    if (!context.mounted) return;
    showAppToast(
      context,
      AppLocalizations.of(context)!.downloadHandedToMainWindow,
      icon: Symbols.download_rounded,
    );
    return;
  }

  // 「我的下载」：去看已经下好的东西，不创建任务。
  //
  // 两个要点：
  // 1. 用 **push 而不是 go** —— `go('/cache')` 会把整条路由栈换成缓存分支，
  //    视频页被直接销毁，用户回不去、只能重新点开视频从头播。push 保留当前栈，
  //    返回键就能回到正在看的这一集。
  // 2. 先把播放中的视频**暂停**：视频页仍在栈里、播放器还活着，不暂停就会在
  //    缓存页后台继续出声（用户听到的"没暂停还在播放声音"就是这么来的）。
  if (picked.openDownloads) {
    await VideoPlayerShutdown.pauseAll();
    // 走挂根导航器的 /downloads（不是 shell 分支里的 /cache）：
    // push 进来 + 返回能回到当前这一集，见 app_router.dart 里的说明。
    if (context.mounted) await context.push('/downloads');
    return;
  }

  if (!context.mounted) return;
  final result = await enqueueDownloads(
    ref,
    episodes: episodes
        .where((episode) => picked.episodeIds.contains(episode.id))
        .toList(growable: false),
    quality: picked.source.quality,
    groupName: picked.groupName,
    seriesIds: {
      ...video.playlist.map((item) => item.id),
      ...episodes.map((episode) => episode.id),
    },
    currentDetail: video,
  );

  if (!context.mounted) return;
  final l10n = AppLocalizations.of(context)!;
  final message = result.failed == 0
      ? l10n.addedToDownloadQueue
      : '${l10n.addedToDownloadQueue} · ${l10n.downloadPartialFailed(result.failed)}';
  showAppToast(
    context,
    result.added == 0 ? l10n.downloadPartialFailed(result.failed) : message,
    icon: result.added == 0
        ? Symbols.error_rounded
        : Symbols.download_rounded,
  );
}

Future<String?> _choosePlaylist(
  BuildContext context,
  List<Playlist> lists,
  String laterId,
) => showAppSheet<String>(
  context: context,
  builder: (context) {
    final l = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    Widget row(String title, IconData icon, String id, {String? count}) =>
        PressScale(
          scale: .99,
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            leading: Icon(icon, size: 20, color: scheme.onSurfaceVariant),
            title: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: scheme.onSurface, fontSize: 14),
            ),
            trailing: count == null
                ? null
                : Text(
                    count,
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
            onTap: () => Navigator.pop(context, id),
          ),
        );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  l.addToPlaylist,
                  style: Theme.of(
                    context,
                  ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              PressScale(
                child: IconButton(
                  tooltip: l.close,
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(
                    Symbols.close_rounded,
                    color: scheme.onSurfaceVariant,
                    size: 20,
                  ),
                ),
              ),
            ],
          ),
        ),
        Flexible(
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: lists.length + 1,
            itemBuilder: (context, index) {
              if (index == 0)
                return row(l.watchLater, Symbols.watch_later_rounded, laterId);
              final item = lists[index - 1];
              return row(
                item.title,
                Symbols.playlist_play_rounded,
                item.id,
                count: l.videoCount(item.count),
              );
            },
          ),
        ),
        const Divider(height: 1),
        row(l.newPlaylist, Symbols.add_rounded, '__create__'),
      ],
    );
  },
);

Future<(String, String)?> _newPlaylist(
  BuildContext context, {
  required bool remote,
}) => showAppDialog<(String, String)>(
  context: context,
  builder: (_) => _PlaylistEditorDialog(remote: remote),
);

class _PlaylistEditorDialog extends StatefulWidget {
  const _PlaylistEditorDialog({required this.remote});
  final bool remote;

  @override
  State<_PlaylistEditorDialog> createState() => _PlaylistEditorDialogState();
}

class _PlaylistEditorDialogState extends State<_PlaylistEditorDialog> {
  final _title = TextEditingController();
  final _description = TextEditingController();

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  void _save() {
    final name = _title.text.trim();
    if (name.isNotEmpty)
      Navigator.pop(context, (name, _description.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    InputDecoration field(String label) => InputDecoration(
      labelText: label,
      filled: true,
      fillColor: AppDesignTokens.fieldFillOf(context),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        borderSide: BorderSide(color: AppDesignTokens.strokeOf(context)),
      ),
    );
    return AlertDialog(
      scrollable: true,
      title: Text(l.newPlaylist),
      content: SizedBox(
        width: AppResponsive.scaled(context, 384),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _title,
              autofocus: true,
              decoration: field(l.name),
              onChanged: (_) => setState(() {}),
              textInputAction: widget.remote
                  ? TextInputAction.next
                  : TextInputAction.done,
              onSubmitted: widget.remote ? null : (_) => _save(),
            ),
            if (widget.remote) ...[
              const SizedBox(height: 16),
              TextField(
                controller: _description,
                minLines: 2,
                maxLines: 4,
                decoration: field(l.description),
              ),
            ],
          ],
        ),
      ),
      actions: [
        PressScale(
          child: TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.cancel),
          ),
        ),
        PressScale(
          child: FilledButton(
            onPressed: _title.text.trim().isEmpty ? null : _save,
            child: Text(l.create),
          ),
        ),
      ],
    );
  }
}
