// 回归测试：漫画源的 HTTP 传输层不能每个请求都冷启动。
//
// 背景：`VeneraJsEngine._http` 原先每次请求都 `new Dio()` + `new HttpClient()`，
// 且从不 `close()`，还要跑一次 `reg query` 解析代理。进一本漫画要
//「详情 → 章节图 → 逐页」连续好几次请求，这些固定开销每次重付，
// 就是「阅读区打开慢」里客户端能修的那部分。VeneraX 的做法是全局单例，
// 这里对齐它。
//
// 这里守三件事：
//   1. 多次请求共用同一个底层 HttpClient（工厂只被调用一次）；
//   2. 请求头、方法、正文与响应都原样送达，状态码不在传输层抛异常；
//   3. 网络出错时返回 `error` 而不是抛异常（JS 侧靠这个字段判断成败）。
//
// 不在这里数 TCP 连接数：`dart:io` 的 keep-alive 行为随平台与对端而变，
// 用它做断言会得到不稳定的红。连接池是否复用由「工厂只调用一次」来保证。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/features/comics/comic_http_transport.dart';

void main() {
  late HttpServer server;
  late int port;
  final bodies = <String>[];

  setUp(() async {
    bodies.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    port = server.port;
    server.listen((request) async {
      final text = await utf8.decoder.bind(request).join();
      bodies.add(
        '${request.method} ${request.uri.path}'
        '${text.isEmpty ? '' : '|$text'}'
        '|ua=${request.headers.value(HttpHeaders.userAgentHeader) ?? ''}'
        '|x=${request.headers.value('x-test') ?? ''}',
      );
      if (request.uri.path == '/not-there') {
        request.response.statusCode = HttpStatus.notFound;
        request.response.write('missing');
        await request.response.close();
        return;
      }
      request.response.headers.set('x-reply', 'yes');
      request.response.write('ok:${request.uri.path}');
      await request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
  });

  test('多次请求共用同一个底层 HttpClient', () async {
    var created = 0;
    HttpClient? first;
    final transport = ComicHttpTransport(
      clientFactory: () {
        created += 1;
        return first ??= HttpClient();
      },
    );
    addTearDown(transport.close);

    for (var i = 0; i < 4; i += 1) {
      final result = await transport.request(
        'http://127.0.0.1:$port/p$i',
        headers: const {'User-Agent': 'comic-ua', 'x-test': 'v1'},
      );
      expect(result['error'], isNull, reason: '第 $i 次请求不该出错');
      expect(result['status'], 200);
      expect(result['body'], 'ok:/p$i');
    }

    // 守卫的核心：4 次请求只建了一个 HttpClient。每次冷启动的话这里是 4。
    expect(created, 1, reason: '底层客户端应只创建一次并复用');
    expect(
      bodies.take(4).every((line) => line.endsWith('|ua=comic-ua|x=v1')),
      isTrue,
    );
  });

  test('响应头原样返回，POST 正文送达，404 不抛异常', () async {
    final transport = ComicHttpTransport();
    addTearDown(transport.close);

    final posted = await transport.request(
      'http://127.0.0.1:$port/submit',
      method: 'POST',
      body: 'a=1',
      headers: const {'User-Agent': 'comic-ua'},
    );

    expect(posted['status'], 200);
    expect((posted['headers'] as Map)['x-reply'], 'yes');
    expect(bodies, contains('POST /submit|a=1|ua=comic-ua|x='));

    final missing = await transport.request(
      'http://127.0.0.1:$port/not-there',
      headers: const {'User-Agent': 'comic-ua'},
    );
    expect(missing['error'], isNull, reason: '4xx 应原样返回状态码');
    expect(missing['status'], 404);
  });

  test('连接失败时返回 error 而不抛异常', () async {
    // 固定直连：否则开发机的 HTTPS_PROXY 会替这个不可路由地址「连上」。
    final transport = ComicHttpTransport(fixedProxyRule: 'DIRECT');
    addTearDown(transport.close);

    // 用一个格式合法但不可路由的地址：不依赖「刚关的端口不会被复用」
    // 这种平台相关的假设（Windows 上刚关的端口可能立刻被别的进程接手）。
    final result = await transport.request(
      'http://10.255.255.1:9/x',
      connectTimeout: const Duration(seconds: 1),
    );

    expect(result['error'], isNotNull);
    expect(result['status'], isNull);
  });

  test('快速连续显式切换代理时，慢返回的旧规则不会覆盖最新代理设置', () async {
    final slowFirst = Completer<String>();
    final fastSecond = Completer<String>();
    var calls = 0;
    final transport = ComicHttpTransport(
      proxyResolver: ({mode, custom}) {
        calls += 1;
        return calls == 1 ? slowFirst.future : fastSecond.future;
      },
    );
    addTearDown(transport.close);

    final firstFuture = transport.resetProxy(
      mode: 'custom',
      custom: 'http://127.0.0.1:1111',
    );
    final secondFuture = transport.resetProxy(mode: 'direct');

    // 后发起的切换先完成，再让更早发起的旧切换迟到返回。
    fastSecond.complete('DIRECT');
    await secondFuture;
    expect(transport.activeProxyRule, 'DIRECT');

    slowFirst.complete('PROXY 127.0.0.1:1111; DIRECT');
    await firstFuture;
    expect(
      transport.activeProxyRule,
      'DIRECT',
      reason: '旧的慢请求绝不能反向覆盖较新的代理规则',
    );
  });

  test('close() 后在途的 resetProxy 完成时不得恢复适配器或重建客户端', () async {
    final pendingResolve = Completer<String>();
    var clientCreated = 0;
    final transport = ComicHttpTransport(
      clientFactory: () {
        clientCreated += 1;
        return HttpClient();
      },
      proxyResolver: ({mode, custom}) => pendingResolve.future,
    );

    final adapterBefore = transport.debugHttpClientAdapter;
    final resetFuture = transport.resetProxy(
      mode: 'custom',
      custom: 'http://127.0.0.1:7890',
    );
    transport.close();

    pendingResolve.complete('PROXY 127.0.0.1:7890; DIRECT');
    await resetFuture;

    expect(transport.activeProxyRule, isNull, reason: '已关闭后不得写入新代理规则');
    expect(
      identical(transport.debugHttpClientAdapter, adapterBefore),
      isTrue,
      reason: '已关闭后不得替换恢复 httpClientAdapter',
    );
    expect(clientCreated, 0, reason: '已关闭后不得新建底层 HttpClient');
  });
}
