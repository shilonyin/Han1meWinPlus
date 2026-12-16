import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/local/json_store.dart';
import 'package:han1me_win_plus/src/data/local/video_meta_cache.dart';
import 'package:han1me_win_plus/src/domain/models/video.dart';

class _GateStore extends JsonStore {
  final files = <String, Map<String, dynamic>>{};
  Completer<void>? readGate;
  var writes = 0;

  @override
  Future<Map<String, dynamic>> read(String fileName) async {
    final gate = readGate;
    if (gate != null) {
      readGate = null;
      await gate.future;
    }
    return files[fileName] ?? {};
  }

  @override
  Future<void> write(String fileName, Map<String, dynamic> value) async {
    writes++;
    files[fileName] = value;
  }
}

VideoCard _card(String id, String title) =>
    VideoCard(id: id, title: title, coverUrl: 'https://example.com/$id.jpg');

void main() {
  test('损坏的单条缓存不会阻塞其他卡片加载和写入', () async {
    final store = _GateStore()
      ..files['video_meta.json'] = {
        'broken': {'id': 123},
        'old': _card('old', '旧条目').toJson(),
      };
    final cache = VideoMetaCache(store);
    await cache.put(_card('new', '新条目'));
    await cache.flush();
    expect(cache.read('broken'), isNull);
    expect(store.files['video_meta.json']!.keys, unorderedEquals(['old', 'new']));
  });

  testWidgets('最后一次补全后空闲也会写盘，清空取消剩余写入', (tester) async {
    final store = _GateStore();
    final cache = VideoMetaCache(store, clock: tester.binding.clock.now);
    await cache.put(_card('a', 'A'));
    await tester.pump(const Duration(seconds: 1));
    await cache.put(_card('b', 'B'));
    await tester.pump(const Duration(seconds: 1));
    expect(store.writes, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(store.files['video_meta.json']!.keys, containsAll(['a', 'b']));
    expect(store.writes, 2);
    await cache.put(_card('c', 'C'));
    await cache.clear();
    await tester.pump(const Duration(seconds: 4));
    expect(store.files['video_meta.json'], isEmpty);
    expect(store.writes, 3);
  });

  test('读盘期间写入的新元数据不会被旧缓存覆盖，也不会冲掉旧条目', () async {
    final gate = Completer<void>();
    final store = _GateStore()
      ..files['video_meta.json'] = {
        'old': _card('old', '旧条目').toJson(),
      }
      ..readGate = gate;
    final cache = VideoMetaCache(store);

    final writing = cache.put(_card('fresh', '新条目'));
    expect(cache.read('fresh')?.title, '新条目', reason: '内存命中应立即更新');
    gate.complete();
    await writing;

    expect(cache.read('old')?.title, '旧条目');
    expect(cache.read('fresh')?.title, '新条目');
    expect(store.files['video_meta.json']?.keys, containsAll(['old', 'fresh']));

    await cache.clear();
    expect(cache.read('old'), isNull);
    expect(cache.read('fresh'), isNull);
    expect(store.files['video_meta.json'], isEmpty);
  });

  test('短时间连续补全合并写盘，间隔到后带上下一次快照', () async {
    var now = DateTime(2026, 12, 15, 12);
    final store = _GateStore();
    final cache = VideoMetaCache(
      store,
      writeInterval: const Duration(seconds: 3),
      clock: () => now,
    );

    await cache.put(_card('a', 'A'));
    final afterFirst = store.writes;
    now = now.add(const Duration(seconds: 1));
    await cache.put(_card('b', 'B'));
    await cache.put(_card('c', 'C'));
    expect(store.writes, afterFirst, reason: '间隔内不重复重写整份文件');

    now = now.add(const Duration(seconds: 3));
    await cache.put(_card('d', 'D'));
    expect(store.writes, afterFirst + 1);
    expect(
      store.files['video_meta.json']?.keys,
      containsAll(['a', 'b', 'c', 'd']),
    );
  });
}
