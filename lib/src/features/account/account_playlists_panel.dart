import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_dialog.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../core/loading_indicators.dart';
import '../../data/han1me_repository.dart';
import '../../data/local/library_repository.dart';
import '../../domain/models/account.dart';
import '../../domain/models/library.dart';
import '../library/library_page.dart';
import '../library/remote_library_controller.dart';
import '../settings/settings_controller.dart';
import '../shared/app_image_cache.dart';
import '../shared/app_toast.dart';
import '../shared/hover_zoom.dart';
import '../shared/press_scale.dart';

/// 个人主页「播放清单」内嵌页签面板。
///
/// 已登录时优先展示云端播放清单（支持多页加载、新建、编辑与删除，点击直接打开清单详情页）；
/// 未登录或远端不可用时自动退回本地播放清单，并支持页签栏的实时关键词搜索过滤。
class AccountPlaylistsPanel extends ConsumerStatefulWidget {
  const AccountPlaylistsPanel({
    super.key,
    required this.account,
    this.searchQuery = '',
  });

  final Account? account;
  final String searchQuery;

  @override
  ConsumerState<AccountPlaylistsPanel> createState() =>
      _AccountPlaylistsPanelState();
}

class _AccountPlaylistsPanelState extends ConsumerState<AccountPlaylistsPanel> {
  final List<Playlist> _extraPlaylists = <Playlist>[];
  int _loadedPage = 1;
  bool _loadingMore = false;
  String? _loadedUserId;
  int _requestToken = 0;

  String _tr(BuildContext context, String zh, String tw, String en) {
    final locale = Localizations.localeOf(context);
    if (locale.languageCode == 'en') return en;
    final isTw =
        locale.scriptCode == 'Hant' ||
        const {'TW', 'HK', 'MO'}.contains(locale.countryCode);
    return isTw ? tw : zh;
  }

  Future<void> _loadMore(String userId) async {
    if (_loadingMore) return;
    final token = ++_requestToken;
    final nextPage = _loadedPage + 1;
    setState(() => _loadingMore = true);
    try {
      final repo = ref.read(han1meRepositoryProvider);
      final settings = await ref.read(settingsProvider.future);
      final page = await repo.libraryTabPage(
        settings.resolvedBaseUrl,
        userId,
        'playlists',
        nextPage,
      );
      if (!mounted || token != _requestToken || _loadedUserId != userId) return;
      setState(() {
        final seen = _extraPlaylists.map((e) => e.id).toSet();
        for (final item in page.playlists) {
          if (seen.add(item.id)) _extraPlaylists.add(item);
        }
        _loadedPage = page.page;
        _loadingMore = false;
      });
    } catch (error) {
      if (!mounted || token != _requestToken || _loadedUserId != userId) return;
      setState(() => _loadingMore = false);
      showAppToast(
        context,
        AppLocalizations.of(context)!.loadFailed('$error'),
      );
    }
  }

  Future<void> _createPlaylist(String token) async {
    final result = await showAppDialog<(String, String)>(
      context: context,
      builder: (_) => const _PlaylistFormDialog(),
    );
    if (result == null || result.$1.isEmpty || !mounted) return;
    try {
      final repo = ref.read(han1meRepositoryProvider);
      final settings = await ref.read(settingsProvider.future);
      await repo.createPlaylist(
        settings.resolvedBaseUrl,
        token,
        '',
        result.$1,
        result.$2,
      );
      if (!mounted) return;
      ++_requestToken;
      setState(() {
        _extraPlaylists.clear();
        _loadedPage = 1;
        _loadingMore = false;
      });
      ref.invalidate(remoteLibraryProvider);
      showAppToast(
        context,
        _tr(context, '已创建播放清单', '已建立播放清單', 'Playlist created'),
        icon: Symbols.playlist_add_check_rounded,
      );
    } catch (error) {
      if (!mounted) return;
      showAppToast(
        context,
        AppLocalizations.of(context)!.loadFailed('$error'),
      );
    }
  }

  Future<void> _editPlaylist(Playlist playlist, String token) async {
    // 预拉原清单描述，避免仅修改标题时用空串覆写清空官网原描述。
    var initialDescription = '';
    try {
      final repo = ref.read(han1meRepositoryProvider);
      final settings = await ref.read(settingsProvider.future);
      final detail = await repo.playlist(
        settings.resolvedBaseUrl,
        playlist.id,
        'latest',
        page: 1,
      );
      initialDescription = detail.description ?? '';
    } catch (_) {}
    if (!mounted) return;
    final result = await showAppDialog<(String, String)>(
      context: context,
      builder: (_) => _PlaylistFormDialog(
        initialTitle: playlist.title,
        initialDescription: initialDescription,
        isEdit: true,
      ),
    );
    if (result == null || result.$1.isEmpty || !mounted) return;
    try {
      final repo = ref.read(han1meRepositoryProvider);
      final settings = await ref.read(settingsProvider.future);
      await repo.updatePlaylist(
        settings.resolvedBaseUrl,
        token,
        playlist.id,
        result.$1,
        result.$2,
        false,
      );
      if (!mounted) return;
      ++_requestToken;
      setState(() {
        _extraPlaylists.clear();
        _loadedPage = 1;
        _loadingMore = false;
      });
      ref.invalidate(remoteLibraryProvider);
      showAppToast(
        context,
        _tr(context, '播放清单已更新', '播放清單已更新', 'Playlist updated'),
        icon: Symbols.check_rounded,
      );
    } catch (error) {
      if (!mounted) return;
      showAppToast(
        context,
        AppLocalizations.of(context)!.loadFailed('$error'),
      );
    }
  }

