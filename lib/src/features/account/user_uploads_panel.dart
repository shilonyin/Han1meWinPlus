import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../core/loading_indicators.dart';
import '../../data/han1me_repository.dart';
import '../../domain/models/video.dart';
import '../author/author_controller.dart';
import '../settings/settings_controller.dart';
import '../shared/app_toast.dart';
import '../shared/press_scale.dart';
import '../shared/video_card.dart';

String _uploadsTr(BuildContext context, String zh, String tw, String en) {
  final locale = Localizations.localeOf(context);
  if (locale.languageCode == 'en') return en;
  final isTw =
      locale.scriptCode == 'Hant' ||
      const {'TW', 'HK', 'MO'}.contains(locale.countryCode);
  return isTw ? tw : zh;
}

/// 个人主页「上传的视频」内嵌页签面板。
///
/// 对接 `/user/<id>/uploaded`，支持按最新/热门排序、分页加载更多、关键词实时过滤，
/// 并提供直达官网上传页面的快捷入口。
class UserUploadsPanel extends ConsumerStatefulWidget {
  const UserUploadsPanel({
    super.key,
    required this.userId,
    this.searchQuery = '',
  });

  final String? userId;
  final String searchQuery;

  @override
  ConsumerState<UserUploadsPanel> createState() => _UserUploadsPanelState();
}

class _UserUploadsPanelState extends ConsumerState<UserUploadsPanel> {
  String _sort = authorSortLatest;
  final List<VideoCard> _items = <VideoCard>[];
  int _page = 1;
  int _totalPages = 1;
  bool _loading = false;
  bool _loadingMore = false;
  Object? _error;
  int _requestToken = 0;

  @override
  void initState() {
    super.initState();
    if (widget.userId?.isNotEmpty == true) {
      Future.microtask(() => _load(reset: true));
    }
  }

  @override
  void didUpdateWidget(covariant UserUploadsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId) {
      if (widget.userId?.isNotEmpty == true) {
        unawaited(_load(reset: true));
      } else {
        ++_requestToken;
        setState(() {
          _items.clear();
          _page = 1;
          _totalPages = 1;
          _loading = false;
          _loadingMore = false;
          _error = null;
        });
      }
    }
  }

  Future<void> _load({required bool reset}) async {
    final userId = widget.userId;
    if (userId == null || userId.isEmpty) return;
    if (!reset && (_loadingMore || _page >= _totalPages)) return;
    final token = ++_requestToken;
    final targetPage = reset ? 1 : _page + 1;
    if (reset) {
      setState(() {
        _loading = true;
        _loadingMore = false;
        _error = null;
      });
    } else {
      setState(() => _loadingMore = true);
    }
    try {
      final repo = ref.read(han1meRepositoryProvider);
      final settings = await ref.read(settingsProvider.future);
      final response = await repo.userUploads(
        baseUrl: settings.resolvedBaseUrl,
        artistId: userId,
        sort: _sort,
        page: targetPage,
      );
      if (!mounted || token != _requestToken) return;
      setState(() {
        if (reset) _items.clear();
        final seen = _items.map((e) => e.id).toSet();
        for (final item in response.result.items) {
          if (seen.add(item.id)) _items.add(item);
        }
        _page = response.result.page;
        _totalPages = response.result.totalPages;
        _loading = false;
        _loadingMore = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted || token != _requestToken) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        if (reset) _error = error;
      });
      if (!reset) {
        showAppToast(
          context,
          AppLocalizations.of(context)!.loadFailed('$error'),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final userId = widget.userId;
    if (userId == null || userId.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Center(
          child: Text(
            _uploadsTr(
              context,
              '登录后可查看您上传的视频',
              '登入後可檢視您上傳的影片',
              'Sign in to view your uploaded videos',
            ),
            style: TextStyle(
              fontSize: 13,
              color: AppDesignTokens.inkSubtleOf(context),
            ),
          ),
        ),
      );
    }

    final accent = AppDesignTokens.accentOf(context);
    final needle = widget.searchQuery.trim().toLowerCase();
    final visible = needle.isEmpty
        ? _items
        : _items
              .where(
                (item) =>
                    item.title.toLowerCase().contains(needle) ||
                    (item.artist?.toLowerCase().contains(needle) ?? false),
              )
              .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _UploadsSortChip(
                  label: _uploadsTr(context, '最新发布', '最新發布', 'Latest'),
                  selected: _sort == authorSortLatest,
                  accent: accent,
                  onTap: () {
                    if (_sort == authorSortLatest) return;
                    setState(() => _sort = authorSortLatest);
                    unawaited(_load(reset: true));
                  },
                ),
                _UploadsSortChip(
                  label: _uploadsTr(context, '最多播放', '最多播放', 'Popular'),
                  selected: _sort == authorSortPopular,
                  accent: accent,
                  onTap: () {
                    if (_sort == authorSortPopular) return;
                    setState(() => _sort = authorSortPopular);
                    unawaited(_load(reset: true));
                  },
                ),
              ],
            ),
            const Spacer(),
            PressScale(
              child: OutlinedButton.icon(
                onPressed: () => context.push('/account/upload'),
                icon: const Icon(Symbols.upload_rounded, size: 16),
                label: Text(_uploadsTr(context, '上传视频', '上傳影片', 'Upload')),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(child: M3EContainedLoadingIndicator()),
          )
        else if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Column(
              children: [
                Text(
                  l10n.loadFailed('$_error'),
                  style: TextStyle(
                    fontSize: 13,
                    color: AppDesignTokens.inkSubtleOf(context),
                  ),
                ),
                const SizedBox(height: 12),
                PressScale(
                  child: FilledButton(
                    onPressed: () => unawaited(_load(reset: true)),
                    child: Text(l10n.retry),
                  ),
                ),
              ],
            ),
          )
        else if (visible.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Column(
              children: [
                Icon(
                  Symbols.video_library_rounded,
                  size: 32,
                  color: AppDesignTokens.inkMutedOf(context),
                ),
                const SizedBox(height: 8),
                Text(
                  needle.isNotEmpty
                      ? _uploadsTr(
                          context,
                          '没有匹配的上传视频',
                          '沒有符合的上傳影片',
                          'No matching uploaded videos',
                        )
                      : _uploadsTr(
                          context,
                          '暂无上传的视频',
                          '暫無上傳的影片',
                          'No uploaded videos yet',
                        ),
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
                minCardWidth: 240,
                maxColumns: 8,
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  VideoCardGrid(
                    videos: visible,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    usePageGutter: false,
                    cardsPerRow: columns,
                    itemBuilder: (context, index, video, horizontal) =>
                        VideoCardTile(video: video, horizontal: horizontal),
                  ),
                  if (_page < _totalPages && needle.isEmpty) ...[
                    const SizedBox(height: 16),
                    Center(
                      child: _loadingMore
                          ? const SizedBox.square(
                              dimension: 24,
                              child: M3EContainedLoadingIndicator(),
                            )
                          : PressScale(
                              child: OutlinedButton(
                                onPressed: () =>
                                    unawaited(_load(reset: false)),
                                child: Text(
                                  _uploadsTr(
                                    context,
                                    '加载更多',
                                    '載入更多',
                                    'Load more',
                                  ),
                                ),
                              ),
                            ),
                    ),
                  ],
                ],
              );
            },
          ),
      ],
    );
  }
}

