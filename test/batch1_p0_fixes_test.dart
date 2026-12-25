// 回归测试：第 1 批 P0 修复（窗口亮暗计数、切集边界、下载完整性与删除中止）。
import 'dart:async';
import 'dart:io';
import 'dart:typed_data' show Uint8List;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/core/window_chrome.dart';
import 'package:han1me_win_plus/src/data/local/download_repository.dart';
import 'package:han1me_win_plus/src/domain/models/account.dart';
import 'package:han1me_win_plus/src/domain/models/download.dart';
import 'package:han1me_win_plus/src/domain/models/video.dart';
import 'package:han1me_win_plus/src/features/account/account_controller.dart';
import 'package:han1me_win_plus/src/features/navigation/app_shell.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';
import 'package:han1me_win_plus/src/features/video/video_page.dart';
import 'package:path/path.dart' as path;

class _TestSettings extends SettingsController {
  _TestSettings(this._downloadPath);
  final String _downloadPath;

  @override
  Future<AppSettings> build() async =>
      AppSettings(downloadPath: _downloadPath, baseUrl: 'https://hanime1.me');
}

class _NullAccount extends AccountController {
  @override
  Future<Account?> build() async => null;
}

class _EmptyDownloads extends DownloadController {
  @override
  Future<DownloadState> build() async => const DownloadState();
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);

  final Future<ResponseBody> Function(
    RequestOptions options,
    Future<void>? cancelFuture,
  ) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options, cancelFuture);

  @override
  void close({bool force = false}) {}
}

