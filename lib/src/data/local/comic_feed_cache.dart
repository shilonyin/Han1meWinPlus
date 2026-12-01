import 'dart:convert';

import '../../domain/models/comic.dart';
import 'preferences_store.dart';

/// 缓存层的最小键值接口。
///
/// 抽出来是为了让 [ComicFeedCache] 能在测试里接一个内存实现：`PreferencesStore` 是
/// 进程级单例、读写真实磁盘，没有测试入口，而缓存逻辑本身只依赖这几个操作。
abstract class FeedStore {
  Future<String?> getString(String key);
  Future<void> setString(String key, String value);
  Future<void> remove(String key);
  Future<Set<String>> getKeys();
}

class _PreferencesFeedStore implements FeedStore {
  final _preferences = PreferencesStore.instance;

  @override
  Future<String?> getString(String key) => _preferences.getString(key);
  @override
  Future<void> setString(String key, String value) => _preferences.setString(key, value);
  @override
  Future<void> remove(String key) => _preferences.remove(key);
  @override
  Future<Set<String>> getKeys() => _preferences.getKeys();
}

/// 阅读区列表的磁盘缓存，让进入时先显示上次的内容、再后台刷新。
///
/// 阅读区列表原先只等网络，每次进去都先转圈到源站回来；旁边的首页榜单早就是
///「先用缓存、后台刷新」，列表却一直没有。按分类 / 排序 / 搜索词分键，互不串。
///
/// 前缀固定：[clear] 靠它找到自己的所有键，切换数据源时整批清掉。
class ComicFeedCache {
  ComicFeedCache({FeedStore? store}) : _store = store ?? _PreferencesFeedStore();

  static const prefix = 'comic_feed_v1:';

  final FeedStore _store;

  Future<ComicSearchResult?> read(String key) async {
    final value = await _store.getString('$prefix$key');
    if (value == null) return null;
    try {
      return _fromJson(Map<String, dynamic>.from(jsonDecode(value) as Map));
    } catch (_) {
      // 解析失败按没有缓存处理：缓存只是用来顶一下，坏了就重新拉。
      return null;
    }
  }

  /// 写盘失败不算错误：写不进去最坏的后果是下次多打一次站点。
  Future<void> write(String key, ComicSearchResult result) async {
    try {
      await _store.setString('$prefix$key', jsonEncode(_toJson(result)));
    } catch (_) {}
  }

  /// 清掉本缓存的所有键。切换数据源后旧源的列表不该再出现。
  Future<void> clear() async {
    final keys = await _store.getKeys();
    for (final key in keys.where((k) => k.startsWith(prefix))) {
      await _store.remove(key);
    }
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
