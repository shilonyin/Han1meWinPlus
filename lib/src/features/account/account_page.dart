import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:path/path.dart' as path;

import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_dialog.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../core/app_shell.dart';
import '../../core/settings.dart';
import '../../data/local/library_repository.dart';
import '../../data/local/video_meta_cache.dart';
import '../../data/local/watch_repository.dart';
import '../../domain/models/account.dart';
import '../../domain/models/library.dart';
import '../../domain/models/video.dart';
import '../library/remote_library_controller.dart';
import '../settings/settings_controller.dart';
import '../shared/app_image_cache.dart';
import '../shared/app_page_transition.dart';
import '../shared/app_toast.dart';
import '../shared/app_top_bar.dart';
import '../shared/fade_slide_in.dart';
import '../shared/hero_theme.dart';
import '../shared/motion_widgets.dart';
import '../shared/press_scale.dart';
import '../shared/profile_hero_widgets.dart';
import '../shared/underline_tab_strip.dart';
import '../shared/video_card.dart';
import 'account_actions.dart';
import 'account_controller.dart';
import 'account_skeleton.dart';
import 'profile_banner_store.dart';

/// 头像右下角编辑钮的大小。
const Size _editButtonSize = Size(24, 24);

/// 「我的」页面：全宽顶通沉浸式 Hero 背景（支持最近观看封面、本地静态图/动图与默认星夜/晴空远景），
/// 左侧纵排大头像、昵称、站点与紧凑数据、胶囊操作按钮叠压于底部渐隐区之上，
/// 下方无缝承接收藏 / 稍后观看 / 观看历史 / 我的订阅页签与视频网格。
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

  final ScrollController _scrollController = ScrollController();

  /// 最近观看候选池中实际通过横屏尺寸筛选并展示出来的封面地址。
  String? _resolvedRecentUrl;

  @override
  void initState() {
    super.initState();
    // 资料还没回来就趁进这一页补拉一下：用户名此刻显示的是占位骨架。
    Future.microtask(() => ref.read(accountProvider.notifier).ensureProfile());
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final account = ref.watch(accountProvider).valueOrNull;
    final library = ref.watch(libraryProvider).valueOrNull;
    final watch = ref.watch(watchProvider).valueOrNull;
    final remoteHistory =
        ref.watch(remoteLibraryProvider).valueOrNull?.history ??
        const <FollowingVideo>[];
    final histories = watch?.histories ?? const <WatchHistory>[];
    final artists = library?.artists ?? const <SubscribedArtist>[];
    final favorites = library?.favorites ?? const <FollowingVideo>[];
    final bannerSettings = ref.watch(
      settingsProvider.select(
        (s) => (
          baseUrl: s.valueOrNull?.resolvedBaseUrl,
          mode: s.valueOrNull?.profileBannerMode ?? ProfileBannerMode.recentWatch,
          customPath: s.valueOrNull?.profileBannerPath ?? '',
        ),
      ),
    );
    final siteHost = Uri.tryParse(bannerSettings.baseUrl ?? '')?.host;
    final metaCache = ref.read(videoMetaCacheProvider);
    final recentWatchCandidates = resolveRecentWatchBannerCandidates(
      watch: watch,
      remoteHistory: remoteHistory,
      detailCoverLookup: (code) => metaCache.read(code)?.heroCoverUrl,
    );
    final activeRecentBanner = _matchActiveBanner(
      recentWatchCandidates,
      _resolvedRecentUrl,
    );
    final media = _resolveBannerMedia(
      mode: bannerSettings.mode,
      customBannerPath: bannerSettings.customPath,
      recentWatchCandidates: recentWatchCandidates,
    );
    final size = MediaQuery.sizeOf(context);
    final narrow = AppResponsive.isCompact(size.width);
    final isDark = heroIsDark(context);
    final pageBg = AppDesignTokens.pageBackgroundOf(context);
    final palette = ProfileHeroPalette.of(context);

    // Hero 高度随窗口高度推导：宽屏约 420–440px，顶通至浮层导航栏背后，
    // 中上部完整展现画面主体，下方资料区与第一排视频卡片一并落在首屏视野内。
    final heroHeight = narrow
        ? (size.height * 0.38).clamp(280.0, 340.0).toDouble()
        : (size.height * 0.48).clamp(340.0, 440.0).toDouble();
    final topInset = permanentNavigationDrawer(context)
        ? profileHeroTopNavHeight
        : AppTopBar.controlsInset + 12;

    // 内容轨道与网格共用宽内容轨道，宽屏只保留页面 gutter，不把内容压在中间窄栏里。
    final contentWidth = AppResponsive.contentWidthFor(
      size.width,
      cap: AppResponsive.wideContentCap,
    );

    return Scaffold(
      backgroundColor: pageBg,
      body: Stack(
        children: [
          // 全宽顶通 Hero 背景：直接贴合窗口顶边与左右边缘（无内部圆角框），
          // 随滚动自然上移，底部通过 32 阶 smoothstep 无缝融进页面底色。
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: heroHeight + profileHeroBackdropOverflow,
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _scrollController,
                child: RepaintBoundary(
                  child: ProfileHeroBackdrop(
                    key: const Key('profile_hero_backdrop'),
                    isDark: isDark,
                    pageBackground: pageBg,
                    localImagePath: media.localPath,
                    remoteCandidateUrls: media.remoteCandidates,
                    onResolvedUrlChanged: (url) {
                      if (_resolvedRecentUrl != url && mounted) {
                        setState(() => _resolvedRecentUrl = url);
                      }
                    },
                  ),
                ),
                builder: (context, child) {
                  final offset = _scrollController.hasClients
                      ? _scrollController.offset
                      : 0.0;
                  return Transform.translate(
                    offset: Offset(0, -offset),
                    child: child,
                  );
                },
              ),
            ),
          ),
          ListView(
            controller: _scrollController,
            padding: const EdgeInsets.fromLTRB(24, 0, 24, _pageInsetBottom),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: contentWidth),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      FadeSlideIn(
                        child: _ProfileHeroSection(
                          account: account,
                          siteHost: siteHost,
                          narrow: narrow,
                          minHeight: heroHeight,
                          topInset: topInset,
                          palette: palette,
                          collectionCount: favorites.length,
                          followCount: artists.length,
                          watchedCount: histories.length,
                          recentWatchBanner: activeRecentBanner,
                        ),
                      ),
                      const SizedBox(height: _sectionGap),
                      // Tab + 网格：页签紧贴 Hero 底部渐隐区展开，与下方视频网格浑然一体。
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

/// 大区块之间的间距：Hero 资料段与下方页签网格之间的统一留白。
const double _sectionGap = 24.0;

/// 内容区底部留白：滚到底时最后一张卡不贴着窗口边。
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

/// 横幅背景相关文案（支持简中 / 繁中 / 英文）。
class _BannerL10n {
  const _BannerL10n._({
    required this.customizeBanner,
    required this.dialogTitle,
    required this.dialogHint,
    required this.recentWatchTitle,
    required this.recentWatchSubtitle,
    required this.recentWatchCurrentPrefix,
    required this.recentWatchEmptyHint,
    required this.customImageTitle,
    required this.customImageSubtitle,
    required this.chooseImage,
    required this.changeImage,
    required this.gradientTitle,
    required this.gradientSubtitle,
    required this.pickerLabel,
    required this.updatedToast,
    required this.unsupportedToast,
    required this.pickFailedToast,
    required this.closeLabel,
  });

  final String customizeBanner;
  final String dialogTitle;
  final String dialogHint;
  final String recentWatchTitle;
  final String recentWatchSubtitle;
  final String recentWatchCurrentPrefix;
  final String recentWatchEmptyHint;
  final String customImageTitle;
  final String customImageSubtitle;
  final String chooseImage;
  final String changeImage;
  final String gradientTitle;
  final String gradientSubtitle;
  final String pickerLabel;
  final String updatedToast;
  final String unsupportedToast;
  final String pickFailedToast;
  final String closeLabel;

  static _BannerL10n of(BuildContext context) {
    final locale = Localizations.localeOf(context);
    if (locale.languageCode == 'en') {
      return const _BannerL10n._(
        customizeBanner: 'Customize banner',
        dialogTitle: 'Profile Banner',
        dialogHint:
            'Supports static images & animated GIF/WebP to save resources.',
        recentWatchTitle: 'Latest Watch Cover',
        recentWatchSubtitle:
            'Automatically uses your most recently watched cover.',
        recentWatchCurrentPrefix: 'Current: ',
        recentWatchEmptyHint:
            'No watch cover yet; falls back to starry / sky scenery.',
        customImageTitle: 'Local Image / GIF',
        customImageSubtitle: 'JPG, PNG, WebP, GIF or BMP.',
        chooseImage: 'Choose File',
        changeImage: 'Replace',
        gradientTitle: 'Starry & Sky Scenery',
        gradientSubtitle: 'Theme-synced starry night / clear sky backdrop.',
        pickerLabel: 'Images & Animated GIF/WebP',
        updatedToast: 'Profile banner updated',
        unsupportedToast:
            'Only static images or GIF/WebP animations are supported',
        pickFailedToast: 'Failed to load selected image',
        closeLabel: 'Close',
      );
    }
    final isTraditional =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK' ||
        locale.countryCode == 'MO';
    if (isTraditional) {
      return const _BannerL10n._(
        customizeBanner: '自訂背景',
        dialogTitle: '自訂橫幅背景',
        dialogHint: '僅支援靜態圖片與 GIF / WebP 動圖，兼顧流暢度與效能。',
        recentWatchTitle: '最近觀看封面',
        recentWatchSubtitle: '自動使用最新一筆觀看紀錄的封面作為背景。',
        recentWatchCurrentPrefix: '目前：',
        recentWatchEmptyHint: '暫無可用觀看封面，目前自動顯示預設星夜遠景。',
        customImageTitle: '本地圖片 / 動圖',
        customImageSubtitle: '支援 JPG / PNG / WebP / GIF / BMP。',
        chooseImage: '選擇圖片',
        changeImage: '更換圖片',
        gradientTitle: '預設星夜遠景',
        gradientSubtitle: '隨主題色與明暗切換星夜極光 / 晴空遠山。',
        pickerLabel: '圖片與動圖 (JPG / PNG / WebP / GIF)',
        updatedToast: '橫幅背景已更新',
        unsupportedToast: '僅支援靜態圖片或 GIF / WebP 動圖格式',
        pickFailedToast: '讀取所選圖片失敗',
        closeLabel: '關閉',
      );
    }
    return const _BannerL10n._(
      customizeBanner: '自定义背景',
      dialogTitle: '自定义横幅背景',
      dialogHint: '仅支持静态图片与 GIF / WebP 动图，兼顾视觉与性能。',
      recentWatchTitle: '最近观看封面',
      recentWatchSubtitle: '自动使用最新一条观看记录的封面作为背景。',
      recentWatchCurrentPrefix: '当前：',
      recentWatchEmptyHint: '暂无可用观看封面，当前自动显示默认星夜远景。',
      customImageTitle: '本地图片 / 动图',
      customImageSubtitle: '支持 JPG / PNG / WebP / GIF / BMP。',
      chooseImage: '选择图片',
      changeImage: '更换图片',
      gradientTitle: '默认星夜远景',
      gradientSubtitle: '随主题色与明暗切换星夜极光 / 晴空远山。',
      pickerLabel: '图片与动图 (JPG / PNG / WebP / GIF)',
      updatedToast: '横幅背景已更新',
      unsupportedToast: '仅支持静态图片或 GIF / WebP 动图格式',
      pickFailedToast: '读取所选图片失败',
      closeLabel: '关闭',
    );
  }
}

class _ResolvedBannerMedia {
  const _ResolvedBannerMedia({
    this.localPath,
    this.remoteCandidates = const <String>[],
  });

  final String? localPath;
  final List<String> remoteCandidates;
}

RecentWatchBanner? _matchActiveBanner(
  List<RecentWatchBanner> candidates,
  String? resolvedUrl,
) {
  if (candidates.isEmpty) return null;
  if (resolvedUrl != null && resolvedUrl.isNotEmpty) {
    for (final item in candidates) {
      if (item.url == resolvedUrl) return item;
    }
  }
  return candidates.first;
}

_ResolvedBannerMedia _resolveBannerMedia({
  required ProfileBannerMode mode,
  required String customBannerPath,
  required List<RecentWatchBanner> recentWatchCandidates,
}) {
  if (mode == ProfileBannerMode.customImage &&
      ProfileBannerStore.hasUsableLocalBanner(customBannerPath)) {
    return _ResolvedBannerMedia(localPath: customBannerPath.trim());
  }
  final urls = [for (final item in recentWatchCandidates) item.url];
  if (mode == ProfileBannerMode.recentWatch && urls.isNotEmpty) {
    return _ResolvedBannerMedia(remoteCandidates: urls);
  }
  // 自定义图片失效时，若有最近观看封面候选则优雅回落，免得留空。
  if (mode == ProfileBannerMode.customImage && urls.isNotEmpty) {
    return _ResolvedBannerMedia(remoteCandidates: urls);
  }
  return const _ResolvedBannerMedia();
}

BoxDecoration _cardDecoration(BuildContext context) => BoxDecoration(
  color: heroCardFillOf(context),
  borderRadius: BorderRadius.circular(AppRadius.md),
);

/// 这一页的一张卡片（用于订阅作者列表）。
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

/// 叠压在全宽 Hero 底部渐隐区上的前景资料段（透明无边框，仅负责与下方网格对齐宽轨道）。
///
/// 最外层保留一个无背景透明 [Container]，既保持视觉上 0 边框 / 0 盒子，
/// 又让回归测试仍能通过用户名向上的首个 `Container` 量出内容轨道宽度。
class _ProfileHeroSection extends ConsumerWidget {
  const _ProfileHeroSection({
    this.account,
    this.siteHost,
    this.narrow = false,
    required this.minHeight,
    required this.topInset,
    required this.palette,
    required this.collectionCount,
    required this.followCount,
    required this.watchedCount,
    required this.recentWatchBanner,
  });

  final Account? account;
  final String? siteHost;
  final bool narrow;
  final double minHeight;
  final double topInset;
  final ProfileHeroPalette palette;
  final int collectionCount;
  final int followCount;
  final int watchedCount;
  final RecentWatchBanner? recentWatchBanner;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = this.account;
    return Container(
      key: const Key('profile_banner_card'),
      constraints: BoxConstraints(minHeight: minHeight),
      padding: EdgeInsets.fromLTRB(0, topInset + (narrow ? 40 : 64), 0, 8),
      alignment: Alignment.bottomLeft,
      child: account == null
          ? _SignedOutHeroContent(
              narrow: narrow,
              palette: palette,
              recentWatchBanner: recentWatchBanner,
            )
          : _SignedInHeroContent(
              account: account,
              siteHost: siteHost,
              narrow: narrow,
              palette: palette,
              collectionCount: collectionCount,
              followCount: followCount,
              watchedCount: watchedCount,
              recentWatchBanner: recentWatchBanner,
            ),
    );
  }
}

