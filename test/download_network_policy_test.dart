import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/han1me_repository.dart';
import 'package:han1me_win_plus/src/data/local/download_repository.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_http_client.dart';

class _StubHttp extends Han1meHttpClient {
  @override
  Future<String> webViewCookies(String url) async => 'session=abc';
}

void main() {
  test('分片持久化首次立即写入，随后按两秒节流', () {
    final throttle = DownloadProgressWriteThrottle();
    final start = DateTime(2026, 1, 1);

    expect(throttle.shouldPersist(start), isTrue);
    expect(throttle.shouldPersist(start.add(const Duration(seconds: 1))), isFalse);
    expect(throttle.shouldPersist(start.add(const Duration(seconds: 2))), isTrue);
    expect(throttle.shouldPersist(start.add(const Duration(seconds: 3))), isFalse);
  });

  test('共享下载 Dio 带超时并复用 Cookie 与 UA', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    String? cookie;
    String? userAgent;
    server.listen((request) async {
      cookie = request.headers.value(HttpHeaders.cookieHeader);
      userAgent = request.headers.value(HttpHeaders.userAgentHeader);
      request.response.write('ok');
      await request.response.close();
    });
    final container = ProviderContainer(overrides: [
      han1meHttpClientProvider.overrideWithValue(_StubHttp()),
    ]);
    addTearDown(container.dispose);
    final dio = container.read(downloadDioProvider);

    expect(dio.options.connectTimeout, const Duration(seconds: 10));
    expect(dio.options.receiveTimeout, const Duration(seconds: 30));
    final response = await dio.get<String>(
      'http://127.0.0.1:${server.port}/video.mp4',
    );

    expect(response.data, 'ok');
    expect(cookie, 'session=abc');
    expect(userAgent, isNotEmpty);
  });
}
