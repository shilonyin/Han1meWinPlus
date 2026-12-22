// 回归测试：第 3 批漫画、WebDAV、ECH DoH 引导与 DLNA 网卡优选。
import 'dart:typed_data' show Uint8List;

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/dlna_media_renderer.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/data/local/comic_store.dart';
import 'package:han1me_win_plus/src/data/local/watch_repository.dart';
import 'package:han1me_win_plus/src/data/local/webdav_sync_service.dart';
import 'package:han1me_win_plus/src/data/remote/ech_service.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

void main() {
  group('WebDavSyncService 异常防覆盖云端', () {
    test('远端返回非 JSON（如 200 HTML 报错页）时抛 FormatException 且绝不执行 PUT 覆盖', () async {
      var putCalled = false;
      final dio = Dio()
        ..httpClientAdapter = _StubAdapter((options) async {
          if (options.method == 'PUT') putCalled = true;
          return ResponseBody.fromString(
            '<html><body>502 Bad Gateway</body></html>',
            200,
          );
        });
      final service = WebDavSyncService(dio);
      final settings = AppSettings(
        webDavEnabled: true,
        webDavUrl: 'https://dav.example.invalid/backup',
      );
      await expectLater(
        service.syncWatchState(settings, const WatchState()),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        service.syncFavorites(settings, const []),
        throwsA(isA<FormatException>()),
      );
      expect(putCalled, isFalse);
    });
  });

  group('EchDoh.candidateEndpointsForTest 引导 IP 隔离', () {
    test('用户自定义引导 IP 仅作用于当前首选端点，不覆写兜底公共端点', () {
      final endpoints = EchDoh.candidateEndpointsForTest(
        preset: 'custom',
        customUrl: 'https://my-doh.example/dns-query',
        bootstrapIps: '9.9.9.9',
      );
      expect(endpoints.first.uri.host, 'my-doh.example');
      expect(endpoints.first.bootstrapIps, ['9.9.9.9']);

      final fallbackCf = endpoints.firstWhere(
        (e) => e.uri.toString() == EchDoh.cfGatewayUrl,
      );
      expect(fallbackCf.bootstrapIps, EchDoh.cfGatewayBootstrap);

      final fallbackAli = endpoints.firstWhere(
        (e) => e.uri.host == 'dns.alidns.com',
      );
      expect(fallbackAli.bootstrapIps, ['223.5.5.5', '223.6.6.6']);
    });
  });

  group('ComicCacheEntry 章节兼容序列化', () {
    test('旧格式无 chapterId 可兼容读取，新格式保留 chapterId 防止串读', () {
      final legacy = ComicCacheEntry.fromJson(const {
        'id': 'c1',
        'title': '旧缓存',
        'coverUrl': '',
        'archivePath': 'c1.zip',
        'pageCount': 10,
        'category': '默认',
      });
      expect(legacy.chapterId, isNull);

      final modern = ComicCacheEntry.fromJson(
        const ComicCacheEntry(
          id: 'c2',
          title: '新缓存',
          coverUrl: '',
          archivePath: 'c2.zip',
          pageCount: 20,
          category: '默认',
          chapterId: 'ch-02',
        ).toJson(),
      );
      expect(modern.chapterId, 'ch-02');
    });
  });

  group('DlnaMediaRenderer 虚拟网卡过滤', () {
    test('识别常见 WSL/Hyper-V/Docker/Clash 虚拟网卡名称', () {
      expect(DlnaMediaRenderer.isVirtualInterfaceName('vEthernet (WSL)'), isTrue);
      expect(DlnaMediaRenderer.isVirtualInterfaceName('Clash Meta TUN'), isTrue);
      expect(DlnaMediaRenderer.isVirtualInterfaceName('DockerNAT'), isTrue);
      expect(DlnaMediaRenderer.isVirtualInterfaceName('WLAN'), isFalse);
      expect(DlnaMediaRenderer.isVirtualInterfaceName('以太网'), isFalse);
    });
  });
}
