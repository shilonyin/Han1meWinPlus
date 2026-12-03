import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import '../../domain/models/video_title.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../core/app_design_tokens.dart';
import '../shared/app_image_cache.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../l10n/app_localizations.dart';
import '../../domain/models/account.dart';
import '../../domain/models/library.dart';
import '../../data/local/watch_repository.dart';
import '../../data/local/library_repository.dart';
import '../shared/brand_panel.dart';
import '../shared/fade_slide_in.dart';
import '../shared/press_scale.dart';
import 'account_actions.dart';
import 'account_skeleton.dart';
import 'account_controller.dart';
import '../../core/app_dialog.dart';
import '../settings/settings_controller.dart';
import '../../core/app_shell.dart';
import '../shared/app_top_bar.dart';

/// 资料卡横幅的高度，以及压在它下缘的头像半径：头像一看见就是这张卡的主角。
const double _bannerHeight = 160;
const double _avatarRadius = 44;

/// 头像外那一圈面板色的环：让头像从横幅里「浮」出来。
const double _avatarRing = 4;

/// 头像连环一起的直径。
const double _avatarSize = (_avatarRadius + _avatarRing) * 2;

/// 横幅用头像放大铺满时的模糊半径：看不出原图的像素块，又不至于糊成一团。
const double _bannerBlur = 18;

/// 窗口不到这个宽度时，两栏卡片上下排，四张统计卡排成两行。
const double _twoColumnMinWidth = 720;

/// 头像右下角编辑钮的大小。
const Size _editButtonSize = Size(32, 32);

/// 没有观看记录、没有关注时内容区的高度：留出图标加一句话的位置。
const double _emptyHeight = 168;

/// 「我的」：顶部资料卡（横幅 / 头像 / 账号操作 + 三格统计条），下面是整行的「我的口味」、
/// 四张统计卡，最下面是「最近观看」与「关注更新」两栏。
///
/// 版式照 YumeZone 的个人主页。数据、跳转和账号操作沿用原来的：每个卡片上写明了它守着什么。
class AccountPage extends ConsumerStatefulWidget {
  const AccountPage({super.key});

