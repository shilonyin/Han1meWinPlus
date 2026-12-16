// 回归测试：阅读区列表要有缓存，进入时先显示旧内容、后台刷新（SWR）。
//
// 背景：`readingFeedProvider` 原先只等网络，每次进阅读区都先转圈直到源站回来。
// 旁边的 `comicHomeProvider` 早就是「先用缓存、后台刷新」，列表却一直没有。
// 这里守三件事：
//   1. 按分类 / 排序 / 搜索词分键存取，互不串；
//   2. 没有缓存时返回 null，让界面走骨架屏；
//   3. 清空后所有键都没了（切换数据源时用）。
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/local/comic_feed_cache.dart';
import 'package:han1me_win_plus/src/data/local/feed_cache_store.dart';
import 'package:han1me_win_plus/src/domain/models/comic.dart';
import 'package:han1me_win_plus/src/features/comics/comic_pages.dart' show feedWithCache;

ComicSearchResult _result(String title) => ComicSearchResult(
  items: [ComicCard(id: 'a', title: title, coverUrl: 'https://example.invalid/a.jpg')],
  page: 1,
  totalPages: 2,
);

class _MemoryStore implements FeedCacheBackend {
  final _data = <String, Map<String, dynamic>>{};

  @override
  Future<Map<String, dynamic>?> read(String key) async {
    final value = _data[key];
    return value == null ? null : Map<String, dynamic>.from(value);
  }

  @override
  Future<void> write(String key, Map<String, dynamic> value) async {
    _data[key] = Map<String, dynamic>.from(value);
  }

  @override
  Future<void> removeWhere(bool Function(String key) test) async {
    _data.removeWhere((key, _) => test(key));
  }
}

void main() {
  late ComicFeedCache cache;

  setUp(() {
    cache = ComicFeedCache(store: _MemoryStore());
  });

  test('写入后按同一组参数能读回', () async {
    await cache.write('feed:popular:1', _result('热门'));

    final read = await cache.read('feed:popular:1');

    expect(read?.items.single.title, '热门');
    expect(read?.totalPages, 2);
  });

  test('不同参数分键，互不串', () async {
    await cache.write('feed:popular:1', _result('热门'));
    await cache.write('feed:latest:1', _result('最新'));

    expect((await cache.read('feed:popular:1'))?.items.single.title, '热门');
    expect((await cache.read('feed:latest:1'))?.items.single.title, '最新');
    expect(await cache.read('feed:other:1'), isNull);
  });

  test('没有缓存时返回 null，让界面走骨架屏', () async {
    expect(await cache.read('feed:never:1'), isNull);
  });

  group('feedWithCache', () {
    test('有缓存时立刻返回缓存，网络回来后通知刷新并写盘', () async {
      var written = 0;
      ComicSearchResult? notified;
      final result = await feedWithCache(
        () async => _result('旧'),
        (_) async => written += 1,
        () async => _result('新'),
        onRefresh: (fresh) => notified = fresh,
        onRefreshError: (_) => fail('刷新成功不该报错'),
      );

      expect(result.items.single.title, '旧');
      // 后台刷新是异步的，让事件循环转一圈再检查。
      await Future<void>.delayed(Duration.zero);
      expect(notified?.items.single.title, '新');
      expect(written, 1);
    });

    test('缓存命中后刷新失败，错误必须传到调用方', () async {
      // 这是审查时抓到的隐患：错误若被吞掉，页面会一直停在旧缓存，
      // 源站挂了用户也看不见，也没有重试入口。
      Object? reported;
      await feedWithCache(
        () async => _result('旧'),
        (_) async {},
        () => Future<ComicSearchResult>.error(StateError('源站 502')),
        onRefresh: (_) => fail('刷新失败不该通知成功'),
        onRefreshError: (error) => reported = error,
      );

      await Future<void>.delayed(Duration.zero);
      expect(reported, isA<StateError>());
    });

    test('没有缓存时等同网络结果，失败原样抛出', () async {
      await expectLater(
        feedWithCache(
          () async => null,
          (_) async {},
          () => Future<ComicSearchResult>.error(StateError('源站 502')),
          onRefresh: (_) {},
          onRefreshError: (_) => fail('没缓存时错误由返回的 future 表达'),
        ),
        throwsStateError,
      );
    });
  });

  test('清空后所有键都没了，且不碰别的键', () async {
    final store = _MemoryStore();
    cache = ComicFeedCache(store: store);
    await cache.write('feed:popular:1', _result('热门'));
    await store.write('other:key', {'keep': true});

    await cache.clear();

    expect(await cache.read('feed:popular:1'), isNull);
    expect(await store.read('other:key'), {'keep': true});
  });
}
