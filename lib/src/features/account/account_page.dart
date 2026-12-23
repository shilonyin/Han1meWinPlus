import 'dart:async';

import 'package:flutter/material.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../core/app_design_tokens.dart';
import '../shared/hero_theme.dart';
import '../shared/app_image_cache.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../l10n/app_localizations.dart';
import '../../domain/models/account.dart';
import '../../domain/models/library.dart';
import '../../domain/models/video.dart';
import '../../data/local/watch_repository.dart';
import '../../data/local/library_repository.dart';
import '../shared/app_page_transition.dart';
import '../shared/fade_slide_in.dart';
import '../shared/press_scale.dart';
import '../shared/underline_tab_strip.dart';
import '../shared/video_card.dart';
import '../library/remote_library_controller.dart';
import 'account_actions.dart';
import 'account_skeleton.dart';
import 'account_controller.dart';
import '../../core/app_dialog.dart';
import '../settings/settings_controller.dart';
import '../../core/app_shell.dart';
import '../shared/app_top_bar.dart';

/// 紧凑头的头像半径。
///
/// 头像与「用户名 + 站点胶囊」那一行并排，那行只有 46 左右高。
/// 半径 44（直径 88）会把整行撑满，头像顶到卡片上沿、下方留一大片空白。
/// 已登录与未登录共用这一档。
const double _compactAvatarRadius = 26;

