import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:material_symbols_icons/symbols.dart';

import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../domain/models/account.dart';
import '../account/account_actions.dart';
import '../account/account_controller.dart';
import '../account/account_skeleton.dart';
import '../settings/settings_controller.dart';
import '../shared/app_image_cache.dart';
import '../shared/press_scale.dart';
import 'shell_destination.dart';

/// 账号菜单里的各项。
enum AccountMenuAction { mine, login, accounts, settings, logout }

/// 菜单宽度：放得下中文文案和四边内边距，窄屏 520 宽下也不越界。
const double _menuWidth = 272;

/// 菜单与头像之间的间隙，以及菜单四边的内边距：约占宽度的 5%，与参考图同一档。
const double _menuGap = 8;
const double _menuPadding = 14;

/// 菜单项的高度。项本身不再缩进，图标与上面的头像、状态条落在同一条左缘上。
const double _itemHeight = 40;

/// 头部一行的高度：头像 40；用户名加一行胶囊在应用主题的行高下约 49，取 52 留出余量。
const double _avatarRowHeight = 52;

/// 状态条与上一行的间隙，以及它自己的高度。
const double _statusGap = 8;
const double _statusHeight = 22;

/// 顶栏右上角的头像，点一下弹出菜单：已登录时是完整账号菜单，未登录时只留三项。
///
/// 未登录也要留「我的」和「设置」两条路。
/// 最近观看、稍后再看、我的关注都是本地数据，代理、语言、播放也全是本地设置。
/// 少了设置入口，未登录的用户就改不了代理 —— 而代理恰恰是连不上站时最该改的那一项。
///
/// 菜单的结构照 YumeZone 的头像下拉菜单：顶部是头像、用户名和两个小胶囊（来源站点、ID），
/// 下面一行状态条，分隔线，三个带图标的菜单项，再一条分隔线，红色的「退出登录」。
/// 设置入口收在这个菜单里，导航栏不再单独放一个设置按钮。
class AccountAvatarButton extends ConsumerStatefulWidget {
  const AccountAvatarButton({super.key, this.navigationShell});

  /// 有外壳时走它切换分栏；从外壳 push 出来的全屏页里为空，走普通跳转。
  final StatefulNavigationShell? navigationShell;

  /// 头像圆的直径。
  static const _avatarSize = 32.0;

  /// 展开态那一圈环的外径：比头像大，中间留出 2px 间隙，环才不糊在头像上。
  static const _ringSize = 38.0;

  @override
  ConsumerState<AccountAvatarButton> createState() => _AccountAvatarButtonState();
}

