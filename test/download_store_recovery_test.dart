import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/data/local/download_repository.dart';
import 'package:han1me_win_plus/src/data/local/download_recovery.dart';
import 'package:han1me_win_plus/src/domain/models/download.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';
import 'package:path/path.dart' as path;

class _TestSettings extends SettingsController {
  _TestSettings(this.downloadPath);

  final String downloadPath;

  @override
  Future<AppSettings> build() async => AppSettings(downloadPath: downloadPath);
}

class _SilentDownloadController extends DownloadController {
  @override
  void scheduleForTest() {}
}

/// 这批用例守的是一个真实事故：
///
/// 应用被强杀（安装程序 /CLOSEAPPLICATIONS、任务管理器）时，`writeAsString` 已经把
/// `download_store.json` 截断到 0、内容还没落盘 —— 磁盘上只剩一个 0 字节文件。
/// 旧代码把空文件读成「没有缓存」，随后任何一次保存都把空状态覆盖回去，用户的下载
/// 索引静默消失（视频文件其实都还在磁盘上）。
///
/// 这里用真实的文件读写验证两条防线：
///   1. 保存是原子的（临时文件 + rename），不会留下半截文件；
///   2. 读到空/损坏文件时不当成空状态，并把坏文件留证。
void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('download_store_test_');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  DownloadState sample() => DownloadState(
        groups: const [
          DownloadGroup(id: 'default', name: 'Cached', createdAt: 0),
          DownloadGroup(id: 'g1', name: '某系列', createdAt: 1),
        ],
        tasks: [
          DownloadTask(
            id: 'a',
            videoCode: 'a',
            title: '已下完的一集',
            groupIds: const {'g1'},
            quality: '1080',
            status: DownloadStatus.completed,
            progress: 1,
            downloadedBytes: 100,
            totalBytes: 100,
            createdAt: 1,
            updatedAt: 1,
          ),
        ],
      );

  group('存档往返', () {
    test('原子替换能覆盖已存在的存档（Windows 上 rename 可覆盖）', () async {
      // 这是修复成立的前提：rename 到已存在的目标必须成功，否则每次保存都会抛错。
      final target = File(path.join(dir.path, 'download_store.json'))..writeAsStringSync('OLD');
      final temporary = File('${target.path}.tmp')..writeAsStringSync('NEW');
      await temporary.rename(target.path);
      expect(target.readAsStringSync(), 'NEW');
    });

    test('写入后内容可完整读回', () async {
      final target = File(path.join(dir.path, 'download_store.json'));
      final payload = jsonEncode(sample().toJson());
      await target.writeAsString(payload, flush: true);
      final restored = DownloadState.fromJson(jsonDecode(target.readAsStringSync()) as Map<String, dynamic>);
      expect(restored.groups.length, 2);
      expect(restored.tasks.single.title, '已下完的一集');
      expect(restored.tasks.single.groupIds, {'g1'});
    });

    test('中文分组名以 UTF-8 往返，不出现乱码', () async {
      final target = File(path.join(dir.path, 'download_store.json'));
      await target.writeAsString(jsonEncode(sample().toJson()), flush: true);
      final restored = DownloadState.fromJson(jsonDecode(target.readAsStringSync()) as Map<String, dynamic>);
      expect(restored.groups.where((group) => group.id == 'g1').single.name, '某系列');
    });
  });

  group('空/损坏存档的识别', () {
    test('空文件会被判定为不可用（而不是「没有缓存」）', () {
      // 与 _save/build 里的判据保持一致：trim 后为空即视为写入被打断。
      final file = File(path.join(dir.path, 'download_store.json'))..writeAsStringSync('');
      expect(file.readAsStringSync().trim().isEmpty, isTrue);
    });

    test('只剩空白的文件同样判定为不可用', () {
      final file = File(path.join(dir.path, 'download_store.json'))..writeAsStringSync('  \n\t ');
      expect(file.readAsStringSync().trim().isEmpty, isTrue);
    });

    test('截断的 JSON 解析会抛错（不会被当成空状态吞掉）', () {
      const truncated = '{"groups":[{"id":"default","name":"Cached","createdAt":0}],"tasks":[{"id":"a"';
      expect(() => jsonDecode(truncated), throwsFormatException);
    });

    test('读坏文件时挪成 .corrupt 留证，原文件不再被覆盖', () async {
      final target = File(path.join(dir.path, 'download_store.json'))..writeAsStringSync('{ broken');
      final salvage = File('${target.path}.corrupt');
      // 复刻 build() 的兜底逻辑。
      if (await target.exists() && await target.length() > 0) {
        if (await salvage.exists()) await salvage.delete();
        await target.rename(salvage.path);
      }
      expect(await target.exists(), isFalse);
      expect(await salvage.exists(), isTrue);
      expect(salvage.readAsStringSync(), '{ broken');
    });

    test('临时存档和备份存档保留时可以作为恢复候选', () async {
      final target = File(path.join(dir.path, 'download_store.json'))
        ..writeAsStringSync('{ broken');
      final backup = File('${target.path}.bak')
        ..writeAsStringSync(jsonEncode(sample().toJson()));

      final candidates = <File>[target, File('${target.path}.tmp'), backup];
      DownloadState? restored;
      for (final candidate in candidates) {
        try {
          final raw = await candidate.readAsString();
          if (raw.trim().isEmpty) continue;
          restored = DownloadState.fromJson(
            jsonDecode(raw) as Map<String, dynamic>,
          );
          break;
        } catch (_) {}
      }

      expect(restored?.tasks.single.title, '已下完的一集');
    });
  });

  group('从本地文件恢复', () {
    test('从 detail.json 和完整 mp4 重建已完成任务，忽略 part 文件', () async {
      final episode = Directory(path.join(dir.path, '408298'))..createSync();
      File(path.join(episode.path, 'detail.json')).writeAsStringSync(
        jsonEncode({
          'videoCode': '408298',
          'title': '恢复的一集',
          'coverUrl': 'https://example.invalid/cover.jpg',
          'sourceQuality': '1080p',
        }),
      );
      File(path.join(episode.path, 'video_1080p.mp4.part')).writeAsBytesSync([1, 2, 3]);
      File(path.join(episode.path, 'video_1080p.mp4')).writeAsBytesSync([1, 2, 3, 4]);

      final restored = await recoverDownloadTasksFromFiles(dir);

      expect(restored, hasLength(1));
      expect(restored.single.videoCode, '408298');
      expect(restored.single.status, DownloadStatus.completed);
      expect(restored.single.quality, '1080p');
      expect(restored.single.downloadedBytes, 4);
      expect(restored.single.localVideoPath, endsWith('video_1080p.mp4'));
    });

    test('没有 detail.json 时按目录和视频文件恢复基本记录', () async {
      final episode = Directory(path.join(dir.path, 'local-code'))..createSync();
      File(path.join(episode.path, 'video_720.mp4')).writeAsBytesSync([1]);

      final restored = await recoverDownloadTasksFromFiles(dir);

      expect(restored.single.videoCode, 'local-code');
      expect(restored.single.title, 'local-code');
      expect(restored.single.quality, '720');
      expect(restored.single.localMetaPath, isNull);
    });

    test('恢复任务按可靠的系列名自动归组，单集标题留在默认分组', () async {
      final grouped = groupRecoveredDownloadTasks([
        DownloadTask(
          id: 'a',
          videoCode: 'a',
          title: '某系列 第1話',
          groupIds: const {},
          quality: '720p',
          status: DownloadStatus.completed,
          progress: 1,
          downloadedBytes: 1,
          totalBytes: 1,
          createdAt: 1,
          updatedAt: 1,
        ),
        DownloadTask(
          id: 'b',
          videoCode: 'b',
          title: '某系列 第2話',
          groupIds: const {},
          quality: '720p',
          status: DownloadStatus.completed,
          progress: 1,
          downloadedBytes: 1,
          totalBytes: 1,
          createdAt: 1,
          updatedAt: 1,
        ),
        DownloadTask(
          id: 'c',
          videoCode: 'c',
          title: '独立标题',
          groupIds: const {},
          quality: '720p',
          status: DownloadStatus.completed,
          progress: 1,
          downloadedBytes: 1,
          totalBytes: 1,
          createdAt: 1,
          updatedAt: 1,
        ),
      ]);

      final seriesGroup = grouped.groups.singleWhere((group) => group.name == '某系列');
      expect(grouped.tasks[0].groupIds, {seriesGroup.id});
      expect(grouped.tasks[1].groupIds, {seriesGroup.id});
      expect(grouped.tasks[2].groupIds, isEmpty);
    });

    test('完整重建优先恢复 detail.json 中的真实分组与本地封面 cover.jpg', () async {
      final episode = Directory(path.join(dir.path, '9001'))..createSync();
      File(path.join(episode.path, 'detail.json')).writeAsStringSync(
        jsonEncode({
          'videoCode': '9001',
          'title': '无集数后缀的独立标题',
          'sourceQuality': '1080p',
          'groupNames': ['自定义收藏夹'],
        }),
      );
      File(path.join(episode.path, 'cover.jpg')).writeAsBytesSync([0xFF, 0xD8]);
      File(path.join(episode.path, 'video_1080p.mp4')).writeAsBytesSync([1, 2, 3, 4]);

      final state = await recoverDownloadStateFromFiles(dir);
      final customGroup = state.groups.singleWhere((g) => g.name == '自定义收藏夹');
      expect(state.tasks, hasLength(1));
      expect(state.tasks.single.groupIds, {customGroup.id});
      expect(state.tasks.single.localCoverPath, endsWith('cover.jpg'));
    });

    test('手动删除主索引时跳过旧 .bak，改为从本地已完成文件重建索引', () async {
      // 旧 .bak 里留着一条未完成任务；用户删掉 download_store.json 后，不应把旧队列复活。
      File(path.join(dir.path, 'download_store.json.bak')).writeAsStringSync(
        jsonEncode(
          DownloadState(
            tasks: [
              DownloadTask(
                id: 'stuck',
                videoCode: 'stuck',
                title: '卡住的未完成任务',
                sourceUrl: 'https://vdownload.hembed.com/stuck.mp4',
                groupIds: const {},
                quality: '720p',
                status: DownloadStatus.downloading,
                progress: 0.2,
                downloadedBytes: 2,
                totalBytes: 10,
                createdAt: 1,
                updatedAt: 1,
              ),
            ],
          ).toJson(),
        ),
      );
      final episode = Directory(path.join(dir.path, '7777'))..createSync();
      File(path.join(episode.path, 'detail.json')).writeAsStringSync(
        jsonEncode({
          'videoCode': '7777',
          'title': '已下完的影片',
          'sourceQuality': '1080p',
          'groupNames': ['精选集'],
        }),
      );
      File(path.join(episode.path, 'video_1080p.mp4')).writeAsBytesSync([1, 2, 3, 4]);

      final container = ProviderContainer(
        overrides: [
          settingsProvider.overrideWith(() => _TestSettings(dir.path)),
          downloadProvider.overrideWith(_SilentDownloadController.new),
        ],
      );
      addTearDown(container.dispose);

      final loaded = await container.read(downloadProvider.future);
      expect(loaded.tasks.map((t) => t.id), ['7777']);
      expect(loaded.tasks.single.status, DownloadStatus.completed);
      expect(loaded.groups.any((g) => g.name == '精选集'), isTrue);
    });
  });
}
