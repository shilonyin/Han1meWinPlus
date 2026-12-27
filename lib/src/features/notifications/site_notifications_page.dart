import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../core/app_shell.dart';
import '../../core/loading_indicators.dart';
import '../../data/han1me_repository.dart';
import '../../domain/models/site_notification.dart';
import '../account/account_controller.dart';
import '../navigation/app_shell.dart';
import '../settings/settings_controller.dart';
import '../shared/app_image_cache.dart';
import '../shared/app_page_transition.dart';
import '../shared/app_toast.dart';
import '../shared/press_scale.dart';
import '../shared/sub_page_back_button.dart';
import 'site_notifications_controller.dart';

/// 官网站内消息通知中心页面（`/notifications`）。
///
/// 宽屏保留全站常驻顶部导航栏，下方呈现「标题 + 未读数 + 操作胶囊」「外包胶囊槽图标筛选器」
/// 与「未读柔红底+红点 / 已读通透悬停卡片」列表；点击直达目标影片对应评论/回复楼层并自动标为已读。
class SiteNotificationsPage extends ConsumerStatefulWidget {
  const SiteNotificationsPage({super.key});

  @override
  ConsumerState<SiteNotificationsPage> createState() =>
      _SiteNotificationsPageState();
}

class _SiteNotificationsPageState extends ConsumerState<SiteNotificationsPage> {
  SiteNotificationFilter _filter = SiteNotificationFilter.all;
  int _filterDirection = 0;
  final List<SiteNotification> _items = <SiteNotification>[];
  String? _csrfToken;
  int _page = 1;
  int _totalPages = 1;
  bool _loading = true;
  bool _loadingMore = false;
  bool _markingAll = false;
  Object? _error;
  int _requestToken = 0;

  @override
  void initState() {
    super.initState();
    Future.microtask(() => _load(reset: true));
  }

