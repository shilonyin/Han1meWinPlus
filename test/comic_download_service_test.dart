import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:han1me_win_plus/src/core/platform_paths.dart';
import 'package:han1me_win_plus/src/domain/models/comic.dart';
import 'package:han1me_win_plus/src/features/comics/comic_download_service.dart';

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('comic_dl_service_');
    debugAppStorageRoot = temp.path;
    ComicDownloadService.instance.updateRoot(null);
    HttpOverrides.global = null;
  });

  tearDown(() async {
    ComicDownloadService.instance.updateRoot(null);
    debugAppStorageRoot = null;
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('HTTP 200 返回 HTML 错误页时必须判失败并清理残缺章节目录', () async {
    final validJpg = img.encodeJpg(img.Image(width: 16, height: 16));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      if (request.uri.path == '/0') {
        request.response.add(validJpg);
      } else {
        // 模拟图床或风控网关返回 HTTP 200 的 HTML 错误页。
        request.response.headers.contentType = ContentType.html;
        request.response.write('<html><body>Access Denied</body></html>');
      }
      await request.response.close();
    });
    final base = 'http://127.0.0.1:${server.port}';

    final result = await ComicDownloadService.instance.downloadChapter(
      ComicDetail(
        id: 'dl-html',
        title: 'HTML 误判测试',
        coverUrl: '',
        pageCount: 2,
        tags: const [],
        currentChapterId: 'ch1',
        imageUrls: ['$base/0', '$base/1'],
      ),
      trimEdges: false,
      concurrency: 1,
    );

    expect(result.ok, isFalse);
    expect(result.error, contains('第 2 页'));
    final chapterDir = Directory('${temp.path}/comic_downloads/dl-html/ch1');
    expect(chapterDir.existsSync(), isFalse, reason: '失败后不得留下缺页目录或 meta.json');
  });

  test('去白边模式下 HTTP 200 返回损坏 JPG 无法解码时必须判失败并清理残缺目录', () async {
    final validJpg = img.encodeJpg(img.Image(width: 16, height: 16));
    // 带合法 JPG 魔数但数据截断损坏，img.decodeImage 会返回 null。
    final brokenJpg = <int>[0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x02, 0x00, 0x00];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.add(request.uri.path == '/0' ? validJpg : brokenJpg);
      await request.response.close();
    });
    final base = 'http://127.0.0.1:${server.port}';

    final result = await ComicDownloadService.instance.downloadChapter(
      ComicDetail(
        id: 'dl-broken',
        title: '损坏图片测试',
        coverUrl: '',
        pageCount: 2,
        tags: const [],
        currentChapterId: 'ch1',
        imageUrls: ['$base/0', '$base/1'],
      ),
      trimEdges: true,
      concurrency: 1,
    );

    expect(result.ok, isFalse);
    expect(result.error, contains('第 2 页'));
    final chapterDir = Directory('${temp.path}/comic_downloads/dl-broken/ch1');
    expect(chapterDir.existsSync(), isFalse);
  });

  test('所有页面均为合法图片时下载成功并写入完整 meta.json', () async {
    final validJpg = img.encodeJpg(img.Image(width: 16, height: 16));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.add(validJpg);
      await request.response.close();
    });
    final base = 'http://127.0.0.1:${server.port}';

    final result = await ComicDownloadService.instance.downloadChapter(
      ComicDetail(
        id: 'dl-ok',
        title: '正常下载测试',
        coverUrl: '',
        pageCount: 2,
        tags: const [],
        currentChapterId: 'ch1',
        imageUrls: ['$base/0', '$base/1'],
      ),
      trimEdges: false,
      concurrency: 2,
    );

    expect(result.ok, isTrue);
    expect(result.savedCount, 2);
    final metaFile = File('${result.directory}/meta.json');
    expect(metaFile.existsSync(), isTrue);
    final meta = jsonDecode(await metaFile.readAsString()) as Map<String, dynamic>;
    expect(meta['savedCount'], 2);
  });

  test('已有完整章节重复下载中途失败时，原完整缓存与 meta.json 毫发无损且临时目录已清理', () async {
    final page1V1 = img.encodeJpg(
      img.fill(img.Image(width: 16, height: 16), color: img.ColorRgb8(200, 10, 10)),
    );
    final page2V1 = img.encodeJpg(
      img.fill(img.Image(width: 16, height: 16), color: img.ColorRgb8(10, 200, 10)),
    );
    final page1V2 = img.encodeJpg(
      img.fill(img.Image(width: 16, height: 16), color: img.ColorRgb8(10, 10, 200)),
    );
    var round = 1;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      if (round == 1) {
        request.response.add(request.uri.path == '/0' ? page1V1 : page2V1);
      } else if (round == 2) {
        if (request.uri.path == '/0') {
          request.response.add(page1V2);
        } else {
          request.response.headers.contentType = ContentType.html;
          request.response.write('<html><body>502 Bad Gateway</body></html>');
        }
      } else {
        request.response.add(request.uri.path == '/0' ? page1V2 : page2V1);
      }
      await request.response.close();
    });
    final base = 'http://127.0.0.1:${server.port}';
    final comic = ComicDetail(
      id: 'dl-redownload',
      title: '重复下载保护测试',
      coverUrl: '',
      pageCount: 2,
      tags: const [],
      currentChapterId: 'ch1',
      imageUrls: ['$base/0', '$base/1'],
    );

    // 第 1 次完整下载成功。
    final first = await ComicDownloadService.instance.downloadChapter(
      comic,
      trimEdges: false,
      concurrency: 1,
    );
    expect(first.ok, isTrue);
    final chapterDir = Directory(first.directory!);
    final originalPage0 = await File('${chapterDir.path}/0000.jpg').readAsBytes();
    final originalPage1 = await File('${chapterDir.path}/0001.jpg').readAsBytes();
    final originalMeta = await File('${chapterDir.path}/meta.json').readAsString();

    // 第 2 次重新下载：第 1 页成功拿到新图，第 2 页返回 HTML 失败。
    round = 2;
    final second = await ComicDownloadService.instance.downloadChapter(
      comic,
      trimEdges: false,
      concurrency: 1,
    );
    expect(second.ok, isFalse);
    expect(second.error, contains('第 2 页'));

    // 断言原完整缓存两页与 meta.json 字节级完好无损。
    expect(await File('${chapterDir.path}/0000.jpg').readAsBytes(), originalPage0);
    expect(await File('${chapterDir.path}/0001.jpg').readAsBytes(), originalPage1);
    expect(await File('${chapterDir.path}/meta.json').readAsString(), originalMeta);

    // 断言父目录下无任何 .tmp_ / .bak_ 临时目录残留。
    final entries = await chapterDir.parent
        .list()
        .map((e) => e.path.split(Platform.pathSeparator).last)
        .toList();
    expect(entries, ['ch1']);

    // 第 3 次重新下载全部成功时，新图原子替换旧缓存，且同样不留临时或备份目录。
    round = 3;
    final third = await ComicDownloadService.instance.downloadChapter(
      comic,
      trimEdges: false,
      concurrency: 1,
    );
    expect(third.ok, isTrue);
    expect(third.savedCount, 2);
    expect(await File('${chapterDir.path}/0000.jpg').readAsBytes(), page1V2);
    expect(await File('${chapterDir.path}/0001.jpg').readAsBytes(), page2V1);
    final entriesAfterSuccess = await chapterDir.parent
        .list()
        .map((e) => e.path.split(Platform.pathSeparator).last)
        .toList();
    expect(entriesAfterSuccess, ['ch1']);
  });
}
