import 'dart:async';
import 'dart:convert';

import 'json_store.dart';
import 'preferences_store.dart';

/// 可丢弃列表缓存的最小接口。
///
/// 测试可以注入内存实现。
/// 生产实现把缓存和用户设置分开，避免列表缓存更新时重写整份偏好文件。
abstract interface class FeedCacheBackend {
  Future<Map<String, dynamic>?> read(String key);
  Future<void> write(String key, Map<String, dynamic> value);
  Future<void> removeWhere(bool Function(String key) test);
}

/// 首页、分类页、漫画列表与分区补齐共用的可丢弃缓存。
///
/// 这些数据只用于先显示旧内容、后台再刷新。
/// 和设置、账号共用一份 `preferences.json` 时，每次缓存更新都会重新编码并写入整份文件；
/// 一次首页补齐会连续触发十几次整文件写入。
/// 拆到独立文件后，同一轮并发更新只落最新快照。
class FeedCacheStore implements FeedCacheBackend {
  FeedCacheStore({
    JsonStore? store,
    PreferencesStore? preferences,
    int maxEntries = 128,
  })  : assert(maxEntries >= 0),
        _maxEntries = maxEntries,
        _store = store ?? JsonStore(),
        _preferences = preferences ?? PreferencesStore.instance;

  static final instance = FeedCacheStore();

  static const _fileName = 'feed_cache.json';
  static const _legacyPrefixes = [
    'home_feed_v2:',
    'rail_extra_v1:',
    'search_page_v1:',
    'comic_feed_v1:',
  ];

  final JsonStore _store;
  final PreferencesStore _preferences;
  final int _maxEntries;
  final _values = <String, dynamic>{};

  Future<void>? _loading;
  Future<void>? _flushing;
  var _dirty = false;

  static bool _ownsKey(String key) =>
      _legacyPrefixes.any(key.startsWith);

  Future<void> _ensureLoaded() => _loading ??= _load();

  Future<void> _load() async {
    final stored = await _store.read(_fileName);
    for (final entry in stored.entries) {
      if (entry.value is Map)
        _values[entry.key] = Map<String, dynamic>.from(entry.value as Map);
    }
    await _migrateLegacy();
    if (_trim()) {
      try {
        await _flush();
      } catch (_) {
        // 下次写入仍会带上裁剪后的快照。
      }
    }
  }

  /// 把旧版本写在偏好文件里的列表缓存搬过来。
  ///
  /// 先写新文件再删旧键：新文件写失败时旧数据仍在，下次启动还能重试；
  /// 删除动作批量执行，避免迁移本身又触发几十次整份偏好写盘。
  Future<void> _migrateLegacy() async {
    try {
      final keys = (await _preferences.getKeys())
          .where(_ownsKey)
          .toList(growable: false);
      if (keys.isEmpty) return;
      final legacy = <String, dynamic>{};
      for (final key in keys) {
        final raw = await _preferences.getString(key);
        if (raw == null) continue;
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map && !_values.containsKey(key)) {
            legacy[key] = Map<String, dynamic>.from(decoded);
          }
        } catch (_) {
          // 损坏的旧缓存不迁移，随旧键一起清掉。
        }
      }
      if (legacy.isNotEmpty) {
        // 旧偏好里的条目排在新文件之前，避免挤掉用户最近浏览的缓存。
        legacy.addAll(_values);
        _values
          ..clear()
          ..addAll(legacy);
        _trim();
        await _flush();
      }
      await _preferences.removeWhere(_ownsKey);
    } catch (_) {
      // 迁移失败时保留旧键，下次启动继续重试。
    }
  }

  @override
  Future<Map<String, dynamic>?> read(String key) async {
    await _ensureLoaded();
    final value = _values[key];
    if (value is! Map) return null;
    return Map<String, dynamic>.from(value);
  }

  @override
  Future<void> write(String key, Map<String, dynamic> value) async {
    await _ensureLoaded();
    _values.remove(key);
    _values[key] = Map<String, dynamic>.from(value);
    _trim();
    _dirty = true;
    return _flush();
  }

  bool _trim() {
    final excess = _values.length - _maxEntries;
    if (excess <= 0) return false;
    for (final key in _values.keys.take(excess).toList()) {
      _values.remove(key);
    }
    return true;
  }

  @override
  Future<void> removeWhere(bool Function(String key) test) async {
    await _ensureLoaded();
    final before = _values.length;
    _values.removeWhere((key, _) => test(key));
    if (_values.length == before) return;
    _dirty = true;
    await _flush();
  }

  /// 多次更新共享同一轮写盘，写盘期间到达的新值由下一轮快照带出。
  Future<void> _flush() {
    final active = _flushing;
    if (active != null) return active;
    final future = _runFlush();
    _flushing = future;
    return future;
  }

  Future<void> _runFlush() async {
    try {
      do {
        _dirty = false;
        await _store.write(_fileName, Map<String, dynamic>.from(_values));
      } while (_dirty);
    } finally {
      _flushing = null;
    }
  }
}
