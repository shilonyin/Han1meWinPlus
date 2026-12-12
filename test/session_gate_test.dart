// 回归测试：登录页「先清 WebView 里的本站会话，再建网页」。
//
// 用户报的问题是「已登录时添加其他账号，下方验证区显示的是网页内容」。修法是在建网页
// 之前清掉 WebView 侧的本站会话。但第一版用 `FutureBuilder` 实现，`async` 函数每次返回的
// 都是**新的** Future 对象，`FutureBuilder` 靠 `identical` 判断 future 变没变，看到「变了」
// 就重新订阅，完成后再 `setState` —— 于是 rebuild → 新 Future → 再订阅 → 无限循环。
//
// 实测后果：每 40~55ms 建一次网页，两分钟建了 2450 次，验证窗永远加载不出来，
// 用户看到的是「人机验证加载超时」。
//
// 这里的测试钉住两件事：清场只发一次、里面的东西只建一次。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/features/account/session_gate.dart';

void main() {
  group('SessionGate：清完场才建里面的东西', () {
    testWidgets('清场没跑完时不建里面的东西', (tester) async {
      final completer = Completer<void>();
      var built = 0;

      await tester.pumpWidget(MaterialApp(
        home: SessionGate(
          attempt: 0,
          clear: () => completer.future,
          builder: () {
            built++;
            return const Text('网页');
          },
        ),
      ));

      expect(built, 0, reason: '清场还没跑完，不能建网页');
      expect(find.text('网页'), findsNothing);
    });

    testWidgets('清场跑完后建一次，反复 rebuild 也不再清、不再建（核心回归）', (tester) async {
      var cleared = 0;
      var built = 0;

      await tester.pumpWidget(MaterialApp(
        home: SessionGate(
          attempt: 0,
          clear: () async => cleared++,
          builder: () {
            built++;
            return const Text('网页');
          },
        ),
      ));
      await tester.pumpAndSettle();

      expect(cleared, 1, reason: '清场只发一次');
      expect(built, 1, reason: '网页只建一次');
      expect(find.text('网页'), findsOneWidget);

      // 外面重建十次：不该再清场，也不该再重建网页。
      // 这正是 `FutureBuilder` 版本无限循环的地方 —— 每帧都拿到一个新 Future。
      for (var i = 0; i < 10; i++) {
        await tester.pumpWidget(MaterialApp(
          home: SessionGate(
            attempt: 0,
            clear: () async => cleared++,
            builder: () {
              built++;
              return const Text('网页');
            },
          ),
        ));
        await tester.pumpAndSettle();
      }

      expect(cleared, 1, reason: 'rebuild 不能重新清场');
      expect(built, 1, reason: 'rebuild 不能重建网页');
    });

    testWidgets('清场抛异常也照常建里面的东西', (tester) async {
      var built = 0;

      await tester.pumpWidget(MaterialApp(
        home: SessionGate(
          attempt: 0,
          clear: () async => throw StateError('清不掉'),
          builder: () {
            built++;
            return const Text('网页');
          },
        ),
      ));
      await tester.pumpAndSettle();

      expect(built, 1, reason: '清不掉只是回到旧行为，不能把用户堵死在空白上');
      expect(find.text('网页'), findsOneWidget);
    });

    testWidgets('attempt 变了：重新清场，并重建里面的东西', (tester) async {
      var cleared = 0;
      var built = 0;

      Widget gate(int attempt) => MaterialApp(
            home: SessionGate(
              attempt: attempt,
              clear: () async => cleared++,
              builder: () {
                built++;
                return const Text('网页');
              },
            ),
          );

      await tester.pumpWidget(gate(0));
      await tester.pumpAndSettle();
      expect(cleared, 1);
      expect(built, 1);

      // 重试：换了一块新网页，会话要重新清，否则新网页还带着旧会话。
      await tester.pumpWidget(gate(1));
      expect(built, 1, reason: '新的尝试要先清场，这一帧不建网页');
      await tester.pumpAndSettle();

      expect(cleared, 2, reason: '重试要重新清场');
      expect(built, 2, reason: '重试要重建网页');
    });

    testWidgets('清场还没跑完就换了 attempt：旧那一趟的结果不算数', (tester) async {
      final first = Completer<void>();
      var cleared = 0;
      var built = 0;

      Widget gate(int attempt, Future<void> Function() clear) => MaterialApp(
            home: SessionGate(
              attempt: attempt,
              clear: clear,
              builder: () {
                built++;
                return const Text('网页');
              },
            ),
          );

      await tester.pumpWidget(gate(0, () {
        cleared++;
        return first.future;
      }));
      expect(built, 0);

      // 第一次的清场还挂着，用户已经点了重试。
      await tester.pumpWidget(gate(1, () async => cleared++));
      await tester.pumpAndSettle();
      expect(cleared, 2);
      expect(built, 1, reason: '第二次清完了，建网页');

      // 第一次的清场这时才回来：它不该再触发一次重建。
      first.complete();
      await tester.pumpAndSettle();
      expect(built, 1, reason: '过期的那一趟不该再建一次');
    });
  });
}
