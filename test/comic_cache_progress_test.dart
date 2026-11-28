// 回归：详情页「缓存」触发的归档任务，对下载管理器必须全程可见。
//
// 实测过的故障形态：ComicCacheController.cache 从不向 ComicDownloadStore 登记，
// 「下载中」页签在任务进行时是空态；下载失败只靠一闪而过的 SnackBar，
// 下载页里连失败记录都没有 —— 用户触发后去看，就是「没反应」。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/platform_paths.dart';
import 'package:han1me_win_plus/src/data/local/comic_download_repository.dart';
import 'package:han1me_win_plus/src/data/local/comic_store.dart';
import 'package:han1me_win_plus/src/data/local/download_repository.dart';
import 'package:han1me_win_plus/src/domain/models/comic.dart';
import 'package:han1me_win_plus/src/domain/models/download.dart';
import 'package:han1me_win_plus/src/features/cache/cache_page.dart';

const _channel = MethodChannel('plugins.flutter.io/path_provider');

/// 第二页挂住不放：任务停在进行中，正好观察下载页看到的进度。
Future<(HttpServer, Completer<void>)> _gatedServer() async {
  final gate = Completer<void>();
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final index = int.tryParse(request.uri.path.replaceAll('/', '')) ?? 0;
    if (index == 1) await gate.future;
    request.response.add(utf8.encode('page-$index'));
    await request.response.close();
  });
  return (server, gate);
}

Future<HttpServer> _failingServer() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    request.response.statusCode = HttpStatus.internalServerError;
    await request.response.close();
  });
  return server;
}

ComicDetail _detail(String id, String base, int pages) => ComicDetail(
      id: id,
      title: '归档漫画',
      coverUrl: '',
      pageCount: pages,
      tags: const [],
      imageUrls: [for (var i = 0; i < pages; i++) '$base/$i'],
    );

/// 轮询等条件成立（最多 5 秒），代替拍脑袋的固定延时。
Future<bool> _until(bool Function() test) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (DateTime.now().isBefore(deadline)) {
    if (test()) return true;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  return test();
}

ComicDownloadRecord? _archiveRecord(String comicId) =>
    ComicDownloadStore.instance.records
        .where((record) => record.comicId == comicId)
        .firstOrNull;

class _FakeDownloads extends DownloadController {
  @override
  Future<DownloadState> build() async => DownloadState(
        groups: [DownloadGroup(id: 'default', name: 'Cached', createdAt: 0)],
        tasks: const [],
      );
}

