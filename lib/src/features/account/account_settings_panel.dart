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
import '../../domain/models/account.dart';
import '../../domain/models/library.dart';
import '../../domain/models/video.dart';
import '../shared/app_image_cache.dart';
import '../shared/app_toast.dart';
import '../shared/hero_theme.dart';
import '../shared/press_scale.dart';
import '../shared/video_card.dart';
import 'account_controller.dart';

String _settingsTr(BuildContext context, String zh, String tw, String en) {
  final locale = Localizations.localeOf(context);
  if (locale.languageCode == 'en') return en;
  final isTw =
      locale.scriptCode == 'Hant' ||
      const {'TW', 'HK', 'MO'}.contains(locale.countryCode);
  return isTw ? tw : zh;
}

/// 官网同款「账户设置」内嵌视图（复刻 `hanime1.me/user/<id>/edit`）。
///
/// 支持 `0 首页`（同屏纵向排布编辑个人档案 + 更改密码 + 账号管理）、
/// `1 编辑个人档案`、`2 更改密码`、`3 账号管理` 四个子页签。
class AccountSettingsPanel extends ConsumerStatefulWidget {
  const AccountSettingsPanel({
    super.key,
    required this.account,
    required this.subTab,
  });

  final Account account;
  final int subTab;

  @override
  ConsumerState<AccountSettingsPanel> createState() =>
      _AccountSettingsPanelState();
}

class _AccountSettingsPanelState extends ConsumerState<AccountSettingsPanel> {
  late final TextEditingController _nameController = TextEditingController(
    text: widget.account.name ?? '',
  );
  late final TextEditingController _emailController = TextEditingController(
    text: widget.account.email ?? '',
  );
  final TextEditingController _oldPasswordController = TextEditingController();
  final TextEditingController _newPasswordController = TextEditingController();
  final TextEditingController _confirmPasswordController =
      TextEditingController();

  bool _savingProfile = false;
  bool _savingPassword = false;