  Future<void> _load({required bool reset}) async {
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
      final result = await repo.notifications(
        settings.resolvedBaseUrl,
        filter: _filter,
        page: targetPage,
      );
      if (!mounted || token != _requestToken) return;
      setState(() {
        if (reset) _items.clear();
        final seen = _items.map((e) => e.id).toSet();
        for (final item in result.items) {
          if (seen.add(item.id)) _items.add(item);
        }
        _page = result.currentPage;
        _totalPages = result.totalPages;
        _csrfToken = result.csrfToken ?? _csrfToken;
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

  Future<void> _markAllRead() async {
    final unread = _items.where((item) => item.isUnread).toList();
    if (unread.isEmpty || _markingAll) return;
    setState(() => _markingAll = true);
    final markedIds = <String>{};
    final account = ref.read(accountProvider).valueOrNull;
    final repo = ref.read(han1meRepositoryProvider);
    final unreadOverrideNotifier =
        ref.read(siteNotificationUnreadOverrideProvider.notifier);
    final currentUnread = ref.read(siteNotificationUnreadCountProvider);
    final settingsFuture = ref.read(settingsProvider.future);
    final isFullUnreadScope =
        (_filter == SiteNotificationFilter.all ||
            _filter == SiteNotificationFilter.unread) &&
        _page >= _totalPages;
    Object? lastError;
    try {
      final settings = await settingsFuture;
      final token = _csrfToken ?? account?.csrfToken;
      for (final item in unread) {
        try {
          await repo.markNotificationRead(
            settings.resolvedBaseUrl,
            token,
            item.id,
          );
          markedIds.add(item.id);
        } catch (error) {
          lastError = error;
          break;
        }
      }
      if (markedIds.isNotEmpty) {
        final allDone = markedIds.length == unread.length;
        unreadOverrideNotifier.state = (isFullUnreadScope && allDone)
            ? 0
            : (currentUnread - markedIds.length).clamp(0, 9999);
        if (mounted) {
          setState(() {
            for (var i = 0; i < _items.length; i++) {
              if (markedIds.contains(_items[i].id)) {
                _items[i] = _items[i].copyWith(isUnread: false);
              }
            }
            if (_filter == SiteNotificationFilter.unread) {
              _items.removeWhere((item) => markedIds.contains(item.id));
            }
          });
          ref.invalidate(siteNotificationDropdownProvider);
        }
      }
      if (lastError != null && mounted) {
        showAppToast(
          context,
          AppLocalizations.of(context)!.loadFailed('$lastError'),
        );
      }
    } catch (error) {
      if (mounted) {
        showAppToast(
          context,
          AppLocalizations.of(context)!.loadFailed('$error'),
        );
      }
    } finally {
      if (mounted) setState(() => _markingAll = false);
    }
  }

  Future<void> _openItem(SiteNotification item) async {
    if (item.isUnread) {
      setState(() {
        final idx = _items.indexWhere((e) => e.id == item.id);
        if (idx >= 0) {
          _items[idx] = _items[idx].copyWith(isUnread: false);
        }
      });
      unawaited(
        markSiteNotificationRead(
          ref,
          item,
          csrfToken: _csrfToken,
        ).catchError((_) {}),
      );
    }
    final target = item.target;
    if (target == null) return;
    final query = <String, String>{
      'tab': 'comments',
      if (target.commentId != null && target.commentId!.isNotEmpty)
        'comment': target.commentId!,
      if (target.replyId != null && target.replyId!.isNotEmpty)
        'reply': target.replyId!,
    };
    final location = Uri(
      path: '/video/${target.videoCode}',
      queryParameters: query,
    ).toString();
    if (mounted) context.push(location);
  }

  void _selectFilter(SiteNotificationFilter next) {
    if (next == _filter) return;
    final filters = SiteNotificationFilter.values;
    final prevIdx = filters.indexOf(_filter);
    final nextIdx = filters.indexOf(next);
    setState(() {
      _filterDirection = nextIdx >= prevIdx ? 1 : -1;
      _filter = next;
    });
    _load(reset: true);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String?>(
      accountProvider.select((async) => async.valueOrNull?.id),
      (prev, next) {
        if (prev == next) return;
        if (next != null && next.isNotEmpty) {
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
      },
    );
    final l10n = AppLocalizations.of(context)!;
    final account = ref.watch(accountProvider).valueOrNull;
    final badgeUnread = ref.watch(siteNotificationUnreadCountProvider);
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    final isTw =
        Localizations.localeOf(context).scriptCode == 'Hant' ||
        const {'TW', 'HK', 'MO'}.contains(
          Localizations.localeOf(context).countryCode,
        );
    String tr(String zh, String tw, String en) =>
        isEn ? en : (isTw ? tw : zh);

    final localUnread = _items.where((item) => item.isUnread).length;
    final unreadCount = localUnread > badgeUnread ? localUnread : badgeUnread;
    final hasUnread = localUnread > 0;
    final pageBg = AppDesignTokens.pageBackgroundOf(context);
    final showTopNav = permanentNavigationDrawer(context);
    final canPop = Navigator.of(context).canPop();
    final width = MediaQuery.sizeOf(context).width;
    final gutter = AppResponsive.pageGutterFor(width);
    final contentWidth = AppResponsive.contentWidthFor(
      width,
      cap: AppResponsive.wideContentCap,
    );

    final body = account == null
        ? _buildSignedOut(context, l10n, tr)
        : Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: contentWidth),
              child: Padding(
                padding: EdgeInsets.fromLTRB(gutter, 24, gutter, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _NotificationHeaderBar(
                      title: tr('通知', '通知', 'Notifications'),
                      subtitle: unreadCount > 0
                          ? tr(
                              '$unreadCount 条未读',
                              '$unreadCount 則未讀',
                              '$unreadCount unread',
                            )
                          : tr('全部已读', '全部已讀', 'All caught up'),
                      markAllLabel: tr(
                        '全部标为已读',
                        '全部標為已讀',
                        'Mark all read',
                      ),
                      refreshLabel: l10n.refresh,
                      showBack: showTopNav && canPop,
                      canMarkAll: hasUnread && !_markingAll,
                      loading: _loading,
                      onBack: () => Navigator.of(context).maybePop(),
                      onMarkAllRead: _markAllRead,
                      onRefresh: () => _load(reset: true),
                    ),
                    const SizedBox(height: 20),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: _NotificationFilterPillBar(
                        selected: _filter,
                        tr: tr,
                        onSelect: _selectFilter,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Expanded(
                      child: ClipRect(
                        child: AppContentSwitcher(
                          direction: _filterDirection,
                          child: KeyedSubtree(
                            key: ValueKey<SiteNotificationFilter>(_filter),
                            child: _buildBody(context, l10n, tr),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );

    if (showTopNav) {
      return Scaffold(
        backgroundColor: pageBg,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const AppTopNavBar(overlay: false),
            Expanded(child: body),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: pageBg,
      appBar: subPageAppBar(
        context,
        title: Text(tr('通知', '通知', 'Notifications')),
      ),
      body: body,
    );
  }

  Widget _buildSignedOut(
    BuildContext context,
    AppLocalizations l10n,
    String Function(String zh, String tw, String en) tr,
  ) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: AppDesignTokens.fieldFillOf(context),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Symbols.notifications_off_rounded,
              size: 28,
              color: AppDesignTokens.inkMutedOf(context),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            tr(
              '登录后即可查看站内评论回复与点赞通知',
              '登入後即可查看站內評論回覆與按讚通知',
              'Sign in to view site comment replies and likes',
            ),
            style: TextStyle(color: AppDesignTokens.inkSubtleOf(context)),
          ),
          const SizedBox(height: 16),
          PressScale(
            child: FilledButton(
              onPressed: () => context.push('/login'),
              child: Text(l10n.login),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    AppLocalizations l10n,
    String Function(String zh, String tw, String en) tr,
  ) {
    if (_loading) {
      return const Center(child: M3EContainedLoadingIndicator());
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.loadFailed('$_error'),
              textAlign: TextAlign.center,
              style: TextStyle(color: AppDesignTokens.inkSubtleOf(context)),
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
      );
    }
    if (_items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: AppDesignTokens.fieldFillOf(context),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Symbols.notifications_none_rounded,
                size: 28,
                color: AppDesignTokens.inkMutedOf(context),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              tr('暂无通知', '暫無通知', 'No notifications'),
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: AppDesignTokens.inkSubtleOf(context),
              ),
            ),
          ],
        ),
      );
    }
    final hasMore = _page < _totalPages;
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 32),
      itemCount: _items.length + (hasMore ? 1 : 0),
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        if (index == _items.length) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Center(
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
          );
        }
        return _NotificationTile(
          item: _items[index],
          onTap: () => _openItem(_items[index]),
        );
      },
    );
  }
}