  Future<void> _deletePlaylist(Playlist playlist, String token) async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.deletePlaylist),
        content: Text(l10n.deletePlaylistConfirmation(playlist.title)),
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
    try {
      final repo = ref.read(han1meRepositoryProvider);
      final settings = await ref.read(settingsProvider.future);
      await repo.deletePlaylist(
        settings.resolvedBaseUrl,
        token,
        playlist.id,
      );
      if (!mounted) return;
      setState(() {
        _extraPlaylists.removeWhere((item) => item.id == playlist.id);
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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final account = widget.account;
    final userId = account?.id;
    if (_loadedUserId != userId) {
      ++_requestToken;
      _loadedUserId = userId;
      _extraPlaylists.clear();
      _loadedPage = 1;
      _loadingMore = false;
    }

    final remoteAsync = userId?.isNotEmpty == true
        ? ref.watch(remoteLibraryProvider)
        : null;
    final remote = remoteAsync?.valueOrNull;
    final local = ref.watch(libraryProvider).valueOrNull;
    final isRemote = userId?.isNotEmpty == true && remote != null;
    final basePlaylists = isRemote
        ? remote.playlists
        : (local?.playlists ?? const <Playlist>[]);

    final merged = <Playlist>[...basePlaylists];
    final seen = basePlaylists.map((e) => e.id).toSet();
    for (final item in _extraPlaylists) {
      if (seen.add(item.id)) merged.add(item);
    }

    final needle = widget.searchQuery.trim().toLowerCase();
    final visible = needle.isEmpty
        ? merged
        : merged
              .where((item) => item.title.toLowerCase().contains(needle))
              .toList(growable: false);

    final token = remote?.csrfToken ?? account?.csrfToken;
    final hasMore =
        isRemote &&
        needle.isEmpty &&
        remote.hasMoreFor('playlists', _loadedPage);
    final loadingInitial =
        remoteAsync?.isLoading == true && merged.isEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isRemote && token != null && token.isNotEmpty) ...[
          Row(
            children: [
              Text(
                _tr(
                  context,
                  '共 ${visible.length} 个播放清单',
                  '共 ${visible.length} 個播放清單',
                  '${visible.length} playlists',
                ),
                style: TextStyle(
                  fontSize: 13,
                  color: AppDesignTokens.inkSubtleOf(context),
                ),
              ),
              const Spacer(),
              PressScale(
                child: OutlinedButton.icon(
                  onPressed: () => unawaited(_createPlaylist(token)),
                  icon: const Icon(Symbols.playlist_add_rounded, size: 16),
                  label: Text(l10n.newPlaylist),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        if (loadingInitial)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(child: M3EContainedLoadingIndicator()),
          )
        else if (visible.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Column(
              children: [
                Icon(
                  Symbols.playlist_play_rounded,
                  size: 32,
                  color: AppDesignTokens.inkMutedOf(context),
                ),
                const SizedBox(height: 8),
                Text(
                  needle.isNotEmpty
                      ? _tr(
                          context,
                          '没有匹配的播放清单',
                          '沒有符合的播放清單',
                          'No matching playlists',
                        )
                      : l10n.noPlaylists,
                  style: TextStyle(
                    fontSize: 13,
                    color: AppDesignTokens.inkSubtleOf(context),
                  ),
                ),
              ],
            ),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = AppResponsive.columnsFor(
                availableWidth: constraints.maxWidth,
                minCardWidth: 220,
                maxColumns: 6,
              );
              return GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: visible.length,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: 16,
                  mainAxisSpacing: 16,
                  childAspectRatio: 1.28,
                ),
                itemBuilder: (context, index) {
                  final playlist = visible[index];
                  return _AccountPlaylistCard(
                    playlist: playlist,
                    canManage: isRemote && token != null && token.isNotEmpty,
                    onTap: () => isRemote
                        ? unawaited(openRemotePlaylistPage(context, playlist))
                        : unawaited(showLocalPlaylistSheet(context, playlist)),
                    onEdit: token == null
                        ? null
                        : () => unawaited(_editPlaylist(playlist, token)),
                    onDelete: token == null
                        ? null
                        : () => unawaited(_deletePlaylist(playlist, token)),
                  );
                },
              );
            },
          ),
        if (hasMore || _loadingMore) ...[
          const SizedBox(height: 16),
          Center(
            child: _loadingMore
                ? const SizedBox.square(
                    dimension: 24,
                    child: M3EContainedLoadingIndicator(),
                  )
                : PressScale(
                    child: OutlinedButton(
                      onPressed: () => unawaited(_loadMore(userId!)),
                      child: Text(_tr(context, '加载更多', '載入更多', 'Load more')),
                    ),
                  ),
          ),
        ],
      ],
    );
  }
}

