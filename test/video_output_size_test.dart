import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/configured_media_kit_video_player.dart';

void main() {
  test('首次原尺寸无需重建，放大后关闭超分必须恢复一次原尺寸', () async {
    final output = VideoOutputSize();
    final calls = <(int?, int?)>[];
    Future<bool> resize((int, int)? target) => output.apply(
      target,
      setSize: ({width, height}) async => calls.add((width, height)),
      isCurrent: () => true,
    );
    expect(await resize(null), isFalse);
    expect(await resize((1920, 1080)), isTrue);
    expect(await resize((1920, 1080)), isFalse);
    expect(await resize(null), isTrue);
    expect(await resize(null), isFalse);
    expect(calls, [(null, null), (1920, 1080), (null, null)]);
  });

  test('重置时切源不再调用旧播放器，调尺寸失败后可以重试', () async {
    final output = VideoOutputSize();
    const target = (1920, 1080);
    var current = true;
    var calls = 0;
    final applied = await output.apply(
      target,
      setSize: ({width, height}) async {
        calls++;
        current = false;
      },
      isCurrent: () => current,
    );
    expect(applied, isFalse);
    expect(calls, 1);
    await expectLater(output.apply(
      target,
      setSize: ({width, height}) async {
        if (width != null) throw StateError('resize failed');
      },
      isCurrent: () => true,
    ), throwsStateError);
    expect(output.matches(target), isFalse);
    expect(await output.apply(
      target,
      setSize: ({width, height}) async {},
      isCurrent: () => true,
    ), isTrue);
  });

  test('超分连续切档只执行首尾两次，前一档失败不阻塞后续请求', () async {
    final updates = SuperResolutionUpdates();
    final started = Completer<void>();
    final release = Completer<void>();
    final applied = <int>[];
    final first = updates.schedule(() async {
      started.complete();
      await release.future;
      applied.add(1);
      throw StateError('disposed');
    });
    await started.future;
    final mid = updates.schedule(() async => applied.add(2));
    final last = updates.schedule(() async => applied.add(3));
    final failed = expectLater(first, throwsStateError);
    release.complete();
    await Future.wait([failed, mid, last]);
    expect(applied, [1, 3]);
  });
}
