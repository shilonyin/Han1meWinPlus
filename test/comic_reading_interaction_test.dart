// 回归：阅读侧缓存的卡片是竖版漫画封面，点击行为按章节数分流。
//
// 曾经的问题：阅读侧直接复用剧集的横版 16:9 卡与「N 个内容」信息条，
// 点一下就弹章节列表，单章的书也要多点一次才能读。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/data/local/comic_download_repository.dart';
import 'package:han1me_win_plus/src/data/local/download_repository.dart';
import 'package:han1me_win_plus/src/domain/models/download.dart';
import 'package:han1me_win_plus/src/features/cache/cache_cards.dart';
import 'package:han1me_win_plus/src/features/cache/cache_page.dart';
import 'package:han1me_win_plus/src/features/cache/comic_downloads_view.dart';
import 'package:han1me_win_plus/src/features/comics/comic_pages.dart'
    show ComicReaderPage;

class _Fake extends DownloadController {
  @override
  Future<DownloadState> build() async => DownloadState(
        groups: [DownloadGroup(id: 'default', name: 'Cached', createdAt: 0)],
        tasks: const [],
      );
}

Widget _app() => ProviderScope(
      overrides: [downloadProvider.overrideWith(() => _Fake())],
      child: MaterialApp(
        theme: appTheme(null, const Color(0xffb3265a),
            brightness: Brightness.dark),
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

/// 点击走注入的解析器：widget 测试的假异步区不跑真实磁盘 IO，
/// 真实实现里的 `dir.exists()` 会一直挂着，看不到「有没有进阅读器」。
Future<List<String>> _fakeFiles(ComicDownloadRecord record) async =>
    ['/fake/${record.id}/0001.jpg'];

ComicDownloadRecord _chapter(String comicId, String chapter, String title) =>
    ComicDownloadRecord(
      id: '$comicId|$chapter',
      comicId: comicId,
      chapterId: chapter,
      title: title,
      chapterTitle: chapter == 'ch1' ? '第1話' : '第2話',
      status: DownloadStatus.completed,
      progress: 1,
      savedCount: 5,
      pageCount: 5,
      // 本地目录指向一个不存在的路径：点击时必须命中「本地文件已不存在」
      // 而不是静默打开空白阅读器。这里只用来区分「有没有进阅读器」。
      localDir: '${Directory.systemTemp.path}/nope_$comicId',
      createdAt: 1,
      updatedAt: 1,
    );

void main() {
  setUp(() {
    ComicDownloadStore.resetForTesting();
    debugChapterFilesResolver = _fakeFiles;
  });

  tearDown(() => debugChapterFilesResolver = null);

  testWidgets('阅读侧卡片用竖版封面比例，信息条报章节数而不是「N 个内容」', (tester) async {
    ComicDownloadStore.instance.debugSetRecords([
      _chapter('c1', 'ch1', '单章漫画'),
      _chapter('c2', 'ch1', '两章漫画'),
      _chapter('c2', 'ch2', '两章漫画'),
    ]);
    await _pumpReading(tester);

    // 卡片自己的封面比例就是漫画竖版，不是剧集的 16:9。
    final ratios = tester
        .widgetList<AspectRatio>(find.descendant(
          of: find.byType(CacheGridCard),
          matching: find.byType(AspectRatio),
        ))
        .map((widget) => widget.aspectRatio)
        .toSet();
    expect(ratios, contains(closeTo(comicCoverAspectRatio, 1e-9)));
    expect(ratios, isNot(contains(closeTo(16 / 9, 1e-9))));
    // 一本书聚一张卡，信息条写「N 章」。
    expect(find.textContaining('1 章'), findsOneWidget);
    expect(find.textContaining('2 章'), findsOneWidget);
    expect(find.textContaining('个内容'), findsNothing);
  });

  testWidgets('只有一章：点封面直接进阅读器，不弹章节列表', (tester) async {
    ComicDownloadStore.instance.debugSetRecords([
      _chapter('solo', 'ch1', '单章漫画'),
    ]);
    await _pumpReading(tester);
    await tester.tap(find.text('单章漫画'));
    await tester.pumpAndSettle();

    // 直接进阅读器：没有章节选择弹窗，阅读器页面已经在树上。
    expect(find.text('第1話'), findsNothing);
    expect(find.byType(ComicReaderPage), findsOneWidget);
  });

  testWidgets('含多章：点封面先弹章节列表，选一章才进阅读', (tester) async {
    ComicDownloadStore.instance.debugSetRecords([
      _chapter('multi', 'ch1', '两章漫画'),
      _chapter('multi', 'ch2', '两章漫画'),
    ]);
    await _pumpReading(tester);
    await tester.tap(find.text('两章漫画'));
    await tester.pumpAndSettle();

    // 弹层列出两章，此时还没有打开任何阅读器。
    expect(find.text('第1話'), findsOneWidget);
    expect(find.text('第2話'), findsOneWidget);
    expect(find.byType(ComicReaderPage), findsNothing);

    await tester.tap(find.text('第2話'));
    await tester.pumpAndSettle();
    expect(find.byType(ComicReaderPage), findsOneWidget);
  });

  testWidgets('下载中：点卡片进详情弹窗，含整本缓存、页数与删除/关闭', (tester) async {
    ComicDownloadStore.instance.debugSetRecords([
      const ComicDownloadRecord(
        id: 'live|archive',
        comicId: 'live',
        title: '正在缓存的本子',
        chapterTitle: '整本缓存',
        status: DownloadStatus.downloading,
        progress: 0.5,
        savedCount: 3,
        pageCount: 6,
        createdAt: 1,
        updatedAt: 1,
      ),
    ]);
    await _pumpReading(tester);
    await tester.tap(find.text('下载中 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('正在缓存的本子'));
    await tester.pumpAndSettle();

    expect(find.text('整本缓存'), findsOneWidget);
    expect(find.textContaining('3 / 6 页'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);
    expect(find.text('关闭'), findsOneWidget);
  });
}