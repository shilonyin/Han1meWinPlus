import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/local/update_installer.dart';
import 'package:han1me_win_plus/src/core/app_identity.dart';

void main() {
  late HttpServer server;
  late Directory directory;
  late List<int> payload;
  late int requests;
  late int installs;
  late Dio dio;
  late UpdateInstaller installer;

  File updateFile() => File('${directory.path}/update.exe');
  String url() => 'http://127.0.0.1:${server.port}/setup.exe';

  setUp(() async {
    HttpOverrides.global = _RealHttpOverrides();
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
    dio = Dio();
    installer = UpdateInstaller(
      dio,
      updateFile: () async => updateFile(),
      onInstall: (_) async => installs++,
    );
  });

  tearDown(() async {
    HttpOverrides.global = null;
    await server.close(force: true);
    dio.close(force: true);
    for (var attempt = 0; attempt < 10; attempt++) {
      try {
        if (await directory.exists()) await directory.delete(recursive: true);
        break;
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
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

  test('按 downloading -> verifying -> installing 顺序回调阶段与字节进度', () async {
    final stages = <UpdateInstallStage>[];
    final snapshots = <UpdateDownloadProgress>[];
    final completed = await installer.downloadAndInstall(
      url(),
      (_) {},
      useMirror: false,
      expectedSha256: sha256.convert(payload).toString(),
      onStage: stages.add,
      onDownloadProgress: snapshots.add,
    );

    expect(completed, isTrue);
    expect(stages, const [
      UpdateInstallStage.downloading,
      UpdateInstallStage.verifying,
      UpdateInstallStage.installing,
    ]);
    expect(snapshots, isNotEmpty);
    expect(snapshots.last.receivedBytes, payload.length);
  });

  test('下载被 CancelToken 取消时返回 false 且清理临时安装包', () async {
    final token = CancelToken()..cancel('user_cancelled');
    final completed = await installer.downloadAndInstall(
      url(),
      (_) {},
      useMirror: false,
      expectedSha256: sha256.convert(payload).toString(),
      cancelToken: token,
    );

    expect(completed, isFalse);
    expect(installs, 0);
    expect(await updateFile().exists(), isFalse);
  });

  test('Windows 自动静默安装交接脚本包含静默参数、目录覆盖、用户级检测与自动重开逻辑', () {
    final script = UpdateInstaller.buildWindowsAutoInstallScript(
      installerPath: r'C:\Temp\Han1meWinPlus\updates\Han1meWinPlus-Setup.exe',
      appExePath: r'D:\Program Files (x86)\Han1meWinPlus\han1me_win_plus.exe',
      currentPid: 4321,
      workDir: r'C:\Temp\Han1meWinPlus\updates',
      selfScriptPath: r'C:\Temp\Han1meWinPlus\updates\auto_update.ps1',
    );

    expect(script, contains("'/VERYSILENT'"));
    expect(script, contains("'/SUPPRESSMSGBOXES'"));
    expect(script, contains("'/NORESTART'"));
    expect(script, contains("'/CLOSEAPPLICATIONS'"));
    expect(script, contains("'/FORCECLOSEAPPLICATIONS'"));
    expect(script, contains("'/AUTOUPDATE'"));
    expect(script, contains("'/CURRENTUSER'"));
    expect(script, contains(r'"/DIR=`"$dirParamValue`""'));
    expect(script, contains(r'D:\Program Files (x86)\Han1meWinPlus'));
    expect(script, contains(r'$parentPid = 4321'));
    expect(script, contains(r'Start-Process -FilePath $appExe'));

    final rootDriveScript = UpdateInstaller.buildWindowsAutoInstallScript(
      installerPath: r'C:\Temp\setup.exe',
      appExePath: r'D:\han1me_win_plus.exe',
      currentPid: 1,
      workDir: r'C:\Temp',
      selfScriptPath: r'C:\Temp\auto_update.ps1',
    );
    expect(rootDriveScript, contains(r"$dirParamValue = 'D:\\'"));
  });

  test('下载校验通过后关闭窗口回调按顺序执行', () async {
    final order = <String>[];
    final closing = UpdateInstaller(
      dio,
      updateFile: () async => updateFile(),
      onCloseWindow: () async {
        order.add('close');
      },
    );
    await closing.downloadAndInstall(
      url(),
      (_) {},
      useMirror: false,
      expectedSha256: sha256.convert(payload).toString(),
      onStage: (stage) => order.add(stage.name),
    );
    expect(order, [
      'downloading',
      'verifying',
      'installing',
      'close',
    ]);
  });

  test('无校验值时只打开发布页并拒绝非官方发布地址', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final opened = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'launch') {
        opened.add(call.arguments['url'] as String);
        return true;
      }
      if (call.method == 'canLaunch') return true;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await installer.downloadAndInstall(
      'https://example.com/Han1meWinPlus-Setup.exe',
      (_) {},
      fallbackUrl: 'https://github.com/$repoOwner/$repoName/releases/tag/v9.9.9',
    );
    expect(opened.single, '$repoUrl/releases/tag/v9.9.9');

    await installer.downloadAndInstall(
      'https://evil.example/x.exe',
      (_) {},
      fallbackUrl: 'https://evil.example/download.exe',
    );
    expect(opened.last, '$repoUrl/releases/latest');
    expect(requests, 0);
  });

  test('自动安装以独立隐藏 PowerShell 脚本启动，并在关闭前执行清理回调', () async {
    final events = <String>[];
    String? spawnedExe;
    List<String>? spawnedArgs;
    final closing = UpdateInstaller(
      dio,
      updateFile: () async => updateFile(),
      onExit: () => events.add('exit'),
      onCloseWindow: () async => events.add('close'),
      spawnScript: (executable, arguments, workingDirectory) async {
        spawnedExe = executable;
        spawnedArgs = arguments;
        events.add('spawn');
      },
    );

    await closing.downloadAndInstall(
      url(),
      (_) {},
      useMirror: false,
      expectedSha256: sha256.convert(payload).toString(),
      beforeExit: () async => events.add('beforeExit'),
    );
    expect(spawnedExe, 'powershell.exe');
    expect(spawnedArgs, contains('-File'));
    expect(spawnedArgs!.last, endsWith('auto_update.ps1'));
    expect(events, ['beforeExit', 'spawn', 'exit']);
    final scriptText = File('${updateFile().parent.path}/auto_update.ps1').readAsStringSync();
    expect(scriptText, contains('/VERYSILENT'));
    expect(scriptText, contains(r'$setup.WaitForExit()'));
    expect(scriptText, isNot(contains('-PassThru -Wait')));
  });
}

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.connectionTimeout = const Duration(seconds: 5);
    return client;
  }
}
