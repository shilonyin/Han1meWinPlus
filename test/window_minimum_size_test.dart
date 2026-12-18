// 回归测试：窗口最小尺寸在正常态生效、在小窗态解除。
//
// 下限由 runner 登记（`han1me/window` 的 setMinimumSize，见 WindowChrome.setMinimumSize），
// 而 WM_GETMINMAXINFO 会把 SetWindowPos 的结果夹回下限。所以进小窗必须**先解除再缩**
// （顺序反了小窗就缩不进去：画中画曾经要 380×240、回来的是当时的下限尺寸）；
// 出小窗则要**先还原再收回下限**，否则窗口会先被下限顶到最小尺寸、再跳到原尺寸。
// 这里把各条通道上与尺寸有关的调用按发生顺序记下来，钉住这个先后。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/core/play_window_title_target.dart';
import 'package:han1me_win_plus/src/core/window_chrome.dart';
import 'package:han1me_win_plus/src/features/video/floating_player.dart';
import 'package:han1me_win_plus/src/features/window/play_window_title_bar.dart';
import 'package:material_symbols_icons/symbols.dart';

const _runnerChannel = MethodChannel('han1me/window');
const _managerChannel = MethodChannel('window_manager');
const _screenChannel = MethodChannel(
  'dev.leanflutter.plugins/screen_retriever',
);

/// 进入小窗前的窗口，也是退出时要还原成的样子。
const _windowBounds = {'x': 100.0, 'y': 80.0, 'width': 1180.0, 'height': 760.0};

/// 一块 1920×1080、扣掉任务栏剩 1040 高的屏幕。
const _display = {
  'id': '0',
  'size': {'width': 1920.0, 'height': 1080.0},
  'visiblePosition': {'dx': 0.0, 'dy': 0.0},
  'visibleSize': {'width': 1920.0, 'height': 1040.0},
};

/// 一条改窗口尺寸的调用：runner 的下限，或 window_manager 的缩放。
typedef _SizeCall = ({String method, double width, double height});

const _floorReleased = (method: 'setMinimumSize', width: 0.0, height: 0.0);

/// 回到正常态时下发的那一次：数值取 [WindowChrome.minimumClientSize]，不在这里写死。
_SizeCall get _floorApplied => (
  method: 'setMinimumSize',
  width: WindowChrome.minimumClientSize.width,
  height: WindowChrome.minimumClientSize.height,
);

class _SizeCalls {
  final lines = <_SizeCall>[];
  bool maximized = false;
  bool pinned = false;
  final positions = <Offset>[];
}

Future<Object?> _onRunner(_SizeCalls calls, MethodCall call) async {
  if (call.method != 'setMinimumSize') return null;
  final args = call.arguments as Map<Object?, Object?>;
  calls.lines.add((
    method: call.method,
    width: args['width']! as double,
    height: args['height']! as double,
  ));
  return null;
}

Future<Object?> _onManager(_SizeCalls calls, MethodCall call) async {
  if (call.method == 'getBounds') return _windowBounds;
  if (call.method == 'isMaximized') return calls.maximized;
  if (call.method == 'isAlwaysOnTop') return calls.pinned;
  if (call.method == 'unmaximize') calls.maximized = false;
  if (call.method == 'maximize') calls.maximized = true;
  if (call.method == 'setAlwaysOnTop') {
    calls.pinned = (call.arguments as Map)['isAlwaysOnTop'] as bool;
  }
  final args = call.arguments;
  // 只改位置的调用（居中）不带尺寸，不算一次缩放。
  if (call.method == 'setBounds' && args is Map && args['width'] != null) {
    if (args['x'] != null && args['y'] != null) {
      calls.positions.add(Offset(args['x'] as double, args['y'] as double));
    }
    calls.lines.add((
      method: 'setBounds',
      width: args['width']! as double,
      height: args['height']! as double,
    ));
  }
  return null;
}

Future<Object?> _onScreen(MethodCall call) async => switch (call.method) {
  'getCursorScreenPoint' => {'dx': 640.0, 'dy': 360.0},
  'getPrimaryDisplay' => _display,
  'getAllDisplays' => {
    'displays': [_display],
  },
  _ => null,
};

void _mock(_SizeCalls calls) {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    _runnerChannel,
    (call) => _onRunner(calls, call),
  );
  messenger.setMockMethodCallHandler(
    _managerChannel,
    (call) => _onManager(calls, call),
  );
  messenger.setMockMethodCallHandler(_screenChannel, _onScreen);
  addTearDown(() {
    messenger.setMockMethodCallHandler(_runnerChannel, null);
    messenger.setMockMethodCallHandler(_managerChannel, null);
    messenger.setMockMethodCallHandler(_screenChannel, null);
  });
}