  @override
  void didUpdateWidget(covariant AccountSettingsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.account.id != widget.account.id) {
      _nameController.text = widget.account.name ?? '';
      _emailController.text = widget.account.email ?? '';
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _oldPasswordController.dispose();
    _newPasswordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  InputDecoration _fieldDecoration(BuildContext context, String hint) =>
      InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(
          fontSize: 13,
          color: AppDesignTokens.inkMutedOf(context),
        ),
        filled: true,
        fillColor: AppDesignTokens.fieldFillOf(context),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          borderSide: BorderSide(color: AppDesignTokens.strokeOf(context)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          borderSide: BorderSide(color: AppDesignTokens.strokeOf(context)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          borderSide: BorderSide(color: AppDesignTokens.accentOf(context)),
        ),
      );

  Future<void> _submitProfile() async {
    if (_savingProfile) return;
    final name = _nameController.text.trim();
    final email = _emailController.text.trim();
    if (name.isEmpty || email.isEmpty) {
      showAppToast(
        context,
        _settingsTr(
          context,
          '请填写用户名和电子邮箱',
          '請填寫使用者名稱與電子信箱',
          'Please enter username and email',
        ),
      );
      return;
    }
    final notifier = ref.read(accountProvider.notifier);
    setState(() => _savingProfile = true);
    try {
      await notifier.updateProfile(name, email);
      if (!mounted) return;
      showAppToast(
        context,
        _settingsTr(context, '个人档案已更新', '個人檔案已更新', 'Profile updated'),
        icon: Symbols.check_circle_rounded,
      );
    } catch (error) {
      if (!mounted) return;
      showAppToast(
        context,
        AppLocalizations.of(context)!.loadFailed('$error'),
      );
    } finally {
      if (mounted) setState(() => _savingProfile = false);
    }
  }

  Future<void> _submitPassword() async {
    if (_savingPassword) return;
    final oldPwd = _oldPasswordController.text;
    final newPwd = _newPasswordController.text;
    final confirmPwd = _confirmPasswordController.text;
    if (oldPwd.isEmpty || newPwd.isEmpty || confirmPwd.isEmpty) {
      showAppToast(
        context,
        _settingsTr(
          context,
          '请填写完整密码信息',
          '請填寫完整密碼資訊',
          'Please fill in all password fields',
        ),
      );
      return;
    }
    if (newPwd != confirmPwd) {
      showAppToast(
        context,
        _settingsTr(
          context,
          '两次输入的新密码不一致',
          '兩次輸入的新密碼不一致',
          'New passwords do not match',
        ),
      );
      return;
    }
    final notifier = ref.read(accountProvider.notifier);
    setState(() => _savingPassword = true);
    try {
      await notifier.updatePassword(oldPwd, newPwd, confirmPwd);
      if (!mounted) return;
      _oldPasswordController.clear();
      _newPasswordController.clear();
      _confirmPasswordController.clear();
      showAppToast(
        context,
        _settingsTr(context, '密码已更新', '密碼已更新', 'Password updated'),
        icon: Symbols.check_circle_rounded,
      );
    } catch (error) {
      if (!mounted) return;
      showAppToast(
        context,
        AppLocalizations.of(context)!.loadFailed('$error'),
      );
    } finally {
      if (mounted) setState(() => _savingPassword = false);
    }
  }

  Widget _buildProfileSection(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      key: const Key('account_settings_profile_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _settingsTr(context, '编辑个人档案', '編輯個人檔案', 'Edit Profile'),
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: AppDesignTokens.inkOf(context),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          _settingsTr(
            context,
            '编辑你在 Hanime1 上显示的用户名以及登录时使用的电子邮箱。',
            '編輯你在 Hanime1 上顯示的使用者名稱以及登入時使用的電子信箱。',
            'Edit your display username and login email on Hanime1.',
          ),
          style: TextStyle(
            fontSize: 13,
            color: AppDesignTokens.inkSubtleOf(context),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          key: const Key('account_settings_name_field'),
          controller: _nameController,
          decoration: _fieldDecoration(context, l10n.username),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('account_settings_email_field'),
          controller: _emailController,
          keyboardType: TextInputType.emailAddress,
          decoration: _fieldDecoration(context, l10n.email),
        ),
        const SizedBox(height: 16),
        PressScale(
          enabled: !_savingProfile,
          child: FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size(double.infinity, 44),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
            ),
            onPressed: _savingProfile ? null : () => unawaited(_submitProfile()),
            child: _savingProfile
                ? const SizedBox.square(
                    dimension: 20,
                    child: M3EContainedLoadingIndicator(),
                  )
                : Text(
                    _settingsTr(context, '更新个人档案', '更新個人檔案', 'Update Profile'),
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildPasswordSection(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      key: const Key('account_settings_password_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.changePassword,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: AppDesignTokens.inkOf(context),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          _settingsTr(
            context,
            '更改你在 Hanime1 上登录时输入的密码。',
            '更改你在 Hanime1 上登入時輸入的密碼。',
            'Change your Hanime1 account password.',
          ),
          style: TextStyle(
            fontSize: 13,
            color: AppDesignTokens.inkSubtleOf(context),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _oldPasswordController,
          obscureText: true,
          decoration: _fieldDecoration(context, l10n.oldPassword),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _newPasswordController,
          obscureText: true,
          decoration: _fieldDecoration(context, l10n.newPassword),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _confirmPasswordController,
          obscureText: true,
          decoration: _fieldDecoration(context, l10n.confirmNewPassword),
        ),
        const SizedBox(height: 16),
        PressScale(
          enabled: !_savingPassword,
          child: FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size(double.infinity, 44),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
            ),
            onPressed: _savingPassword
                ? null
                : () => unawaited(_submitPassword()),
            child: _savingPassword
                ? const SizedBox.square(
                    dimension: 20,
                    child: M3EContainedLoadingIndicator(),
                  )
                : Text(
                    l10n.changePassword,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildAccountsSection(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final accounts =
        ref.watch(accountsProvider).valueOrNull ?? const <Account>[];
    final activeId = widget.account.id;
    return Column(
      key: const Key('account_settings_accounts_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                l10n.accountManage,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: AppDesignTokens.inkOf(context),
                ),
              ),
            ),
            PressScale(
              child: OutlinedButton.icon(
                onPressed: () => context.push('/login'),
                icon: const Icon(Symbols.person_add_rounded, size: 16),
                label: Text(l10n.addAccount),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        DecoratedBox(
          decoration: BoxDecoration(
            color: heroCardFillOf(context),
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: AppDesignTokens.strokeOf(context)),
          ),
          child: accounts.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    widget.account.name ?? widget.account.email ?? activeId ?? '',
                    style: TextStyle(
                      fontSize: 13,
                      color: AppDesignTokens.inkSubtleOf(context),
                    ),
                  ),
                )
              : Column(
                  children: [
                    for (var i = 0; i < accounts.length; i++) ...[
                      if (i > 0)
                        Divider(
                          height: 1,
                          color: AppDesignTokens.dividerOf(context),
                        ),
                      _SavedAccountRow(
                        item: accounts[i],
                        active: accounts[i].id == activeId,
                        onActivate: accounts[i].id == activeId
                            ? null
                            : () => unawaited(
                                ref
                                    .read(accountProvider.notifier)
                                    .activate(accounts[i]),
                              ),
                        onRemove: accounts[i].id == null
                            ? null
                            : () => unawaited(
                                ref
                                    .read(accountProvider.notifier)
                                    .remove(accounts[i]),
                              ),
                      ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final sections = switch (widget.subTab) {
      1 => <Widget>[_buildProfileSection(context)],
      2 => <Widget>[_buildPasswordSection(context)],
      3 => <Widget>[_buildAccountsSection(context)],
      _ => <Widget>[
        _buildProfileSection(context),
        _buildPasswordSection(context),
        _buildAccountsSection(context),
      ],
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < sections.length; i++) ...[
          if (i > 0) const SizedBox(height: 32),
          sections[i],
        ],
      ],
    );
  }
}

class _SavedAccountRow extends StatelessWidget {
  const _SavedAccountRow({
    required this.item,
    required this.active,
    this.onActivate,
    this.onRemove,
  });

  final Account item;
  final bool active;
  final VoidCallback? onActivate;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final hasAvatar = item.avatarUrl?.isNotEmpty == true;
    final displayName = item.name?.isNotEmpty == true
        ? item.name!
        : (item.email?.isNotEmpty == true ? item.email! : item.id ?? '');
    return PressScale(
      enabled: onActivate != null,
      child: InkWell(
        onTap: onActivate,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: AppDesignTokens.fieldFillOf(context),
                backgroundImage: hasAvatar
                    ? appNetworkImage(item.avatarUrl!)
                    : null,
                child: hasAvatar
                    ? null
                    : Icon(
                        Symbols.person_rounded,
                        size: 18,
                        color: AppDesignTokens.inkMutedOf(context),
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppDesignTokens.inkOf(context),
                      ),
                    ),
                    if (item.email?.isNotEmpty == true) ...[
                      const SizedBox(height: 4),
                      Text(
                        item.email!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: AppDesignTokens.inkSubtleOf(context),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (active)
                Icon(
                  Symbols.check_circle_rounded,
                  size: 18,
                  fill: 1,
                  color: AppDesignTokens.accentOf(context),
                ),
              if (onRemove != null) ...[
                const SizedBox(width: 8),
                PressScale(
                  child: IconButton(
                    tooltip: l10n.removeAccount,
                    onPressed: onRemove,
                    icon: Icon(
                      Symbols.remove_circle_rounded,
                      size: 18,
                      color: AppDesignTokens.inkSubtleOf(context),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 官网同款「订阅内容」内嵌视图：顶部展示已关注作者列表，下方展示订阅作者最新影片动态。
class AccountSubscriptionsPanel extends StatelessWidget {
  const AccountSubscriptionsPanel({
    super.key,
    required this.artists,
    required this.videos,
    this.searchQuery = '',
  });

  final List<SubscribedArtist> artists;
  final List<VideoCard> videos;
  final String searchQuery;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final needle = searchQuery.trim().toLowerCase();
    final filteredArtists = needle.isEmpty
        ? artists
        : artists
              .where((a) => a.name.toLowerCase().contains(needle))
              .toList(growable: false);
    final filteredVideos = needle.isEmpty
        ? videos
        : videos
              .where(
                (v) =>
                    v.title.toLowerCase().contains(needle) ||
                    (v.artist?.toLowerCase().contains(needle) ?? false),
              )
              .toList(growable: false);

    return Column(
      key: const Key('account_subscriptions_panel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                _settingsTr(
                  context,
                  '已关注的作者 (${filteredArtists.length})',
                  '已關注的作者 (${filteredArtists.length})',
                  'Subscribed Artists (${filteredArtists.length})',
                ),
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AppDesignTokens.inkOf(context),
                ),
              ),
            ),
            PressScale(
              child: TextButton.icon(
                onPressed: () => context.push('/library/subscriptions'),
                icon: const Icon(Symbols.subscriptions_rounded, size: 16),
                label: Text(l10n.viewAll),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (filteredArtists.isEmpty)
          DecoratedBox(
            decoration: BoxDecoration(
              color: heroCardFillOf(context),
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Icon(
                    Symbols.group_rounded,
                    size: 20,
                    color: AppDesignTokens.inkSubtleOf(context),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    needle.isNotEmpty
                        ? _settingsTr(
                            context,
                            '没有匹配的作者',
                            '沒有符合的作者',
                            'No matching artists',
                          )
                        : l10n.noFollowedArtists,
                    style: TextStyle(
                      fontSize: 13,
                      color: AppDesignTokens.inkSubtleOf(context),
                    ),
                  ),
                ],
              ),
            ),
          )
        else
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final artist in filteredArtists)
                _SubscriptionArtistChip(artist: artist),
            ],
          ),
        if (filteredVideos.isNotEmpty) ...[
          const SizedBox(height: 24),
          Text(
            _settingsTr(context, '最新更新', '最新更新', 'Latest Uploads'),
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: AppDesignTokens.inkOf(context),
            ),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = AppResponsive.columnsFor(
                availableWidth: constraints.maxWidth,
                minCardWidth: 240,
                maxColumns: 6,
              );
              return VideoCardGrid(
                videos: filteredVideos,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                usePageGutter: false,
                cardsPerRow: columns,
                itemBuilder: (context, index, video, horizontal) =>
                    VideoCardTile(video: video, horizontal: horizontal),
              );
            },
          ),
        ],
      ],
    );
  }
}

class _SubscriptionArtistChip extends StatelessWidget {
  const _SubscriptionArtistChip({required this.artist});

  final SubscribedArtist artist;

  @override
  Widget build(BuildContext context) {
    final hasAvatar = artist.avatarUrl?.isNotEmpty == true;
    return PressScale(
      scale: 0.96,
      child: Material(
        color: heroCardFillOf(context),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.pill),
          onTap: () => context.push(
            Uri(
              path: '/author',
              queryParameters: {'name': artist.name},
            ).toString(),
          ),
          child: Container(
            padding: const EdgeInsets.fromLTRB(8, 4, 12, 4),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.pill),
              border: Border.all(color: AppDesignTokens.strokeOf(context)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 14,
                  backgroundColor: AppDesignTokens.fieldFillOf(context),
                  backgroundImage: hasAvatar
                      ? appNetworkImage(artist.avatarUrl!)
                      : null,
                  child: hasAvatar
                      ? null
                      : Icon(
                          Symbols.person_rounded,
                          size: 14,
                          color: AppDesignTokens.inkMutedOf(context),
                        ),
                ),
                const SizedBox(width: 8),
                Text(
                  artist.name,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppDesignTokens.inkOf(context),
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
