import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/local/feed_cache_store.dart';
import 'package:han1me_win_plus/src/data/local/json_store.dart';
import 'package:han1me_win_plus/src/data/local/preferences_store.dart';
import 'package:han1me_win_plus/src/domain/models/video.dart';

const _key = 'home_feed_v2:https://example.invalid:anonymous';

class _Disk extends JsonStore {
  _Disk(Directory root) : super(directory: root);
  final snapshots = <Map<String, dynamic>>[];

  @override
  Future<void> write(String fileName, Map<String, dynamic> value) {
    snapshots.add(value);
    return super.write(fileName, value);
  }
}

HomeFeed _feed(int filled) => HomeFeed(sections: [
  for (var row = 0; row < 12; row++)
    HomeSection(title: '分区$row', videos: [
      for (var col = 0; col < (row < filled ? 24 : 12); col++)
        VideoCard(id: '$row-$col', title: '视频 $row-$col', coverUrl: 'https://example.invalid/$row/$col.jpg'),
    ]),
]);

void main() {
  test('首页同帧补齐 12 个分区，比较逐次快照和帧末合并写盘', () async {
    final feeds = List.generate(12, (i) => _feed(i + 1));
    final root = await Directory.systemTemp.createTemp('home_cache_bench_');
    addTearDown(() => root.delete(recursive: true));
    for (final batch in [false, true]) {
      final disk = _Disk(Directory('${root.path}/$batch'));
      final prefs = PreferencesStore(store: disk, legacyFile: () async => null);
      final cache = FeedCacheStore(store: disk, preferences: prefs);
      await prefs.getKeys();
      await cache.read(_key);
      final times = <int>[];
      for (var round = 0; round <= 9; round++) {
        disk.snapshots.clear();
        final timer = Stopwatch()..start();
        if (batch) {
          await cache.write(_key, feeds.last.toJson());
        } else {
          await Future.wait([for (final feed in feeds) prefs.setString(_key, jsonEncode(feed.toJson()))]);
        }
        timer.stop();
        if (round > 0) times.add(timer.elapsedMicroseconds);
        expect(disk.snapshots, hasLength(batch ? 1 : feeds.length));
      }
      final actual = batch ? await cache.read(_key) : jsonDecode((await prefs.getString(_key))!);
      expect(actual, feeds.last.toJson());
      final bytes = disk.snapshots.fold<int>(0, (sum, map) => sum + utf8.encode(jsonEncode(map)).length);
      times.sort();
      debugPrint('batch=$batch writes=${disk.snapshots.length} bytes=$bytes medianUs=${times[4]}');
    }
  });
}
