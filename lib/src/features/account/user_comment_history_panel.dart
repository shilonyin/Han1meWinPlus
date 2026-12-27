import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import '../../core/loading_indicators.dart';
import '../../data/han1me_repository.dart';
import '../../domain/models/site_notification.dart';
import '../settings/settings_controller.dart';
import '../shared/app_image_cache.dart';
import '../shared/app_toast.dart';
import '../shared/press_scale.dart';

/// 评论活动面板的数据源类型：用户发表的评论与回复，或用户点赞过的评论与回复。
enum UserCommentHistorySource { authored, liked }

/// 个人主页「评论与回复」及「点赞 → 评论/回复」内嵌面板：分页浏览并点击直达对应楼层。
class UserCommentHistoryPanel extends ConsumerStatefulWidget {
  const UserCommentHistoryPanel({
    super.key,
    required this.userId,
    this.searchQuery = '',
    this.source = UserCommentHistorySource.authored,
    this.fixedFilter,
  });

  final String? userId;
  final String searchQuery;
  final UserCommentHistorySource source;

  /// 指定固定筛选维度时隐藏内置筛选芯片条（用于「点赞 → 评论 / 回复」子页签）。
  final UserCommentHistoryFilter? fixedFilter;

  @override
  ConsumerState<UserCommentHistoryPanel> createState() =>
      _UserCommentHistoryPanelState();
}

class _UserCommentHistoryPanelState
    extends ConsumerState<UserCommentHistoryPanel> {
  late UserCommentHistoryFilter _filter =
      widget.fixedFilter ?? UserCommentHistoryFilter.all;
  final List<UserCommentHistoryItem> _items = <UserCommentHistoryItem>[];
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
  void didUpdateWidget(covariant UserCommentHistoryPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final filterChanged =
        widget.fixedFilter != null &&
        oldWidget.fixedFilter != widget.fixedFilter;
    if (filterChanged) {
      _filter = widget.fixedFilter!;
    }
    if (oldWidget.userId != widget.userId ||
        oldWidget.source != widget.source ||
        filterChanged) {
      if (widget.userId?.isNotEmpty == true) {
        _load(reset: true);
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
    final activeFilter = widget.fixedFilter ?? _filter;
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
      final result = widget.source == UserCommentHistorySource.liked
          ? await repo.userLikedComments(
              settings.resolvedBaseUrl,
              userId,
              filter: activeFilter,
              page: targetPage,
            )
          : await repo.userCommentHistory(
              settings.resolvedBaseUrl,
              userId,
              filter: activeFilter,
              page: targetPage,
            );
      if (!mounted || token != _requestToken) return;
      setState(() {
        if (reset) _items.clear();
        final seen = _items.map((e) => '${e.kind.name}:${e.id}').toSet();
        for (final item in result.items) {
          if (seen.add('${item.kind.name}:${item.id}')) _items.add(item);
        }
        _page = result.currentPage;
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

  void _openItem(UserCommentHistoryItem item) {
    final code = item.videoCode;
    if (code == null || code.isEmpty) return;
    final query = <String, String>{
      'tab': 'comments',
      if (item.commentId != null && item.commentId!.isNotEmpty)
        'comment': item.commentId!,
      if (item.replyId != null && item.replyId!.isNotEmpty)
        'reply': item.replyId!,
    };
    context.push(Uri(path: '/video/$code', queryParameters: query).toString());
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
    String tr(String zh, String tw, String en) =>
        isEn ? en : (isTw ? tw : zh);

    if (widget.userId == null || widget.userId!.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Center(
          child: Text(
            tr(
              '登录后可查看你的评论与回复记录',
              '登入後可查看你的評論與回覆記錄',
              'Sign in to view your comments and replies',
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
    final filters = [
      (UserCommentHistoryFilter.all, tr('全部', '全部', 'All')),
      (UserCommentHistoryFilter.comment, tr('评论', '評論', 'Comments')),
      (UserCommentHistoryFilter.reply, tr('回复', '回覆', 'Replies')),
    ];

    final needle = widget.searchQuery.trim().toLowerCase();
    final visibleItems = needle.isEmpty
        ? _items
        : _items
              .where(
                (item) =>
                    item.content.toLowerCase().contains(needle) ||
                    (item.context?.toLowerCase().contains(needle) ?? false),
              )
              .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.fixedFilter == null) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (value, label) in filters)
                _CommentHistoryFilterChip(
                  label: label,
                  selected: _filter == value,
                  accent: accent,
                  onTap: () {
                    if (_filter == value) return;
                    setState(() => _filter = value);
                    _load(reset: true);
                  },
                ),
            ],
          ),
          const SizedBox(height: 16),
        ],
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
                    onPressed: () => _load(reset: true),
                    child: Text(l10n.retry),
                  ),
                ),
              ],
            ),
          )
        else if (visibleItems.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: Text(
                needle.isNotEmpty
                    ? tr('没有匹配的评论记录', '沒有符合的評論記錄', 'No matching comments')
                    : tr('暂无评论记录', '暫無評論記錄', 'No comment history yet'),
                style: TextStyle(
                  fontSize: 13,
                  color: AppDesignTokens.inkSubtleOf(context),
                ),
              ),
            ),
          )
        else ...[
          for (var i = 0; i < visibleItems.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            _CommentHistoryCard(
              item: visibleItems[i],
              kindLabel: visibleItems[i].kind == UserCommentHistoryKind.reply
                  ? tr('回复', '回覆', 'Reply')
                  : tr('评论', '評論', 'Comment'),
              onTap: visibleItems[i].videoCode == null
                  ? null
                  : () => _openItem(visibleItems[i]),
            ),
          ],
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
                        onPressed: () => _load(reset: false),
                        child: Text(tr('加载更多', '載入更多', 'Load more')),
                      ),
                    ),
            ),
          ],
        ],
      ],
    );
  }
}

class _CommentHistoryFilterChip extends StatelessWidget {
  const _CommentHistoryFilterChip({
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
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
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

class _CommentHistoryCard extends StatelessWidget {
  const _CommentHistoryCard({
    required this.item,
    required this.kindLabel,
    this.onTap,
  });

  final UserCommentHistoryItem item;
  final String kindLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final accent = AppDesignTokens.accentOf(context);
    return PressScale(
      scale: 0.992,
      child: Material(
        color: AppDesignTokens.surfaceOf(context),
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.md),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(color: AppDesignTokens.dividerOf(context)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(AppRadius.xs),
                            ),
                            child: Text(
                              kindLabel,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: accent,
                              ),
                            ),
                          ),
                          if (item.context != null &&
                              item.context!.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                item.context!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppDesignTokens.inkSubtleOf(context),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        item.content,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.45,
                          color: AppDesignTokens.inkOf(context),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          if (item.likeCount != null) ...[
                            Icon(
                              Symbols.thumb_up_rounded,
                              size: 14,
                              color: AppDesignTokens.inkMutedOf(context),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '${item.likeCount}',
                              style: TextStyle(
                                fontSize: 11,
                                color: AppDesignTokens.inkMutedOf(context),
                              ),
                            ),
                            const SizedBox(width: 12),
                          ],
                          if (item.date.isNotEmpty)
                            Text(
                              item.date,
                              style: TextStyle(
                                fontSize: 11,
                                color: AppDesignTokens.inkMutedOf(context),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (item.thumbnailUrl != null) ...[
                  const SizedBox(width: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    child: SizedBox(
                      width: 80,
                      height: 48,
                      child: AppCachedNetworkImage(
                        imageUrl: item.thumbnailUrl!,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
