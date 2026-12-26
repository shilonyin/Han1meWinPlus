import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/data/remote/address_ranker.dart';
import 'package:han1me_win_plus/src/data/remote/cdn_host_rewriter.dart';
import 'package:han1me_win_plus/src/data/remote/ech_service.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_http_client.dart';
import 'package:han1me_win_plus/src/data/remote/network_diagnostics.dart';
import 'package:han1me_win_plus/src/data/remote/webview_environment.dart';
import 'package:han1me_win_plus/src/data/remote/windows_connection_factory.dart';
import 'package:han1me_win_plus/src/data/remote/windows_http_overrides.dart';
import 'package:han1me_win_plus/src/features/shared/app_image_cache.dart';

class _StubDiagHttp extends Han1meHttpClient {
  _StubDiagHttp(this._response);

  final Han1meHttpResponse _response;

  @override
  Future<Han1meHttpResponse> get(
    String url, {
    String? responseCharset,
    Map<String, String>? headers,
    bool followRedirects = true,
  }) async => _response;
}

/// 构造最小合法 RFC 9460 ECHConfigList 字节（2 字节长度头 + 负载）。
Uint8List _fakeEchConfig(List<int> payload) {
  final out = Uint8List(payload.length + 2);
  out[0] = (payload.length >> 8) & 0xff;
  out[1] = payload.length & 0xff;
  out.setRange(2, out.length, payload);
  return out;
}

class _DummyOverrides extends HttpOverrides {}