  @override
  ConsumerState<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends ConsumerState<AccountPage> {
  @override
  void initState() {
    super.initState();
    // 资料还没回来就趁进这一页补拉一下：用户名此刻显示的是占位骨架。
    Future.microtask(() => ref.read(accountProvider.notifier).ensureProfile());
  }

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(accountProvider).valueOrNull;
    final library = ref.watch(libraryProvider).valueOrNull;
    final watch = ref.watch(watchProvider).valueOrNull;
    final continueItems = watch?.continueItems ?? const <WatchProgress>[];
    final histories = watch?.histories ?? const <WatchHistory>[];
    final artists = library?.artists ?? const <SubscribedArtist>[];
    final favorites = library?.favorites ?? const <FollowingVideo>[];
    final watchLater = library?.watchLater ?? const <FollowingVideo>[];
    // 只数最近 30 天的观看记录，和「观看统计」卡片上的口径一致。
    final monthAgo = DateTime.now().subtract(const Duration(days: 30)).millisecondsSinceEpoch;
    final recentCount = histories.where((item) => item.createdAt >= monthAgo).length;
    // 平均好评率：rating 是 '100%' 这类字符串，取不到就按 0 处理。
    final ratings = favorites
        .map((item) => int.tryParse((item.rating ?? '').replaceAll('%', '').trim()))
        .whereType<int>()
        .toList(growable: false);
    final avgRating = ratings.isEmpty ? 0 : (ratings.reduce((a, b) => a + b) / ratings.length).round();
    // 「我的评分」卡放最高好评率：平均好评率已经在「我的口味」卡里，同一个数字不在一屏里出现两次。
    final topRating = ratings.isEmpty ? 0 : ratings.reduce((a, b) => a > b ? a : b);
    // 站点胶囊读设置里的真实域名，不写死一个。
    final baseUrl = ref.watch(settingsProvider).valueOrNull?.resolvedBaseUrl;
    final siteHost = Uri.tryParse(baseUrl ?? '')?.host;
    final narrow = MediaQuery.sizeOf(context).width < _twoColumnMinWidth;

    final statCards = [
      _StatCard(icon: Symbols.bar_chart_rounded, label: '观看统计', value: '$recentCount', caption: '最近 30 天', onTap: () => context.push('/stats')),
      _StatCard(icon: Symbols.watch_later_rounded, label: '稍后再看', value: '${watchLater.length}', caption: '部', onTap: () => context.push('/library')),
      _StatCard(
        icon: Symbols.star_rounded,
        label: '我的评分',
        value: ratings.isEmpty ? '—' : '$topRating%',
        caption: ratings.isEmpty ? '暂无评分' : '最高好评率',
        onTap: () => context.push('/library/favorites'),
      ),
      _StatCard(icon: Symbols.favorite_rounded, label: '我的关注', value: '${artists.length}', caption: '位作者', onTap: () => context.push('/library/subscriptions')),
    ];

    // 内容限宽居中：参考图是居中的窄栏，像一张个人名片；铺满宽屏时四张小卡各只装一个数字。
    final contentWidth = AppResponsive.contentWidthFor(MediaQuery.sizeOf(context).width, cap: _contentCap);
    final recentHeader = _sectionHeader(
      context,
      icon: Symbols.history_rounded,
      title: '最近观看',
      extra: '共 ${continueItems.length} 条',
      trailing: PressScale(
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          onTap: () => context.push('/library/history'),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Text('全部 ›', style: _captionStyle(context)),
          ),
        ),
      ),
    );
    // 不放页头：主导航常驻，返回与页面名都不必再占一行，资料卡直接贴到内容区顶端。
    return Scaffold(
      body: ListView(
        // 大屏由 AppShell 让出导航高度，这里只留内容自己的呼吸间距；
        // 窄屏没有外壳让位，要自己避开窗口右上角的按钮带（与 AppTopBar 同一个值）。
        padding: EdgeInsets.fromLTRB(
          24,
          permanentNavigationDrawer(context) ? _pageInsetTop : AppTopBar.controlsInset + 12,
          24,
          _pageInsetBottom,
        ),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: contentWidth),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FadeSlideIn(
                    child: _ProfileCard(
                      account: account,
                      siteHost: siteHost,
                      narrow: narrow,
                      collectionCount: favorites.length,
                      followCount: artists.length,
                      watchedCount: histories.length,
                    ),
                  ),
                  const SizedBox(height: _sectionGap),
                  FadeSlideIn(order: 1, child: _TasteCard(favorites: favorites, avgRating: avgRating, narrow: narrow)),
                  const SizedBox(height: _sectionGap),
                  // 四张统计卡：宽屏一行四张，窄屏两行两列。数值一律取真实本地数据。
                  FadeSlideIn(
                    order: 2,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final perRow = narrow ? 2 : 4;
                        // 宽度按网格间距算：窄屏两列排下来，第二行与第一行左右对齐。
                        final w = (constraints.maxWidth - _gridGap * (perRow - 1)) / perRow;
                        return Wrap(
                          spacing: _gridGap,
                          runSpacing: _gridGap,
                          children: [for (final card in statCards) SizedBox(width: w, child: card)],
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: _sectionGap),
                  // 底部两栏：左边「最近观看」，右边「关注更新」。两栏各自按内容定高度，
                  // 不强行等高，卡片里不留一截空白。
                  FadeSlideIn(
                    order: 3,
                    child: narrow
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [recentHeader, const SizedBox(height: 12), _recentCard()]),
                              const SizedBox(height: _sectionGap),
                              _updates(context, artists),
                            ],
                          )
                        : Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                flex: 3,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [recentHeader, const SizedBox(height: 12), _recentCard()],
                                ),
                              ),
                              const SizedBox(width: _columnGap),
                              Expanded(flex: 2, child: _updates(context, artists)),
                            ],
                          ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _recentCard() => _Card(
        radius: AppRadius.md,
        padding: const EdgeInsets.all(12),
        child: _RecentWatchGrid(items: ref.watch(watchProvider).valueOrNull?.continueItems ?? const <WatchProgress>[]),
      );

  /// 「关注更新」一栏：标题在卡片外，和左边「最近观看」的标题同一行、同一样式。
  Widget _updates(BuildContext context, List<SubscribedArtist> artists) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 标题前带图标：和左栏一样，一眼看得出右边是另一个区块。
          _sectionHeader(context, icon: Symbols.group_rounded, title: '关注更新'),
          const SizedBox(height: 12),
          _UpdateCard(artists: artists.take(4).toList()),
        ],
      );

  /// 底部两栏的标题行：定高，左边带图标的「最近观看」和右边的「关注更新」下面的卡片才能顶边对齐。
  Widget _sectionHeader(BuildContext context, {required IconData icon, required String title, String? extra, Widget? trailing}) => SizedBox(
        height: _sectionHeaderHeight,
        child: Row(
          children: [
            Icon(icon, size: 18, color: AppDesignTokens.inkSubtleOf(context)),
            const SizedBox(width: 8),
            Text(title, style: _titleStyle(context)),
            if (extra != null) ...[
              const SizedBox(width: 10),
              Text(extra, style: _captionStyle(context)),
            ],
            const Spacer(),
            if (trailing != null) trailing,
          ],
        ),
      );
}

