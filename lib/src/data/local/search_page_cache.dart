import 'dart:convert';

import '../../domain/models/video.dart';
import '../remote/han1me_api.dart';
import 'preferences_store.dart';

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
  static const _prefix = 'search_page_v1:';
  static const _ttl = Duration(minutes: 3);

  /// 单次磁盘读写的上限。见 [read] 的说明。
  static const _ioTimeout = Duration(milliseconds: 200);
  final _preferences = PreferencesStore.instance;

  /// 缓存键：站点 + 规范化后的全部查询条件。
  ///
  /// 标签要排序后再拼：同一组标签换个点选顺序是同一页，不该各存一份。
  static String keyFor({required String baseUrl, required String text, required String genre, required String sort, required String date, required String duration, required List<String> tags, required bool broad, required String type, required String author}) {
    final normalizedTags = [...tags]..sort();
    return '$_prefix$baseUrl|q=$text|g=$genre|s=$sort|d=$date|du=$duration|t=${normalizedTags.join(',')}'
        '|b=${broad ? 1 : 0}|ty=$type|a=$author';
  }

  /// 读缓存。**必须带超时**：缓存是「能省一次等待」，不能反过来变成新的等待。
  ///
  /// 两个真实场景：磁盘慢或 `preferences.json` 被别的进程占用时文件 IO 会卡住；
  /// widget 测试的 fake-async 环境里真实文件 IO 更是永远不完成。超时后当作没有缓存，
  /// 页面走正常请求，最坏只是少省一次等待。
  Future<SearchResult?> read(String key) async {
    try {
      final raw = await _preferences
          .getString(key)
          .timeout(_ioTimeout, onTimeout: () => null);
      if (raw == null) return null;
      final decoded = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final ts = decoded['ts'] as int? ?? 0;
      if (DateTime.now().millisecondsSinceEpoch - ts > _ttl.inMilliseconds) return null;
      final items = (decoded['items'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => VideoCard.fromJson(Map<String, dynamic>.from(item)))
          .toList();
      if (items.isEmpty) return null;
      return SearchResult(items: items, page: decoded['page'] as int? ?? 1, totalPages: decoded['totalPages'] as int? ?? 1);
    } catch (_) {
      return null;
    }
  }

  /// 写盘失败不算错误：缓存只是「下次能省一次等待」。
  Future<void> write(String key, SearchResult result) async {
    try {
      await _preferences
          .setString(
        key,
        jsonEncode({
          'ts': DateTime.now().millisecondsSinceEpoch,
          'page': result.page,
          'totalPages': result.totalPages,
          'items': result.items.map((video) => video.toJson()).toList(),
        }),
      )
          .timeout(_ioTimeout, onTimeout: () {});
    } catch (_) {
      // 写不进去就算了，数据本身已经返回给界面。
    }
  }
}
