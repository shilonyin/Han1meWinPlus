// 回归测试：顶部拖拽带（DragBand）拖窗口、双击最大化，但不抢、也不误判带子里控件的点击。
//
// 用户报过「按钮每次都要点几次才生效」：带子原来用 GestureDetector，它的 pan 识别器
// 鼠标移动 1px 就赢，下面控件的 tap 被判 rejected；onDoubleTap 还会把每一次单击扣 300ms。
// 现在带子用 Listener 自己判定，这里守住三件事：
//  1. 带子里的控件照常响应点击，带子不把它们的点击算进去——否则快速连点两个导航项
//     会被判成双击，窗口突然最大化。
//  2. 空白处的拖动、双击照常生效。
//  3. 双击要两次都落在同一处、间隔在时限内；超时或点在控件上都会打断，重新起算。
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/drag_band.dart';

const _managerChannel = MethodChannel('window_manager');

const _button = Key('band-button');
const _bandHeight = 64.0;

/// 带子右半边的空白处，离左边的按钮很远。
const _onBlank = Offset(600, 32);

/// 一条带子：左边一个按钮，其余是空白。
Widget _host({
  required VoidCallback onButtonTap,
  required VoidCallback onDoubleTap,
}) => MaterialApp(
  home: Scaffold(
    body: Align(
      alignment: Alignment.topCenter,
      child: DragBand(
        height: _bandHeight,
        onDoubleTap: onDoubleTap,
        child: Row(
          children: [
            // 结构照着顶栏的导航项：事件落在最里面的文字上，响应点击的在上面几层。
            MouseRegion(
              key: _button,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onButtonTap,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Text('导航项'),
                ),
              ),
            ),
            const Expanded(child: Text('空白')),
          ],
        ),
      ),
    ),
  ),
);

/// 在 [location] 按下、在 [at] 过了 [hold] 之后松开。事件时间戳要显式给：
/// 假时钟推不动指针事件自带的那个时钟。
Future<void> _click(
  WidgetTester tester,
  Offset location, {
  required Duration at,
}) async {
  final gesture = await tester.createGesture();
  await gesture.down(location, timeStamp: at);
  await gesture.up(timeStamp: at + const Duration(milliseconds: 40));
}

void main() {
  const tapDuration = Duration(milliseconds: 40);

  late int buttonTaps;
  late int doubleTaps;
  late List<String> managerCalls;

  setUp(() {
    buttonTaps = 0;
    doubleTaps = 0;
    managerCalls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_managerChannel, (call) async {
      if (call.method == 'startDragging') managerCalls.add(call.method);
      // 插件在 Windows 上开始拖动前会先问是不是全屏。
      if (call.method == 'isFullScreen') return false;
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_managerChannel, null);
  });

  Future<void> pumpBand(WidgetTester tester) async {
    await tester.pumpWidget(
      _host(
        onButtonTap: () => buttonTaps++,
        onDoubleTap: () => doubleTaps++,
      ),
    );
    await tester.pump();
  }

  testWidgets('快速连点带子里的按钮两次：按钮响应两次，不算双击', (tester) async {
    await pumpBand(tester);
    await tester.tap(find.byKey(_button));
    await tester.pump();
    await tester.tap(find.byKey(_button));
    await tester.pump();

    expect(buttonTaps, 2, reason: '按钮要照常响应点击');
    expect(doubleTaps, 0, reason: '连点两个导航项不该让窗口最大化');
  });

  testWidgets('空白处双击（同一处、间隔在时限内）触发一次', (tester) async {
    await pumpBand(tester);
    await _click(tester, _onBlank, at: Duration.zero);
    await _click(tester, _onBlank, at: tapDuration + const Duration(milliseconds: 100));
    expect(doubleTaps, 1);
  });

  testWidgets('两次点得相隔太远不算双击', (tester) async {
    await pumpBand(tester);
    await _click(tester, _onBlank, at: Duration.zero);
    await _click(
      tester,
      _onBlank + const Offset(kDoubleTapSlop + 1, 0),
      at: tapDuration + const Duration(milliseconds: 100),
    );
    expect(doubleTaps, 0);
  });

  testWidgets('间隔超过时限不算双击，后一击重新起算', (tester) async {
    await pumpBand(tester);
    await _click(tester, _onBlank, at: Duration.zero);
    await _click(
      tester,
      _onBlank,
      at: tapDuration + kDoubleTapTimeout + const Duration(milliseconds: 1),
    );
    expect(doubleTaps, 0, reason: '隔了超过双击时限');

    await _click(
      tester,
      _onBlank,
      at: tapDuration * 2 + kDoubleTapTimeout + const Duration(milliseconds: 100),
    );
    expect(doubleTaps, 1, reason: '超时之后的那一击是新的一次点击');
  });

  testWidgets('点在控件上会打断双击：空白、按钮、空白 不算双击', (tester) async {
    await pumpBand(tester);
    await _click(tester, _onBlank, at: Duration.zero);
    await tester.tap(find.byKey(_button));
    await _click(tester, _onBlank, at: tapDuration * 2 + const Duration(milliseconds: 80));

    expect(doubleTaps, 0, reason: '中间那次点的是按钮');
  });

  testWidgets('浮层下的输入框可双击选词、拖选，旁边空白仍能拖窗口', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Stack(
          children: [
            const WindowDragExclusion(
              child: SizedBox(width: 240, child: TextField()),
            ),
            DragBand(
              height: _bandHeight,
              onDoubleTap: () => doubleTaps++,
              child: const SizedBox.expand(),
            ),
          ],
        ),
      ),
    ));
    const point = Offset(60, 20);
    await _click(tester, point, at: Duration.zero);
    await _click(tester, point, at: const Duration(milliseconds: 100));
    await tester.dragFrom(point, const Offset(80, 0));
    await tester.pump();
    expect(doubleTaps, 0);
    expect(managerCalls, isEmpty);
    await tester.dragFrom(const Offset(320, 20), const Offset(60, 0));
    await tester.pump();
    expect(managerCalls, ['startDragging']);
  });

  testWidgets('标题栏覆盖在导航项上时，排除区单击不被拖拽带吞掉', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              WindowDragExclusion(
                child: SizedBox(
                  height: _bandHeight,
                  child: TextButton(
                    onPressed: () => taps++,
                    child: const Text('顶部导航'),
                  ),
                ),
              ),
              const DragBand(
                height: _bandHeight,
                child: SizedBox.expand(),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('顶部导航'));
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets('空白处拖过阈值就拖窗口，拖过之后松手不算点击', (tester) async {
    await pumpBand(tester);
    final gesture = await tester.createGesture();
    await gesture.down(_onBlank, timeStamp: Duration.zero);
    // 没过阈值的抖动不算拖。
    await gesture.moveTo(
      _onBlank + const Offset(2, 0),
      timeStamp: const Duration(milliseconds: 10),
    );
    await tester.pump();
    expect(managerCalls, isEmpty, reason: '手抖不该开始拖窗口');

    await gesture.moveTo(
      _onBlank + const Offset(12, 0),
      timeStamp: const Duration(milliseconds: 20),
    );
    await tester.pump();
    expect(managerCalls, ['startDragging']);

    await gesture.up(timeStamp: const Duration(milliseconds: 30));
    await _click(tester, _onBlank, at: const Duration(milliseconds: 80));
    expect(doubleTaps, 0, reason: '拖动之后紧跟着的一击不该凑成双击');
  });
}