class _AccountPlaylistCard extends StatelessWidget {
  const _AccountPlaylistCard({
    required this.playlist,
    required this.canManage,
    required this.onTap,
    this.onEdit,
    this.onDelete,
  });

  final Playlist playlist;
  final bool canManage;
  final VoidCallback onTap;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    final isTw =
        Localizations.localeOf(context).scriptCode == 'Hant' ||
        const {'TW', 'HK', 'MO'}.contains(
          Localizations.localeOf(context).countryCode,
        );
    final editLabel = isEn ? 'Edit playlist' : (isTw ? '編輯播放清單' : '编辑播放清单');
    return CardHover(
      builder: (context, hovered) => DecoratedBox(
        decoration: BoxDecoration(
          color: AppDesignTokens.surfaceOf(context),
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: AppDesignTokens.strokeOf(context)),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          child: Material(
            type: MaterialType.transparency,
            child: PressScale(
              child: InkWell(
                onTap: onTap,
                hoverColor: Colors.transparent,
                highlightColor: Colors.transparent,
                splashColor: Colors.transparent,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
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
                                      errorWidget: (context, url, error) =>
                                          ColoredBox(
                                            color: AppDesignTokens.fieldFillOf(
                                              context,
                                            ),
                                            child: Icon(
                                              Symbols.playlist_play_rounded,
                                              size: 36,
                                              color: AppDesignTokens.inkMutedOf(
                                                context,
                                              ),
                                            ),
                                          ),
                                    ),
                                  )
                                : ColoredBox(
                                    color: AppDesignTokens.fieldFillOf(context),
                                    child: Icon(
                                      Symbols.playlist_play_rounded,
                                      size: 36,
                                      color: AppDesignTokens.inkMutedOf(
                                        context,
                                      ),
                                    ),
                                  ),
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  playlist.title,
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
                                  l10n.videoCount(playlist.count),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: AppDesignTokens.accentOf(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (canManage)
                            PopupMenuButton<String>(
                              tooltip: MaterialLocalizations.of(
                                context,
                              ).popupMenuLabel,
                              icon: Icon(
                                Symbols.more_vert_rounded,
                                size: 18,
                                color: AppDesignTokens.inkSubtleOf(context),
                              ),
                              onSelected: (value) {
                                if (value == 'edit') onEdit?.call();
                                if (value == 'delete') onDelete?.call();
                              },
                              itemBuilder: (_) => [
                                PopupMenuItem<String>(
                                  value: 'edit',
                                  child: Text(editLabel),
                                ),
                                PopupMenuItem<String>(
                                  value: 'delete',
                                  child: Text(l10n.deletePlaylist),
                                ),
                              ],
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
    );
  }
}

class _PlaylistFormDialog extends StatefulWidget {
  const _PlaylistFormDialog({
    this.initialTitle = '',
    this.initialDescription = '',
    this.isEdit = false,
  });

  final String initialTitle;
  final String initialDescription;
  final bool isEdit;

  @override
  State<_PlaylistFormDialog> createState() => _PlaylistFormDialogState();
}

class _PlaylistFormDialogState extends State<_PlaylistFormDialog> {
  late final TextEditingController _title = TextEditingController(
    text: widget.initialTitle,
  );
  late final TextEditingController _description = TextEditingController(
    text: widget.initialDescription,
  );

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
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    final isTw =
        Localizations.localeOf(context).scriptCode == 'Hant' ||
        const {'TW', 'HK', 'MO'}.contains(
          Localizations.localeOf(context).countryCode,
        );
    final editTitle = isEn ? 'Edit Playlist' : (isTw ? '編輯播放清單' : '编辑播放清单');
    final saveLabel = isEn ? 'Save' : (isTw ? '儲存' : '保存');
    return AlertDialog(
      title: Text(widget.isEdit ? editTitle : l10n.newPlaylist),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _title,
            autofocus: true,
            decoration: InputDecoration(labelText: l10n.name),
          ),
          const SizedBox(height: 8),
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
          enabled: _title.text.trim().isNotEmpty,
          child: FilledButton(
            onPressed: _title.text.trim().isEmpty
                ? null
                : () => Navigator.pop(context, (
                    _title.text.trim(),
                    _description.text.trim(),
                  )),
            child: Text(widget.isEdit ? saveLabel : l10n.create),
          ),
        ),
      ],
    );
  }
}
