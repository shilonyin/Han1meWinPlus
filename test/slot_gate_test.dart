import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:han1me_win_plus/src/core/request_priority.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_api.dart';

/// 详情页并发闸门的契约。
///
/// 这次改动是为了「鼠标划过卡片触发的预览请求不该堵住用户真正点进去的那一个」。
/// 闸门本身要是错了，两条通道会串在一起或者名额泄漏（一个请求卡住，后面全堵死）。
void main() {
  group('RequestSlotGate', () {
    test('并发不超过上限', () async {
      final gate = Han1meApi.debugSlotGate(2);
      var active = 0;
      var peak = 0;
      final releases = <Completer<void>>[];

      final futures = List.generate(6, (_) {
        final release = Completer<void>();
        releases.add(release);
        return gate.run(() async {
          active++;
          if (active > peak) peak = active;
          await release.future;
          active--;
          return 0;
        });
      });

      // 让出微任务，让先到的两个真正进入临界区。
      await Future<void>.delayed(Duration.zero);
      expect(peak, 2, reason: '上限是 2，第三第四个应当还在排队');
      expect(active, 2);

      // 逐个放行：每放一个，队首补一个进来。
      for (var i = 0; i < releases.length; i++) {
        releases[i].complete();
        await Future<void>.delayed(Duration.zero);
        final expected = i + 2 < 2 ? 2 : (i + 2).clamp(0, 2);
        expect(active, lessThanOrEqualTo(expected),
            reason: '第 $i 个放行后活跃数超了');
      }
      await Future.wait(futures);
      expect(active, 0, reason: '全部完成');
      expect(peak, 2, reason: '全程并发不超过上限');
    });

    test('名额在任务抛异常时也要还回去', () async {
      final gate = Han1meApi.debugSlotGate(1);
      await expectLater(
        gate.run(() async => throw StateError('boom')),
        throwsStateError,
      );
      // 名额泄漏的话这一次会永远挂住。
      final after = await gate.run(() async => 42).timeout(
        const Duration(seconds: 2),
        onTimeout: () => -1,
      );
      expect(after, 42, reason: '前一个抛异常不该把名额带走');
    });

    test('两个通道互不干扰（预览不堵正式请求）', () async {
      final heavy = Han1meApi.debugSlotGate(2);
      final preview = Han1meApi.debugSlotGate(2);
      final hold = Completer<void>();

      // 占满正式通道的两个名额。
      final blocked = [
        heavy.run(() async => hold.future),
        heavy.run(() async => hold.future),
      ];
      await Future<void>.delayed(Duration.zero);

      // 预览通道此时应当畅通 —— 这就是「划卡片不堵点进去」的机制。
      final got = await preview.run(() async => 'ok').timeout(
        const Duration(seconds: 2),
        onTimeout: () => 'timeout',
      );
      expect(got, 'ok', reason: '预览通道不该等正式通道');

      hold.complete();
      await Future.wait(blocked);
    });

    test('队列是 FIFO 的', () async {
      final gate = Han1meApi.debugSlotGate(1);
      final order = <int>[];
      final first = Completer<void>();

      final a = gate.run(() async {
        await first.future;
        order.add(0);
      });
      // a 先进临界区，b/c 排队。
      await Future<void>.delayed(Duration.zero);
      final b = gate.run(() async => order.add(1));
      final c = gate.run(() async => order.add(2));

      first.complete();
      await Future.wait([a, b, c]);
      expect(order, [0, 1, 2], reason: '先来的先拿到名额');
    });

    test('高优先级先拿名额，同级内仍是 FIFO', () async {
      final gate = Han1meApi.debugSlotGate(1);
      final order = <String>[];
      final hold = Completer<void>();
      final running = gate.run(() async {
        await hold.future;
        order.add('running');
      });
      await Future<void>.delayed(Duration.zero);

      final background = gate.run(
        () async => order.add('background'),
        priority: RequestPriority.prefetch,
      );
      final normalFirst = gate.run(
        () async => order.add('normal-1'),
      );
      final normalSecond = gate.run(
        () async => order.add('normal-2'),
      );
      final interactive = gate.run(
        () async => order.add('interactive'),
        priority: RequestPriority.interactive,
      );

      hold.complete();
      await Future.wait([
        running,
        background,
        normalFirst,
        normalSecond,
        interactive,
      ]);
      expect(
        order,
        ['running', 'interactive', 'normal-1', 'normal-2', 'background'],
      );
    });
  });
}
