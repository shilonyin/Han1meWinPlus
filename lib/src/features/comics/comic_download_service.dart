import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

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

  /// 下载当前章节。onProgress(done, total) 用来更新进度条。
  Future<ComicDownloadResult> downloadChapter(
    ComicDetail comic, {
    void Function(int done, int total)? onProgress,
    TrimParams params = const TrimParams(),
  }) async {
    final urls = comic.imageUrls;
    if (urls.isEmpty) {
      return const ComicDownloadResult.failure('这个章节没有图片');
    }
    final dir = await _chapterDir(comic);
    await dir.create(recursive: true);

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    final saved = <String>[];
    try {
      for (var i = 0; i < urls.length; i += 1) {
        final request = await client.getUrl(Uri.parse(urls[i]));
        request.headers.set(HttpHeaders.userAgentHeader, _ua);
        final response = await request.close();
        if (response.statusCode != HttpStatus.ok) {
          return ComicDownloadResult.failure(
              '第 ${i + 1} 页 HTTP ${response.statusCode}');
        }
        final bytes = await _readAll(response);
        // 把图片解码、白边裁剪与编码下沉到独立 Isolate，避免阻塞 UI 线程导致掉帧；
        // 不需要裁剪时直接落盘原字节，省去二次重编码的耗时与画质损失。
        final outputBytes = await Isolate.run(() => _trimOrKeepBytes(bytes, params));
        if (outputBytes == null) continue;
        final out = File(
          '${dir.path}/${i.toString().padLeft(4, '0')}.jpg',
        );
        await out.writeAsBytes(outputBytes, flush: true);
        saved.add(out.path);
        onProgress?.call(i + 1, urls.length);
      }

      final meta = <String, Object?>{
        'comicId': comic.id,
        'title': comic.title,
        'chapterId': comic.currentChapterId,
        'pageCount': comic.pageCount,
        'savedCount': saved.length,
        'trimmed': true,
        'coverUrl': comic.coverUrl,
        'savedAt': DateTime.now().toIso8601String(),
      };
      await File('${dir.path}/meta.json')
          .writeAsString(jsonEncode(meta), flush: true);
      return ComicDownloadResult.success(dir.path, saved.length);
    } catch (error) {
      return ComicDownloadResult.failure('下载失败：$error');
    } finally {
      client.close(force: true);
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

/// 独立 Isolate 入口：校验图像可读性并按需裁白边，未裁剪时原样保留字节。
Uint8List? _trimOrKeepBytes(Uint8List bytes, TrimParams params) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  final trimmed = TrimService.processImage(decoded, params);
  if (trimmed == null) return bytes;
  return Uint8List.fromList(img.encodeJpg(trimmed, quality: 92));
}
