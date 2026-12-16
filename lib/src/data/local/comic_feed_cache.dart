import '../../domain/models/comic.dart';
import 'feed_cache_store.dart';

/// 阅读区列表的磁盘缓存，让进入时先显示上次的内容、再后台刷新。
///
/// 阅读区列表原先只等网络，每次进去都先转圈到源站回来；旁边的首页榜单早就是
///「先用缓存、后台刷新」，列表却一直没有。按分类 / 排序 / 搜索词分键，互不串。
///
/// 前缀固定：[clear] 靠它找到自己的所有键，切换数据源时整批清掉。
class ComicFeedCache {
  ComicFeedCache({FeedCacheBackend? store})
      : _store = store ?? FeedCacheStore.instance;

  static const prefix = 'comic_feed_v1:';

  final FeedCacheBackend _store;

  Future<ComicSearchResult?> read(String key) async {
    final value = await _store.read('$prefix$key');
    if (value == null) return null;
    try {
      return _fromJson(value);
    } catch (_) {
      // 解析失败按没有缓存处理：缓存只是用来顶一下，坏了就重新拉。
      return null;
    }
  }

  /// 写盘失败不算错误：写不进去最坏的后果是下次多打一次站点。
  Future<void> write(String key, ComicSearchResult result) async {
    try {
      await _store.write('$prefix$key', _toJson(result));
    } catch (_) {}
  }

  /// 清掉本缓存的所有键。切换数据源后旧源的列表不该再出现。
  Future<void> clear() async {
    await _store.removeWhere((key) => key.startsWith(prefix));
  }

  static Map<String, dynamic> _toJson(ComicSearchResult result) => {
        'items': result.items.map((item) => item.toJson()).toList(),
        'page': result.page,
        'totalPages': result.totalPages,
      };

  static ComicSearchResult _fromJson(Map<String, dynamic> json) => ComicSearchResult(
        items: ((json['items'] as List?) ?? const [])
            .whereType<Map>()
            .map((item) => ComicCard.fromJson(Map<String, dynamic>.from(item)))
            .toList(),
        page: (json['page'] as num?)?.toInt() ?? 1,
        totalPages: (json['totalPages'] as num?)?.toInt() ?? 1,
      );
}
