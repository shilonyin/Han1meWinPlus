import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import '../../core/loading_indicators.dart';
import '../../core/settings.dart';
import '../../data/han1me_repository.dart';
import '../../data/local/library_repository.dart';
import '../../data/local/video_meta_cache.dart';
import '../../data/local/watch_repository.dart';
import '../../domain/models/account.dart';
import '../../domain/models/library.dart';
import '../../domain/models/site_notification.dart';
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
import 'account_home_overview_panel.dart';
import 'account_playlists_panel.dart';
import 'account_settings_panel.dart';
import 'account_skeleton.dart';
import 'profile_banner_store.dart';
import 'user_comment_history_panel.dart';
import 'user_uploads_panel.dart';

/// 头像右下角快捷编辑钮的大小（匹配放大后的 128px 频道头像）。
const Size _editButtonSize = Size(32, 32);

/// 个人页视频网格每批渐进渲染的卡片数量。
///
/// 观看记录可达数百条，外层 ListView 中 `VideoCardGrid(shrinkWrap: true)` 一次性实例化全量卡片
/// 会导致单帧 build 飙升超过 120ms 并触发数百个缩略图并发请求；按 36 张分批并在滚近底部时自动续展。
const int _initialGridWindow = 36;
const int _gridWindowStep = 36;

/// 「我的」页头部胶囊切换的三大官网视图模式。
enum _AccountSection { profile, settings, subscriptions }

String _accountTr(BuildContext context, String zh, String tw, String en) {
  final locale = Localizations.localeOf(context);
  if (locale.languageCode == 'en') return en;
  final isTw =
      locale.scriptCode == 'Hant' ||
      const {'TW', 'HK', 'MO'}.contains(locale.countryCode);
  return isTw ? tw : zh;
}

/// 「我的」页面：全宽顶通沉浸式 Hero 背景 + 官网同款个人频道头部与三大模式导航。
///
/// 头部按官网排布：左侧大圆形头像，右侧依次为大粗体昵称、`@ID · 订阅者 · 视频数` 主元信息行、
/// 柔和副信息摘要与官网同款 5 胶囊按钮排（个人中心 / 账户设置 / 订阅内容 / 上传视频 / 分享或退出登录），
/// 右上角低调保留自定义背景入口；下方无缝切换官网顺序的 8 页签内容、账户设置表单与订阅动态。
class AccountPage extends ConsumerStatefulWidget {
  const AccountPage({super.key});

