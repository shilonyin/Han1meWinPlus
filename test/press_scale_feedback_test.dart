import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/app_radius.dart';
import 'package:han1me_win_plus/src/features/shared/press_scale.dart';

void main() {
  testWidgets('首次鼠标按下跨帧再松开，每次只触发一次按钮', (tester) async {
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: PressScale(
          child: TextButton(onPressed: () => calls++, child: const Text('关闭')),
        ),
      ),
    ));

    final button = find.byType(TextButton);
    for (var click = 1; click <= 2; click++) {
      final mouse = await tester.startGesture(
        tester.getCenter(button),
        kind: PointerDeviceKind.mouse,
      );
      // tester.tap 会在同一帧发完两条事件，漏掉按住期间的首次重建。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(calls, click - 1);
      await mouse.up();
      await tester.pumpAndSettle();
      expect(calls, click, reason: '第 $click 次松开应执行回调');
    }
  });

  testWidgets('PressScale hover 提亮、按下压暗', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: PressScale(
            feedbackRadius: AppRadius.all(AppRadius.md),
            child: GestureDetector(
              onTap: () {},
              child: const SizedBox(width: 120, height: 80),
            ),
          ),
        ),
      ),
    ));

    // 颜色层是 PressScale 子树里唯一的 ColoredBox，只画不接事件。
    Color overlay() => tester
        .widgetList<ColoredBox>(
          find.descendant(
            of: find.byType(PressScale),
            matching: find.byType(ColoredBox),
          ),
        )
        .first
        .color;

    expect(overlay(), Colors.transparent);
    // 初始未交互时使用常量透明层，不创建 TweenAnimationBuilder 与 AnimatedBuilder。
    expect(
      find.descendant(
        of: find.byType(PressScale),
        matching: find.byType(TweenAnimationBuilder<Color?>),
      ),
      findsNothing,
    );

    final center = tester.getCenter(find.byType(PressScale));
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: center);
    await gesture.moveTo(center);
    await tester.pumpAndSettle();
    expect(overlay(), Colors.white.withValues(alpha: .10));

    // 直接触发 Listener 回调：测试手势的 down 不进入这个自定义命中链，
    // 这里验证的是「按下状态 → 压暗」这一转换本身。
    final listener = tester.widget<Listener>(
      find.descendant(
        of: find.byType(PressScale),
        matching: find.byType(Listener),
      ).first,
    );
    listener.onPointerDown!(PointerDownEvent());
    await tester.pumpAndSettle();
    expect(overlay(), Colors.black.withValues(alpha: .14));

    listener.onPointerUp!(PointerUpEvent());
    await tester.pumpAndSettle();
  });
}