/// 两栏标题行的高度：两栏都用同一个值。
const double _sectionHeaderHeight = 28;

/// 底部两栏之间的间距：比卡片之间宽一档，左边「全部 ›」和右边「关注更新」才不会读成一句话。
const double _columnGap = 32;

/// 内容的最大宽度。
const double _contentCap = 1200.0;

/// 大区块之间的间距：资料卡、口味卡、四宫格、底部两栏之间都用这一个值。
///
/// 比网格内部的间距宽一档：区块之间要读得出「换了一段」，四张并排的统计卡又该是紧凑的一组。
const double _sectionGap = 28.0;

/// 四宫格内部的间距：宽屏一行四张、窄屏两行两列都用它，横竖一致。
const double _gridGap = 20.0;

/// 内容区顶部与底部的留白。顶部比区块间距略小一点：导航条本身已经有分量，
/// 再加满一档会显得内容被推下去；底部给足，滚到底时最后一张卡不贴着窗口边。
const double _pageInsetTop = 20.0;
const double _pageInsetBottom = 40.0;

TextStyle _titleStyle(BuildContext context) => TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppDesignTokens.inkOf(context));

TextStyle _captionStyle(BuildContext context) => TextStyle(fontSize: 12, color: AppDesignTokens.inkSubtleOf(context));

/// 这一页的卡片外观：面板底色加一道细描边。
///
/// 参考图靠细描边给卡片分层；深色主题下面板与页面底色很接近，这道描边也让卡片分得清。
BoxDecoration _cardDecoration(BuildContext context, {double radius = AppRadius.md}) => BoxDecoration(
      color: AppDesignTokens.surfaceOf(context),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: AppDesignTokens.strokeOf(context)),
    );

/// 这一页的一张卡片。
class _Card extends StatelessWidget {
  const _Card({required this.child, this.padding, this.radius = AppRadius.md});

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final double radius;

  @override
  Widget build(BuildContext context) => Container(
        padding: padding,
        decoration: _cardDecoration(context, radius: radius),
        child: child,
      );
}

/// 顶部资料卡：横幅、压在横幅下缘的头像、用户名与元信息、右侧两个按钮，下面一条三格统计。
class _ProfileCard extends StatelessWidget {
  const _ProfileCard({this.account, this.siteHost, this.narrow = false, required this.collectionCount, required this.followCount, required this.watchedCount});

  final Account? account;
  final String? siteHost;

  /// 窗口较窄时按钮排到文字下面。
  final bool narrow;
  final int collectionCount;
  final int followCount;
  final int watchedCount;

  @override
  Widget build(BuildContext context) {
    final account = this.account;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: _cardDecoration(context, radius: AppRadius.lg),
      child: account == null
          ? const _SignedOutProfile()
          : _SignedInProfile(
              account: account,
              siteHost: siteHost,
              narrow: narrow,
              collectionCount: collectionCount,
              followCount: followCount,
              watchedCount: watchedCount,
            ),
    );
  }
}

/// 已登录时的资料卡内容。
class _SignedInProfile extends ConsumerWidget {
  const _SignedInProfile({required this.account, this.siteHost, this.narrow = false, required this.collectionCount, required this.followCount, required this.watchedCount});

  final Account account;
  final String? siteHost;