Widget _app() => ProviderScope(
      overrides: [downloadProvider.overrideWith(() => _FakeDownloads())],
      child: MaterialApp(
        theme: appTheme(null, const Color(0xffb3265a),
            brightness: Brightness.dark),
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const CachePage(),
      ),
    );

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('comic_progress_');
    debugAppStorageRoot = temp.path;
    ComicDownloadStore.resetForTesting();
    // TestWidgetsFlutterBinding 把所有 HttpClient 请求 mock 成 400，这里要真字节。
    HttpOverrides.global = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async => temp.path);
  });

  tearDown(() async {
    debugAppStorageRoot = null;
    ComicDownloadStore.resetForTesting();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('cache() 进行中就登记为下载中，进度随页推进，完成后转为已缓存', () async {
    final (server, gate) = await _gatedServer();
    addTearDown(() => server.close(force: true));
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(comicCacheProvider.notifier);
    await container.read(comicCacheProvider.future);
    final detail = _detail('p1', 'http://127.0.0.1:${server.port}', 3);

    final pending = controller.cache(detail);
    // 第 1 页下完、第 2 页被门拴住：此时下载页应当已经能看到任务与进度。
    expect(await _until(() => (_archiveRecord('p1')?.savedCount ?? 0) >= 1),
        isTrue);
    final record = _archiveRecord('p1')!;
    expect(record.status, DownloadStatus.downloading);
    expect(record.pageCount, 3);
    expect(record.savedCount, 1);
    expect(record.progress, closeTo(1 / 3, 0.01));

    gate.complete();
    await pending;
    final done = _archiveRecord('p1')!;
    expect(done.status, DownloadStatus.completed);
    expect(done.savedCount, 3);
    expect(done.archivePath, isNotNull);
  });

  test('cache() 失败时留下失败记录与原因，不产出归档', () async {
    final server = await _failingServer();
    addTearDown(() => server.close(force: true));
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(comicCacheProvider.notifier);
    await container.read(comicCacheProvider.future);
    final detail = _detail('p2', 'http://127.0.0.1:${server.port}', 2);

    await expectLater(controller.cache(detail), throwsA(anything));

    final record = _archiveRecord('p2')!;
    expect(record.status, DownloadStatus.failed);
    expect(record.error, isNotEmpty);
    expect(record.imageUrls, hasLength(2), reason: '重试要靠记录里的原图地址');
    expect(File('${temp.path}/Comic/p2.zip').existsSync(), isFalse);
    expect(container.read(comicCacheProvider).valueOrNull, isEmpty);
  });

  test('同一本漫画缓存进行中再次触发会被拒绝', () async {
    final (server, gate) = await _gatedServer();
    addTearDown(() => server.close(force: true));
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(comicCacheProvider.notifier);
    await container.read(comicCacheProvider.future);
    final detail = _detail('p3', 'http://127.0.0.1:${server.port}', 3);

    final first = controller.cache(detail);
    await _until(() => _archiveRecord('p3') != null);
    await expectLater(controller.cache(detail), throwsA(isA<StateError>()));
    gate.complete();
    await first;
    expect(_archiveRecord('p3')!.status, DownloadStatus.completed);
  });

  test('失败的归档记录可从记录重试：走归档管线并成功', () async {
    final (server, gate) = await _gatedServer();
    gate.complete();
    addTearDown(() => server.close(force: true));
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(comicCacheProvider.notifier);
    await container.read(comicCacheProvider.future);
    await ComicDownloadStore.instance.startArchive(
        _detail('p4', 'http://127.0.0.1:${server.port}', 2));
    await ComicDownloadStore.instance.fail(
        'p4|archive', 'Unable to download comic image');

    await controller.retryArchive(_archiveRecord('p4')!);

    final record = _archiveRecord('p4')!;
    expect(record.status, DownloadStatus.completed);
    expect(record.error, isNull);
  });

  test('重启后没跑完的任务不再永远「下载中」，如实标成失败', () async {
    await File('${temp.path}/comic_download_records.json').writeAsString(
        '[{"id":"z1|archive","comicId":"z1","title":"僵尸任务","chapterTitle":"整本缓存",'
        '"coverUrl":"","imageUrls":[],"status":"downloading","progress":0.4,'
        '"savedCount":2,"pageCount":5,"createdAt":1,"updatedAt":1}]');
    await ComicDownloadStore.instance.load();
    final record = _archiveRecord('z1')!;
    expect(record.status, DownloadStatus.failed);
    expect(record.error, isNotEmpty);
    expect(record.savedCount, 2, reason: '已下页数保留，重试与展示都用得上');
  });

  testWidgets('「下载中」页签显示刚触发的归档任务与进度条', (tester) async {
    ComicDownloadStore.instance.debugSetRecords(const [
      ComicDownloadRecord(
        id: 'w1|archive',
        comicId: 'w1',
        title: '正在缓存的本子',
        chapterTitle: '整本缓存',
        coverUrl: '',
        imageUrls: [],
        status: DownloadStatus.downloading,
        progress: 0.5,
        savedCount: 3,
        pageCount: 6,
        createdAt: 0,
        updatedAt: 0,
      ),
    ]);
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    await tester.tap(find.text('阅读'));
    await tester.pumpAndSettle();
    // 有进行中任务时页签带数量，这是下载页在第一时间给出的「有任务在跑」信号。
    await tester.tap(find.text('下载中 1'));
    await tester.pumpAndSettle();

    expect(find.text('正在缓存的本子'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('当前没有正在缓存的章节'), findsNothing);
    expect(find.text('1 个章节'), findsOneWidget);
  });
}