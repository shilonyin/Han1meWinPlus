import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../l10n/app_localizations.dart';
import '../core/app_motion.dart';
import '../core/dlna_media_renderer.dart';
import '../core/route_observer.dart';
import '../domain/models/comic.dart';
import '../domain/models/library.dart';
import '../domain/models/search_query.dart';
import '../domain/models/video.dart';
import '../features/account/account_web_page.dart';
import '../features/account/login_page.dart';
import '../features/account/manual_cookie_page.dart';
import '../features/account/account_page.dart';
import '../features/author/author_page.dart';
import '../features/cache/cache_page.dart';
import '../features/comics/comic_pages.dart';
import '../features/comics/comic_sources_page.dart';
import '../features/comics/config_source_pages.dart';
import '../data/remote/comic_source_config.dart';
import '../features/explore/explore_page.dart';
import '../features/library/library_page.dart';
import '../features/library/local_media_page.dart';
import '../features/navigation/app_shell.dart';
import '../features/navigation/exit_coordinator.dart';
import '../features/navigation/shell_destination.dart';
import '../features/notifications/site_notifications_page.dart';
import '../features/previews/getchu_preview_detail_page.dart';
import '../features/previews/getchu_preview_page.dart';
import '../features/previews/previews_page.dart';
import '../features/reading/reading_page.dart';
import '../features/checkin/check_in_page.dart';
import '../features/search/search_controller.dart';
import '../features/search/search_page.dart';
import '../features/shared/app_page_transition.dart';
import '../features/settings/about_page.dart';
import '../features/settings/site_diagnostics_page.dart';
import '../features/settings/storage_settings_page.dart';
import '../features/settings/backup_settings_page.dart';
import '../features/settings/cloudflare_page.dart';
import '../features/settings/comment_settings_page.dart';
import '../features/settings/hotkey_settings_page.dart';
import '../features/settings/keyframes_page.dart';
import '../features/settings/language_settings_page.dart';
import '../features/settings/log_settings_page.dart';
import '../features/settings/layout_settings_page.dart';
import '../features/settings/license_page.dart';
import '../features/settings/network_settings_page.dart';
import '../features/settings/playback_settings_page.dart';
import '../features/settings/selection_settings_pages.dart';
import '../features/settings/player_settings_page.dart';
import '../features/settings/recommendation_settings_page.dart';
import '../features/settings/settings_page.dart';
import '../features/settings/theme_settings_page.dart';
import '../features/settings/webdav_settings_page.dart';
import '../features/shared/comments_page.dart';
import '../features/stats/stats_page.dart';
import '../features/video/cast_receiver_page.dart';
import '../features/video/video_page.dart';
import '../features/video/tag_editor_page.dart';

class AppRouter {
  /// 主导航壳常驻三分类的固定搜索会话：切走再切回时保留列表数据与滚动位置。
  static const previewsCategoryRequest = SearchRouteRequest.fromRoute(
    'shell-category-previews',
    initialUrl: '/search?genre=新番預告',
  );
  static const hentaiCategoryRequest = SearchRouteRequest.fromRoute(
    'shell-category-hentai',
    initialUrl: '/search?genre=里番',
  );
  static const shortCategoryRequest = SearchRouteRequest.fromRoute(
    'shell-category-short',
    initialUrl: '/search?genre=泡面番',
  );