class _AccountAvatarButtonState extends ConsumerState<AccountAvatarButton> {
  /// 菜单是否打开着：打开时头像外加一圈主题色的环，交代这块面板是从哪儿来的。
  var _menuOpen = false;

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(accountProvider).valueOrNull;
    final avatarUrl = account?.avatarUrl;
    final hasAvatar = avatarUrl?.isNotEmpty == true;
    // 顶栏不是 AppBar 而是自定义 Row，没有 Material 祖先时 InkWell 的鼠标悬停
    // 会走 Material.of(context)! 并抛空断言，所以这里自己垫一层透明的 Material。
    return Material(
      type: MaterialType.transparency,
      child: PressScale(
        child: InkWell(
          onTap: () => _openMenu(account),
          customBorder: const CircleBorder(),
          child: Padding(
            // 外框加两侧各 1 的留白，占位仍是 40，与旁边 40 宽的图标按钮一样大。
            padding: const EdgeInsets.symmetric(horizontal: 1),
            child: Container(
              width: AccountAvatarButton._ringSize,
              height: AccountAvatarButton._ringSize,
              // 画在上层的描边：不占布局，头像的占位和它跟窗口按钮的对齐都不变。
              foregroundDecoration: _menuOpen
                  ? BoxDecoration(
                      shape: BoxShape.circle,
                      // 用文字色而不是主题色：主题色的环压在主题色的头像上几乎看不出来。
                      border: Border.all(color: AppDesignTokens.inkOf(context), width: 2),
                    )
                  : null,
              child: Center(
                child: Container(
              width: AccountAvatarButton._avatarSize,
              height: AccountAvatarButton._avatarSize,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: hasAvatar
                    ? null
                    : const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [AppDesignTokens.accent, AppDesignTokens.accentDeep],
                      ),
                image: hasAvatar
                    ? DecorationImage(image: appNetworkImage(avatarUrl!), fit: BoxFit.cover)
                    : null,
              ),
              child: hasAvatar
                  ? null
                  : const Icon(Symbols.person_rounded, size: 18, color: Colors.white),
              ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openMenu(Account? account) async {
    // 资料还没回来就趁这次补拉一下：头部此刻显示的是占位骨架。
    if (account != null) unawaited(ref.read(accountProvider.notifier).ensureProfile());
    setState(() => _menuOpen = true);
    try {
      await _showAccountMenu(account);
    } finally {
      if (mounted) setState(() => _menuOpen = false);
    }
  }

  /// 弹出菜单，并处理选中的那一项。
  Future<void> _showAccountMenu(Account? account) async {
    final context = this.context;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final button = context.findRenderObject() as RenderBox;
    final anchor = RelativeRect.fromRect(
      Rect.fromPoints(
        button.localToGlobal(button.size.bottomLeft(Offset.zero), ancestor: overlay),
        button.localToGlobal(button.size.bottomRight(Offset.zero), ancestor: overlay),
      ),
      Offset.zero & overlay.size,
    );
    final l10n = AppLocalizations.of(context)!;
    // 胶囊里的来源站点读设置里的真实域名，不写死一个。
    final baseUrl = ref.read(settingsProvider).valueOrNull?.resolvedBaseUrl;
    final siteHost = Uri.tryParse(baseUrl ?? '')?.host;
    // 展开用时也交给 motionDuration：系统「减少动画」时菜单直接出现，不播缩放。
    final opening = motionDuration(context, AppMotion.brief);
    final action = await showMenu<AccountMenuAction>(
      context: context,
      popUpAnimationStyle: opening == Duration.zero
          ? AnimationStyle.noAnimation
          : AnimationStyle(duration: opening, curve: AppMotion.enter),
      // 以头像的下沿为锚：菜单落在头像下方、留出一段间隙，靠右时与头像右缘对齐。
      position: RelativeRect.fromLTRB(anchor.left, anchor.top + _menuGap, anchor.right, anchor.bottom - _menuGap),
      menuPadding: const EdgeInsets.all(_menuPadding),
      constraints: const BoxConstraints(minWidth: _menuWidth, maxWidth: _menuWidth),
      items: [
        // 未登录时没有账号信息可摆，只留「我的」和「登录」两项。
        if (account != null) ...[
          _AccountMenuHeader(account, siteHost),
          const PopupMenuDivider(),
        ],
        _menuItem(l10n.mine, Symbols.person_rounded, AccountMenuAction.mine),
        if (account != null)
          _menuItem(l10n.accountManage, Symbols.switch_account_rounded, AccountMenuAction.accounts),
        // 设置与登录态无关：代理、语言、播放全是本地设置，未登录也必须改得到。
        _menuItem(l10n.settings, Symbols.settings_rounded, AccountMenuAction.settings),
        if (account != null) ...[
          const PopupMenuDivider(),
          _menuItem(l10n.logout, Symbols.logout_rounded, AccountMenuAction.logout, danger: true),
        ],
        if (account == null) _menuItem(l10n.login, Symbols.login_rounded, AccountMenuAction.login),
      ],
    );
    if (action == null || !context.mounted) return;
    switch (action) {
      case AccountMenuAction.mine:
        _open(context, '/mine');
      case AccountMenuAction.login:
        await context.push('/login');
      case AccountMenuAction.accounts:
        await showAccountManageSheet(context, ref);
      case AccountMenuAction.settings:
        _open(context, '/settings');
      case AccountMenuAction.logout:
        await confirmAndLogout(context, ref);
    }
  }

  /// 跳到外壳里的一个目的地，与导航项、下载按钮用的是同一条路。
  void _open(BuildContext context, String location) {
    final shell = widget.navigationShell;
    if (shell != null) {
      openShellDestination(context, shell, location);
    } else {
      context.go(location);
    }
  }

  PopupMenuItem<AccountMenuAction> _menuItem(String label, IconData icon, AccountMenuAction action, {bool danger = false}) {
    return PopupMenuItem<AccountMenuAction>(
      value: action,
      height: _itemHeight,
      padding: EdgeInsets.zero,
      child: Builder(
        builder: (context) {
          final scheme = Theme.of(context).colorScheme;
          return Row(
            children: [
              Icon(icon, size: 20, color: danger ? scheme.error : AppDesignTokens.inkSubtleOf(context)),
              const SizedBox(width: 12),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w500,
                  color: danger ? scheme.error : AppDesignTokens.inkOf(context),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 菜单顶部的账号信息：头像、用户名、来源站点与 ID 两个胶囊，有加入时间时下面再加一行状态条。
class _AccountMenuHeader extends PopupMenuEntry<AccountMenuAction> {
  const _AccountMenuHeader(this.account, this.siteHost);

  final Account account;
  final String? siteHost;

  /// 「加入于」那行要等资料回来才有。
  bool get _hasStatus => hasAccountProfile(account) && account.joinedLabel?.isNotEmpty == true;

  /// 必须与实际高度一致：菜单按它来定位和滚动。
  @override
  double get height => _avatarRowHeight + (_hasStatus ? _statusGap + _statusHeight : 0);

  /// 头部不是可选项。
  @override
  bool represents(AccountMenuAction? value) => false;

  @override
  State<_AccountMenuHeader> createState() => _AccountMenuHeaderState();
}

class _AccountMenuHeaderState extends State<_AccountMenuHeader> {
  @override
  Widget build(BuildContext context) {
    final account = widget.account;
    final l10n = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final name = accountDisplayName(account, l10n);
    final avatarUrl = account.avatarUrl;
    final hasAvatar = avatarUrl?.isNotEmpty == true;
    final siteHost = widget.siteHost;
    // 资料还没回来：名字和站上的 ID 都还不知道，这两处先放占位骨架，不写「已登录」。
    final ready = hasAccountProfile(account);
    // 两个胶囊说的是账号的两件事：从哪个站点来的、站上的 ID。没有哪项就不放。
    final chips = [
      if (siteHost != null && siteHost.isNotEmpty) siteHost,
      if (ready && account.id?.isNotEmpty == true) 'ID ${account.id}',
    ];
    final caption = TextStyle(fontSize: 12, letterSpacing: .2, color: AppDesignTokens.inkSubtleOf(context));
    final pill = BoxDecoration(
      borderRadius: BorderRadius.circular(AppRadius.pill),
      border: Border.all(color: scheme.outlineVariant),
    );
    return SizedBox(
      height: widget.height,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: _avatarRowHeight,
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: hasAvatar
                        ? null
                        : const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [AppDesignTokens.accent, AppDesignTokens.accentDeep],
                          ),
                    image: hasAvatar ? DecorationImage(image: appNetworkImage(avatarUrl!), fit: BoxFit.cover) : null,
                  ),
                  child: hasAvatar ? null : const Icon(Symbols.person_rounded, size: 20, color: Colors.white),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (ready)
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppDesignTokens.inkOf(context)),
                        )
                      else
                        const AccountSkeleton(width: 96, height: 14),
                      if (chips.isNotEmpty || !ready) ...[
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            // 两个胶囊同一种描边样式：一描边一实底会读成两类标签。
                            // 站点名占余下的宽度，ID 按内容宽度：平分时站点名会被挤成「hanime1.c…」。
                            for (var i = 0; i < chips.length; i++) ...[
                              if (i > 0) const SizedBox(width: 6),
                              Flexible(
                                flex: i == 0 ? 1 : 0,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: pill,
                                  child: Text(chips[i], maxLines: 1, overflow: TextOverflow.ellipsis, style: caption),
                                ),
                              ),
                            ],
                            // ID 胶囊的位置先放一根骨架条。
                            if (!ready) ...[
                              if (chips.isNotEmpty) const SizedBox(width: 6),
                              const AccountSkeleton(width: 56, height: 18, radius: AppRadius.pill),
                            ],
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (widget._hasStatus) ...[
            const SizedBox(height: _statusGap),
            // 「加入于什么时候」只是顺带一提：不铺底、不描边，直接排一行灰字。
            // 描边的长条看起来像一个空输入框。
            SizedBox(
              height: _statusHeight,
              child: Align(alignment: Alignment.centerLeft, child: Text(account.joinedLabel!, maxLines: 1, overflow: TextOverflow.ellipsis, style: caption)),
            ),
          ],
        ],
      ),
    );
  }
}
