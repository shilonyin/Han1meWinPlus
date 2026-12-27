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
import '../../domain/relative_join_time.dart';
import '../account/account_actions.dart';
import '../account/account_controller.dart';
import '../account/account_skeleton.dart';
import '../settings/settings_controller.dart';
import '../shared/app_image_cache.dart';
import '../shared/press_scale.dart';
import 'shell_destination.dart';

/// 账号菜单里的各项。
enum AccountMenuAction { mine, login, accounts, settings, logout }

/// 菜单宽度：按内容定，不留右侧空白。
///
/// 头部要放头像 40 + 12 间距 + 用户名（15 号）+ 站点胶囊那一行，菜单项要放图标。
/// 图标 20 + 12 间距 + 最长的「账号管理」（14.5 号约 58）。200 宽时菜单项右侧会空出一半。
/// 半个菜单，看起来像文字没贴边。
///
/// 英文菜单项一律用短词（Profile / Accounts / Settings / Log Out），
/// 不能用「Account Management」这类长短语，156 的宽度装不下，会被截成省略号。
/// 菜单项本身用 Expanded + ellipsis 兜底，真变长时至少不会把文字挤到菜单外面。
const double _menuWidth = 156;

/// 未登录菜单的宽度：只有「我的 / 设置 / 登录」三项短文字，
/// 图标 20 + 间距 12 + 最长的「设置」约 29 + 两侧内边距各 10 ≈ 81，取 88 留出余量。
const double _menuWidthSignedOut = 88;

/// 菜单与头像之间的间隙，以及菜单四边的内边距。
const double _menuGap = 6;
const double _menuPadding = 10;

/// 菜单项的高度。项本身不再缩进，图标与上面的头像、状态条落在同一条左缘上。
const double _itemHeight = 32;

/// 头部一行的高度：头像 40；用户名 15 号加一行 10.5 号胶囊在应用主题的行高下约 44，
/// 取 48 留出余量（44 会溢出 2px）。
const double _avatarRowHeight = 48;