/// 通知页顶部标题与操作按钮行（对齐参考图左侧标题+未读数、右侧柔和圆角操作按钮）。
class _NotificationHeaderBar extends StatelessWidget {
  const _NotificationHeaderBar({
    required this.title,
    required this.subtitle,
    required this.markAllLabel,
    required this.refreshLabel,
    required this.showBack,
    required this.canMarkAll,
    required this.loading,
    required this.onBack,
    required this.onMarkAllRead,
    required this.onRefresh,
  });

  final String title;
  final String subtitle;
  final String markAllLabel;
  final String refreshLabel;
  final bool showBack;
  final bool canMarkAll;
  final bool loading;
  final VoidCallback onBack;
  final VoidCallback onMarkAllRead;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (showBack) ...[
          Tooltip(
            message: MaterialLocalizations.of(context).backButtonTooltip,
            waitDuration: AppMotion.tooltipDelay,
            child: PressScale(
              scale: 0.94,
              child: Material(
                color: AppDesignTokens.fieldFillOf(context),
                borderRadius: BorderRadius.circular(AppRadius.sm),
                child: InkWell(
                  key: const Key('notifications_back_button'),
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
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                  color: AppDesignTokens.inkOf(context),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 13,
                  color: AppDesignTokens.inkMutedOf(context),
                ),
              ),
            ],
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _NotificationActionChip(
              buttonKey: const Key('notifications_mark_all_read_button'),
              icon: Symbols.done_all_rounded,
              label: markAllLabel,
              filled: true,
              enabled: canMarkAll,
              onTap: onMarkAllRead,
            ),
            _NotificationActionChip(
              buttonKey: const Key('notifications_refresh_button'),
              icon: Symbols.refresh_rounded,
              label: refreshLabel,
              filled: false,
              enabled: !loading,
              onTap: onRefresh,
            ),
          ],
        ),
      ],
    );
  }
}