  @override
  ConsumerState<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends ConsumerState<AccountPage> {
  /// 当前主视图模式：个人中心 / 账户设置 / 订阅内容。
  _AccountSection _section = _AccountSection.profile;

  /// 个人中心模式下的当前页签（与官网顺序严格一致）：
  /// 0 首页 / 1 观看记录 / 2 稍后观看 / 3 点赞 / 4 评论与回复 / 5 播放清单 /
  /// 6 上传的视频 / 7 审核中的视频。
  int _profileTab = 0;

  /// 账户设置模式下的当前页签（与官网 `/user/<id>/edit` 一致）：
  /// 0 首页 / 1 编辑个人档案 / 2 更改密码 / 3 账号管理。
  int _settingsTab = 0;

  /// 最近一次页签或视图切换的水平方向：`+1` 向右、`-1` 向左。
  int _tabDirection = 0;

  final ScrollController _scrollController = ScrollController();

  /// 页签栏最右侧搜索框的展开状态与实时过滤词。
  bool _searchOpen = false;
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  /// 最近观看候选池中实际通过横屏尺寸筛选并展示出来的封面地址。
  String? _resolvedRecentUrl;

  /// 各云端列表分区已追加加载的后续页影片、排序与编辑状态。
  final Map<String, List<FollowingVideo>> _extraTabVideos = {};
  final Map<String, int> _loadedTabPages = {};
  final Set<String> _loadingMoreTabs = {};
  final Map<String, String> _tabSort = <String, String>{
    'history': 'latest',
    'watchLater': 'latest',
  };
  final Map<String, List<FollowingVideo>> _sortedTabVideos = {};
  final Map<String, int> _sortedTabTotalPages = {};
  final Set<String> _sortingTabs = {};
  final Map<String, Set<String>> _removedCodes = {};
  final Set<String> _deletingCodes = {};

  /// 点赞页签子分类：0 视频 / 1 评论 / 2 回复（与官网 `/user/<id>/likes` 一致）。
  int _likesSubTab = 0;

  /// 点赞子分类切换的水平方向：`+1` 向右、`-1` 向左。
  int _likesSubDirection = 0;

  /// 页签栏锚点，供首页点击「查看更多」时平滑滚回页签顶部呈现完整过渡动画。
  final GlobalKey _tabBarAnchorKey = GlobalKey();

  /// 当前视频列表页签是否处于右上角 `×` 快捷删除编辑态。
  bool _editingGrid = false;
  String? _paginationUserId;

  /// 各视频网格分区当前已展开的渲染数量（渐进式分页窗口，避免数百条历史首帧全量构建卡顿）。
  final Map<String, int> _visibleVideoCount = <String, int>{};
  int _lastActiveGridTotal = 0;
  String? _lastActiveGridSection;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScrollCheckGridWindow);
    // 资料还没回来就趁进这一页补拉一下：用户名此刻显示的是占位骨架。
    Future.microtask(() => ref.read(accountProvider.notifier).ensureProfile());
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScrollCheckGridWindow);
    _scrollController.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  /// 滚动接近底部时自动无感展开下一批本地卡片窗口，消除长列表首帧卡顿同时保持流畅浏览。
  void _onScrollCheckGridWindow() {
    if (!_scrollController.hasClients || _section != _AccountSection.profile) {
      return;
    }
    final section = _lastActiveGridSection;
    if (section == null) return;
    final currentLimit = _visibleVideoCount[section] ?? _initialGridWindow;
    if (currentLimit >= _lastActiveGridTotal) return;
    final pos = _scrollController.position;
    if (pos.maxScrollExtent - pos.pixels < 720) {
      setState(() {
        _visibleVideoCount[section] = currentLimit + _gridWindowStep;
      });
    }
  }

  void _selectSection(_AccountSection next, {int? profileTab, int? settingsTab}) {
    final prevIndex = _section.index;
    setState(() {
      if (next.index != prevIndex) {
        _tabDirection = next.index > prevIndex ? 1 : -1;
      }
      _section = next;
      _editingGrid = false;
      if (profileTab != null) _profileTab = profileTab;
      if (settingsTab != null) _settingsTab = settingsTab;
      _visibleVideoCount.clear();
    });
  }

  void _selectProfileTab(int next, {bool scrollToTabs = false}) {
    if (_section == _AccountSection.profile && next == _profileTab) return;
    setState(() {
      _tabDirection = next > _profileTab ? 1 : -1;
      _section = _AccountSection.profile;
      _profileTab = next;
      _editingGrid = false;
      _visibleVideoCount.clear();
    });
    if (scrollToTabs) {
      _smoothScrollToTabHeader();
    }
  }

  /// 从首页下方区块点击「查看更多」切入目标页签时，平滑把视角带回页签正上方，
  /// 避免内容高度变化触发 ListView 硬跳顶吃掉过渡动画。
  void _smoothScrollToTabHeader() {
    if (!_scrollController.hasClients) return;
    final current = _scrollController.offset;
    if (current <= 24) return;
    double target = 0;
    final tabContext = _tabBarAnchorKey.currentContext;
    if (tabContext != null) {
      final box = tabContext.findRenderObject() as RenderBox?;
      if (box != null && box.attached) {
        final topInViewport = box.localToGlobal(Offset.zero).dy;
        final desiredTop = profileHeroTopNavHeight + 16;
        target = (current + topInViewport - desiredTop).clamp(
          0.0,
          _scrollController.position.maxScrollExtent,
        );
      }
    }
    if ((current - target).abs() < 4) return;
    final duration = motionDuration(context, AppMotion.dialog);
    if (duration == Duration.zero) {
      _scrollController.jumpTo(target);
      return;
    }
    unawaited(
      _scrollController.animateTo(
        target,
        duration: duration,
        curve: AppMotion.glide,
      ),
    );
  }

  void _selectSettingsTab(int next) {
    if (next == _settingsTab) return;
    setState(() {
      _tabDirection = next > _settingsTab ? 1 : -1;
      _settingsTab = next;
    });
  }

  void _openTabSearch() {
    setState(() => _searchOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocusNode.requestFocus();
    });
  }

  void _closeTabSearch() {
    _searchController.clear();
    _searchFocusNode.unfocus();
    setState(() {
      _searchOpen = false;
      _searchQuery = '';
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final account = ref.watch(accountProvider).valueOrNull;
    // 未登录状态下自动退回个人中心，不滞留在需登录的账户设置视图。
    final activeSection = account == null && _section == _AccountSection.settings
        ? _AccountSection.profile
        : _section;
    final library = ref.watch(libraryProvider).valueOrNull;
    final watch = ref.watch(watchProvider).valueOrNull;
    final remote = ref.watch(remoteLibraryProvider).valueOrNull;
    final remoteHistory = remote?.history ?? const <FollowingVideo>[];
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

    // Hero 高度随窗口高度推导：宽屏约 400–430px，顶通至浮层导航栏背后，
    // 中上部完整展现画面主体，下方资料区与首排卡片一并落在首屏视野内。
    final heroHeight = narrow
        ? (size.height * 0.38).clamp(280.0, 340.0).toDouble()
        : (size.height * 0.46).clamp(330.0, 420.0).toDouble();
    final topInset = permanentNavigationDrawer(context)
        ? profileHeroTopNavHeight
        : AppTopBar.controlsInset + 12;

    // 内容轨道与网格共用宽内容轨道，宽屏只保留页面 gutter，不把内容压在中间窄栏里。
    final contentWidth = AppResponsive.contentWidthFor(
      size.width,
      cap: AppResponsive.wideContentCap,
    );

    final minTabBodyHeight = tabSectionMinBodyHeight(
      size.height,
      reservedTop: topInset + 96,
    );

    return Scaffold(
      backgroundColor: pageBg,
      body: ScrollSyncedHeroStack(
        controller: _scrollController,
        backdropHeight: heroHeight + profileHeroBackdropOverflow,
        backdrop: ProfileHeroBackdrop(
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
        scrollable: ListView(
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
                        baseUrl: bannerSettings.baseUrl,
                        siteHost: siteHost,
                        narrow: narrow,
                        minHeight: heroHeight,
                        topInset: topInset,
                        palette: palette,
                        activeSection: activeSection,
                        collectionCount: favorites.length,
                        followCount: artists.length,
                        watchedCount: histories.length,
                        recentWatchBanner: activeRecentBanner,
                        onSelectSection: (section) => _selectSection(section),
                        onOpenEditProfile: () => _selectSection(
                          _AccountSection.settings,
                          settingsTab: 1,
                        ),
                        onTapFavoritesStat: () =>
                            _selectProfileTab(3, scrollToTabs: true),
                        onTapFollowsStat: () =>
                            _selectSection(_AccountSection.subscriptions),
                        onTapHistoryStat: () =>
                            _selectProfileTab(1, scrollToTabs: true),
                      ),
                    ),
                    const SizedBox(height: _sectionGap),
                    FadeSlideIn(
                      order: 1,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          KeyedSubtree(
                            key: _tabBarAnchorKey,
                            child: _buildSectionTabBar(
                              context,
                              l10n: l10n,
                              activeSection: activeSection,
                              narrow: narrow,
                            ),
                          ),
                          const SizedBox(height: 20),
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: minTabBodyHeight,
                            ),
                            child: _AccountSectionSwitcher(
                              direction: _tabDirection,
                              child: KeyedSubtree(
                                key: ValueKey<String>(
                                  '${activeSection.name}:'
                                  '${activeSection == _AccountSection.settings ? _settingsTab : _profileTab}',
                                ),
                                child: _buildSectionBody(
                                  context,
                                  l10n: l10n,
                                  account: account,
                                  activeSection: activeSection,
                                ),
                              ),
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
      ),
    );
  }

  Widget _buildSectionTabBar(
    BuildContext context, {
    required AppLocalizations l10n,
    required _AccountSection activeSection,
    required bool narrow,
  }) {
    if (activeSection == _AccountSection.settings) {
      return UnderlineTabStrip(
        labels: _settingsTabLabels(context, l10n),
        index: _settingsTab,
        onSelected: _selectSettingsTab,
        spacing: 8,
      );
    }
    if (activeSection == _AccountSection.subscriptions) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: UnderlineTabStrip(
              labels: [_accountTr(context, '订阅内容', '訂閱內容', 'Subscriptions')],
              index: 0,
              onSelected: (_) {},
              spacing: 8,
            ),
          ),
          const SizedBox(width: 8),
          _AccountTabSearchControl(
            open: _searchOpen,
            narrow: narrow,
            controller: _searchController,
            focusNode: _searchFocusNode,
            onOpen: _openTabSearch,
            onClose: _closeTabSearch,
            onChanged: (value) => setState(() {
              _searchQuery = value;
              _visibleVideoCount.clear();
            }),
          ),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: UnderlineTabStrip(
            labels: _profileTabLabels(context, l10n),
            index: _profileTab,
            dividerBeforeIndex: 6,
            onSelected: _selectProfileTab,
            spacing: 8,
          ),
        ),
        const SizedBox(width: 8),
        _AccountTabSearchControl(
          open: _searchOpen,
          narrow: narrow,
          controller: _searchController,
          focusNode: _searchFocusNode,
          onOpen: _openTabSearch,
          onClose: _closeTabSearch,
          onChanged: (value) => setState(() => _searchQuery = value),
        ),
      ],
    );
  }

  /// 个人中心 8 页签文案：严格对齐官网个人主页从左到右顺序。
  List<String> _profileTabLabels(BuildContext context, AppLocalizations l10n) =>
      [
        _accountTr(context, '首页', '首頁', 'Home'),
        _accountTr(context, '观看记录', '觀看紀錄', 'History'),
        l10n.watchLater,
        _accountTr(context, '点赞', '按讚', 'Likes'),
        _accountTr(context, '评论与回复', '評論與回覆', 'Comments'),
        l10n.playlists,
        _accountTr(context, '上传的视频', '上傳的影片', 'Uploads'),
        _accountTr(context, '审核中的视频', '審核中的影片', 'Pending'),
      ];

  /// 账户设置 4 页签文案：对齐官网 `/user/<id>/edit` 并承接多账号管理。
  List<String> _settingsTabLabels(
    BuildContext context,
    AppLocalizations l10n,
  ) => [
    _accountTr(context, '首页', '首頁', 'Overview'),
    _accountTr(context, '编辑个人档案', '編輯個人檔案', 'Edit Profile'),
    l10n.changePassword,
    l10n.accountManage,
  ];

  Widget _buildSectionBody(
    BuildContext context, {
    required AppLocalizations l10n,
    required Account? account,
    required _AccountSection activeSection,
  }) {
    if (activeSection == _AccountSection.settings && account != null) {
      return AccountSettingsPanel(account: account, subTab: _settingsTab);
    }
    final library = ref.watch(libraryProvider).valueOrNull;
    final remote = ref.watch(remoteLibraryProvider).valueOrNull;
    if (activeSection == _AccountSection.subscriptions) {
      final artists =
          (remote?.subscriptionArtists.isNotEmpty == true
              ? remote!.subscriptionArtists
              : library?.artists) ??
          const <SubscribedArtist>[];
      final videos =
          remote?.subscriptions.map(_videoCard).toList(growable: false) ??
          const <VideoCard>[];
      return AccountSubscriptionsPanel(
        artists: artists,
        videos: videos,
        searchQuery: _searchQuery,
      );
    }
    return _profileTabContent(context, l10n);
  }

  Future<void> _changeTabSort(String section, String sort, String? userId) async {
    if ((_tabSort[section] ?? 'latest') == sort) return;
    setState(() {
      _tabSort[section] = sort;
      _extraTabVideos.remove(section);
      _loadedTabPages.remove(section);
      _sortedTabVideos.remove(section);
      _sortedTabTotalPages.remove(section);
      _sortingTabs.remove(section);
      _loadingMoreTabs.remove(section);
      _visibleVideoCount.remove(section);
    });
    if (sort == 'latest' || userId == null || userId.isEmpty) return;
    setState(() => _sortingTabs.add(section));
    try {
      final repo = ref.read(han1meRepositoryProvider);
      final settings = await ref.read(settingsProvider.future);
      final page = await repo.libraryTabPage(
        settings.resolvedBaseUrl,
        userId,
        section,
        1,
        sort: sort,
      );
      if (!mounted || (_tabSort[section] ?? 'latest') != sort) return;
      setState(() {
        _sortedTabVideos[section] = page.videos;
        _sortedTabTotalPages[section] = page.totalPages;
        _loadedTabPages[section] = page.page;
        _sortingTabs.remove(section);
      });
    } catch (error) {
      if (!mounted || (_tabSort[section] ?? 'latest') != sort) return;
      setState(() => _sortingTabs.remove(section));
      showAppToast(
        context,
        AppLocalizations.of(context)!.loadFailed('$error'),
      );
    }
  }

  Future<void> _loadMoreSection(String section, String userId) async {
    if (_loadingMoreTabs.contains(section)) return;
    final nextPage = (_loadedTabPages[section] ?? 1) + 1;
    final activeSort = _tabSort[section] ?? 'latest';
    setState(() => _loadingMoreTabs.add(section));
    try {
      final repo = ref.read(han1meRepositoryProvider);
      final settings = await ref.read(settingsProvider.future);
      final page = await repo.libraryTabPage(
        settings.resolvedBaseUrl,
        userId,
        section,
        nextPage,
        sort: activeSort,
      );
      if (!mounted || (_tabSort[section] ?? 'latest') != activeSort) return;
      setState(() {
        final list = _extraTabVideos.putIfAbsent(section, () => []);
        final seen = list.map((e) => e.videoCode).toSet();
        for (final item in page.videos) {
          if (seen.add(item.videoCode)) list.add(item);
        }
        _loadedTabPages[section] = page.page;
        if (activeSort != 'latest') {
          _sortedTabTotalPages[section] = page.totalPages;
        }
        _loadingMoreTabs.remove(section);
      });
    } catch (error) {
      if (!mounted || (_tabSort[section] ?? 'latest') != activeSort) return;
      setState(() => _loadingMoreTabs.remove(section));
      showAppToast(
        context,
        AppLocalizations.of(context)!.loadFailed('$error'),
      );
    }
  }

  Future<void> _removeVideoFromSection(
    String section,
    String videoCode,
  ) async {
    final opKey = '$section:$videoCode';
    if (_deletingCodes.contains(opKey)) return;
    final account = ref.read(accountProvider).valueOrNull;
    final remote = ref.read(remoteLibraryProvider).valueOrNull;
    final watchNotifier = ref.read(watchProvider.notifier);
    final libraryNotifier = ref.read(libraryProvider.notifier);
    final repo = ref.read(han1meRepositoryProvider);
    final token = remote?.csrfToken ?? account?.csrfToken;
    final userId = account?.id;
    final localHistories =
        ref.read(watchProvider).valueOrNull?.histories ?? const <WatchHistory>[];

    setState(() {
      _deletingCodes.add(opKey);
      _removedCodes.putIfAbsent(section, () => <String>{}).add(videoCode);
    });
    try {
      if (userId != null &&
          userId.isNotEmpty &&
          token != null &&
          token.isNotEmpty) {
        final settings = await ref.read(settingsProvider.future);
        switch (section) {
          case 'history':
            await repo.deleteHistory(settings.resolvedBaseUrl, token, videoCode);
          case 'watchLater':
            await repo.saveToPlaylist(
              settings.resolvedBaseUrl,
              token,
              'save',
              videoCode,
              false,
            );
          case 'favorites':
            await repo.setFavorite(
              settings.resolvedBaseUrl,
              token,
              userId,
              videoCode,
              false,
            );
        }
      }
      switch (section) {
        case 'history':
          final ids = localHistories
              .where((item) => item.videoCode == videoCode)
              .map((item) => item.id)
              .toSet();
          if (ids.isNotEmpty) await watchNotifier.deleteHistories(ids);
        case 'watchLater':
          await libraryNotifier.removeWatchLater({videoCode});
        case 'favorites':
          await libraryNotifier.removeFavorites({videoCode});
      }
      if (!mounted) return;
      if (userId != null && userId.isNotEmpty) {
        ref.invalidate(remoteLibraryProvider);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _removedCodes[section]?.remove(videoCode);
      });
      showAppToast(
        context,
        AppLocalizations.of(context)!.loadFailed('$error'),
      );
    } finally {
      if (mounted) {
        setState(() => _deletingCodes.remove(opKey));
      }
    }
  }

  List<VideoCard> _applyLocalSortFallback(List<VideoCard> items, String sort) {
    if (sort == 'oldest') return items.reversed.toList(growable: false);
    if (sort == 'popular') {
      final copy = [...items];
      copy.sort((a, b) => _parseApproxCount(b.views).compareTo(_parseApproxCount(a.views)));
      return copy;
    }
    return items;
  }

  static double _parseApproxCount(String? raw) {
    if (raw == null || raw.isEmpty) return 0;
    final match = RegExp(r'([\d.,]+)').firstMatch(raw);
    if (match == null) return 0;
    final base = double.tryParse(match.group(1)!.replaceAll(',', '')) ?? 0;
    if (raw.contains('万') || raw.contains('萬')) return base * 10000;
    if (raw.contains('亿') || raw.contains('億')) return base * 100000000;
    if (raw.toLowerCase().contains('k')) return base * 1000;
    if (raw.toLowerCase().contains('m')) return base * 1000000;
    return base;
  }

  List<VideoCard> _mergeExtraVideos(List<VideoCard> base, String section) {
    final removed = _removedCodes[section] ?? const <String>{};
    final extra = _extraTabVideos[section];
    final merged = <VideoCard>[
      for (final item in base)
        if (!removed.contains(item.id)) item,
    ];
    final seen = merged.map((e) => e.id).toSet();
    if (extra != null && extra.isNotEmpty) {
      for (final item in extra) {
        if (!removed.contains(item.videoCode) && seen.add(item.videoCode)) {
          merged.add(_videoCard(item));
        }
      }
    }
    return merged;
  }

  /// 观看历史：站点的在线记录在前，本地播放记录补在后面，同一部影片只留一条。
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

  /// 个人中心当前页签下的主体内容。
  Widget _profileTabContent(BuildContext context, AppLocalizations l10n) {
    final account = ref.watch(accountProvider).valueOrNull;
    if (_paginationUserId != account?.id) {
      _paginationUserId = account?.id;
      _extraTabVideos.clear();
      _loadedTabPages.clear();
      _loadingMoreTabs.clear();
      _sortedTabVideos.clear();
      _sortedTabTotalPages.clear();
      _sortingTabs.clear();
      _removedCodes.clear();
      _deletingCodes.clear();
      _editingGrid = false;
    }
    final library = ref.watch(libraryProvider).valueOrNull;
    final remote = ref.watch(remoteLibraryProvider).valueOrNull;
    final watch = ref.watch(watchProvider).valueOrNull;
    final favorites = library?.favorites ?? const <FollowingVideo>[];
    final watchLater = library?.watchLater ?? const <FollowingVideo>[];
    final histories = watch?.histories ?? const <WatchHistory>[];

    if (_profileTab == 0) {
      final isRemotePlaylists = account?.id?.isNotEmpty == true && remote != null;
      final playlists = isRemotePlaylists
          ? remote.playlists
          : (library?.playlists ?? const <Playlist>[]);
      final removedHistory = _removedCodes['history'] ?? const <String>{};
      final removedLikes = _removedCodes['favorites'] ?? const <String>{};
      final removedWatchLater = _removedCodes['watchLater'] ?? const <String>{};
      return AccountHomeOverviewPanel(
        historyVideos: _historyCards(histories)
            .where((item) => !removedHistory.contains(item.id))
            .toList(growable: false),
        likedVideos: favorites
            .where((item) => !removedLikes.contains(item.videoCode))
            .map(_videoCard)
            .toList(growable: false),
        watchLaterVideos: watchLater
            .where((item) => !removedWatchLater.contains(item.videoCode))
            .map(_videoCard)
            .toList(growable: false),
        playlists: playlists,
        isRemotePlaylists: isRemotePlaylists,
        searchQuery: _searchQuery,
        onOpenHistory: () => _selectProfileTab(1, scrollToTabs: true),
        onOpenWatchLater: () => _selectProfileTab(2, scrollToTabs: true),
        onOpenLikes: () => _selectProfileTab(3, scrollToTabs: true),
        onOpenPlaylists: () => _selectProfileTab(5, scrollToTabs: true),
      );
    }
    if (_profileTab == 4) {
      return UserCommentHistoryPanel(
        userId: account?.id,
        searchQuery: _searchQuery,
      );
    }
    if (_profileTab == 5) {
      return AccountPlaylistsPanel(
        account: account,
        searchQuery: _searchQuery,
      );
    }
    if (_profileTab == 6) {
      return UserUploadsPanel(
        userId: account?.id,
        searchQuery: _searchQuery,
      );
    }
    if (_profileTab == 7) {
      return UserPendingUploadsPanel(
        userId: account?.id,
        searchQuery: _searchQuery,
      );
    }

    final needle = _searchQuery.trim().toLowerCase();
    final userId = account?.id;
    final isLikesTab = _profileTab == 3;
    final sectionKey = switch (_profileTab) {
      1 => 'history',
      2 => 'watchLater',
      _ => 'favorites',
    };
    final activeSort = _tabSort[sectionKey] ?? 'latest';
    final isSorting = _sortingTabs.contains(sectionKey);

    Widget buildToolbar() {
      final editLabel = _editingGrid
          ? _accountTr(context, '完成编辑', '完成編輯', 'Done')
          : l10n.edit;
      final canEdit = !isLikesTab || _likesSubTab == 0;
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: isLikesTab
                      ? [
                          _AccountFilterPill(
                            buttonKey: const Key('account_likes_sub_video'),
                            label: _accountTr(context, '视频', '影片', 'Videos'),
                            selected: _likesSubTab == 0,
                            onTap: () {
                              if (_likesSubTab == 0) return;
                              setState(() {
                                _likesSubDirection = -1;
                                _likesSubTab = 0;
                              });
                            },
                          ),
                          const SizedBox(width: 8),
                          _AccountFilterPill(
                            buttonKey: const Key('account_likes_sub_comment'),
                            label: _accountTr(context, '评论', '評論', 'Comments'),
                            selected: _likesSubTab == 1,
                            onTap: () {
                              if (_likesSubTab == 1) return;
                              setState(() {
                                _likesSubDirection = 1 > _likesSubTab ? 1 : -1;
                                _likesSubTab = 1;
                                _editingGrid = false;
                              });
                            },
                          ),
                          const SizedBox(width: 8),
                          _AccountFilterPill(
                            buttonKey: const Key('account_likes_sub_reply'),
                            label: _accountTr(context, '回复', '回覆', 'Replies'),
                            selected: _likesSubTab == 2,
                            onTap: () {
                              if (_likesSubTab == 2) return;
                              setState(() {
                                _likesSubDirection = 1;
                                _likesSubTab = 2;
                                _editingGrid = false;
                              });
                            },
                          ),
                        ]
                      : [
                          _AccountFilterPill(
                            buttonKey: const Key('account_sort_latest'),
                            label: l10n.latest,
                            selected: activeSort == 'latest',
                            onTap: () => unawaited(
                              _changeTabSort(sectionKey, 'latest', userId),
                            ),
                          ),
                          const SizedBox(width: 8),
                          _AccountFilterPill(
                            buttonKey: const Key('account_sort_popular'),
                            label: l10n.popular,
                            selected: activeSort == 'popular',
                            onTap: () => unawaited(
                              _changeTabSort(sectionKey, 'popular', userId),
                            ),
                          ),
                          const SizedBox(width: 8),
                          _AccountFilterPill(
                            buttonKey: const Key('account_sort_oldest'),
                            label: l10n.oldest,
                            selected: activeSort == 'oldest',
                            onTap: () => unawaited(
                              _changeTabSort(sectionKey, 'oldest', userId),
                            ),
                          ),
                        ],
                ),
              ),
            ),
            if (canEdit) ...[
              const SizedBox(width: 12),
              _AccountEditModeButton(
                buttonKey: const Key('account_tab_edit_button'),
                label: editLabel,
                editing: _editingGrid,
                onTap: () => setState(() => _editingGrid = !_editingGrid),
              ),
            ],
          ],
        ),
      );
    }

    // 点赞页签切换到「评论」或「回复」子分类时，复用活动卡片面板并带平滑方向切换过渡。
    if (isLikesTab && _likesSubTab != 0) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          buildToolbar(),
          ClipRect(
            child: AppContentSwitcher(
              direction: _likesSubDirection,
              expand: false,
              child: KeyedSubtree(
                key: ValueKey<int>(_likesSubTab),
                child: UserCommentHistoryPanel(
                  userId: userId,
                  searchQuery: _searchQuery,
                  source: UserCommentHistorySource.liked,
                  fixedFilter: _likesSubTab == 1
                      ? UserCommentHistoryFilter.comment
                      : UserCommentHistoryFilter.reply,
                ),
              ),
            ),
          ),
        ],
      );
    }

    final sortedRemote = _sortedTabVideos[sectionKey];
    final (baseVideos, emptyText, more) = switch (_profileTab) {
      1 => (
        activeSort != 'latest' && sortedRemote != null
            ? sortedRemote.map(_videoCard).toList(growable: false)
            : _applyLocalSortFallback(_historyCards(histories), activeSort),
        l10n.noWatchHistory,
        '/library/history',
      ),
      2 => (
        activeSort != 'latest' && sortedRemote != null
            ? sortedRemote.map(_videoCard).toList(growable: false)
            : _applyLocalSortFallback(
                watchLater.map(_videoCard).toList(growable: false),
                activeSort,
              ),
        l10n.noWatchLater,
        '/library/watch-later',
      ),
      _ => (
        favorites.map(_videoCard).toList(growable: false),
        l10n.noFavoriteVideos,
        '/library/favorites',
      ),
    };

    final rawVideos = _mergeExtraVideos(baseVideos, sectionKey);
    final videos = needle.isEmpty
        ? rawVideos
        : rawVideos
              .where(
                (v) =>
                    v.title.toLowerCase().contains(needle) ||
                    (v.artist?.toLowerCase().contains(needle) ?? false),
              )
              .toList(growable: false);

    if (isSorting) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          buildToolbar(),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(child: M3EContainedLoadingIndicator()),
          ),
        ],
      );
    }

    if (videos.isEmpty) {
      final noMatchText = _accountTr(
        context,
        '没有匹配的内容',
        '沒有符合的內容',
        'No matching items',
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          buildToolbar(),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Column(
              children: [
                Text(
                  needle.isNotEmpty ? noMatchText : emptyText,
                  style: TextStyle(
                    fontSize: 13,
                    color: AppDesignTokens.inkSubtleOf(context),
                  ),
                ),
                if (needle.isEmpty) ...[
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
              ],
            ),
          ),
        ],
      );
    }

    final loadedPages = _loadedTabPages[sectionKey] ?? 1;
    final visibleLimit = _visibleVideoCount[sectionKey] ?? _initialGridWindow;
    final renderedVideos = videos.length > visibleLimit
        ? videos.sublist(0, visibleLimit)
        : videos;
    _lastActiveGridSection = sectionKey;
    _lastActiveGridTotal = videos.length;

    final hasLocalMore = videos.length > renderedVideos.length;
    final hasRemoteMore =
        needle.isEmpty &&
        userId != null &&
        userId.isNotEmpty &&
        (activeSort != 'latest'
            ? loadedPages < (_sortedTabTotalPages[sectionKey] ?? 1)
            : (remote != null && remote.hasMoreFor(sectionKey, loadedPages)));
    final hasMore = hasLocalMore || hasRemoteMore;
    final loadingMore = _loadingMoreTabs.contains(sectionKey);
    final loadMoreLabel = _accountTr(context, '加载更多', '載入更多', 'Load more');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        buildToolbar(),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = AppResponsive.columnsFor(
              availableWidth: constraints.maxWidth,
              minCardWidth: 240,
              maxColumns: 8,
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                VideoCardGrid(
                  videos: renderedVideos,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  usePageGutter: false,
                  cardsPerRow: columns,
                  itemBuilder: (context, index, video, horizontal) {
                    final tile = VideoCardTile(
                      video: video,
                      horizontal: horizontal,
                    );
                    if (!_editingGrid) return tile;
                    return Stack(
                      children: [
                        tile,
                        Positioned(
                          top: 8,
                          right: 8,
                          child: _EditableCardDeleteBadge(
                            badgeKey: Key('account_remove_${video.id}'),
                            tooltip: l10n.delete,
                            onTap: () => unawaited(
                              _removeVideoFromSection(sectionKey, video.id),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
                if (hasMore || loadingMore) ...[
                  const SizedBox(height: 16),
                  Center(
                    child: loadingMore
                        ? const SizedBox.square(
                            dimension: 24,
                            child: M3EContainedLoadingIndicator(),
                          )
                        : PressScale(
                            child: OutlinedButton(
                              onPressed: () {
                                if (hasLocalMore) {
                                  setState(() {
                                    _visibleVideoCount[sectionKey] =
                                        visibleLimit + _gridWindowStep;
                                  });
                                } else if (userId != null && userId.isNotEmpty) {
                                  unawaited(
                                    _loadMoreSection(sectionKey, userId),
                                  );
                                }
                              },
                              child: Text(loadMoreLabel),
                            ),
                          ),
                  ),
                ],
              ],
            );
          },
        ),
      ],
    );
  }
}