/// 个人主页「审核中的视频」内嵌页签面板。
///
/// 优先原生解析 `/user/<id>/pending` 审核队列；若队列为空或站点改版导致直连失败，
/// 同步提供直达站内网页审核页的兜底入口，确保创作者随时能核查投稿进度。
class UserPendingUploadsPanel extends ConsumerStatefulWidget {
  const UserPendingUploadsPanel({
    super.key,
    required this.userId,
    this.searchQuery = '',
  });

  final String? userId;
  final String searchQuery;

  @override
  ConsumerState<UserPendingUploadsPanel> createState() =>
      _UserPendingUploadsPanelState();
}

class _UserPendingUploadsPanelState
    extends ConsumerState<UserPendingUploadsPanel> {
  final List<VideoCard> _items = <VideoCard>[];
  int _page = 1;
  int _totalPages = 1;
  bool _loading = false;
  bool _loadingMore = false;
  Object? _error;
  int _requestToken = 0;

  @override
  void initState() {
    super.initState();
    if (widget.userId?.isNotEmpty == true) {
      Future.microtask(() => _load(reset: true));
    }
  }

  @override
  void didUpdateWidget(covariant UserPendingUploadsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId) {
      if (widget.userId?.isNotEmpty == true) {
        unawaited(_load(reset: true));
      } else {
        ++_requestToken;
        setState(() {
          _items.clear();
          _page = 1;
          _totalPages = 1;
          _loading = false;
          _loadingMore = false;
          _error = null;
        });
      }
    }
  }

  Future<void> _load({required bool reset}) async {
    final userId = widget.userId;
    if (userId == null || userId.isEmpty) return;
    if (!reset && (_loadingMore || _page >= _totalPages)) return;
    final token = ++_requestToken;
    final targetPage = reset ? 1 : _page + 1;
    if (reset) {
      setState(() {
        _loading = true;
        _loadingMore = false;
        _error = null;
      });
    } else {
      setState(() => _loadingMore = true);
    }
    try {
      final repo = ref.read(han1meRepositoryProvider);
      final settings = await ref.read(settingsProvider.future);
      final result = await repo.userPendingUploads(
        baseUrl: settings.resolvedBaseUrl,
        userId: userId,
        page: targetPage,
      );
      if (!mounted || token != _requestToken) return;
      setState(() {
        if (reset) _items.clear();
        final seen = _items.map((e) => '${e.id}:${e.title}').toSet();
        for (final item in result.items) {
          if (seen.add('${item.id}:${item.title}')) _items.add(item);
        }
        _page = result.page;
        _totalPages = result.totalPages;
        _loading = false;
        _loadingMore = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted || token != _requestToken) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        if (reset) _error = error;
      });
      if (!reset) {
        showAppToast(
          context,
          AppLocalizations.of(context)!.loadFailed('$error'),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final userId = widget.userId;
    if (userId == null || userId.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Center(
          child: Text(
            _uploadsTr(
              context,
              '登录后可查看审核中的视频',
              '登入後可檢視審核中的影片',
              'Sign in to view pending videos',
            ),
            style: TextStyle(
              fontSize: 13,
              color: AppDesignTokens.inkSubtleOf(context),
            ),
          ),
        ),
      );
    }

    final needle = widget.searchQuery.trim().toLowerCase();
    final visible = needle.isEmpty
        ? _items
        : _items
              .where((item) => item.title.toLowerCase().contains(needle))
              .toList(growable: false);

    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(child: M3EContainedLoadingIndicator()),
      );
    }

    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(
          children: [
            Text(
              _uploadsTr(
                context,
                '审核队列暂无法直连获取，可在网页中查看进度',
                '審核佇列暫無法直連取得，可在網頁中檢視進度',
                'Pending queue is unavailable directly; open in web view',
              ),
              style: TextStyle(
                fontSize: 13,
                color: AppDesignTokens.inkSubtleOf(context),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                PressScale(
                  child: OutlinedButton(
                    onPressed: () => unawaited(_load(reset: true)),
                    child: Text(l10n.retry),
                  ),
                ),
                PressScale(
                  child: FilledButton.icon(
                    onPressed: () => context.push('/account/pending/$userId'),
                    icon: const Icon(Symbols.open_in_browser_rounded, size: 16),
                    label: Text(
                      _uploadsTr(context, '在网页中查看', '在網頁中檢視', 'Open in web'),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    if (visible.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Column(
          children: [
            Icon(
              Symbols.hourglass_top_rounded,
              size: 32,
              color: AppDesignTokens.inkMutedOf(context),
            ),
            const SizedBox(height: 8),
            Text(
              needle.isNotEmpty
                  ? _uploadsTr(
                      context,
                      '没有匹配的审核中视频',
                      '沒有符合的審核中影片',
                      'No matching pending videos',
                    )
                  : _uploadsTr(
                      context,
                      '暂无审核中的视频',
                      '暫無審核中的影片',
                      'No pending videos under review',
                    ),
              style: TextStyle(
                fontSize: 13,
                color: AppDesignTokens.inkSubtleOf(context),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                PressScale(
                  child: OutlinedButton.icon(
                    onPressed: () => context.push('/account/upload'),
                    icon: const Icon(Symbols.upload_rounded, size: 16),
                    label: Text(_uploadsTr(context, '上传视频', '上傳影片', 'Upload')),
                  ),
                ),
                PressScale(
                  child: TextButton.icon(
                    onPressed: () => context.push('/account/pending/$userId'),
                    icon: const Icon(Symbols.open_in_browser_rounded, size: 16),
                    label: Text(
                      _uploadsTr(context, '官网审核页', '官網審核頁', 'Web review page'),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = AppResponsive.columnsFor(
          availableWidth: constraints.maxWidth,
          minCardWidth: 240,
          maxColumns: 8,
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            VideoCardGrid(
              videos: visible,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              usePageGutter: false,
              cardsPerRow: columns,
              itemBuilder: (context, index, video, horizontal) =>
                  VideoCardTile(video: video, horizontal: horizontal),
            ),
            if (_page < _totalPages && needle.isEmpty) ...[
              const SizedBox(height: 16),
              Center(
                child: _loadingMore
                    ? const SizedBox.square(
                        dimension: 24,
                        child: M3EContainedLoadingIndicator(),
                      )
                    : PressScale(
                        child: OutlinedButton(
                          onPressed: () => unawaited(_load(reset: false)),
                          child: Text(
                            _uploadsTr(context, '加载更多', '載入更多', 'Load more'),
                          ),
                        ),
                      ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _UploadsSortChip extends StatelessWidget {
  const _UploadsSortChip({
    required this.label,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color accent;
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
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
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
