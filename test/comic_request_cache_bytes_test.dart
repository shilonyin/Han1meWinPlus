// 回归：`ComicRequestCache` 的字节总量上限。
//
// `response['body']` 存的是完整响应体（列表 JSON 单条几十到几百 KB，图片是二进制），
// 只限条数（200）时能占几十 MB —— 实测 20 分钟里私有内存从 612MB 涨到 933MB，
// 这一层是其中一个来源。
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/features/comics/comic_request_cache.dart';

void main() {
  Map<String, dynamic> response(int bytes) => {'status': 200, 'body': Uint8List(bytes)};

  test('字节数随写入累加', () {
    final cache = ComicRequestCache(maxEntries: 100);
    cache.put('a', response(1000), '');
    expect(cache.bytes, 1000);
    cache.put('b', response(500), '');
    expect(cache.bytes, 1500);
  });

  test('同 key 覆盖不会重复计字节', () {
    final cache = ComicRequestCache(maxEntries: 100);
    cache.put('a', response(1000), '');
    cache.put('a', response(400), '');
    expect(cache.bytes, 400, reason: '覆盖时要先减掉旧条目');
  });

  test('超字节上限时淘汰最早的条目', () {
    final cache = ComicRequestCache(maxEntries: 100, maxBytes: 2500);
    cache.put('a', response(1000), '');
    cache.put('b', response(1000), '');
    cache.put('c', response(1000), '');
    // 三条 3000 > 2500，写第三条前要淘汰最早的 'a'。
    expect(cache.bytes, lessThanOrEqualTo(2500));
    expect(cache.take('a', {}), isFalse, reason: '最早的应该被淘汰');
    expect(cache.take('b', {}), isTrue);
  });

  test('单条就超上限时不收', () {
    final cache = ComicRequestCache(maxEntries: 100, maxBytes: 1000);
    cache.put('big', response(5000), '');
    expect(cache.bytes, 0, reason: '收进去会立刻把其他条目全挤掉');
    expect(cache.take('big', {}), isFalse);
  });

  test('drop 同步扣减字节', () {
    final cache = ComicRequestCache(maxEntries: 100);
    cache.put('a', response(1000), '');
    cache.drop('a');
    expect(cache.bytes, 0);
  });

  test('clear 归零', () {
    final cache = ComicRequestCache(maxEntries: 100);
    cache.put('a', response(1000), '');
    cache.put('b', response(1000), '');
    cache.clear();
    expect(cache.bytes, 0);
  });

  test('bypass 的 take 也要扣字节', () {
    final cache = ComicRequestCache(maxEntries: 100);
    cache.put('a', response(1000), '');
    expect(cache.take('a', {}, bypass: true), isFalse);
    expect(cache.bytes, 0);
  });

  test('过期淘汰走同一条路，字节不泄漏', () {
    final cache = ComicRequestCache(
      maxEntries: 100,
      expiry: Duration.zero,
    );
    cache.put('a', response(1000), '');
    // 写入时间已过 expiry，revalidate 应该清掉它。
    expect(cache.revalidate('a'), Revalidation.none);
    expect(cache.bytes, 0);
  });

  test('条数上限仍然生效', () {
    final cache = ComicRequestCache(maxEntries: 2);
    cache.put('a', response(10), '');
    cache.put('b', response(10), '');
    cache.put('c', response(10), '');
    expect(cache.take('a', {}), isFalse);
    expect(cache.take('c', {}), isTrue);
  });

  test('字符串正文按 UTF-8 估算', () {
    final cache = ComicRequestCache(maxEntries: 100);
    cache.put('a', {'status': 200, 'body': 'x' * 100}, '');
    expect(cache.bytes, greaterThan(100), reason: '中文字符占 3 字节，按 length*3 估');
  });

  test('默认上限是 48MB', () {
    expect(ComicRequestCache().maxBytes, 48 << 20);
  });
}
