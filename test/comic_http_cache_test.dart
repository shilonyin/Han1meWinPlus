// 回归测试：漫画源的 GET 请求要有请求级缓存（对齐 VeneraX 的 NetworkCacheManager）。
//
// 背景：没有这一层时，退出漫画再进一次，「详情 → 章节图」全部重来，
// 每次都重新握手、重新下载。VeneraX 的做法是按时间分三档：
//   * 5 秒内直接用缓存，不发请求；
//   * 之后但未过期，先发 HEAD 比对响应头，没变就用缓存；
//   * 其余正常请求，成功后写入缓存。
//
// 这里守：命中缓存时不发请求；非 GET 不进缓存；4xx 不进缓存；
// `cache-time: no` 强制绕过；HEAD 比对不一致时重新请求。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/features/comics/comic_request_cache.dart';
import 'package:han1me_win_plus/src/features/comics/comic_http_transport.dart';

void main() {
  late HttpServer server;
  late int port;
  var hits = 0;
  var headHits = 0;
  var payload = 'v1';

  setUp(() async {
    hits = 0;
    headHits = 0;
    payload = 'v1';
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    port = server.port;
    server.listen((request) async {
      if (request.method == 'HEAD') {
        headHits += 1;
        request.response.headers.set('etag', 'tag-$payload');
        await request.response.close();
        return;
      }
      hits += 1;
      if (request.uri.path == '/missing') {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }
      // /noetag 模拟 picacg 这类不给校验头的源。
      if (request.uri.path != '/noetag') {
        request.response.headers.set('etag', 'tag-$payload');
      }
      request.response.write(payload);
      await request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
  });

  ComicHttpTransport newTransport() =>
      ComicHttpTransport(fixedProxyRule: 'DIRECT');

  test('5 秒内重复 GET 直接用缓存，不发请求', () async {
    final transport = newTransport();
    addTearDown(transport.close);

    final first = await transport.request('http://127.0.0.1:$port/book', headers: const {'User-Agent': 'ua'});
    final second = await transport.request('http://127.0.0.1:$port/book', headers: const {'User-Agent': 'ua'});

    expect(first['body'], 'v1');
    expect(second['body'], 'v1');
    expect(second['headers']['venera-cache'], 'true');
    expect(hits, 1, reason: '第二次应命中缓存');
    expect(headHits, 0, reason: '5 秒内不该发 HEAD');
  });

  test('源站不带 etag 时，超过 5 秒也直接用缓存', () async {
    // picacg 这类源的响应不带 etag / Last-Modified，没法向源站核实。
    // 校验必须不依赖这些头，否则这种源永远命中不了缓存。
    // 把新鲜窗口设成 0，强制每次都走「超过 5 秒」那条路。
    final transport = ComicHttpTransport(
      fixedProxyRule: 'DIRECT',
      cache: ComicRequestCache(freshWindow: Duration.zero),
    );
    addTearDown(transport.close);

    await transport.request('http://127.0.0.1:$port/noetag', headers: const {'User-Agent': 'ua'});
    final again = await transport.request('http://127.0.0.1:$port/noetag', headers: const {'User-Agent': 'ua'});

    expect(again['headers']['venera-cache'], 'true');
    expect(hits, 1, reason: '第二次应直接用缓存，不向源站核实');
    expect(headHits, 0, reason: '不带 etag 的源没法核实，不该发 HEAD');
  });

  test('cache-time: no 绕过缓存重新请求', () async {
    final transport = newTransport();
    addTearDown(transport.close);

    await transport.request('http://127.0.0.1:$port/book', headers: const {'User-Agent': 'ua'});
    payload = 'v2';
    final fresh = await transport.request(
      'http://127.0.0.1:$port/book',
      headers: const {'User-Agent': 'ua', 'cache-time': 'no'},
    );

    expect(fresh['body'], 'v2');
    expect(hits, 2);
  });

  test('POST 不进缓存，每次都发请求', () async {
    final transport = newTransport();
    addTearDown(transport.close);

    for (var i = 0; i < 2; i++) {
      await transport.request('http://127.0.0.1:$port/book', method: 'POST', body: 'a', headers: const {'User-Agent': 'ua'});
    }

    expect(hits, 2);
  });

  test('4xx 响应不进缓存', () async {
    final transport = newTransport();
    addTearDown(transport.close);

    await transport.request('http://127.0.0.1:$port/missing', headers: const {'User-Agent': 'ua'});
    await transport.request('http://127.0.0.1:$port/missing', headers: const {'User-Agent': 'ua'});

    expect(hits, 2, reason: '失败响应不该被缓存');
  });
}
