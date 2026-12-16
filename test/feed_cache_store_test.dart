import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/local/feed_cache_store.dart';
import 'package:han1me_win_plus/src/data/local/json_store.dart';
import 'package:han1me_win_plus/src/data/local/preferences_store.dart';

class _GateStore extends JsonStore {
  final files = <String, Map<String, dynamic>>{};
  Completer<void>? gate;
  var writes = 0;

  @override
  Future<Map<String, dynamic>> read(String fileName) async =>
      files[fileName] ?? {};

  @override
  Future<void> write(String fileName, Map<String, dynamic> value) async {
    writes++;
    final currentGate = gate;
    if (currentGate != null) {
      gate = null;
      await currentGate.future;
    }
    files[fileName] = value;
  }
}

void main() {
  for (final legacy in [false, true]) {
    test('首次${legacy ? "迁移" : "读取"}时即限制列表缓存容量', () async {
      final store = _GateStore();
      final entries = {for (var i = 0; i < 140; i++) 'search_page_v1:$i': {'page': i}};
      if (legacy) {
        store.files['preferences.json'] = entries.map((key, value) => MapEntry(key, jsonEncode(value)));
      } else {
        store.files['feed_cache.json'] = entries;
      }
      final preferences = PreferencesStore(store: store, legacyFile: () async => null);
      final cache = FeedCacheStore(store: store, preferences: preferences);
      expect(await cache.read('search_page_v1:0'), isNull);
      expect(await cache.read('search_page_v1:139'), {'page': 139});
      expect(store.files['feed_cache.json'], hasLength(128));
    });
  }

  test('列表缓存写到独立文件，连续更新合并为最新快照', () async {
    final store = _GateStore();
    final preferences = PreferencesStore(
      store: store,
      legacyFile: () async => null,
    );
    final cache = FeedCacheStore(store: store, preferences: preferences);
    store.gate = Completer<void>();

    final first = cache.write('home_feed_v2:a', {'value': 1});
    final second = cache.write('home_feed_v2:a', {'value': 2});
    final third = cache.write(
      'rail_extra_v1:b',
      {
        'ts': 1,
        'items': [
          {'id': 'v1'},
        ],
      },
    );
    store.gate!.complete();
    await Future.wait([first, second, third]);

    expect(store.writes, 2, reason: '第一轮进行中的更新应合并进下一轮，而不是逐次写盘');
    expect(store.files.keys, isNot(contains('preferences.json')));
    expect(store.files['feed_cache.json'], {
      'home_feed_v2:a': {'value': 2},
      'rail_extra_v1:b': {
        'ts': 1,
        'items': [
          {'id': 'v1'},
        ],
      },
    });
  });

  test('旧偏好里的列表缓存会迁移到独立文件并批量删除旧键', () async {
    final store = _GateStore();
    final preferences = PreferencesStore(
      store: store,
      legacyFile: () async => null,
    );
    await preferences.setString('keep', 'setting');
    await preferences.setString('home_feed_v2:a', jsonEncode({'sections': []}));
    await preferences.setString(
      'rail_extra_v1:b',
      jsonEncode({
        'ts': 1,
        'items': [
          {'id': 'v1'},
        ],
      }),
    );
    await preferences.setString('search_page_v1:c', jsonEncode({'items': []}));
    await preferences.setString('comic_feed_v1:d', jsonEncode({'items': []}));
    final writesBefore = store.writes;

    final cache = FeedCacheStore(store: store, preferences: preferences);
    expect(await cache.read('home_feed_v2:a'), {'sections': []});

    expect(
      store.files['feed_cache.json']?.keys,
      containsAll([
        'home_feed_v2:a',
        'rail_extra_v1:b',
        'search_page_v1:c',
        'comic_feed_v1:d',
      ]),
    );
    expect(store.files['preferences.json'], {'keep': 'setting'});
    expect(store.writes - writesBefore, 2, reason: '一次写新缓存文件，一次批量删旧键');

    final reopenedPreferences = PreferencesStore(
      store: store,
      legacyFile: () async => null,
    );
    final reopenedCache = FeedCacheStore(
      store: store,
      preferences: reopenedPreferences,
    );
    expect(await reopenedCache.read('rail_extra_v1:b'), {
      'ts': 1,
      'items': [
        {'id': 'v1'},
      ],
    });
  });

  test('removeWhere 只删指定前缀并一次落盘', () async {
    final store = _GateStore();
    final preferences = PreferencesStore(
      store: store,
      legacyFile: () async => null,
    );
    final cache = FeedCacheStore(store: store, preferences: preferences);
    await cache.write('search_page_v1:a', {'value': 1});
    await cache.write('comic_feed_v1:b', {'value': 2});
    await cache.write('home_feed_v2:c', {'value': 3});
    final writesBefore = store.writes;

    await cache.removeWhere((key) => key.startsWith('search_page_v1:'));

    expect(store.writes - writesBefore, 1);
    expect(await cache.read('search_page_v1:a'), isNull);
    expect(await cache.read('comic_feed_v1:b'), {'value': 2});
    expect(await cache.read('home_feed_v2:c'), {'value': 3});
  });

  test('缓存条目超过上限时淘汰最旧的键', () async {
    final store = _GateStore();
    final preferences = PreferencesStore(
      store: store,
      legacyFile: () async => null,
    );
    final cache = FeedCacheStore(
      store: store,
      preferences: preferences,
      maxEntries: 3,
    );
    await cache.write('home_feed_v2:a', {'value': 1});
    await cache.write('home_feed_v2:b', {'value': 2});
    await cache.write('home_feed_v2:c', {'value': 3});
    await cache.write('home_feed_v2:d', {'value': 4});

    expect(await cache.read('home_feed_v2:a'), isNull);
    expect(await cache.read('home_feed_v2:b'), {'value': 2});
    expect(await cache.read('home_feed_v2:c'), {'value': 3});
    expect(await cache.read('home_feed_v2:d'), {'value': 4});
  });
}