  /// 窗口较窄时按钮排到文字下面。
  final bool narrow;
  final int collectionCount;
  final int followCount;
  final int watchedCount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final panel = AppDesignTokens.surfaceOf(context);
    final hasAvatar = account.avatarUrl?.isNotEmpty == true;
    final name = accountDisplayName(account, l10n);
    // 资料还没回来：用户名先放占位骨架，不写「已登录」。
    final ready = hasAccountProfile(account);
    // 元信息只放账号上真有的字段。
    final meta = [
      if (account.email?.isNotEmpty == true) account.email!,
      if (account.joinedLabel?.isNotEmpty == true) account.joinedLabel!,
    ];
    final siteHost = this.siteHost;
    final identity = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            if (ready)
              Flexible(
                child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: AppDesignTokens.inkOf(context))),
              )
            else
              const AccountSkeleton(width: 150, height: 24, radius: AppRadius.sm),
            if (siteHost != null && siteHost.isNotEmpty) ...[
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Text(siteHost, style: _captionStyle(context)),
              ),
            ],
          ],
        ),
        if (meta.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(meta.join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: AppDesignTokens.inkSubtleOf(context))),
        ],
      ],
    );
    final actions = Wrap(
      spacing: 10,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        PressScale(
          child: OutlinedButton.icon(
            onPressed: () => context.push('/settings'),
            icon: const Icon(Symbols.settings_rounded, size: 18),
            label: Text(l10n.settings),
          ),
        ),
        PressScale(
          child: FilledButton.icon(
            onPressed: () => context.push('/library'),
            icon: const Icon(Symbols.bookmark_rounded, size: 18),
            label: const Text('稍后再看'),
          ),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 横幅加半个身位的头像一起放进这一块：头像整颗都在可点击的范围里。
        // 伸到边界外的那一半是不响应点击的，头像是这张卡的主角，不能有半颗点不动。
        SizedBox(
          height: _bannerHeight + _avatarSize / 2,
          child: Stack(
          children: [
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: _bannerHeight,
              child: hasAvatar
                  ? ImageFiltered(
                      imageFilter: ImageFilter.blur(sigmaX: _bannerBlur, sigmaY: _bannerBlur),
                      child: Image(
                        image: appNetworkImage(account.avatarUrl!),
                        fit: BoxFit.cover,
                        errorBuilder: (context, error, stackTrace) => const BrandPanel(showWordmark: false),
                      ),
                    )
                  : const BrandPanel(showWordmark: false),
            ),
            // 账号管理 / 编辑资料 / 改密码 / 退出登录都是真功能，收进这一个菜单，卡片保持干净。
            Positioned(
              right: 12,
              top: 12,
              child: PopupMenuButton<String>(
                tooltip: MaterialLocalizations.of(context).popupMenuLabel,
                icon: Icon(Symbols.more_horiz_rounded, size: 20),
                style: IconButton.styleFrom(
                  backgroundColor: Colors.black.withValues(alpha: .38),
                  foregroundColor: Colors.white,
                  minimumSize: const Size(36, 36),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: EdgeInsets.zero,
                ),
                onSelected: (value) => switch (value) {
                  'account' => unawaited(showAccountManageSheet(context, ref)),
                  'profile' => unawaited(_showEditProfile(context, account)),
                  'password' => unawaited(_showChangePassword(context)),
                  'downloads' => context.push('/cache'),
                  'logout' => unawaited(confirmAndLogout(context, ref)),
                  _ => null,
                },
                itemBuilder: (context) => [
                  PopupMenuItem<String>(value: 'account', child: Text(l10n.accountManage)),
                  PopupMenuItem<String>(value: 'profile', child: Text(l10n.editProfile)),
                  PopupMenuItem<String>(value: 'password', child: Text(l10n.changePassword)),
                  const PopupMenuItem<String>(value: 'downloads', child: Text('下载管理')),
                  PopupMenuItem<String>(value: 'logout', child: Text(l10n.logout)),
                ],
              ),
            ),
            Positioned(
              left: 20,
              bottom: 0,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  PressScale(
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => unawaited(_openProfile(context, ref, account)),
                      child: Container(
                        decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: panel, width: _avatarRing)),
                        child: CircleAvatar(
                          radius: _avatarRadius,
                          backgroundColor: AppDesignTokens.fieldFillOf(context),
                          backgroundImage: hasAvatar ? appNetworkImage(account.avatarUrl!) : null,
                          child: hasAvatar ? null : Icon(Symbols.person_rounded, size: 40, color: AppDesignTokens.inkSubtleOf(context)),
                        ),
                      ),
                    ),
                  ),
                  // 编辑资料：压在头像右下角的小圆钮。
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: PressScale(
                      child: IconButton(
                        tooltip: l10n.editProfile,
                        style: IconButton.styleFrom(
                          backgroundColor: panel,
                          foregroundColor: AppDesignTokens.inkOf(context),
                          side: BorderSide(color: AppDesignTokens.strokeOf(context)),
                          // 点击区与外观一样大：默认会被撑到 48，会盖到头像中心，
                          // 点头像就变成了打开编辑资料。
                          minimumSize: _editButtonSize,
                          fixedSize: _editButtonSize,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          padding: EdgeInsets.zero,
                        ),
                        icon: Icon(Symbols.edit_rounded, size: 16),
                        onPressed: () => unawaited(_showEditProfile(context, account)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(20, 16, 20, 0).copyWith(left: 20 + _avatarSize / 2 + 16),
          child: narrow
              // 窄屏时按钮排到文字下面：同一行放不下，会把用户名挤没。
              ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [identity, const SizedBox(height: 16), actions])
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [Expanded(child: identity), const SizedBox(width: 24), actions],
                ),
        ),
        const SizedBox(height: 20),
        Divider(height: 1, color: AppDesignTokens.dividerOf(context)),
        _StatStrip(
          stats: [('收藏', '$collectionCount'), ('关注', '$followCount'), ('已看', '$watchedCount')],
        ),
      ],
    );
  }
}