/// 头像右下角编辑钮的大小。
const Size _editButtonSize = Size(24, 24);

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
  /// 当前选中的页签：0 收藏 / 1 稍后观看 / 2 观看历史 / 3 我的订阅。
  int _tab = 0;

  /// 最近一次页签切换的水平方向：`+1` 向右、`-1` 向左。
  int _tabDirection = 0;

  @override
  void initState() {
    super.initState();
    // 资料还没回来就趁进这一页补拉一下：用户名此刻显示的是占位骨架。
    Future.microtask(() => ref.read(accountProvider.notifier).ensureProfile());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final account = ref.watch(accountProvider).valueOrNull;
    final library = ref.watch(libraryProvider).valueOrNull;
    final watch = ref.watch(watchProvider).valueOrNull;
    final histories = watch?.histories ?? const <WatchHistory>[];
    final artists = library?.artists ?? const <SubscribedArtist>[];
    final favorites = library?.favorites ?? const <FollowingVideo>[];
    // 站点胶囊读设置里的真实域名，不写死一个。
    final baseUrl = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.resolvedBaseUrl),
    );
    final siteHost = Uri.tryParse(baseUrl ?? '')?.host;
    final narrow = AppResponsive.isCompact(MediaQuery.sizeOf(context).width);

    // 资料卡与网格共用宽内容轨道，宽屏只保留页面 gutter，不把内容压在中间窄栏里。
    final contentWidth = AppResponsive.contentWidthFor(
      MediaQuery.sizeOf(context).width,
      cap: AppResponsive.wideContentCap,
    );
    // 不放页头：主导航常驻，返回与页面名都不必再占一行，资料卡直接贴到内容区顶端。
    return Scaffold(
      body: ListView(
        // 大屏由 AppShell 让出导航高度，这里只留内容自己的呼吸间距；
        // 窄屏没有外壳让位，要自己避开窗口右上角的按钮带（与 AppTopBar 同一个值）。
        padding: EdgeInsets.fromLTRB(
          24,
          permanentNavigationDrawer(context)
              ? _pageInsetTop
              : AppTopBar.controlsInset + 12,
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
                  // Tab + 网格：页签切的是下面网格的内容，页签自己不出页面。
                  FadeSlideIn(
                    order: 1,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        UnderlineTabStrip(
                          labels: _tabLabels(l10n),
                          index: _tab,
                          onSelected: (value) {
                            if (value == _tab) return;
                            setState(() {
                              _tabDirection = value > _tab ? 1 : -1;
                              _tab = value;
                            });
                          },
                          spacing: 8,
                        ),
                        const SizedBox(height: 16),
                        AppContentSwitcher(
                          direction: _tabDirection,
                          expand: false,
                          child: KeyedSubtree(
                            key: ValueKey<int>(_tab),
                            child: _tabContent(context, l10n),
                          ),
                        ),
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

  /// 页签文案：与网格内容一一对应。
  List<String> _tabLabels(AppLocalizations l10n) => [
    l10n.favorite,
    l10n.watchLater,
    l10n.watchHistory,
    l10n.subscriptions,
  ];

  /// 观看历史：站点的在线记录在前，本地播放记录补在后面，同一部影片只留一条。
  ///
  /// 站点 API 早就把 `/user/<id>/histories` 抓回了 [RemoteLibrary.history]，但此前全库无人读它。
  /// 无人读它 —— 只看本地的话，在浏览器或其它设备上看过的影片这里是空的。
  /// 未登录时 [remoteLibraryProvider] 抛错，按「没有在线记录」处理，退回本地。
  List<VideoCard> _historyCards(List<WatchHistory> local) {
    final remote =
        ref.watch(remoteLibraryProvider).valueOrNull?.history ??
        const <FollowingVideo>[];
    final cards = <VideoCard>[...remote.map(_videoCard)];
    final seen = remote.map((item) => item.videoCode).toSet();
    for (final item in local) {
      if (seen.add(item.videoCode)) cards.add(_historyCard(item));
    }
    return cards;
  }

  /// 当前页签下的网格内容；空数据时给一句空状态，不留一块空白。
  Widget _tabContent(BuildContext context, AppLocalizations l10n) {
    final library = ref.watch(libraryProvider).valueOrNull;
    final watch = ref.watch(watchProvider).valueOrNull;
    final favorites = library?.favorites ?? const <FollowingVideo>[];
    final watchLater = library?.watchLater ?? const <FollowingVideo>[];
    final histories = watch?.histories ?? const <WatchHistory>[];
    final artists = library?.artists ?? const <SubscribedArtist>[];

    final (videos, emptyText, more) = switch (_tab) {
      0 => (
        favorites.map(_videoCard).toList(),
        l10n.noFavoriteVideos,
        '/library/favorites',
      ),
      1 => (
        watchLater.map(_videoCard).toList(),
        l10n.noWatchLater,
        '/library/watch-later',
      ),
      2 => (_historyCards(histories), l10n.noWatchHistory, '/library/history'),
      _ => (
        const <VideoCard>[],
        l10n.noSubscriptionVideos,
        '/library/subscriptions',
      ),
    };

    // 订阅页签不是影片网格：它列的是关注的作者。
    if (_tab == 3) {
      return _UpdateCard(artists: artists.take(8).toList());
    }
    if (videos.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Column(
          children: [
            Text(
              emptyText,
              style: TextStyle(
                fontSize: 13,
                color: AppDesignTokens.inkSubtleOf(context),
              ),
            ),
            const SizedBox(height: 12),
            PressScale(
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadius.sm),
                onTap: () => context.push(more),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        l10n.viewAll,
                        style: TextStyle(
                          fontSize: 13,
                          color: AppDesignTokens.accentOf(context),
                        ),
                      ),
                      Icon(
                        Symbols.chevron_right_rounded,
                        size: 16,
                        color: AppDesignTokens.accentOf(context),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }
    // 列数按扣除页面 gutter 后的真实宽度推导，避免宽屏时卡片和外层轨道各自留一份空白。
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = AppResponsive.columnsFor(
          availableWidth: constraints.maxWidth,
          minCardWidth: 240,
          maxColumns: 8,
        );
        return VideoCardGrid(
          videos: videos,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          usePageGutter: false,
          cardsPerRow: columns,
          itemBuilder: (context, index, video, horizontal) =>
              VideoCardTile(video: video, horizontal: horizontal),
        );
      },
    );
  }
}

/// 大区块之间的间距：资料卡、口味卡、统计卡、底部两栏之间都用这一个值。
///
/// 比网格内部的间距宽一档：区块之间要读得出「换了一段」，并排的统计卡又该是紧凑的一组。
const double _sectionGap = 24.0;

/// 内容区顶部与底部的留白。顶部比区块间距略小一点：导航条本身已经有分量，
/// 再加满一档会显得内容被推下去；底部给足，滚到底时最后一张卡不贴着窗口边。
const double _pageInsetTop = 20.0;
const double _pageInsetBottom = 40.0;

/// 「⋯」菜单的宽度。菜单右缘与按钮右缘对齐，靠这个宽度算出它的左缘。
/// 只容下最长的一项「编辑个人资料」（13 号字约 78 宽 + 两侧 12 内边距）。
const double _moreMenuWidth = 104.0;

/// 「⋯」菜单项的高度。默认 48 太高，五项会撑出一大片。
const double _moreMenuItemHeight = 32.0;

/// 「⋯」菜单与按钮下沿的间距（菜单顶边到按钮下沿）。
const double _moreMenuGap = 5.0;

/// `showMenu` 内部 `_kMenuScreenPadding` 的值：菜单会被往屏幕内收这么多。
/// 锚定时不补上它，菜单就会比预期往右下偏 8。
const double _menuScreenPadding = 8.0;

TextStyle _captionStyle(BuildContext context) =>
    TextStyle(fontSize: 12, color: AppDesignTokens.inkSubtleOf(context));

BoxDecoration _cardDecoration(BuildContext context) => BoxDecoration(
  color: heroCardFillOf(context),
  borderRadius: BorderRadius.circular(AppRadius.md),
);

/// 这一页的一张卡片。
class _Card extends StatelessWidget {
  const _Card({required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: _cardDecoration(context),
    child: child,
  );
}

/// 顶部资料卡：横幅、压在横幅下缘的头像、用户名与元信息、右侧两个按钮，下面一条三格统计。
class _ProfileCard extends StatelessWidget {
  const _ProfileCard({
    this.account,
    this.siteHost,
    this.narrow = false,
    required this.collectionCount,
    required this.followCount,
    required this.watchedCount,
  });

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
      decoration: _cardDecoration(context),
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
  const _SignedInProfile({
    required this.account,
    this.siteHost,
    this.narrow = false,
    required this.collectionCount,
    required this.followCount,
    required this.watchedCount,
  });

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
    final panel = Color.alphaBlend(
      heroCardFillOf(context),
      AppDesignTokens.pageBackgroundOf(context),
    );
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
      // 居中而不是贴顶：父级是 Expanded（被拉伸到整行高），mainAxisSize.min 只决定
      // 自己不占满，位置仍由 mainAxisAlignment 决定 —— 默认的 start 会让它贴在上沿，
      // 头像却居中，两者中心就错开了。
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            if (ready)
              Flexible(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: AppDesignTokens.inkOf(context),
                  ),
                ),
              )
            else
              const AccountSkeleton(
                width: 150,
                height: 24,
                radius: AppRadius.sm,
              ),
            if (siteHost != null && siteHost.isNotEmpty) ...[
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  siteHost,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _captionStyle(context),
                ),
              ),
            ],
          ],
        ),
        if (meta.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            meta.join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              color: AppDesignTokens.inkSubtleOf(context),
            ),
          ),
        ],
      ],
    );
    // 紧凑头：头像、用户名、站点胶囊与元信息一行，右侧是设置入口与更多菜单。
    // 不再铺一整块模糊横幅 —— 它占了近半屏，把下面的内容都挤到折叠线以下。
    return Padding(
      // 上下留白相等：原来下边只有 4，头像那一行在卡片里明显偏上。
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                // 编辑钮压在头像右下角外沿，Stack 的尺寸因此比头像大出几像素；
                // 不显式居中的话默认贴左上角，头像在头部这一行里就偏上。
                alignment: Alignment.center,
                children: [
                  PressScale(
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () =>
                          unawaited(_openProfile(context, ref, account)),
                      child: CircleAvatar(
                        radius: _compactAvatarRadius,
                        backgroundColor: AppDesignTokens.fieldFillOf(context),
                        backgroundImage: hasAvatar
                            ? appNetworkImage(account.avatarUrl!)
                            : null,
                        child: hasAvatar
                            ? null
                            : Icon(
                                Symbols.person_rounded,
                                size: 22,
                                color: AppDesignTokens.inkSubtleOf(context),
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
                          overlayColor: Colors.transparent,
                          backgroundColor: panel,
                          foregroundColor: AppDesignTokens.inkOf(context),
                          side: BorderSide(
                            color: AppDesignTokens.strokeOf(context),
                          ),
                          // 点击区与外观一样大：默认会被撑到 48，会盖到头像中心，
                          // 点头像就变成了打开编辑资料。
                          minimumSize: _editButtonSize,
                          fixedSize: _editButtonSize,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          padding: EdgeInsets.zero,
                        ),
                        icon: Icon(Symbols.edit_rounded, size: 14),
                        onPressed: () =>
                            unawaited(_showEditProfile(context, account)),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 16),
              Expanded(child: identity),
              // 三个数字横向排开在头部右侧，和参考图一样：头像、身份、数字一行读完。
              // 窄屏放不下这一整行，数字换到身份下面另起一行。
              if (!narrow) ...[
                const SizedBox(width: 24),
                _StatStrip(
                  stats: [
                    (
                      l10n.favorite,
                      '$collectionCount',
                      () => context.push('/library/favorites'),
                    ),
                    (
                      l10n.followed,
                      '$followCount',
                      () => context.push('/library/subscriptions'),
                    ),
                    (
                      l10n.watched,
                      '$watchedCount',
                      () => context.push('/library/history'),
                    ),
                  ],
                ),
              ],
              const SizedBox(width: 12),
              PressScale(
                child: IconButton(
                  tooltip: l10n.settings,
                  style: IconButton.styleFrom(
                    overlayColor: Colors.transparent,
                    foregroundColor: AppDesignTokens.inkSubtleOf(context),
                    minimumSize: const Size(36, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: EdgeInsets.zero,
                  ),
                  icon: const Icon(Symbols.settings_rounded, size: 20),
                  onPressed: () => context.go('/settings'),
                ),
              ),
              // 账号管理 / 编辑资料 / 改密码 / 退出登录都是真功能，收进这一个菜单。
              //
              // 用 showMenu 自己锚定而不是 PopupMenuButton：按钮贴着窗口右缘，
              // PopupMenuButton 的默认锚定会让菜单往右溢出、盖住左边的统计数字，
              // offset 又要按菜单实际宽度去猜。showMenu 可以直接按按钮右缘对齐。
              Builder(
                builder: (buttonContext) => PressScale(
                  child: IconButton(
                    tooltip: MaterialLocalizations.of(context).popupMenuLabel,
                    style: IconButton.styleFrom(
                      overlayColor: Colors.transparent,
                      foregroundColor: AppDesignTokens.inkSubtleOf(context),
                      minimumSize: const Size(36, 36),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: EdgeInsets.zero,
                    ),
                    icon: const Icon(Symbols.more_horiz_rounded, size: 20),
                    onPressed: () => _showMoreMenu(buttonContext, ref, l10n),
                  ),
                ),
              ),
            ],
          ),
          if (narrow) ...[
            const SizedBox(height: 16),
            Divider(height: 1, color: AppDesignTokens.dividerOf(context)),
            const SizedBox(height: 12),
            _StatStrip(
              stats: [
                (
                  l10n.favorite,
                  '$collectionCount',
                  () => context.push('/library/favorites'),
                ),
                (
                  l10n.followed,
                  '$followCount',
                  () => context.push('/library/subscriptions'),
                ),
                (
                  l10n.watched,
                  '$watchedCount',
                  () => context.push('/library/history'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// 弹出「⋯」菜单：正下方 5px、水平居中对齐按钮，不盖住左边的统计数字。
  Future<void> _showMoreMenu(
    BuildContext buttonContext,
    WidgetRef ref,
    AppLocalizations l10n,
  ) async {
    final box = buttonContext.findRenderObject() as RenderBox?;
    if (box == null) return;
    final anchor = box.localToGlobal(Offset.zero) & box.size;
    final overlayBox =
        Overlay.of(buttonContext).context.findRenderObject() as RenderBox?;
    final overlaySize = overlayBox?.size ?? MediaQuery.sizeOf(buttonContext);
    final value = await showMenu<String>(
      context: buttonContext,
      // position 是「底层按钮的矩形」，菜单顶边就落在 position.top：
      //   · 垂直：top 取按钮下沿 + 间距，菜单整体在按钮下方。
      //   · 水平：`left > right` 时菜单靠右展开（x = 屏宽 - position.right - 菜单宽），
      //     要让菜单**中心**对齐按钮中心，菜单右缘得落在「按钮中心 + 菜单宽 / 2」，
      //     所以 position.right = 屏宽 - (按钮中心 + 菜单宽 / 2)。
      //
      // 垂直方向补上 `_menuScreenPadding`（8）：实测 gap=5 时菜单顶边落在按钮下沿 +13、
      // gap=-8 时正好贴住下沿 —— 差的 8 就是它。
      position: RelativeRect.fromLTRB(
        overlaySize.width,
        anchor.bottom + _moreMenuGap - _menuScreenPadding,
        overlaySize.width - (anchor.center.dx + _moreMenuWidth / 2),
        anchor.bottom + _moreMenuGap - _menuScreenPadding,
      ),
      constraints: const BoxConstraints(
        minWidth: _moreMenuWidth,
        maxWidth: _moreMenuWidth,
      ),
      menuPadding: EdgeInsets.zero,
      items: [
        for (final entry in [
          ('account', l10n.accountManage),
          ('profile', l10n.editProfile),
          ('password', l10n.changePassword),
          ('downloads', l10n.downloadManage),
          ('logout', l10n.logout),
        ])
          PopupMenuItem<String>(
            value: entry.$1,
            // 默认高度 48、左右各留 16，菜单会比文字宽出一大圈。
            height: _moreMenuItemHeight,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(entry.$2, style: const TextStyle(fontSize: 13)),
          ),
      ],
    );
    if (!buttonContext.mounted) return;
    switch (value) {
      case 'account':
        unawaited(showAccountManageSheet(buttonContext, ref));
      case 'profile':
        unawaited(_showEditProfile(buttonContext, account));
      case 'password':
        unawaited(_showChangePassword(buttonContext));
      case 'downloads':
        buttonContext.go('/cache');
      case 'logout':
        unawaited(confirmAndLogout(buttonContext, ref));
    }
  }
}

/// 资料卡下面的三格统计：数字在上、标签在下，竖线分隔；每格点进对应的清单页。
class _StatStrip extends StatelessWidget {
  const _StatStrip({required this.stats});

  /// 每格是（标签，数值，点击后跳哪）。
  final List<(String, String, VoidCallback)> stats;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < stats.length; i++) ...[
          if (i > 0)
            SizedBox(
              height: 28,
              child: VerticalDivider(color: AppDesignTokens.dividerOf(context)),
            ),
          PressScale(
            child: InkWell(
              onTap: stats[i].$3,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      stats[i].$2,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: AppDesignTokens.inkOf(context),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(stats[i].$1, style: _captionStyle(context)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// 未登录时的资料卡内容：品牌横幅、占位头像、一句说明和登录按钮。
class _SignedOutProfile extends StatelessWidget {
  const _SignedOutProfile();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    // 紧凑头：头像、「未登录」、说明文字一行，右侧是登录按钮。
    // 不铺横幅 —— 横幅加上大头像占了近半屏，把下面的收藏网格挤到折叠线以下，
    // 登录后那头已经是紧凑头，未登录再单独留横幅就两头不一致。
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      child: Row(
        children: [
          CircleAvatar(
            radius: _compactAvatarRadius,
            backgroundColor: AppDesignTokens.fieldFillOf(context),
            child: Icon(
              Symbols.person_rounded,
              size: 22,
              color: AppDesignTokens.inkSubtleOf(context),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  l10n.signedOut,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: AppDesignTokens.inkOf(context),
                  ),
                ),
                const SizedBox(height: 6),
                // 一句说明登录有什么用；不再写「点击前往登录」，右边就是那个按钮。
                Text(
                  l10n.loginSubtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: AppDesignTokens.inkSubtleOf(context),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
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
}

/// 打开站内个人资料页，回来后刷新一下账号信息（昵称/头像可能改过）。
Future<void> _openProfile(
  BuildContext context,
  WidgetRef ref,
  Account account,
) async {
  await context.push('/account/profile/${account.id}');
  if (context.mounted) await ref.read(accountProvider.notifier).refresh();
}

/// 编辑个人资料（昵称 / 邮箱）—— 弹出对话框，保存后自动关闭。
Future<void> _showEditProfile(BuildContext context, Account account) =>
    showAppDialog<void>(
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
        actions: [
          PressScale(
            child: TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(AppLocalizations.of(dialogContext)!.cancel),
            ),
          ),
        ],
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
    actions: [
      PressScale(
        child: TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text(AppLocalizations.of(dialogContext)!.cancel),
        ),
      ),
    ],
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
  void dispose() {
    _name.dispose();
    _email.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      TextField(
        controller: _name,
        decoration: InputDecoration(
          labelText: AppLocalizations.of(context)!.username,
        ),
      ),
      TextField(
        controller: _email,
        keyboardType: TextInputType.emailAddress,
        decoration: InputDecoration(
          labelText: AppLocalizations.of(context)!.email,
        ),
      ),
      const SizedBox(height: 12),
      PressScale(
        child: FilledButton(
          onPressed: () async {
            await ref
                .read(accountProvider.notifier)
                .updateProfile(_name.text.trim(), _email.text.trim());
            widget.onDone?.call();
          },
          child: Text(AppLocalizations.of(context)!.saveProfile),
        ),
      ),
    ],
  );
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
  void dispose() {
    _old.dispose();
    _password.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      TextField(
        controller: _old,
        obscureText: true,
        decoration: InputDecoration(
          labelText: AppLocalizations.of(context)!.oldPassword,
        ),
      ),
      TextField(
        controller: _password,
        obscureText: true,
        decoration: InputDecoration(
          labelText: AppLocalizations.of(context)!.newPassword,
        ),
      ),
      TextField(
        controller: _confirmation,
        obscureText: true,
        decoration: InputDecoration(
          labelText: AppLocalizations.of(context)!.confirmNewPassword,
        ),
      ),
      const SizedBox(height: 12),
      PressScale(
        child: FilledButton(
          onPressed: () async {
            await ref
                .read(accountProvider.notifier)
                .updatePassword(_old.text, _password.text, _confirmation.text);
            widget.onDone?.call();
          },
          child: Text(AppLocalizations.of(context)!.changePassword),
        ),
      ),
    ],
  );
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
                  Icon(
                    Symbols.group_rounded,
                    size: 20,
                    color: AppDesignTokens.inkSubtleOf(context),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    AppLocalizations.of(context)!.noFollowedArtists,
                    style: TextStyle(
                      fontSize: 13,
                      color: AppDesignTokens.inkSubtleOf(context),
                    ),
                  ),
                ],
              ),
            )
          : Column(
              children: [
                for (var i = 0; i < artists.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      color: AppDesignTokens.dividerOf(context),
                    ),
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
    // 直接进作者页。原来跳 `/library/subscriptions`（另一个作者列表），
    // 用户要再点一次才到作者页，而且那个列表的作者卡片跳转本身是坏的。
    return PressScale(
      child: InkWell(
        onTap: () => context.push(
          Uri(
            path: '/author',
            queryParameters: {'name': artist.name},
          ).toString(),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: AppDesignTokens.fieldFillOf(context),
                backgroundImage: artist.avatarUrl?.isNotEmpty == true
                    ? appNetworkImage(artist.avatarUrl!)
                    : null,
                child: artist.avatarUrl?.isNotEmpty == true
                    ? null
                    : Icon(
                        Symbols.person_rounded,
                        size: 16,
                        color: AppDesignTokens.inkMutedOf(context),
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  artist.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppDesignTokens.inkOf(context),
                  ),
                ),
              ),
              Icon(
                Symbols.chevron_right_rounded,
                size: 16,
                color: AppDesignTokens.inkMutedOf(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 本地收藏 / 稍后观看的条目 → 网格用的卡片模型。
VideoCard _videoCard(FollowingVideo video) => VideoCard(
  id: video.videoCode,
  title: video.title,
  coverUrl: video.coverUrl ?? '',
  artist: video.artistName,
  duration: video.duration,
  views: video.views,
  rating: video.rating,
  uploadTime: video.uploadTime,
);

/// 观看历史条目 → 网格用的卡片模型。历史记录只有封面与日期，没有作者与播放量。
VideoCard _historyCard(WatchHistory item) => VideoCard(
  id: item.videoCode,
  title: item.title,
  coverUrl: item.coverUrl ?? '',
  uploadTime: item.date,
);
