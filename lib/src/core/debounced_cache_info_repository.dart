import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';

/// 高性能防抖 JSON 图片缓存索引仓库。
///
/// 替代 `flutter_cache_manager` 内置的 `JsonCacheInfoRepository`：
/// 1. [get] 使用 `O(1)` 哈希表查找，消除内置实现遍历 `_cacheObjects.values` 的 `O(N)` 开销；
/// 2. [insert] / [update] / [delete] 仅更新内存表并立即返回，不阻塞图片交付给 UI 解码；
/// 3. 磁盘落盘合并为防抖批量写入，JSON 编码下沉至 [Isolate.run]，临时文件携带进程号防多进程撞锁。
class DebouncedJsonCacheInfoRepository extends CacheInfoRepository {
  DebouncedJsonCacheInfoRepository({
    required this.path,
    this.flushDelay = const Duration(seconds: 2),
  });

  /// 索引文件绝对路径（如 `%APPDATA%\han1me_win_plus\han1me_images.json`）。
  final String path;

  /// 批量写盘防抖延迟。
  final Duration flushDelay;

  final Map<String, CacheObject> _byKey = <String, CacheObject>{};
  final Map<int, CacheObject> _byId = <int, CacheObject>{};
  final Map<int, Map<String, dynamic>> _jsonRows =
      <int, Map<String, dynamic>>{};

  int _nextId = 1;
  int _openConnections = 0;
  Completer<bool>? _openCompleter;
  bool _dirty = false;
  Timer? _flushTimer;
  Future<void> _writeQueue = Future<void>.value();

  File get _file => File(path);

  @override
  Future<bool> exists() => _file.exists();

  @override
  Future<bool> open() async {
    _openConnections++;
    final existing = _openCompleter;
    if (existing != null) return existing.future;
    final completer = Completer<bool>();
    _openCompleter = completer;
    try {
      await _readFile(_file);
      completer.complete(true);
    } catch (error, stack) {
      _openCompleter = null;
      _openConnections = max(0, _openConnections - 1);
      completer.completeError(error, stack);
    }
    return completer.future;
  }

  @override
  Future<CacheObject?> get(String key) async => _byKey[key];

  @override
  Future<List<CacheObject>> getAllObjects() async => _byKey.values.toList();

  @override
  Future<CacheObject> insert(
    CacheObject cacheObject, {
    bool setTouchedToNow = true,
  }) async {
    if (cacheObject.id != null) {
      throw ArgumentError("Inserted objects shouldn't have an existing id.");
    }
    final id = _nextId++;
    final assigned = cacheObject.copyWith(id: id);
    _putInMemory(assigned, setTouchedToNow);
    _scheduleFlush();
    return assigned;
  }

  @override
  Future<int> update(
    CacheObject cacheObject, {
    bool setTouchedToNow = true,
  }) async {
    if (cacheObject.id == null) {
      throw ArgumentError('Updated objects should have an existing id.');
    }
    _putInMemory(cacheObject, setTouchedToNow);
    _scheduleFlush();
    return 1;
  }

  @override
  Future<dynamic> updateOrInsert(CacheObject cacheObject) {
    final id = cacheObject.id;
    if (id != null) return update(cacheObject);
    final existing = _byKey[cacheObject.key];
    if (existing?.id != null) {
      return update(cacheObject.copyWith(id: existing!.id));
    }
    return insert(cacheObject);
  }

  @override
  Future<List<CacheObject>> getObjectsOverCapacity(int capacity) async {
    if (_byKey.length <= capacity) return const <CacheObject>[];
    final sorted = _byKey.values.toList()
      ..sort(
        (a, b) => (a.touched ?? DateTime.fromMillisecondsSinceEpoch(0))
            .compareTo(b.touched ?? DateTime.fromMillisecondsSinceEpoch(0)),
      );
    return sorted.sublist(0, sorted.length - capacity);
  }

  @override
  Future<List<CacheObject>> getOldObjects(Duration maxAge) async {
    final cutoff = DateTime.now().subtract(maxAge);
    return _byKey.values
        .where((item) => item.touched != null && item.touched!.isBefore(cutoff))
        .toList();
  }

  @override
  Future<int> delete(int id) async {
    if (!_removeById(id)) return 0;
    _scheduleFlush();
    return 1;
  }

