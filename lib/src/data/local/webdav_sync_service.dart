import 'dart:convert';

import 'package:dio/dio.dart';

import '../../core/settings.dart';
import '../../domain/models/comic.dart';
import '../../domain/models/library.dart';
import 'comic_store.dart';
import 'watch_repository.dart';

class WebDavSyncService {
  WebDavSyncService(this._dio);

  final Dio _dio;

  /// 通过 WebDAV `PROPFIND`（Depth: 0）验证服务器连通性与鉴权是否有效。
  Future<int> testConnection(AppSettings settings) async {
    final uri = Uri.tryParse(settings.webDavUrl.trim());
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw const FormatException('Invalid WebDAV URL');
    }
    final baseOptions = _options(settings).copyWith(
      method: 'PROPFIND',
      headers: {
        ...?_options(settings).headers,
        'Depth': '0',
      },
      sendTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 8),
    );
    try {
      final response = await _dio.request<Object?>(
        uri.toString(),
        options: baseOptions,
      );
      return response.statusCode ?? 200;
    } on DioException catch (error) {
      // 部分简化 WebDAV 服务端禁 PROPFIND 但允许 OPTIONS，仅在 405 时降级验证。
      if (error.response?.statusCode == 405) {
        final fallback = await _dio.request<Object?>(
          uri.toString(),
          options: baseOptions.copyWith(method: 'OPTIONS'),
        );
        return fallback.statusCode ?? 200;
      }
      rethrow;
    }
  }

  Future<WatchState> syncWatchState(AppSettings settings, WatchState local) async {
    final url = _fileUrl(settings.webDavUrl, 'han1me_win_plus-watch-history.json');
    final options = _options(settings);
    WatchState remote = const WatchState();
    try {
      final response = await _dio.get<String>(url, options: options.copyWith(responseType: ResponseType.plain));
      final raw = (response.data ?? '').trim();
      if (raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          remote = WatchState.fromJson(Map<String, dynamic>.from(decoded));
        } else {
          throw const FormatException('WebDAV 远端观看记录格式异常，已中止同步以避免覆盖云端');
        }
      }
    } on DioException catch (error) {
      if (error.response?.statusCode != 404) rethrow;
    }
    final merged = _merge(local, remote);
    await _dio.put<void>(url, data: jsonEncode(merged.toJson()), options: options);
    return merged;
  }

  Future<List<FollowingVideo>> syncFavorites(AppSettings settings, List<FollowingVideo> local) async {
    final url = _fileUrl(settings.webDavUrl, 'han1me_win_plus-favorites.json');
    final options = _options(settings);
    var remote = const <FollowingVideo>[];
    try {
      final response = await _dio.get<String>(url, options: options.copyWith(responseType: ResponseType.plain));
      final raw = (response.data ?? '').trim();
      if (raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          remote = decoded
              .whereType<Map>()
              .map((item) => FollowingVideo.fromJson(Map<String, dynamic>.from(item)))
              .toList();
        } else {
          throw const FormatException('WebDAV 远端收藏格式异常，已中止同步以避免覆盖云端');
        }
      }
    } on DioException catch (error) {
      if (error.response?.statusCode != 404) rethrow;
    }
    final merged = <String, FollowingVideo>{for (final item in remote) item.videoCode: item};
    for (final item in local) {
      final existing = merged[item.videoCode];
      if (existing == null || item.addedAt > existing.addedAt) merged[item.videoCode] = item;
    }
    final values = merged.values.toList()..sort((left, right) => right.addedAt.compareTo(left.addedAt));
    await _dio.put<void>(url, data: jsonEncode(values.map((item) => item.toJson()).toList()), options: options);
    return values;
  }

  /// 同步漫画阅读进度与历史（仅合并 progress / chapterProgress / history，不覆盖本机界面排版设置）。
  Future<ComicReaderState> syncComicReaderState(
    AppSettings settings,
    ComicReaderState local,
  ) async {
    final url = _fileUrl(settings.webDavUrl, 'han1me_win_plus-comic-reader.json');
    final options = _options(settings);
    ComicReaderState remote = const ComicReaderState();
    try {
      final response = await _dio.get<String>(
        url,
        options: options.copyWith(responseType: ResponseType.plain),
      );
      final raw = (response.data ?? '').trim();
      if (raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          remote = ComicReaderState.fromJson(Map<String, dynamic>.from(decoded));
        }
      }
    } on DioException catch (error) {
      if (error.response?.statusCode != 404) rethrow;
    }
    final progress = <String, int>{...remote.progress, ...local.progress};
    final chapterProgress = <String, int>{
      ...remote.chapterProgress,
      ...local.chapterProgress,
    };
    final historyById = <String, ComicHistoryEntry>{
      for (final item in remote.history) item.id: item,
    };
    for (final item in local.history) {
      final existing = historyById[item.id];
      if (existing == null || item.at > existing.at) {
        historyById[item.id] = item;
      }
    }
    final history = historyById.values.toList()
      ..sort((a, b) => b.at.compareTo(a.at));
    final merged = ComicReaderState.fromJson({
      ...local.toJson(),
      'progress': progress,
      'chapterProgress': chapterProgress,
      'history': [
        for (final entry in history.take(ComicHistoryEntry.maxCount))
          entry.toJson(),
      ],
    });
    await _dio.put<void>(
      url,
      data: jsonEncode({
        'progress': merged.progress,
        'chapterProgress': merged.chapterProgress,
        'history': [for (final entry in merged.history) entry.toJson()],
      }),
      options: options,
    );
    return merged;
  }

  /// 同步漫画收藏与稍后阅读书架。
  Future<ComicLibraryState> syncComicLibrary(
    AppSettings settings,
    ComicLibraryState local,
  ) async {
    final url = _fileUrl(settings.webDavUrl, 'han1me_win_plus-comic-library.json');
    final options = _options(settings);
    ComicLibraryState remote = const ComicLibraryState();
    try {
      final response = await _dio.get<String>(
        url,
        options: options.copyWith(responseType: ResponseType.plain),
      );
      final raw = (response.data ?? '').trim();
      if (raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          remote = ComicLibraryState.fromJson(Map<String, dynamic>.from(decoded));
        }
      }
    } on DioException catch (error) {
      if (error.response?.statusCode != 404) rethrow;
    }
    List<ComicCard> mergeCards(List<ComicCard> a, List<ComicCard> b) {
      final map = <String, ComicCard>{for (final c in b) c.id: c};
      for (final c in a) {
        map[c.id] = c;
      }
      return map.values.toList(growable: false);
    }

    final merged = ComicLibraryState(
      watchLater: mergeCards(local.watchLater, remote.watchLater),
      favorites: mergeCards(local.favorites, remote.favorites),
    );
    await _dio.put<void>(url, data: jsonEncode(merged.toJson()), options: options);
    return merged;
  }

  Options _options(AppSettings settings) => Options(headers: {'Authorization': 'Basic ${base64Encode(utf8.encode('${settings.webDavUsername}:${settings.webDavPassword}'))}', 'Content-Type': 'application/json'});

  String _fileUrl(String base, String file) {
    final uri = Uri.tryParse(base.trim());
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) throw const FormatException('Invalid WebDAV URL');
    final path = uri.path.replaceFirst(RegExp(r'/+$'), '');
    return uri.replace(path: '$path/$file').toString();
  }

  WatchState _merge(WatchState local, WatchState remote) {
    final progress = <String, WatchProgress>{};
    for (final item in [...local.continueItems, ...remote.continueItems]) {
      final existing = progress[item.videoCode];
      if (existing == null || item.updatedAt > existing.updatedAt) progress[item.videoCode] = item;
    }
    final history = <String, WatchHistory>{};
    for (final item in [...local.histories, ...remote.histories]) {
      final existing = history[item.id];
      if (existing == null || item.createdAt > existing.createdAt) history[item.id] = item;
    }
    final progressItems = progress.values.toList()..sort((left, right) => right.updatedAt.compareTo(left.updatedAt));
    final historyItems = history.values.toList()..sort((left, right) => left.createdAt.compareTo(right.createdAt));
    // 放宽同步上限至 40 条，避免旧版仅保留 6 条截断用户正在追的片单进度。
    return WatchState(continueItems: progressItems.take(40).toList(), histories: historyItems);
  }
}
