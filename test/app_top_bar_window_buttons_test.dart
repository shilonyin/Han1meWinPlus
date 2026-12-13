// 回归测试：页面自己的顶栏（AppTopBar）右上角的按钮，不能被窗口按钮压住。
//
// 窗口按钮带 64 高、贴右上、浮在所有内容之上，每个按钮有 46×64 的命中区域。
// AppTopBar 只让出顶部 28，它的右侧操作按钮落在 y32~80、贴着右边缘 —— 正好叠在
// 「关闭」键底下：点投屏页的「断开投屏」，接走点击的是关闭。
//
// 这里守住：窗口按钮露出来时，顶栏右侧的按钮排在窗口按钮左边，点它触发的是它自己；
// 窗口按钮不在时（系统标题栏、阅读器里收起了按钮），按钮照常贴右。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/core/window_chrome.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';
import 'package:han1me_win_plus/src/features/shared/app_top_bar.dart';
import 'package:han1me_win_plus/src/features/window/app_title_bar.dart';
import 'package:material_symbols_icons/symbols.dart';

const _managerChannel = MethodChannel('window_manager');

const _actionIcon = Symbols.cast_connected_rounded;

/// 固定返回一份设置的替身：不读盘、不碰网络。
class _StubSettings extends SettingsController {
  _StubSettings({required this.useSystemTitleBar});
  final bool useSystemTitleBar;

  @override
  Future<AppSettings> build() async =>
      AppSettings(useSystemTitleBar: useSystemTitleBar);
}

/// 复刻投屏页那种「自带顶栏、右侧一个操作按钮」的页面，套在窗口外壳里。
Widget _host({bool useSystemTitleBar = false, VoidCallback? onAction}) =>
    ProviderScope(
      overrides: [
        settingsProvider.overrideWith(
          () => _StubSettings(useSystemTitleBar: useSystemTitleBar),
        ),
      ],
      child: MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) =>
            AppWindowFrame(child: child ?? const SizedBox()),
        home: Scaffold(
          appBar: AppTopBar(
            title: const Text('投屏'),
            actions: [
              IconButton(icon: const Icon(_actionIcon), onPressed: onAction),
            ],
          ),
          body: const SizedBox.expand(),
        ),
      ),
    );

Finder get _actionButton => find.ancestor(
  of: find.byIcon(_actionIcon),
  matching: find.byType(IconButton),
);

void main() {
  late List<String> windowCommands;

  setUp(() {
    windowCommands = [];
    WindowChrome.visible.value = true;
    WindowChrome.windowButtonsVisible.value = true;
    WindowChrome.pipMode.value = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_managerChannel, (call) async {
          windowCommands.add(call.method);
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_managerChannel, null);
  });

  Future<void> useViewport(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  testWidgets('窗口按钮露着时：顶栏的按钮排在窗口按钮左边，点它触发的是按钮自己', (tester) async {
    await useViewport(tester, WindowChrome.minimumClientSize);
    var actionTaps = 0;
    await tester.pumpWidget(_host(onAction: () => actionTaps++));
    await tester.pump();

    final buttons = tester.getRect(find.byType(WindowTitleControls));
    final action = tester.getRect(_actionButton);
    expect(
      action.overlaps(buttons),
      isFalse,
      reason: '顶栏的按钮与窗口按钮重叠，点它点到的是最小化 / 最大化 / 关闭：'
          '按钮 $action，窗口按钮 $buttons',
    );

    await tester.tap(find.byIcon(_actionIcon));
    await tester.pump();
    expect(actionTaps, 1, reason: '点击要落到顶栏的按钮上');
    expect(
      windowCommands.where((m) => m == 'close' || m == 'minimize' || m == 'maximize'),
      isEmpty,
      reason: '不能连带触发窗口按钮',
    );
  });

  testWidgets('系统标题栏模式下没有窗口按钮：顶栏的按钮照常贴右', (tester) async {
    await useViewport(tester, WindowChrome.minimumClientSize);
    await tester.pumpWidget(_host(useSystemTitleBar: true));
    await tester.pump();

    expect(find.byType(WindowTitleControls), findsNothing);
    final action = tester.getRect(_actionButton);
    expect(
      WindowChrome.minimumClientSize.width - action.right,
      lessThan(16),
      reason: '右上角没有窗口按钮时，按钮不该平白让出一段',
    );
  });

  testWidgets('阅读器收起窗口按钮后：顶栏的按钮回到右边缘', (tester) async {
    await useViewport(tester, WindowChrome.minimumClientSize);
    await tester.pumpWidget(_host());
    await tester.pump();
    final withButtons = tester.getRect(_actionButton);

    WindowChrome.windowButtonsVisible.value = false;
    addTearDown(() => WindowChrome.windowButtonsVisible.value = true);
    await tester.pump();

    expect(find.byType(WindowTitleControls), findsNothing);
    final action = tester.getRect(_actionButton);
    expect(
      action.right,
      greaterThan(withButtons.right),
      reason: '窗口按钮收起后，按钮要跟着回到右边',
    );
    expect(WindowChrome.minimumClientSize.width - action.right, lessThan(16));
  });
}