/// 通知页右上角柔和圆角操作按钮（全部标为已读 / 刷新）。
class _NotificationActionChip extends StatelessWidget {
  const _NotificationActionChip({
    this.buttonKey,
    required this.icon,
    required this.label,
    required this.filled,
    required this.enabled,
    required this.onTap,
  });

  final Key? buttonKey;
  final IconData icon;
  final String label;
  final bool filled;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fill = filled
        ? AppDesignTokens.fieldFillOf(context)
        : Colors.transparent;
    final ink = enabled
        ? AppDesignTokens.inkOf(context)
        : AppDesignTokens.inkMutedOf(context);
    return Opacity(
      opacity: enabled ? 1.0 : 0.48,
      child: PressScale(
        enabled: enabled,
        scale: 0.96,
        child: Material(
          color: fill,
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: InkWell(
            key: buttonKey,
            borderRadius: BorderRadius.circular(AppRadius.md),
            onTap: enabled ? onTap : null,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(
                  color: filled
                      ? AppDesignTokens.strokeOf(context)
                      : Colors.transparent,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 16, color: ink),
                  const SizedBox(width: 8),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: ink,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 参考图同款「外包胶囊底槽 + 彩色图标分组药丸」通知筛选条。
class _NotificationFilterPillBar extends StatelessWidget {
  const _NotificationFilterPillBar({
    required this.selected,
    required this.tr,
    required this.onSelect,
  });

  final SiteNotificationFilter selected;
  final String Function(String zh, String tw, String en) tr;
  final ValueChanged<SiteNotificationFilter> onSelect;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = AppDesignTokens.accentOf(context);
    final items = <(SiteNotificationFilter, String, IconData, Color)>[
      (
        SiteNotificationFilter.all,
        tr('全部', '全部', 'All'),
        Symbols.notifications_rounded,
        AppDesignTokens.inkSubtleOf(context),
      ),
      (
        SiteNotificationFilter.unread,
        tr('未读', '未讀', 'Unread'),
        Symbols.mark_chat_unread_rounded,
        const Color(0xFFF59E0B),
      ),
      (
        SiteNotificationFilter.replies,
        tr('回复', '回覆', 'Replies'),
        Symbols.forum_rounded,
        const Color(0xFF34D399),
      ),
      (
        SiteNotificationFilter.likes,
        tr('点赞', '按讚', 'Likes'),
        Symbols.thumb_up_rounded,
        accent,
      ),
      (
        SiteNotificationFilter.system,
        tr('系统', '系統', 'System'),
        Symbols.campaign_rounded,
        const Color(0xFF60A5FA),
      ),
    ];

    return Container(
      key: const Key('notifications_filter_pill_bar'),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppDesignTokens.fieldFillOf(context),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(color: AppDesignTokens.strokeOf(context)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (filter, label, icon, iconTint) in items)
              _buildSegment(
                context: context,
                filter: filter,
                label: label,
                icon: icon,
                iconTint: iconTint,
                active: selected == filter,
                isDark: isDark,
                accent: accent,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSegment({
    required BuildContext context,
    required SiteNotificationFilter filter,
    required String label,
    required IconData icon,
    required Color iconTint,
    required bool active,
    required bool isDark,
    required Color accent,
  }) {
    final activeFill = isDark ? Colors.white : accent;
    final activeInk = isDark
        ? Colors.black
        : AppDesignTokens.onAccentOf(context);
    final inactiveInk = AppDesignTokens.inkSubtleOf(context);
    return PressScale(
      scale: 0.96,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: Key('notifications_filter_${filter.name}'),
          borderRadius: BorderRadius.circular(AppRadius.pill),
          onTap: () => onSelect(filter),
          child: AnimatedContainer(
            duration: motionDuration(context, AppMotion.brief),
            curve: AppMotion.glide,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: active ? activeFill : Colors.transparent,
              borderRadius: BorderRadius.circular(AppRadius.pill),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 16,
                  fill: active ? 1 : 0,
                  color: active ? activeInk : iconTint,
                ),
                const SizedBox(width: 8),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: active ? activeInk : inactiveInk,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 参考图同款单条通知卡片：未读带柔和微红/主题色底纹 + 标题红点，已读通透且悬停柔和提亮。
class _NotificationTile extends StatefulWidget {
  const _NotificationTile({required this.item, required this.onTap});

  final SiteNotification item;
  final VoidCallback onTap;

  @override
  State<_NotificationTile> createState() => _NotificationTileState();
}

class _NotificationTileState extends State<_NotificationTile> {
  var _hovered = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pageBg = AppDesignTokens.pageBackgroundOf(context);
    final accent = AppDesignTokens.accentOf(context);
    final unreadDotColor = Theme.of(context).colorScheme.error;
    final icon = switch (item.displayType) {
      SiteNotificationDisplayType.like => Symbols.thumb_up_rounded,
      SiteNotificationDisplayType.reply => Symbols.forum_rounded,
      SiteNotificationDisplayType.other => Symbols.notifications_rounded,
    };
    final unreadTint = Color.lerp(
      isDark ? pageBg : AppDesignTokens.surfaceOf(context),
      unreadDotColor,
      isDark ? (_hovered ? 0.22 : 0.16) : (_hovered ? 0.12 : 0.08),
    )!;
    final tileColor = item.isUnread
        ? unreadTint
        : (_hovered
              ? AppDesignTokens.fieldFillOf(context)
              : Colors.transparent);
    final borderColor = item.isUnread
        ? unreadDotColor.withValues(alpha: isDark ? 0.26 : 0.20)
        : Colors.transparent;
    final hasActor = item.actor.trim().isNotEmpty;
    final headline = hasActor ? item.actor.trim() : item.message;

    return MouseRegion(
      cursor: (item.target != null || item.isUnread)
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: motionDuration(context, AppMotion.brief),
        curve: AppMotion.standardCurve,
        decoration: BoxDecoration(
          color: tileColor,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: borderColor),
        ),
        child: PressScale(
          scale: 0.992,
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            overlayColor: const WidgetStatePropertyAll(Colors.transparent),
            onTap: item.target != null || item.isUnread ? widget.onTap : null,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  CircleAvatar(
                    radius: 20,
                    backgroundColor: AppDesignTokens.fieldFillOf(context),
                    backgroundImage: item.avatarUrl != null
                        ? appNetworkImage(item.avatarUrl!)
                        : null,
                    child: item.avatarUrl == null
                        ? Icon(
                            icon,
                            size: 18,
                            color: item.isUnread
                                ? unreadDotColor
                                : accent,
                          )
                        : null,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                headline,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: AppDesignTokens.inkOf(context),
                                ),
                              ),
                            ),
                            if (item.isUnread) ...[
                              const SizedBox(width: 8),
                              Container(
                                key: Key('notification_unread_dot_${item.id}'),
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  color: unreadDotColor,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ],
                          ],
                        ),
                        if (hasActor && item.message.trim().isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            item.message.trim(),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.45,
                              color: AppDesignTokens.inkSubtleOf(context),
                            ),
                          ),
                        ],
                        if (item.time.trim().isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            item.time.trim(),
                            style: TextStyle(
                              fontSize: 12,
                              color: AppDesignTokens.inkMutedOf(context),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (item.thumbnailUrl != null) ...[
                    const SizedBox(width: 16),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      child: SizedBox(
                        width: 88,
                        height: 52,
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
      ),
    );
  }
}
