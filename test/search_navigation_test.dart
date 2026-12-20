import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_router.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/app_motion.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/core/window_chrome.dart';
import 'package:han1me_win_plus/src/data/assets/search_option_catalog.dart';
import 'package:han1me_win_plus/src/data/local/download_repository.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_api.dart'
    show SearchResult;
import 'package:han1me_win_plus/src/domain/models/account.dart';
import 'package:han1me_win_plus/src/domain/models/search_query.dart';
import 'package:han1me_win_plus/src/features/account/account_controller.dart';
import 'package:han1me_win_plus/src/features/navigation/app_shell.dart';
import 'package:han1me_win_plus/src/features/navigation/exit_coordinator.dart';
import 'package:han1me_win_plus/src/features/navigation/account_avatar_button.dart';
import 'package:han1me_win_plus/src/features/search/search_controller.dart';
import 'package:han1me_win_plus/src/features/search/search_page.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';
import 'package:han1me_win_plus/src/features/shared/app_logo_lockup.dart';
import 'package:han1me_win_plus/src/features/shared/hero_glass_search_field.dart';
import 'package:han1me_win_plus/src/features/shared/underline_tab_strip.dart';
import 'package:han1me_win_plus/src/features/window/app_title_bar.dart';
import 'package:material_symbols_icons/symbols.dart';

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

class _History extends SearchHistoryController {
  @override
  Future<List<SearchQuery>> build() async => const [];

  @override
  Future<void> record(SearchQuery query) async {}
}

