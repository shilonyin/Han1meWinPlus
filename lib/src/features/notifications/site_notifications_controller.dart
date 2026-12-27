import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_logger.dart';
import '../../core/keep_alive_for.dart';
import '../../data/han1me_repository.dart';
import '../../domain/models/site_notification.dart';
import '../account/account_controller.dart';
import '../settings/settings_controller.dart';

/// 顶栏通知铃铛使用的轻量下拉预览与未读角标数据。
///
/// 未登录、AV 源或网络暂不可用时静默返回 0 未读，绝不阻塞顶栏或抛出未捕获异常。
final siteNotificationDropdownProvider =
    FutureProvider.autoDispose<SiteNotificationDropdown>((ref) async {
      keepAliveFor(ref, const Duration(minutes: 2));
      final account = ref.watch(accountProvider).valueOrNull;
      if (account == null || (account.id?.isEmpty ?? true)) {
        return const SiteNotificationDropdown(items: [], unreadCount: 0);
      }
      final baseUrl = await ref.watch(
        settingsProvider.selectAsync((s) => s.resolvedBaseUrl),
      );
      try {
        final dropdown = await ref
            .read(han1meRepositoryProvider)
            .notificationDropdown(baseUrl);
        // 服务端最新未读数已返回，清除旧的本地乐观覆写，避免顶栏角标永久锁死。
        ref.read(siteNotificationUnreadOverrideProvider.notifier).state = null;
        return dropdown;
      } catch (error) {
        AppLogger.instance.debug(
          '拉取站内通知下拉失败（静默降级为 0）：$error',
          tag: 'notifications',
        );
        return const SiteNotificationDropdown(items: [], unreadCount: 0);
      }
    });

/// 本地乐观更新的未读数覆写（单条或全部标为已读后立即反映到顶栏角标，不等下次轮询）。
final siteNotificationUnreadOverrideProvider = StateProvider<int?>((ref) {
  ref.listen<String?>(
    accountProvider.select((async) => async.valueOrNull?.id),
    (prev, next) {
      if (prev != next) ref.invalidateSelf();
    },
  );
  return null;
});

/// 顶栏铃铛展示的实际未读数（优先取乐观覆写，否则取服务端返回值）。
final siteNotificationUnreadCountProvider = Provider.autoDispose<int>((ref) {
  final account = ref.watch(accountProvider).valueOrNull;
  if (account == null || (account.id?.isEmpty ?? true)) return 0;
  final override = ref.watch(siteNotificationUnreadOverrideProvider);
  if (override != null) return override < 0 ? 0 : override;
  return ref
          .watch(siteNotificationDropdownProvider)
          .valueOrNull
          ?.unreadCount ??
      0;
});

/// 标记单条通知已读并同步刷新未读角标。
Future<void> markSiteNotificationRead(
  WidgetRef ref,
  SiteNotification item, {
  String? csrfToken,
}) async {
  if (!item.isUnread) return;
  // 首个 await 前捕获全部依赖与 notifier，防止点击通知跳转离页后访问已销毁的 WidgetRef。
  final settingsFuture = ref.read(settingsProvider.future);
  final account = ref.read(accountProvider).valueOrNull;
  final dropdown = ref.read(siteNotificationDropdownProvider).valueOrNull;
  final repository = ref.read(han1meRepositoryProvider);
  final unreadOverrideNotifier =
      ref.read(siteNotificationUnreadOverrideProvider.notifier);
  final currentUnread = ref.read(siteNotificationUnreadCountProvider);
  final token = csrfToken ?? dropdown?.csrfToken ?? account?.csrfToken;
  final settings = await settingsFuture;
  await repository.markNotificationRead(
    settings.resolvedBaseUrl,
    token,
    item.id,
  );
  unreadOverrideNotifier.state = (currentUnread - 1).clamp(0, 9999);
  if (ref.context.mounted) {
    ref.invalidate(siteNotificationDropdownProvider);
  }
}
