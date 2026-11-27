import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:material_symbols_icons/symbols.dart';

import '../../../l10n/app_localizations.dart';
import '../../core/app_dialog.dart';
import '../../domain/models/account.dart';
import '../shared/app_image_cache.dart';
import '../shared/press_scale.dart';
import 'account_controller.dart';

/// 账号在界面上显示的名字：昵称，没有昵称时退到邮箱的前半段，再退到 ID。
///
/// 账号已经登录、但资料还没回来：没有站上的 ID 就没法去抓资料页。
///
/// 这时界面上显示占位骨架，而不是写一个「已登录」。
bool hasAccountProfile(Account account) => account.id != null;

/// 三样都没有时返回空串：调用方在 [hasAccountProfile] 为假时显示骨架，不该拿空串去排字。
String accountDisplayName(Account account, AppLocalizations l10n) {
  final name = account.name?.trim();
  if (name != null && name.isNotEmpty) return name;
  final email = account.email;
  if (email != null && email.contains('@')) return email.split('@').first;
  final id = account.id;
  if (id != null && id.isNotEmpty) return 'ID $id';
  return '';
}

/// 退出登录前先确认，确认后才真的退出。
///
/// 顶栏头像菜单与「我的」页共用这一份：两处的退出都得有确认，不能各写一套。
Future<void> confirmAndLogout(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context)!;
  final confirmed = await showAppDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l10n.logout),
      content: Text(l10n.logoutConfirmation),
      actions: [
        PressScale(child: TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(l10n.cancel))),
        PressScale(child: FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: Text(l10n.logout))),
      ],
    ),
  );
  if (confirmed == true) await ref.read(accountProvider.notifier).logout();
}

/// 账号管理（切换 / 移除 / 新增账号）：从底部弹出账号列表。
///
/// 顶栏头像菜单与「我的」页共用这一份。
Future<void> showAccountManageSheet(BuildContext context, WidgetRef ref) {
  final accounts = ref.read(accountsProvider).valueOrNull ?? const <Account>[];
  final active = ref.read(accountProvider).valueOrNull;
  return showModalBottomSheet<void>(
    context: context,
    barrierColor: Colors.transparent,
    showDragHandle: true,
    builder: (sheetContext) => AccountManageSheet(accounts: accounts, active: active),
  );
}

/// 账号管理的底部弹层：已保存的账号各一行，点一行切换；末尾是「添加账号」。
class AccountManageSheet extends ConsumerWidget {
  const AccountManageSheet({super.key, required this.accounts, this.active});

  final List<Account> accounts;
  final Account? active;

  @override
  Widget build(BuildContext context, WidgetRef ref) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
          children: [
            Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 8), child: Text(AppLocalizations.of(context)!.accountManage)),
            ...accounts.map(
              (item) => ListTile(
                leading: CircleAvatar(
                  backgroundImage: item.avatarUrl?.isNotEmpty == true ? appNetworkImage(item.avatarUrl!) : null,
                  child: item.avatarUrl?.isNotEmpty == true ? null : const Icon(Symbols.person_rounded),
                ),
                title: Text(item.name?.isNotEmpty == true ? item.name! : item.id ?? ''),
                subtitle: Text(item.email ?? item.id ?? ''),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (item.id == active?.id) const Icon(Symbols.check_circle_rounded),
                    PressScale(child: IconButton(
                      icon: const Icon(Symbols.remove_circle_rounded),
                      tooltip: AppLocalizations.of(context)!.removeAccount,
                      onPressed: () async {
                        if (item.id == null) return;
                        await ref.read(accountProvider.notifier).remove(item);
                        if (context.mounted) Navigator.pop(context);
                      },
                    )),
                  ],
                ),
                onTap: item.id == active?.id
                    ? null
                    : () async {
                        await ref.read(accountProvider.notifier).activate(item);
                        if (context.mounted) Navigator.pop(context);
                      },
              ),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Symbols.person_add_rounded),
              title: Text(AppLocalizations.of(context)!.addAccount),
              onTap: () {
                final router = GoRouter.of(context);
                Navigator.pop(context);
                router.push('/login');
              },
            ),
          ],
        ),
      );
}