/// 资料卡下面的三格统计：数字在上、标签在下，竖线分隔。
class _StatStrip extends StatelessWidget {
  const _StatStrip({required this.stats});

  final List<(String, String)> stats;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 72,
      child: Row(
        children: [
          for (var i = 0; i < stats.length; i++) ...[
            if (i > 0)
              SizedBox(
                height: 36,
                child: VerticalDivider(color: AppDesignTokens.dividerOf(context)),
              ),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(stats[i].$2, maxLines: 1, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppDesignTokens.inkOf(context))),
                  const SizedBox(height: 2),
                  Text(stats[i].$1, style: _captionStyle(context)),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 未登录时的资料卡内容：品牌横幅、占位头像、一句说明和登录按钮。
class _SignedOutProfile extends StatelessWidget {
  const _SignedOutProfile();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final panel = AppDesignTokens.surfaceOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: _bannerHeight + _avatarSize / 2,
          child: Stack(
          children: [
            const Positioned(top: 0, left: 0, right: 0, height: _bannerHeight, child: BrandPanel(showWordmark: false)),
            Positioned(
              left: 20,
              bottom: 0,
              child: Container(
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: panel, width: _avatarRing)),
                child: CircleAvatar(
                  radius: _avatarRadius,
                  backgroundColor: AppDesignTokens.fieldFillOf(context),
                  child: Icon(Symbols.person_rounded, size: 40, color: AppDesignTokens.inkSubtleOf(context)),
                ),
              ),
            ),
          ],
        ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0).copyWith(left: 20 + _avatarSize / 2 + 16),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(l10n.signedOut, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: AppDesignTokens.inkOf(context))),
                    const SizedBox(height: 6),
                    // 一句说明登录有什么用；不再写「点击前往登录」，右边就是那个按钮。
                    Text(l10n.loginSubtitle, style: TextStyle(fontSize: 13, color: AppDesignTokens.inkSubtleOf(context))),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              PressScale(child: FilledButton(onPressed: () => context.push('/login'), child: Text(l10n.login))),
            ],
          ),
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}

/// 打开站内个人资料页，回来后刷新一下账号信息（昵称/头像可能改过）。
Future<void> _openProfile(BuildContext context, WidgetRef ref, Account account) async {
  await context.push('/account/profile/${account.id}');
  if (context.mounted) await ref.read(accountProvider.notifier).refresh();
}

/// 编辑个人资料（昵称 / 邮箱）—— 弹出对话框，保存后自动关闭。
Future<void> _showEditProfile(BuildContext context, Account account) => showAppDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(AppLocalizations.of(dialogContext)!.editProfile),
        // 对话框基准宽随文字缩放，放大后内容不被挤窄，上限取内容区宽保证小窗不溢出。
        content: SizedBox(
          width: AppResponsive.scaled(context, 360).clamp(
            0.0,
            AppResponsive.contentWidthFor(MediaQuery.sizeOf(context).width),
          ),
          child: SingleChildScrollView(
            child: _ProfileForm(
              account: account,
              onDone: () => Navigator.pop(dialogContext),
            ),
          ),
        ),
        actions: [PressScale(child: TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(AppLocalizations.of(dialogContext)!.cancel)))],
      ),
    );