/// 大区块之间的间距：Hero 资料段与下方页签网格之间的统一留白。
const double _sectionGap = 24.0;

/// 内容区底部留白：滚到底时最后一张卡不贴着窗口边。
const double _pageInsetBottom = 40.0;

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
  if (mode == ProfileBannerMode.customImage && urls.isNotEmpty) {
    return _ResolvedBannerMedia(remoteCandidates: urls);
  }
  return const _ResolvedBannerMedia();
}

/// 叠压在全宽 Hero 底部渐隐区上的前景资料段（透明无边框，仅负责与下方网格对齐宽轨道）。
///
/// 最外层保留一个无背景透明 [Container]，既保持视觉上 0 边框 / 0 盒子，
/// 又让回归测试仍能通过用户名向上的首个 `Container` 量出内容轨道宽度。
class _ProfileHeroSection extends ConsumerWidget {
  const _ProfileHeroSection({
    this.account,
    this.baseUrl,
    this.siteHost,
    this.narrow = false,
    required this.minHeight,
    required this.topInset,
    required this.palette,
    required this.activeSection,
    required this.collectionCount,
    required this.followCount,
    required this.watchedCount,
    required this.recentWatchBanner,
    required this.onSelectSection,
    required this.onOpenEditProfile,
    required this.onTapFavoritesStat,
    required this.onTapFollowsStat,
    required this.onTapHistoryStat,
  });

