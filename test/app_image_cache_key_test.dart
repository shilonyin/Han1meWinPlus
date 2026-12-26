import 'dart:convert';
import 'dart:io';

// 封面缓存 key：去掉服务端现算的签名参数。
//
// 守的是一个实测到的问题：`secure` 的形态是 `<签名>,<过期时间戳>`，后半段由服务器
// 处理该请求时生成，所以同一个视频每次抓页面拿到的封面 URL 都不同。缓存 key 用完整
// URL 时，磁盘缓存永远不命中 —— 实测缓存目录里 167 个文件只有 113 份唯一内容，
// 54 组是同一张图存了两份（两次启动各下一遍），首屏封面因此每次都要重新下载。
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/features/shared/app_image_cache.dart';
import 'package:http/http.dart' as http;

class _FakeImageClient extends http.BaseClient {
  _FakeImageClient(this._handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request)
  _handler;
  final requestedUrls = <String>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    requestedUrls.add(request.url.toString());
    return _handler(request);
  }
}

void main() {
  test('去掉 secure 签名，保留路径', () {
    expect(
      imageCacheKey('https://vdownload.hembed.com/image/thumbnail/406505h.jpg?secure=HzeyCoSjt2znyaMukMeOjA==,1793414118'),
      'https://vdownload.hembed.com/image/thumbnail/406505h.jpg',
    );
  });

  test('同一张图的两个不同签名 → 同一个 key（这是本函数存在的理由）', () {
    const a = 'https://vdownload.hembed.com/image/thumbnail/406505h.jpg?secure=AAA,1793414118';
    const b = 'https://vdownload.hembed.com/image/thumbnail/406505h.jpg?secure=BBB,1793999999';
    expect(imageCacheKey(a), imageCacheKey(b));
  });

  test('不同图片仍然区分开', () {
    const a = 'https://vdownload.hembed.com/image/thumbnail/406505h.jpg?secure=AAA,1';
    const b = 'https://vdownload.hembed.com/image/thumbnail/166761h.jpg?secure=AAA,1';
    expect(imageCacheKey(a), isNot(imageCacheKey(b)));
  });

  test('无查询串的 URL 原样返回', () {
    const url = 'https://vdownload.hembed.com/image/thumbnail/406505h.jpg';
    expect(imageCacheKey(url), url);
  });

  test('有意义的参数被保留（只去签名类）', () {
    expect(
      imageCacheKey('https://example.com/a.jpg?w=480&secure=XYZ,1'),
      'https://example.com/a.jpg?w=480',
    );
  });

  test('多个签名参数一起去掉', () {
    expect(
      imageCacheKey('https://example.com/a.jpg?token=t&expires=123&sign=s'),
      'https://example.com/a.jpg',
    );
  });

  test('解析不了或非 URL 的输入原样返回（宁可退化成按完整 URL 缓存）', () {
    expect(imageCacheKey('not a url'), 'not a url');
    expect(imageCacheKey(''), '');
  });

  group('Hero 封面原图（Picacg 图床代理地址）', () {
    // 图床形态：/tobeimg/<签名>/rs:fill:300:400:0/g:sm/<原图地址的 URL-safe base64>。
    // 签名不参与解析，这里用占位。
    const original = 'https://storage1.picacomic.com/static/cf7c8f4d-263f-47a1-a850-b80d02630e7e.jpg';
    const proxied =
        'https://storage1.picacomic.com/static/tobeimg/SIGNATURE_PLACEHOLDER_0000000000000000000/rs:fill:300:400:0/g:sm/aHR0cHM6Ly9zdG9yYWdlMS5waWNhY29taWMuY29tL3N0YXRpYy9jZjdjOGY0ZC0yNjNmLTQ3YTEtYTg1MC1iODBkMDI2MzBlN2UuanBn.jpg';

    test('解出内嵌的原图地址', () {
      expect(heroCoverUrlOf(proxied), original);
    });

    test('末尾没有扩展名后缀时同样能解', () {
      final bare = proxied.replaceFirst(RegExp(r'[.]jpg$'), '');
      expect(heroCoverUrlOf(bare), original);
    });

    test('截掉了跟在后面的查询串', () {
      expect(heroCoverUrlOf('$proxied?x=1'), original);
    });

    test('不是这个形态的地址原样返回', () {
      for (final url in const [
        original,
        'https://uploads.mangadex.org/covers/abc/abc.jpg',
        'https://vdownload.hembed.com/image/thumbnail/406505h.jpg?secure=A==,1',
        '',
        'https://storage1.picacomic.com/static/tobeimg/only-signature/',
      ]) {
        expect(heroCoverUrlOf(url), url);
      }
    });

    test('解不出 http 开头的图片地址时退回原地址', () {
      final bogus =
          'https://storage1.picacomic.com/static/tobeimg/sig/rs:fill:300:400:0/g:sm/${base64Url.encode(utf8.encode('not a url'))}';
      expect(heroCoverUrlOf(bogus), bogus);
    });
  });

  group('图片 URL 合法性与防盗链签名过期判定', () {
    test('拦截空串、相对路径与非 http(s) 地址', () {
      expect(isValidNetworkImageUrl(''), isFalse);
      expect(isValidNetworkImageUrl('   '), isFalse);
      expect(isValidNetworkImageUrl('a'), isFalse);
      expect(isValidNetworkImageUrl('/image/thumbnail/1.jpg'), isFalse);
      expect(isValidNetworkImageUrl('file:///C:/a.jpg'), isFalse);
      expect(isValidNetworkImageUrl('https://vdownload.hembed.com/a.jpg'), isTrue);
      expect(isValidNetworkImageUrl('http://127.0.0.1:8080/a.jpg'), isTrue);
    });

    test('识别 CDN77 secure 与 expires 时间戳是否过期', () {
      final now = DateTime.utc(2026, 12, 21, 15, 40, 0);
      final expiredSec = (now.millisecondsSinceEpoch ~/ 1000) - 60;
      final nearSec = (now.millisecondsSinceEpoch ~/ 1000) + 10;
      final freshSec = (now.millisecondsSinceEpoch ~/ 1000) + 3600;

      expect(
        isSignedImageUrlExpired(
          'https://vdownload.hembed.com/image/thumbnail/409655h.jpg?secure=abc==,$expiredSec',
          now: now,
        ),
        isTrue,
      );
      expect(
        isSignedImageUrlExpired(
          'https://vdownload.hembed.com/image/thumbnail/409655h.jpg?secure=abc==,$nearSec',
          now: now,
        ),
        isTrue,
        reason: '剩余不足 30 秒缓冲窗口也按即将过期处理',
      );
      expect(
        isSignedImageUrlExpired(
          'https://vdownload.hembed.com/image/thumbnail/409655h.jpg?secure=abc==,$freshSec',
          now: now,
        ),
        isFalse,
      );
      expect(
        isSignedImageUrlExpired(
          'https://example.com/a.jpg?expires=$expiredSec',
          now: now,
        ),
        isTrue,
      );
      expect(
        isSignedImageUrlExpired('https://example.com/plain.jpg', now: now),
        isFalse,
      );
    });
  });

  group('图片客户端 410 负缓存与空 URI 防护', () {
    test('同一失效 URL 返回 410 后在 TTL 内短路，换新签名立刻放行', () async {
      var now = DateTime.utc(2026, 12, 21, 15, 40, 0);
      late _FakeImageClient inner;
      final client = createProxyAwareImageClient(
        clock: () => now,
        directClientFactory: () => inner = _FakeImageClient((request) async {
          final status = request.url.query.contains('old')
              ? HttpStatus.gone
              : HttpStatus.ok;
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            status,
            request: request,
          );
        }),
      );
      addTearDown(client.close);

      final expiredUri = Uri.parse(
        'https://1497203185.rsc.cdn77.org/image/thumbnail/409655h.jpg?secure=old,1797310218',
      );
      final freshUri = Uri.parse(
        'https://1497203185.rsc.cdn77.org/image/thumbnail/409655h.jpg?secure=new,1799999999',
      );

      final r1 = await client.get(expiredUri);
      final r2 = await client.get(expiredUri);
      expect(r1.statusCode, HttpStatus.gone);
      expect(r2.statusCode, HttpStatus.gone);
      expect(inner.requestedUrls, [expiredUri.toString()], reason: '二次请求应直接命中 410 负缓存');

      final rFresh = await client.get(freshUri);
      expect(rFresh.statusCode, HttpStatus.ok);
      expect(inner.requestedUrls.length, 2, reason: '换新签名 URL 必须放行');

      now = now.add(const Duration(minutes: 11));
      final rAfterTtl = await client.get(expiredUri);
      expect(rAfterTtl.statusCode, HttpStatus.gone);
      expect(inner.requestedUrls.length, 3, reason: '超过负缓存 TTL 后允许重新探测');
    });

    test('404 与 422 失效图片在 TTL 内短路并保留原状态码，500 不缓存', () async {
      var now = DateTime.utc(2026, 12, 26, 19, 43, 0);
      late _FakeImageClient inner;
      final client = createProxyAwareImageClient(
        clock: () => now,
        directClientFactory: () => inner = _FakeImageClient((request) async {
          final path = request.url.path;
          final status = path.contains('missing')
              ? HttpStatus.notFound
              : path.contains('bad-proxy')
              ? HttpStatus.unprocessableEntity
              : HttpStatus.internalServerError;
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            status,
            request: request,
          );
        }),
      );
      addTearDown(client.close);

      final uri404 = Uri.parse(
        'https://example.com/static/missing.jpg?secure=a,1',
      );
      final uri404NewSign = Uri.parse(
        'https://example.com/static/missing.jpg?secure=b,2',
      );
      final uri422 = Uri.parse('https://example.com/static/bad-proxy.jpg');
      final uri500 = Uri.parse('https://example.com/static/flaky.jpg');

      expect((await client.get(uri404)).statusCode, HttpStatus.notFound);
      expect((await client.get(uri404NewSign)).statusCode, HttpStatus.notFound);
      expect((await client.get(uri422)).statusCode, HttpStatus.unprocessableEntity);
      expect((await client.get(uri422)).statusCode, HttpStatus.unprocessableEntity);
      expect((await client.get(uri500)).statusCode, HttpStatus.internalServerError);
      expect((await client.get(uri500)).statusCode, HttpStatus.internalServerError);

      expect(
        inner.requestedUrls,
        [
          uri404.toString(),
          uri422.toString(),
          uri500.toString(),
          uri500.toString(),
        ],
        reason: '404（含换签同图）与 422 应各只发起一次上游请求，500 临时错误不进负缓存',
      );
    });

    test('空或无 host URI 不会触发底层请求', () async {
      var hits = 0;
      final client = createProxyAwareImageClient(
        directClientFactory: () => _FakeImageClient((request) async {
          hits++;
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            HttpStatus.ok,
            request: request,
          );
        }),
      );
      addTearDown(client.close);

      final res = await client.get(Uri.parse(''));
      expect(res.statusCode, HttpStatus.badRequest);
      expect(hits, 0);
    });

    testWidgets('AppCachedNetworkImage 遇到空 URL 直接渲染占位而不创建 CachedNetworkImage', (
      tester,
    ) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: AppCachedNetworkImage(
            imageUrl: '',
            placeholder: (_, __) => const Text('EMPTY_PLACEHOLDER'),
          ),
        ),
      );
      expect(find.text('EMPTY_PLACEHOLDER'), findsOneWidget);
      expect(find.byType(CachedNetworkImage), findsNothing);
    });
  });
}