/// 更改密码 —— 同样弹对话框，保存后自动关闭。
Future<void> _showChangePassword(BuildContext context) => showAppDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(AppLocalizations.of(dialogContext)!.changePassword),
        // 对话框基准宽随文字缩放，放大后内容不被挤窄，上限取内容区宽保证小窗不溢出。
        content: SizedBox(
          width: AppResponsive.scaled(context, 360).clamp(
            0.0,
            AppResponsive.contentWidthFor(MediaQuery.sizeOf(context).width),
          ),
          child: SingleChildScrollView(
            child: _PasswordForm(onDone: () => Navigator.pop(dialogContext)),
          ),
        ),
        actions: [PressScale(child: TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(AppLocalizations.of(dialogContext)!.cancel)))],
      ),
    );

class _ProfileForm extends ConsumerStatefulWidget {
  const _ProfileForm({required this.account, this.onDone});
  final Account account;

  /// 保存成功后的回调（放在对话框里时用来关闭自己）。
  final VoidCallback? onDone;
  @override
  ConsumerState<_ProfileForm> createState() => _ProfileFormState();
}

class _ProfileFormState extends ConsumerState<_ProfileForm> {
  late final _name = TextEditingController(text: widget.account.name);
  late final _email = TextEditingController(text: widget.account.email);
  @override
  void dispose() { _name.dispose(); _email.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Column(children: [TextField(controller: _name, decoration: InputDecoration(labelText: AppLocalizations.of(context)!.username)), TextField(controller: _email, keyboardType: TextInputType.emailAddress, decoration: InputDecoration(labelText: AppLocalizations.of(context)!.email)), const SizedBox(height: 12), PressScale(child: FilledButton(onPressed: () async { await ref.read(accountProvider.notifier).updateProfile(_name.text.trim(), _email.text.trim()); widget.onDone?.call(); }, child: Text(AppLocalizations.of(context)!.saveProfile)))]);
}

class _PasswordForm extends ConsumerStatefulWidget {
  const _PasswordForm({this.onDone});

  /// 保存成功后的回调（放在对话框里时用来关闭自己）。
  final VoidCallback? onDone;
  @override
  ConsumerState<_PasswordForm> createState() => _PasswordFormState();
}

class _PasswordFormState extends ConsumerState<_PasswordForm> {
  final _old = TextEditingController();
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  @override
  void dispose() { _old.dispose(); _password.dispose(); _confirmation.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Column(children: [TextField(controller: _old, obscureText: true, decoration: InputDecoration(labelText: AppLocalizations.of(context)!.oldPassword)), TextField(controller: _password, obscureText: true, decoration: InputDecoration(labelText: AppLocalizations.of(context)!.newPassword)), TextField(controller: _confirmation, obscureText: true, decoration: InputDecoration(labelText: AppLocalizations.of(context)!.confirmNewPassword)), const SizedBox(height: 12), PressScale(child: FilledButton(onPressed: () async { await ref.read(accountProvider.notifier).updatePassword(_old.text, _password.text, _confirmation.text); widget.onDone?.call(); }, child: Text(AppLocalizations.of(context)!.changePassword)))]);
}

/// 一张统计卡：左上标签、右上图标，下面是大号数值和一句说明。点了进对应的页面。
class _StatCard extends StatelessWidget {
  const _StatCard({required this.icon, required this.label, required this.value, required this.caption, required this.onTap});

  final IconData icon;
  final String label;
  final String value;
  final String caption;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return PressScale(
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: onTap,
        child: _Card(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, letterSpacing: .4, color: AppDesignTokens.inkSubtleOf(context))),
                  ),
                  Icon(icon, size: 18, color: AppDesignTokens.inkSubtleOf(context)),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Flexible(child: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: AppDesignTokens.inkOf(context)))),
                  const SizedBox(width: 6),
                  Flexible(child: Text(caption, maxLines: 1, overflow: TextOverflow.ellipsis, style: _captionStyle(context))),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 「最近观看」：3 列缩略图网格，没有记录时是一句空状态。
///
/// 每格是一张封面 + 底部进度条，下面一行标题、一行进度与时间。
/// 数据来自 continueItems，本来就有封面、位置与总时长。
class _RecentWatchGrid extends StatelessWidget {
  const _RecentWatchGrid({required this.items});

