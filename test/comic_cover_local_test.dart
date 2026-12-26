// 回归：已缓存的漫画必须能离线看到自己的封面。
//
// 实测故障：封面只有网络地址，源站一挂或断网就只剩空书本图标，
// 看起来像「没下载成功」。缓存时把封面一并落盘，卡片优先用本地文件。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/core/platform_paths.dart';
import 'package:han1me_win_plus/src/data/local/comic_download_repository.dart';
import 'package:han1me_win_plus/src/data/local/comic_store.dart';
import 'package:han1me_win_plus/src/domain/models/comic.dart';
import 'package:han1me_win_plus/src/features/cache/cache_cards.dart';
import 'package:han1me_win_plus/src/features/cache/comic_downloads_view.dart';

/// 本地 HTTP 服务：按路径返回页面字节，`/cover` 返回封面。
Future<HttpServer> _serve(List<List<int>> pages, List<int> cover) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    if (request.uri.path == '/cover') {
      request.response.add(cover);
    } else {
      final index = int.tryParse(request.uri.path.replaceAll('/', '')) ?? 0;
      if (index >= pages.length) {
        request.response.statusCode = HttpStatus.notFound;
      } else {
        request.response.add(pages[index]);
      }
    }
    await request.response.close();
  });
  return server;
}