  final Account? account;
  final String? baseUrl;
  final String? siteHost;
  final bool narrow;
  final double minHeight;
  final double topInset;
  final ProfileHeroPalette palette;
  final _AccountSection activeSection;
  final int collectionCount;
  final int followCount;
  final int watchedCount;
  final RecentWatchBanner? recentWatchBanner;
  final ValueChanged<_AccountSection> onSelectSection;
  final VoidCallback onOpenEditProfile;
  final VoidCallback onTapFavoritesStat;
  final VoidCallback onTapFollowsStat;
  final VoidCallback onTapHistoryStat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = this.account;
    final bannerL10n = _BannerL10n.of(context);
    return Container(
      key: const Key('profile_banner_card'),
      constraints: BoxConstraints(minHeight: minHeight),
      padding: EdgeInsets.fromLTRB(0, topInset + 12, 0, 8),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 右上角低调保留自定义背景入口，让主胶囊按钮排 100% 保持官网 5 钮的整洁节奏。
          Align(
            alignment: Alignment.topRight,
            child: ProfileHeroPillButton(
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
          ),
          SizedBox(height: narrow ? 20 : 40),
          account == null
              ? _SignedOutHeroContent(narrow: narrow, palette: palette)
              : _SignedInHeroContent(
                  account: account,
                  baseUrl: baseUrl,
                  siteHost: siteHost,
                  narrow: narrow,
                  palette: palette,
                  activeSection: activeSection,
                  collectionCount: collectionCount,
                  followCount: followCount,
                  watchedCount: watchedCount,
                  onSelectSection: onSelectSection,
                  onOpenEditProfile: onOpenEditProfile,
                  onTapFavoritesStat: onTapFavoritesStat,
                  onTapFollowsStat: onTapFollowsStat,
                  onTapHistoryStat: onTapHistoryStat,
                ),
        ],
      ),
    );
  }
}

