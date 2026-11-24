import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:han1me_win_plus/src/data/local/watch_repository.dart';
import 'package:han1me_win_plus/src/domain/models/library.dart';
import 'package:han1me_win_plus/src/data/local/json_store.dart';

void main() {
  test('removeProgress 同时删除该视频的进度与历史', () async {
    final store = _MemoryStore();
    final container = ProviderContainer(
      overrides: [
        watchProvider.overrideWith(() => WatchController(store: store)),
      ],
    );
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

  test('removeProgress 后重新加载也不会恢复该视频', () async {
    final store = _MemoryStore();
    ProviderContainer createContainer() {
      final container = ProviderContainer(
        overrides: [
          watchProvider.overrideWith(() => WatchController(store: store)),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    final first = createContainer();
    final controller = first.read(watchProvider.notifier);
    await controller.replace(WatchState(
      continueItems: [
        const WatchProgress(
            videoCode: 'a', title: 'A', positionMs: 10, durationMs: 100, updatedAt: 1),
        const WatchProgress(
            videoCode: 'b', title: 'B', positionMs: 20, durationMs: 200, updatedAt: 2),
      ],
      histories: [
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

    final restarted = createContainer();
    final restored = await restarted.read(watchProvider.future);
    expect(restored.continueItems.map((item) => item.videoCode), ['b']);
    expect(restored.histories.map((item) => item.videoCode), ['b']);
    expect(restored.continueItems.where((item) => item.videoCode == 'a'), isEmpty);
    expect(restored.histories.where((item) => item.videoCode == 'a'), isEmpty);
  });
}

class _MemoryStore extends JsonStore {
  final _data = <String, Map<String, dynamic>>{};

  @override
  Future<Map<String, dynamic>> read(String fileName) async =>
      _data[fileName] ?? const {};

  @override
  Future<void> write(String fileName, Map<String, dynamic> value) async {
    _data[fileName] = value;
  }
}
