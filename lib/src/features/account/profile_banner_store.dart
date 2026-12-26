import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;

import '../../core/platform_paths.dart';
import '../../data/local/watch_repository.dart';
import '../../domain/models/library.dart';
import '../shared/app_image_cache.dart';

/// 「我的」页面顶部横幅支持的本地文件格式：仅接受静态图片与动图，不引入视频解码。
const List<String> profileBannerExtensions = <String>[
  'jpg',
  'jpeg',
  'png',
  'webp',
  'gif',
  'bmp',
];

const String _bannerFilePrefix = 'profile_banner_';

/// 负责挑选并持久化「我的」页面自定义本地横幅图片或动图。
///
/// 选中的源文件会复制到应用数据目录并以时间戳命名，避免原文件被移动/删除后失效，
/// 同时天然绕开同路径覆盖时 Flutter `ImageCache` 沿用旧位图的问题。
abstract final class ProfileBannerStore {
  /// 测试注入口：覆盖系统文件选择器返回的路径，生产环境恒为 null。
  @visibleForTesting
  static Future<String?> Function({required String label})? debugPickFile;

  /// 判断给定路径的扩展名是否属于支持的静态图片或动图格式。
  static bool isSupportedImagePath(String filePath) {
    final ext = _normalizedExtension(filePath);
    return ext != null && profileBannerExtensions.contains(ext);
  }

  /// 打开系统文件选择器并把选中的图片/动图持久化到应用数据目录。
  ///
  /// 用户取消选择时返回 null；文件格式不受支持时抛出 [FormatException]。
  static Future<String?> pickAndPersistBanner({required String label}) async {
    final selectedPath = debugPickFile != null
        ? await debugPickFile!(label: label)
        : (await openFile(
            acceptedTypeGroups: [
              XTypeGroup(
                label: label,
                extensions: profileBannerExtensions,
              ),
            ],
          ))?.path;
    if (selectedPath == null || selectedPath.trim().isEmpty) return null;
    return persistBannerFile(selectedPath.trim());
  }

  /// 把指定的本地静态图片或动图复制到应用数据目录，并清理早先留下的旧横幅副本。
  static Future<String> persistBannerFile(
    String sourcePath, {
    DateTime Function()? clock,
  }) async {
    final ext = _normalizedExtension(sourcePath);
    if (ext == null || !profileBannerExtensions.contains(ext)) {
      throw FormatException('Unsupported banner image extension: $sourcePath');
    }
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw FileSystemException('Selected banner file not found', sourcePath);
    }
    final dir = await appStorageDirectory();
    final stamp = (clock ?? DateTime.now)().microsecondsSinceEpoch;
    final destPath = path.join(dir.path, '$_bannerFilePrefix$stamp.$ext');
    await source.copy(destPath);
    await _cleanupOldBanners(dir, keepPath: destPath);
    return destPath;
  }

  /// 判断已保存的本地自定义横幅文件当前是否存在且格式合法。
  static bool hasUsableLocalBanner(String filePath) {
    final trimmed = filePath.trim();
    if (trimmed.isEmpty || !isSupportedImagePath(trimmed)) return false;
    return File(trimmed).existsSync();
  }

  static String? _normalizedExtension(String filePath) {
    final raw = path.extension(filePath).trim().toLowerCase();
    if (raw.length <= 1 || !raw.startsWith('.')) return null;
    return raw.substring(1);
  }

  static Future<void> _cleanupOldBanners(
    Directory dir, {
    required String keepPath,
  }) async {
    final canonicalKeep = path.normalize(keepPath).toLowerCase();
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = path.basename(entity.path).toLowerCase();
        if (!name.startsWith(_bannerFilePrefix)) continue;
        if (path.normalize(entity.path).toLowerCase() == canonicalKeep) {
          continue;
        }
        try {
          await entity.delete();
        } catch (_) {
          // 旧图若正被系统短暂占用，留待下次换图时一并清理。
        }
      }
    } catch (_) {
      // 目录遍历失败不影响新横幅生效。
    }
  }
}

/// 最近观看记录解析出的横幅封面信息。
class RecentWatchBanner {
  const RecentWatchBanner({required this.url, this.title, this.videoCode});

  /// 适合横幅展示的高清封面地址。
  final String url;

