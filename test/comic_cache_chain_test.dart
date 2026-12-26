// 回归：「缓存」→「已缓存」→ 阅读器这条链路必须真的通。
//
// 实测过的故障形态：详情页「缓存」拿到的 VeneraX 详情不带分页图，
// cache() 对空 imageUrls 也照样产出 22 字节的空 zip 并登记条目、弹「完成」；
// 而下载页「已缓存」只读 ComicDownloadStore，归档缓存（comic_cache.json）
// 里的条目永远不出现 —— 用户看到「完成」却哪里都找不到内容。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/platform_paths.dart';
import 'package:han1me_win_plus/src/data/local/comic_download_repository.dart';
import 'package:han1me_win_plus/src/data/local/comic_store.dart';
import 'package:han1me_win_plus/src/data/local/download_repository.dart';
import 'package:han1me_win_plus/src/domain/models/comic.dart';
import 'package:han1me_win_plus/src/domain/models/download.dart';
import 'package:han1me_win_plus/src/features/cache/cache_page.dart';
import 'package:han1me_win_plus/src/features/cache/comic_downloads_view.dart';
import 'package:han1me_win_plus/src/features/comics/comic_download_service.dart';

class _Fake extends DownloadController {
  @override
  Future<DownloadState> build() async => DownloadState(
        groups: [
          DownloadGroup(id: 'default', name: 'Cached', createdAt: 0),
        ],
        tasks: const [],
      );
}

