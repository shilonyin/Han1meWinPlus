import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/startup_effects.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/core/window_chrome.dart';
import 'package:han1me_win_plus/src/features/navigation/exit_coordinator.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';

class _StubSettingsController extends SettingsController {
  @override
  Future<AppSettings> build() async => const AppSettings(
    autoUpdate: false,
    globalHotkeysEnabled: false,
    dlnaReceiverEnabled: false,
    notificationsEnabled: false,
  );
}

class _SpyExitCoordinator extends AppExitCoordinator {
  int confirmCalls = 0;

  @override
  Future<bool> confirmExit(BuildContext context) async {
    confirmCalls++;
    return false;
  }
}

void main() {
  const wmChannel = MethodChannel('window_manager');

  tearDown(() {
    WindowChrome.resetClosingAfterSavingForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(wmChannel, null);
  });

  testWidgets('自动更新与托盘静默关窗直接放行退出，不触发退出确认弹窗', (tester) async {
    final wmCalls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(wmChannel, (call) async {
          wmCalls.add(call.method);
          return null;
        });

    final navKey = GlobalKey<NavigatorState>();
    final router = GoRouter(
      navigatorKey: navKey,
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const Scaffold(body: Text('home')),
        ),
      ],
    );
    addTearDown(router.dispose);
    final coordinator = _SpyExitCoordinator();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith(_StubSettingsController.new),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => AppStartupEffects(
            navigatorKey: navKey,
            router: router,
            exitCoordinator: coordinator,
            child: child!,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. 普通关闭窗口：仍需经由退出确认协调器，用户取消时返回 cancel。
    expect(WindowChrome.isClosingAfterSaving, isFalse);
    final normalExit = await tester.binding.handleRequestAppExit();
    expect(normalExit, AppExitResponse.cancel);
    expect(coordinator.confirmCalls, 1);

    // 2. 经由 WindowChrome.closeAfterSaving()：标记已确认静默关窗，主窗口直接放行退出。
    await WindowChrome.closeAfterSaving();
    expect(WindowChrome.isClosingAfterSaving, isTrue);
    expect(wmCalls, containsAllInOrder(['setPreventClose', 'close']));

    final silentExit = await tester.binding.handleRequestAppExit();
    expect(silentExit, AppExitResponse.exit);
    expect(coordinator.confirmCalls, 1);
  });

  test('WindowChrome.closeAfterSaving 失败时复位静默关窗标记', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(wmChannel, (call) async {
          if (call.method == 'close') {
            throw PlatformException(code: 'busy', message: 'cannot close');
          }
          return null;
        });

    await expectLater(
      WindowChrome.closeAfterSaving(),
      throwsA(isA<PlatformException>()),
    );
    expect(WindowChrome.isClosingAfterSaving, isFalse);
  });
}