  final List<WatchProgress> items;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return SizedBox(
        height: _emptyHeight,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Symbols.history_rounded, size: 36, color: AppDesignTokens.inkSubtleOf(context)),
              const SizedBox(height: 10),
              Text('还没有观看记录', style: TextStyle(fontSize: 13, color: AppDesignTokens.inkSubtleOf(context))),
            ],
          ),
        ),
      );
    }
    final shown = items.take(6).toList(growable: false);
    return LayoutBuilder(builder: (context, constraints) {
      const gap = 14.0;
      final w = (constraints.maxWidth - gap * 2) / 3;
      return Wrap(
        spacing: gap,
        runSpacing: 14,
        children: [
          for (final item in shown) SizedBox(width: w, child: _RecentGridTile(item: item)),
        ],
      );
    });
  }
}

class _RecentGridTile extends StatelessWidget {
  const _RecentGridTile({required this.item});

  final WatchProgress item;

  @override
  Widget build(BuildContext context) {
    final pct = item.durationMs > 0 ? (item.positionMs / item.durationMs).clamp(0.0, 1.0) : 0.0;
    return PressScale(
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        onTap: () => context.push('/video/${item.videoCode}'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: SizedBox(
                height: 108,
                width: double.infinity,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    AppCachedNetworkImage(imageUrl: item.coverUrl ?? '', fit: BoxFit.cover, errorWidget: (c, u, e) => const ColoredBox(color: Color(0xFF3D3540))),
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: SizedBox(
                        height: 4,
                        child: Row(
                          children: [
                            Expanded(flex: (pct * 1000).round().clamp(1, 1000), child: const ColoredBox(color: AppDesignTokens.accent)),
                            Expanded(flex: ((1 - pct) * 1000).round().clamp(1, 1000), child: const ColoredBox(color: Color(0x59000000))),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(cleanDisplayTitle(item.title), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppDesignTokens.inkOf(context))),
            const SizedBox(height: 4),
            Text('${_fmtMs(item.positionMs)} / ${_fmtMs(item.durationMs)} · ${_relativeTime(item.updatedAt)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: AppDesignTokens.inkSubtleOf(context))),
          ],
        ),
      ),
    );
  }
}

/// 「关注更新」的卡片：关注的作者一行一个；没有关注时是一句空状态。标题在卡片外。
class _UpdateCard extends StatelessWidget {
  const _UpdateCard({required this.artists});

  final List<SubscribedArtist> artists;

  @override
  Widget build(BuildContext context) {
    return _Card(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      child: artists.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  Icon(Symbols.group_rounded, size: 20, color: AppDesignTokens.inkSubtleOf(context)),
                  const SizedBox(width: 10),
                  Text('还没有关注任何作者', style: TextStyle(fontSize: 13, color: AppDesignTokens.inkSubtleOf(context))),
                ],
              ),
            )
          : Column(
              children: [
                for (var i = 0; i < artists.length; i++) ...[
                  if (i > 0) Divider(height: 1, color: AppDesignTokens.dividerOf(context)),
                  _UpdateRow(artist: artists[i]),
                ],
              ],
            ),
    );
  }
}

class _UpdateRow extends StatelessWidget {
  const _UpdateRow({required this.artist});

  final SubscribedArtist artist;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: AppDesignTokens.fieldFillOf(context),
            backgroundImage: artist.avatarUrl?.isNotEmpty == true ? appNetworkImage(artist.avatarUrl!) : null,
            child: artist.avatarUrl?.isNotEmpty == true ? null : Icon(Symbols.person_rounded, size: 16, color: AppDesignTokens.inkMutedOf(context)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(artist.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppDesignTokens.inkOf(context))),
                const SizedBox(height: 4),
                Text('有更新', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: AppDesignTokens.accentDeep)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 「我的口味」：标题与计数，下面是大号平均好评率加一条进度条，再往下是五档分布。
///
/// 这里不编造「纯爱 62% / 后宫 48%」这类口味标签：本地库没有题材字段。
/// 按收藏影片的**真实好评率**统计，标签与数值都能对上数据。
class _TasteCard extends StatelessWidget {
  const _TasteCard({required this.favorites, required this.avgRating, required this.narrow});

  final List<FollowingVideo> favorites;
  final int avgRating;

  /// 窗口较窄时五档竖排。
  final bool narrow;

