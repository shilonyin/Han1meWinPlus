import 'dart:convert' show utf8;
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_identity.dart';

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

class UpdateInstaller {
  UpdateInstaller(
    this._dio, {
    Future<File> Function()? updateFile,
    Future<void> Function(File update)? onInstall,
    VoidCallback? onExit,
  }) : _updateFileOverride = updateFile,
       _onInstall = onInstall,
       _onExit = onExit;

  final Dio _dio;
  final Future<File> Function()? _updateFileOverride;
  final Future<void> Function(File update)? _onInstall;
  final VoidCallback? _onExit;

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
  /// 2. 通过 `Start-Process`（ShellExecuteEx）拉起 Inno Setup 静默安装并精准覆盖当前安装目录，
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
    String psQuote(String value) => "'${value.replaceAll("'", "''")}'";
    final rawInstallDir = path.dirname(appExePath);
    // 去掉多余尾反斜杠，防止 `"/DIR=`"$installDir`""` 末尾出现 `\"` 转义双引号破坏参数解析；
    // 若为盘符根目录（如 `D:\`），补双反斜杠 `D:\\` 让 Win32 命令行解析器准确还原为 `D:\`。
    final trimmedInstallDir = rawInstallDir.replaceAll(RegExp(r'[\\/]+$'), '');
    final dirParamValue =
        trimmedInstallDir.endsWith(':') ? '$trimmedInstallDir\\\\' : trimmedInstallDir;
    final exeName = path.basenameWithoutExtension(appExePath);
    return '''
\$ErrorActionPreference = 'SilentlyContinue'
\$installer = ${psQuote(installerPath)}
\$appExe = ${psQuote(appExePath)}
\$installDir = ${psQuote(rawInstallDir)}
\$dirParamValue = ${psQuote(dirParamValue)}
\$workDir = ${psQuote(workDir)}
\$selfScript = ${psQuote(selfScriptPath)}
\$parentPid = $currentPid
\$exeName = ${psQuote(exeName)}

try {
  \$p = Get-Process -Id \$parentPid -ErrorAction SilentlyContinue
  if (\$p) { \$null = \$p.WaitForExit(10000) }
} catch {}

# 清理同应用残留进程（如独立播放窗口），避免 DLL 占用导致静默覆盖失败。
\$deadline = (Get-Date).AddSeconds(6)
while ((Get-Date) -lt \$deadline) {
  \$others = Get-Process -Name \$exeName -ErrorAction SilentlyContinue
  if (-not \$others) { break }
  foreach (\$proc in \$others) {
    try { \$proc.Kill(); \$null = \$proc.WaitForExit(2000) } catch {}
  }
  Start-Sleep -Milliseconds 250
}

# 检测当前是否为每用户（/CURRENTUSER）安装：命中 HKCU 卸载项或位于用户目录下时避免强制触发管理员 UAC。
\$isCurrentUserInstall = \$false
\$hkcuUninstall = 'HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\{B7C4E9A2-3D51-4F8C-9E2A-6C7D1F5B8A34}_is1'
if (Test-Path -LiteralPath \$hkcuUninstall) {
  \$isCurrentUserInstall = \$true
} elseif (\$env:LOCALAPPDATA -and \$installDir.StartsWith(\$env:LOCALAPPDATA, [System.StringComparison]::OrdinalIgnoreCase)) {
  \$isCurrentUserInstall = \$true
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

\$exitCode = -1
try {
  \$setup = Start-Process -FilePath \$installer -ArgumentList \$argsList -WorkingDirectory \$workDir -PassThru -Wait
  if (\$setup) { \$exitCode = \$setup.ExitCode }
} catch {
  \$exitCode = -1
}

if (\$exitCode -eq 0) {
  Start-Sleep -Milliseconds 900
  Remove-Item -LiteralPath \$installer -Force -ErrorAction SilentlyContinue
}
\$running = Get-Process -Name \$exeName -ErrorAction SilentlyContinue
if (-not \$running -and (Test-Path -LiteralPath \$appExe)) {
  Start-Process -FilePath \$appExe -WorkingDirectory \$installDir
}
Remove-Item -LiteralPath \$selfScript -Force -ErrorAction SilentlyContinue
''';
  }

  Future<void> removeStaleUpdate() async {
    try {
      final file = await _updateFile();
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
    ValueChanged<UpdateInstallStage>? onStage,
    ValueChanged<UpdateDownloadProgress>? onDownloadProgress,
    CancelToken? cancelToken,
    Future<void> Function()? beforeExit,
  }) async {
    final expected = expectedSha256?.trim().toLowerCase();
    // 没有可信校验值就不能自动安装：下载源被劫持时会装上被篡改的包。
    // 但也不能把用户堵死在一条报错上 —— 这种情况交给浏览器，让用户自己去 Releases
    // 页面下载（那边能核对 SHA256SUMS.txt）。GitHub API 额度耗尽时走 Atom feed 兜底，
    // 那条路拿不到资产列表，`sha256` 恒为 null，于是每次额度耗尽都会撞到这里。
    if (!canAutoInstall(url, expectedSha256: expected)) {
      final target = Uri.parse(
        url.trim().isEmpty ? '$repoUrl/releases/latest' : url,
      );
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

    await _launchWindowsAutoInstaller(update, beforeExit: beforeExit);
    return true;
  }

  Future<void> _launchWindowsAutoInstaller(
    File update, {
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
    if (beforeExit != null) {
      try {
        await beforeExit();
      } catch (error) {
        debugPrint('[update] beforeExit failed: $error');
      }
    }
    await Process.start(
      'powershell.exe',
      <String>[
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Hidden',
        '-File',
        scriptFile.path,
      ],
      workingDirectory: workDir,
      mode: ProcessStartMode.detached,
    );
    final exitFn = _onExit;
    if (exitFn != null) {
      exitFn();
      return;
    }
    exit(0);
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
    final directory = await getTemporaryDirectory();
    return File(
      path.join(directory.path, appName, 'updates', '$installerBaseName.exe'),
    );
  }
}
