import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../../core/platform_paths.dart';
import '../../core/trim_service.dart';
import '../../domain/models/comic.dart';

/// 一次章节下载的结果。
class ComicDownloadResult {
  const ComicDownloadResult._(
      this.ok, this.directory, this.savedCount, this.error);

  const ComicDownloadResult.success(String dir, int count)
      : this._(true, dir, count, null);

  const ComicDownloadResult.failure(String error)
      : this._(false, null, 0, error);

  final bool ok;
  final String? directory;
  final int savedCount;
  final String? error;
}

/// 漫画下载：逐页拉图 → 存盘前用 TrimService 裁掉白边 → 写成 JPG。
///
/// 这是 参考实现「漫画下载去白边」的等价实现：裁剪只做一次，阅读时直接读
/// 裁好的本地图，没有运行时扫描开销。
class ComicDownloadService {
  ComicDownloadService._();

  static final ComicDownloadService instance = ComicDownloadService._();

  static const String _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

  String _safe(String raw) => raw.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

  /// 用户自定义的落盘根目录；null 表示默认落点（应用支持目录/comic_downloads）。
  ///
  /// 服务是纯单例、拿不到 ref，由设置侧在加载 / 变更时调 [updateRoot] 同步进来
  /// （与 MediaPlayerInitializer.update 同一模式），阅读器里的下载也走这里。
  String? _rootOverride;
  int _stagingSeq = 0;
  final Set<String> _activeWorkDirs = <String>{};

  static String _normalizeWorkPath(String dirPath) =>
      p.normalize(dirPath).toLowerCase();

  /// 判断某目录是否正被当前进程用于章节下载暂存或原子替换备份。
  bool isActiveWorkDir(String dirPath) =>
      _activeWorkDirs.contains(_normalizeWorkPath(dirPath));

  /// 测试辅助：显式标记某目录是否处于活跃下载或替换窗口。
  void debugSetActiveWorkDir(String dirPath, {required bool active}) {
    final key = _normalizeWorkPath(dirPath);
    if (active) {
      _activeWorkDirs.add(key);
    } else {
      _activeWorkDirs.remove(key);
    }
  }

  String? get rootOverride => _rootOverride;

  void updateRoot(String? path) {
    _rootOverride = (path == null || path.isEmpty) ? null : path;
  }

  /// 当前生效的根目录：自定义优先，否则默认落点。下载页的文件夹卡与扫盘共用。
  ///
  /// 默认落点走 appStorageDirectory（与设置/记录同一套存储根）：
  /// getApplicationSupportDirectory 在 Windows 上按 exe VERSIONINFO 拼路径，
  /// 会落到历史遗留目录，文件夹卡显示的路径和应用真实数据目录对不上。
  Future<Directory> rootDir() async {
    final override = _rootOverride;
    if (override != null) return Directory(override);
    final base = await appStorageDirectory();
    return Directory('${base.path}/comic_downloads');
  }

  Future<Directory> _chapterDir(ComicDetail comic) async {
    final base = await rootDir();
    final chapter = comic.currentChapterId ?? 'default';
    return Directory(
      '${base.path}/${_safe(comic.id)}/${_safe(chapter)}',
    );
  }