  AppRouter(AppExitCoordinator exitCoordinator) {
    router = GoRouter(
      navigatorKey: navigatorKey,
      observers: [routeObserver],
      redirect: (context, state) => _deepLinkRedirect(state),
      routes: [
        StatefulShellRoute(
          navigatorContainerBuilder: (context, navigationShell, children) =>
              AnimatedBranchContainer(
                navigationShell: navigationShell,
                isFullBleed: shellContentFullBleed,
                children: children,
              ),
          builder: (context, state, navigationShell) => AppShell(
            navigationShell: navigationShell,
            exitCoordinator: exitCoordinator,
            managedBranchTransition: true,
          ),
          branches: [
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/',
                  builder: (context, state) => const ExplorePage(),
                  // 这些页面挂在本分支下，使其在壳内展开（常驻顶栏不会消失）。
                  // 子路径与父路径拼接后仍是 /previews/...、/search、/mine ，URL 不变。
                  routes: [
                    GoRoute(
                      path: 'previews/getchu/detail/:id',
                      builder: (context, state) => GetchuPreviewDetailPage(
                        id: state.pathParameters['id']!,
                      ),
                    ),
                    GoRoute(
                      path: 'previews/getchu/:month',
                      builder: (context, state) => GetchuPreviewPage(
                        month: state.pathParameters['month']!,
                      ),
                    ),
                    GoRoute(
                      path: 'previews/:month',
                      builder: (context, state) =>
                          PreviewsPage(month: state.pathParameters['month']!),
                    ),
                    // 搜索页挂在**根导航器**上（全屏）：它会被视频页这类顶层全屏页面打开，
                    // 而从顶层 push 一个 shell 分支内的路由时 go_router 不会构建页面
                    // （实测连 builder 都不会被调用）。挂在根上与当前栈无关，返回也能回到原页面。
                    GoRoute(
                      path: 'search',
                      parentNavigatorKey: navigatorKey,
                      pageBuilder: searchRouteBuilder,
                    ),
                    // 作者页和搜索页同理：卡片和简介都会从顶层全屏页面（视频页）
                    // push 它，挂在根导航器上才一定能构建出来。
                    GoRoute(
                      path: 'author',
                      parentNavigatorKey: navigatorKey,
                      builder: (context, state) => AuthorPage(
                        artist: state.uri.queryParameters['name'] ?? '',
                        initialArtistId: state.uri.queryParameters['artistId'],
                      ),
                    ),
                  ],
                ),
              ],
            ),
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/library',
                  builder: (context, state) => const LibraryPage(),
                  routes: [
                    GoRoute(
                      path: ':tab',
                      builder: (context, state) {
                        final tab = _libraryTab(state.pathParameters['tab']);
                        return LibraryPage(key: ValueKey(tab), initialTab: tab);
                      },
                    ),
                  ],
                ),
              ],
            ),
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/cache',
                  builder: (context, state) => const CachePage(),
                ),
              ],
            ),
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/settings',
                  builder: (context, state) => SettingsPage(
                    // 设计稿的设置页始终是「侧栏 + 分类栏 + 内容」三栏，不分那么多独立页。
                    // 传 `?pane=theme` 可以直接打开某个分类，供 `--preview` 逐页截图用
                    // （也让「设置里某个入口深链过来」有地方落）。不传时还是默认第一个。
                    initialPane: state.uri.queryParameters['pane'],
                  ),
                ),
              ],
            ),
            // 「阅读」是主导航里的独立常驻分栏，挂在 shell 分支下保持顶栏常驻与状态保活。
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/reading',
                  builder: (context, state) => const ReadingPage(),
                ),
              ],
            ),
            // 「签到」升格为独立常驻分栏：切走再切回不再重建页面、不重播入场动画。
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/check-in',
                  builder: (context, state) => const CheckInPage(),
                ),
              ],
            ),
            // 「新番 / 里番 / 泡面番」纳入主导航壳常驻分支：与主页／阅读／签到／缓存／设置
            // 共用同一份唯一顶栏和统一交叉滑入过渡，切走后完整保留列表与滚动位置。
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: ShellCategoryPath.previews,
                  builder: (context, state) => const SearchPage(
                    request: previewsCategoryRequest,
                    showBrowseTopNav: false,
                    inShellBranch: true,
                  ),
                ),
              ],
            ),
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: ShellCategoryPath.hentai,
                  builder: (context, state) => const SearchPage(
                    request: hentaiCategoryRequest,
                    showBrowseTopNav: false,
                    inShellBranch: true,
                  ),
                ),
              ],
            ),
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: ShellCategoryPath.short,
                  builder: (context, state) => const SearchPage(
                    request: shortCategoryRequest,
                    showBrowseTopNav: false,
                    inShellBranch: true,
                  ),
                ),
              ],
            ),
            // 「我的」升格为独立常驻分栏：反复点头像菜单进出保留当前页签与滚动位置，不再重建。
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/mine',
                  builder: (context, state) => const AccountPage(),
                ),
              ],
            ),
          ],
        ),
        GoRoute(path: '/login', pageBuilder: buildLoginPage),
        GoRoute(path: '/login/web', pageBuilder: buildSiteLoginPage),
        GoRoute(
          path: '/login/cookies',
          builder: (context, state) => const ManualCookiePage(),
        ),
        GoRoute(
          path: '/account/profile/:id',
          builder: (context, state) => AccountWebPage(
            path: '/user/${state.pathParameters['id']!}/edit',
            title: AppLocalizations.of(context)!.accountProfile,
          ),
        ),
        GoRoute(
          path: '/playlist/:id',
          parentNavigatorKey: navigatorKey,
          builder: (context, state) {
            final extra = state.extra;
            final playlist = extra is Playlist
                ? extra
                : Playlist(
                    id: state.pathParameters['id'] ?? '',
                    title: '',
                    count: 0,
                  );
            return RemotePlaylistPage(playlist: playlist);
          },
        ),
        GoRoute(
          path: '/account/upload',
          parentNavigatorKey: navigatorKey,
          builder: (context, state) {
            final isEn = Localizations.localeOf(context).languageCode == 'en';
            final isTw =
                Localizations.localeOf(context).scriptCode == 'Hant' ||
                const {'TW', 'HK', 'MO'}.contains(
                  Localizations.localeOf(context).countryCode,
                );
            return AccountWebPage(
              path: '/upload',
              title: isEn ? 'Upload Video' : (isTw ? '上傳影片' : '上传视频'),
            );
          },
        ),
        GoRoute(
          path: '/account/pending/:id',
          parentNavigatorKey: navigatorKey,
          builder: (context, state) {
            final isEn = Localizations.localeOf(context).languageCode == 'en';
            final isTw =
                Localizations.localeOf(context).scriptCode == 'Hant' ||
                const {'TW', 'HK', 'MO'}.contains(
                  Localizations.localeOf(context).countryCode,
                );
            return AccountWebPage(
              path: '/user/${state.pathParameters['id']!}/pending',
              title: isEn ? 'Pending Videos' : (isTw ? '審核中的影片' : '审核中的视频'),
            );
          },
        ),
        // 从视频页（根导航器上的全屏页）打开缓存页时的入口。
        //
        // /cache 本身是 shell 分支路由；从顶层的视频页 `push('/cache')` 虽然能构建
        // 页面，但它挂在 shell 分支下，返回语义不清（实测 pop 回不到视频页）。
        // 这里给一个**挂根导航器**的独立路径，和 /search 同一套办法：
        // 与当前栈无关，push 进来、返回就能回到正在看的视频。
        GoRoute(
          path: '/notifications',
          parentNavigatorKey: navigatorKey,
          builder: (context, state) => const SiteNotificationsPage(),
        ),
        GoRoute(
          path: '/downloads',
          parentNavigatorKey: navigatorKey,
          // `?tab=active` 直接落在「正在缓存」页签：播放窗口把用户送过来时（点
          // 「下载」或「我的下载」）要看到刚加进队列的东西，而不是已下完的列表。
          builder: (context, state) => CachePage(
            initialTab: state.uri.queryParameters['tab'] == 'active' ? 1 : 0,
          ),
        ),
        GoRoute(
          path: '/settings/about',
          builder: (context, state) => const AboutPage(),
        ),
        GoRoute(
          path: '/settings/license',
          builder: (context, state) => const AppLicensePage(),
        ),
        GoRoute(
          path: '/settings/keyframes',
          builder: (context, state) => const KeyframesPage(),
        ),
        GoRoute(
          path: '/settings/playback',
          builder: (context, state) => const PlaybackSettingsPage(),
        ),
        GoRoute(
          path: '/settings/hotkeys',
          builder: (context, state) => const HotkeySettingsPage(),
        ),
        GoRoute(
          path: '/settings/player',
          builder: (context, state) => const PlayerSettingsPage(),
        ),
        GoRoute(
          path: '/settings/comments',
          builder: (context, state) => const CommentSettingsPage(),
        ),
        GoRoute(
          path: '/settings/comments/users',
          builder: (context, state) => const CommentUserFilterPage(),
        ),
        // 主列表「内容 → 预览源」指向这条路由；缺了它窄窗下点进去会 404。
        GoRoute(
          path: '/settings/previews',
          builder: (context, state) => const PreviewSourceSettingsPage(),
        ),
        GoRoute(
          path: '/settings/theme',
          builder: (context, state) => const ThemeSettingsPage(),
        ),
        GoRoute(
          path: '/settings/layout',
          builder: (context, state) => const LayoutSettingsPage(),
        ),
        GoRoute(
          path: '/settings/layout/home-categories',
          redirect: (context, state) =>
              MediaQuery.sizeOf(context).width >= SettingsPage.minPaneWidth
              ? '/settings?pane=layout'
              : '/settings/layout',
        ),
        GoRoute(
          path: '/settings/network',
          builder: (context, state) => const NetworkSettingsPage(),
        ),
        GoRoute(
          path: '/settings/network/diagnostics',
          builder: (context, state) => const SiteDiagnosticsPage(),
        ),
        GoRoute(
          path: '/settings/recommendations',
          builder: (context, state) => const RecommendationSettingsPage(),
        ),
        GoRoute(
          path: '/settings/recommendations/titles',
          builder: (context, state) => const VideoTitleFilterPage(),
        ),
        GoRoute(
          path: '/settings/recommendations/authors',
          builder: (context, state) => const AuthorFilterPage(),
        ),
        GoRoute(
          path: '/settings/webdav',
          builder: (context, state) => const WebDavSettingsPage(),
        ),
        GoRoute(
          path: '/settings/webdav/configuration',
          builder: (context, state) => const WebDavConfigurationPage(),
        ),
        GoRoute(
          path: '/settings/storage',
          builder: (context, state) => const StorageSettingsPage(),
        ),
        GoRoute(
          path: '/settings/storage/backup',
          builder: (context, state) => const BackupSettingsPage(),
        ),
        GoRoute(
          path: '/settings/logs',
          builder: (context, state) => const LogSettingsPage(),
        ),
        GoRoute(
          path: '/settings/language',
          builder: (context, state) => const LanguageSettingsPage(),
        ),
        GoRoute(
          path: '/cloudflare',
          builder: (context, state) =>
              CloudflarePage(initialUrl: state.extra as String?),
        ),
        GoRoute(
          path: '/comments/:type/:id',
          builder: (context, state) => CommentsPage(
            id: state.pathParameters['id']!,
            type: state.pathParameters['type']!,
            title: state.extra as String? ?? '',
          ),
        ),
        GoRoute(path: '/stats', builder: (context, state) => const StatsPage()),
        GoRoute(
          path: '/video/:id/tags/:mode',
          builder: (context, state) => TagEditorPage(
            videoId: state.pathParameters['id']!,
            mode: state.pathParameters['mode'] == 'remove'
                ? TagEditorMode.remove
                : TagEditorMode.add,
          ),
        ),
        GoRoute(
          path: '/video/:id',
          builder: (context, state) => VideoPage(
            id: state.pathParameters['id']!,
            localVideo: state.extra as VideoDetail?,
            initialTab: state.uri.queryParameters['tab'],
            highlightCommentId: state.uri.queryParameters['comment'],
            highlightReplyId: state.uri.queryParameters['reply'],
          ),
        ),
        GoRoute(
          path: '/local-media',
          builder: (context, state) => const LocalMediaPage(),
        ),
        // 投屏接收页：手机推片时从根导航器上打开，返回即回到原来的页面。
        GoRoute(
          path: '/cast',
          parentNavigatorKey: navigatorKey,
          builder: (context, state) =>
              CastReceiverPage(item: state.extra as CastMediaItem?),
        ),
        GoRoute(
          path: '/comics/source-feed',
          builder: (context, state) => ConfigSourceFeedPage(
            source: state.extra! as ComicSourceConfig,
          ),
        ),
        GoRoute(
          path: '/comics/source-detail',
          builder: (context, state) => ConfigSourceDetailPage(
            target: state.extra! as ConfigSourceDetailTarget,
          ),
        ),
        GoRoute(
          path: '/comics/sources',
          builder: (context, state) => const ComicSourcesPage(),
        ),
        GoRoute(
          path: '/comics/browse',
          builder: (context, state) => ComicBrowsePage(
            target:
                state.extra as ComicBrowseTarget? ??
                const ComicBrowseTarget('/comics'),
          ),
        ),
        GoRoute(
          path: '/comics/:id/read',
          builder: (context, state) {
            final extra = state.extra;
            // 页面重建时 extra 可能为空，先回退到按 id 缓存的 ComicDetail，
            // 不能写 `state.extra!`，否则 builder 抛异常整页白屏且点击失效。
            final comic = extra is ComicDetail
                ? extra
                : ComicReaderPayload.take(state.pathParameters['id']);
            if (comic == null) {
              return const Scaffold(
                body: Center(child: Text('阅读内容已失效，请返回重试')),
              );
            }
            return ComicReaderPage(comic: comic);
          },
        ),
        GoRoute(
          path: '/comics/:id',
          builder: (context, state) =>
              ComicDetailPage(id: state.pathParameters['id']!),
        ),
      ],
    );
  }

  final navigatorKey = GlobalKey<NavigatorState>();
  late final GoRouter router;

  void dispose() {
    router.dispose();
  }
}