/// 官网同款左侧频道式个人资料区：
/// 1) 大粗体用户名
/// 2) 主元信息行：`@ID · N 位订阅者 · N 个视频`
/// 3) 柔和副信息行：站点域名 · 加入时间 · 收藏/关注/已看 轻量统计
/// 4) 官网同款 5 胶囊按钮排：个人中心 / 账户设置 / 订阅内容 / 上传视频 / 分享（账户设置时变为退出登录）。
class _SignedInHeroContent extends ConsumerWidget {
  const _SignedInHeroContent({
    required this.account,
    this.baseUrl,
    this.siteHost,
    this.narrow = false,
    required this.palette,
    required this.activeSection,
    required this.collectionCount,
    required this.followCount,
    required this.watchedCount,
    required this.onSelectSection,
    required this.onOpenEditProfile,
    required this.onTapFavoritesStat,
    required this.onTapFollowsStat,
    required this.onTapHistoryStat,
  });

  final Account account;
  final String? baseUrl;
  final String? siteHost;
  final bool narrow;
  final ProfileHeroPalette palette;
  final _AccountSection activeSection;
  final int collectionCount;
  final int followCount;
  final int watchedCount;
  final ValueChanged<_AccountSection> onSelectSection;
  final VoidCallback onOpenEditProfile;
  final VoidCallback onTapFavoritesStat;
  final VoidCallback onTapFollowsStat;
  final VoidCallback onTapHistoryStat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final hasAvatar = account.avatarUrl?.isNotEmpty == true;
    final avatarRadius = narrow
        ? profileHeroCompactAvatarRadius
        : profileHeroAvatarRadius;
    final name = accountDisplayName(account, l10n);
    final ready = hasAccountProfile(account);
    final inSettings = activeSection == _AccountSection.settings;

