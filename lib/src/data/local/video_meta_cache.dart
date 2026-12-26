import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/video.dart';
import 'json_store.dart';

/// 列表卡片元数据缓存。
///
/// 站点有些分类（里番、泡麵番）的列表页只给封面和标题，卡片会去视频详情页补一次
/// 时长/播放量/作者/评分/封面；补到的结果写进这里（内存 + 磁盘），之后刷新、滚动
/// 来回、重启应用都直接用缓存，不再重复请求。
class VideoMetaCache {
  VideoMetaCache(
    this._store, {
    Duration writeInterval = const Duration(seconds: 3),
    DateTime Function()? clock,
  }) : _writeInterval = writeInterval,
       _clock = clock ?? DateTime.now {
    _ready = _load();
  }

  static const _fileName = 'video_meta.json';
  // 分类切多了、翻页多了之后 800 条很容易被挤掉，被挤掉的卡片又要重新请求详情页。
  static const _limit = 2000;

  final JsonStore _store;
  final Duration _writeInterval;
  final DateTime Function() _clock;
  final _memory = <String, VideoCard>{};
  late final Future<void> _ready;
  Timer? _timer;
  var _dirty = false;
  var _disposed = false;
  Future<void> _lastFlush = Future.value();
  DateTime _lastWrite = DateTime.fromMillisecondsSinceEpoch(0);

  /// 等待首次磁盘加载完成，避免冷启动首帧提前判定缓存未命中而触发重复网络预热。
  Future<void> get ready => _ready;

  /// 同步读内存（命中时卡片可以立刻渲染补全后的内容，不会闪一下）。
  VideoCard? read(String id) => _memory[id];

  /// 清空内存与磁盘缓存（设置里的「清理缓存」会调它）。
  Future<void> clear() async {
    await _ready;
    _memory.clear();
    _dirty = true;
    await flush();
  }

  Future<void> put(VideoCard meta) async {
    if (_disposed) return;
    _memory[meta.id] = meta;
    _trim();
    _dirty = true;
    await _ready;
    if (!_dirty || _disposed) return;
    final elapsed = _clock().difference(_lastWrite);
    if (elapsed >= _writeInterval || elapsed.isNegative) {
      await flush();
    } else {
      // 以首笔写入为起点，连续滚动不延长窗口，停下后也会写出最后一批。
      _timer ??= Timer(_writeInterval - elapsed, () => unawaited(flush()));
    }
  }

  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    await _ready;
    if (_dirty) {
      _dirty = false;
      _lastWrite = _clock();
      final snapshot = {for (final entry in _memory.entries) entry.key: entry.value.toJson()};
      // 同一文件的快照由 JsonStore 按提交顺序写入，清空也走这条队列。
      _lastFlush = _store.write(_fileName, snapshot).catchError((Object _) {
        _dirty = true;
      });
    }
    await _lastFlush;
  }

  void dispose() {
    _disposed = true;
    unawaited(flush());
  }

  Future<void> _load() async {
    final json = await _store.read(_fileName);
    final fresh = Map<String, VideoCard>.from(_memory);
    _memory.clear();
    for (final entry in json.entries) {
      final value = entry.value;
      if (value is! Map) continue;
      try {
        _memory[entry.key] = VideoCard.fromJson(Map<String, dynamic>.from(value));
      } catch (_) {
        // 单条缓存格式损坏时仍可读取其余卡片，也能继续写入新数据。
      }
    }
    // 读盘期间已经补到的卡片更新，不能被旧磁盘值覆盖；移到末尾也保证超限裁剪
    // 时先淘汰旧记录。
    for (final entry in fresh.entries) {
      _memory.remove(entry.key);
      _memory[entry.key] = entry.value;
    }
    final before = _memory.length;
    _trim();
    if (_memory.length != before) {
      try {
        await _store.write(_fileName, {for (final entry in _memory.entries) entry.key: entry.value.toJson()});
        _lastWrite = _clock();
      } catch (_) {}
    }
  }

  void _trim() {
    if (_memory.length > _limit) {
      for (final key in _memory.keys.take(_memory.length - _limit).toList()) {
        _memory.remove(key);
      }
    }
  }
}

final videoMetaCacheProvider = Provider((ref) {
  final cache = VideoMetaCache(JsonStore());
  ref.onDispose(cache.dispose);
  return cache;
});
