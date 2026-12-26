import 'dart:async';

import 'feed_cache_store.dart';

/// 作者名到站点用户 ID（`artistId`）的内存 + 磁盘轻量映射表。
///
/// 站点没有按作者名直查上传页的接口，必须先拿到 `artistId` 才能直接访问
/// `/user/<id>/uploaded`。把详情页或历史解析拿到的映射缓存下来后，进入作者页
/// 与切换排序可直接 1 跳直出，避免每次串行跑「搜索 → 多条详情 → 上传页」。
abstract final class AuthorIdCache {
  static const _prefix = 'author_id_v1:';
  static const _ttl = Duration(days: 30);
  static const _ioTimeout = Duration(milliseconds: 150);
  static const _memoryLimit = 512;

  static final _memory = <String, String>{};

  static String _key(String baseUrl, String artist) =>
      '$_prefix$baseUrl|${artist.trim().toLowerCase()}';

  /// 同步读取内存中的 `artistId`（未命中返回 null）。
  static String? peek(String baseUrl, String artist) {
    final normalized = artist.trim();
    if (normalized.isEmpty) return null;
    final key = _key(baseUrl, normalized);
    final value = _memory[key];
    if (value != null && value.isNotEmpty) return value;
    // 兼容跨镜像站共享的作者 ID：按纯作者名兜底查一次。
    final fallback = _memory['$_prefix*|${normalized.toLowerCase()}'];
    return (fallback != null && fallback.isNotEmpty) ? fallback : null;
  }

  /// 读取内存或持久化缓存中的 `artistId`。
  static Future<String?> read(
    String baseUrl,
    String artist, {
    FeedCacheBackend? store,
  }) async {
    final hit = peek(baseUrl, artist);
    if (hit != null) return hit;
    final normalized = artist.trim();
    if (normalized.isEmpty) return null;
    final backend = store ?? FeedCacheStore.instance;
    final key = _key(baseUrl, normalized);
    try {
      final decoded = await backend
          .read(key)
          .timeout(_ioTimeout, onTimeout: () => null);
      if (decoded == null) return null;
      final ts = decoded['ts'] as int? ?? 0;
      if (DateTime.now().millisecondsSinceEpoch - ts > _ttl.inMilliseconds) {
        return null;
      }
      final id = (decoded['artistId'] as String? ?? '').trim();
      if (id.isEmpty) return null;
      _putMemory(key, normalized, id);
      return id;
    } catch (_) {
      return null;
    }
  }

  /// 记住一条 `artist -> artistId` 映射并异步落盘。
  static void remember(
    String baseUrl,
    String? artist,
    String? artistId, {
    FeedCacheBackend? store,
  }) {
    final name = artist?.trim() ?? '';
    final id = artistId?.trim() ?? '';
    if (name.isEmpty || id.isEmpty) return;
    final key = _key(baseUrl, name);
    _putMemory(key, name, id);
    final backend = store ?? FeedCacheStore.instance;
    unawaited(
      backend
          .write(key, {
            'ts': DateTime.now().millisecondsSinceEpoch,
            'artistId': id,
          })
          .catchError((Object _) {}),
    );
  }

  static void _putMemory(String key, String artist, String id) {
    _memory.remove(key);
    _memory[key] = id;
    final globalKey = '$_prefix*|${artist.toLowerCase()}';
    _memory.remove(globalKey);
    _memory[globalKey] = id;
    while (_memory.length > _memoryLimit) {
      _memory.remove(_memory.keys.first);
    }
  }

  /// 仅供单元测试清空内存映射表。
  static void clearMemory() => _memory.clear();
}