    final primaryMetaParts = <String>[
      if (account.id?.isNotEmpty == true) '@${account.id}',
      if (account.subscriberCount != null)
        _accountTr(
          context,
          '${account.subscriberCount} 位订阅者',
          '${account.subscriberCount} 位訂閱者',
          '${account.subscriberCount} subscribers',
        ),
      if (account.videoCount != null)
        _accountTr(
          context,
          '${account.videoCount} 个视频',
          '${account.videoCount} 個影片',
          '${account.videoCount} videos',
        ),
    ];

    final secondaryTextParts = <String>[
      if (siteHost != null && siteHost!.isNotEmpty) siteHost!,
      if (account.joinedLabel?.isNotEmpty == true) account.joinedLabel!,
    ];

    final profileCenterLabel = _accountTr(
      context,
      '个人中心',
      '個人中心',
      'Profile',
    );
    final accountSettingsLabel = _accountTr(
      context,
      '账户设置',
      '帳戶設定',
      'Account Settings',
    );
    final subscriptionsLabel = _accountTr(
      context,
      '订阅内容',
      '訂閱內容',
      'Subscriptions',
    );
    final uploadLabel = _accountTr(context, '上传视频', '上傳影片', 'Upload');
    final shareLabel = _accountTr(context, '分享', '分享', 'Share');
    final copiedShareToast = _accountTr(
      context,
      '已复制个人主页链接',
      '已複製個人主頁連結',
      'Profile link copied',
    );

