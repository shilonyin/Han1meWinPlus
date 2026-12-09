import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:han1me_win_plus/src/features/shared/press_scale.dart';

/// 按下与销毁撞在一起时的行为。
///
/// 鼠标按下的同时卡片被滚出列表销毁，指针事件会晚于 `dispose` 到达：
/// 这时 `setState` 抛「Null check operator used on a null value」，
/// `animateWith` 也会碰到已释放的 controller。2026-12-10 的日志里就是这个
/// （`press_scale.dart:76` 的 `setState`）。
///
/// 这个时序靠人工测不出来 —— 要「按下」和「销毁」在同一帧内发生。
void main() {
  /// 读 PressScale 自己那层缩放。
  ///
  /// 按 `transformHitTests == false` 精确挑出它：`ElevatedButton` 内部也有
  /// Transform，用 `.first` 会抓错。读矩阵的 (0,0) 元素而不是
  /// `getMaxScaleOnAxis()` —— 后者会把 perspective 分量算进去，恒返回 1。
  double scaleOf(WidgetTester tester) => tester
      .widgetList<Transform>(
        find.descendant(
          of: find.byType(PressScale),
          matching: find.byType(Transform),
        ),
      )
      .firstWhere((t) => t.transformHitTests == false)
      .transform
      .entry(0, 0);

  testWidgets('按下后立刻销毁：指针事件晚到不抛异常', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: PressScale(
              child: ElevatedButton(onPressed: () {}, child: const Text('按我')),
            ),
          ),
        ),
      ),
    );

    final center = tester.getCenter(find.byType(ElevatedButton));
    final gesture = await tester.startGesture(center);
    await tester.pump();

    // 同一帧内把整棵树换掉：PressScale 被 dispose，但指针事件还挂在
    // GestureBinding 的队列里，抬起时会再派发一次。
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
    );

    await gesture.up();
    await tester.pump();
    await tester.sendEventToBinding(PointerCancelEvent(position: center));
    await tester.pump();

    expect(tester.takeException(), isNull,
        reason: 'dispose 之后到达的指针事件不该让 setState / animateWith 抛异常');
  });

  testWidgets('hover 事件晚于 dispose 也不抛', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: PressScale(
              feedbackRadius: BorderRadius.circular(12),
              child: ElevatedButton(onPressed: () {}, child: const Text('按我')),
            ),
          ),
        ),
      ),
    );

    final center = tester.getCenter(find.byType(ElevatedButton));
    await tester.sendEventToBinding(PointerHoverEvent(position: center));
    await tester.pump();

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
    );

    // 移出事件晚到。
    await tester.sendEventToBinding(
      PointerHoverEvent(position: const Offset(9999, 9999)),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
  });

  testWidgets('mounted 检查没有把正常路径弄坏：按下仍缩到 .96', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: PressScale(
              child: ElevatedButton(onPressed: () {}, child: const Text('按我')),
            ),
          ),
        ),
      ),
    );

    expect(scaleOf(tester), 1);

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(ElevatedButton)),
    );
    await tester.pumpAndSettle();
    expect(scaleOf(tester), 0.96, reason: '按下应当缩到 .96');

    await gesture.up();
    await tester.pumpAndSettle();
    expect(scaleOf(tester), 1, reason: '抬起回到 1');
    expect(tester.takeException(), isNull);
  });
}