VideoDetail _video(String id, {List<VideoCard> playlist = const []}) =>
    VideoDetail(
      id: id,
      title: '影片 $id',
      coverUrl: '',
      sources: const [],
      tags: const [],
      playlist: playlist,
      related: const [],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('WindowChrome.darkOverlayChrome 引用计数', () {
    test('多层叠放与归还仅在归零时切回 false', () {
      expect(WindowChrome.darkOverlayChrome.value, isFalse);
      WindowChrome.enterDarkOverlayChrome();
      expect(WindowChrome.darkOverlayChrome.value, isTrue);
      WindowChrome.enterDarkOverlayChrome();
      WindowChrome.leaveDarkOverlayChrome();
      expect(WindowChrome.darkOverlayChrome.value, isTrue);
      WindowChrome.leaveDarkOverlayChrome();
      expect(WindowChrome.darkOverlayChrome.value, isFalse);
    });

    testWidgets('上层 push 浅色路由时底层 overlay 顶栏自动释放 darkOverlayChrome，pop 后恢复', (
      tester,
    ) async {
      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsProvider.overrideWith(() => _TestSettings('')),
            accountProvider.overrideWith(_NullAccount.new),
            downloadProvider.overrideWith(_EmptyDownloads.new),
          ],
          child: MaterialApp(
            navigatorKey: navKey,
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(body: AppTopNavBar(overlay: true)),
          ),
        ),
      );
      await tester.pump();
      expect(WindowChrome.darkOverlayChrome.value, isTrue);

      navKey.currentState!.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: AppTopNavBar(overlay: false)),
        ),
      );
      await tester.pumpAndSettle();
      expect(WindowChrome.darkOverlayChrome.value, isFalse);

      navKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(WindowChrome.darkOverlayChrome.value, isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(WindowChrome.darkOverlayChrome.value, isFalse);
    });
  });

  group('nextEpisode / previousEpisode 首尾边界', () {
    const playlist = [
      VideoCard(id: 'ep1', title: '第 1 集', coverUrl: ''),
      VideoCard(id: 'ep2', title: '第 2 集', coverUrl: ''),
      VideoCard(id: 'ep3', title: '第 3 集', coverUrl: ''),
    ];

    test('第一集没有上一集，最后一集没有下一集，不再首尾回绕', () {
      expect(previousEpisode(_video('ep1', playlist: playlist)), isNull);
      expect(nextEpisode(_video('ep1', playlist: playlist))?.id, 'ep2');
      expect(previousEpisode(_video('ep2', playlist: playlist))?.id, 'ep1');
      expect(nextEpisode(_video('ep2', playlist: playlist))?.id, 'ep3');
      expect(previousEpisode(_video('ep3', playlist: playlist))?.id, 'ep2');
      expect(nextEpisode(_video('ep3', playlist: playlist)), isNull);
    });
  });

  group('DownloadController 完整性、416 恢复与删除中止', () {
    Future<(Directory, ProviderContainer)> setup(_Adapter adapter) async {
      final root = await Directory.systemTemp.createTemp('han1me_dl_p0_test_');
      await File(path.join(root.path, 'download_store.json'))
          .writeAsString('{"groups":[],"tasks":[]}');
      final dio = Dio()..httpClientAdapter = adapter;
      final container = ProviderContainer(
        overrides: [
          settingsProvider.overrideWith(() => _TestSettings(root.path)),
          downloadDioProvider.overrideWithValue(dio),
        ],
      );
      addTearDown(() async {
        final ctrl = container.read(downloadProvider.notifier);
        await ctrl.flushForTest();
        container.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        if (await root.exists()) await root.delete(recursive: true);
      });
      await container.read(downloadProvider.future);
      return (root, container);
    }

    test('响应流提前中断时绝不标记为完成，且保留 .part 分片', () async {
      final (root, container) = await setup(
        _Adapter((options, _) async {
          // 声称 100 字节，但实际只吐出 20 字节即结束流。
          return ResponseBody(
            Stream.fromIterable([Uint8List.fromList(List.filled(20, 7))]),
            200,
            headers: {
              Headers.contentLengthHeader: ['100'],
            },
          );
        }),
      );
      final ctrl = container.read(downloadProvider.notifier);
      await ctrl.create(
        _video('trunc'),
        const VideoSource(quality: '720p', url: 'https://cdn.invalid/t.mp4'),
        'default',
      );
      await Future<void>.delayed(const Duration(milliseconds: 120));
      final task = container
          .read(downloadProvider)
          .requireValue
          .tasks
          .firstWhere((item) => item.id == 'trunc');
      expect(task.status, DownloadStatus.failed);
      expect(
        File(path.join(root.path, 'trunc', 'video_720p.mp4')).existsSync(),
        isFalse,
      );
      expect(
        File(path.join(root.path, 'trunc', 'video_720p.mp4.part')).existsSync(),
        isTrue,
      );
    });

    test('断点续传遇到 HTTP 416 时清除旧分片并重下成功，且携带来源头/Referer', () async {
      var attempts = 0;
      String? capturedReferer;
      final (root, container) = await setup(
        _Adapter((options, _) async {
          attempts++;
          capturedReferer = options.headers['Referer']?.toString();
          if (attempts == 1) {
            expect(options.headers['Range'], 'bytes=64-');
            throw DioException.badResponse(
              statusCode: 416,
              requestOptions: options,
              response: Response<void>(
                requestOptions: options,
                statusCode: 416,
              ),
            );
          }
          final payload = Uint8List.fromList(List.filled(32, 9));
          return ResponseBody(
            Stream.fromIterable([payload]),
            200,
            headers: {
              Headers.contentLengthHeader: ['32'],
            },
          );
        }),
      );
      // 预置一个过大的陈旧 .part 文件触发 Range 416。
      final dir = Directory(path.join(root.path, 'r416'))
        ..createSync(recursive: true);
      File(path.join(dir.path, 'video_720p.mp4.part'))
          .writeAsBytesSync(List.filled(64, 1));

      final ctrl = container.read(downloadProvider.notifier);
      await ctrl.create(
        _video('r416'),
        const VideoSource(quality: '720p', url: 'https://cdn.invalid/r.mp4'),
        'default',
      );
      await Future<void>.delayed(const Duration(milliseconds: 150));
      final task = container
          .read(downloadProvider)
          .requireValue
          .tasks
          .firstWhere((item) => item.id == 'r416');
      expect(attempts, 2);
      expect(capturedReferer, 'https://hanime1.me/watch?v=r416');
      expect(task.status, DownloadStatus.completed);
      expect(
        File(path.join(dir.path, 'video_720p.mp4')).lengthSync(),
        32,
      );
    });

    test('删除正在下载中的任务会中止写入并干净删除目录', () async {
      final streamCtrl = StreamController<Uint8List>();
      final started = Completer<void>();
      final (root, container) = await setup(
        _Adapter((options, cancelFuture) async {
          if (!started.isCompleted) started.complete();
          unawaited(
            cancelFuture?.then((_) {
              if (!streamCtrl.isClosed) {
                streamCtrl.addError(
                  DioException.requestCancelled(
                    requestOptions: options,
                    reason: 'deleted',
                  ),
                );
                streamCtrl.close();
              }
            }),
          );
          streamCtrl.add(Uint8List.fromList(List.filled(16, 3)));
          return ResponseBody(
            streamCtrl.stream,
            200,
            headers: {
              Headers.contentLengthHeader: ['1024'],
            },
          );
        }),
      );
      final ctrl = container.read(downloadProvider.notifier);
      await ctrl.create(
        _video('live'),
        const VideoSource(quality: '720p', url: 'https://cdn.invalid/l.mp4'),
        'default',
      );
      await started.future;
      await Future<void>.delayed(const Duration(milliseconds: 30));

      await ctrl.deleteTasks({'live'});
      expect(
        container.read(downloadProvider).requireValue.tasks,
        isEmpty,
      );
      expect(Directory(path.join(root.path, 'live')).existsSync(), isFalse);
    });
  });
}