    final stats = [
      (
        l10n.favorite,
        '$collectionCount',
        onTapFavoritesStat,
      ),
      (
        l10n.followed,
        '$followCount',
        onTapFollowsStat,
      ),
      (
        l10n.watched,
        '$watchedCount',
        onTapHistoryStat,
      ),
    ];

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // 左侧大圆形头像 + 右下角快捷入口（账户设置态为相机图标换头像，常规态为编辑档案）。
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
                            size: narrow ? 32 : 48,
                            color: palette.inkSubtle,
                          ),
                  ),
                ),
              ),
            ),
            Positioned(
              right: 4,
              bottom: 4,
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
                  icon: Icon(
                    inSettings
                        ? Symbols.photo_camera_rounded
                        : Symbols.edit_rounded,
                    size: 16,
                  ),
                  onPressed: inSettings
                      ? () => unawaited(_openProfile(context, ref, account))
                      : onOpenEditProfile,
                ),
              ),
            ),
          ],
        ),
        SizedBox(width: narrow ? 16 : 24),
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
                    fontSize: narrow ? 24 : 32,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                    color: palette.ink,
                    shadows: palette.textShadows,
                  ),
                )
              else
                const AccountSkeleton(
                  width: 160,
                  height: 32,
                  radius: AppRadius.sm,
                ),
              // 第 2 行：官网主信息行（@ID • N 位订阅者 • N 个视频）。
              if (primaryMetaParts.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  primaryMetaParts.join('  •  '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: palette.ink,
                    shadows: palette.textShadows,
                  ),
                ),
              ],
              // 第 3 行：柔和副信息行（站点域名 · 加入时间 · 轻量可点击统计）。
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (secondaryTextParts.isNotEmpty)
                    Text(
                      secondaryTextParts.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.inkSubtle,
                        shadows: palette.textShadows,
                      ),
                    ),
                  if (secondaryTextParts.isNotEmpty)
                    Text(
                      '·',
                      style: TextStyle(fontSize: 12, color: palette.inkSubtle),
                    ),
                  _CompactStatRow(stats: stats, palette: palette),
                ],
              ),
              const SizedBox(height: 16),
              // 第 4 行：严格对齐官网的 5 胶囊按钮排。
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ProfileHeroPillButton(
                    buttonKey: const Key('account_nav_profile'),
                    palette: palette,
                    primary: activeSection == _AccountSection.profile,
                    label: profileCenterLabel,
                    tooltip: profileCenterLabel,
                    onPressed: () => onSelectSection(_AccountSection.profile),
                  ),
                  ProfileHeroPillButton(
                    buttonKey: const Key('account_nav_settings'),
                    palette: palette,
                    primary: activeSection == _AccountSection.settings,
                    label: accountSettingsLabel,
                    tooltip: accountSettingsLabel,
                    onPressed: () => onSelectSection(_AccountSection.settings),
                  ),
                  ProfileHeroPillButton(
                    buttonKey: const Key('account_nav_subscriptions'),
                    palette: palette,
                    primary: activeSection == _AccountSection.subscriptions,
                    label: subscriptionsLabel,
                    tooltip: subscriptionsLabel,
                    onPressed: () =>
                        onSelectSection(_AccountSection.subscriptions),
                  ),
                  if (account.id?.isNotEmpty == true)
                    ProfileHeroPillButton(
                      buttonKey: const Key('account_upload_button'),
                      palette: palette,
                      label: uploadLabel,
                      tooltip: uploadLabel,
                      onPressed: () => context.push('/account/upload'),
                    ),
                  if (inSettings)
                    ProfileHeroPillButton(
                      buttonKey: const Key('account_logout_button'),
                      palette: palette,
                      label: l10n.logout,
                      tooltip: l10n.logout,
                      onPressed: () =>
                          unawaited(confirmAndLogout(context, ref)),
                    )
                  else if (account.id?.isNotEmpty == true)
                    ProfileHeroPillButton(
                      buttonKey: const Key('account_share_button'),
                      palette: palette,
                      label: shareLabel,
                      tooltip: shareLabel,
                      onPressed: () {
                        final origin =
                            (baseUrl?.isNotEmpty == true
                                    ? baseUrl!
                                    : 'https://hanime1.me')
                                .replaceFirst(RegExp(r'/+$'), '');
                        final link = '$origin/user/${account.id}';
                        unawaited(Clipboard.setData(ClipboardData(text: link)));
                        showAppToast(
                          context,
                          copiedShareToast,
                          icon: Symbols.link_rounded,
                        );
                      },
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

/// 轻量数据摘要行：数字 + 标签同排，柔和克制，点击快速切到对应内容。
class _CompactStatRow extends StatelessWidget {
  const _CompactStatRow({required this.stats, required this.palette});

  /// 每项是（标签，数值，点击回调）。
  final List<(String, String, VoidCallback)> stats;
  final ProfileHeroPalette palette;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < stats.length; i++) ...[
          if (i > 0)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                '·',
                style: TextStyle(fontSize: 12, color: palette.inkSubtle),
              ),
            ),
          PressScale(
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              overlayColor: const WidgetStatePropertyAll(Colors.transparent),
              onTap: stats[i].$3,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    RollingNumber(
                      text: stats[i].$2,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: palette.ink,
                        shadows: palette.textShadows,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      stats[i].$1,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 12,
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

/// 未登录时的参考图同款左侧频道式资料区：大占位头像、说明文字与登录主胶囊按钮。
class _SignedOutHeroContent extends StatelessWidget {
  const _SignedOutHeroContent({required this.narrow, required this.palette});

  final bool narrow;
  final ProfileHeroPalette palette;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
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
              size: narrow ? 32 : 48,
              color: palette.inkSubtle,
            ),
          ),
        ),
        SizedBox(width: narrow ? 16 : 24),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l10n.signedOut,
                style: TextStyle(
                  fontSize: narrow ? 24 : 32,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                  color: palette.ink,
                  shadows: palette.textShadows,
                ),
              ),
              const SizedBox(height: 8),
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
              const SizedBox(height: 16),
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
              const SizedBox(height: 12),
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
              const SizedBox(height: 12),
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
                        const SizedBox(height: 4),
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

/// 页签栏最右侧的频道内搜索按钮与展开输入框（复刻官网个人主页右侧放大镜入口）。
class _AccountTabSearchControl extends StatelessWidget {
  const _AccountTabSearchControl({
    required this.open,
    required this.narrow,
    required this.controller,
    required this.focusNode,
    required this.onOpen,
    required this.onClose,
    required this.onChanged,
  });

  final bool open;
  final bool narrow;
  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onOpen;
  final VoidCallback onClose;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final hint = _accountTr(
      context,
      '筛选当前页签…',
      '篩選目前頁籤…',
      'Filter current tab...',
    );
    final searchTooltip = _accountTr(context, '搜索', '搜尋', 'Search');
    final closeTooltip = _accountTr(context, '关闭搜索', '關閉搜尋', 'Close search');

