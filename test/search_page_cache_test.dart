import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/local/feed_cache_store.dart';
import 'package:han1me_win_plus/src/data/local/search_page_cache.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_api.dart';
import 'package:han1me_win_plus/src/domain/models/video.dart';

class _MemoryBackend implements FeedCacheBackend {
  final data = <String, Map<String, dynamic>>{};

  @override
  Future<Map<String, dynamic>?> read(String key) async => data[key];

  @override
  Future<void> write(String key, Map<String, dynamic> value) async {
    data[key] = value;
  }

  @override
  Future<void> removeWhere(bool Function(String key) test) async {
    data.removeWhere((key, _) => test(key));
  }
}

void main() {
  test('分类首屏缓存按结构化数据写读，结果字段不丢', () async {
    final backend = _MemoryBackend();
    final cache = SearchPageCache(store: backend);
    const result = SearchResult(
      items: [
        VideoCard(
          id: 'v1',
          title: '标题',
          coverUrl: 'https://example.com/v1.jpg',
          duration: '24:00',
        ),
      ],
      page: 2,
      totalPages: 5,
    );

    await cache.write('search_page_v1:k', result);
    final read = await cache.read('search_page_v1:k');

    expect(read?.page, 2);
    expect(read?.totalPages, 5);
    expect(read?.items.single.id, 'v1');
    expect(read?.items.single.duration, '24:00');
    expect(backend.data['search_page_v1:k']?['items'], isA<List>());
  });
}
