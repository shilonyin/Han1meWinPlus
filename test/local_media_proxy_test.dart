import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/local_media_proxy.dart';

void main() {
  group('LocalMediaProxy.isProgressiveNetworkUrl', () {
    test('仅对渐进式远程媒体地址启用桥接', () {
      expect(
        LocalMediaProxy.isProgressiveNetworkUrl(
          'https://vdownload.hembed.com/1781-720p.mp4?secure=abc',
        ),
        isTrue,
      );
      expect(
        LocalMediaProxy.isProgressiveNetworkUrl('https://cdn.example/video.m3u8'),
        isFalse,
      );
      expect(
        LocalMediaProxy.isProgressiveNetworkUrl('https://cdn.example/video.mpd'),
        isFalse,
      );
      expect(
        LocalMediaProxy.isProgressiveNetworkUrl('http://127.0.0.1:8080/a.mp4'),
        isFalse,
      );
      expect(
        LocalMediaProxy.isProgressiveNetworkUrl('/local/video.mp4'),
        isFalse,
      );
    });
  });

  group('LocalMediaProxy 流式转发', () {
    late HttpServer upstream;
    late LocalMediaProxy proxy;
    final payload = utf8.encode('0123456789ABCDEF');
    String? lastReferer;
    String? lastRange;
    String? lastCookie;
    late Completer<void> slowUpstreamEnded;
    var slowChunksSent = 0;

    setUp(() async {
      lastReferer = null;
      lastRange = null;
      lastCookie = null;
      slowUpstreamEnded = Completer<void>();
      slowChunksSent = 0;
      upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      upstream.listen((request) async {
        lastReferer = request.headers.value(HttpHeaders.refererHeader);
        lastRange = request.headers.value(HttpHeaders.rangeHeader);
        lastCookie = request.headers.value(HttpHeaders.cookieHeader);

        if (request.uri.path == '/slow') {
          request.response.headers.set(HttpHeaders.contentTypeHeader, 'video/mp4');
          request.response.headers.contentLength = 1024 * 1024;
          request.response.headers.chunkedTransferEncoding = false;
          request.response.persistentConnection = false;
          request.response.statusCode = HttpStatus.ok;
          final rawSocket = await request.response.detachSocket(writeHeaders: true);
          var peerClosed = false;
          unawaited(
            rawSocket.done.catchError((Object _) {}).whenComplete(() {
              peerClosed = true;
            }),
          );
          final readSub = rawSocket.listen(
            (_) {},
            onError: (Object _) => peerClosed = true,
            onDone: () => peerClosed = true,
            cancelOnError: true,
          );
          try {
            // 持续推流模拟大视频源，客户端中途断开后代理应立刻取消上游订阅并断开 TCP。
            for (var i = 0; i < 256 && !peerClosed; i++) {
              rawSocket.add(List<int>.filled(4096, 65));
              await rawSocket.flush();
              slowChunksSent++;
              await Future<void>.delayed(const Duration(milliseconds: 30));
            }
            if (!peerClosed) {
              await rawSocket.close();
            } else {
              rawSocket.destroy();
            }
          } catch (_) {
            rawSocket.destroy();
          } finally {
            await readSub.cancel().catchError((Object _) {});
            if (!slowUpstreamEnded.isCompleted) slowUpstreamEnded.complete();
          }
          return;
        }

        if (request.uri.path == '/redirect') {
          request.response.statusCode = HttpStatus.found;
          request.response.headers.set(
            HttpHeaders.locationHeader,
            'http://localhost:${upstream.port}/video.mp4',
          );
          await request.response.close();
          return;
        }

        request.response.headers.set(HttpHeaders.contentTypeHeader, 'video/mp4');
        request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');

        final range = request.headers.value(HttpHeaders.rangeHeader);
        if (range != null && range.startsWith('bytes=')) {
          final parts = range.substring('bytes='.length).split('-');
          final start = int.parse(parts[0]);
          final end = parts[1].isEmpty ? payload.length - 1 : int.parse(parts[1]);
          final slice = payload.sublist(start, end + 1);
          request.response.statusCode = HttpStatus.partialContent;
          request.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$end/${payload.length}',
          );
          request.response.headers.contentLength = slice.length;
          if (request.method != 'HEAD') request.response.add(slice);
          await request.response.close();
          return;
        }

        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentLength = payload.length;
        if (request.method != 'HEAD') request.response.add(payload);
        await request.response.close();
      });
      proxy = LocalMediaProxy.forTesting();
    });

    tearDown(() async {
      await proxy.close();
      await upstream.close(force: true);
    });

    test('支持 GET、Range 206 分片、HEAD 与请求头透传', () async {
      final reg = await proxy.register(
        'http://127.0.0.1:${upstream.port}/video.mp4',
        headers: const {'Referer': 'https://hanime1.me/watch?v=1781'},
      );
      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      final fullReq = await client.getUrl(Uri.parse(reg.proxyUrl));
      final fullRes = await fullReq.close();
      final fullBytes = await fullRes.fold<List<int>>([], (a, b) => a..addAll(b));
      expect(fullRes.statusCode, HttpStatus.ok);
      expect(utf8.decode(fullBytes), '0123456789ABCDEF');
      expect(lastReferer, 'https://hanime1.me/watch?v=1781');

      final rangeReq = await client.getUrl(Uri.parse(reg.proxyUrl));
      rangeReq.headers.set(HttpHeaders.rangeHeader, 'bytes=4-7');
      final rangeRes = await rangeReq.close();
      final rangeBytes = await rangeRes.fold<List<int>>([], (a, b) => a..addAll(b));
      expect(rangeRes.statusCode, HttpStatus.partialContent);
      expect(rangeRes.headers.value(HttpHeaders.contentRangeHeader), 'bytes 4-7/16');
      expect(utf8.decode(rangeBytes), '4567');
      expect(lastRange, 'bytes=4-7');

      final headReq = await client.headUrl(Uri.parse(reg.proxyUrl));
      final headRes = await headReq.close();
      await headRes.drain<void>();
      expect(headRes.statusCode, HttpStatus.ok);
      expect(headRes.headers.contentLength, 16);
    });

    test('跨主机重定向时不透传 Cookie，注销令牌后拒绝访问', () async {
      final reg = await proxy.register(
        'http://127.0.0.1:${upstream.port}/redirect',
        headers: const {
          'Referer': 'https://hanime1.me/watch?v=1781',
          'Cookie': 'session=secret',
        },
      );
      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      final req = await client.getUrl(Uri.parse(reg.proxyUrl));
      final res = await req.close();
      await res.drain<void>();
      expect(res.statusCode, HttpStatus.ok);
      expect(lastReferer, 'https://hanime1.me/watch?v=1781');
      expect(lastCookie, isNull);

      proxy.unregister(reg.token);
      final afterReq = await client.getUrl(Uri.parse(reg.proxyUrl));
      final afterRes = await afterReq.close();
      await afterRes.drain<void>();
      expect(afterRes.statusCode, HttpStatus.notFound);
    });

    test('客户端中途断开慢流后代理干净收尾且后续请求正常', () async {
      final reg = await proxy.register('http://127.0.0.1:${upstream.port}/slow');
      final uri = Uri.parse(reg.proxyUrl);

      final socket = await Socket.connect(uri.host, uri.port);
      socket.write('GET ${uri.path} HTTP/1.1\r\nHost: ${uri.host}:${uri.port}\r\n\r\n');
      await socket.flush();
      final firstChunk = Completer<void>();
      final sub = socket.listen((data) {
        if (data.isNotEmpty && !firstChunk.isCompleted) {
          firstChunk.complete();
        }
      });
      await firstChunk.future.timeout(
        const Duration(seconds: 2),
        onTimeout: () => throw TimeoutException('waiting for firstChunk'),
      );
      await sub.cancel();
      socket.destroy();

      // 上游连接应当被代理立即中止，而不是悬挂到测试结束。
      await slowUpstreamEnded.future.timeout(
        const Duration(seconds: 3),
        onTimeout: () => throw TimeoutException('waiting for slowUpstreamEnded, slowChunksSent=$slowChunksSent'),
      );
      expect(slowChunksSent, lessThan(20));

      // 中途强断后，同一代理仍能立刻响应新的正常请求且不遗留挂死状态。
      final okReg = await proxy.register('http://127.0.0.1:${upstream.port}/video.mp4');
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final req = await client.getUrl(Uri.parse(okReg.proxyUrl));
      final res = await req.close();
      final body = await res.fold<List<int>>([], (a, b) => a..addAll(b));
      expect(res.statusCode, HttpStatus.ok);
      expect(utf8.decode(body), '0123456789ABCDEF');
    });
  });

  group('LocalMediaProxy 预热与开放 Range 无缝拼接', () {
    late HttpServer upstream;
    late LocalMediaProxy proxy;
    late List<int> payload;
    final recordedRanges = <String?>[];

    setUp(() async {
      recordedRanges.clear();
      // 400 KB 确定性字节序列（大于 256 KB 预热头缓存，强制覆盖头部直吐 + 尾部拼接路径）。
      payload = List<int>.generate(400 * 1024, (i) => (i * 17 + (i >> 7)) & 0xFF);
      upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      upstream.listen((request) async {
        final range = request.headers.value(HttpHeaders.rangeHeader);
        recordedRanges.add(range);
        final total = payload.length;
        if (range != null && range.startsWith('bytes=')) {
          final parts = range.substring('bytes='.length).split('-');
          final start = int.parse(parts[0]);
          final end = parts.length > 1 && parts[1].isNotEmpty
              ? int.parse(parts[1]).clamp(start, total - 1)
              : total - 1;
          final slice = payload.sublist(start, end + 1);
          request.response.statusCode = HttpStatus.partialContent;
          request.response.headers.set(HttpHeaders.contentTypeHeader, 'video/mp4');
          request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
          request.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$end/$total',
          );
          request.response.headers.contentLength = slice.length;
          request.response.add(slice);
          await request.response.close();
          return;
        }
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.set(HttpHeaders.contentTypeHeader, 'video/mp4');
        request.response.headers.contentLength = total;
        request.response.add(payload);
        await request.response.close();
      });
      proxy = LocalMediaProxy.forTesting();
    });

    tearDown(() async {
      await proxy.close();
      await upstream.close(force: true);
    });

    test('预热后闭合 Range 零上游命中，开放 Range: bytes=0- 头部直吐并无缝拼接尾部', () async {
      final sourceUrl = 'http://127.0.0.1:${upstream.port}/movie.mp4';
      await proxy.warmUp(sourceUrl, allowLoopbackForTest: true);
      expect(recordedRanges, ['bytes=0-262143']);

      final reg = await proxy.register(sourceUrl);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      // 1. 闭合小区间完全落在前 256KB 预热缓存内 → 0 新增上游请求。
      final reqSmall = await client.getUrl(Uri.parse(reg.proxyUrl));
      reqSmall.headers.set(HttpHeaders.rangeHeader, 'bytes=0-4095');
      final resSmall = await reqSmall.close();
      final bodySmall = await resSmall.fold<List<int>>([], (a, b) => a..addAll(b));
      expect(resSmall.statusCode, HttpStatus.partialContent);
      expect(bodySmall, orderedEquals(payload.sublist(0, 4096)));
      expect(recordedRanges.length, 1);

      // 2. 开放区间 bytes=0-（mpv 典型首包请求）→ 头部 256KB 直吐 + 尾部仅拉 262144-409599。
      final reqOpen = await client.getUrl(Uri.parse(reg.proxyUrl));
      reqOpen.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');
      final resOpen = await reqOpen.close();
      final bodyOpen = await resOpen.fold<List<int>>([], (a, b) => a..addAll(b));
      expect(resOpen.statusCode, HttpStatus.partialContent);
      expect(bodyOpen.length, payload.length);
      expect(bodyOpen, orderedEquals(payload));
      expect(recordedRanges.length, 2);
      expect(recordedRanges.last, 'bytes=262144-${payload.length - 1}');
    });
  });

  group('LocalMediaProxy 多并发分块预读、尾块预热与内存 LRU', () {
    late HttpServer upstream;
    late LocalMediaProxy proxy;
    late List<int> bigPayload;
    final recordedRanges = <String?>[];
    var non206BytesServed = 0;

    setUp(() async {
      recordedRanges.clear();
      non206BytesServed = 0;
      // 3MB 负载（不含 'moov' 字节序列，触发 moov-at-end 尾预热 + 多并发 1MB 滑窗预读）。
      bigPayload = List<int>.generate(
        3 * 1024 * 1024,
        (i) => (i * 13 + (i >> 9)) & 0x7F,
      );
      upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      upstream.listen((request) async {
        final range = request.headers.value(HttpHeaders.rangeHeader);
        recordedRanges.add(range);

        if (request.uri.path == '/no-range.mp4') {
          // 模拟不支持 Range 的 CDN 返回 200 整文件。
          request.response.statusCode = HttpStatus.ok;
          request.response.headers.set(HttpHeaders.contentTypeHeader, 'video/mp4');
          request.response.headers.contentLength = 4 * 1024 * 1024;
          request.response.headers.chunkedTransferEncoding = false;
          request.response.persistentConnection = false;
          final sock = await request.response.detachSocket(writeHeaders: true);
          var closed = false;
          unawaited(sock.done.catchError((Object _) {}).whenComplete(() => closed = true));
          final sub = sock.listen((_) {}, onDone: () => closed = true, onError: (_) => closed = true);
          try {
            for (var i = 0; i < 256 && !closed; i++) {
              sock.add(List<int>.filled(16384, 7));
              await sock.flush();
              non206BytesServed += 16384;
              await Future<void>.delayed(const Duration(milliseconds: 10));
            }
          } catch (_) {
          } finally {
            await sub.cancel().catchError((Object _) {});
            sock.destroy();
          }
          return;
        }

        final total = bigPayload.length;
        if (range != null && range.startsWith('bytes=')) {
          final parts = range.substring('bytes='.length).split('-');
          final start = int.parse(parts[0]);
          final end = parts.length > 1 && parts[1].isNotEmpty
              ? int.parse(parts[1]).clamp(start, total - 1)
              : total - 1;
          final slice = bigPayload.sublist(start, end + 1);
          request.response.statusCode = HttpStatus.partialContent;
          request.response.headers.set(HttpHeaders.contentTypeHeader, 'video/mp4');
          request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
          request.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$end/$total',
          );
          request.response.headers.contentLength = slice.length;
          request.response.add(slice);
          await request.response.close();
          return;
        }
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentLength = total;
        request.response.add(bigPayload);
        await request.response.close();
      });
      proxy = LocalMediaProxy.forTesting();
    });

    tearDown(() async {
      await proxy.close();
      await upstream.close(force: true);
    });

    test('大文件预热自动探测尾段，开放区间走并发分块拉取且二次回拖命中内存 LRU', () async {
      final sourceUrl = 'http://127.0.0.1:${upstream.port}/big.mp4';
      await proxy.warmUp(sourceUrl, allowLoopbackForTest: true);
      // 等待异步尾块预热落入内存缓存。
      await Future<void>.delayed(const Duration(milliseconds: 150));

      final reg = await proxy.register(sourceUrl);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      // 1. 尾段查询（moov-at-end）零新增上游请求直接命中内存。
      final countBeforeTail = recordedRanges.length;
      final tailReq = await client.getUrl(Uri.parse(reg.proxyUrl));
      final tailStart = bigPayload.length - 4096;
      tailReq.headers.set(
        HttpHeaders.rangeHeader,
        'bytes=$tailStart-${bigPayload.length - 1}',
      );
      final tailRes = await tailReq.close();
      final tailBytes = await tailRes.fold<List<int>>([], (a, b) => a..addAll(b));
      expect(tailRes.statusCode, HttpStatus.partialContent);
      expect(tailBytes, orderedEquals(bigPayload.sublist(tailStart)));
      expect(recordedRanges.length, countBeforeTail);

      // 2. 开放区间 bytes=0- 走多并发 1MB 分块滑窗完整无损拼接。
      final openReq = await client.getUrl(Uri.parse(reg.proxyUrl));
      openReq.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');
      final openRes = await openReq.close();
      final openBytes = await openRes.fold<List<int>>([], (a, b) => a..addAll(b));
      expect(openRes.statusCode, HttpStatus.partialContent);
      expect(openBytes.length, bigPayload.length);
      expect(openBytes, orderedEquals(bigPayload));

      // 3. 回拖中段（1MB~1MB+4095）直接命中内存分块 LRU，零新增上游请求。
      final countBeforeSeek = recordedRanges.length;
      final midStart = 1024 * 1024;
      final midReq = await client.getUrl(Uri.parse(reg.proxyUrl));
      midReq.headers.set(
        HttpHeaders.rangeHeader,
        'bytes=$midStart-${midStart + 4095}',
      );
      final midRes = await midReq.close();
      final midBytes = await midRes.fold<List<int>>([], (a, b) => a..addAll(b));
      expect(midRes.statusCode, HttpStatus.partialContent);
      expect(midBytes, orderedEquals(bigPayload.sublist(midStart, midStart + 4096)));
      expect(recordedRanges.length, countBeforeSeek);
    });

    test('warmUp 遇非 206 整文件回包时立即中止，不拖完大文件挤爆带宽', () async {
      final sourceUrl = 'http://127.0.0.1:${upstream.port}/no-range.mp4';
      await proxy.warmUp(sourceUrl, allowLoopbackForTest: true);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(non206BytesServed, lessThan(512 * 1024));
    });
  });
}
