import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

import '../../domain/models/download.dart';
import '../../domain/series_name.dart';

/// 从下载目录中重建已经完整落盘的视频任务。
///
/// 只认 `video_*.mp4`，不会把 `.part` 文件恢复成已完成任务。目录里的
/// `detail.json` 只作为展示和续播元数据，缺失时仍可按文件名恢复基本记录。
Future<List<DownloadTask>> recoverDownloadTasksFromFiles(Directory root) async {
  if (!await root.exists()) return const <DownloadTask>[];

  final tasks = <DownloadTask>[];
  await for (final entity in root.list(followLinks: false)) {
    if (entity is! Directory) continue;
    final video = await _firstCompletedVideo(entity);
    if (video == null) continue;

    final code = path.basename(entity.path);
    final metadata = await _readMetadata(entity);
    final stat = await video.stat();
    final updatedAt = stat.modified.millisecondsSinceEpoch;
    final quality = (metadata['sourceQuality'] as String?)?.trim() ??
        _qualityFromFilename(path.basename(video.path));
    final metaPath = path.join(entity.path, 'detail.json');
    final hasMetadata = await File(metaPath).exists();
    final size = stat.size;
    tasks.add(
      DownloadTask(
        id: code,
        videoCode: (metadata['videoCode'] as String?)?.trim().isNotEmpty == true
            ? (metadata['videoCode'] as String).trim()
            : code,
        title: (metadata['title'] as String?)?.trim().isNotEmpty == true
            ? (metadata['title'] as String).trim()
            : code,
        coverUrl: metadata['coverUrl'] as String?,
        views: metadata['viewsText'] as String?,
        uploadTime: metadata['uploadDate'] as String?,
        sourceUrl: metadata['sourceUrl'] as String?,
        groupIds: const <String>{},
        quality: quality,
        status: DownloadStatus.completed,
        progress: 1,
        downloadedBytes: size,
        totalBytes: size,
        createdAt: updatedAt,
        updatedAt: updatedAt,
        localVideoPath: video.path,
        localMetaPath: hasMetadata ? metaPath : null,
      ),
    );
  }

  tasks.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  return tasks;
}

/// 为恢复出的任务建立稳定的系列分组。
///
/// 下载索引损坏时原来的分组关系已经不可用，但标题仍保存在 `detail.json`。
/// 只对能可靠识别出系列名的标题建组，单集标题继续留在默认分组，避免误合并。
({List<DownloadGroup> groups, List<DownloadTask> tasks}) groupRecoveredDownloadTasks(
  List<DownloadTask> tasks,
) {
  final seriesNames = <String>{
    for (final task in tasks)
      if (inferSeriesName(task.title) case final name? when name.isNotEmpty) name,
  };
  final groups = <DownloadGroup>[
    const DownloadGroup(id: 'default', name: 'Cached', createdAt: 0),
    for (final name in seriesNames)
      DownloadGroup(
        id: _recoveredGroupId(name),
        name: name,
        createdAt: 0,
      ),
  ];
  final groupIdsByName = {
    for (final name in seriesNames) name: _recoveredGroupId(name),
  };
  return (
    groups: groups,
    tasks: [
      for (final task in tasks)
        task.copyWith(
          groupIds: {
            if (inferSeriesName(task.title) case final name?
                when groupIdsByName[name] != null)
              groupIdsByName[name]!,
          },
        ),
    ],
  );
}

String _recoveredGroupId(String name) =>
    'recovered-${base64Url.encode(utf8.encode(name)).replaceAll('=', '')}';

Future<File?> _firstCompletedVideo(Directory directory) async {
  final videos = <File>[];
  await for (final entity in directory.list(followLinks: false)) {
    if (entity is! File) continue;
    final name = path.basename(entity.path);
    if (!name.startsWith('video_') || !name.endsWith('.mp4')) continue;
    if (await entity.length() == 0) continue;
    videos.add(entity);
  }
  if (videos.isEmpty) return null;
  videos.sort((a, b) => a.path.compareTo(b.path));
  return videos.first;
}

Future<Map<String, dynamic>> _readMetadata(Directory directory) async {
  final file = File(path.join(directory.path, 'detail.json'));
  try {
    final value = jsonDecode(await file.readAsString());
    return value is Map ? Map<String, dynamic>.from(value) : const {};
  } catch (_) {
    return const {};
  }
}

String _qualityFromFilename(String filename) {
  final value = filename.substring('video_'.length, filename.length - '.mp4'.length);
  return value.replaceAll('_', ' ').trim();
}
