// 回归测试：全站统一过渡动画与 9 分支懒激活保活容器。
//
// 守住四条核心体验约束：
// 1. 懒激活：冷启动只挂载首页分支，未访问分支不提前建树；
// 2. 永久保活：主页／新番／里番／泡面番／阅读／签到／清单／缓存／设置任意往返切换，
//    State 与滚动位置完整保留，绝不重载重建；
// 3. 真交叉过渡 + 逐分支独立顶部让位：切页首帧和中段不闪空底，从满屏 Hero 分支切到
//    让位分支时互不跳位 64px，动画结束后后台分支自动关闭绘制与 Ticker；
// 4. 减少动画兼容与分类路径双向映射。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/core/app_motion.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/data/local/download_repository.dart';
import 'package:han1me_win_plus/src/domain/models/account.dart';
import 'package:han1me_win_plus/src/features/account/account_controller.dart';
import 'package:han1me_win_plus/src/features/navigation/app_shell.dart';
import 'package:han1me_win_plus/src/features/navigation/exit_coordinator.dart';
import 'package:han1me_win_plus/src/features/navigation/shell_destination.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';
import 'package:han1me_win_plus/src/features/shared/app_page_transition.dart';

class _Settings extends SettingsController {
  @override
  Future<AppSettings> build() async =>
      const AppSettings(useSystemTitleBar: false);
}

class _Account extends AccountController {
  @override
  Future<Account?> build() async => null;
}

class _Downloads extends DownloadController {
  @override
  Future<DownloadState> build() async => const DownloadState();
}

class _TrackedBranchPage extends StatefulWidget {
  const _TrackedBranchPage({
    required this.tag,
    required this.onInit,
    this.controller,
  });

  final String tag;
  final VoidCallback onInit;
  final ScrollController? controller;

  @override
  State<_TrackedBranchPage> createState() => _TrackedBranchPageState();
}

class _TrackedBranchPageState extends State<_TrackedBranchPage> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      key: ValueKey('branch-box-${widget.tag}'),
      color: Colors.transparent,
      child: ListView.builder(
        controller: widget.controller,
        itemCount: 40,
        itemExtent: 48,
        itemBuilder: (_, index) => Text('${widget.tag}-row-$index'),
      ),
    );
  }
}

