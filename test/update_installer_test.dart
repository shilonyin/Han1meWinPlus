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

  test('缺少可信 SHA-256 时不下载、不安装，改为交给浏览器', () async {
    // 没有可信校验值就不能自动安装（下载源被劫持时会装上被篡改的包），
    // 但也不能把用户堵死在一条报错上：改为打开 Releases 页面让用户自己下载。
    // GitHub API 额度耗尽时走 Atom feed 兜底，那条路拿不到资产列表，
    // `sha256` 恒为 null —— 于是每次额度耗尽都会走到这里。
    //
    // 测试环境里 `launchUrl` 缺平台实现会抛（纯 test() 没有 binding），
    // 所以这里只断言「没有下载、没有安装」这两条安全性质。
    await installer
        .downloadAndInstall(url(), (_) {}, useMirror: false)
        .then<void>((_) {}, onError: (Object _) {});

    expect(installs, 0, reason: '绝不能在没有校验值的情况下执行安装');
    expect(requests, 0, reason: '也不该先下载');
  });
}