  /// 对应影片标题，便于在横幅设置弹窗中展示当前来源。
  final String? title;

  /// 对应影片编码，用于优先复用详情页高清横版封面缓存。
  final String? videoCode;
}

/// 按时间从新到旧解析最近观看记录的有序封面候选列表（去重，最多取 [limit] 条）。
///
/// 优先按时间倒序混合本地续播进度与观看历史，再拼接站点同步回来的在线观看历史；
/// 若提供了 [detailCoverLookup]，会优先采用对应影片缓存好的详情页高清横版封面。
/// 当最新一条封面是竖屏或带左右模糊柱边时，横幅渲染层可顺着本列表自动顺延到下一张合格横图。
List<RecentWatchBanner> resolveRecentWatchBannerCandidates({
  required WatchState? watch,
  required List<FollowingVideo> remoteHistory,
  String? Function(String videoCode)? detailCoverLookup,
  int limit = 12,
}) {
  final localEntries = <({int timestamp, String code, String url, String? title})>[];

  void addLocal(String code, String? rawUrl, String? title, int timestamp) {
    final trimmedCode = code.trim();
    final detailUrl =
        (detailCoverLookup != null && trimmedCode.isNotEmpty)
            ? (detailCoverLookup(trimmedCode)?.trim() ?? '')
            : '';
    final preferredUrl =
        (isValidNetworkImageUrl(detailUrl) && !isSignedImageUrlExpired(detailUrl))
            ? detailUrl
            : (rawUrl?.trim() ?? '');
    if (!isValidNetworkImageUrl(preferredUrl)) return;
    localEntries.add((
      timestamp: timestamp,
      code: trimmedCode,
      url: heroCoverUrlOf(preferredUrl),
      title: title?.trim(),
    ));
  }

  if (watch != null) {
    for (final item in watch.continueItems) {
      addLocal(item.videoCode, item.coverUrl, item.title, item.updatedAt);
    }
    for (final item in watch.histories.reversed) {
      addLocal(item.videoCode, item.coverUrl, item.title, item.createdAt);
    }
  }

  localEntries.sort((a, b) => b.timestamp.compareTo(a.timestamp));

  final result = <RecentWatchBanner>[];
  final seenKeys = <String>{};

  void append(String url, String? title, String? code) {
    if (result.length >= limit) return;
    final key = imageCacheKey(url);
    if (!seenKeys.add(key)) return;
    result.add(
      RecentWatchBanner(
        url: url,
        title: (title != null && title.isNotEmpty) ? title : null,
        videoCode: (code != null && code.isNotEmpty) ? code : null,
      ),
    );
  }

  for (final entry in localEntries) {
    append(entry.url, entry.title, entry.code);
  }

  for (final item in remoteHistory) {
    if (result.length >= limit) break;
    final trimmedCode = item.videoCode.trim();
    final detailUrl =
        (detailCoverLookup != null && trimmedCode.isNotEmpty)
            ? (detailCoverLookup(trimmedCode)?.trim() ?? '')
            : '';
    final preferredUrl =
        (isValidNetworkImageUrl(detailUrl) && !isSignedImageUrlExpired(detailUrl))
            ? detailUrl
            : (item.coverUrl?.trim() ?? '');
    if (!isValidNetworkImageUrl(preferredUrl)) continue;
    append(heroCoverUrlOf(preferredUrl), item.title.trim(), trimmedCode);
  }

  return result;
}

/// 解析最近观看记录对应的首选横幅封面信息。
RecentWatchBanner? resolveRecentWatchBanner({
  required WatchState? watch,
  required List<FollowingVideo> remoteHistory,
  String? Function(String videoCode)? detailCoverLookup,
}) {
  final list = resolveRecentWatchBannerCandidates(
    watch: watch,
    remoteHistory: remoteHistory,
    detailCoverLookup: detailCoverLookup,
    limit: 1,
  );
  return list.isEmpty ? null : list.first;
}

/// 解析最近观看记录对应的首选横幅封面地址。
String? resolveRecentWatchBannerUrl({
  required WatchState? watch,
  required List<FollowingVideo> remoteHistory,
}) => resolveRecentWatchBanner(
  watch: watch,
  remoteHistory: remoteHistory,
)?.url;
