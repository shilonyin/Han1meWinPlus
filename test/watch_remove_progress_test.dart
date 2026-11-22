import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'package:han1me_win_plus/src/data/local/watch_repository.dart';
import 'package:han1me_win_plus/src/domain/models/library.dart';

void main() {
  test('removeProgress 同时删除该视频的进度与历史', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(watchProvider.notifier);
    await controller.replace(WatchState(
      continueItems: [
        const WatchProgress(
            videoCode: 'a', title: 'A', positionMs: 10, durationMs: 100, updatedAt: 1),
        const WatchProgress(
            videoCode: 'b', title: 'B', positionMs: 20, durationMs: 200, updatedAt: 2),
      ],
      histories: [
        WatchHistory(
            id: 'h1',
            videoCode: 'a',
            title: 'A',
            watchedMs: 10,
            date: '2026-01-01',
            createdAt: 1),
        WatchHistory(
            id: 'h2',
            videoCode: 'b',
            title: 'B',
            watchedMs: 20,
            date: '2026-01-01',
            createdAt: 2),
      ],
    ));
    await controller.removeProgress('a');
    final state = await controller.future;
    expect(state.continueItems.map((item) => item.videoCode), ['b']);
    expect(state.histories.map((item) => item.videoCode), ['b']);
  });
}
