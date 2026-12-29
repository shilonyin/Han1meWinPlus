import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_identity.dart';
import '../../core/window_chrome.dart';

/// 应用内自动更新的执行阶段。
enum UpdateInstallStage {
  /// 正在从镜像或直连拉取安装包。
  downloading,

  /// 下载完成，正在校验 SHA-256 摘要。
  verifying,

  /// 校验通过，正在拉起静默安装程序并关闭当前应用。
  installing,
}

/// 下载与安装进度快照。
class UpdateDownloadProgress {
  const UpdateDownloadProgress({
    required this.receivedBytes,
    required this.totalBytes,
  });

  final int receivedBytes;
  final int totalBytes;

  double? get fraction =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : null;
}

class UpdateStartException implements Exception {
  const UpdateStartException();
}

class UpdateInstaller {
  UpdateInstaller(
    this._dio, {
    Future<File> Function()? updateFile,
    Future<void> Function(File update)? onInstall,
    VoidCallback? onExit,
    Future<void> Function()? onCloseWindow,
    Future<Process> Function(String executable, List<String> arguments, String workingDirectory)? spawnScript,
  }) : _updateFileOverride = updateFile,
       _onInstall = onInstall,
       _onExit = onExit,
       _onCloseWindow = onCloseWindow,
       _spawnScript = spawnScript;

  final Dio _dio;
  final Future<File> Function()? _updateFileOverride;
  final Future<void> Function(File update)? _onInstall;
  final VoidCallback? _onExit;
  final Future<void> Function()? _onCloseWindow;
  final Future<Process> Function(String executable, List<String> arguments, String workingDirectory)? _spawnScript;

  /// 单个源的下载超时。接收超时不能设太短：大文件在慢链路上只要还在稳定
  /// 收到数据就不该被判失败，它衡量的是「两次数据之间」的间隔，不是总时长。
  static const _connectTimeout = Duration(seconds: 10);
  static const _receiveTimeout = Duration(seconds: 30);

  /// 判断当前发布资产是否满足可信自动下载与静默安装条件（`.exe` + 64 位 SHA-256）。
  static bool canAutoInstall(String url, {String? expectedSha256}) {
    final uri = Uri.tryParse(url.trim());
    final supportedAsset =
        path.extension(uri?.path ?? '').toLowerCase() == '.exe';
    final expected = expectedSha256?.trim().toLowerCase();
    final trusted =
        expected != null && RegExp(r'^[0-9a-f]{64}$').hasMatch(expected);
    return supportedAsset && trusted;
  }

