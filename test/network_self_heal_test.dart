import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/remote/address_ranker.dart';
import 'package:han1me_win_plus/src/data/remote/ech_service.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_http_client.dart';
import 'package:han1me_win_plus/src/data/remote/windows_connection_factory.dart';
import 'package:han1me_win_plus/src/data/remote/windows_http_overrides.dart';
import 'package:han1me_win_plus/src/features/shared/app_image_cache.dart';
import 'package:http/http.dart' as http;

Uint8List _fakeEchConfig(List<int> payload) {
  final out = Uint8List(payload.length + 2);
  out[0] = (payload.length >> 8) & 0xff;
  out[1] = payload.length & 0xff;
  out.setRange(2, out.length, payload);
  return out;
}

class _StubClient extends http.BaseClient {
  _StubClient(this._handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request)
  _handler;
  final requestedUris = <Uri>[];
  var closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    requestedUris.add(request.url);
    return _handler(request);
  }

  @override
  void close() {
    closed = true;
    super.close();
  }
}

WindowsHttpOverrides _directOverrides({bool useEch = true}) =>
    WindowsHttpOverrides(
      proxy: 'DIRECT',
      useBuiltInHosts: true,
      useDoh: false,
      dohPreset: 'cf-gateway',
      dohCustomUrl: '',
      dohBootstrapIps: '',
      dohTimeoutSeconds: 5,
      useEch: useEch,
    );