/// 搜索页的构造：优先用调用方传入的查询条件，其次解析 URL（深链或外部打开）。
///
/// 公开给独立播放窗口的精简路由复用（播放页里的作者 / 标签会 push 搜索页）。
Page<void> searchRouteBuilder(BuildContext context, GoRouterState state) {
  final extra = state.extra;
  final request = extra is SearchRouteRequest
      ? extra
      : SearchRouteRequest.fromRoute(
          // sessionId 带上完整 URI：`/search?genre=里番` 与 `/search?genre=泡面番`
          // 是同一个 GoRoute、pageKey 也一样，只用 pageKey 拼 sessionId 会让两次
          // 请求被判成同一个，`searchQueryProvider` 复用上一份状态 —— 侧栏从
          // 「里番」点「泡面番」时选中态变了，内容却还是里番。
          '${state.pageKey.value}|${state.uri}',
          initialUrl: extra is String
              ? extra
              : (state.uri.hasQuery ? state.uri.toString() : null),
        );
  final initial =
      request.initialQuery ?? SearchQuery.fromUri(request.initialUrl);
  final startsInBrowseMode =
      request != AppTopNavBar.searchRequest &&
      initial.genre.isNotEmpty &&
      initial.text.trim().isEmpty;
  // key 里带上完整 URI：`/search?genre=里番` 和 `/search?genre=泡面番` 是**同一个**
  // 路由，只靠 pageKey 拼出来的 key 两次是一样的，go_router 会复用同一个 Page，
  // 于是侧栏从「里番」点「泡面番」时页面根本不重建 —— 看着就是「点了没反应」。
  final child = SearchPage(
    key: ValueKey('${request.sessionId}|${state.uri}'),
    request: request,
    showBrowseTopNav: !startsInBrowseMode,
  );
  if (startsInBrowseMode) {
    // 顶部导航的「新番 / 里番 / 泡面番」同属 /search 路由：
    // 把 AppTopNavBar 常驻在切换壳外层保持指示线连续滑动，内层用 AnimatedSwitcher
    // 按导航方向做 250ms 滑入淡入，消除同路由分类互切时的 0ms 瞬切。
    return MaterialPage<void>(
      key: state.pageKey,
      name: state.name ?? state.path,
      child: _BrowseTransitionHost(request: request, child: child),
    );
  }
  if (request != AppTopNavBar.searchRequest) {
    return MaterialPage<void>(key: state.pageKey, name: state.name ?? state.path, child: child);
  }
  // 顶栏原位展开，保留后面的页面直到搜索底色铺满，避开全局的先出后进。
  return CustomTransitionPage<void>(
    key: state.pageKey,
    name: state.name ?? state.path,
    transitionDuration: motionDuration(context, AppMotion.dialog),
    reverseTransitionDuration: motionDuration(context, AppMotion.standard),
    transitionsBuilder: (context, animation, secondaryAnimation, child) => child,
    child: child,
  );
}