  /// 生成 Windows 静默自动安装与重启交接脚本。
  ///
  /// 由独立隐藏 PowerShell 进程在主程序退出后运行：
  /// 1. 等待旧进程退出并清理独立播放窗口等残留句柄；
  /// 2. 通过 `Process.Start`（ShellExecuteEx）拉起 Inno Setup 静默安装并精准覆盖当前安装目录，
  ///    遇到需管理员提权的安装包自动走 UAC，避免直接 `CreateProcess` 报 Error 740；
  /// 3. 安装完成后确保以普通用户权限重新启动新版本（兼容新版 `/AUTOUPDATE` 与旧版安装包）；
  /// 4. 清理临时安装包与脚本自身。
  static String buildWindowsAutoInstallScript({
    required String installerPath,
    required String appExePath,
    required int currentPid,
    required String workDir,
    required String selfScriptPath,
  }) {
    // PowerShell 5.1 会把 Unicode 弯单引号（U+2018/2019/201A/201B）同 ASCII 单引号一样视作字符串定界符，必须一并双写转义。
    String psQuote(String value) =>
        "'${value.replaceAllMapped(RegExp("['\u2018\u2019\u201A\u201B]"), (m) => '${m[0]}${m[0]}')}'";
    final rawInstallDir = path.dirname(appExePath);
    // 去掉多余尾反斜杠，防止 `"/DIR=`"$installDir`""` 末尾出现 `\"` 转义双引号破坏参数解析；
    // 若为盘符根目录（如 `D:\`），补双反斜杠 `D:\\` 让 Win32 命令行解析器准确还原为 `D:\`。
    final trimmedInstallDir = rawInstallDir.replaceAll(RegExp(r'[\\/]+$'), '');
    final dirParamValue =
        trimmedInstallDir.endsWith(':') ? '$trimmedInstallDir\\\\' : trimmedInstallDir;
    final exeName = path.basenameWithoutExtension(appExePath);
    return '''
\$ErrorActionPreference = 'Stop'
\$installer = ${psQuote(installerPath)}
\$appExe = ${psQuote(appExePath)}
\$installDir = ${psQuote(rawInstallDir)}
\$dirParamValue = ${psQuote(dirParamValue)}
\$workDir = ${psQuote(workDir)}
\$selfScript = ${psQuote(selfScriptPath)}
\$parentPid = $currentPid
\$exeName = ${psQuote(exeName)}
\$resultFile = Join-Path \$workDir 'update-result.txt'

function Get-AppProcesses {
  Get-Process -Name \$exeName -ErrorAction SilentlyContinue | Where-Object {
    try { \$_.Path -eq \$appExe } catch { \$false }
  }
}

# 先固定父进程句柄，再通知窗口开始保存进度。
if (-not (Test-Path -LiteralPath \$installer -PathType Leaf)) { exit 2 }
\$parent = Get-Process -Id \$parentPid
if (\$parent.Path -ne \$appExe) { exit 3 }
\$null = \$parent.Handle
[Console]::Out.WriteLine('READY')
[Console]::Out.Flush()

# PowerShell 5.1 的 Start-Process 会丢弃 Win32Exception，静态方法调用则保留异常链。
function Get-InstallerErrorCode([Exception]\$failure) {
  while (\$null -ne \$failure) {
    if (\$failure -is [System.ComponentModel.Win32Exception] -and \$failure.NativeErrorCode -eq 1223) { return 1223 }
    \$failure = \$failure.InnerException
  }
  return -1
}

\$exitCode = -1
\$setup = \$null
\$finished = \$false
\$others = @()
try {
  if (-not \$parent.WaitForExit(30000)) {
    if ((Test-Path -LiteralPath \$resultFile) -and [IO.File]::ReadAllText(\$resultFile).StartsWith("pending:\$PID`:")) {
      Set-Content -LiteralPath \$resultFile -Value -2 -Encoding ASCII
    }
    exit 4
  }
  # 仅接受由本轮交接写入的标记，父进程崩溃或就绪等待超时都不授权安装。
  if (-not (Test-Path -LiteralPath \$resultFile)) { exit 5 }
  \$marker = [IO.File]::ReadAllText(\$resultFile)
  if (-not \$marker.StartsWith("pending:\$PID`:")) { exit 6 }
  # 先给同一安装目录的播放窗口保存进度的机会；单进程提前退出时忽略竞态异常，最终以 Get-AppProcesses 兜底。
  \$others = @(Get-AppProcesses)
  foreach (\$proc in \$others) {
    try { \$null = \$proc.CloseMainWindow() } catch {}
  }
  foreach (\$proc in \$others) {
    try {
      if (-not \$proc.WaitForExit(6000) -and \$proc.Path -eq \$appExe) {
        \$proc.Kill()
        \$null = \$proc.WaitForExit(2000)
      }
    } catch {}
  }
  if (Get-AppProcesses) { throw 'App still running' }

  # 检测当前是否为每用户（/CURRENTUSER）安装：核对 HKCU 卸载项的安装路径或位于 LOCALAPPDATA 目录树内，
  # 防止机器同时残留 HKCU 键与 Program Files 管理员安装时误带 /CURRENTUSER 报 Error 5。
  \$isCurrentUserInstall = \$false
  \$normInstallDir = \$installDir.TrimEnd('\\', '/')
  \$hkcuUninstall = 'HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\{B7C4E9A2-3D51-4F8C-9E2A-6C7D1F5B8A34}_is1'
  if (Test-Path -LiteralPath \$hkcuUninstall) {
    try {
      \$hkcuLoc = (Get-ItemProperty -LiteralPath \$hkcuUninstall -Name InstallLocation -ErrorAction Stop).InstallLocation
      if (\$hkcuLoc -and \$hkcuLoc.TrimEnd('\\', '/') -eq \$normInstallDir) {
        \$isCurrentUserInstall = \$true
      }
    } catch {}
  }
  if (-not \$isCurrentUserInstall -and \$env:LOCALAPPDATA) {
    \$localBase = \$env:LOCALAPPDATA.TrimEnd('\\', '/')
    if (\$normInstallDir -eq \$localBase -or \$normInstallDir.StartsWith("\$localBase\\", [System.StringComparison]::OrdinalIgnoreCase)) {
      \$isCurrentUserInstall = \$true
    }
  }

  \$argsList = @(
    '/VERYSILENT',
    '/SUPPRESSMSGBOXES',
    '/NORESTART',
    '/SP-',
    '/CLOSEAPPLICATIONS',
    '/FORCECLOSEAPPLICATIONS',
    '/AUTOUPDATE',
    "/DIR=`"\$dirParamValue`""
  )
  if (\$isCurrentUserInstall) {
    \$argsList += '/CURRENTUSER'
  }

  # 只等安装器，避免等待 Inno 启动的新窗口。
  \$psi = New-Object System.Diagnostics.ProcessStartInfo
  \$psi.FileName = \$installer
  \$psi.WorkingDirectory = \$workDir
  \$psi.Arguments = \$argsList -join ' '
  \$psi.UseShellExecute = \$true
  \$setup = [System.Diagnostics.Process]::Start(\$psi)
  if (\$null -eq \$setup) { throw 'No installer process' }
  try { \$null = \$setup.Handle } catch { if (-not \$setup.HasExited) { throw } }
  if (-not \$setup.WaitForExit(900000)) {
    \$exitCode = -3
    throw 'Installer timed out'
  }
  \$finished = \$true
  if (\$null -ne \$setup.ExitCode) { \$exitCode = \$setup.ExitCode }
} catch {
  if (\$null -ne \$setup -and -not \$finished) {
    \$exitCode = -3
  } else {
    \$exitCode = Get-InstallerErrorCode \$_.Exception
  }
} finally {
  if (\$null -ne \$setup) { \$setup.Dispose() }
  if (\$null -ne \$parent) { try { \$parent.Dispose() } catch {} }
  foreach (\$proc in \$others) { if (\$null -ne \$proc) { try { \$proc.Dispose() } catch {} } }
}

if (\$exitCode -eq 0) { Start-Sleep -Milliseconds 900 }
if (\$null -eq \$setup -or \$finished) {
  Remove-Item -LiteralPath \$installer -Force -ErrorAction SilentlyContinue
}
if (\$exitCode -ne 0) {
  Set-Content -LiteralPath \$resultFile -Value \$exitCode -Encoding ASCII -ErrorAction SilentlyContinue
}
Remove-Item -LiteralPath \$selfScript -Force -ErrorAction SilentlyContinue
# 超时的安装器仍可能正在写文件，不抢先启动应用。
if (\$exitCode -ne -3 -and -not (Get-AppProcesses) -and (Test-Path -LiteralPath \$appExe)) {
  Start-Process -FilePath \$appExe -WorkingDirectory \$installDir
}
''';
  }

  /// 安装器可能在 PowerShell 取得退出码前重启程序，启动时以实际版本核对交接结果。
  static Future<String?> takeFailure({File? resultFile, String? currentVersion}) async {
    try {
      final file = resultFile ?? File(path.join(await _workDirectory(), 'update-result.txt'));
      if (!await file.exists()) return null;
      final status = (await file.readAsString()).trim();
      if (status.startsWith('pending:')) {
        final expected = status.split(':').last.replaceFirst(RegExp(r'^[vV]'), '');
        final actual = currentVersion ?? (await PackageInfo.fromPlatform()).version;
        await file.delete();
        return expected == actual.split('+').first ? null : '-4';
      }
      await file.delete();
      return int.tryParse(status)?.toString() ?? '-1';
    } catch (error) {
      debugPrint('[update] 无法读取更新结果 ${error.runtimeType}');
      return null;
    }
  }

  static Future<void> removeStaleUpdate({File? updateFile}) async {
    try {
      final file = updateFile ?? await _defaultUpdateFile();
      // 安装器可能先启动新窗口再退出，超时也不代表安装进程已经结束。
      final result = File(path.join(file.parent.path, 'update-result.txt'));
      if (await result.exists()) {
        final status = (await result.readAsString()).trim();
        if (status.startsWith('pending:') || status == '-3') return;
      }
      if (await file.exists()) await file.delete();
      final script = File(path.join(file.parent.path, 'auto_update.ps1'));
      if (await script.exists()) await script.delete();
    } catch (_) {}
  }

  /// 下载、校验并自动关闭软件静默安装更新。
  ///
  /// 返回 `true` 表示已成功触发更新安装（或浏览器下载页已打开）；
  /// 返回 `false` 表示由用户通过 [cancelToken] 主动取消。
  Future<bool> downloadAndInstall(
    String url,
    ValueChanged<double?> onProgress, {
    bool useMirror = true,
    String? expectedSha256,
    String? fallbackUrl,
    String? targetVersion,
    ValueChanged<UpdateInstallStage>? onStage,
    ValueChanged<UpdateDownloadProgress>? onDownloadProgress,
    CancelToken? cancelToken,
    Future<void> Function()? beforeExit,
  }) async {
    final expected = expectedSha256?.trim().toLowerCase();
    // 校验信息不可用时只打开发布页，避免浏览器直接下载未经核对的安装包。
    if (!canAutoInstall(url, expectedSha256: expected)) {
      final page = Uri.tryParse(fallbackUrl?.trim() ?? '');
      const tagPrefix = '/$repoOwner/$repoName/releases/tag/';
      final target = page != null &&
              page.scheme == 'https' &&
              page.host == 'github.com' &&
              page.userInfo.isEmpty &&
              !page.hasPort &&
              page.path.startsWith(tagPrefix) &&
              page.path.length > tagPrefix.length
          ? page
          : Uri.parse('$repoUrl/releases/latest');
      if (!await launchUrl(target, mode: LaunchMode.externalApplication)) {
        throw StateError('Unable to open update URL');
      }
      return true;
    }

    final update = await _updateFile();
    await update.parent.create(recursive: true);
    // 顺序按实测速度从快到慢排：直连 GitHub 在部分网络下只有 0.12 MB/s
    // （39.6MB 的包要 5.5 分钟），而镜像有 2.6~4.1 MB/s（10~15 秒）。
    // 原来把直连排在第一位，它并不失败、只是慢，于是永远轮不到镜像。
    final sources = [
      if (useMirror) ..._updateMirrors.map((mirror) => '$mirror$url'),
      url,
    ];
    Object? lastError;
    for (final source in sources) {
      if (cancelToken?.isCancelled ?? false) {
        await _safeDelete(update);
        return false;
      }
      onStage?.call(UpdateInstallStage.downloading);
      onProgress(null);
      try {
        await _dio.download(
          source,
          update.path,
          deleteOnError: true,
          cancelToken: cancelToken,
          options: Options(
            validateStatus: (status) =>
                status != null && status >= 200 && status < 300,
            // 没有超时的话，一个卡住的慢连接会一直挂着，不会失败、也就不会
            // 切到下一个源；这里让它在 10s 内连上、30s 内没有新数据就放弃。
            connectTimeout: _connectTimeout,
            receiveTimeout: _receiveTimeout,
          ),
          onReceiveProgress: (received, total) {
            onProgress(total <= 0 ? null : received / total);
            onDownloadProgress?.call(
              UpdateDownloadProgress(receivedBytes: received, totalBytes: total),
            );
          },
        );
        if (cancelToken?.isCancelled ?? false) {
          await _safeDelete(update);
          return false;
        }
        // 镜像只负责传输，内容是否可信必须由 Release 提供的 SHA-256 决定；
        // 校验放在源循环内，单个镜像返回 200 限流页或损坏文件时自动回退下一个源与官方直连。
        onStage?.call(UpdateInstallStage.verifying);
        final actual = (await sha256.bind(update.openRead()).single).toString();
        if (cancelToken?.isCancelled ?? false) {
          await _safeDelete(update);
          return false;
        }
        if (actual != expected) {
          await _safeDelete(update);
          lastError = StateError('更新包 SHA-256 不匹配，已删除安装包');
          continue;
        }
        lastError = null;
        break;
      } on DioException catch (error) {
        if (CancelToken.isCancel(error)) {
          await _safeDelete(update);
          return false;
        }
        await _safeDelete(update);
        lastError = error;
      } catch (error) {
        await _safeDelete(update);
        lastError = error;
      }
    }
    if (lastError != null) throw lastError;
    if (cancelToken?.isCancelled ?? false) {
      await _safeDelete(update);
      return false;
    }

    onStage?.call(UpdateInstallStage.installing);
    final onInstall = _onInstall;
    if (onInstall != null) {
      await onInstall(update);
      return true;
    }

    await _launchWindowsAutoInstaller(update, beforeExit: beforeExit, targetVersion: targetVersion);
    return true;
  }

  Future<void> _launchWindowsAutoInstaller(
    File update, {
    String? targetVersion,
    Future<void> Function()? beforeExit,
  }) async {
    final workDir = update.parent.path;
    final scriptFile = File(path.join(workDir, 'auto_update.ps1'));
    final scriptContent = buildWindowsAutoInstallScript(
      installerPath: update.path,
      appExePath: Platform.resolvedExecutable,
      currentPid: pid,
      workDir: workDir,
      selfScriptPath: scriptFile.path,
    );
    // 带 UTF-8 BOM 写入，确保 Windows PowerShell 5.1 正确解析含中文路径。
    await scriptFile.writeAsBytes(
      <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(scriptContent)],
      flush: true,
    );
    final result = File(path.join(workDir, 'update-result.txt'));
    try {
      final worker = await _startPowerShellScript(scriptFile.path, workDir);
      var ended = false;
      unawaited(worker.exitCode.then<void>((_) { ended = true; }));
      unawaited(worker.stderr.drain<void>().catchError((Object _) {}));
      try {
        await worker.stdin.close();
        final reply = await worker.stdout.transform(utf8.decoder).transform(const LineSplitter())
            .first.timeout(const Duration(seconds: 10));
        if (reply != 'READY') throw const UpdateStartException();
        if (ended) throw const UpdateStartException();
        await beforeExit?.call();
        if (ended) throw const UpdateStartException();
        await result.writeAsString('pending:${worker.pid}:${targetVersion ?? ''}', flush: true);
        if (_onExit != null) {
          _onExit();
        } else {
          // 让 runner 在 WM_DESTROY 中释放 Flutter 引擎。
          await (_onCloseWindow ?? WindowChrome.closeAfterSaving)();
        }
      } catch (_) {
        if (!ended) worker.kill();
        rethrow;
      }
    } catch (error) {
      await _safeDelete(result);
      await _safeDelete(scriptFile);
      await _safeDelete(update);
      debugPrint('[update] 安装交接失败 ${error.runtimeType}');
      throw const UpdateStartException();
    }
  }