/// 只看 [expected] 里列到的调用时，实际顺序必须与列表一致（缺一条或先后颠倒都不行）。
void _expectOrder(_SizeCalls calls, List<_SizeCall> expected) {
  expect(
    calls.lines.where(expected.contains).toList(),
    expected,
    reason: '实际调用：${calls.lines}',
  );
}

Widget _titleBar() => MaterialApp(
  locale: const Locale('zh'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(
    body: Column(
      children: [
        PlayWindowTitleBar(onHome: () {}),
        const Expanded(child: ColoredBox(color: Colors.black)),
      ],
    ),
  ),
);

/// 点一下画中画按钮，并等那条改窗口的 await 链跑完。
Future<void> _togglePip(WidgetTester tester) async {
  await tester.tap(find.byIcon(Symbols.branding_watermark_rounded));
  for (var i = 0; i < 10; i++) {
    await tester.pump();
  }
}

void main() {
  testWidgets('正常态的下限就是 minimumClientSize，解除时发 0', (tester) async {
    final calls = _SizeCalls();
    _mock(calls);

    await WindowChrome.applyMinimumSize();
    await WindowChrome.releaseMinimumSize();

    _expectOrder(calls, [_floorApplied, _floorReleased]);
  });

  testWidgets('进迷你窗口先解除下限再缩，退出先还原再收回下限', (tester) async {
    final calls = _SizeCalls();
    _mock(calls);
    addTearDown(() {
      floatingMiniMode.value = false;
      pendingAutoPlayId.value = null;
    });

    await enterMiniWindow();
    await exitMiniWindow();

    _expectOrder(calls, [
      _floorReleased,
      (method: 'setBounds', width: 480.0, height: 270.0),
      (method: 'setBounds', width: 1180.0, height: 760.0),
      _floorApplied,
    ]);
  });

  testWidgets('快速进出小窗保留原位置和最大化、置顶状态，不另开播放路由', (tester) async {
    final calls = _SizeCalls()
      ..maximized = true
      ..pinned = true;
    _mock(calls);
    await Future.wait([enterMiniWindow(), enterMiniWindow(), exitMiniWindow()]);
    expect(calls.maximized, isTrue);
    expect(calls.pinned, isTrue);
    expect(calls.positions, hasLength(2));
    expect(calls.positions.last, const Offset(100, 80));
    expect(floatingMiniMode.value, isFalse);
    expect(pendingAutoPlayId.value, isNull);
  });

  testWidgets('进画中画先解除下限再缩，退出先还原再收回下限', (tester) async {
    final calls = _SizeCalls();
    _mock(calls);
    addTearDown(() => WindowChrome.pipMode.value = false);
    await tester.pumpWidget(_titleBar());
    await tester.pump();

    await _togglePip(tester);
    expect(WindowChrome.pipMode.value, isTrue, reason: '点一下进入画中画');
    await _togglePip(tester);
    expect(WindowChrome.pipMode.value, isFalse, reason: '再点一下退出');

    _expectOrder(calls, [
      _floorReleased,
      (method: 'setBounds', width: 380.0, height: 240.0),
      (method: 'setBounds', width: 1180.0, height: 760.0),
      _floorApplied,
    ]);
  });

  test('runner 在转给插件之前写下限，并注册了 setMinimumSize 通道', () {
    // Dart 侧只走 runner 的通道。升级 Flutter 时 runner 若被模板覆盖，通道一断
    // Dart 会静默退回插件实现（口径是外框、不跟随 DPI），表现只剩「下限不太对」，
    // 很难联想到原因，所以钉在这里。
    final source = File('windows/runner/main.cpp').readAsStringSync();
    expect(
      source,
      contains('"setMinimumSize"'),
      reason: 'main.cpp 缺少 setMinimumSize 通道，可能被 Flutter 模板覆盖了',
    );
    expect(
      RegExp(
        r'message == WM_GETMINMAXINFO[\s\S]{0,600}?MinimumTrackSize\(window\)',
      ).hasMatch(source),
      isTrue,
      reason: 'WM_GETMINMAXINFO 里必须先算下限再转给插件，否则下限不生效',
    );
  });

  // 让 PlayWindowTitleTarget 在每条测试前后都是干净的（标题栏会读它）。
  setUp(PlayWindowTitleTarget.reset);
  tearDown(PlayWindowTitleTarget.reset);
}