  /// 下载当前章节（4 路并发拉图复用长连接，按需去白边）。onProgress(done, total) 用来更新进度条。
  Future<ComicDownloadResult> downloadChapter(
    ComicDetail comic, {
    void Function(int done, int total)? onProgress,
    TrimParams params = const TrimParams(),
    bool trimEdges = true,
    int concurrency = 4,
  }) async {
    final urls = comic.imageUrls;
    if (urls.isEmpty) {
      return const ComicDownloadResult.failure('这个章节没有图片');
    }
    final dir = await _chapterDir(comic);
    await dir.parent.create(recursive: true);
    final token =
        '${DateTime.now().microsecondsSinceEpoch}_${++_stagingSeq}';
    final chapterName = _safe(comic.currentChapterId ?? 'default');
    final stagingDir = Directory(
      p.join(dir.parent.path, '.$chapterName.tmp_$token'),
    );
    final backupDir = Directory(
      p.join(dir.parent.path, '.$chapterName.bak_$token'),
    );
    final stagingKey = _normalizeWorkPath(stagingDir.path);
    final backupKey = _normalizeWorkPath(backupDir.path);

    final workerCount = concurrency.clamp(1, 6);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..idleTimeout = const Duration(seconds: 30)
      ..maxConnectionsPerHost = workerCount + 2;
    final saved = List<String?>.filled(urls.length, null);
    var nextIndex = 0;
    var doneCount = 0;
    String? firstError;

    Future<void> removeDirQuietly(Directory target) async {
      if (await target.exists()) {
        await target.delete(recursive: true).catchError((Object _) => target);
      }
    }

    Future<void> worker() async {
      while (firstError == null) {
        final i = nextIndex;
        if (i >= urls.length) return;
        nextIndex++;
        try {
          final request = await client
              .getUrl(Uri.parse(urls[i]))
              .timeout(const Duration(seconds: 20));
          request.headers.set(HttpHeaders.userAgentHeader, _ua);
          final response = await request.close().timeout(
            const Duration(seconds: 20),
          );
          if (response.statusCode != HttpStatus.ok) {
            await response.drain<void>().catchError((_) {});
            firstError ??= '第 ${i + 1} 页 HTTP ${response.statusCode}';
            return;
          }
          final bytes = await _readAll(
            response,
          ).timeout(const Duration(seconds: 30));
          if (firstError != null) return;
          // 未启用去白边时直接校验图片头魔数并原字节落盘，跳过完整解码与重编码。
          final Uint8List? outputBytes;
          if (!trimEdges) {
            outputBytes = _hasImageMagic(bytes) ? bytes : null;
          } else {
            outputBytes = await _trimOrKeepBytesAsync(bytes, params);
          }
          if (outputBytes == null || outputBytes.isEmpty) {
            firstError ??= '第 ${i + 1} 页图片内容无效或无法解码';
            return;
          }
          final out = File(
            '${stagingDir.path}/${i.toString().padLeft(4, '0')}.jpg',
          );
          await out.writeAsBytes(outputBytes, flush: true);
          saved[i] = out.path;
          doneCount++;
          onProgress?.call(doneCount, urls.length);
        } catch (error) {
          // 一路出错立刻记下并通知其余并发 worker 停手，避免继续浪费流量跑完剩余页。
          firstError ??= '第 ${i + 1} 页下载失败：$error';
          return;
        }
      }
    }

    try {
      _activeWorkDirs.add(stagingKey);
      _activeWorkDirs.add(backupKey);
      await stagingDir.create(recursive: true);
      await Future.wait(
        List<Future<void>>.generate(
          workerCount < urls.length ? workerCount : urls.length,
          (_) => worker(),
        ),
      );
      final savedCount = saved.whereType<String>().length;
      if (firstError != null || savedCount != urls.length) {
        return ComicDownloadResult.failure(
          firstError ?? '章节下载不完整：$savedCount / ${urls.length}',
        );
      }
      // 核实临时目录中实际非空图片数与页数完全一致，再写入 meta.json。
      var verifiedFiles = 0;
      await for (final entity in stagingDir.list()) {
        if (entity is File &&
            entity.path.endsWith('.jpg') &&
            await entity.length() > 0) {
          verifiedFiles++;
        }
      }
      if (verifiedFiles != urls.length) {
        return ComicDownloadResult.failure(
          '章节下载文件校验不完整：$verifiedFiles / ${urls.length}',
        );
      }
      final meta = <String, Object?>{
        'comicId': comic.id,
        'title': comic.title,
        'chapterId': comic.currentChapterId,
        'pageCount': comic.pageCount,
        'savedCount': savedCount,
        'trimmed': trimEdges,
        'coverUrl': comic.coverUrl,
        'savedAt': DateTime.now().toIso8601String(),
      };
      await File(
        '${stagingDir.path}/meta.json',
      ).writeAsString(jsonEncode(meta), flush: true);

      // 全部页面与元数据均落盘后，再以带回滚保护的方式替换正式目录，
      // 避免重新下载中途失败破坏原有完整的章节缓存。
      var movedOldToBackup = false;
      try {
        if (await dir.exists()) {
          await dir.rename(backupDir.path);
          movedOldToBackup = true;
        }
        await stagingDir.rename(dir.path);
      } catch (_) {
        if (movedOldToBackup && !await dir.exists() && await backupDir.exists()) {
          await backupDir.rename(dir.path).catchError((Object _) => backupDir);
        }
        rethrow;
      }
      if (movedOldToBackup) {
        await removeDirQuietly(backupDir);
      }
      return ComicDownloadResult.success(dir.path, savedCount);
    } catch (error) {
      return ComicDownloadResult.failure('下载失败：$error');
    } finally {
      client.close(force: true);
      await removeDirQuietly(stagingDir);
      _activeWorkDirs.remove(stagingKey);
      _activeWorkDirs.remove(backupKey);
    }
  }

  /// 已下载章节的本地图片（阅读器优先走这里）。
  Future<List<String>> localImages(ComicDetail comic) async {
    final dir = await _chapterDir(comic);
    if (!await dir.exists()) return const [];
    final files = <File>[];
    await for (final entity in dir.list()) {
      if (entity is File && entity.path.toLowerCase().endsWith('.jpg')) {
        files.add(entity);
      }
    }
    files.sort((a, b) => a.path.compareTo(b.path));
    return files.map((file) => file.path).toList();
  }

  Future<Uint8List> _readAll(HttpClientResponse response) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }
}

/// 快速检查字节头是否为常见图片格式（JPEG/PNG/GIF/WebP/BMP）。
bool _hasImageMagic(Uint8List bytes) {
  if (bytes.length < 12) return false;
  // JPEG
  if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) return true;
  // PNG
  if (bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) {
    return true;
  }
  // GIF
  if (bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46) return true;
  // WebP (RIFF....WEBP)
  if (bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return true;
  }
  // BMP
  if (bytes[0] == 0x42 && bytes[1] == 0x4D) return true;
  return false;
}

/// 顶层异步包装：在独立 Isolate 中执行去白边，切断局部闭包对外部上下文的捕获。
Future<Uint8List?> _trimOrKeepBytesAsync(Uint8List bytes, TrimParams params) =>
    Isolate.run(() => _trimOrKeepBytes(bytes, params));

/// 独立 Isolate 入口：校验图像可读性并按需裁白边，未裁剪时原样保留字节。
Uint8List? _trimOrKeepBytes(Uint8List bytes, TrimParams params) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  final trimmed = TrimService.processImage(decoded, params);
  if (trimmed == null) return bytes;
  return Uint8List.fromList(img.encodeJpg(trimmed, quality: 92));
}