/// 参考图同款左侧频道式个人资料区：
/// 大圆形头像居左，右侧自上而下排开大粗体昵称、站点与紧凑数据行、副元信息、胶囊按钮排。
class _SignedInHeroContent extends ConsumerWidget {
  const _SignedInHeroContent({
    required this.account,
    this.siteHost,
    this.narrow = false,
    required this.palette,
    required this.collectionCount,
    required this.followCount,
    required this.watchedCount,
    required this.recentWatchBanner,
  });

  final Account account;
  final String? siteHost;
  final bool narrow;
  final ProfileHeroPalette palette;
  final int collectionCount;
  final int followCount;
  final int watchedCount;
  final RecentWatchBanner? recentWatchBanner;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final bannerL10n = _BannerL10n.of(context);
    final hasAvatar = account.avatarUrl?.isNotEmpty == true;
    final avatarRadius = narrow
        ? profileHeroCompactAvatarRadius
        : profileHeroAvatarRadius;
    final name = accountDisplayName(account, l10n);
    final ready = hasAccountProfile(account);
    final meta = [
      if (account.email?.isNotEmpty == true) account.email!,
      if (account.joinedLabel?.isNotEmpty == true) account.joinedLabel!,
    ];
    final siteHost = this.siteHost;

    final stats = [
      (
        Symbols.favorite_rounded,
        l10n.favorite,
        '$collectionCount',
        () => context.push('/library/favorites'),
      ),
      (
        Symbols.group_rounded,
        l10n.followed,
        '$followCount',
        () => context.push('/library/subscriptions'),
      ),
      (
        Symbols.history_rounded,
        l10n.watched,
        '$watchedCount',
        () => context.push('/library/history'),
      ),
    ];

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // 左侧大圆形头像 + 右下角小编辑钮（点击区不伸进头像中心）。
        Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: palette.avatarBorder, width: 2),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: palette.isDark ? .36 : .14,
                    ),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: PressScale(
                child: InkWell(
                  customBorder: const CircleBorder(),
                  overlayColor: const WidgetStatePropertyAll(
                    Colors.transparent,
                  ),
                  onTap: () => unawaited(_openProfile(context, ref, account)),
                  child: CircleAvatar(
                    radius: avatarRadius,
                    backgroundColor: palette.avatarFill,
                    backgroundImage: hasAvatar
                        ? appNetworkImage(account.avatarUrl!)
                        : null,
                    child: hasAvatar
                        ? null
                        : Icon(
                            Symbols.person_rounded,
                            size: narrow ? 28 : 36,
                            color: palette.inkSubtle,
                          ),
                  ),
                ),
              ),
            ),
            Positioned(
              right: 0,
              bottom: 0,
              child: PressScale(
                child: IconButton(
                  tooltip: l10n.editProfile,
                  style: IconButton.styleFrom(
                    overlayColor: Colors.transparent,
                    backgroundColor: palette.editFill,
                    foregroundColor: palette.ink,
                    side: BorderSide(color: palette.pillBorder),
                    minimumSize: _editButtonSize,
                    fixedSize: _editButtonSize,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: EdgeInsets.zero,
                  ),
                  icon: const Icon(Symbols.edit_rounded, size: 14),
                  onPressed: () => unawaited(_showEditProfile(context, account)),
                ),
              ),
            ),
          ],
        ),
        SizedBox(width: narrow ? 16 : 20),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // 第 1 行：大粗体用户名。
              if (ready)
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: narrow ? 22 : 28,
                    fontWeight: FontWeight.w800,
                    height: 1.15,
                    color: palette.ink,
                    shadows: palette.textShadows,
                  ),
                )
              else
                const AccountSkeleton(
                  width: 160,
                  height: 28,
                  radius: AppRadius.sm,
                ),
              const SizedBox(height: 6),
              // 第 2 行：站点域名 + 紧凑图标统计数据（复刻参考图第二行节奏）。
              Wrap(
                spacing: 12,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (siteHost != null && siteHost.isNotEmpty)
                    Text(
                      siteHost,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: palette.inkSubtle,
                        shadows: palette.textShadows,
                      ),
                    ),
                  _CompactStatRow(stats: stats, palette: palette),
                ],
              ),
              if (meta.isNotEmpty) ...[
                const SizedBox(height: 6),
                // 第 3 行：邮箱 · 加入时间。
                Text(
                  meta.join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: palette.inkSubtle,
                    shadows: palette.textShadows,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              // 第 4 行：胶囊操作按钮排（自定义背景 / 设置 / 更多），复刻参考图底部按钮行。
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ProfileHeroPillButton(
                    buttonKey: const Key('customize_banner_button'),
                    palette: palette,
                    icon: Symbols.wallpaper_rounded,
                    label: bannerL10n.customizeBanner,
                    tooltip: bannerL10n.dialogTitle,
                    onPressed: () => unawaited(
                      _showBannerSettingsDialog(
                        context,
                        ref,
                        recentWatchBanner: recentWatchBanner,
                      ),
                    ),
                  ),
                  ProfileHeroPillButton(
                    palette: palette,
                    icon: Symbols.settings_rounded,
                    label: l10n.settings,
                    tooltip: l10n.settings,
                    onPressed: () => context.go('/settings'),
                  ),
                  Builder(
                    builder: (buttonContext) => PressScale(
                      child: IconButton(
                        tooltip: MaterialLocalizations.of(
                          context,
                        ).popupMenuLabel,
                        style: IconButton.styleFrom(
                          overlayColor: Colors.transparent,
                          backgroundColor: palette.pillFill,
                          hoverColor: palette.pillHoverFill,
                          foregroundColor: palette.ink,
                          side: palette.isDark
                              ? null
                              : BorderSide(color: palette.pillBorder),
                          minimumSize: const Size(36, 36),
                          fixedSize: const Size(36, 36),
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
            ],
          ),
        ),
      ],
    );
  }

  /// 弹出「⋯」菜单：正下方 5px、水平居中对齐按钮，不盖住上方统计数字。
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
      popUpAnimationStyle: AnimationStyle(
        duration: motionDuration(buttonContext, AppMotion.brief),
        reverseDuration: motionDuration(buttonContext, AppMotion.instant),
        curve: AppMotion.glide,
        reverseCurve: AppMotion.crispExit,
      ),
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

