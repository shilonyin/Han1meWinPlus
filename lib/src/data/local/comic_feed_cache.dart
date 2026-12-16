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

  // 只留近期访问的分区与分类，内存命中时不用等磁盘或微任务才能画出卡片。
  final _recent = <String, ({DateTime expires, ComicSearchResult result})>{};
  static const _capacity = 12;

  ComicSearchResult? recent(String key) {
    final entry = _recent.remove(key);
    if (entry == null || !DateTime.now().isBefore(entry.expires)) return null;
    _recent[key] = entry;
    return entry.result;
  }

  void remember(String key, ComicSearchResult result) {
    if (result.items.isEmpty) return;
    _recent.remove(key);
    _recent[key] = (expires: DateTime.now().add(const Duration(minutes: 5)), result: result);
    if (_recent.length > _capacity) _recent.remove(_recent.keys.first);
  }

  void forget(String key) => _recent.remove(key);

  Future<ComicSearchResult?> read(String key) async => (await snapshot(key))?.result;

  Future<({ComicSearchResult result, bool fresh})?> snapshot(String key) async {
    try {
      final value = await _store.read('$prefix$key');
      if (value == null) return null;
      final savedAt = value['savedAt'] as int? ?? 0;
      final age = DateTime.now().millisecondsSinceEpoch - savedAt;
      final result = _fromJson(value);
      // 旧版把分区总页数写死为 1。允许探测下一页，单页源会直接返回空结果。
      final legacy = savedAt == 0 && key.startsWith('custom:') && result.totalPages == 1;
      return (
        result: legacy ? ComicSearchResult(items: result.items, page: 1, totalPages: 2) : result,
        fresh: age >= 0 && age < const Duration(minutes: 10).inMilliseconds,
      );
    } catch (_) {
      return null;
    }
  }

  /// 写盘失败不算错误：写不进去最坏的后果是下次多打一次站点。
  Future<void> write(String key, ComicSearchResult result, {DateTime? savedAt}) async {
    try {
      await _store.write('$prefix$key', {
        ..._toJson(result),
        'savedAt': (savedAt ?? DateTime.now()).millisecondsSinceEpoch,
      });
    } catch (_) {}
  }

  /// 清掉本缓存的所有键。切换数据源后旧源的列表不该再出现。
  Future<void> clear() async {
    _recent.clear();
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
