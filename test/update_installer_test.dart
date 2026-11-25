import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/local/update_installer.dart';

void main() {
  late HttpServer server;
  late Directory directory;
  late List<int> payload;
  late int requests;
  late int installs;
  late UpdateInstaller installer;

  File updateFile() => File('${directory.path}/update.exe');
  String url() => 'http://127.0.0.1:${server.port}/setup.exe';

  setUp(() async {
    requests = 0;
    installs = 0;
    payload = List<int>.generate(4096, (index) => index % 251);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requests++;
      request.response.add(payload);
      await request.response.close();
    });
    directory = await Directory.systemTemp.createTemp('update_installer_test');
    installer = UpdateInstaller(
      Dio(),
      updateFile: () async => updateFile(),
      onInstall: (_) async => installs++,
    );
  });

  tearDown(() async {
    await server.close(force: true);
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('SHA-256 匹配后才允许执行安装动作', () async {
    await installer.downloadAndInstall(
      url(),
      (_) {},
      useMirror: false,
      expectedSha256: sha256.convert(payload).toString(),
    );

    expect(installs, 1);
    expect(await updateFile().readAsBytes(), payload);
  });

  test('SHA-256 不匹配时删除安装包且不执行', () async {
    await expectLater(
      installer.downloadAndInstall(
        url(),
        (_) {},
        useMirror: false,
        expectedSha256: '0' * 64,
      ),
      throwsA(isA<StateError>()),
    );

    expect(installs, 0);
    expect(await updateFile().exists(), isFalse);
  });

  test('缺少可信 SHA-256 时在下载前拒绝自动安装', () async {
    await expectLater(
      installer.downloadAndInstall(url(), (_) {}, useMirror: false),
      throwsA(isA<StateError>()),
    );

    expect(installs, 0);
    expect(requests, 0);
  });
}
