import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/data/local/comic_download_repository.dart';
import 'package:han1me_win_plus/src/data/local/download_repository.dart';
import 'package:han1me_win_plus/src/domain/models/download.dart';
import 'package:han1me_win_plus/src/features/cache/cache_page.dart';

class _Fake extends DownloadController {
  _Fake(this._state);
  final DownloadState _state;
  @override
  Future<DownloadState> build() async => _state;
}

DownloadTask _task(String id, DownloadStatus status) => DownloadTask(
      id: id,
      videoCode: id,
      title: '第 $id 集',
      groupIds: const {},
      quality: '720',
      status: status,
      progress: status == DownloadStatus.completed ? 1 : .4,
      downloadedBytes: 10 * 1024 * 1024,
      totalBytes: 100 * 1024 * 1024,
      createdAt: 1,
      updatedAt: 1,
    );

final _state = DownloadState(
  groups: const [DownloadGroup(id: 'default', name: 'Cached', createdAt: 0)],
  tasks: [
    _task('done', DownloadStatus.completed),
    _task('running', DownloadStatus.downloading),
  ],
);

Widget _app(DownloadState state) => ProviderScope(
      overrides: [downloadProvider.overrideWith(() => _Fake(state))],
      child: MaterialApp(
        theme: appTheme(null, const Color(0xffb3265a), brightness: Brightness.dark),
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const CachePage(),
      ),
    );

void main() {
  // ComicDownloadStore 是单例：每个测试容器 dispose 掉的是同一个共享实例，
  // 下一例开始前必须换成干净实例，否则会报「used after being disposed」。
  setUp(ComicDownloadStore.resetForTesting);
  // 宽屏（最短边 ≥600）会走常驻侧栏，AppBar 为 null。这三个页签以前挂在
  // AppBar.bottom 上，宽屏下整条消失，用户根本切不到「下载中」。
  testWidgets('宽屏下三个页签都在，能切到「下载中」', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(_state));
    await tester.pumpAndSettle();
    expect(find.textContaining('已缓存'), findsOneWidget, reason: '页签不能被 AppBar 一起藏掉');
    expect(find.textContaining('下载中'), findsWidgets);
    expect(find.textContaining('本地媒体'), findsOneWidget);
  });

  testWidgets('切到「下载中」后顶部信息区仍在（路径 / 容量 / 汇总）', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(_state));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('下载中').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('下载文件夹'), findsOneWidget, reason: '下载路径不该跟着页签消失');
    expect(find.textContaining('已用'), findsOneWidget, reason: '容量条不该跟着页签消失');
    expect(find.textContaining('可用'), findsOneWidget);
  });

  testWidgets('「下载中」为空时，空状态只占列表区，顶部信息区照常显示', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // 只有已完成的任务：切到「下载中」会是空列表。
    final onlyDone = DownloadState(
      groups: _state.groups,
      tasks: [_task('done', DownloadStatus.completed)],
    );
    await tester.pumpWidget(_app(onlyDone));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('下载中').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('当前没有正在缓存的任务'), findsOneWidget, reason: '列表区该有空状态');
    expect(find.textContaining('下载文件夹'), findsOneWidget, reason: '但顶部信息区不能一起消失');
    expect(find.textContaining('已用'), findsOneWidget);
  });

  testWidgets('已缓存为空时，顶部信息区同样保留', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final onlyRunning = DownloadState(
      groups: _state.groups,
      tasks: [_task('running', DownloadStatus.downloading)],
    );
    await tester.pumpWidget(_app(onlyRunning));
    await tester.pumpAndSettle();
    expect(find.textContaining('下载文件夹'), findsOneWidget, reason: '没有已完成任务时也要能看到下载路径');
    expect(find.textContaining('已用'), findsOneWidget);
  });
}
