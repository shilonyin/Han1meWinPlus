import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/floating_toolbar.dart';

void main() {
  testWidgets('工具栏未滚动直接离页时能释放控制器', (tester) async {
    final state = M3EFloatingToolbarState();
    addTearDown(state.dispose);
    await tester.pumpWidget(MaterialApp(
      home: M3EFloatingToolbarScrollWrapper(
        behavior: M3EFloatingToolbarScrollBehavior.exitAlways(
          exitDirection: M3EFloatingToolbarExitDirection.end,
          state: state,
        ),
        child: const SizedBox.shrink(),
      ),
    ));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets('工具栏可重复回弹，滚动打断和中途离页均释放一次', (tester) async {
    final state = M3EFloatingToolbarState()..offsetLimit = -144;
    final behavior = M3EFloatingToolbarScrollBehavior.exitAlways(
      exitDirection: M3EFloatingToolbarExitDirection.end,
      state: state,
    );
    final key = GlobalKey();
    await tester.pumpWidget(MaterialApp(
      home: M3EFloatingToolbarScrollWrapper(behavior: behavior, child: SizedBox(key: key)),
    ));
    final context = key.currentContext!;
    final metrics = FixedScrollMetrics(
      minScrollExtent: 0, maxScrollExtent: 1000, pixels: 10,
      viewportDimension: 600, axisDirection: AxisDirection.down, devicePixelRatio: 1,
    );
    void scroll(double delta) {
      ScrollStartNotification(metrics: metrics, context: context).dispatch(context);
      ScrollUpdateNotification(metrics: metrics, context: context, scrollDelta: delta).dispatch(context);
      ScrollEndNotification(metrics: metrics, context: context).dispatch(context);
    }

    scroll(30);
    await tester.pumpAndSettle();
    expect(state.offset, 0);
    scroll(100);
    await tester.pumpAndSettle();
    expect(state.offset, -144);
    scroll(-100);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    scroll(10);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    state.dispose();
  });
}