/// 状态条与上一行的间隙，以及它自己的高度。
const double _statusGap = 6;
const double _statusHeight = 18;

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
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: _menuOpen ? 1.0 : 0.0),
              duration: motionDuration(context, AppMotion.brief),
              curve: AppMotion.glide,
              builder: (context, progress, child) {
                final ink = AppDesignTokens.inkOf(context);
                final showRing = progress > 0.001;
                final ringColor = progress >= 0.999
                    ? ink
                    : ink.withValues(alpha: progress.clamp(0.0, 1.0));
                return Container(
                  width: AccountAvatarButton._ringSize,
                  height: AccountAvatarButton._ringSize,
                  // 画在上层的描边：不占布局，头像的占位和它跟窗口按钮的对齐都不变；
                  // 收起静止时保持为 null，不残留透明装饰层。
                  foregroundDecoration: showRing
                      ? BoxDecoration(
                          shape: BoxShape.circle,
                          // 用文字色而不是主题色：主题色的环压在主题色的头像上几乎看不出来。
                          border: Border.all(color: ringColor, width: 2),
                        )
                      : null,
                  child: child,
                );
              },
              child: Center(
                child: Container(
                  width: AccountAvatarButton._avatarSize,
                  height: AccountAvatarButton._avatarSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: hasAvatar
                        ? null
                        : LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              AppDesignTokens.accentOf(context),
                              Color.lerp(
                                AppDesignTokens.accentOf(context),
                                Colors.black,
                                0.18,
                              )!,
                            ],
                          ),
                    image: hasAvatar
                        ? DecorationImage(
                            image: appNetworkImage(avatarUrl!),
                            fit: BoxFit.cover,
                          )
                        : null,
                  ),
                  child: hasAvatar
                      ? null
                      : Icon(
                          Symbols.person_rounded,
                          size: 18,
                          color: AppDesignTokens.onAccentOf(context),
                        ),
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
    // 以头像的**中心**为锚，菜单在头像下方水平居中、留一段间隙。
    //
    // `showMenu` 的 position 语义（见 `_PopupMenuRouteLayout.getPositionForChild`）：
    // left/right 是**菜单自己**到屏幕左/右边缘的距离 —— left > right 时菜单右对齐到
    // position.right，left < right 时左对齐到 position.left。
    // 原来直接把 `anchor` 的 left/right 传进去：那两个已经是到屏幕边缘的距离
    // （头像靠右时 left=1410、right=150），left > right 于是菜单右对齐到 150，
    // 右侧空出一大截。让菜单自己的左右边距相等，菜单才落在 `position.toRect()` 的中心。
    //
    // 头像宽度 = overlay 宽 − 左距 − 右距。
    final centerX = anchor.left + (overlay.size.width - anchor.left - anchor.right) / 2;
    // 面板宽度跟着登录态走：未登录只有三项短文字（图标 20 + 12 + 「设置」约 29），
    // 用已登录那档 156 会在右侧空出小半截，看着像文字没贴边。
    // 已登录要放下头部那一行（头像 40 + 12 + 用户名 + 站点胶囊），仍用 [_menuWidth]。
    final panelWidth = account == null ? _menuWidthSignedOut : _menuWidth;
    final menuLeft = centerX - panelWidth / 2;
    final menuRight = overlay.size.width - (centerX + panelWidth / 2);
    final action = await showMenu<AccountMenuAction>(
      context: context,
      popUpAnimationStyle: opening == Duration.zero
          ? AnimationStyle.noAnimation
          : AnimationStyle(
              duration: opening,
              reverseDuration: motionDuration(context, AppMotion.instant),
              curve: AppMotion.glide,
              reverseCurve: AppMotion.crispExit,
            ),
      position: RelativeRect.fromLTRB(
        menuLeft,
        anchor.top + _menuGap,
        menuRight,
        anchor.bottom - _menuGap,
      ),
      menuPadding: const EdgeInsets.all(_menuPadding),
      // 宽度写死：居中靠这里算出左缘，宽度若交给 `IntrinsicWidth` 自适应就拿不到了。
      constraints: BoxConstraints(minWidth: panelWidth, maxWidth: panelWidth),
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
    TopNavTransition.reset();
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
              // 必须用 Expanded 包住：Row 里的 Text 默认按自身固有宽度撑开，
              // 单给 ellipsis 不会生效。菜单宽度固定 156，英文的
              // 「Account Management」这类长标签会直接把文字挤出菜单右缘。
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                    color: danger ? scheme.error : AppDesignTokens.inkOf(context),
                  ),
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
    final l10n = AppLocalizations.of(context)!;
    final account = widget.account;
    final scheme = Theme.of(context).colorScheme;
    final name = accountDisplayName(account, l10n);
    final avatarUrl = account.avatarUrl;
    final hasAvatar = avatarUrl?.isNotEmpty == true;
    final siteHost = widget.siteHost;
    // 资料还没回来：名字和站上的 ID 都还不知道，这两处先放占位骨架，不写「已登录」。
    final ready = hasAccountProfile(account);
    // 只放站点胶囊：ID 胶囊会和它抢宽度，站点名被挤成省略号（实测「hanim…」）。
    // 胶囊字号必须明显小于用户名：两者同一行时字号接近会读成一样重，分不出主次。
    final chips = [
      if (siteHost != null && siteHost.isNotEmpty) siteHost,
    ];
    final caption = TextStyle(fontSize: 9, letterSpacing: .2, color: AppDesignTokens.inkSubtleOf(context));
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
                        : LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              AppDesignTokens.accentOf(context),
                              Color.lerp(
                                AppDesignTokens.accentOf(context),
                                Colors.black,
                                0.18,
                              )!,
                            ],
                          ),
                    image: hasAvatar ? DecorationImage(image: appNetworkImage(avatarUrl!), fit: BoxFit.cover) : null,
                  ),
                  child: hasAvatar
                      ? null
                      : Icon(
                          Symbols.person_rounded,
                          size: 20,
                          color: AppDesignTokens.onAccentOf(context),
                        ),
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
                            // 站点胶囊按内容宽度排，不再 flex 撑满整行。
                            for (final chip in chips)
                              Flexible(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: pill,
                                  child: Text(chip, maxLines: 1, overflow: TextOverflow.ellipsis, style: caption),
                                ),
                              ),
                            // 资料还没回来：胶囊的位置先放一根骨架条。
                            if (!ready) ...[
                              if (chips.isNotEmpty) const SizedBox(width: 6),
                              const AccountSkeleton(width: 56, height: 14, radius: AppRadius.pill),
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
              child: Align(
                alignment: Alignment.centerLeft,
                // 站点的「加入於 N 年前」是中文原文，切成英文界面后这一行仍是中文。
                // 能识别的相对时间按当前语言重排；认不出就显示原文，
                // 宁可留着中文，也不要显示一句拼坏的话。
                child: Text(
                  _joinedText(context, account.joinedLabel, l10n),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: caption,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 把站点的「加入时间」原文换成本地化文案，认不出时返回原文。
String _joinedText(BuildContext context, String? raw, AppLocalizations l10n) {
  final parsed = parseJoinLabel(raw);
  if (parsed == null) return raw ?? '';
  return switch (parsed.unit) {
    RelativeUnit.year => l10n.joinedYearsAgo(parsed.value),
    RelativeUnit.month => l10n.joinedMonthsAgo(parsed.value),
    RelativeUnit.day => l10n.joinedDaysAgo(parsed.value),
    RelativeUnit.hour => l10n.joinedHoursAgo(parsed.value),
    RelativeUnit.minute => l10n.joinedMinutesAgo(parsed.value),
  };
}