void main() {
  late HttpOverrides? prevOverrides;

  setUp(() async {
    prevOverrides = HttpOverrides.current;
    await AddressRanker.instance.clear();
    AddressRanker.instance.enabled = true;
    Han1meHttpClient.resetConnectionsForTesting();
    Han1meHttpClient.clearPermanentOriginRedirects();
    EchDoh.invalidateAll();
    NativeEchBridge.debugReset();
  });

  tearDown(() {
    HttpOverrides.global = prevOverrides;
    Han1meHttpClient.resetConnectionsForTesting();
    Han1meHttpClient.clearPermanentOriginRedirects();
    EchDoh.debugQueryOverride = null;
    EchDoh.invalidateAll();
    NativeEchBridge.debugReset();
  });

  group('H2+ECH 403 边缘节点轮换与连接池重置', () {
    test('内置候选地址池已排除持续返回 403 的 ECH 专属 IP', () {
      expect(
        WindowsConnectionFactory.builtInAddresses,
        isNot(contains('104.16.132.229')),
      );
      expect(
        WindowsConnectionFactory.builtInAddresses,
        isNot(contains('104.16.133.229')),
      );
    });

    test('GET 收到 403 时驱逐该 IP、重置连接池并排除后换备用 IP 拿到 200', () async {
      HttpOverrides.global = _directOverrides();
      EchDoh.putRetryConfig('hanime1.me', _fakeEchConfig([0xfe, 0x0d, 1, 2]));
      Han1meHttpClient.debugSystemProxyResolver = () async => 'DIRECT';

      var resetCount = 0;
      NativeEchBridge.debugResetPoolOverride = () => resetCount++;

      final seenIpsPerAttempt = <List<String>>[];
      late String rejectedIp;
      NativeEchBridge.debugHttpOverride = ({
        required method,
        required url,
        required host,
        required port,
        required ips,
        required headers,
        required body,
        required echConfig,
        required timeout,
        required allowBadCert,
      }) async {
        seenIpsPerAttempt.add(List<String>.from(ips));
        if (seenIpsPerAttempt.length == 1) {
          rejectedIp = ips.first;
          return NativeEchHttpResult(
            statusCode: HttpStatus.forbidden,
            headers: const {},
            bodyBytes: Uint8List.fromList(utf8.encode('403 blocked')),
            winnerIp: rejectedIp,
            protocol: 'h2',
            connectMs: 217,
            totalMs: 320,
          );
        }
        return NativeEchHttpResult(
          statusCode: HttpStatus.ok,
          headers: const {'content-type': ['text/html; charset=utf-8']},
          bodyBytes: Uint8List.fromList(utf8.encode('<html>healthy</html>')),
          winnerIp: '104.16.0.1',
          protocol: 'h2',
          connectMs: 135,
          totalMs: 260,
        );
      };

      final response = await Han1meHttpClient().get('https://hanime1.me/');

      expect(response.statusCode, HttpStatus.ok);
      expect(response.body, '<html>healthy</html>');
      expect(seenIpsPerAttempt.length, 2);
      expect(seenIpsPerAttempt[0], contains(rejectedIp));
      expect(seenIpsPerAttempt[1], isNot(contains(rejectedIp)));
      expect(resetCount, 1);
      expect(
        AddressRanker.instance.failedFor('hanime1.me'),
        contains(rejectedIp),
      );
      expect(
        AddressRanker.instance.rankedFor('hanime1.me').containsKey(rejectedIp),
        isFalse,
      );
      expect(AddressRanker.instance.rankedFor('hanime1.me')['104.16.0.1'], 135);
    });

    test('POST 收到 403 不自动重放，但仍驱逐坏 IP 且不记成功', () async {
      HttpOverrides.global = _directOverrides();
      EchDoh.putRetryConfig('hanime1.me', _fakeEchConfig([0xfe, 0x0d, 3, 4]));
      Han1meHttpClient.debugSystemProxyResolver = () async => 'DIRECT';

      var resetCount = 0;
      NativeEchBridge.debugResetPoolOverride = () => resetCount++;
      var calls = 0;
      late String rejectedIp;
      NativeEchBridge.debugHttpOverride = ({
        required method,
        required url,
        required host,
        required port,
        required ips,
        required headers,
        required body,
        required echConfig,
        required timeout,
        required allowBadCert,
      }) async {
        calls++;
        rejectedIp = ips.first;
        return NativeEchHttpResult(
          statusCode: HttpStatus.forbidden,
          headers: const {},
          bodyBytes: Uint8List.fromList(utf8.encode('403')),
          winnerIp: rejectedIp,
          protocol: 'h2',
          connectMs: 180,
          totalMs: 240,
        );
      };

      final response = await Han1meHttpClient().post(
        'https://hanime1.me/like',
        const {'v': '1'},
      );

      expect(response.statusCode, HttpStatus.forbidden);
      expect(calls, 1);
      expect(resetCount, 1);
      expect(
        AddressRanker.instance.failedFor('hanime1.me'),
        contains(rejectedIp),
      );
      expect(AddressRanker.instance.rankedFor('hanime1.me'), isEmpty);
    });
  });

  group('直连 403 与 WebView CF 质询的系统代理出口对齐自愈', () {
    test('直连换 IP 仍 403 且系统代理可用时自动切换并记忆，代理异常后自动恢复直连', () async {
      HttpOverrides.global = _directOverrides();
      EchDoh.putRetryConfig('hanime1.me', _fakeEchConfig([0xfe, 0x0d, 5, 6]));
      Han1meHttpClient.debugSystemProxyResolver =
          () async => 'PROXY 127.0.0.1:7897';

      var nativeCalls = 0;
      var nativeShouldPass = false;
      NativeEchBridge.debugHttpOverride = ({
        required method,
        required url,
        required host,
        required port,
        required ips,
        required headers,
        required body,
        required echConfig,
        required timeout,
        required allowBadCert,
      }) async {
        nativeCalls++;
        if (nativeShouldPass) {
          return NativeEchHttpResult(
            statusCode: HttpStatus.ok,
            headers: const {},
            bodyBytes: Uint8List.fromList(utf8.encode('direct-back')),
            winnerIp: ips.first,
            protocol: 'h2',
            connectMs: 110,
            totalMs: 150,
          );
        }
        return NativeEchHttpResult(
          statusCode: HttpStatus.forbidden,
          headers: const {},
          bodyBytes: Uint8List.fromList(utf8.encode('cf-403')),
          winnerIp: ips.first,
          protocol: 'h2',
          connectMs: 180,
          totalMs: 220,
        );
      };

      var proxyCalls = 0;
      var proxyBroken = false;
      Han1meHttpClient.debugSystemProxyRequestOverride = ({
        required url,
        required method,
        data,
        headers,
        responseCharset,
        required json,
        required followRedirects,
        required proxyRule,
      }) async {
        proxyCalls++;
        expect(proxyRule, 'PROXY 127.0.0.1:7897');
        if (proxyBroken) {
          throw const SocketException('proxy closed');
        }
        return Han1meHttpResponse(
          statusCode: HttpStatus.ok,
          body: 'proxy-ok',
          headers: const {},
          url: url,
        );
      };

      final client = Han1meHttpClient();
      // 第 1 次：直连 3 次边缘 IP 均 403 → 自动切系统代理拿到 200 并开启 15 分钟对齐。
      final r1 = await client.get('https://hanime1.me/');
      expect(r1.statusCode, HttpStatus.ok);
      expect(r1.body, 'proxy-ok');
      expect(nativeCalls, 3);
      expect(proxyCalls, 1);
      expect(Han1meHttpClient.isDirectProxyFallback('hanime1.me'), isTrue);
      expect(Han1meHttpClient.isDirectProxyFallback('hanime1.com'), isTrue);

      // 第 2 次：直接命中对齐窗口走系统代理，不重复撞直连 403。
      final r2 = await client.get('https://hanime1.me/search');
      expect(r2.statusCode, HttpStatus.ok);
      expect(nativeCalls, 3);
      expect(proxyCalls, 2);

      // 第 3 次：模拟系统代理中途关闭 → 自动清除对齐窗口并回落直连 ECH 成功。
      proxyBroken = true;
      nativeShouldPass = true;
      final r3 = await client.get('https://hanime1.me/watch?v=1');
      expect(r3.statusCode, HttpStatus.ok);
      expect(r3.body, 'direct-back');
      expect(Han1meHttpClient.isDirectProxyFallback('hanime1.me'), isFalse);
      expect(nativeCalls, 4);
    });

    test('markCloudflareVerifiedViaWebView 仅在直连且存在系统代理时开启对齐，切网络设置后清空', () async {
      HttpOverrides.global = _directOverrides();
      var resetCount = 0;
      NativeEchBridge.debugResetPoolOverride = () => resetCount++;

      // 无系统代理时不开启对齐。
      Han1meHttpClient.debugSystemProxyResolver = () async => 'DIRECT';
      expect(
        await Han1meHttpClient.markCloudflareVerifiedViaWebView(
          'https://hanime1.me/',
        ),
        isFalse,
      );
      expect(Han1meHttpClient.isDirectProxyFallback('hanime1.me'), isFalse);
      expect(resetCount, 0);

      // 直连模式 + 检测到系统代理 → 开启站群对齐并清空原生连接池。
      Han1meHttpClient.debugSystemProxyResolver =
          () async => 'PROXY 127.0.0.1:7897';
      expect(
        await Han1meHttpClient.markCloudflareVerifiedViaWebView(
          'https://hanime1.com/',
        ),
        isTrue,
      );
      expect(Han1meHttpClient.isDirectProxyFallback('hanime1.me'), isTrue);
      expect(resetCount, 1);

      // 切换网络设置后自动清空对齐窗口。
      await Han1meHttpClient().setNetworkSettings(
        useBuiltInHosts: false,
        useDoh: false,
        dohPreset: 'cf-gateway',
        dohCustomUrl: '',
        dohBootstrapIps: '',
        dohTimeoutSeconds: 5,
        proxyMode: 'direct',
        useEch: true,
      );
      expect(Han1meHttpClient.isDirectProxyFallback('hanime1.me'), isFalse);
    });
  });

  group('图片客户端直连连续超时重置与降级回退', () {
    test('直连 CDN77 连续失败 2 次后重置直连池、切代理并还原规范域名，3 分钟后自动恢复', () async {
      HttpOverrides.global = _directOverrides();
      var now = DateTime.utc(2026, 12, 27, 16, 0, 0);
      final directClients = <_StubClient>[];
      final proxyClients = <_StubClient>[];
      var directShouldFail = true;

      final client = createProxyAwareImageClient(
        clock: () => now,
        systemProxyResolver: () async => 'PROXY 127.0.0.1:7897',
        directClientFactory: () {
          late _StubClient stub;
          stub = _StubClient((request) async {
            if (directShouldFail) {
              throw TimeoutException('stalled socket');
            }
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              HttpStatus.ok,
              request: request,
            );
          });
          directClients.add(stub);
          return stub;
        },
        proxyClientFactory: (rule) {
          expect(rule, 'PROXY 127.0.0.1:7897');
          final stub = _StubClient((request) async {
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              HttpStatus.ok,
              request: request,
            );
          });
          proxyClients.add(stub);
          return stub;
        },
      );
      addTearDown(client.close);

      final altUri = Uri.parse(
        'https://1497203185.rsc.cdn77.org/image/thumbnail/406505h.jpg?secure=abc,1',
      );
      final expectedCanonicalUri = Uri.parse(
        'https://vdownload.hembed.com/image/thumbnail/406505h.jpg?secure=abc,1',
      );

      // 第 1 次直连超时：正常抛错，不提前切代理。
      await expectLater(client.get(altUri), throwsA(isA<TimeoutException>()));
      expect(directClients.length, 1);
      expect(directClients.first.closed, isFalse);
      expect(proxyClients, isEmpty);

      // 第 2 次直连超时：关闭旧直连池，立即通过系统代理 + 还原规范域名抢救成功！
      final r2 = await client.get(altUri);
      expect(r2.statusCode, HttpStatus.ok);
      expect(directClients.first.closed, isTrue);
      expect(proxyClients.length, 1);
      expect(proxyClients.first.requestedUris, [expectedCanonicalUri]);

      // 第 3 次请求在 3 分钟窗口内：直接走代理，不再撞直连。
      final r3 = await client.get(altUri);
      expect(r3.statusCode, HttpStatus.ok);
      expect(directClients.length, 1);
      expect(proxyClients.first.requestedUris.length, 2);

      // 超过 3 分钟后自动恢复直连并使用全新直连 client。
      now = now.add(const Duration(minutes: 4));
      directShouldFail = false;
      final r4 = await client.get(altUri);
      expect(r4.statusCode, HttpStatus.ok);
      expect(directClients.length, 2);
      expect(directClients.last.requestedUris, [altUri]);
    });

    test('无系统代理时，CDN77 连续失败 2 次后重置连接池并回退原域名 vdownload.hembed.com', () async {
      HttpOverrides.global = _directOverrides();
      final directClients = <_StubClient>[];

      final client = createProxyAwareImageClient(
        systemProxyResolver: () async => 'DIRECT',
        directClientFactory: () {
          final stub = _StubClient((request) async {
            if (request.url.host == '1497203185.rsc.cdn77.org') {
              throw const SocketException('cdn77 edge blackhole');
            }
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              HttpStatus.ok,
              request: request,
            );
          });
          directClients.add(stub);
          return stub;
        },
      );
      addTearDown(client.close);

      final altUri = Uri.parse(
        'https://1497203185.rsc.cdn77.org/image/thumbnail/123.jpg?secure=x,1',
      );

      await expectLater(client.get(altUri), throwsA(isA<SocketException>()));
      final recovered = await client.get(altUri);
      expect(recovered.statusCode, HttpStatus.ok);
      expect(directClients.length, 2);
      expect(directClients.first.closed, isTrue);
      expect(directClients.last.requestedUris.single.host, 'vdownload.hembed.com');
    });

    test('全局代理已启用时，连续失败仅重置连接池而不重复走同一代理回退', () async {
      HttpOverrides.global = WindowsHttpOverrides(
        proxy: 'PROXY 127.0.0.1:7897',
        useBuiltInHosts: false,
        useDoh: false,
        dohPreset: 'cf-gateway',
        dohCustomUrl: '',
        dohBootstrapIps: '',
        dohTimeoutSeconds: 5,
        useEch: false,
      );
      final directClients = <_StubClient>[];
      var proxyFactoryCalls = 0;

      final client = createProxyAwareImageClient(
        systemProxyResolver: () async => 'PROXY 127.0.0.1:7897',
        directClientFactory: () {
          final stub = _StubClient((request) async {
            throw TimeoutException('proxy timeout');
          });
          directClients.add(stub);
          return stub;
        },
        proxyClientFactory: (rule) {
          proxyFactoryCalls++;
          return _StubClient((request) async {
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              HttpStatus.ok,
              request: request,
            );
          });
        },
      );
      addTearDown(client.close);

      final uri = Uri.parse('https://example.com/cover.jpg');
      await expectLater(client.get(uri), throwsA(isA<TimeoutException>()));
      await expectLater(client.get(uri), throwsA(isA<TimeoutException>()));
      expect(directClients.first.closed, isTrue);
      expect(proxyFactoryCalls, 0);
    });

    test('系统代理端口变更且 TTL 过期后，旧代理客户端会被关闭并按新规则重建', () async {
      HttpOverrides.global = _directOverrides();
      var now = DateTime.utc(2026, 12, 27, 16, 10, 0);
      var currentRule = 'PROXY 127.0.0.1:7897';
      final createdRules = <String>[];
      final proxyClients = <_StubClient>[];

      final client = createProxyAwareImageClient(
        clock: () => now,
        systemProxyResolver: () async => currentRule,
        proxyClientFactory: (rule) {
          createdRules.add(rule);
          final stub = _StubClient((request) async {
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              HttpStatus.ok,
              request: request,
            );
          });
          proxyClients.add(stub);
          return stub;
        },
      );
      addTearDown(client.close);

      final comicUri = Uri.parse('https://storage1.picacomic.com/cover.jpg');
      expect((await client.get(comicUri)).statusCode, HttpStatus.ok);
      expect(createdRules, ['PROXY 127.0.0.1:7897']);
      expect(proxyClients.first.closed, isFalse);

      // 切换系统代理端口并推进超过 10s 缓存 TTL。
      currentRule = 'PROXY 127.0.0.1:7898';
      now = now.add(const Duration(seconds: 15));
      expect((await client.get(comicUri)).statusCode, HttpStatus.ok);
      expect(createdRules, ['PROXY 127.0.0.1:7897', 'PROXY 127.0.0.1:7898']);
      expect(proxyClients.first.closed, isTrue);
      expect(proxyClients.last.closed, isFalse);
    });
  });
}