    return AnimatedSwitcher(
      duration: motionDuration(context, AppMotion.brief),
      switchInCurve: AppMotion.settle,
      switchOutCurve: AppMotion.crispExit,
      child: open
          ? Focus(
              key: const ValueKey<String>('account_tab_search_input'),
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.escape) {
                  onClose();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: narrow ? 152 : 200),
                child: SizedBox(
                  height: 32,
                  child: TextField(
                    key: const Key('account_tab_search_field'),
                    controller: controller,
                    focusNode: focusNode,
                    onChanged: onChanged,
                    style: TextStyle(
                      fontSize: 13,
                      color: AppDesignTokens.inkOf(context),
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: hint,
                      hintStyle: TextStyle(
                        fontSize: 12,
                        color: AppDesignTokens.inkMutedOf(context),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      filled: true,
                      fillColor: AppDesignTokens.fieldFillOf(context),
                      prefixIcon: Icon(
                        Symbols.search_rounded,
                        size: 16,
                        color: AppDesignTokens.inkSubtleOf(context),
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 28,
                      ),
                      suffixIcon: PressScale(
                        child: IconButton(
                          tooltip: closeTooltip,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 28,
                            minHeight: 28,
                          ),
                          icon: Icon(
                            Symbols.close_rounded,
                            size: 16,
                            color: AppDesignTokens.inkSubtleOf(context),
                          ),
                          onPressed: onClose,
                        ),
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                        borderSide: BorderSide(
                          color: AppDesignTokens.strokeOf(context),
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                        borderSide: BorderSide(
                          color: AppDesignTokens.strokeOf(context),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                        borderSide: BorderSide(
                          color: AppDesignTokens.accentOf(context),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            )
          : PressScale(
              key: const ValueKey<String>('account_tab_search_btn'),
              child: IconButton(
                key: const Key('account_tab_search_button'),
                tooltip: searchTooltip,
                style: IconButton.styleFrom(
                  overlayColor: Colors.transparent,
                  minimumSize: const Size(32, 32),
                  fixedSize: const Size(32, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: EdgeInsets.zero,
                ),
                icon: Icon(
                  Symbols.search_rounded,
                  size: 18,
                  color: AppDesignTokens.inkSubtleOf(context),
                ),
                onPressed: onOpen,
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

/// 官网同款分区排序 / 子分类切换块状按钮（最新/热门/最早、视频/评论/回复）。
class _AccountFilterPill extends StatelessWidget {
  const _AccountFilterPill({
    this.buttonKey,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final Key? buttonKey;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = AppDesignTokens.accentOf(context);
    final fill = selected
        ? (isDark ? Colors.white : accent)
        : AppDesignTokens.fieldFillOf(context);
    final ink = selected
        ? (isDark ? Colors.black : AppDesignTokens.onAccentOf(context))
        : AppDesignTokens.inkSubtleOf(context);
    return PressScale(
      scale: 0.96,
      child: Material(
        color: fill,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: InkWell(
          key: buttonKey,
          borderRadius: BorderRadius.circular(AppRadius.sm),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: ink,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 官网同款右上角「编辑 / 完成编辑」描边切换钮。
class _AccountEditModeButton extends StatelessWidget {
  const _AccountEditModeButton({
    this.buttonKey,
    required this.label,
    required this.editing,
    required this.onTap,
  });

  final Key? buttonKey;
  final String label;
  final bool editing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = AppDesignTokens.accentOf(context);
    final fill = editing
        ? (isDark ? Colors.white : accent)
        : Colors.transparent;
    final ink = editing
        ? (isDark ? Colors.black : AppDesignTokens.onAccentOf(context))
        : AppDesignTokens.inkSubtleOf(context);
    return PressScale(
      scale: 0.96,
      child: Material(
        color: fill,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: InkWell(
          key: buttonKey,
          borderRadius: BorderRadius.circular(AppRadius.sm),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              border: Border.all(
                color: editing ? fill : AppDesignTokens.strokeOf(context),
              ),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: editing ? FontWeight.w700 : FontWeight.w500,
                color: ink,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 编辑模式下叠加于视频封面右上角的圆形 `×` 快捷移除按钮（与官网编辑态像素级一致）。
class _EditableCardDeleteBadge extends StatelessWidget {
  const _EditableCardDeleteBadge({
    this.badgeKey,
    required this.tooltip,
    required this.onTap,
  });

  final Key? badgeKey;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      waitDuration: AppMotion.tooltipDelay,
      child: PressScale(
        scale: 0.92,
        child: Material(
          color: Colors.black.withValues(alpha: 0.72),
          shape: const CircleBorder(),
          child: InkWell(
            key: badgeKey,
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.24),
                ),
              ),
              child: const Icon(
                Symbols.close_rounded,
                size: 16,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 个人主页分区切换过渡容器：用于首页点「查看更多」及各页签 / 模式之间的平滑切换。
///
/// 纯合成层水平轻滑 + 交叉淡入（不嵌套每帧触发 ListView 重测的 AnimatedSize），
/// 前 35% 利落退清旧画面消除叠字重影，保持 60/120fps 丝滑过渡。
class _AccountSectionSwitcher extends StatelessWidget {
  const _AccountSectionSwitcher({
    required this.direction,
    required this.child,
  });

  final int direction;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final duration = motionDuration(context, AppMotion.dialog);
    final sign = direction == 0 ? 1.0 : direction.sign.toDouble();
    final enterBegin = direction == 0
        ? const Offset(0, 0.03)
        : Offset(sign * 0.055, 0);
    final exitEnd = direction == 0
        ? const Offset(0, -0.02)
        : Offset(-sign * 0.035, 0);
    final targetKey = child.key;

    return ClipRect(
      key: const Key('account_section_switcher'),
      child: AnimatedSwitcher(
        duration: duration,
        reverseDuration: duration,
        switchInCurve: AppMotion.linear,
        switchOutCurve: AppMotion.linear,
        layoutBuilder: (currentChild, previousChildren) => Stack(
          alignment: Alignment.topCenter,
          children: [
            ...previousChildren,
            if (currentChild != null) currentChild,
          ],
        ),
        transitionBuilder: (current, animation) {
          final isEntering = current.key == targetKey;
          final opacity = isEntering
              ? CurveTween(
                  curve: const Interval(
                    0.18,
                    1.0,
                    curve: AppMotion.glide,
                  ),
                ).animate(animation)
              : CurveTween(
                  curve: const Interval(
                    0.65,
                    1.0,
                    curve: AppMotion.crispExit,
                  ),
                ).animate(animation);
          final slide = Tween<Offset>(
            begin: isEntering ? enterBegin : exitEnd,
            end: Offset.zero,
          ).animate(
            CurveTween(
              curve: isEntering ? AppMotion.glide : AppMotion.crispExit,
            ).animate(animation),
          );
          return IgnorePointer(
            ignoring: !isEntering,
            child: FadeTransition(
              opacity: opacity,
              child: SlideTransition(
                position: slide,
                child: current,
              ),
            ),
          );
        },
        child: child,
      ),
    );
  }
}