  @override
  Widget build(BuildContext context) {
    // 五档：100 / 90-99 / 80-89 / 70-79 / <70，统计每档占比。
    final buckets = List<int>.filled(5, 0);
    var counted = 0;
    for (final item in favorites) {
      final rating = int.tryParse((item.rating ?? '').replaceAll('%', '').trim());
      if (rating == null) continue;
      counted++;
      final index = rating >= 100 ? 0 : rating >= 90 ? 1 : rating >= 80 ? 2 : rating >= 70 ? 3 : 4;
      buckets[index]++;
    }
    final labels = const ['100%', '90-99%', '80-89%', '70-79%', '<70%'];
    return _Card(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('我的口味', style: _titleStyle(context)),
              const Spacer(),
              Text('基于 $counted 部收藏影片的好评率', style: _captionStyle(context)),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.pill),
            child: SizedBox(
              height: 10,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: AppDesignTokens.fieldFillOf(context)),
                  FractionallySizedBox(widthFactor: avgRating / 100, child: const ColoredBox(color: AppDesignTokens.accentDeep)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(counted == 0 ? '—' : '$avgRating%', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: AppDesignTokens.accentDeep)),
              const SizedBox(width: 6),
              Text('平均好评率', style: _captionStyle(context)),
              const Spacer(),
              Text('$counted 部已评分', style: _captionStyle(context)),
            ],
          ),
          const SizedBox(height: 12),
          // 五档：这张卡整行宽时横排等分，每根都够长；窄屏放不下横排，改成竖排。
          if (narrow)
            for (var i = 0; i < 5; i++)
              Padding(
                padding: EdgeInsets.only(top: i == 0 ? 0 : _ratingGap),
                child: _RatingBar(label: labels[i], ratio: counted == 0 ? 0.0 : buckets[i] / counted, count: buckets[i]),
              )
          else
            // 五列等宽、列间用固定间距隔开：间距不能塞进某一列的内边距，否则第一根条会比别的长。
            Row(
              children: [
                for (var i = 0; i < 5; i++) ...[
                  if (i > 0) const SizedBox(width: _ratingRowGap),
                  Expanded(
                    child: _RatingBar(label: labels[i], ratio: counted == 0 ? 0.0 : buckets[i] / counted, count: buckets[i]),
                  ),
                ],
              ],
            ),        ],
      ),
    );
  }
}

/// 口味条里的单个评分档：标签 + 进度条 + 百分比。标签列与数值列定宽，五根条一样长。
class _RatingBar extends StatelessWidget {
  const _RatingBar({required this.label, required this.ratio, required this.count});

  final String label;
  final double ratio;
  final int count;

  @override
  Widget build(BuildContext context) {
    final pct = (ratio * 100).round();
    return Row(
      children: [
        SizedBox(width: _ratingLabelWidth, child: Text(label, style: _captionStyle(context))),
        const SizedBox(width: 8),
        Expanded(
          // 轨道和填充一起撑满：填充按比例铺在轨道上，写着的百分比和看到的一样长。
          child: ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.xs),
            child: SizedBox(
              height: 7,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: AppDesignTokens.fieldFillOf(context)),
                  FractionallySizedBox(widthFactor: ratio, child: const ColoredBox(color: AppDesignTokens.accentDeep)),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        // 数量写在百分比后面的括号里：单独一个数字没人知道是什么。
        SizedBox(
          width: _ratingValueWidth,
          child: Text(
            count > 0 ? '$pct%（$count 部）' : '$pct%',
            textAlign: TextAlign.right,
            style: _captionStyle(context),
          ),
        ),
      ],
    );
  }
}

/// 五档之间的行距（竖排）与列距（横排）。
const double _ratingGap = 8.0;
const double _ratingRowGap = 20.0;

/// 五档分布里标签列与数值列的宽度。
const double _ratingLabelWidth = 52;
const double _ratingValueWidth = 76;

/// 毫秒 → mm:ss。
String _fmtMs(int ms) {
  final total = (ms / 1000).round();
  final m = (total ~/ 60).toString().padLeft(2, '0');
  final s = (total % 60).toString().padLeft(2, '0');
  return '$m:$s';
}

/// 时间戳 → 「X 分钟前 / X 小时前 / X 天前」。
String _relativeTime(int epochMs) {
  final diff = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(epochMs));
  if (diff.inMinutes < 1) return '刚刚';
  if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前';
  if (diff.inHours < 24) return '${diff.inHours} 小时前';
  return '${diff.inDays} 天前';
}