/// 紧凑数据行：小图标 + 粗体数字 + 标签同行排列，每项可点进对应清单页。
class _CompactStatRow extends StatelessWidget {
  const _CompactStatRow({required this.stats, required this.palette});

  /// 每项是（图标，标签，数值，点击回调）。
  final List<(IconData, String, String, VoidCallback)> stats;
  final ProfileHeroPalette palette;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < stats.length; i++) ...[
          if (i > 0) const SizedBox(width: 10),
          PressScale(
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              overlayColor: const WidgetStatePropertyAll(Colors.transparent),
              onTap: stats[i].$4,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(stats[i].$1, size: 14, color: palette.inkSubtle),
                    const SizedBox(width: 4),
                    RollingNumber(
                      text: stats[i].$3,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: palette.ink,
                        shadows: palette.textShadows,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      stats[i].$2,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 13,
                        color: palette.inkSubtle,
                        shadows: palette.textShadows,
                      ),
                    ),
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

/// 未登录时的参考图同款左侧频道式资料区：大占位头像、说明文字与胶囊按钮排。
class _SignedOutHeroContent extends ConsumerWidget {
  const _SignedOutHeroContent({
    required this.narrow,
    required this.palette,
    required this.recentWatchBanner,
  });

  final bool narrow;
  final ProfileHeroPalette palette;
  final RecentWatchBanner? recentWatchBanner;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final bannerL10n = _BannerL10n.of(context);
    final avatarRadius = narrow
        ? profileHeroCompactAvatarRadius
        : profileHeroAvatarRadius;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: palette.avatarBorder, width: 2),
          ),
          child: CircleAvatar(
            radius: avatarRadius,
            backgroundColor: palette.avatarFill,
            child: Icon(
              Symbols.person_rounded,
              size: narrow ? 28 : 36,
              color: palette.inkSubtle,
            ),
          ),
        ),
        SizedBox(width: narrow ? 16 : 20),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l10n.signedOut,
                style: TextStyle(
                  fontSize: narrow ? 22 : 28,
                  fontWeight: FontWeight.w800,
                  height: 1.15,
                  color: palette.ink,
                  shadows: palette.textShadows,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                l10n.loginSubtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  color: palette.inkSubtle,
                  shadows: palette.textShadows,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  PressScale(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        shape: const StadiumBorder(),
                      ),
                      onPressed: () => context.push('/login'),
                      child: Text(l10n.login),
                    ),
                  ),
                  ProfileHeroPillButton(
                    buttonKey: const Key('customize_banner_button'),
                    palette: palette,
                    icon: Symbols.wallpaper_rounded,
                    label: bannerL10n.customizeBanner,
                    tooltip: bannerL10n.dialogTitle,
                    onPressed: () => unawaited(
                      _showBannerSettingsDialog(
                        context,
                        ref,
                        recentWatchBanner: recentWatchBanner,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 弹出「自定义横幅背景」对话框：切换最近观看封面、本地静态图/动图或默认星夜/晴空远景。
Future<void> _showBannerSettingsDialog(
  BuildContext context,
  WidgetRef ref, {
  required RecentWatchBanner? recentWatchBanner,
}) => showAppDialog<void>(
  context: context,
  builder: (dialogContext) =>
      _BannerSettingsDialog(recentWatchBanner: recentWatchBanner),
);

class _BannerSettingsDialog extends ConsumerStatefulWidget {
  const _BannerSettingsDialog({required this.recentWatchBanner});

  final RecentWatchBanner? recentWatchBanner;

  @override
  ConsumerState<_BannerSettingsDialog> createState() =>
      _BannerSettingsDialogState();
}

class _BannerSettingsDialogState extends ConsumerState<_BannerSettingsDialog> {
  bool _picking = false;

  Future<void> _selectMode(ProfileBannerMode mode) async {
    final bannerL10n = _BannerL10n.of(context);
    await ref
        .read(settingsProvider.notifier)
        .saveChanges((current) => current.copyWith(profileBannerMode: mode));
    if (!mounted) return;
    showAppToast(
      context,
      bannerL10n.updatedToast,
      icon: Symbols.wallpaper_rounded,
    );
    Navigator.of(context).pop();
  }

  Future<void> _pickLocalBanner() async {
    if (_picking) return;
    final bannerL10n = _BannerL10n.of(context);
    setState(() => _picking = true);
    try {
      final persisted = await ProfileBannerStore.pickAndPersistBanner(
        label: bannerL10n.pickerLabel,
      );
      if (persisted == null || !mounted) return;
      await ref
          .read(settingsProvider.notifier)
          .saveChanges(
            (current) => current.copyWith(
              profileBannerMode: ProfileBannerMode.customImage,
              profileBannerPath: persisted,
            ),
          );
      if (!mounted) return;
      showAppToast(
        context,
        bannerL10n.updatedToast,
        icon: Symbols.image_rounded,
      );
      Navigator.of(context).pop();
    } on FormatException {
      if (mounted) {
        showAppToast(
          context,
          bannerL10n.unsupportedToast,
          icon: Symbols.error_rounded,
        );
      }
    } catch (_) {
      if (mounted) {
        showAppToast(
          context,
          bannerL10n.pickFailedToast,
          icon: Symbols.error_rounded,
        );
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bannerL10n = _BannerL10n.of(context);
    final settings =
        ref.watch(settingsProvider).valueOrNull ?? const AppSettings();
    final mode = settings.profileBannerMode;
    final hasLocalFile = ProfileBannerStore.hasUsableLocalBanner(
      settings.profileBannerPath,
    );
    final localFileName = hasLocalFile
        ? path.basename(settings.profileBannerPath)
        : null;
    final dialogWidth = AppResponsive.scaled(context, 420).clamp(
      0.0,
      AppResponsive.contentWidthFor(MediaQuery.sizeOf(context).width),
    );

    return AlertDialog(
      title: Text(bannerL10n.dialogTitle),
      content: SizedBox(
        width: dialogWidth,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                bannerL10n.dialogHint,
                style: TextStyle(
                  fontSize: 12,
                  color: AppDesignTokens.inkSubtleOf(context),
                ),
              ),
              const SizedBox(height: 16),
              _BannerOptionTile(
                key: const Key('banner_option_recent_watch'),
                icon: Symbols.history_rounded,
                title: bannerL10n.recentWatchTitle,
                subtitle: widget.recentWatchBanner == null
                    ? bannerL10n.recentWatchEmptyHint
                    : (widget.recentWatchBanner!.title != null
                          ? '${bannerL10n.recentWatchSubtitle}\n'
                                '${bannerL10n.recentWatchCurrentPrefix}'
                                '${widget.recentWatchBanner!.title!}'
                          : bannerL10n.recentWatchSubtitle),
                selected: mode == ProfileBannerMode.recentWatch,
                onTap: _picking
                    ? null
                    : () => unawaited(
                        _selectMode(ProfileBannerMode.recentWatch),
                      ),
              ),
              const SizedBox(height: 10),
              _BannerOptionTile(
                key: const Key('banner_option_custom_image'),
                icon: Symbols.image_rounded,
                title: bannerL10n.customImageTitle,
                subtitle: localFileName != null
                    ? '${bannerL10n.customImageSubtitle}\n$localFileName'
                    : bannerL10n.customImageSubtitle,
                selected: mode == ProfileBannerMode.customImage,
                trailing: PressScale(
                  child: OutlinedButton(
                    key: const Key('banner_pick_local_file_button'),
                    onPressed: _picking
                        ? null
                        : () => unawaited(_pickLocalBanner()),
                    child: Text(
                      hasLocalFile
                          ? bannerL10n.changeImage
                          : bannerL10n.chooseImage,
                    ),
                  ),
                ),
                onTap: _picking
                    ? null
                    : () => unawaited(
                        hasLocalFile
                            ? _selectMode(ProfileBannerMode.customImage)
                            : _pickLocalBanner(),
                      ),
              ),
              const SizedBox(height: 10),
              _BannerOptionTile(
                key: const Key('banner_option_gradient'),
                icon: Symbols.landscape_rounded,
                title: bannerL10n.gradientTitle,
                subtitle: bannerL10n.gradientSubtitle,
                selected: mode == ProfileBannerMode.gradient,
                onTap: _picking
                    ? null
                    : () => unawaited(_selectMode(ProfileBannerMode.gradient)),
              ),
            ],
          ),
        ),
      ),
      actions: [
        PressScale(
          child: TextButton(
            onPressed: _picking ? null : () => Navigator.of(context).pop(),
            child: Text(bannerL10n.closeLabel),
          ),
        ),
      ],
    );
  }
}

class _BannerOptionTile extends StatelessWidget {
  const _BannerOptionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
    this.trailing,
    super.key,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final accent = AppDesignTokens.accentOf(context);
    return PressScale(
      enabled: onTap != null,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.md),
          onTap: onTap,
          child: AnimatedContainer(
            duration: motionDuration(context, AppMotion.standard),
            curve: AppMotion.settle,
            decoration: BoxDecoration(
              color: selected
                  ? accent.withValues(alpha: .10)
                  : AppDesignTokens.fieldFillOf(context),
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(
                color: selected ? accent : AppDesignTokens.strokeOf(context),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: 20,
                    fill: selected ? 1 : 0,
                    color: selected
                        ? accent
                        : AppDesignTokens.inkSubtleOf(context),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: AppDesignTokens.inkOf(context),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: AppDesignTokens.inkSubtleOf(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: 8),
                    trailing!,
                  ],
                  const SizedBox(width: 8),
                  AnimatedCheckmark(
                    visible: selected,
                    icon: Symbols.check_circle_rounded,
                    size: 18,
                    color: accent,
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