Widget _app() => ProviderScope(
      overrides: [downloadProvider.overrideWith(() => _Fake())],
      child: MaterialApp(
        theme: appTheme(null, const Color(0xffb3265a), brightness: Brightness.dark),
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const CachePage(),
      ),
    );

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('comic_chain_');
    debugAppStorageRoot = temp.path;
    ComicDownloadStore.resetForTesting();
  });

  tearDown(() async {
    debugAppStorageRoot = null;
    ComicDownloadStore.resetForTesting();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('cache() 拒绝空 imageUrls：不产出空归档、不登记条目', () async {
    // 走真实 provider 容器：裸实例的 state 未初始化，测不到登记那一步。
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(comicCacheProvider.notifier);
    await container.read(comicCacheProvider.future);

    const detail = ComicDetail(
      id: 'empty',
      title: '空图漫画',
      coverUrl: '',
      pageCount: 0,
      tags: [],
      imageUrls: [],
    );
    // 空图必须报错而不是假成功：22 字节的空 zip 曾通过「length > 0」检查。
    await expectLater(
      controller.cache(detail),
      throwsA(isA<StateError>()),
    );
    expect(File('${temp.path}/Comic/empty.zip').existsSync(), isFalse);
    expect(container.read(comicCacheProvider).valueOrNull, isEmpty);
  });

  testWidgets('comic_cache.json 里有效的归档条目要出现在「已缓存」', (tester) async {
    // widget 测试的假异步区不跑真实磁盘 IO：建目录/写文件/预加载都放 runAsync，
    // 加载完 _loaded=true，pump 期间 provider 的 load() 直接返回，不再碰平台通道。
    late String zipPath;
    await tester.runAsync(() async {
      final comicDir = Directory('${temp.path}/Comic');
      await comicDir.create(recursive: true);
      final zip = File('${comicDir.path}/book1.zip');
      await zip.writeAsBytes(List.filled(256, 0));
      zipPath = zip.path;
      await File('${temp.path}/comic_cache.json').writeAsString(jsonEncode({
        'items': [
          {
            'id': 'book1',
            'title': '归档漫画',
            'coverUrl': '',
            'archivePath': zipPath,
            'pageCount': 3,
            'category': '默认',
          }
        ],
      }));
      await ComicDownloadStore.instance.load();
    });

    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    await tester.tap(find.text('阅读'));
    await tester.pumpAndSettle();

    expect(find.text('归档漫画'), findsOneWidget);
    expect(find.textContaining('1 章'), findsOneWidget);
  });

  // 本地 HTTP 服务喂真实字节：下载管线走真的 HttpClient，不 mock 网络层。
  Future<HttpServer> servePages(List<List<int>> pages) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final index = int.tryParse(request.uri.path.replaceAll('/', '')) ?? 0;
      if (index >= pages.length) {
        request.response.statusCode = HttpStatus.notFound;
      } else {
        request.response.add(pages[index]);
      }
      await request.response.close();
    });
    return server;
  }

  test('全链路：章节下载 → 记录 → 分组 → 占用 → 阅读器本地图', () async {
    // TestWidgetsFlutterBinding 会把所有 HttpClient 请求 mock 成 400：
    // 这条测试要喂真字节，临时摘掉它的 HttpOverrides。
    // 此 SDK 的 global 只有 setter（读用 current），直接置空即可。
    HttpOverrides.global = null;
    final jpg = img.encodeJpg(img.Image(width: 4, height: 4));
    final server = await servePages([jpg, jpg]);
    addTearDown(() => server.close(force: true));
    final base = 'http://127.0.0.1:${server.port}';
    final comic = ComicDetail(
      id: 'c1',
      title: '链路漫画',
      coverUrl: '',
      pageCount: 2,
      tags: const [],
      imageUrls: ['$base/0', '$base/1'],
      currentChapterId: 'ch1',
      chapters: const [
        ComicChapter(id: 'ch1', number: '1', title: '第 1 章', language: '', pages: 2),
      ],
    );

    final store = ComicDownloadStore.instance;
    final recordId = await store.start(comic);
    final result = await ComicDownloadService.instance.downloadChapter(
      comic,
      onProgress: (done, total) => store.progress(recordId, done, total),
    );
    expect(result.ok, isTrue, reason: result.error);
    await store.complete(recordId, result.savedCount, result.directory ?? '');

    // 列表：按漫画聚成一组，章节已完成。
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final groups = container.read(comicChapterGroupsProvider);
    expect(groups, hasLength(1));
    expect(groups.single.chapters, hasLength(1));
    expect(groups.single.chapters.single.status, DownloadStatus.completed);

    // 占用：jpg 实测体积进「章节图片」，按漫画累加。
    final usage = await computeComicStorage(store.records);
    expect(usage.imageBytes, greaterThan(0));
    expect(usage.comicBytes['c1'], usage.imageBytes);

    // 阅读器：localImages 是 _restore 的本地入口，返回的页必须真实存在。
    final local = await ComicDownloadService.instance.localImages(comic);
    expect(local, hasLength(2));
    for (final path in local) {
      expect(File(path).existsSync(), isTrue);
    }

    // 重启：换干净实例后 load 从记录文件 + 扫盘恢复同一条记录。
    ComicDownloadStore.resetForTesting();
    await ComicDownloadStore.instance.load();
    expect(
      ComicDownloadStore.instance.records.where((r) => r.id == recordId),
      hasLength(1),
    );
  });

  test('启动时恢复有效的原子替换备份目录，并把它扫成已完成章节', () async {
    final comicDir = Directory(
      p.join(temp.path, 'comic_downloads', 'recover-book'),
    );
    final backupDir = Directory(p.join(comicDir.path, '.ch1.bak_crash'));
    await backupDir.create(recursive: true);
    final jpg = img.encodeJpg(img.Image(width: 8, height: 8));
    await File(p.join(backupDir.path, '0000.jpg')).writeAsBytes(jpg, flush: true);
    await File(p.join(backupDir.path, '0001.jpg')).writeAsBytes(jpg, flush: true);
    await File(p.join(backupDir.path, 'meta.json')).writeAsString(
      jsonEncode({
        'comicId': 'recover-book',
        'title': '恢复测试',
        'chapterId': 'ch1',
        'pageCount': 2,
        'savedCount': 2,
        'savedAt': DateTime.utc(2026, 12, 27).toIso8601String(),
      }),
      flush: true,
    );

    await ComicDownloadStore.instance.load();

    final formalDir = Directory(p.join(comicDir.path, 'ch1'));
    expect(await formalDir.exists(), isTrue);
    expect(await backupDir.exists(), isFalse);
    final record = ComicDownloadStore.instance.records
        .where((item) => item.id == 'recover-book|ch1')
        .firstOrNull;
    expect(record, isNotNull);
    expect(record!.status, DownloadStatus.completed);
    expect(record.localDir, formalDir.path);
    expect(record.savedCount, 2);
  });

  test('正式章节目录存在时不被备份覆盖，并清理旧备份', () async {
    final comicDir = Directory(
      p.join(temp.path, 'comic_downloads', 'keep-book'),
    );
    final formalDir = Directory(p.join(comicDir.path, 'ch1'));
    final backupDir = Directory(p.join(comicDir.path, '.ch1.bak_crash'));
    await formalDir.create(recursive: true);
    await backupDir.create(recursive: true);
    final jpg = img.encodeJpg(img.Image(width: 8, height: 8));
    await File(p.join(formalDir.path, '0000.jpg')).writeAsBytes(jpg, flush: true);
    await File(p.join(backupDir.path, '0000.jpg')).writeAsBytes(
      List<int>.filled(jpg.length, 7),
      flush: true,
    );
    final meta = jsonEncode({
      'comicId': 'keep-book',
      'title': '保留正式目录',
      'chapterId': 'ch1',
      'pageCount': 1,
      'savedCount': 1,
    });
    await File(p.join(formalDir.path, 'meta.json')).writeAsString(meta, flush: true);
    await File(p.join(backupDir.path, 'meta.json')).writeAsString(meta, flush: true);

    await ComicDownloadStore.instance.load();

    expect(await formalDir.exists(), isTrue);
    expect(await backupDir.exists(), isFalse);
    expect(await File(p.join(formalDir.path, '0000.jpg')).readAsBytes(), jpg);
  });

  test('同章节存在多份备份与孤儿暂存目录时，启动优先恢复最新备份并清理其余残留', () async {
    final comicDir = Directory(
      p.join(temp.path, 'comic_downloads', 'multi-bak-book'),
    );
    final olderBak = Directory(p.join(comicDir.path, '.ch1.bak_1000_1'));
    final newerBak = Directory(p.join(comicDir.path, '.ch1.bak_2000_2'));
    final orphanTmp = Directory(p.join(comicDir.path, '.ch1.tmp_2000_2'));
    await olderBak.create(recursive: true);
    await newerBak.create(recursive: true);
    await orphanTmp.create(recursive: true);

    final oldJpg = img.encodeJpg(
      img.fill(img.Image(width: 8, height: 8), color: img.ColorRgb8(200, 0, 0)),
    );
    final newJpg = img.encodeJpg(
      img.fill(img.Image(width: 8, height: 8), color: img.ColorRgb8(0, 200, 0)),
    );
    final meta = jsonEncode({
      'comicId': 'multi-bak-book',
      'title': '多备份排序恢复',
      'chapterId': 'ch1',
      'pageCount': 1,
      'savedCount': 1,
    });
    await File(p.join(olderBak.path, '0000.jpg')).writeAsBytes(oldJpg, flush: true);
    await File(p.join(olderBak.path, 'meta.json')).writeAsString(meta, flush: true);
    await File(p.join(newerBak.path, '0000.jpg')).writeAsBytes(newJpg, flush: true);
    await File(p.join(newerBak.path, 'meta.json')).writeAsString(meta, flush: true);
    await File(p.join(orphanTmp.path, '0000.jpg')).writeAsBytes(newJpg, flush: true);

    await ComicDownloadStore.instance.load();

    final formalDir = Directory(p.join(comicDir.path, 'ch1'));
    expect(await formalDir.exists(), isTrue);
    expect(await olderBak.exists(), isFalse);
    expect(await newerBak.exists(), isFalse);
    expect(await orphanTmp.exists(), isFalse);
    expect(
      await File(p.join(formalDir.path, '0000.jpg')).readAsBytes(),
      newJpg,
      reason: '必须恢复较新的备份而不是旧备份',
    );
  });

  test('活跃替换中的备份与暂存目录在 rescan 时不会被误恢复或误删', () async {
    final comicDir = Directory(
      p.join(temp.path, 'comic_downloads', 'active-work-book'),
    );
    final activeBak = Directory(p.join(comicDir.path, '.ch1.bak_9999_1'));
    final activeTmp = Directory(p.join(comicDir.path, '.ch1.tmp_9999_1'));
    await activeBak.create(recursive: true);
    await activeTmp.create(recursive: true);
    final jpg = img.encodeJpg(img.Image(width: 8, height: 8));
    await File(p.join(activeBak.path, '0000.jpg')).writeAsBytes(jpg, flush: true);
    await File(p.join(activeBak.path, 'meta.json')).writeAsString(
      jsonEncode({
        'comicId': 'active-work-book',
        'title': '活跃工作目录保护',
        'chapterId': 'ch1',
        'pageCount': 1,
        'savedCount': 1,
      }),
      flush: true,
    );

    ComicDownloadService.instance.debugSetActiveWorkDir(
      activeBak.path,
      active: true,
    );
    ComicDownloadService.instance.debugSetActiveWorkDir(
      activeTmp.path,
      active: true,
    );
    addTearDown(() {
      ComicDownloadService.instance.debugSetActiveWorkDir(
        activeBak.path,
        active: false,
      );
      ComicDownloadService.instance.debugSetActiveWorkDir(
        activeTmp.path,
        active: false,
      );
    });

    await ComicDownloadStore.instance.rescan();

    expect(await activeBak.exists(), isTrue, reason: '活跃备份不得被 rescan 抢走或删除');
    expect(await activeTmp.exists(), isTrue, reason: '活跃暂存目录不得被 rescan 误删');
    expect(await Directory(p.join(comicDir.path, 'ch1')).exists(), isFalse);
  });

  test('全链路：归档缓存 → 桥接记录 → 占用 → 解压 → 删除级联', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // 此 SDK 的 global 只有 setter（读用 current），直接置空即可。
    HttpOverrides.global = null;
    // extractEntry 走 getTemporaryDirectory：纯 dart 测试里 mock 掉平台通道。
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => '${temp.path}/tmp',
    );
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'), null));

    final server = await servePages([utf8.encode('page-a'), utf8.encode('page-b')]);
    addTearDown(() => server.close(force: true));
    final base = 'http://127.0.0.1:${server.port}';

    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(comicCacheProvider.notifier);
    await container.read(comicCacheProvider.future);
    final detail = ComicDetail(
      id: 'b1',
      title: '归档漫画',
      coverUrl: '',
      pageCount: 2,
      tags: const [],
      imageUrls: ['$base/0', '$base/1'],
    );
    await controller.cache(detail);

    // 桥接记录随即出现，「已缓存」的数据源就是它。
    final record = ComicDownloadStore.instance.records
        .where((r) => r.comicId == 'b1')
        .firstOrNull;
    expect(record, isNotNull);
    expect(record!.archivePath, isNotNull);
    expect(record.status, DownloadStatus.completed);

    // 占用按 zip 实测体积计。
    final usage =
        await computeComicStorage(ComicDownloadStore.instance.records);
    expect(usage.comicBytes['b1'], greaterThan(22));

    // 打开入口（下载页卡片与阅读器 _restore 共用）：解压页真实存在。
    final entry = await ComicCacheController.entryFor('b1');
    expect(entry, isNotNull);
    final pages = await ComicCacheController.extractEntry(entry!);
    expect(pages, hasLength(2));
    for (final path in pages) {
      expect(File(path).existsSync(), isTrue);
    }

    // 删除级联：zip、桥接记录、归档清单一起清。
    await controller.delete(entry);
    expect(File(entry.archivePath).existsSync(), isFalse);
    expect(
      ComicDownloadStore.instance.records.where((r) => r.comicId == 'b1'),
      isEmpty,
    );
    expect(container.read(comicCacheProvider).valueOrNull, isEmpty);
  });

  test('对账：zip 失效后桥接记录随之移除', () async {
    final zip = File('${temp.path}/Comic/gone.zip');
    await zip.create(recursive: true);
    await zip.writeAsBytes(List.filled(64, 0));
    await File('${temp.path}/comic_cache.json').writeAsString(jsonEncode({
      'items': [
        {'id': 'g1', 'title': '失效归档', 'coverUrl': '', 'archivePath': zip.path, 'pageCount': 1, 'category': '默认'}
      ],
    }));
    await ComicDownloadStore.instance.load();
    expect(
      ComicDownloadStore.instance.records.where((r) => r.comicId == 'g1'),
      hasLength(1),
    );
    await zip.delete();
    await ComicDownloadStore.instance.rescan();
    expect(
      ComicDownloadStore.instance.records.where((r) => r.comicId == 'g1'),
      isEmpty,
    );
  });
}
