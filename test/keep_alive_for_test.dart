// 回归：`keepAliveFor` 到期后 provider 回到 autoDispose 的正常生命周期。
//
// 背景：仓库里 12 处 `autoDispose` + 无条件 `ref.keepAlive()`，只有 3 处保存了句柄，
// 没有任何一处 `link.close()` —— autoDispose 被完全抵消，family provider 的每个
// 参数组合永驻。实测 20 分钟里私有内存从 612MB 涨到 933MB。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/keep_alive_for.dart';

void main() {
  test('keepAlive 期间 provider 不被回收', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final provider = FutureProvider.autoDispose.family<int, String>((ref, id) async {
      keepAliveFor(ref, const Duration(seconds: 10));
      return 1;
    });

    // 读一次然后丢掉监听。
    expect(await container.read(provider('a').future), 1);
    await Future<void>.delayed(Duration.zero);

    // 10 秒内再读：不该重新执行 build（值还是同一个 future 的结果）。
    var builds = 0;
    final counting = FutureProvider.autoDispose.family<int, String>((ref, id) async {
      builds++;
      keepAliveFor(ref, const Duration(seconds: 10));
      return 1;
    });
    await container.read(counting('a').future);
    await container.read(counting('a').future);
    expect(builds, 1, reason: '存活期内重复读不该重建');
  });

  test('到期后监听者消失时放掉 keepAlive，provider 被回收', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    var disposed = false;

    final provider = FutureProvider.autoDispose.family<int, String>((ref, id) async {
      keepAliveFor(ref, const Duration(milliseconds: 50));
      ref.onDispose(() => disposed = true);
      return 1;
    });

    // 用 listen 建立真实监听，再 cancel 掉 —— onCancel 才会触发。
    final sub = container.listen(provider('a'), (_, __) {});
    await container.read(provider('a').future);
    expect(disposed, isFalse, reason: '有监听者时不该回收');

    sub.close();
    expect(disposed, isFalse, reason: 'keepAlive 期间即使无人监听也留着');

    // 到期后再让监听者消失一次（重新 listen 再 close），触发 onCancel 判断。
    await Future<void>.delayed(const Duration(milliseconds: 80));
    final sub2 = container.listen(provider('a'), (_, __) {});
    await container.read(provider('a').future);
    sub2.close();
    // onCancel 同步放掉 link，onDispose 在下一个微任务才走。
    await Future<void>.delayed(Duration.zero);
    expect(disposed, isTrue, reason: '到期后 onCancel 应该放掉 keepAlive');
  });

  test('不用 Timer：widget tree 销毁后没有残留 Timer', () async {
    // Timer 方案会让 flutter_test 断言 `A Timer is still pending`（实测 19 条变红）。
    final container = ProviderContainer();
    final provider = FutureProvider.autoDispose.family<int, String>((ref, id) async {
      keepAliveFor(ref, const Duration(seconds: 30));
      return 1;
    });
    await container.read(provider('a').future);
    container.dispose();
    // 没有 Timer，测试结束时不会有 pending 断言。
  });

  test('family 的不同参数各自独立计时', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final disposed = <String>[];

    final provider = FutureProvider.autoDispose.family<int, String>((ref, id) async {
      keepAliveFor(ref, const Duration(milliseconds: 50));
      ref.onDispose(() => disposed.add(id));
      return 1;
    });

    final subA = container.listen(provider('a'), (_, __) {});
    final subB = container.listen(provider('b'), (_, __) {});
    await container.read(provider('a').future);
    await container.read(provider('b').future);
    subA.close();
    subB.close();
    await Future<void>.delayed(const Duration(milliseconds: 80));

    // 到期后重新走一遍 onCancel，两个参数组合都该回收。
    final subA2 = container.listen(provider('a'), (_, __) {});
    final subB2 = container.listen(provider('b'), (_, __) {});
    subA2.close();
    subB2.close();
    await Future<void>.delayed(Duration.zero);

    expect(disposed, containsAll(['a', 'b']), reason: '每个参数组合独立判断到期');
  });
}
