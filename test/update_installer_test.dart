import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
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
    dio = Dio()..httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () => _RealHttpOverrides().createHttpClient(null),
    );
    installer = UpdateInstaller(
      dio,
      updateFile: () async => updateFile(),
      onInstall: (_) async => installs++,
    );
  });

  tearDown(() async {
    await server.close(force: true);
    dio.close(force: true);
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
    expect(script, contains(r'$psi.UseShellExecute = $true'));
    expect(script, contains(r'$setup = [System.Diagnostics.Process]::Start($psi)'));
    expect(script, isNot(contains(r'Start-Process -FilePath $installer')));
    expect(script, contains(r"$psi.Arguments = $argsList -join ' '"));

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
      spawnScript: (_, _, _) async {
        order.add('spawn');
        return _Worker();
      },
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
      'spawn',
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
    final worker = _Worker();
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
        return worker;
      },
    );

    await closing.downloadAndInstall(
      url(),
      (_) {},
      useMirror: false,
      expectedSha256: sha256.convert(payload).toString(),
      beforeExit: () async => events.add('beforeExit'),
    );
    expect(File('${directory.path}/update-result.txt').readAsStringSync(), 'pending:1234:');
    expect(spawnedExe, 'powershell.exe');
    expect(spawnedArgs, contains('-File'));
    expect(spawnedArgs!.last, endsWith('auto_update.ps1'));
    expect(events, ['spawn', 'beforeExit', 'exit']);
    final scriptText = File('${updateFile().parent.path}/auto_update.ps1').readAsStringSync();
    expect(scriptText, contains('/VERYSILENT'));
    expect(scriptText, contains(r'$setup.WaitForExit(900000)'));
    expect(scriptText, isNot(contains('-PassThru -Wait')));
    expect(scriptText.indexOf(r'$null = $setup.Handle'), inInclusiveRange(0, scriptText.indexOf(r'$setup.WaitForExit')));
    expect(scriptText, contains(r'$_.Path -eq $appExe'));
    expect(scriptText, contains(r'$proc.Path -eq $appExe'));
    expect(scriptText, contains(r'$proc.CloseMainWindow()'));
    expect(scriptText, contains(r'$parent.WaitForExit(30000)'));
    expect(scriptText, contains(r'if ($null -ne $setup.ExitCode)'));
    expect(scriptText, contains(r'Set-Content -LiteralPath $resultFile -Value $exitCode'));
    expect(scriptText, contains(r'$marker.StartsWith('));
    expect(scriptText, isNot(contains('[Console]::ReadLine()')));
  });

  test('PowerShell 5.1 识别嵌套的 UAC 取消，只有启动失败或退出后才删除安装包', () async {
    final script = UpdateInstaller.buildWindowsAutoInstallScript(
      installerPath: updateFile().path,
      appExePath: '${directory.path}/unused.exe',
      currentPid: 0,
      workDir: directory.path,
      selfScriptPath: '${directory.path}/unused.ps1',
    );
    // 只执行异常映射和清理段，绝不运行安装、重启或进程管理逻辑。
    final mapping = script.substring(script.indexOf('function Get-InstallerErrorCode'), script.indexOf(r'$exitCode = -1'));
    final cleanup = script.substring(script.indexOf(r'if ($null -eq $setup -or $finished)'), script.indexOf(r'if ($exitCode -ne 0)'));
    for (final segment in [mapping, cleanup]) {
      expect(segment, isNot(contains('Start-Process')));
      expect(segment, isNot(contains('::Start(')));
      expect(segment, isNot(contains('Kill(')));
    }
    final result = await Process.run('powershell.exe', [
      '-NoProfile', '-NonInteractive', '-Command',
      r'''
$ErrorActionPreference = 'Stop'
''' + mapping + r'''
$cancel = [System.ComponentModel.Win32Exception]::new(1223)
Get-InstallerErrorCode $cancel
Get-InstallerErrorCode ([System.Management.Automation.MethodInvocationException]::new('wrapped', $cancel))
Get-InstallerErrorCode ([System.ComponentModel.Win32Exception]::new(5))
Get-InstallerErrorCode ([Exception]::new('1223'))
$installer = Join-Path $PWD 'dummy.tmp'
foreach ($scenario in 'cancel','timeout','failed') {
  Set-Content -LiteralPath $installer -Value 'dummy'
  $setup = if ($scenario -eq 'cancel') { $null } else { 1 }
  $finished = $scenario -eq 'failed'
''' + cleanup + r'''
  Test-Path -LiteralPath $installer
}
''',
    ], workingDirectory: directory.path);
    expect(result.exitCode, 0, reason: result.stderr.toString());
    expect(const LineSplitter().convert(result.stdout.toString()), ['1223', '1223', '-1', '-1', 'False', 'True', 'False']);
  });

  test('启动清理保留交接中和超时的安装包，已完成的失败只保留结果', () async {
    final file = updateFile();
    final script = File('${directory.path}/auto_update.ps1');
    final result = File('${directory.path}/update-result.txt');
    await file.writeAsBytes(payload);
    await script.writeAsString('test');
    for (final status in ['pending:1234:2.1.4', '-3']) {
      await result.writeAsString(status);
      await UpdateInstaller.removeStaleUpdate(updateFile: file);
      expect(await file.exists(), isTrue);
      expect(await script.exists(), isTrue);
    }
    await result.writeAsString('1223');
    await UpdateInstaller.removeStaleUpdate(updateFile: file);
    expect(await file.exists(), isFalse);
    expect(await script.exists(), isFalse);
    expect(await result.readAsString(), '1223');
  });

  test('Inno 不按进程名结束其他安装目录的程序', () {
    final source = File('windows/installer.iss').readAsStringSync();
    expect(source, isNot(contains('taskkill.exe')));
    expect(source, contains("AddBackslash(ExpandConstant('{app}')) + 'han1me_win_plus.exe'"));
    expect(source, contains('CompareText(ProcessInfo.ExecutablePath, AppPath) = 0'));
    expect(source, contains('not VarIsEmpty(ProcessInfo.ExecutablePath)'));
    expect(source, contains('if ProcessInfo.Terminate(0) = 0 then ClosedAny := True'));
    expect(source, contains('if ClosedAny then Sleep(1500)'));
    expect(source, isNot(contains('if Processes.Count > 0 then Sleep(1500)')));
  });

  test('PowerShell 5.1 正确转义含 Unicode 弯单引号的路径且校验 HKCU 安装目录', () async {
    const trickyPath = "C:\\测试\\‘O’‚Tool‛\\;Write-Output INJECTED;'\\Han1meWinPlus\\han1me_win_plus.exe";
    final script = UpdateInstaller.buildWindowsAutoInstallScript(
      installerPath: "C:\\Temp\\‘setup’\\Han1meWinPlus-Setup.exe",
      appExePath: trickyPath,
      currentPid: 9999,
      workDir: "C:\\Temp\\‘work’",
      selfScriptPath: "C:\\Temp\\‘work’\\auto_update.ps1",
    );
    expect(script, contains('InstallLocation'));
    expect(script, contains(r'$localBase = $env:LOCALAPPDATA.TrimEnd'));
    expect(script, contains(r'$parent.Dispose()'));
    expect(script, contains(r'$proc.Dispose()'));

    final scriptFile = File('${directory.path}/parse_check.ps1');
    await scriptFile.writeAsBytes(<int>[0xEF, 0xBB, 0xBF, ...utf8.encode(script)], flush: true);
    final parsed = await Process.run(
      'powershell.exe',
      [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        r'''
$ErrorActionPreference = 'Stop'
$tokens = $null
$errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PWD 'parse_check.ps1'), [ref]$tokens, [ref]$errors)
if ($errors.Count -ne 0) { throw "ParseErrors: $($errors | Out-String)" }
$appAssign = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$appExe' }, $true)
if ($null -eq $appAssign) { throw 'Missing $appExe assignment' }
$injected = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Write-Output' }, $true)
if ($null -ne $injected) { throw 'Quote escape failed: injected command detected' }
[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($appAssign.Right.Expression.Value))
''',
      ],
      workingDirectory: directory.path,
    );
    expect(parsed.exitCode, 0, reason: parsed.stderr.toString());
    expect(utf8.decode(base64Decode(parsed.stdout.toString().trim())), trickyPath);
  });

  test('非标准端口、带 userInfo 或空 tag 的 fallbackUrl 一律回退到官方 releases/latest', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final opened = <String>[];
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'launch') {
            opened.add('${(call.arguments as Map)['url']}');
            return true;
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    for (final bad in [
      'https://user@github.com/shilonyin/Han1meWinPlus/releases/tag/v2.1.4',
      'https://github.com:8443/shilonyin/Han1meWinPlus/releases/tag/v2.1.4',
      'https://github.com/shilonyin/Han1meWinPlus/releases/tag/',
    ]) {
      await installer.downloadAndInstall(
        url(),
        (_) {},
        useMirror: false,
        fallbackUrl: bad,
      );
    }
    expect(
      opened,
      everyElement('https://github.com/shilonyin/Han1meWinPlus/releases/latest'),
    );
  });

  for (final reply in ['', 'ERROR\n', 'timeout']) {
    test('更新脚本未就绪时保留应用与播放器，拒绝交接 ($reply)', () async {
      final worker = _Worker(message: reply);
      final events = <String>[];
      final closing = UpdateInstaller(
        dio,
        updateFile: () async => updateFile(),
        spawnScript: (_, _, _) async => worker,
        onCloseWindow: () async => events.add('close'),
      );
      await expectLater(closing.downloadAndInstall(
        url(), (_) {}, useMirror: false, expectedSha256: sha256.convert(payload).toString(),
        beforeExit: () async => events.add('beforeExit'),
      ), throwsA(isA<UpdateStartException>()));
      expect(events, isEmpty);
      expect(worker.killed, isTrue);
      expect(updateFile().existsSync(), isFalse);
      expect(File('${directory.path}/auto_update.ps1').existsSync(), isFalse);
      expect(File('${directory.path}/update-result.txt').existsSync(), isFalse);
    });
  }

  test('关窗失败撤销已写入的授权标记，避免日后退出时误装', () async {
    final worker = _Worker();
    final closing = UpdateInstaller(
      dio,
      updateFile: () async => updateFile(),
      spawnScript: (_, _, _) async => worker,
      onCloseWindow: () async => throw StateError('window busy'),
    );
    await expectLater(closing.downloadAndInstall(
      url(), (_) {}, useMirror: false, expectedSha256: sha256.convert(payload).toString(),
    ), throwsA(isA<UpdateStartException>()));
    expect(worker.killed, isTrue);
    expect(await directory.list().toList(), isEmpty);
  });

  test('安装结果只提示一次，实际版本必须与目标版相符', () async {
    final result = File('${directory.path}/update-result.txt');
    Future<String?> read() => UpdateInstaller.takeFailure(resultFile: result, currentVersion: '2.1.3+9');
    for (final code in ['1223', '5', '-1', '-2', '-3']) {
      await result.writeAsString('$code\r\n');
      expect(await read(), code);
      expect(await read(), isNull);
    }
    await result.writeAsString('pending:1234:v2.1.4');
    expect(await read(), '-4');
    await result.writeAsString('pending:1234:v2.1.3');
    expect(await read(), isNull);
    expect(result.existsSync(), isFalse);
  });
}

class _RealHttpOverrides extends HttpOverrides {}

class _Worker implements Process {
  _Worker({this.message = 'READY\n'});

  final String message;
  bool killed = false;
  @override
  final Future<int> exitCode = Completer<int>().future;
  @override
  int get pid => 1234;
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => killed = true;
  @override
  late final stdin = IOSink((StreamController<List<int>>()..stream.listen((_) {})).sink);
  @override
  Stream<List<int>> get stdout => message == 'timeout'
      ? StreamController<List<int>>().stream
      : Stream.value(utf8.encode(message));
  @override
  Stream<List<int>> get stderr => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