  Future<Process> _startPowerShellScript(String scriptPath, String workDir) async {
    final arguments = <String>[
      '-NoProfile',
      '-NonInteractive',
      '-ExecutionPolicy',
      'Bypass',
      '-WindowStyle',
      'Hidden',
      '-File',
      scriptPath,
    ];
    final spawnScript = _spawnScript;
    if (spawnScript != null) {
      return spawnScript('powershell.exe', arguments, workDir);
    }
    // 使用标准管道确认 PowerShell 已经执行到交接点，避免创建进程后立即退出。
    return Process.start(
      'powershell.exe',
      arguments,
      workingDirectory: workDir,
      mode: ProcessStartMode.normal,
    );
  }

  static Future<void> _safeDelete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  /// 更新镜像，**按实测速度与稳定性排序**（越快越靠前）。
  ///
  /// 实测（下载 GitHub release 的前 2~3MB，多轮取平均）：
  ///   v4  : 3.27 / 3.09 MB/s   最稳，两轮都接近 3 MB/s
  ///   cdn : 2.97 / 0.03 MB/s   快时很快，但会掉到几乎为 0
  ///   v6  : 0.52 / 0.11 MB/s   稳定地慢
  ///   主域: 0.27 / 0.26 MB/s   稳定地慢
  ///   直连: 0.06 / 3.05 MB/s   波动极大，作为最后的兜底
  /// 这些数字会随网络环境变化，改动前最好重新测一轮。
  static const _updateMirrors = [
    'https://v4.gh-proxy.org/',
    'https://cdn.gh-proxy.org/',
    'https://gh-proxy.org/',
    'https://v6.gh-proxy.org/',
  ];

  Future<File> _updateFile() async {
    final override = _updateFileOverride;
    if (override != null) return override();
    return _defaultUpdateFile();
  }

  static Future<File> _defaultUpdateFile() async =>
      File(path.join(await _workDirectory(), '$installerBaseName.exe'));

  static Future<String> _workDirectory() async {
    final directory = await getTemporaryDirectory();
    final id = sha256.convert(utf8.encode(Platform.resolvedExecutable.toLowerCase()));
    return path.join(directory.path, appName, 'updates', id.toString().substring(0, 16));
  }
}
