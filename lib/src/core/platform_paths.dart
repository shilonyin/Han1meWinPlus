import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

const androidDefaultDownloadPath = '/storage/emulated/0/Android/data/com.liar.han1meplus/files/Download/';

bool isAndroidDownloadPath(String path) => path.startsWith('/storage/emulated/0/');

/// Windows 盘符绝对路径（`C:\...` / `D:/...`）。
final _windowsDrivePath = RegExp(r'^[A-Za-z]:[\\/]');

/// 这个地址是不是磁盘上的文件（而不是网络 URL）。
///
/// 只判断 `startsWith('/')` 会漏掉 Windows：本地下载的图片是 `C:\...\1.jpg`，
/// 被当成网络地址交给 CachedNetworkImageProvider 后只能渲染成破图。
/// 阅读器、预取、视频播放器都靠这一个判定分岔，不要在各处各写一份。
bool isLocalFilePath(String value) {
  if (value.isEmpty) return false;
  if (value.startsWith('file://')) return true;
  if (value.startsWith('/')) return true;
  return _windowsDrivePath.hasMatch(value);
}

/// 把地址还原成可以交给 dart:io 的路径：`file://` 去掉协议，其余原样返回。
String localPathOf(String value) =>
    value.startsWith('file://') ? Uri.parse(value).toFilePath() : value;

/// Folder under %APPDATA% that holds settings, history and downloads.
///
/// Windows used to resolve this through `getApplicationSupportDirectory`, which
/// builds the path out of the executable's CompanyName/ProductName version
/// resource. Adding a VERSIONINFO block therefore silently moved the folder and
/// orphaned every existing setting, account and watch history. The name is
/// pinned here instead so it cannot move again.
const _windowsStorageFolder = 'han1me_win_plus';

/// 测试注入口：把 appStorageDirectory 指到临时目录，测试不读写真实 %APPDATA%。
///
/// 生产恒为 null。Windows 分支直接读环境变量、不走平台通道，测试里没法用
/// mock channel 拦它，所以留这个显式口子（与 ComicDownloadStore.debugSetRecords 同一思路）。
@visibleForTesting
String? debugAppStorageRoot;

Future<Directory> appStorageDirectory() async {
  final directory = await _storageDirectory();
  await directory.create(recursive: true);
  return directory;
}

Future<Directory> _storageDirectory() async {
  final debugRoot = debugAppStorageRoot;
  if (debugRoot != null) return Directory(debugRoot);
  if (Platform.isWindows) {
    final appData = Platform.environment['APPDATA'];
    if (appData != null && appData.isNotEmpty) return Directory(path.join(appData, _windowsStorageFolder));
  }
  return getApplicationSupportDirectory();
}

Future<Directory> downloadStorageDirectory() async {
  if (Platform.isAndroid) {
    final external = await getExternalStorageDirectory();
    if (external != null) return Directory(path.join(external.path, 'Download'));
  }
  return Directory(path.join((await appStorageDirectory()).path, 'Download'));
}

Future<String> resolveDefaultDownloadPath() async {
  final directory = await downloadStorageDirectory();
  await directory.create(recursive: true);
  return directory.path;
}

Future<String> normalizeDownloadPath(String value) async {
  if (value.trim().isEmpty || (!Platform.isAndroid && isAndroidDownloadPath(value))) {
    return resolveDefaultDownloadPath();
  }
  var resolved = value.trim();
  if (Platform.isWindows) {
    final environment = {for (final entry in Platform.environment.entries) entry.key.toLowerCase(): entry.value};
    resolved = resolved.replaceAllMapped(RegExp(r'%([^%]+)%'), (match) => environment[match.group(1)!.toLowerCase()] ?? match.group(0)!);
  } else if (resolved == '~' || resolved.startsWith('~/')) {
    final home = Platform.environment['HOME'];
    if (home != null) resolved = path.join(home, resolved.substring(2));
  }
  return Directory(resolved).absolute.path;
}

String platformDownloadPathHint(String fallbackHint) {
  if (Platform.isWindows) return r'%APPDATA%\han1me_win_plus\Download';
  if (Platform.isMacOS) return '~/Library/Application Support/han1me_plus/Download';
  if (Platform.isLinux) return '~/.local/share/han1me_plus/Download';
  if (Platform.isIOS) return '~/Documents/Download';
  return fallbackHint;
}