void main() {
  late ProviderContainer container;
  late SearchRouteRequest request;
  final field = find.byType(TextField);
  TextField input(WidgetTester tester) => tester.widget<TextField>(field);
  SearchQuery query() => container.read(searchQueryProvider(request));

  Future<void> mountShell(
    WidgetTester tester, {
    Size size = const Size(1277, 800),
    Locale locale = const Locale('zh'),
    double scale = 1,
    bool reduceMotion = false,
    String location = '/',
    Future<SearchResult>? results,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final catalog = (await tester.runAsync(SearchOptionCatalog.load))!;
    container = ProviderContainer(
      overrides: [
        settingsProvider.overrideWith(_Settings.new),
        accountProvider.overrideWith(_Account.new),
        downloadProvider.overrideWith(_Downloads.new),
        searchHistoryProvider.overrideWith(_History.new),
        searchOptionCatalogProvider.overrideWith((ref) async => catalog),
        searchResultsProvider.overrideWith((ref, arg) async {
          ref.watch(searchQueryProvider(arg));
          if (results != null) return results;
          return const SearchResult(items: [], page: 1, totalPages: 1);
        }),
      ],
    );
    addTearDown(container.dispose);
    final rootKey = GlobalKey<NavigatorState>();
    final router = GoRouter(
      navigatorKey: rootKey,
      initialLocation: location,
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, shell) =>
              AppShell(navigationShell: shell, exitCoordinator: AppExitCoordinator()),
          branches: [
            StatefulShellBranch(routes: [
              GoRoute(
                path: '/',
                builder: (context, state) => const Text('源页面'),
                routes: [
                  GoRoute(path: 'search', parentNavigatorKey: rootKey, pageBuilder: searchRouteBuilder),
                ],
              ),
            ]),
            StatefulShellBranch(routes: [
              GoRoute(path: '/cache', builder: (context, state) => const Text('cache')),
            ]),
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
          theme: appTheme(
            null,
            const Color(0xffb3265a),
            brightness: Brightness.light,
          ),
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: reduceMotion),
            child: AppWindowFrame(child: child!),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openSearch(
    WidgetTester tester, {
    Size size = const Size(1277, 800),
    Locale locale = const Locale('zh'),
    double scale = 1,
    Future<SearchResult>? results,
  }) async {
    await mountShell(tester, size: size, locale: locale, scale: scale, results: results);
    final avatar = tester.getRect(find.byType(AccountAvatarButton));
    await tester.tap(find.byIcon(Symbols.search_rounded));
    await tester.pumpAndSettle();
    request = tester.widget<SearchPage>(find.byType(SearchPage)).request;
    expect(tester.getRect(find.byType(AccountAvatarButton)), avatar);
  }

  testWidgets('顶栏展开时右边缘固定，分类与输入框同步入场，返回沿原位收回', (tester) async {
    await mountShell(tester);
    final entry = find.ancestor(of: find.byIcon(Symbols.search_rounded), matching: find.byType(Container)).first;
    final origin = tester.getRect(entry);
    final avatar = tester.getRect(find.byType(AccountAvatarButton));
    final title = find.text('推荐视频');
    final tabs = find.byType(UnderlineTabStrip);
    final top = tester.getTopLeft(find.text('源页面'));
    await tester.tap(entry);
    await tester.pump();
    await tester.pump();
    expect(tester.getRect(field), origin);
    expect(tester.getTopLeft(find.text('源页面')), top);
    final titleStart = tester.getTopLeft(title);
    final tabsStart = tester.getTopLeft(tabs);
    await tester.pump(AppMotion.dialog ~/ 3);
    final middle = tester.getRect(field);
    expect(middle.width, greaterThan(origin.width));
    expect(middle.right, origin.right);
    expect(middle.center.dy, origin.center.dy);
    expect(input(tester).focusNode!.hasFocus, isTrue);
    final avatarNow = find.descendant(of: find.byType(SearchPage), matching: find.byType(AccountAvatarButton));
    expect(tester.getRect(avatarNow), avatar);
    final titleShift = titleStart.dy - tester.getTopLeft(title).dy;
    expect(titleShift, greaterThan(0));
    expect(tabsStart.dy - tester.getTopLeft(tabs).dy, closeTo(titleShift, .01));
    final fade = find.ancestor(of: tabs, matching: find.byType(FadeTransition)).first;
    expect(tester.widget<FadeTransition>(fade).opacity.value, allOf(greaterThan(0), lessThan(1)));
    await tester.pumpAndSettle();
    final end = tester.getRect(field);
    expect(end.width, greaterThan(middle.width));
    expect(end.right, origin.right);
    expect(tester.getTopLeft(title).dy, lessThan(titleStart.dy - titleShift));
    await tester.tap(find.byIcon(Symbols.arrow_back_rounded));
    await tester.pump();
    await tester.pump(AppMotion.standard ~/ 2);
    expect(tester.getRect(field).width, allOf(greaterThan(origin.width), lessThan(end.width)));
    expect(tester.getRect(field).right, origin.right);
    await tester.pumpAndSettle();
    expect(tester.getRect(entry), origin);
    expect(tester.getTopLeft(find.text('源页面')), top);
  });

  testWidgets('展开途中可以输入并立即 Esc 返回原来的分栏', (tester) async {
    await mountShell(tester, location: '/cache');
    await tester.tap(find.byIcon(Symbols.search_rounded));
    await tester.pump();
    await tester.pump(AppMotion.quick);
    expect(input(tester).focusNode!.hasFocus, isTrue);
    final width = tester.getSize(field).width;
    await tester.enterText(field, '山');
    await tester.pump();
    expect(input(tester).controller!.text, '山');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(input(tester).controller!.text, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(tester.getSize(field).width, closeTo(width, 1));
    await tester.pumpAndSettle();
    expect(find.byType(SearchPage), findsNothing);
    expect(find.text('cache'), findsOneWidget);
    expect(find.byType(AppTopNavBar), findsOneWidget);
  });

  testWidgets('从分类顶栏打开再收回，保留原来的 Hero 和未提交文字', (tester) async {
    await mountShell(tester);
    await tester.tap(find.text('里番'));
    await tester.pumpAndSettle();
    final hero = find.byType(HeroGlassSearchField);
    expect(hero, findsOneWidget);
    final category = tester.widget<SearchPage>(find.byType(SearchPage)).request;
    await tester.enterText(find.descendant(of: hero, matching: field), '原来的草稿');
    await tester.tap(find.descendant(
      of: find.byType(AppTopNavBar),
      matching: find.byIcon(Symbols.search_rounded),
    ));
    await tester.pumpAndSettle();
    expect(input(tester).controller!.text, isEmpty);
    expect(find.byType(UnderlineTabStrip), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(hero, findsOneWidget);
    expect(tester.widget<SearchPage>(find.byType(SearchPage)).request, category);
    expect(input(tester).controller!.text, '原来的草稿');
  });

  testWidgets('减少动画时顶栏和内容首帧就位', (tester) async {
    await mountShell(tester, reduceMotion: true);
    await tester.tap(find.byIcon(Symbols.search_rounded));
    await tester.pump();
    await tester.pump();
    final first = tester.getRect(field);
    final tabs = tester.getRect(find.byType(UnderlineTabStrip));
    expect(first.width, greaterThan(AppTopNavBar.searchWidth));
    await tester.pumpAndSettle();
    expect(tester.getRect(field), first);
    expect(tester.getRect(find.byType(UnderlineTabStrip)), tabs);
  });

  testWidgets('点搜索时导航、账号与窗口按钮留在原位，加载和空态共用一个输入框', (tester) async {
    final results = Completer<SearchResult>();
    await openSearch(tester, results: results.future);
    final nav = find.byType(AppTopNavBar);
    expect(nav, findsOneWidget);
    expect(field, findsOneWidget);
    expect(find.descendant(of: nav, matching: field), findsOneWidget);
    expect(input(tester).focusNode!.hasFocus, isTrue);
    expect(
      tester.getCenter(field).dy,
      tester.getCenter(find.byType(WindowTitleControls)).dy,
    );
    for (final label in ['主页', '新番', '里番', '泡面番', '阅读', '签到']) {
      expect(
        find.descendant(of: nav, matching: find.text(label)).hitTestable(),
        findsOneWidget,
      );
    }
    expect(find.byKey(const ValueKey('browse-skeleton')), findsOneWidget);
    final position = tester.getRect(field);
    results.complete(const SearchResult(items: [], page: 1, totalPages: 1));
    await tester.pumpAndSettle();
    expect(tester.getRect(field), position);
    expect(find.text('推荐视频'), findsOneWidget);
    expect(find.text('搜索结果'), findsNothing);
    await tester.tap(find.byIcon(Symbols.download_rounded));
    await tester.pumpAndSettle();
    expect(find.text('cache'), findsOneWidget);
  });

  testWidgets('分类和排序保留输入草稿，更多筛选可单独清除', (tester) async {
    await openSearch(tester);
    final position = tester.getRect(field);
    await tester.enterText(field, '海岸');
    await tester.tap(
      find.descendant(
        of: find.byType(UnderlineTabStrip),
        matching: find.text('里番'),
      ),
    );
    await tester.pumpAndSettle();
    expect(query().genre, '裏番');
    expect(tester.getRect(field), position);
    expect(find.text('最新上市'), findsNothing);
    await tester.tap(find.text('综合排序'));
    await tester.pumpAndSettle();
    expect(find.text('时长最长'), findsOneWidget);
    expect(find.text('本周排行'), findsOneWidget);
    await tester.tap(find.text('最新上传'));
    await tester.pumpAndSettle();
    expect(query().sort, '最新上傳');
    expect(input(tester).controller!.text, '海岸');
    expect(query().text, isEmpty);
    await tester.tap(field);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(query().text, '海岸');
    await tester.tap(find.text('更多筛选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('搜索作者'));
    await tester.pumpAndSettle();
    expect(query().type, 'artist');
    await tester.tap(find.text('更多筛选 · 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除'));
    await tester.pumpAndSettle();
    expect(query(), const SearchQuery(text: '海岸', genre: '裏番', sort: '最新上傳'));
  });

  testWidgets('Esc 先关排序菜单，保留正在编辑的文字和搜索页', (tester) async {
    await openSearch(tester);
    await tester.enterText(field, '草稿');
    await tester.tap(find.text('综合排序'));
    await tester.pumpAndSettle();
    expect(find.text('最新上市'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('最新上市'), findsNothing);
    expect(input(tester).controller!.text, '草稿');
  });

  testWidgets('清除后可继续输入，Ctrl+F 全选，Esc 撤销草稿后再返回', (tester) async {
    await openSearch(tester);
    await tester.enterText(field, '海岸');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('清除'));
    await tester.pumpAndSettle();
    expect(input(tester).focusNode!.hasFocus, isTrue);
    expect(query().text, isEmpty);
    await tester.enterText(field, '北风');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(400, 400), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(input(tester).focusNode!.hasFocus, isFalse);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(input(tester).focusNode!.hasFocus, isTrue);
    expect(
      input(tester).controller!.selection,
      const TextSelection(baseOffset: 0, extentOffset: 2),
    );
    await tester.enterText(field, '新草稿');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(input(tester).controller!.text, '北风');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(SearchPage), findsNothing);
  });

  testWidgets('顶栏空白区域可以拖动窗口，不再整条被排除', (tester) async {
    WindowChrome.visible.value = true;
    WindowChrome.windowButtonsVisible.value = true;
    WindowChrome.pipMode.value = false;
    final calls = <String>[];
    const channel = MethodChannel('window_manager');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'startDragging') calls.add(call.method);
          if (call.method == 'isFullScreen') return false;
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    await mountShell(tester);
    final logo = tester.getRect(find.byType(AppLogoLockup));
    final nav = tester.getRect(find.byType(AppTopNavBar));
    final blank = Offset(logo.right + 10, nav.center.dy);
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.down(blank);
    await gesture.moveBy(const Offset(16, 0));
    await tester.pump();
    await tester.pump();
    expect(calls, ['startDragging'], reason: '顶栏空白处也应属于窗口拖动热区');
    await gesture.up();
  });

  testWidgets('最小窗口放大英文时分类换行，末项能点且选中线跟随', (tester) async {
    await openSearch(
      tester,
      size: WindowChrome.minimumClientSize,
      locale: const Locale('en'),
      scale: 1.4,
    );
    final last = find.text('New Anime Trailer');
    expect(
      tester.getCenter(last).dy,
      greaterThan(tester.getCenter(find.text('All').first).dy),
    );
    expect(last.hitTestable(), findsOneWidget);
    await tester.tap(last);
    await tester.pumpAndSettle();
    expect(query().genre, '新番預告');
    final line = tester.getCenter(find.byKey(UnderlineTabStrip.underlineKey));
    expect(line.dx, closeTo(tester.getCenter(last).dx, 1));
    expect(line.dy, greaterThan(tester.getCenter(last).dy));
    expect(tester.takeException(), isNull);
  });
}
