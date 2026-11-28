import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/app_localizations.dart';
import '../../domain/models/download.dart';
import '../../domain/models/video.dart';
import '../video/floating_player.dart';
import '../video/play_window.dart';
import '../video/video_page.dart';

/// 分组名的展示文案：内置的默认分组用本地化文案，其余用用户存储的名字。
///
/// 文件夹卡片、分组详情页、分组设置弹窗都要这个判断，集中一份免得各写一遍漂移。
String localizedGroupName(DownloadGroup group, AppLocalizations l10n) =>
    group.id == 'default' && (group.name == 'Default' || group.name == 'Cached') ? l10n.cachedDownloads : group.name;

/// 一组任务占用的空间：优先用服务端给的总长，没拿到时退回已下载量。
int totalBytesOf(Iterable<DownloadTask> tasks) =>
    tasks.fold<int>(0, (sum, task) => sum + (task.totalBytes > 0 ? task.totalBytes : task.downloadedBytes));

/// 把字节数写成「95.9 MB」这种紧凑形式。
///
/// 缓存管理里到处都是体积（分组卡、任务行、容量概览），统一一个口径；
/// 三位数以上不再保留小数，免得「406.3 MB」把行宽撑得比数字本身还宽。
String formatBytes(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(value >= 100 || unit == 0 ? 0 : 1)} ${units[unit]}';
}

/// 下载速度，缺省（0）时写「0 KB/s」而不是「0 B/s」——后者看起来像卡住了。
String formatSpeed(int bytesPerSecond) => '${formatBytes(bytesPerSecond <= 0 ? 0 : bytesPerSecond)}/s';

/// 把毫秒时间戳写成 `2026-09-18`；非法值返回空串（调用方据此决定要不要画）。
String formatDate(int milliseconds) {
  if (milliseconds <= 0) return '';
  final date = DateTime.fromMillisecondsSinceEpoch(milliseconds);
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '${date.year}-$month-$day';
}

/// 已完成任务的副标题：「1080 · 310 MB · 2026-09-25」。
String taskDetailLine(DownloadTask task) {
  final bytes = task.totalBytes > 0 ? task.totalBytes : task.downloadedBytes;
  final date = formatDate(task.updatedAt);
  return [
    if (task.quality.isNotEmpty) task.quality,
    if (bytes > 0) formatBytes(bytes),
    if (date.isNotEmpty) date,
  ].join(' · ');
}

/// 「N 个视频 · 共 X」，分组卡与容量概览共用。
String groupSummaryLine(AppLocalizations l10n, Iterable<DownloadTask> tasks) {
  final list = tasks.toList(growable: false);
  return l10n.cacheSummary(list.length, formatBytes(totalBytesOf(list)));
}

/// 任务是否算「进行中」（含暂停：暂停也是没下完、还占着这条缓存的状态）。
bool isActiveTask(DownloadTask task) =>
    task.status == DownloadStatus.queued ||
    task.status == DownloadStatus.downloading ||
    task.status == DownloadStatus.paused ||
    task.status == DownloadStatus.failed;

/// 任务状态对应的文案。
String taskStatusLabel(AppLocalizations l10n, DownloadStatus status) => switch (status) {
      DownloadStatus.queued => l10n.queued,
      DownloadStatus.downloading => l10n.downloading,
      DownloadStatus.completed => l10n.completed,
      DownloadStatus.failed => l10n.failed,
      DownloadStatus.paused => l10n.paused,
    };

/// 「播放全部」：把一组已下完的缓存构造成本地播放列表，直接从第一条开播。
///
/// 与 [openCachedVideo] 的区别：不走独立播放窗口（跨进程传不了本地列表，
/// 会退回在线详情页），而是在当前窗口打开 VideoPage 并带上完整 playlist，
/// 播放器里可连续看完这一组内容。这才是「播放全部」的字面行为。
Future<void> openCachedPlaylist(
  BuildContext context,
  WidgetRef ref,
  List<DownloadTask> tasks,
) async {
  final completed = tasks
      .where((task) =>
          task.status == DownloadStatus.completed &&
          task.localVideoPath != null &&
          File(task.localVideoPath!).existsSync())
      .toList(growable: false);
  if (completed.isEmpty) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(AppLocalizations.of(context)!.localVideoMissing)));
    }
    return;
  }
  final first = completed.first;
  // 与单条播放同一套判断：设置开启独立播放窗口时交给它（窗口侧按 id 读本地缓存），
  // 否则在当前窗口打开带完整 playlist 的播放页，连续看完这一组。
  if (await openVideoInPlayWindow(context, ref, first.videoCode)) return;
  if (!context.mounted) return;
  final detail = VideoDetail(
    id: first.videoCode,
    title: first.title,
    coverUrl: first.coverUrl,
    sources: [VideoSource(quality: first.quality, url: first.localVideoPath!)],
    tags: const [],
    playlist: [
      for (final task in completed)
        VideoCard(
            id: task.videoCode, title: task.title, coverUrl: task.coverUrl ?? ''),
    ],
    related: const [],
  );
  // 直达播放器：登记自动播放 id，播放页 initState 读到即进入沉浸播放，
  // 跳过详情 Hero，从第一条按 playlist 顺序连播。
  pendingAutoPlayId.value = first.videoCode;
  await Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      builder: (_) => VideoPage(id: first.videoCode, localVideo: detail),
    ),
  );
}

/// 播放一条本地缓存。
///
/// 缓存页与文件夹页都要这个动作，放在这里共用：本地文件已被外部删掉时给一句
/// 提示，而不是让播放器去打开一个不存在的路径。
///
/// 桌面端开着「独立播放窗口」时与其它入口行为一致——拉起播放窗口，由那个进程
/// 自己按 id 读本地缓存（跨进程传不了 VideoDetail 对象）。拉不起来或没开这个
/// 设置时，退回在当前窗口内播本地文件（那时能直接把合成的 VideoDetail 传进去）。
Future<void> openCachedVideo(
  BuildContext context,
  WidgetRef ref,
  DownloadTask task,
) async {
  final path = task.localVideoPath;
  if (path == null || !File(path).existsSync()) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context)!.localVideoMissing)));
    }
    return;
  }
  if (await openVideoInPlayWindow(context, ref, task.videoCode)) return;
  if (!context.mounted) return;
  final localVideo = VideoDetail(id: task.videoCode, title: task.title, coverUrl: task.coverUrl, sources: [VideoSource(quality: task.quality, url: path)], tags: const [], playlist: const [], related: const []);
  // 直达播放器：登记自动播放 id，跳过详情 Hero 直接开播该集。
  pendingAutoPlayId.value = task.videoCode;
  await Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(builder: (_) => VideoPage(id: task.videoCode, localVideo: localVideo)));
}
