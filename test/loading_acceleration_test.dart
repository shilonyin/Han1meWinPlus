import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/local/author_id_cache.dart';
import 'package:han1me_win_plus/src/data/local/feed_cache_store.dart';
import 'package:han1me_win_plus/src/data/local/search_page_cache.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_http_client.dart';
import 'package:han1me_win_plus/src/domain/models/video.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_api.dart';

class _MemStore implements FeedCacheBackend {
  final map = <String, Map<String, dynamic>>{};

  @override
  Future<Map<String, dynamic>?> read(String key) async => map[key];

  @override
  Future<void> write(String key, Map<String, dynamic> value) async {
    map[key] = value;
  }

  @override
  Future<void> removeWhere(bool Function(String key) test) async {
    map.removeWhere((key, _) => test(key));
  }
}

void main() {
  tearDown(() {
    Han1meHttpClient.clearPermanentOriginRedirects();
    AuthorIdCache.clearMemory();
  });

  group('Han1meHttpClient 永久 301/308 origin 记忆', () {
    test('记录同路径 301/308 跨域名跳转并自动改写后续请求，不误伤 302 与跨路径跳', () {
      Han1meHttpClient.recordPermanentOriginRedirect(
        Uri.parse('https://hanime1.com/watch?v=123'),
        Uri.parse('https://hanime1.me/watch?v=123'),
        HttpStatus.movedPermanently,
      );
      final rewritten = Han1meHttpClient.applyPermanentOriginRedirect(
        Uri.parse('https://hanime1.com/search?page=2'),
      );
      expect(rewritten.toString(), 'https://hanime1.me/search?page=2');

      // 临时 302 不应写入永久表。
      Han1meHttpClient.recordPermanentOriginRedirect(
        Uri.parse('https://temp.example/a'),
        Uri.parse('https://other.example/a'),
        HttpStatus.found,
      );
      expect(
        Han1meHttpClient.applyPermanentOriginRedirect(
          Uri.parse('https://temp.example/b'),
        ).host,
        'temp.example',
      );

      // 路径改变（如跳登录页）不应写入整站永久表。
      Han1meHttpClient.recordPermanentOriginRedirect(
        Uri.parse('https://login.example/profile'),
        Uri.parse('https://auth.example/login'),
        HttpStatus.permanentRedirect,
      );
      expect(
        Han1meHttpClient.applyPermanentOriginRedirect(
          Uri.parse('https://login.example/home'),
        ).host,
        'login.example',
      );
    });
  });

  group('AuthorIdCache 作者 ID 缓存', () {
    test('内存写入并持久化到后端，清空内存后仍可从磁盘恢复', () async {
      final store = _MemStore();
      AuthorIdCache.remember('https://hanime1.me', 'The Peak', '605056', store: store);
      expect(AuthorIdCache.peek('https://hanime1.me', 'the peak'), '605056');

      AuthorIdCache.clearMemory();
      expect(AuthorIdCache.peek('https://hanime1.me', 'The Peak'), isNull);

      final restored = await AuthorIdCache.read(
        'https://hanime1.me',
        'THE PEAK',
        store: store,
      );
      expect(restored, '605056');
    });
  });

  group('SearchPageCache SWR 新鲜度区分', () {
    test('3 分钟内为新鲜命中，超过 3 分钟仍在 24 小时内为 stale 命中，超 24 小时失效', () async {
      final store = _MemStore();
      final cache = SearchPageCache(store: store);
      const sample = SearchResult(
        items: [VideoCard(id: 'v1', title: '测试', coverUrl: 'https://a.test/1.jpg')],
        page: 1,
        totalPages: 3,
      );
      await cache.write('k', sample);

      final fresh = await cache.readWithFreshness('k');
      expect(fresh, isNotNull);
      expect(fresh!.isFresh, isTrue);

      // 回拨时间戳至 10 分钟前 → stale 命中，普通 read 返回 null。
      store.map['k']!['ts'] =
          DateTime.now().subtract(const Duration(minutes: 10)).millisecondsSinceEpoch;
      final stale = await cache.readWithFreshness('k');
      expect(stale, isNotNull);
      expect(stale!.isFresh, isFalse);
      expect(await cache.read('k'), isNull);

      // 回拨时间戳至 25 小时前 → 完全失效。
      store.map['k']!['ts'] =
          DateTime.now().subtract(const Duration(hours: 25)).millisecondsSinceEpoch;
      expect(await cache.readWithFreshness('k'), isNull);
    });
  });
}
