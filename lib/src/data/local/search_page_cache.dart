import '../../domain/models/video.dart';
import '../remote/han1me_api.dart';
import 'feed_cache_store.dart';

/// 分类浏览 / 搜索结果**第一页**的磁盘缓存。
///
/// 分类页每进一次都要重新取一遍第 1 页，而页面请求共用一条串行的代取队列：
/// 首页后台预取还在排队时点进「泡面番」，这一页要等前面的全部做完才轮到，
/// 期间整页只有一个转圈。这里把上次拿到的第 1 页存起来，再次进入时先出旧内容、
/// 同时后台刷新——与首页 [`HomeCache`] 是同一套做法。
///
/// 只存第 1 页：后续页是无限滚动追加的，重进页面时从第 1 页重新开始才符合直觉。
/// 有效期取得短（[_ttl]）：分类页的内容更新快，太久的旧内容会误导。
class SearchPageCache {
  SearchPageCache({FeedCacheBackend? store})
      : _store = store ?? FeedCacheStore.instance;

  static const _prefix = 'search_page_v1:';
  static const _ttl = Duration(minutes: 3);
  static const _staleTtl = Duration(hours: 24);

  /// 单次磁盘读写的上限。见 [read] 的说明。
  static const _ioTimeout = Duration(milliseconds: 200);
  final FeedCacheBackend _store;

  /// 缓存键：站点 + 规范化后的全部查询条件。
  ///
  /// 标签要排序后再拼：同一组标签换个点选顺序是同一页，不该各存一份。
  static String keyFor({required String baseUrl, required String text, required String genre, required String sort, required String date, required String duration, required List<String> tags, required bool broad, required String type, required String author}) {
    final normalizedTags = [...tags]..sort();
    return '$_prefix$baseUrl|q=$text|g=$genre|s=$sort|d=$date|du=$duration|t=${normalizedTags.join(',')}'
        '|b=${broad ? 1 : 0}|ty=$type|a=$author';
  }

  /// 读缓存（仅返回新鲜命中）。**必须带超时**：缓存是「能省一次等待」，不能反过来变成新的等待。
  Future<SearchResult?> read(String key) async {
    final hit = await readWithFreshness(key);
    if (hit == null || !hit.isFresh) return null;
    return hit.result;
  }

  /// 按 SWR 策略读缓存：3 分钟内为新鲜命中，24 小时内允许先返回旧内容并由上层静默刷新。
  Future<({SearchResult result, bool isFresh})?> readWithFreshness(
    String key,
  ) async {
    try {
      final decoded = await _store
          .read(key)
          .timeout(_ioTimeout, onTimeout: () => null);
      if (decoded == null) return null;
      final ts = decoded['ts'] as int? ?? 0;
      final ageMs = DateTime.now().millisecondsSinceEpoch - ts;
      if (ageMs < 0 || ageMs > _staleTtl.inMilliseconds) return null;
      final items = (decoded['items'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => VideoCard.fromJson(Map<String, dynamic>.from(item)))
          .toList();
      if (items.isEmpty) return null;
      return (
        result: SearchResult(
          items: items,
          page: decoded['page'] as int? ?? 1,
          totalPages: decoded['totalPages'] as int? ?? 1,
        ),
        isFresh: ageMs <= _ttl.inMilliseconds,
      );
    } catch (_) {
      return null;
    }
  }

  /// 写盘失败不算错误：缓存只是「下次能省一次等待」。
  Future<void> write(String key, SearchResult result) async {
    try {
      await _store.write(
        key,
        {
          'ts': DateTime.now().millisecondsSinceEpoch,
          'page': result.page,
          'totalPages': result.totalPages,
          'items': result.items.map((video) => video.toJson()).toList(),
        },
      );
    } catch (_) {
      // 写不进去就算了，数据本身已经返回给界面。
    }
  }
}