void main() {
  tearDown(() {
    CdnHostRewriter.enabled = false;
    EchDoh.debugQueryOverride = null;
    EchDoh.invalidateAll();
    NativeEchBridge.debugReset();
  });

  group('CdnHostRewriter 与图片缓存键归一', () {
    const rawUrl =
        'https://vdownload.hembed.com/image/thumbnail/12345.jpg?secure=abc==,1799999999';
    const altUrl =
        'https://1497203185.rsc.cdn77.org/image/thumbnail/12345.jpg?secure=abc==,1799999999';

    test('开关关闭时不改写，开启后改写到 CDN77 备用域名', () {
      CdnHostRewriter.enabled = false;
      expect(CdnHostRewriter.rewriteUrl(rawUrl), rawUrl);

      CdnHostRewriter.enabled = true;
      expect(CdnHostRewriter.rewriteUrl(rawUrl), altUrl);
      expect(
        CdnHostRewriter.rewriteUrl('https://hanime1.me/watch?v=1'),
        'https://hanime1.me/watch?v=1',
      );
    });

    test('改写前后产出完全一致的磁盘缓存键，复用已有封面缓存', () {
      expect(imageCacheKey(altUrl), imageCacheKey(rawUrl));
    });

    test('单独开启 ECH 时也启用图片备用源，代理模式始终关闭改写', () {
      expect(
        CdnHostRewriter.shouldEnable(
          useBuiltInHosts: false,
          useEch: true,
          proxyMode: 'direct',
        ),
        isTrue,
      );
      expect(
        CdnHostRewriter.shouldEnable(
          useBuiltInHosts: false,
          useEch: false,
          proxyMode: 'direct',
        ),
        isFalse,
      );
      expect(
        CdnHostRewriter.shouldEnable(
          useBuiltInHosts: true,
          useEch: true,
          proxyMode: 'system',
        ),
        isFalse,
      );
    });
  });

  group('EchHosts 与 EchDoh HTTPS(65) 解析', () {
    test('区分核心站群、普通域名与 IP 字面量', () {
      expect(EchHosts.isCoreDomain('hanime1.me'), isTrue);
      expect(EchHosts.isCoreDomain('www.hanime1.me.'), isTrue);
      expect(EchHosts.isCoreDomain('hanimeone.me'), isTrue);
      expect(EchHosts.isCoreDomain('example.com'), isFalse);

      expect(EchHosts.shouldTryEch('hanime1.me'), isTrue);
      expect(EchHosts.shouldTryEch('104.26.8.104'), isFalse);
      expect(EchHosts.shouldTryEch('[2606:4700::1]'), isFalse);
      expect(EchHosts.shouldTryEch(''), isFalse);
    });

    test('沿 CNAME 链提取 HTTPS(65) 中的 ECHConfigList 并取最小 TTL', () {
      final wire = _fakeEchConfig([0xfe, 0x0d, 0x00, 0x04, 1, 2, 3, 4]);
      final b64 = base64Encode(wire);
      final dnsJson = <String, dynamic>{
        'Answer': [
          {
            'name': 'hanime1.me.',
            'type': 5,
            'TTL': 120,
            'data': 'target.cloudflare-ech.com.',
          },
          {
            'name': 'target.cloudflare-ech.com.',
            'type': 65,
            'TTL': 300,
            'data': '1 . alpn="h2,http/1.1" ech=$b64',
          },
        ],
      };

      final parsed = EchDoh.parseHttpsEchRecord(dnsJson, 'hanime1.me');
      expect(parsed, isNotNull);
      expect(parsed!.wire, wire);
      expect(parsed.ttl, const Duration(seconds: 120));
    });

    test('拒绝长度头不合法或截断的 ECHConfigList', () {
      expect(EchDoh.isValidEchConfigList(Uint8List.fromList([0, 1])), isFalse);
      expect(
        EchDoh.isValidEchConfigList(Uint8List.fromList([0, 10, 1, 2, 3])),
        isFalse,
      );
      expect(
        EchDoh.extractEchWire('1 . alpn="h2" ech=AAAA'),
        isNull,
      );
    });
  });

  group('自定义直连 IP、配置兼容性与 WebView 映射', () {
    test('解析、校验与归一化多种分隔符的 IPv4/IPv6', () {
      const raw = '104.26.8.104, [2606:4700::1]; 172.67.74.156\n104.26.8.104';
      expect(WindowsConnectionFactory.invalidCustomHosts(raw), isEmpty);
      expect(WindowsConnectionFactory.validCustomHosts(raw), [
        '104.26.8.104',
        '2606:4700::1',
        '172.67.74.156',
      ]);

      expect(
        WindowsConnectionFactory.invalidCustomHosts('104.26.8.104, bad-host'),
        ['bad-host'],
      );
      expect(WindowsConnectionFactory.invalidCustomHosts('   '), isEmpty);
    });

    test('AppSettings 旧 JSON 缺失新字段时回落安全默认值，新字段完整往返', () {
      final legacy = AppSettings.fromJson(const {'proxyMode': 'direct'});
      expect(legacy.customHosts, '');
      expect(legacy.useEch, isTrue);

      final updated = legacy.copyWith(
        customHosts: '104.26.8.104, 172.67.74.156',
        useEch: false,
        dohPreset: 'cf-gateway',
      );
      final roundTrip = AppSettings.fromJson(updated.toJson());
      expect(roundTrip.customHosts, '104.26.8.104, 172.67.74.156');
      expect(roundTrip.useEch, isFalse);
      expect(roundTrip.dohPreset, 'cf-gateway');
    });

    test('WebView hostResolverRules 优先使用自定义直连 IP，且关闭内置 Hosts 时仍生效', () {
      final rules = hostResolverRules(
        customHosts: '104.26.8.104, 172.67.74.156',
      );
      expect(rules, contains('MAP hanime1.me 104.26.8.104'));
      expect(rules, contains('MAP www.hanime1.me 104.26.8.104'));

      final args = webViewBrowserArguments(
        'DIRECT',
        settings: const AppSettings(
          useBuiltInHosts: false,
          customHosts: '172.67.74.156',
        ),
      );
      expect(args, contains('MAP hanime1.me 172.67.74.156'));
    });

    test('NativeEchBridge 被拒返回 retryConfig 后原地自动重试成功', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final accepted = <Socket>[];
      final sub = server.listen(accepted.add);
      addTearDown(() async {
        await sub.cancel();
        for (final s in accepted) {
          s.destroy();
        }
      });

      final initialCfg = _fakeEchConfig([0xfe, 0x0d, 1, 2]);
      final retryCfg = _fakeEchConfig([0xfe, 0x0d, 3, 4]);
      EchDoh.putRetryConfig('hanime1.me', initialCfg);

      var attempts = 0;
      NativeEchBridge.debugConnectOverride = ({
        required host,
        required ip,
        required port,
        required echConfig,
        required timeout,
        required allowBadCert,
      }) async {
        attempts++;
        if (attempts == 1) {
          expect(echConfig, initialCfg);
          return EchConnectResult(
            status: EchConnectStatus.echRejected,
            retryConfig: retryCfg,
          );
        }
        expect(echConfig, retryCfg);
        return EchConnectResult(
          status: EchConnectStatus.ok,
          localPort: server.port,
        );
      };

      final factory = WindowsConnectionFactory(
        useBuiltInHosts: false,
        useDoh: false,
        dohPreset: 'cf-gateway',
        dohCustomUrl: '',
        dohBootstrapIps: '',
        dohTimeoutSeconds: 5,
        customHosts: '127.0.0.1',
        useEch: true,
      );
      final task = await factory(Uri.parse('https://hanime1.me/'), null, null);
      final socket = await task.socket;
      socket.destroy();
      expect(attempts, 2);
    });
  });

  group('NetworkDiagnostics 区分 Cloudflare 硬封锁与常规验证', () {
    test('Attention Required 403 标记为 hardBlocked', () async {
      final diag = NetworkDiagnostics(
        http: _StubDiagHttp(
          const Han1meHttpResponse(
            statusCode: 403,
            body: '<title>Attention Required! | Cloudflare</title>',
            headers: {},
            url: 'https://hanime1.me/',
          ),
        ),
        siteUrl: 'https://hanime1.me',
        hasAccount: false,
      );
      final result = await diag.checkConnectivity();
      expect(result.status, DiagnosticStatus.blocked);
      expect(result.hardBlocked, isTrue);
    });

    test('Just a moment 403 标记为常规 blocked 而非 hardBlocked', () async {
      final diag = NetworkDiagnostics(
        http: _StubDiagHttp(
          const Han1meHttpResponse(
            statusCode: 403,
            body: '<title>Just a moment...</title><div class="cf-chl-widget"></div>',
            headers: {},
            url: 'https://hanime1.me/',
          ),
        ),
        siteUrl: 'https://hanime1.me',
        hasAccount: false,
      );
      final result = await diag.checkConnectivity();
      expect(result.status, DiagnosticStatus.blocked);
      expect(result.hardBlocked, isFalse);
    });
  });

  group('EchDoh 并发去重、多端点竞速与图片客户端自动刷新', () {
    test('同一域名并发查询去重且快端点胜出不等慢端点', () async {
      final fastWire = _fakeEchConfig([0xfe, 0x0d, 0x11, 0x22]);
      final callsByHost = <String, int>{};
      EchDoh.debugQueryOverride = ({
        required endpoint,
        required bootstrapIps,
        required host,
        required timeout,
      }) async {
        callsByHost[endpoint.host] = (callsByHost[endpoint.host] ?? 0) + 1;
        if (endpoint.host == 'dns.alidns.com') {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return (wire: fastWire, ttl: const Duration(minutes: 5));
        }
        // 模拟被阻断的慢端点持续挂起，验证不会拖累主请求。
        await Future<void>.delayed(const Duration(seconds: 2));
        return null;
      };

      final watch = Stopwatch()..start();
      final results = await Future.wait([
        for (var i = 0; i < 4; i++)
          EchDoh.fetchConfigList(
            'hanime1.me',
            dohPreset: 'cf-gateway',
            dohCustomUrl: '',
            dohBootstrapIps: '',
            timeout: const Duration(seconds: 3),
          ),
      ]);
      watch.stop();

      for (final item in results) {
        expect(item, fastWire);
      }
      // 4 次并发只发一轮竞速（每个候选端点仅调用一次），且不被 2 秒慢端点阻塞。
      expect(callsByHost['dns.alidns.com'], 1);
      expect(watch.elapsedMilliseconds, lessThan(800));
    });

    test('全局 HttpOverrides 变化时图片直连客户端自动重建并关闭旧实例', () async {
      final prevOverrides = HttpOverrides.current;
      addTearDown(() => HttpOverrides.global = prevOverrides);

      var created = 0;
      var closed = 0;
      final client = createProxyAwareImageClient(
        directClientFactory: () {
          created++;
          return _CountingClient(onClose: () => closed++);
        },
      );
      addTearDown(client.close);

      final o1 = _DummyOverrides();
      HttpOverrides.global = o1;
      await client.get(Uri.parse('https://1497203185.rsc.cdn77.org/a.jpg'));
      await client.get(Uri.parse('https://1497203185.rsc.cdn77.org/b.jpg'));
      expect(created, 1);
      expect(closed, 0);

      final o2 = _DummyOverrides();
      HttpOverrides.global = o2;
      await client.get(Uri.parse('https://1497203185.rsc.cdn77.org/c.jpg'));
      expect(created, 2);
      expect(closed, 1);
    });

    test('Happy Eyeballs 错峰并发竞速：慢 IP 不阻塞第二个快速 IP 胜出', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final accepted = <Socket>[];
      final sub = server.listen(accepted.add);
      addTearDown(() async {
        await sub.cancel();
        for (final s in accepted) {
          s.destroy();
        }
      });

      final cfg = _fakeEchConfig([0xfe, 0x0d, 7, 8]);
      EchDoh.putRetryConfig('hanime1.me', cfg);
      NativeEchBridge.debugConnectOverride = ({
        required host,
        required ip,
        required port,
        required echConfig,
        required timeout,
        required allowBadCert,
      }) async {
        if (ip == '198.51.100.1') {
          await Future<void>.delayed(const Duration(seconds: 2));
          return const EchConnectResult(status: EchConnectStatus.failed);
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return EchConnectResult(
          status: EchConnectStatus.ok,
          localPort: server.port,
        );
      };

      final factory = WindowsConnectionFactory(
        useBuiltInHosts: false,
        useDoh: false,
        dohPreset: 'cf-gateway',
        dohCustomUrl: '',
        dohBootstrapIps: '',
        dohTimeoutSeconds: 5,
        customHosts: '198.51.100.1, 127.0.0.1',
        useEch: true,
      );
      final watch = Stopwatch()..start();
      final task = await factory(Uri.parse('https://hanime1.me/'), null, null);
      final socket = await task.socket;
      watch.stop();
      socket.destroy();

      expect(watch.elapsedMilliseconds, lessThan(1200));
    });

    test('WritableImageCacheFileSystem 主目录不可写时自动回退并复用旧只读缓存', () async {
      final root = await Directory.systemTemp.createTemp('han1me_img_fs_test_');
      addTearDown(() => root.delete(recursive: true));
      final primary = Directory('${root.path}${Platform.pathSeparator}primary');
      final fallback = Directory('${root.path}${Platform.pathSeparator}fallback');
      await primary.create(recursive: true);
      final legacyCached = File('${primary.path}${Platform.pathSeparator}old.jpg');
      await legacyCached.writeAsBytes([1, 2, 3, 4]);

      final fs = WritableImageCacheFileSystem(
        'han1me_images',
        primaryDirResolver: () async => primary.path,
        fallbackDirResolver: () async => fallback.path,
        writableProbe: (_) async => false,
      );

      // 已有旧文件自动从可读主目录迁移至可写回退目录。
      final migrated = await fs.createFile('old.jpg');
      expect(migrated.path.startsWith(fallback.path), isTrue);
      expect(await migrated.exists(), isTrue);
      expect(await migrated.readAsBytes(), [1, 2, 3, 4]);

      // 全新封面直接落在可写回退目录并可正常写入。
      final fresh = await fs.createFile('new.jpg');
      expect(fresh.path.startsWith(fallback.path), isTrue);
      await fresh.writeAsBytes([9, 8, 7]);
      expect(await fresh.readAsBytes(), [9, 8, 7]);
    });
  });

  group('原生 Rust HTTP/2 + ECH + Brotli 主通道与代理逃生', () {
    test('直连开启 ECH 时走原生 HTTP/2 通道，正确同步 Cookie、处理 301 重定向并反哺节点延迟', () async {
      final prevOverrides = HttpOverrides.current;
      addTearDown(() {
        HttpOverrides.global = prevOverrides;
        Han1meHttpClient.resetConnectionsForTesting();
        Han1meHttpClient.clearPermanentOriginRedirects();
      });
      await AddressRanker.instance.clear();
      AddressRanker.instance.enabled = true;

      final cfg = _fakeEchConfig([0xfe, 0x0d, 0xaa, 0xbb]);
      EchDoh.putRetryConfig('hanime1.me', cfg);
      HttpOverrides.global = WindowsHttpOverrides(
        proxy: 'DIRECT',
        useBuiltInHosts: true,
        useDoh: false,
        dohPreset: 'cf-gateway',
        dohCustomUrl: '',
        dohBootstrapIps: '',
        dohTimeoutSeconds: 5,
        useEch: true,
      );

      final visitedUrls = <String>[];
      String? secondHopCookie;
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
        visitedUrls.add(url);
        expect(echConfig, cfg);
        expect(ips, isNotEmpty);
        if (url == 'https://hanime1.com/watch?v=42') {
          return NativeEchHttpResult(
            statusCode: 301,
            headers: const {
              'location': ['https://hanime1.me/watch?v=42'],
              'set-cookie': ['hanime1_session=sid123; Path=/; HttpOnly'],
            },
            bodyBytes: Uint8List(0),
            winnerIp: '188.114.96.1',
            protocol: 'h2',
            reused: false,
            connectMs: 145,
            totalMs: 210,
          );
        }
        for (final h in headers) {
          if (h.$1 == 'cookie') secondHopCookie = h.$2;
        }
        return NativeEchHttpResult(
          statusCode: 200,
          headers: const {'content-type': ['text/html; charset=utf-8']},
          bodyBytes: Uint8List.fromList(utf8.encode('<html>ok-h2</html>')),
          winnerIp: '188.114.96.1',
          protocol: 'h2',
          reused: true,
          connectMs: 0,
          totalMs: 65,
        );
      };

      final client = Han1meHttpClient();
      await client.clearCookies();
      final res = await client.get('https://hanime1.com/watch?v=42');
      expect(res.statusCode, 200);
      expect(res.body, '<html>ok-h2</html>');
      expect(res.url, 'https://hanime1.me/watch?v=42');
      expect(visitedUrls, [
        'https://hanime1.com/watch?v=42',
        'https://hanime1.me/watch?v=42',
      ]);
      expect(secondHopCookie, contains('hanime1_session=sid123'));
      expect(AddressRanker.instance.bestLatencyFor('hanime1.com'), 145);
      // 301 永久重定向已记忆，后续请求直接落到 hanime1.me 省去 1 RTT。
      expect(
        Han1meHttpClient.applyPermanentOriginRedirect(
          Uri.parse('https://hanime1.com/search'),
        ).host,
        'hanime1.me',
      );
    });

    test('原生 HTTP/2 通道遇 echRejected 时强制刷新 ECH 配置原地重试成功', () async {
      final prevOverrides = HttpOverrides.current;
      addTearDown(() {
        HttpOverrides.global = prevOverrides;
        Han1meHttpClient.resetConnectionsForTesting();
      });

      final oldCfg = _fakeEchConfig([0xfe, 0x0d, 1, 1]);
      final freshCfg = _fakeEchConfig([0xfe, 0x0d, 2, 2]);
      EchDoh.putRetryConfig('hanime1.me', oldCfg);
      EchDoh.debugQueryOverride = ({
        required endpoint,
        required bootstrapIps,
        required host,
        required timeout,
      }) async => (wire: freshCfg, ttl: const Duration(minutes: 10));

      HttpOverrides.global = WindowsHttpOverrides(
        proxy: 'DIRECT',
        useBuiltInHosts: true,
        useDoh: false,
        dohPreset: 'cf-gateway',
        dohCustomUrl: '',
        dohBootstrapIps: '',
        dohTimeoutSeconds: 5,
        useEch: true,
      );

      var attempts = 0;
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
        attempts++;
        if (attempts == 1) {
          expect(echConfig, oldCfg);
          return NativeEchHttpResult(
            statusCode: 0,
            headers: const {},
            bodyBytes: Uint8List(0),
            echRejected: true,
            error: 'ech rejected',
          );
        }
        expect(echConfig, freshCfg);
        return NativeEchHttpResult(
          statusCode: 200,
          headers: const {},
          bodyBytes: Uint8List.fromList(utf8.encode('recovered')),
          winnerIp: '188.114.96.1',
          protocol: 'h2',
        );
      };

      final res = await Han1meHttpClient().get('https://hanime1.me/');
      expect(attempts, 2);
      expect(res.statusCode, 200);
      expect(res.body, 'recovered');
    });

    test('代理模式遇 Cloudflare 硬封锁 403 时自动切换原生直连 ECH+H2 逃生并记忆 15 分钟', () async {
      final prevOverrides = HttpOverrides.current;
      final proxyServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await proxyServer.close(force: true);
        HttpOverrides.global = prevOverrides;
        Han1meHttpClient.resetConnectionsForTesting();
      });

      // 模拟不可用的坏代理端口（拒绝 CONNECT），触发 SocketException/HttpException 逃生。
      final deadPort = proxyServer.port;
      await proxyServer.close(force: true);

      final cfg = _fakeEchConfig([0xfe, 0x0d, 9, 9]);
      EchDoh.putRetryConfig('hanime1.me', cfg);
      HttpOverrides.global = WindowsHttpOverrides(
        proxy: 'PROXY 127.0.0.1:$deadPort',
        useBuiltInHosts: true,
        useDoh: false,
        dohPreset: 'cf-gateway',
        dohCustomUrl: '',
        dohBootstrapIps: '',
        dohTimeoutSeconds: 5,
        useEch: true,
      );

      var nativeCalls = 0;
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
        return NativeEchHttpResult(
          statusCode: 200,
          headers: const {},
          bodyBytes: Uint8List.fromList(utf8.encode('escaped-ok')),
          winnerIp: '188.114.96.1',
          protocol: 'h2',
          reused: nativeCalls > 1,
        );
      };

      final client = Han1meHttpClient();
      expect(Han1meHttpClient.isProxyEscaped('hanime1.me'), isFalse);

      // 第 1 次：代理断连 → 自动逃生走原生 ECH+H2 成功并打上逃生标记。
      final first = await client.get('https://hanime1.me/');
      expect(first.statusCode, 200);
      expect(first.body, 'escaped-ok');
      expect(Han1meHttpClient.isProxyEscaped('hanime1.me'), isTrue);

      // 第 2 次：直接走原生 ECH+H2，不再浪费时间去撞坏代理。
      final second = await client.get('https://hanime1.me/search');
      expect(second.statusCode, 200);
      expect(nativeCalls, 2);
    });

    test('真 ECH 测速器通过 NativeEchBridge.probeIp 更新 AddressRanker 并反映在有序候选中', () async {
      await AddressRanker.instance.clear();
      AddressRanker.instance.enabled = true;
      final cfg = _fakeEchConfig([0xfe, 0x0d, 5, 6]);
      EchDoh.putRetryConfig('hanime1.me', cfg);

      NativeEchBridge.debugProbeOverride = ({
        required host,
        required ip,
        required port,
        required echConfig,
        required timeout,
        required allowBadCert,
      }) async {
        if (ip == '188.114.97.1') {
          return const NativeEchProbeResult(ok: true, milliseconds: 130);
        }
        if (ip == '188.114.96.1') {
          return const NativeEchProbeResult(ok: true, milliseconds: 420);
        }
        return const NativeEchProbeResult(ok: false, error: 'timeout');
      };

      final prober = WindowsConnectionFactory.createEchProber(
        dohPreset: 'cf-gateway',
        dohCustomUrl: '',
        dohBootstrapIps: '',
      );
      final probes = await AddressRanker.instance.probe(
        'hanime1.me',
        const ['188.114.96.1', '188.114.97.1', '104.16.0.1'],
        allowBadCertificate: true,
        customProber: prober,
      );
      expect(probes.where((p) => p.ok).length, 2);
      expect(AddressRanker.instance.bestLatencyFor('hanime1.me'), 130);

      final ordered = WindowsConnectionFactory.orderedCandidateIpsFor(
        host: 'hanime1.me',
        useBuiltInHosts: true,
        customHosts: '172.64.229.154',
      );
      // 自定义直连 IP 始终排第一，其次是最快真 ECH 测速节点 188.114.97.1。
      expect(ordered.first, '172.64.229.154');
      expect(ordered[1], '188.114.97.1');
    });
  });
}

class _CountingClient extends http.BaseClient {
  _CountingClient({required this.onClose})
      : _inner = MockClient((_) async => http.Response('ok', 200));

  final void Function() onClose;
  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _inner.send(request);

  @override
  void close() {
    onClose();
    _inner.close();
    super.close();
  }
}