void main() {
  late Directory temp;

  late File coverFile;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('comic_cover_');
    debugAppStorageRoot = temp.path;
    ComicDownloadStore.resetForTesting();
    HttpOverrides.global = null;
    coverFile = File('${temp.path}/Comic/x.cover.jpg');
    await coverFile.create(recursive: true);
    await coverFile.writeAsBytes(img.encodeJpg(img.Image(width: 8, height: 8)));
  });

  tearDown(() async {
    debugAppStorageRoot = null;
    ComicDownloadStore.resetForTesting();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('cache() 把封面存成本地文件，并写进 coverPath', () async {
    final jpg = img.encodeJpg(img.Image(width: 8, height: 8));
    final server = await _serve([jpg, jpg], jpg);
    addTearDown(() => server.close(force: true));
    final base = 'http://127.0.0.1:${server.port}';

    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(comicCacheProvider.notifier);
    await container.read(comicCacheProvider.future);
    await controller.cache(ComicDetail(
      id: 'cov1',
      title: '封面测试',
      coverUrl: '$base/cover',
      pageCount: 2,
      tags: const [],
      imageUrls: ['$base/0', '$base/1'],
    ));

    final entry = container
        .read(comicCacheProvider)
        .valueOrNull!
        .firstWhere((item) => item.id == 'cov1');
    expect(entry.coverPath, isNotNull);
    final cover = File(entry.coverPath!);
    expect(cover.existsSync(), isTrue);
    expect(cover.lengthSync(), greaterThan(0));
    // 约定路径也要对得上：卡片按 `<id>.cover.jpg` 探测。
    expect(await comicCoverFile('cov1').then((f) => f.exists()), isTrue);
  });

  test('封面下载失败不影响整本缓存，coverPath 留空', () async {
    final jpg = img.encodeJpg(img.Image(width: 8, height: 8));
    // /cover 返回 404：封面拿不到，但页面正常。
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      if (request.uri.path == '/cover') {
        request.response.statusCode = HttpStatus.notFound;
      } else {
        request.response.add(jpg);
      }
      await request.response.close();
    });
    final base = 'http://127.0.0.1:${server.port}';

    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(comicCacheProvider.notifier);
    await container.read(comicCacheProvider.future);
    await controller.cache(ComicDetail(
      id: 'cov2',
      title: '无封面',
      coverUrl: '$base/cover',
      pageCount: 1,
      tags: const [],
      imageUrls: ['$base/0'],
    ));

    final entry = container
        .read(comicCacheProvider)
        .valueOrNull!
        .firstWhere((item) => item.id == 'cov2');
    expect(entry.coverPath, isNull);
    expect(File('${temp.path}/Comic/cov2.zip').existsSync(), isTrue,
        reason: '封面是次要资源，失败不能拖垮整本缓存');
  });

  test('ensureCoverFromArchive 能从归档里抽出第一页当封面', () async {
    final jpg = img.encodeJpg(img.Image(width: 8, height: 8));
    final server = await _serve([jpg, jpg], jpg);
    addTearDown(() => server.close(force: true));
    final base = 'http://127.0.0.1:${server.port}';

    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(comicCacheProvider.notifier);
    await container.read(comicCacheProvider.future);
    await controller.cache(ComicDetail(
      id: 'cov3',
      title: '老数据',
      coverUrl: '$base/cover',
      pageCount: 2,
      tags: const [],
      imageUrls: ['$base/0', '$base/1'],
    ));

    // 模拟修复前的老数据：封面文件不存在。
    final cover = await comicCoverFile('cov3');
    if (await cover.exists()) await cover.delete();

    final created = await ComicCacheController.ensureCoverFromArchive(
        'cov3', '${temp.path}/Comic/cov3.zip');
    expect(created, isNotNull);
    expect(await created!.length(), greaterThan(0));
  });

  test('computeComicStorage 把本地封面计入「封面」一档', () async {
    final jpg = img.encodeJpg(img.Image(width: 8, height: 8));
    final server = await _serve([jpg], jpg);
    addTearDown(() => server.close(force: true));
    final base = 'http://127.0.0.1:${server.port}';

    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(comicCacheProvider.notifier);
    await container.read(comicCacheProvider.future);
    await controller.cache(ComicDetail(
      id: 'cov4',
      title: '占用',
      coverUrl: '$base/cover',
      pageCount: 1,
      tags: const [],
      imageUrls: ['$base/0'],
    ));

    final usage =
        await computeComicStorage(ComicDownloadStore.instance.records);
    expect(usage.coverBytes, greaterThan(0));
    // 封面不能混进「章节图片」：两个口径分开统计。
    expect(usage.comicBytes['cov4'], usage.imageBytes);
  });

  testWidgets('卡片拿到本地封面时用 FileImage，不请求网络', (tester) async {
    // 文件必须在 setUp/runAsync 里写：testWidgets 的假异步区不跑真实 IO。
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Center(
        child: SizedBox(
          width: 200,
          child: CacheGridCard(
            cover: CoverImage(image: FileImage(coverFile)),
            title: '本地封面',
            statusLabel: '已完成',
            coverAspectRatio: .68,
            countLabel: '1 章',
            onTap: () {},
          ),
        ),
      ),
    ));
    await tester.pump();

    final card = tester.widget<CacheGridCard>(find.byType(CacheGridCard));
    expect(card.cover!.image, isA<FileImage>());
    expect(card.networkCoverUrl, isNull);
  });

  group('comicSafeBasename 与归档封面路径一致性', () {
    test('纯安全 ID 保持原样兼容老缓存，非法字符/碰撞/保留设备名均稳定隔离', () {
      expect(comicSafeBasename('cov1'), 'cov1');
      expect(comicSafeBasename('123456_abc-9'), '123456_abc-9');

      // 斜杠与反斜杠清洗结果相近但原始 ID 不同，必须通过稳定哈希隔离，绝不互相覆盖。
      final slash = comicSafeBasename('a/b');
      final backslash = comicSafeBasename(r'a\b');
      expect(slash, isNot(backslash));
      expect(slash, comicSafeBasename('a/b'));
      expect(slash.contains('/'), isFalse);
      expect(backslash.contains(r'\'), isFalse);

      // 冒号、首尾点与空格、超长 ID。
      final colon = comicSafeBasename('src:1001');
      expect(colon.contains(':'), isFalse);
      final trimmed = comicSafeBasename('  .abc.  ');
      expect(trimmed.startsWith('.'), isFalse);
      expect(trimmed.endsWith('.'), isFalse);
      expect(trimmed.trim(), trimmed);
      final longName = comicSafeBasename('x' * 150);
      expect(longName.length, lessThanOrEqualTo(96));

      // Windows 保留设备名必须规避（忽略大小写及带点后缀）。
      for (final reserved in const ['CON', 'prn', 'AUX', 'nul', 'COM1', 'lpt9', 'CON.txt']) {
        final safe = comicSafeBasename(reserved);
        expect(safe.toLowerCase(), isNot(reserved.toLowerCase()));
        expect(safe.startsWith('_'), isTrue);
      }
    });

    test('含斜杠与冒号的漫画 ID 归档后可通过 comicCoverFile 精确命中本地封面，且删除级联清理', () async {
      final jpg = img.encodeJpg(img.Image(width: 8, height: 8));
      final server = await _serve([jpg, jpg], jpg);
      addTearDown(() => server.close(force: true));
      final base = 'http://127.0.0.1:${server.port}';

      const specialId = 'source/book:42';
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final controller = container.read(comicCacheProvider.notifier);
      await container.read(comicCacheProvider.future);
      await controller.cache(ComicDetail(
        id: specialId,
        title: '特殊 ID 归档',
        coverUrl: '$base/cover',
        pageCount: 2,
        tags: const [],
        imageUrls: ['$base/0', '$base/1'],
      ));

      final entry = container
          .read(comicCacheProvider)
          .valueOrNull!
          .firstWhere((item) => item.id == specialId);
      final lookedUpCover = await comicCoverFile(specialId);
      expect(entry.coverPath, lookedUpCover.path);
      expect(await lookedUpCover.exists(), isTrue);
      expect(File(entry.archivePath).existsSync(), isTrue);

      // 删除归档同时清理对应封面。
      await controller.delete(entry);
      expect(File(entry.archivePath).existsSync(), isFalse);
      expect(await lookedUpCover.exists(), isFalse);
    });
  });
}