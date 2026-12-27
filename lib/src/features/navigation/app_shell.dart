import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:g1455/g1455.dart';

import '../../core/app_responsive.dart';
import '../shared/app_logo_lockup.dart';
import '../shared/hero_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../data/local/download_repository.dart';
import '../cache/cache_format.dart';
import '../../core/app_shell.dart';
import '../../core/platform_service.dart';
import '../../domain/models/account.dart';
import '../../domain/models/search_query.dart';
import '../account/account_controller.dart';
import '../comics/comic_pages.dart';
import '../notifications/site_notifications_controller.dart';
import '../reading/reading_page.dart' show warmReadingPage;
import '../settings/settings_controller.dart';
import '../shared/app_image_cache.dart';
import '../shared/app_page_transition.dart';
import '../shared/ink_action.dart';
import '../shared/press_scale.dart';
import 'account_avatar_button.dart';
import 'exit_coordinator.dart';
import 'shell_destination.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../core/window_chrome.dart';

class AppShell extends ConsumerStatefulWidget {
  const AppShell({
    super.key,
    required this.navigationShell,
    required this.exitCoordinator,
    this.managedBranchTransition = false,
  });

  final StatefulNavigationShell navigationShell;
  final AppExitCoordinator exitCoordinator;

  /// 是否已由 [AnimatedBranchContainer] 接管分栏交叉过渡与逐分支顶部让位。
  ///
  /// 真实应用路由开启此项，避免外层再叠一层淡入或统一 Padding 跳位；
  /// 测试用的精简 `StatefulShellRoute.indexedStack` 保持默认 false 兼容原有结构。
  final bool managedBranchTransition;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell>
    with SingleTickerProviderStateMixin {
  late int _currentIndex;
  late final List<int> _branchHistory;

  /// 切换分栏（主页/清单/缓存/设置/阅读）时让内容区平滑滑入淡入；顶部导航栏稳住不动。
  late final AnimationController _branchSwitch;
  late final Animation<double> _branchOpacity;
  var _slideDirection = 0;
  var _isBackNavigation = false;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.navigationShell.currentIndex;
    _branchHistory = <int>[widget.navigationShell.currentIndex];
    _branchSwitch = AnimationController(
      vsync: this,
      duration: AppPageTransition.duration,
      value: 1,
    );
    _branchOpacity = CurveTween(
      curve: AppPageTransition.enterCurve,
    ).animate(_branchSwitch);
  }

  @override
  void didUpdateWidget(covariant AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextIndex = widget.navigationShell.currentIndex;
    if (nextIndex == _currentIndex) return;
    final previousIndex = _currentIndex;
    if (_isBackNavigation) {
      if (_branchHistory.isNotEmpty) _branchHistory.removeLast();
      _isBackNavigation = false;
      widget.exitCoordinator.clearBranchBackHandled();
    } else {
      _branchHistory.remove(nextIndex);
      _branchHistory.add(nextIndex);
      if (_branchHistory.length > 4) _branchHistory.removeAt(0);
    }
    _currentIndex = nextIndex;
    // 优先采用顶栏记录的左右视觉方向；非顶栏触发时按分支视觉槽位推导。
    _slideDirection = TopNavTransition.direction != 0
        ? TopNavTransition.direction
        : TopNavTransition.directionBetweenBranches(previousIndex, nextIndex);
    // 已由 AnimatedBranchContainer 接管过渡时，外壳不再叠播外层淡入（避免闪空底与双动画）。
    if (widget.managedBranchTransition) {
      _branchSwitch.value = 1;
      return;
    }
    final duration = motionDuration(context, AppPageTransition.duration);
    if (duration == Duration.zero) {
      _branchSwitch.value = 1;
    } else {
      _branchSwitch.duration = duration;
      _branchSwitch.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _branchSwitch.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final comicMode = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.comicMode ?? false),
    );
    // 导航形态固定：大屏（最短边 ≥600）常驻窄侧栏，窄屏用抽屉 —— 这是唯一的
    // 两种形态，原来那个「使用导航抽屉 / NavigationRail / 底部导航栏」三态开关已删除。
    final largeScreen = MediaQuery.sizeOf(context).shortestSide >= 600;
    final mediaQuery = MediaQuery.of(context);
    // 用路由 path 判断而不是分支号：--preview 或根路由打开阅读页时
    // currentIndex 未必落在阅读分支，只按分支号会让顶部露出黑色底色。
    final path = GoRouter.maybeOf(context)?.routerDelegate.currentConfiguration.uri.path;
    final fullBleed = shellContentFullBleed(
      path: path,
      branchIndex: widget.navigationShell.currentIndex,
      comicMode: comicMode,
    );
    final useBranchContainer = widget.managedBranchTransition && !comicMode;
    final Widget bodyContent;
    if (comicMode) {
      final comicPage = switch (widget.navigationShell.currentIndex) {
        0 => const ComicExplorePage(),
        1 => ComicLibraryPage(
          initialTab: _libraryTab(
            GoRouterState.of(context).pathParameters['tab'],
          ),
        ),
        2 => const ComicCachePage(),
        _ => widget.navigationShell,
      };
      bodyContent = AppContentSwitcher(
        direction: _slideDirection,
        child: KeyedSubtree(
          key: ValueKey<int>(widget.navigationShell.currentIndex),
          child: comicPage,
        ),
      );
    } else if (useBranchContainer) {
      // 由 AnimatedBranchContainer 统一管理懒激活保活、真交叉滑入与逐分支独立让位。
      bodyContent = ShellLayoutScope(
        applyTopInset: largeScreen,
        navBarHeight: _navBarHeight,
        comicMode: comicMode,
        currentPath: path,
        child: widget.navigationShell,
      );
    } else {
      // 精简测试用 indexedStack 路由：保留柔和方向滑入淡入，不破坏测试断言。
      final slideBegin = _slideDirection == 0
          ? const Offset(0, AppPageTransition.verticalEnterSlide)
          : AppPageTransition.enterOffset(direction: _slideDirection);
      bodyContent = FadeTransition(
        opacity: _branchOpacity,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: slideBegin,
            end: Offset.zero,
          ).animate(_branchOpacity),
          child: widget.navigationShell,
        ),
      );
    }
    return CallbackShortcuts(
      bindings: {
        // 全局 Ctrl+K：任意页直达顶部搜索（已在搜索页时不重复堆栈）。
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): () {
          final currentPath = GoRouter.maybeOf(
            context,
          )?.routerDelegate.currentConfiguration.uri.path;
          if (currentPath == '/search') return;
          context.push('/search', extra: AppTopNavBar.searchRequest);
        },
      },
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          _handleRootBack(context);
        },
        child: Scaffold(
        key: appShellScaffoldKey,
        // 页面底统一是设计稿的 #F4F4F7：侧栏是纯白，内容区是浅灰，
        // 白卡压在浅灰上才有层次。原来透的是主题 surface，
        // 换成粉色/蓝色主题时整块底会泛色，白卡和底色就分不开了。
        // AMOLED 深色下主题扩展已把 pageBackgroundOf 设成纯黑：导航浮层透明、
        // 内容顶部让出的 48px 露出的正是这块底色，跟纯黑对齐才不留分界。
        backgroundColor: AppDesignTokens.pageBackgroundOf(context),
        drawer: largeScreen
            ? null
            : _AppDrawer(navigationShell: widget.navigationShell),
        // 全局沉浸式框架（与首页一致）：所有大屏分栏都是「全宽内容 + 半透明
        // 导航浮层」，不再有实心导航条和分隔线。首页、阅读与分类页自带 hero 背景，
        // 内容顶到窗口最上；其余页面顶部让出导航高度避免内容被盖。
        body: largeScreen
            ? Stack(
                children: [
                  Positioned.fill(
                    child: useBranchContainer
                        ? bodyContent
                        : Padding(
                            padding: EdgeInsets.only(
                              top: fullBleed ? 0 : _navBarHeight,
                            ),
                            child: bodyContent,
                          ),
                  ),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: AppTopNavBar(
                      navigationShell: widget.navigationShell,
                      // 只有自带 hero 背景的页面才压暗顶栏。设置、库、搜索这类页面
                      // 没有背景图，顶栏浮在页面底色上 —— 压暗在那儿就是一条灰带。
                      overlay: fullBleed,
                    ),
                  ),
                ],
              )
            : MediaQuery(data: mediaQuery, child: bodyContent),
      ),
    ),
    );
  }

  Future<void> _handleRootBack(BuildContext context) async {
    if (_branchHistory.length > 1) {
      _isBackNavigation = true;
      TopNavTransition.reset();
      widget.exitCoordinator.markBranchBackHandled();
      widget.navigationShell.goBranch(
        _branchHistory[_branchHistory.length - 2],
      );
      return;
    }
    if (!await widget.exitCoordinator.confirmExit(context)) return;
    if (PlatformService.isDesktop) {
      try {
        await SystemNavigator.pop();
      } catch (_) {}
      return;
    }
    await PlatformService.minimizeApp();
  }
}

