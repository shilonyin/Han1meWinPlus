import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/remote/windows_connection_factory.dart';

void main() {
  test('Windows 直连 HTTP 源时使用明文连接', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.write('local fixture');
      await request.response.close();
    });

    final factory = WindowsConnectionFactory(
      useBuiltInHosts: false,
      useDoh: false,
      dohPreset: '',
      dohCustomUrl: '',
      dohBootstrapIps: '',
      dohTimeoutSeconds: 3,
    );
    final client = HttpClient()..connectionFactory = factory.call;
    addTearDown(() => client.close(force: true));
    final uri = Uri.parse('http://127.0.0.1:${server.port}/watch');
    final response = await (await client.getUrl(uri)).close();
    expect(await response.transform(const SystemEncoding().decoder).join(), 'local fixture');
  });
}
