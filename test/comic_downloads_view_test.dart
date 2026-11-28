// 回归：「下载」页的「阅读」分区必须与「剧集」同一套版式 ——
// 三状态页签 + 下载文件夹卡 + 存储占用卡 + 汇总行 + 行卡网格。
// 之前阅读侧是「下载中 / 已下载」两块纵向大卡片，切分段时整页结构跳变。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/data/local/comic_download_repository.dart';
import 'package:han1me_win_plus/src/data/local/download_repository.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/domain/models/download.dart';
import 'package:han1me_win_plus/src/features/cache/cache_format.dart';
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

Future<void> _pumpReading(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_app());
  await tester.pumpAndSettle();
  await tester.tap(find.text('阅读'));
  await tester.pumpAndSettle();
}

void main() {
  // ComicDownloadStore 是单例：每个测试容器 dispose 掉的是同一个共享实例，
  // 下一例开始前必须换成干净实例，否则会报「used after being disposed」。
  setUp(ComicDownloadStore.resetForTesting);

  testWidgets('阅读侧有与剧集一致的三个页签', (tester) async {
    await _pumpReading(tester);
    expect(find.text('已缓存'), findsOneWidget);
    expect(find.text('下载中'), findsOneWidget);
    expect(find.text('本地媒体'), findsOneWidget);
  });

  testWidgets('阅读侧保留下载文件夹卡与存储占用卡（章节图片 / 封面 / 其他）', (tester) async {
    await _pumpReading(tester);
    expect(find.text('下载文件夹'), findsOneWidget);
    expect(find.text('更改文件夹'), findsOneWidget);
    expect(find.textContaining('已用'), findsOneWidget);
    expect(find.textContaining('可用'), findsOneWidget);
    expect(find.textContaining('章节图片'), findsOneWidget);
    expect(find.textContaining('封面'), findsOneWidget);
    expect(find.textContaining('其他'), findsOneWidget);
  });

  testWidgets('空态：汇总行仍在，列表区给空状态提示；切页签顶部信息区不消失', (tester) async {
    await _pumpReading(tester);
    expect(find.textContaining('0 个章节'), findsOneWidget);
    expect(find.text('还没有已缓存的章节'), findsOneWidget);
    await tester.tap(find.text('下载中'));
    await tester.pumpAndSettle();
    expect(find.text('当前没有正在缓存的章节'), findsOneWidget);
    expect(find.text('下载文件夹'), findsOneWidget, reason: '顶部信息区不能跟着页签消失');
    expect(find.textContaining('已用'), findsOneWidget);
    await tester.tap(find.text('本地媒体'));
    await tester.pumpAndSettle();
    expect(find.text('暂无本地漫画'), findsOneWidget);
  });

  testWidgets('已下载章节按漫画聚成行卡：标题 + N 个内容 + 已完成胶囊', (tester) async {
    // 直接注入记录：真实 start/complete 要走平台目录，测试环境里挂起。
    ComicDownloadStore.instance.debugSetRecords([
      const ComicDownloadRecord(
        id: 'c1|ch1',
        comicId: 'c1',
        chapterId: 'ch1',
        title: '测试漫画',
        chapterTitle: '第 1 章',
        status: DownloadStatus.completed,
        progress: 1,
        savedCount: 3,
        createdAt: 1,
        updatedAt: 1,
      ),
    ]);
    await _pumpReading(tester);
    expect(find.text('测试漫画'), findsOneWidget);
    expect(find.textContaining('1 个内容'), findsOneWidget);
    expect(find.text('已完成'), findsOneWidget);
    expect(find.textContaining('1 个章节'), findsOneWidget);
  });

  testWidgets('汇总数章节不数漫画：同一本两章聚一张卡，汇总报 2 个章节', (tester) async {
    // 回归：汇总行曾拿分组数当章节数，一本漫画下再多章也只报「1 个章节」。
    ComicDownloadStore.instance.debugSetRecords([
      const ComicDownloadRecord(
        id: 'c1|ch1',
        comicId: 'c1',
        chapterId: 'ch1',
        title: '测试漫画',
        chapterTitle: '第 1 章',
        status: DownloadStatus.completed,
        progress: 1,
        savedCount: 3,
        createdAt: 1,
        updatedAt: 2,
      ),
      const ComicDownloadRecord(
        id: 'c1|ch2',
        comicId: 'c1',
        chapterId: 'ch2',
        title: '测试漫画',
        chapterTitle: '第 2 章',
        status: DownloadStatus.completed,
        progress: 1,
        savedCount: 3,
        createdAt: 1,
        updatedAt: 1,
      ),
    ]);
    await _pumpReading(tester);
    expect(find.text('测试漫画'), findsOneWidget);
    expect(find.textContaining('2 个内容'), findsOneWidget);
    expect(find.textContaining('2 个章节'), findsOneWidget);
  });

  test('占用扫盘按漫画累加 jpg 实测体积，meta.json 归入其他', () async {
    final dir = await Directory.systemTemp.createTemp('comic_bytes_');
    addTearDown(() => dir.delete(recursive: true));
    await File('${dir.path}/0000.jpg')
        .writeAsBytes(List.filled(2 * 1024 * 1024, 0));
    await File('${dir.path}/meta.json').writeAsString('{"comicId":"c1"}');
    final usage = await computeComicStorage([
      ComicDownloadRecord(
        id: 'c1|ch1',
        comicId: 'c1',
        chapterId: 'ch1',
        title: '测试漫画',
        chapterTitle: '第 1 章',
        status: DownloadStatus.completed,
        progress: 1,
        savedCount: 3,
        localDir: dir.path,
        createdAt: 1,
        updatedAt: 1,
      ),
    ]);
    expect(usage.imageBytes, 2 * 1024 * 1024);
    expect(usage.comicBytes['c1'], 2 * 1024 * 1024);
    expect(usage.otherBytes, greaterThan(0));
    // 行卡副行用 formatBytes 渲染这个值：2 MB → 「2.0 MB」。
    expect(formatBytes(usage.comicBytes['c1']!), '2.0 MB');
  });

  test('comicDownloadPath 序列化往返 + 服务根目录跟随设置', () async {
    const settings = AppSettings(comicDownloadPath: r'D:\Comics');
    final restored = AppSettings.fromJson(settings.toJson());
    expect(restored.comicDownloadPath, r'D:\Comics');
    // 缺省（旧存档没有这个键）回到空串 = 默认落点。
    expect(AppSettings.fromJson({}).comicDownloadPath, '');

    final service = ComicDownloadService.instance;
    service.updateRoot(r'D:\Comics');
    expect((await service.rootDir()).path, r'D:\Comics');
    service.updateRoot('');
    expect(service.rootOverride, isNull);
  });
}