/// 内容是否铺满到窗口顶端（不让出浮动导航条的高度）。
///
/// 自带整块 hero 背景的主页、阅读页、我的页以及壳内三分类（新番／里番／泡面番）铺满到顶；
/// 漫画模式的四个根页各有自己的顶栏，一直让位；其余页面——包括「签到」
/// 「清单」「缓存」「设置」——都让出导航高度，否则内容会钻到导航条底下被盖住。
bool shellContentFullBleed({required String? path, required int branchIndex, required bool comicMode}) {
  // 漫画模式的四个根页各有自己的顶栏，一直让位；这里不动它的行为。
  if (comicMode) return false;
  if (path == '/' ||
      path == '/reading' ||
      path == '/mine' ||
      path == ShellCategoryPath.previews ||
      path == ShellCategoryPath.hentai ||
      path == ShellCategoryPath.short) {
    return true;
  }
  return false;
}

int _libraryTab(String? tab) => switch (tab) {
  'watch-later' => 0,
  'favorites' => 1,
  'playlists' => 2,
  'subscriptions' => 3,
  'history' => 4,
  _ => 0,
};

/// 抽屉里的一个分组：标题为空表示顶部的「主项」区（不显示标题）。

/// 导航项是否命中当前页：path 相同且 query 参数匹配，或同属同一壳内分类。
///
/// 「新番 / 里番 / 泡面番」在壳内映射为 `/category/*`，外部或测试路由仍可能使用
/// `/search?genre=…`，两边通过 [shellCategoryPathFor] 归一化后互认；
/// query 中文会被 URL 编码，必须走 [Uri.queryParameters] 解码后的值比较。
/// 顶部导航与抽屉共用这一份，避免两边各写一套判定。
bool navDestinationSelected(Uri? current, String location) {
  if (current == null) return false;
  final target = Uri.parse(location);
  final currentCategory = shellCategoryPathFor(current);
  final targetCategory = shellCategoryPathFor(target);
  if (currentCategory != null || targetCategory != null) {
    return currentCategory == targetCategory;
  }
  if (target.path != current.path) return false;
  for (final entry in target.queryParameters.entries) {
    if (current.queryParameters[entry.key] != entry.value) return false;
  }
  // 目标没声明 query 时，当前页也不该带别的筛选（例如从 /search?genre=里番
  // 回首页后，`/` 才是选中项，/search 不是）。
  if (target.queryParameters.isEmpty && current.queryParameters.isNotEmpty) {
    return false;
  }
  return true;
}

/// 顶部导航栏的高度：内容区顶部为它让出的就是这个数。
///
/// 取 64：与参考实现一致（它的 `--bar-h: 64px`），窗口按钮与这条栏等高（46×64），
/// 图标和导航内容同一条水平线。
///
/// 早先定过 48（上下各留 4px）。当时不取 64 的理由是「按钮与栏等高时会被拉成竖长方形」。
/// 那是矩形悬停高亮铺满整块按钮时的观感；现在悬停底改成 32px 的圆，
/// 按钮本身只是点击区域，64 高不再有竖长方形的问题。
const _navBarHeight = 64.0;

/// 搜索框、下载、头像之间的盒子间距，两处用同一个数，三者才等距。
const _trailingGap = 6.0;

