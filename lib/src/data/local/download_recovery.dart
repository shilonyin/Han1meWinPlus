import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

import '../../domain/models/download.dart';
import '../../domain/series_name.dart';
import 'download_repository.dart' show DownloadState;

/// 从下载目录中重建已经完整落盘的视频任务。
///
/// 只认 `video_*.mp4`，不会把 `.part` 文件恢复成已完成任务。目录里的
/// `detail.json` 只作为展示和续播元数据，缺失时仍可按文件名恢复基本记录。
Future<List<DownloadTask>> recoverDownloadTasksFromFiles(Directory root) async {
  final recovered = await _scanDownloadDirectory(root);
  return recovered.map((entry) => entry.task).toList(growable: false);
}

/// 从下载目录完整重建缓存状态（含封面路径与真实/推断分组）。
///
/// 若 `detail.json` 记录了下载时的真实分组名 `groupNames`，优先按原分组还原；
/// 否则退回由标题推断系列名，无法可靠识别的单集保留在默认分组。
Future<DownloadState> recoverDownloadStateFromFiles(Directory root) async {
  final scanned = await _scanDownloadDirectory(root);
  if (scanned.isEmpty) return const DownloadState();

  final groupNamesByTaskId = <String, List<String>>{
    for (final entry in scanned)
      if (entry.groupNames.isNotEmpty) entry.task.id: entry.groupNames,
  };
  final grouped = groupRecoveredDownloadTasks(
    scanned.map((entry) => entry.task).toList(growable: false),
    explicitGroupNamesByTaskId: groupNamesByTaskId,
  );
  return DownloadState(groups: grouped.groups, tasks: grouped.tasks);
}

Future<List<({DownloadTask task, List<String> groupNames})>> _scanDownloadDirectory(
  Directory root,
) async {
  if (!await root.exists()) return const [];

  final entries = <({DownloadTask task, List<String> groupNames})>[];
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
    final coverPath = path.join(entity.path, 'cover.jpg');
    final hasCover = await File(coverPath).exists();
    final groupNames = ((metadata['groupNames'] as List?) ?? const [])
        .whereType<String>()
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList(growable: false);
    final size = stat.size;
    entries.add((
      task: DownloadTask(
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
        localCoverPath: hasCover ? coverPath : null,
        localMetaPath: hasMetadata ? metaPath : null,
      ),
      groupNames: groupNames,
    ));
  }

  entries.sort((a, b) => b.task.updatedAt.compareTo(a.task.updatedAt));
  return entries;
}

/// 为恢复出的任务建立稳定的系列分组。
///
/// 下载索引损坏时优先使用落盘在 `detail.json` 的原分组名，缺失时再从标题推断
/// 系列名；单集标题继续留在默认分组，避免误合并。
({List<DownloadGroup> groups, List<DownloadTask> tasks}) groupRecoveredDownloadTasks(
  List<DownloadTask> tasks, {
  Map<String, List<String>> explicitGroupNamesByTaskId = const {},
}) {
  List<String> namesFor(DownloadTask task) {
    final explicit = explicitGroupNamesByTaskId[task.id];
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final inferred = inferSeriesName(task.title);
    if (inferred != null && inferred.isNotEmpty) return [inferred];
    return const [];
  }

  final groupNames = <String>{
    for (final task in tasks) ...namesFor(task),
  };
  final groups = <DownloadGroup>[
    const DownloadGroup(id: 'default', name: 'Cached', createdAt: 0),
    for (final name in groupNames)
      DownloadGroup(
        id: _recoveredGroupId(name),
        name: name,
        createdAt: 0,
      ),
  ];
  final groupIdsByName = {
    for (final name in groupNames) name: _recoveredGroupId(name),
  };
  return (
    groups: groups,
    tasks: [
      for (final task in tasks)
        task.copyWith(
          groupIds: {
            for (final name in namesFor(task))
              if (groupIdsByName[name] case final id?) id,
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