  @override
  Future<int> deleteAll(Iterable<int> ids) async {
    var removed = 0;
    for (final id in ids) {
      if (_removeById(id)) removed++;
    }
    if (removed > 0) _scheduleFlush();
    return removed;
  }

  @override
  Future<bool> close() async {
    if (_openConnections > 0) _openConnections--;
    if (_openConnections > 0) return false;
    _openCompleter = null;
    await flush();
    return true;
  }

  @override
  Future<void> deleteDataFile() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    _dirty = false;
    _byKey.clear();
    _byId.clear();
    _jsonRows.clear();
    _nextId = 1;
    await _writeQueue.catchError((_) {});
    final file = _file;
    if (await file.exists()) {
      await file.delete();
    }
  }

  /// 立即把内存里的脏索引落盘，供退出或测试显式触发。
  Future<void> flush() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (!_dirty) {
      await _writeQueue.catchError((_) {});
      return;
    }
    await _enqueuePersist();
  }

  void _putInMemory(CacheObject cacheObject, bool setTouchedToNow) {
    final id = cacheObject.id!;
    final previousById = _byId[id];
    if (previousById != null && previousById.key != cacheObject.key) {
      _byKey.remove(previousById.key);
    }
    final previousByKey = _byKey[cacheObject.key];
    if (previousByKey != null && previousByKey.id != null && previousByKey.id != id) {
      _byId.remove(previousByKey.id);
      _jsonRows.remove(previousByKey.id);
    }
    final map = cacheObject.toMap(setTouchedToNow: setTouchedToNow);
    final normalized = CacheObject.fromMap(map);
    _byKey[normalized.key] = normalized;
    _byId[id] = normalized;
    _jsonRows[id] = map;
    if (id >= _nextId) _nextId = id + 1;
    _dirty = true;
  }

  bool _removeById(int id) {
    final removed = _byId.remove(id);
    _jsonRows.remove(id);
    if (removed == null) return false;
    if (_byKey[removed.key]?.id == id) {
      _byKey.remove(removed.key);
    }
    _dirty = true;
    return true;
  }

  void _scheduleFlush() {
    if (flushDelay == Duration.zero) {
      unawaited(_enqueuePersist());
      return;
    }
    _flushTimer ??= Timer(flushDelay, () {
      _flushTimer = null;
      if (_dirty) unawaited(_enqueuePersist());
    });
  }

  Future<void> _enqueuePersist() {
    _writeQueue = _writeQueue.catchError((_) {}).then((_) async {
      if (!_dirty) return;
      _dirty = false;
      final snapshot = _jsonRows.values
          .map((row) => Map<String, dynamic>.from(row))
          .toList(growable: false);
      final encoded = await _encodeCacheSnapshot(snapshot);
      final target = _file;
      await target.parent.create(recursive: true);
      final temp = File('$path.$pid.tmp');
      try {
        await temp.writeAsString(encoded);
        await temp.rename(target.path);
      } catch (_) {
        try {
          if (await temp.exists()) await temp.delete();
        } catch (_) {}
      }
    });
    return _writeQueue;
  }

  Future<void> _readFile(File file) async {
    _byKey.clear();
    _byId.clear();
    _jsonRows.clear();
    _nextId = 1;
    if (!await file.exists()) return;
    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      var maxId = 0;
      for (final item in decoded) {
        if (item is! Map) continue;
        final row = Map<String, dynamic>.from(item);
        final object = CacheObject.fromMap(row);
        final id = object.id;
        if (id == null) continue;
        _byKey[object.key] = object;
        _byId[id] = object;
        _jsonRows[id] = row;
        maxId = max(maxId, id);
      }
      _nextId = maxId + 1;
    } catch (_) {
      // 损坏的索引忽略并从空表重建，避免阻塞整个图片缓存管线。
      _byKey.clear();
      _byId.clear();
      _jsonRows.clear();
      _nextId = 1;
    }
  }
}

/// 顶层同步入口：避免 Dart 异步闭包捕获实例字段 `_writeQueue` 触发 isolate unsendable 异常。
Future<String> _encodeCacheSnapshot(List<Map<String, dynamic>> snapshot) =>
    Isolate.run(() => jsonEncode(snapshot));