/// 宽到这一档才给右侧那三个控件加间距；窄于它顶栏本来就放不下，见使用处。
bool _wideEnough(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= AppResponsive.compactBreakpoint;

/// 导航栏内容行的高度：行内最高的元素（图标按钮、导航项）就是 40。
/// 内容行在导航栏里垂直居中，与等高的窗口按钮的图标处在同一条水平线上。
const _navRowHeight = 40.0;

/// 参考实现式顶部主导航：logo + 横向分栏 + 设置。这是「顶部导航 + 全宽内容」框架的顶栏，
/// 取代原来的常驻左侧栏（[AppDesktopSidebar] 保留以便随时切回）。
class AppTopNavBar extends ConsumerStatefulWidget {
  const AppTopNavBar({
    super.key,
    this.navigationShell,
    this.overlay = false,
    this.searchField,
    this.navigationOpacity,
  });

  // 顶栏沿用同一个搜索会话，返回后再点开时保留关键词和筛选。
  static const searchRequest = SearchRouteRequest.fromRoute('top-nav-search');
  static const searchWidth = 120.0;
  static const searchHeight = 34.0;

  /// 可选：在 shell 内时有 navigationShell（走 goBranch）；push 全屏页里为 null（走 context.go）。
  final StatefulNavigationShell? navigationShell;

  /// 首页把导航浮在背景图上时置 true：背景透明 + 顶部压暗渐变，不要实心条。
  final bool overlay;

  /// 搜索页在原入口就地编辑，其他页面保留跳转入口。
  final Widget? searchField;

  /// 搜索过渡只淡入导航文字和操作区，输入框从第一帧起就可编辑。
  final Animation<double>? navigationOpacity;

  @override
  ConsumerState<AppTopNavBar> createState() => _AppTopNavBarState();
}

class _AppTopNavBarState extends ConsumerState<AppTopNavBar> {
  var _holdsDarkChrome = false;
  Listenable? _routerDelegate;

  void _onRouteChanged() {
    if (!mounted) return;
    _syncDarkChrome();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncDarkChrome();
    });
    setState(() {});
  }

  void _syncDarkChrome() {
    // 必须用依赖型 ModalRoute.isCurrentOf(context)：当首页（overlay: true）上方
    // push 出视频详情等浅色根路由时，只有订阅了路由当前态才能在被盖住的瞬间立刻
    // 触发 didChangeDependencies 归还 darkOverlayChrome，避免浅色详情页右上角
    // 窗口按钮仍被首页残留成纯白色而白底隐身。
    final active =
        widget.overlay &&
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
    if (active == _holdsDarkChrome) return;
    _holdsDarkChrome = active;
    if (active) {
      WindowChrome.enterDarkOverlayChrome();
    } else {
      WindowChrome.leaveDarkOverlayChrome();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextDelegate = GoRouter.maybeOf(context)?.routerDelegate;
    if (!identical(_routerDelegate, nextDelegate)) {
      _routerDelegate?.removeListener(_onRouteChanged);
      _routerDelegate = nextDelegate;
      _routerDelegate?.addListener(_onRouteChanged);
    }
    _syncDarkChrome();
  }

  @override
  void didUpdateWidget(covariant AppTopNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncDarkChrome();
  }

  @override
  void dispose() {
    _routerDelegate?.removeListener(_onRouteChanged);
    _routerDelegate = null;
    if (_holdsDarkChrome) {
      _holdsDarkChrome = false;
      WindowChrome.leaveDarkOverlayChrome();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final navigationShell = widget.navigationShell;
    final overlay = widget.overlay;
    final searchField = widget.searchField;
    final navigationOpacity = widget.navigationOpacity;
    final l10n = AppLocalizations.of(context)!;
    final uri = GoRouter.maybeOf(context)?.routerDelegate.currentConfiguration.uri;
    final comicMode = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.comicMode ?? false),
    );
    // 右上角下载按钮的角标：数「进行中」（排队 / 下载中 / 暂停 / 失败），
    // 与「下载」页「下载中」页签同一个口径、同一个 downloadProvider。
    // 收窄到进行中任务数，后台下载进度每秒更新时不再触发全站顶栏重建。
    final activeDownloads = ref.watch(
      downloadProvider.select(
        (async) => async.valueOrNull?.tasks.where(isActiveTask).length ?? 0,
      ),
    );
    final signedInUserId = ref.watch(
      accountProvider.select((async) => async.valueOrNull?.id),
    );
    final showSiteNotifications =
        !comicMode &&
        signedInUserId != null &&
        signedInUserId.isNotEmpty &&
        _wideEnough(context);
    final unreadNotifications = showSiteNotifications
        ? ref.watch(siteNotificationUnreadCountProvider)
        : 0;
    // 新番直接用搜索页的「新番预告」分类：默认站点的 /previews/<month> 长期
    // 取不到数据（整个页面空），而搜索页的分类浏览有完整列表、搜索和排序。
    // 官方分类名是**繁体**「新番預告」（hanime1.me/search?genre=新番預告），
    // 写成简体「新番预告」匹配不到任何结果。
    const previewsLocation = '/search?genre=新番預告';
    final items = <({String label, IconData icon, String location})>[
      // 漫画模式下四个分栏是漫画页，导航也要跟着换成漫画的那套，别再用动漫导航。
      if (comicMode) ...[
        (label: l10n.comicHome, icon: Symbols.home_rounded, location: '/'),
        (label: l10n.comicLibrary, icon: Symbols.favorite_rounded, location: '/library'),
      ] else ...[
        (label: l10n.home, icon: Symbols.home_rounded, location: '/'),
        (label: l10n.railPreviews, icon: Symbols.calendar_month_rounded, location: previewsLocation),
        (label: l10n.railHen, icon: Symbols.movie_rounded, location: '/search?genre=里番'),
        (label: l10n.railShort, icon: Symbols.ramen_dining_rounded, location: '/search?genre=泡面番'),
        // 「关注」「观看历史」不再占顶部一栏。观看历史仍可从库页与「我的」页进入。
        (label: l10n.read, icon: Symbols.book_rounded, location: '/reading'),
        (label: l10n.checkIn, icon: Symbols.thumb_up_rounded, location: '/check-in'),
      ],
    ];
    bool selected(String loc) => searchField == null && navDestinationSelected(uri, loc);
    Widget navigation(Widget child) => navigationOpacity == null
        ? child
        : FadeTransition(opacity: navigationOpacity, child: child);
    // 自带 hero 背景图的页面：顶栏压暗后浮在图上，文字/图标走白色系。
    // 其余页面没有背景图：顶栏**完全透明**，让页面底色一路铺到窗口顶端 ——
    // 实底导航条会在内容区上方多出一条白带加一条分隔线，把整页切成两截。
    final floating = overlay;
    return SizedBox(
      height: _navBarHeight,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 压暗渐变随页面类型柔和淡入淡出，切页时不再 0ms 硬闪。
          IgnorePointer(
            child: AnimatedOpacity(
              duration: motionDuration(context, AppPageTransition.duration),
              curve: AppPageTransition.enterCurve,
              opacity: floating ? 1 : 0,
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: heroNavScrimColorsOf(context),
                    stops: heroNavScrimStops,
                  ),
                ),
              ),
            ),
          ),
          // 内容行在导航栏里垂直居中：上下留白相等，与右上角等高的窗口按钮同一条水平线。
          Padding(
            padding: EdgeInsets.only(
              left: AppResponsive.pageGutterFor(MediaQuery.sizeOf(context).width),
              right: 150,
              top: (_navBarHeight - _navRowHeight) / 2,
              bottom: (_navBarHeight - _navRowHeight) / 2,
            ),
            child: Row(
              children: [
                navigation(SizedBox(
                  height: 26,
                  child: AppLogoLockup(
                    width: 132,
                    semanticsLabel: AppLocalizations.of(context)!.appTitle,
                  ),
                )),
                const SizedBox(width: 20),
                Expanded(
                  child: navigation(_TopNavRail(
                    onReadingIntent: () => warmReadingPage(context, ref),
                    items: items,
                    selected: selected,
                    floating: floating,
                    onTap: (location) {
                      TopNavTransition.noteNavigation(
                        from: uri,
                        to: Uri.tryParse(location),
                      );
                      final ns = navigationShell;
                      if (ns != null) {
                        openShellDestination(context, ns, location);
                      } else {
                        context.go(location);
                      }
                    },
                  )),
                ),
                const SizedBox(width: 12),
                searchField ?? InkAction(
                  onTap: () => context.push<void>(
                    '/search',
                    extra: AppTopNavBar.searchRequest,
                  ),
                  color: floating ? navInkSubtleOf(context) : heroInkSubtleOf(context),
                  hoverColor: floating ? navInkOf(context) : AppDesignTokens.accentOf(context),
                  radius: AppRadius.md,
                  child: Container(
                    width: AppTopNavBar.searchWidth,
                    height: AppTopNavBar.searchHeight,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: floating
                          ? navFieldFillOf(context)
                          : AppDesignTokens.fieldFillOf(context),
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    child: Row(
                      children: [
                        const Icon(Symbols.search_rounded, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            l10n.searchHint,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // 搜索框、下载、头像三者要等距。只按盒子间距量会把两边调成一大一小：
                // 下载图标在自己那个按钮里居中，两侧各有一段留白，头像圆则贴着它那块
                // 的左缘，所以「搜索框到图标」和「图标到头像」露出来的距离都是
                // 「图标按钮的半边留白 + 盒子间距」。两处盒子间距给同一个数，两边
                // 才相等；留白随主题的视觉密度变（实机按钮 32 宽时是 6，默认主题
                // 40 宽时是 10），所以这里只保证两处相等，不写死可见间距。
                // 极窄窗口不加：那一档顶栏本来就放不下，多出来的宽度会把右端的
                // 头像再往外推，推到窗口外就点不到了（compact 断点以下不显示顶栏
                // 的外壳分支除外，搜索页、视频页仍会自己叠一条）。
                if (_wideEnough(context)) const SizedBox(width: _trailingGap),
                navigation(PressScale(child: IconButton(
                  tooltip: activeDownloads == 0
                      ? l10n.download
                      : '${l10n.download} · ${l10n.downloadsCount(activeDownloads)}',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(width: 40, height: 40),
                  iconSize: 20,
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    TopNavTransition.reset();
                    final ns = navigationShell;
                    if (ns != null) {
                      openShellDestination(context, ns, '/cache');
                    } else {
                      context.go('/cache');
                    }
                  },
                  icon: GlassBadge(
                    // 没有进行中的任务时不显示角标，避免常态占位。
                    isVisible: activeDownloads > 0,
                    color: ThemeData.estimateBrightnessForColor(
                              AppDesignTokens.accentOf(context),
                            ) ==
                            Brightness.light
                        ? Theme.of(context).colorScheme.error
                        : AppDesignTokens.accentOf(context),
                    count: activeDownloads,
                    child: Icon(
                      Symbols.download_rounded,
                      color: floating ? navInkSubtleOf(context) : heroInkSubtleOf(context),
                    ),
                  ),
                ))),
                if (showSiteNotifications) ...[
                  const SizedBox(width: _trailingGap),
                  Builder(
                    builder: (context) {
                      final active = uri?.path == '/notifications';
                      return navigation(
                        PressScale(
                          child: IconButton(
                            tooltip: unreadNotifications > 0
                                ? '${Localizations.localeOf(context).languageCode == 'en' ? 'Notifications' : '站内通知'} · $unreadNotifications'
                                : (Localizations.localeOf(context).languageCode == 'en'
                                      ? 'Notifications'
                                      : '站内通知'),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(
                              width: 40,
                              height: 40,
                            ),
                            style: active
                                ? IconButton.styleFrom(
                                    backgroundColor:
                                        AppDesignTokens.fieldFillOf(context),
                                    side: BorderSide(
                                      color: AppDesignTokens.strokeOf(context),
                                    ),
                                    shape: const CircleBorder(),
                                  )
                                : null,
                            iconSize: 20,
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              if (active) return;
                              context.push('/notifications');
                            },
                            icon: GlassBadge(
                              isVisible: unreadNotifications > 0,
                              color: Theme.of(context).colorScheme.error,
                              count: unreadNotifications,
                              child: Icon(
                                Symbols.notifications_rounded,
                                fill: active ? 1 : 0,
                                color: active
                                    ? AppDesignTokens.inkOf(context)
                                    : (floating
                                          ? navInkSubtleOf(context)
                                          : heroInkSubtleOf(context)),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ],
                if (_wideEnough(context)) const SizedBox(width: _trailingGap),
                // 右上角头像：未登录时点一下直接打开登录，已登录时弹出账号菜单。
                // 设置入口收在那个菜单里，这里不再单独放一个设置按钮。
                navigation(AccountAvatarButton(navigationShell: navigationShell)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 顶部导航这一排，外加一条**在各项之间滑动**的选中指示器。
///
/// ## 为什么不是每项自带一条
///
/// 每项自带一个 `AnimatedContainer`（宽度 0↔22）时，
/// 切换选中项看到的是「旧的那条缩回去、新的那条长出来」—— 两条各自动，没有「移动」的感觉。
/// 这里改成**一个指示器**在各项之间滑动：位置由当前项的实际几何算出，
/// 切换时整体平移过去。
///
/// 位置在第一帧排完才量得到，所以用 `addPostFrameCallback` + `GlobalKey`：
/// 选中项变化、或窗口宽度变化（项的宽度跟着变）后都重新量一次。
class _TopNavRail extends StatefulWidget {
  const _TopNavRail({
    required this.onReadingIntent,
    required this.items,
    required this.selected,
    required this.floating,
    required this.onTap,
  });

  final List<({String label, IconData icon, String location})> items;
  final bool Function(String location) selected;
  final bool floating;
  final ValueChanged<String> onTap;
  final VoidCallback onReadingIntent;

  @override
  State<_TopNavRail> createState() => _TopNavRailState();
}

class _TopNavRailState extends State<_TopNavRail> {
  final _itemKeys = <String, GlobalKey>{};
  final _stackKey = GlobalKey();

  /// 当前指示器的中心 x 与宽度；null 表示还没有选中项（指示器隐藏）。
  double? _indicatorCenter;
  double _indicatorWidth = 0;

  @override
  void didUpdateWidget(_TopNavRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 选中项变了、或列表本身换了（漫画模式切换）：重新量一次位置。
    final changed = !listEquals(widget.items, oldWidget.items) ||
        widget.items.any((item) =>
            widget.selected(item.location) != oldWidget.selected(item.location));
    if (changed) WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 窗宽与字号会改变导航项的内边距，选中位置也要跟着重新测量。
    MediaQuery.sizeOf(context);
    MediaQuery.textScalerOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  /// 量出选中项在这一排里的位置，换算成指示器该待的中心点。
  void _measure() {
    if (!mounted) return;
    final stack = _stackKey.currentContext?.findRenderObject() as RenderBox?;
    final current = widget.items
        .where((item) => widget.selected(item.location))
        .firstOrNull;
    final key = current == null ? null : _itemKeys[current.location];
    final box = key?.currentContext?.findRenderObject() as RenderBox?;
    if (stack == null || box == null || !stack.hasSize || !box.hasSize) {
      // 离开所有顶栏导航项时不立刻卸载指示器：保留上一次横坐标，
      // 让 AnimatedOpacity 顺滑淡出，避免直接闪灭。
      return;
    }
    final origin = box.localToGlobal(Offset.zero, ancestor: stack);
    final center = origin.dx + box.size.width / 2;
    if (center == _indicatorCenter && box.size.width == _indicatorWidth) return;
    setState(() {
      _indicatorCenter = center;
      _indicatorWidth = box.size.width;
    });
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Stack(
        key: _stackKey,
        alignment: Alignment.bottomCenter,
        children: [
          Row(
            children: [
              for (final item in widget.items)
                _TopNavItem(
                  key: _itemKeys.putIfAbsent(item.location, GlobalKey.new),
                  label: item.label,
                  selected: widget.selected(item.location),
                  floating: widget.floating,
                  onDwell: item.location == '/reading' ? widget.onReadingIntent : null,
                  onTap: () => widget.onTap(item.location),
                ),
            ],
          ),
          // 指示器：贴在底边、水平居中到选中项。宽度固定 22（与原来一致），
          // 位置靠 AnimatedPositioned 滑动；没有选中项时淡出。
          if (_indicatorCenter != null)
            AnimatedPositioned(
              duration: motionDuration(context, AppMotion.emphasis),
              curve: AppMotion.glide,
              left: _indicatorCenter! - 11,
              bottom: 0,
              child: AnimatedOpacity(
                duration: motionDuration(context, AppMotion.standard),
                curve: AppMotion.settle,
                opacity: widget.items.any((item) => widget.selected(item.location)) ? 1 : 0,
                child: Container(
                  width: 22,
                  height: 2,
                  decoration: BoxDecoration(
                    color: AppDesignTokens.accentOf(context),
                    borderRadius: BorderRadius.circular(AppRadius.xs),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 参考实现式纯文字导航项：无图标、无块底；选中项文字提亮 + 底部一条强调色下划线。
class _TopNavItem extends StatefulWidget {
  const _TopNavItem({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.floating = true,
    this.onDwell,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onDwell;

  /// 压在 hero 上的浮层顶栏：底是压暗的插图，文字一律白色系。
  /// 实底导航条（没有 hero 图的页面）仍用页面里的墨色正文。
  final bool floating;

  @override
  State<_TopNavItem> createState() => _TopNavItemState();
}

class _TopNavItemState extends State<_TopNavItem> {
  Timer? _intent;

  void _hover(bool value) {
    _intent?.cancel();
    if (value && !widget.selected && widget.onDwell != null) {
      // 路过入口时不启动漫画源，停留后才预取。
      _intent = Timer(AppMotion.brief, () {
        if (mounted && !widget.selected) widget.onDwell?.call();
      });
    }
  }

  @override
  void dispose() {
    _intent?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 只有选中项加粗，快速扫过英文导航时相邻项和下划线都保持原位。
    final selected = widget.selected;
    final inset = MediaQuery.sizeOf(context).width < AppResponsive.expandedBreakpoint
        ? (12 - (AppResponsive.textScaleOf(context) - 1) * 20).clamp(4.0, 12.0)
        : 12.0;
    final active = widget.floating ? navInkOf(context) : heroInkOf(context);
    final idle = widget.floating ? navInkSubtleOf(context) : heroInkSubtleOf(context);
    // 按选中态粗体（w700）并继承实际字体预留最小宽度，避免切换选中项加粗时相邻标签整体横跳。
    final boldPainter = TextPainter(
      text: TextSpan(
        text: widget.label,
        style: DefaultTextStyle.of(context).style.copyWith(
          fontSize: 15,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final minLabelWidth = boldPainter.width;
    boldPainter.dispose();
    return Semantics(
      button: true,
      selected: selected,
      child: InkAction(
        color: selected ? active : idle,
        hoverColor: widget.floating || selected ? active : AppDesignTokens.accentOf(context),
        onHover: _hover,
        onTap: widget.onTap,
        child: SizedBox(
          height: _navRowHeight,
          child: Padding(
            padding: EdgeInsets.fromLTRB(inset, 0, inset, 6),
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: minLabelWidth),
              child: Center(
                child: Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DrawerSection {
  const _DrawerSection({this.title, required this.items});

  final String? title;
  final List<_DrawerItem> items;
}

/// 侧边栏结构（参考移动端分支的分组）：主项 → 我的清单 → 影片。
List<_DrawerSection> _drawerSections(
  BuildContext context, {
  bool comicMode = false,
  String previewSource = 'auto',
}) {
  final l10n = AppLocalizations.of(context)!;
  // 「新番」直接进用户选定的数据源：默认站点那张预告表常年不可用，别再让入口落在它上面。
  // 与上方同一处改动：新番统一走搜索页的分类浏览。
  const previewsLocation = '/search?genre=新番預告';
  return [
    _DrawerSection(
      items: [
        _DrawerItem(
          icon: Symbols.home_rounded,
          selectedIcon: Symbols.home_rounded,
          label: l10n.home,
          location: '/',
        ),
        _DrawerItem(
          icon: Symbols.calendar_month_rounded,
          selectedIcon: Symbols.calendar_month_rounded,
          label: l10n.previews,
          shortLabel: l10n.railPreviews,
          location: previewsLocation,
        ),
        _DrawerItem(
          icon: Symbols.thumb_up_rounded,
          selectedIcon: Symbols.thumb_up_rounded,
          label: l10n.checkIn,
          location: '/check-in',
        ),
      ],
    ),
    _DrawerSection(
      title: l10n.myListSection,
      items: [
        _DrawerItem(
          icon: Symbols.watch_later_rounded,
          selectedIcon: Symbols.watch_later_rounded,
          label: l10n.watchLater,
          shortLabel: l10n.railWatchLater,
          location: '/library/watch-later',
        ),
        _DrawerItem(
          icon: Symbols.favorite_rounded,
          selectedIcon: Symbols.favorite_rounded,
          label: l10n.favoriteVideos,
          shortLabel: l10n.railFavorites,
          location: '/library/favorites',
        ),
        if (!comicMode) ...[
          _DrawerItem(
            icon: Symbols.playlist_play_rounded,
            selectedIcon: Symbols.playlist_play_rounded,
            label: l10n.playlists,
            shortLabel: l10n.railPlaylists,
            location: '/library/playlists',
          ),
          _DrawerItem(
            icon: Symbols.subscriptions_rounded,
            selectedIcon: Symbols.subscriptions_rounded,
            label: l10n.subscriptions,
            shortLabel: l10n.railSubscriptions,
            location: '/library/subscriptions',
          ),
        ],
      ],
    ),
    _DrawerSection(
      title: l10n.videoSection,
      items: [
        if (!comicMode)
          _DrawerItem(
            icon: Symbols.history_rounded,
            selectedIcon: Symbols.history_rounded,
            label: l10n.watchHistory,
            shortLabel: l10n.railHistory,
            location: '/library/history',
            iconOnly: true,
          ),
        _DrawerItem(
          icon: Symbols.download_for_offline_rounded,
          selectedIcon: Symbols.download_for_offline_rounded,
          label: l10n.download,
          location: '/cache',
          iconOnly: true,
        ),
        _DrawerItem(
          icon: Symbols.settings_rounded,
          selectedIcon: Symbols.settings_rounded,
          label: l10n.settings,
          location: '/settings',
          iconOnly: true,
        ),
      ],
    ),
  ];
}

/// 所有目的地（把分组压平，供选中下标与点击使用）。
List<_DrawerItem> _drawerDestinations(List<_DrawerSection> sections) => [
  for (final section in sections) ...section.items,
];

/// 分组标题（与设置页列表的标题保持一致的视觉）。
Widget _drawerSectionTitle(BuildContext context, String title) => Padding(
  padding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
  child: Text(
    title,
    style: Theme.of(context).textTheme.titleSmall?.copyWith(
      color: AppDesignTokens.accentOf(context),
      fontWeight: FontWeight.w600,
    ),
  ),
);

/// 打开抽屉项对应的页面（分支页切分支，其余 go）。
void _openDrawerLocation(
  BuildContext context,
  StatefulNavigationShell navigationShell,
  String location,
) => openShellDestination(context, navigationShell, location);

int _selectedDrawerIndex(BuildContext context, List<_DrawerItem> items) {
  final uri = GoRouterState.of(context).uri;
  return items.indexWhere((item) => navDestinationSelected(uri, item.location));
}

class _AppDrawer extends ConsumerWidget {
  const _AppDrawer({required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(accountProvider).valueOrNull;
    final (comicMode, previewSource) = ref.watch(
      settingsProvider.select(
        (s) => (
          s.valueOrNull?.comicMode ?? false,
          s.valueOrNull?.previewSource ?? 'auto',
        ),
      ),
    );
    final sections = _drawerSections(
      context,
      comicMode: comicMode,
      previewSource: previewSource,
    );
    final destinations = _drawerDestinations(sections);
    final selectedIndex = _selectedDrawerIndex(context, destinations);
    return NavigationDrawer(
      selectedIndex: selectedIndex < 0 ? null : selectedIndex,
      onDestinationSelected: (index) =>
          _go(context, destinations[index].location),
      children: [
        _DrawerAccountCard(
          account: account,
          onTap: () {
            Navigator.pop(context);
            TopNavTransition.reset();
            _openDrawerLocation(context, navigationShell, '/mine');
          },
        ),
        const SizedBox(height: 12),
        for (final section in sections) ...[
          if (section.title != null)
            _drawerSectionTitle(context, section.title!),
          for (final item in section.items)
            NavigationDrawerDestination(
              icon: Icon(item.icon),
              selectedIcon: Icon(item.selectedIcon, fill: 1),
              label: Text(item.label),
            ),
        ],
        const SizedBox(height: 12),
      ],
    );
  }

  void _go(BuildContext context, String location) {
    final current = GoRouterState.of(context).uri.path;
    Navigator.pop(context);
    if (current == location) return;
    _openDrawerLocation(context, navigationShell, location);
  }
}

class _DrawerItem {
  const _DrawerItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    this.shortLabel,
    required this.location,
    this.iconOnly = false,
  });

  final IconData icon;
  final IconData selectedIcon;

  /// 宽抽屉/抽屉模式下的完整文案。
  final String label;

  /// 窄侧栏（图标 + 文字上下排）用的精简文案；为空时用 [label]。
  final String? shortLabel;

  /// 窄侧栏里只显示图标、不显示文字（底部的历史/下载/设置用）。
  final bool iconOnly;

  final String location;
}

class _DrawerAccountCard extends StatelessWidget {
  const _DrawerAccountCard({
    this.account,
    required this.onTap,
    this.compact = false,
  });

  final Account? account;
  final VoidCallback onTap;

  /// 桌面常驻侧栏用紧凑版（v6 设计稿：144×56 的一行，头像 32）。
  ///
  /// 抽屉里仍然用大卡：抽屉是整屏浮层，卡片做小了反而显得空。
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final loggedIn = account != null;
    final textTheme = Theme.of(context).textTheme;
    final hasAvatar = account?.avatarUrl?.isNotEmpty == true;
    return Padding(
      // 侧栏（compact）的位置完全由调用处给：设计稿账号卡是 144×56、落在
      // (16,724)，卡外上下留白都有讲究，这里再叠一层内边距就会把卡挤窄、
      // 把底部那块往上顶（实测卡从 144 宽被压成 112，底部多出 16）。
      // 抽屉里那张仍是大卡（整屏浮层，做小了显空），用 8 的边距。
      padding: compact
          ? EdgeInsets.zero
          : const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Card(
        clipBehavior: Clip.antiAlias,
        // Card 自带 4 的 margin，会把设计稿的刻度整体推 4 —— 位置由外面给，这里清零。
        margin: EdgeInsets.zero,
        // 设计稿的账号卡是 144×56：**#F6F6F9 的浅灰底、圆角 10、没有描边**。
        // 之前用的是白底 + 1px 描边，于是它和侧栏的白糊成一片，只剩下一条细线，
        // 看着像「多出来一条分割线」，不像一张卡。
        color: compact
            ? AppDesignTokens.accountCardFillOf(context)
            : AppDesignTokens.surfaceOf(context),
        elevation: compact ? 0 : null,
        shape: compact
            ? RoundedRectangleBorder(borderRadius: AppRadius.all(AppRadius.sm))
            : null,
        child: PressScale(
          child: InkWell(
            onTap: onTap,
            child: Padding(
              // 设计稿：头像 32 落在 x=28（卡内 12），名字 x=70（卡内 54）。
              padding: EdgeInsets.all(compact ? 12 : 16),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: compact ? 16 : 28,
                    backgroundImage: hasAvatar
                        ? appNetworkImage(account!.avatarUrl!)
                        : null,
                    child: hasAvatar
                        ? null
                        : Icon(Symbols.person_rounded, size: compact ? 18 : 30),
                  ),
                  SizedBox(width: compact ? 10 : 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          account?.name?.isNotEmpty == true
                              ? account!.name!
                              : loggedIn
                              ? l10n.signedIn
                              : l10n.signedOut,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: compact
                              // 行高收紧到 1.2：设计稿这张卡是定高 56，名字 + 间距 +
                              // 账号两行加起来要落在头像那 32 里；按默认行高算是 34，
                              // 卡就会被撑到 58，底部整块跟着往上挤。
                              ? TextStyle(
                                  fontSize: 12,
                                  height: 1.2,
                                  fontWeight: FontWeight.w700,
                                  color: AppDesignTokens.inkOf(context),
                                )
                              : textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          loggedIn ? '@${account!.id}' : l10n.tapToLogin,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: compact
                              ? TextStyle(
                                  fontSize: 10.5,
                                  height: 1.2,
                                  color: AppDesignTokens.inkMutedOf(context),
                                )
                              : textTheme.bodySmall,
                        ),
                      ],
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

/// 桌面端常驻宽侧栏（v6 设计稿样式）：分组标题 + 图标文字项 + 底部账号卡。
/// 桌面端常驻侧栏。
///
/// 导出成公开组件是为了让**搜索页**也能用：设计稿里搜索页左侧同样是这条
/// 常驻侧栏（`base_search.png` / `base_category_hentai.png` 两张都画了），
/// 而搜索页挂在根导航器上（它会被视频页这类全屏页 push），拿不到
/// [StatefulNavigationShell]，所以这里把 navigationShell 改成可选：
/// 给了就走分支跳转（保留各分支的滚动状态），没给就退化成普通的 `context.go`。
class AppDesktopSidebar extends ConsumerWidget {
  const AppDesktopSidebar({super.key, this.navigationShell});

  final StatefulNavigationShell? navigationShell;

  static const double width = AppDesignTokens.sidebarWidth;

  /// 侧栏项是不是当前页。
  ///
  /// 不能拿 `item.location == uri.path` 直接比：「里番 / 泡面番」这两项的位置是
  /// `/search?genre=里番`，而搜索页的 path 只有 `/search`，比出来永远不相等 ——
  /// 于是点进分类页后侧栏一个高亮都没有。这里按「path 相同 + 声明的 query 都对上」判。
  ///
  /// query 也不能拿整串比：中文会被 URL 编码成 `%E9%87%8C%E7%95%AA`，
  /// 和写在代码里的「里番」永远不等，得走 `queryParameters` 解码后的值。
  static bool _isSelected(Uri? current, String location) =>
      navDestinationSelected(current, location);

  /// 侧栏项跳转：有 shell 就走分支跳转，没有（搜索页）就普通 go。
  void _navigate(BuildContext context, String location) {
    // 位置串里带中文（`/search?genre=泡面番`）：先过一遍 Uri 让它们被百分号编码，
    // 否则个别路径解析会把它当成非法字符，跳转直接不生效。
    final target = Uri.parse(location).toString();
    final shell = navigationShell;
    if (shell == null) {
      context.go(target);
      return;
    }
    _openDrawerLocation(context, shell, location);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final account = ref.watch(accountProvider).valueOrNull;
    // 用 maybeOf 而不是 of：搜索页复用这条侧栏时，有些宿主（widget 测试、
    // 独立预览）没有挂 GoRouter，`GoRouterState.of` 会直接抛 GoError 把整棵树带崩。
    final uri = GoRouter.maybeOf(
      context,
    )?.routerDelegate.currentConfiguration.uri;
    // 与另外两处导航一致：新番走搜索页的繁体分类「新番預告」。
    const previewsLocation = '/search?genre=新番預告';
    // v6 设计稿：顶部 logo，中间两组导航（组间一条细线），底部「设置」+ 账号卡。
    // 「设置」单独拆出来是因为它在设计稿里被压在底部，不跟着上面两组滚。
    final navGroups = <List<_DrawerItem>>[
      [
        _DrawerItem(
          icon: Symbols.home_rounded,
          selectedIcon: Symbols.home_rounded,
          label: AppLocalizations.of(context)!.home,
          location: '/',
        ),
        // 侧栏文案按 v6 设计稿取短名「新番」；l10n.previews 仍是「新番预告」，
        // 预告页的标题 / 评论页 extra 继续用它，这里只在侧栏这一处改叫法。
        _DrawerItem(
          icon: Symbols.calendar_month_rounded,
          selectedIcon: Symbols.calendar_month_rounded,
          label: l10n.navNewAnime,
          location: previewsLocation,
        ),
        _DrawerItem(
          icon: Symbols.movie_rounded,
          selectedIcon: Symbols.movie_rounded,
          label: l10n.navHenAnime,
          location: '/search?genre=里番',
        ),
        _DrawerItem(
          icon: Symbols.ramen_dining_rounded,
          selectedIcon: Symbols.ramen_dining_rounded,
          label: l10n.navShortAnime,
          location: '/search?genre=泡面番',
        ),
      ],
      [
        // 与顶部导航一致，不列「关注」；窄屏下同样从「我的」页的「我的关注」进。
        _DrawerItem(
          icon: Symbols.history_rounded,
          selectedIcon: Symbols.history_rounded,
          label: AppLocalizations.of(context)!.watchHistory,
          location: '/library/history',
        ),
        // 侧栏文案按 v6 设计稿：「签到」（l10n.checkIn 仍是「冲了么」，签到页标题继续用它）。
        _DrawerItem(
          icon: Symbols.thumb_up_rounded,
          selectedIcon: Symbols.thumb_up_rounded,
          label: l10n.navCheckIn,
          location: '/check-in',
        ),
      ],
    ];
    final footerGroup = <_DrawerItem>[
      _DrawerItem(
        icon: Symbols.settings_rounded,
        selectedIcon: Symbols.settings_rounded,
        label: AppLocalizations.of(context)!.settings,
        location: '/settings',
      ),
    ];
    return Container(
      width: width,
      // 侧栏是设计稿里唯一一块纯白面板，右边那条 1px 把它和 #F4F4F7 的页面底分开。
      // 原来这里不铺底、靠外面的 Scaffold 底色透上来，换成浅灰页面底之后侧栏就
      // 和白卡糊成一片了。
      decoration: BoxDecoration(
        color: AppDesignTokens.surfaceOf(context),
        border: Border(right: BorderSide(color: AppDesignTokens.dividerOf(context))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 顶部的品牌锁标。
          //
          // 设计稿（`home_v5_base.png` 实测）里粉色标是 32×28、落在 (18,10)，
          // 字标右端到 x=157 —— 整枚锁标 140 宽、28 高，长宽比 5.0。
          // 这正好是 `logo_lockup.svg`（1286×254）的比例，所以这里用**完整版**：
          // 紧凑比例（1161×159，7.3）按 24 高渲染出来有 175 宽，比侧栏留白还宽，
          // 会被压扁成 148×20 的一小条。
          //
          // 这块占 y 0~52（上 9 + 28 + 下 15），于是第一项导航的选中底正好从
          // y=61 开始，与设计稿 navBg/home 的 61..94 对上。
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: SizedBox(
              height: 28,
              child: AppLogoLockup(
                width: 140,
                semanticsLabel: AppLocalizations.of(context)!.appTitle,
              ),
            ),
          ),
          // 导航区（可滚动）。设计稿的行距是 52：条目自己上下各留 9，
          // 中间那块 34 才是选中底的高度（navBg/home 实测 61..94）。
          Expanded(
            child: ListView(
              // 横向不再留内边距：条目自己左右各留 16，选中底因此是 144 宽、
              // 起点 x=16。列表再留一圈的话，图标会从设计稿的 x=28 漂到 x=40。
              padding: EdgeInsets.zero,
              children: [
                for (var g = 0; g < navGroups.length; g++) ...[
                  if (g > 0) const _SidebarGroupDivider(top: 17, bottom: 11),
                  for (final item in navGroups[g])
                    _SidebarItem(
                      item: item,
                      selected: _isSelected(uri, item.location),
                      onTap: () => _navigate(context, item.location),
                    ),
                ],
              ],
            ),
          ),
          // 底部固定块：细线 + 设置 + 账号卡。
          //
          // 设计稿里「设置」不是一个普通分组：它被一条细线（y=623）压在底部，
          // 上面那半个侧栏是弹性的（窗口变高时先撑开这一段），所以不能把它塞进
          // 上面那个可滚动的列表里 —— 那样它就会紧贴着「签到」，位置全乱。
          const _SidebarGroupDivider(top: 0, bottom: 10),
          for (final item in footerGroup)
            _SidebarItem(
              item: item,
              selected: _isSelected(uri, item.location),
              onTap: () => _navigate(context, item.location),
            ),
          Padding(
            // 设计稿账号卡：144×56，落在 y 724..779，卡底到侧栏底还有 20。
            // 上边距 39 是「设置」那一行（选中底 34 + 上下各 9）之后到卡的距离。
            padding: const EdgeInsets.fromLTRB(16, 40, 16, 20),
            child: _DrawerAccountCard(
              account: account,
              compact: true,
              onTap: () {
                TopNavTransition.reset();
                _navigate(context, '/mine');
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final _DrawerItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 选中态按设计稿：底是一层 8% 的胭脂粉，文字与图标是再暗一档的 #B3265A。
    // 不再用 secondaryContainer / onSecondaryContainer —— 那一对跟着主题色种子走，
    // 用户换成蓝色主题时侧栏就还原不出设计稿的粉，而侧栏是设计稿的基准面。
    // 选中态用主题色（用户选的配色，见 `AppDesignTokens.accentOf`）。
    // 设计稿截图里是胭脂粉，那是因为设计稿画的是「玫瑰」这套配色 —— 粉不是写死的值。
    final foreground = selected
        ? AppDesignTokens.accentOf(context)
        : AppDesignTokens.inkSubtleOf(context);
    return Padding(
      // 行距 52 = 上 9 + 选中底 34 + 下 9；左右各 16 让选中底正好 144 宽、起点 x=16，
      // 与设计稿 navBg/home（61..94、16..159）逐像素对齐。
      padding: const EdgeInsets.symmetric(
        horizontal: 16,
        vertical: AppDesignTokens.sidebarItemInsetY,
      ),
      child: PressScale(
        child: Material(
          // 材质只负责承载水波纹，底色由里面的 Container 画：
          // Container 有确定高度、宽度跟父级走，选中底不会因为拿不到约束而塌掉。
          type: MaterialType.transparency,
          borderRadius: AppRadius.all(AppRadius.sm),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            borderRadius: AppRadius.all(AppRadius.sm),
            onTap: onTap,
            child: Container(
              // 选中底的高度是 34，不是 44 —— 设计稿在 52 的行距里上下各留 9。
              height: AppDesignTokens.sidebarItemHeight,
              decoration: BoxDecoration(
                // 选中底：主题色压到 8%，与选中文字同色系，跟随用户选的配色。
                color: selected
                    ? AppDesignTokens.accentOf(context).withValues(alpha: .08)
                    : Colors.transparent,
                borderRadius: AppRadius.all(AppRadius.sm),
              ),
              // 设计稿：图标 x=28、文字 x=56。卡片起点 16 + 内部左 12 = 28；
              // 图标 18 宽 + 间距 10 = 文字 x=56。
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Icon(
                    selected ? item.selectedIcon : item.icon,
                    size: AppDesignTokens.sidebarIconSize,
                    color: foreground,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      item.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        // 设计稿的导航文字是 13 号（`navText/home` fontSize 13）。
                        fontSize: AppDesignTokens.sidebarLabelSize,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w400,
                        color: foreground,
                      ),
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

/// 侧栏分组之间的细线：144 宽、左起 16、1px。
///
/// 上下留白要分开给：设计稿第一组之后是「上 17 / 下 11」——下 11 让下一组的
/// 选中底仍然落在 52 的节拍上；底部那条细线上面是弹性空白，所以上边距给 0。
class _SidebarGroupDivider extends StatelessWidget {
  const _SidebarGroupDivider({required this.top, required this.bottom});

  final double top;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(16, top, 16, bottom),
      child: Divider(
        height: 1,
        thickness: 1,
        color: AppDesignTokens.dividerOf(context),
      ),
    );
  }
}