String? _deepLinkRedirect(GoRouterState state) {
  final uri = state.uri;
  // 从全屏搜索页／视频页点击顶部三大分类或外部传入 `/search?genre=...`（无 extra）时，
  // 统一收敛到主导航壳的常驻分类分支，保留列表状态且保持单顶栏常驻。
  if (state.extra == null && uri.path == '/search') {
    final categoryPath = shellCategoryPathFor(uri);
    if (categoryPath != null) return categoryPath;
  }
  if (uri.scheme != 'https' && uri.scheme != 'http') return null;
  const hosts = {'hanime1.com', 'hanimeone.me', 'hanime1.me'};
  if (!hosts.contains(uri.host)) return null;
  final videoId = uri.queryParameters['v'];
  if (videoId != null && uri.path.contains('watch')) return '/video/$videoId';
  final segments = uri.pathSegments
      .where((segment) => segment.isNotEmpty)
      .toList();
  if (segments.length >= 3 &&
      segments[0] == 'videos' &&
      segments[1] == 'hentai') {
    return '/video/${segments[2]}';
  }
  if (uri.path.contains('search')) return '/search';
  return null;
}

int _libraryTab(String? tab) => switch (tab) {
  'watch-later' => 0,
  'favorites' => 1,
  'playlists' => 2,
  'subscriptions' => 3,
  'history' => 4,
  _ => 0,
};

/// 分类浏览页（新番 / 里番 / 泡面番）切换外壳：顶栏常驻，内容区按导航方向滑入淡入。
class _BrowseTransitionHost extends ConsumerWidget {
  const _BrowseTransitionHost({
    required this.request,
    required this.child,
  });

  final SearchRouteRequest request;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = ref.watch(searchQueryProvider(request));
    final initial =
        request.initialQuery ?? SearchQuery.fromUri(request.initialUrl);
    final inBrowseMode =
        initial.genre.isNotEmpty &&
        initial.text.trim().isEmpty &&
        query.genre == initial.genre &&
        query.text.trim().isEmpty;
    final body = AppContentSwitcher(
      direction: TopNavTransition.direction,
      child: child,
    );
    return Stack(
      children: [
        Positioned.fill(child: body),
        if (inBrowseMode)
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: AppTopNavBar(overlay: true),
          ),
      ],
    );
  }
}