void main() {
  group('分类路径归一化与方向映射', () {
    test('shellCategoryPathFor 精确匹配三大主分类，不误伤带其它参数的搜索', () {
      expect(
        shellCategoryPathFor(Uri.parse('/search?genre=新番預告')),
        ShellCategoryPath.previews,
      );
      expect(
        shellCategoryPathFor(Uri.parse('/search?genre=新番预告')),
        ShellCategoryPath.previews,
      );
      expect(
        shellCategoryPathFor(Uri.parse('/search?genre=里番')),
        ShellCategoryPath.hentai,
      );
      expect(
        shellCategoryPathFor(Uri.parse('/search?genre=裏番')),
        ShellCategoryPath.hentai,
      );
      expect(
        shellCategoryPathFor(Uri.parse('/search?genre=泡面番')),
        ShellCategoryPath.short,
      );
      expect(
        shellCategoryPathFor(Uri.parse('/search?genre=泡麵番')),
        ShellCategoryPath.short,
      );
      expect(
        shellCategoryPathFor(Uri.parse('/search?genre=里番&query=abc')),
        isNull,
      );
      expect(shellCategoryPathFor(Uri.parse('/search?query=abc')), isNull);
    });

    test('navDestinationSelected 双向识别 /category/* 与 /search?genre=*', () {
      expect(
        navDestinationSelected(
          Uri.parse('/category/hentai'),
          '/search?genre=里番',
        ),
        isTrue,
      );
      expect(
        navDestinationSelected(
          Uri.parse('/search?genre=裏番'),
          '/category/hentai',
        ),
        isTrue,
      );
      expect(
        navDestinationSelected(
          Uri.parse('/category/previews'),
          '/search?genre=里番',
        ),
        isFalse,
      );
    });

    test('TopNavTransition 按界面从左到右视觉槽位推导全部 9 个分支的切换方向', () {
      expect(
        TopNavTransition.directionBetweenBranches(
          ShellBranchIndex.home,
          ShellBranchIndex.previews,
        ),
        1,
      );
      expect(
        TopNavTransition.directionBetweenBranches(
          ShellBranchIndex.checkIn,
          ShellBranchIndex.hentai,
        ),
        -1,
      );
      expect(
        TopNavTransition.directionBetweenBranches(
          ShellBranchIndex.home,
          ShellBranchIndex.cache,
        ),
        1,
      );
      expect(
        TopNavTransition.directionBetweenBranches(
          ShellBranchIndex.settings,
          ShellBranchIndex.reading,
        ),
        -1,
      );
      expect(
        TopNavTransition.directionBetweenBranches(
          ShellBranchIndex.home,
          ShellBranchIndex.mine,
        ),
        1,
      );
      expect(
        TopNavTransition.directionBetweenBranches(
          ShellBranchIndex.mine,
          ShellBranchIndex.reading,
        ),
        -1,
      );
      expect(
        TopNavTransition.directionBetweenBranches(
          ShellBranchIndex.reading,
          ShellBranchIndex.reading,
        ),
        0,
      );
    });
  });

  group('9 分支常驻保活与统一交叉过渡', () {
    late StatefulNavigationShell shell;
    late BuildContext shellContext;
    late Map<String, int> initCounts;
    late ScrollController hentaiScroll;

    Future<void> mountFullShell(
      WidgetTester tester, {
      bool reduceMotion = false,
    }) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      initCounts = <String, int>{};
      hentaiScroll = ScrollController();
      addTearDown(hentaiScroll.dispose);

      Widget tracked(String tag, {ScrollController? controller}) =>
          _TrackedBranchPage(
            tag: tag,
            controller: controller,
            onInit: () => initCounts[tag] = (initCounts[tag] ?? 0) + 1,
          );

      final container = ProviderContainer(
        overrides: [
          settingsProvider.overrideWith(_Settings.new),
          accountProvider.overrideWith(_Account.new),
          downloadProvider.overrideWith(_Downloads.new),
        ],
      );
      addTearDown(container.dispose);

      final router = GoRouter(
        initialLocation: '/',
        routes: [
          StatefulShellRoute(
            navigatorContainerBuilder: (context, navigationShell, children) =>
                AnimatedBranchContainer(
                  navigationShell: navigationShell,
                  isFullBleed: shellContentFullBleed,
                  children: children,
                ),
            builder: (context, state, navigationShell) {
              shell = navigationShell;
              shellContext = context;
              return AppShell(
                navigationShell: navigationShell,
                exitCoordinator: AppExitCoordinator(),
                managedBranchTransition: true,
              );
            },
            branches: [
              StatefulShellBranch(
                routes: [
                  GoRoute(path: '/', builder: (_, __) => tracked('home')),
                ],
              ),
              StatefulShellBranch(
                routes: [
                  GoRoute(
                    path: '/library',
                    builder: (_, __) => tracked('library'),
                  ),
                ],
              ),
              StatefulShellBranch(
                routes: [
                  GoRoute(path: '/cache', builder: (_, __) => tracked('cache')),
                ],
              ),
              StatefulShellBranch(
                routes: [
                  GoRoute(
                    path: '/settings',
                    builder: (_, __) => tracked('settings'),
                  ),
                ],
              ),
              StatefulShellBranch(
                routes: [
                  GoRoute(
                    path: '/reading',
                    builder: (_, __) => tracked('reading'),
                  ),
                ],
              ),
              StatefulShellBranch(
                routes: [
                  GoRoute(
                    path: '/check-in',
                    builder: (_, __) => tracked('check-in'),
                  ),
                ],
              ),
              StatefulShellBranch(
                routes: [
                  GoRoute(
                    path: ShellCategoryPath.previews,
                    builder: (_, __) => tracked('previews'),
                  ),
                ],
              ),
              StatefulShellBranch(
                routes: [
                  GoRoute(
                    path: ShellCategoryPath.hentai,
                    builder: (_, __) =>
                        tracked('hentai', controller: hentaiScroll),
                  ),
                ],
              ),
              StatefulShellBranch(
                routes: [
                  GoRoute(
                    path: ShellCategoryPath.short,
                    builder: (_, __) => tracked('short'),
                  ),
                ],
              ),
              StatefulShellBranch(
                routes: [
                  GoRoute(
                    path: '/mine',
                    builder: (_, __) => tracked('mine'),
                  ),
                ],
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            routerConfig: router,
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                disableAnimations: reduceMotion,
              ),
              child: child!,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('懒激活且往返全部分支不重建 State，滚动位置与唯一顶栏全程保持', (
      tester,
    ) async {
      await mountFullShell(tester);

      // 冷启动仅挂载首页，其余 8 个分支零初始化。
      expect(initCounts, {'home': 1});
      expect(find.byType(AppTopNavBar), findsOneWidget);

      // 依次访问全部 10 个主界面（含 /mine）。
      for (final loc in [
        '/search?genre=新番預告',
        '/search?genre=里番',
        '/search?genre=泡面番',
        '/reading',
        '/check-in',
        '/cache',
        '/library',
        '/settings',
        '/mine',
      ]) {
        openShellDestination(shellContext, shell, loc);
        await tester.pumpAndSettle();
        expect(find.byType(AppTopNavBar), findsOneWidget);
      }

      // 在「里番」分支滚动一段后切去多个其它分支再返回，验证滚动位置不丢。
      openShellDestination(shellContext, shell, '/search?genre=里番');
      await tester.pumpAndSettle();
      hentaiScroll.jumpTo(180);
      await tester.pump();
      expect(hentaiScroll.offset, 180);

      for (final loc in ['/', '/check-in', '/mine', '/settings', '/reading', '/search?genre=里番']) {
        openShellDestination(shellContext, shell, loc);
        await tester.pumpAndSettle();
      }
      expect(hentaiScroll.offset, 180);

      // 全部 10 个分支均只初始化过 1 次，零重载。
      for (final tag in [
        'home',
        'library',
        'cache',
        'settings',
        'reading',
        'check-in',
        'previews',
        'hentai',
        'short',
        'mine',
      ]) {
        expect(initCounts[tag], 1, reason: '$tag 分支往返切换不得重建');
      }
    });

    testWidgets('跨 fullBleed 切换时真实交叉淡入淡出且各自守住顶部让位，结束后关闭后台 Ticker', (
      tester,
    ) async {
      await mountFullShell(tester);

      // 主页满屏：顶部位于 y=0。
      final homeBox = find.byKey(const ValueKey('branch-box-home'));
      expect(tester.getTopLeft(homeBox).dy, 0);

      // 切到「缓存」（非 fullBleed，应让出 64px）。
      openShellDestination(shellContext, shell, '/cache');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));

      final cacheBox = find.byKey(const ValueKey('branch-box-cache'));
      // 动画中段：两页均在屏上参与交叉过渡（无闪空底），且各自保持自己的顶部让位不跳动。
      expect(homeBox, findsOneWidget);
      expect(cacheBox, findsOneWidget);
      expect(tester.getTopLeft(homeBox).dy, 0);
      expect(tester.getTopLeft(cacheBox).dy, 64);

      // 动画结束后：首页进入 Offstage（仍在树上保活但不可见）且有效 TickerMode 关闭，
      // 缓存保持在 y=64 且有效 TickerMode 开启。
      await tester.pumpAndSettle();
      final hiddenHome = find.byKey(
        const ValueKey('branch-box-home'),
        skipOffstage: false,
      );
      expect(homeBox, findsNothing);
      expect(hiddenHome, findsOneWidget);
      expect(TickerMode.valuesOf(tester.element(hiddenHome)).enabled, isFalse);
      expect(TickerMode.valuesOf(tester.element(cacheBox)).enabled, isTrue);
      expect(tester.getTopLeft(cacheBox).dy, 64);
    });

    testWidgets('减少动画模式下切换首帧即刻就位且不保留退场旧页', (tester) async {
      await mountFullShell(tester, reduceMotion: true);

      openShellDestination(shellContext, shell, '/check-in');
      await tester.pump();

      expect(find.byKey(const ValueKey('branch-box-check-in')), findsOneWidget);
      expect(find.byKey(const ValueKey('branch-box-home')), findsNothing);
    });
  });

  group('AppContentSwitcher 统一页内切换器', () {
    testWidgets('按方向平滑切换并在减少动画时首帧到位', (tester) async {
      var tab = 0;
      late StateSetter update;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return AppContentSwitcher(
                  direction: tab == 0 ? -1 : 1,
                  child: Center(
                    key: ValueKey<int>(tab),
                    child: Text('tab-$tab'),
                  ),
                );
              },
            ),
          ),
        ),
      );
      expect(find.text('tab-0'), findsOneWidget);

      update(() => tab = 1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      // 交叉动画中两页并存，无空屏闪烁。
      expect(find.text('tab-0'), findsOneWidget);
      expect(find.text('tab-1'), findsOneWidget);

      await tester.pumpAndSettle();
      expect(find.text('tab-0'), findsNothing);
      expect(find.text('tab-1'), findsOneWidget);
    });
  });

  group('AppTabStack 懒激活保活页签容器', () {
    testWidgets('懒构建面板、往返切换零重建且完整保留滚动位置与后台 Ticker 暂停', (
      tester,
    ) async {
      var tab = 0;
      late StateSetter update;
      final counts = <int, int>{};
      final scroll0 = ScrollController();
      addTearDown(scroll0.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return AppTabStack(
                  axis: Axis.vertical,
                  index: tab,
                  itemCount: 3,
                  itemBuilder: (_, index) => _TrackedBranchPage(
                    tag: 'pane-$index',
                    controller: index == 0 ? scroll0 : null,
                    onInit: () => counts[index] = (counts[index] ?? 0) + 1,
                  ),
                );
              },
            ),
          ),
        ),
      );

      // 初始只构建 0 号面板。
      expect(counts, {0: 1});
      scroll0.jumpTo(144);
      await tester.pump();
      expect(scroll0.offset, 144);

      // 切到 2 号面板（1 号从未访问，不得提前构建）。
      update(() => tab = 2);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byKey(const ValueKey('branch-box-pane-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('branch-box-pane-2')), findsOneWidget);

      await tester.pumpAndSettle();
      expect(counts, {0: 1, 2: 1});
      final hiddenPane0 = find.byKey(
        const ValueKey('branch-box-pane-0'),
        skipOffstage: false,
      );
      expect(find.byKey(const ValueKey('branch-box-pane-0')), findsNothing);
      expect(TickerMode.valuesOf(tester.element(hiddenPane0)).enabled, isFalse);

      // 切回 0 号面板：未重建且滚动位置完好无损。
      update(() => tab = 0);
      await tester.pumpAndSettle();
      expect(counts, {0: 1, 2: 1});
      expect(scroll0.offset, 144);
    });
  });
}
