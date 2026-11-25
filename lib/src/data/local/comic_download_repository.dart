import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../domain/models/comic.dart';
import '../../domain/models/download.dart';

/// 一条漫画章节下载记录。
///
/// 视频下载用 DownloadTask（按集），漫画按「漫画 + 章节」记一条，状态复用同一个
/// DownloadStatus 枚举，避免再引入一套序列化约定。
class ComicDownloadRecord {
  const ComicDownloadRecord({
    required this.id,
    required this.comicId,
    required this.title,
    required this.chapterTitle,
    required this.status,
    required this.progress,
    required this.savedCount,
    required this.createdAt,
    required this.updatedAt,
    this.chapterId,
    this.coverUrl = '',
    this.imageUrls = const [],
    this.pageCount = 0,
    this.localDir,
    this.error,
  });

  final String id;
  final String comicId;
  final String? chapterId;
  final String title;
  final String chapterTitle;
  final String coverUrl;
  final List<String> imageUrls;
  final DownloadStatus status;
  final double progress;
  final int savedCount;
  final int pageCount;
  final String? localDir;
  final String? error;
  final int createdAt;
  final int updatedAt;

  ComicDownloadRecord copyWith({
    DownloadStatus? status,
    double? progress,
    int? savedCount,
    String? localDir,
    String? error,
    int? updatedAt,
    bool clearError = false,
  }) =>
      ComicDownloadRecord(
        id: id,
        comicId: comicId,
        chapterId: chapterId,
        title: title,
        chapterTitle: chapterTitle,
        coverUrl: coverUrl,
        imageUrls: imageUrls,
        status: status ?? this.status,
        progress: progress ?? this.progress,
        savedCount: savedCount ?? this.savedCount,
        pageCount: pageCount,
        localDir: localDir ?? this.localDir,
        error: clearError ? null : (error ?? this.error),
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'comicId': comicId,
        'chapterId': chapterId,
        'title': title,
        'chapterTitle': chapterTitle,
        'coverUrl': coverUrl,
        'imageUrls': imageUrls,
        'status': status.name,
        'progress': progress,
        'savedCount': savedCount,
        'pageCount': pageCount,
        'localDir': localDir,
        'error': error,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
      };

  factory ComicDownloadRecord.fromJson(Map<String, dynamic> json) =>
      ComicDownloadRecord(
        id: json['id'] as String? ?? '',
        comicId: json['comicId'] as String? ?? '',
        chapterId: json['chapterId'] as String?,
        title: json['title'] as String? ?? '',
        chapterTitle: json['chapterTitle'] as String? ?? '',
        coverUrl: json['coverUrl'] as String? ?? '',
        imageUrls: ((json['imageUrls'] as List?) ?? const [])
            .whereType<String>()
            .toList(),
        status: DownloadStatus.values
                .where((value) => value.name == json['status'])
                .firstOrNull ??
            DownloadStatus.completed,
        progress: (json['progress'] as num?)?.toDouble() ?? 0,
        savedCount: (json['savedCount'] as num?)?.toInt() ?? 0,
        pageCount: (json['pageCount'] as num?)?.toInt() ?? 0,
        localDir: json['localDir'] as String?,
        error: json['error'] as String?,
        createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
        updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      );
}

/// 漫画下载记录仓库：JSON 落盘 + 扫描本地已下载章节的 meta.json。
///
/// 扫盘是为了让「已下载」区在旧版本下载过、但还没有记录文件的章节也能显示出来，
/// 不必等用户重新下载一次才有内容。
class ComicDownloadStore extends ChangeNotifier {
  ComicDownloadStore._();

  /// 阅读器不是 ConsumerState，拿不到 ref；下载进度与下载页必须共享同一实例。
  static var _instance = ComicDownloadStore._();
  static ComicDownloadStore get instance => _instance;

  /// 每个测试容器都会 dispose 共享实例，下一例开始前必须显式换成干净实例。
  @visibleForTesting
  static void resetForTesting() {
    _instance = ComicDownloadStore._();
  }

  List<ComicDownloadRecord> _records = [];
  var _loaded = false;

  List<ComicDownloadRecord> get records => List.unmodifiable(_records);

  Future<Directory> _support() async => getApplicationSupportDirectory();

  Future<File> _recordFile() async =>
      File(p.join((await _support()).path, 'comic_download_records.json'));

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final map = <String, ComicDownloadRecord>{};
    try {
      final file = await _recordFile();
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is List) {
          for (final item in decoded) {
            if (item is! Map) continue;
            final record =
                ComicDownloadRecord.fromJson(Map<String, dynamic>.from(item));
            if (record.id.isNotEmpty) map[record.id] = record;
          }
        }
      }
    } catch (_) {}
    try {
      final root = Directory(p.join((await _support()).path, 'comic_downloads'));
      if (await root.exists()) {
        await for (final comicDir in root.list()) {
          if (comicDir is! Directory) continue;
          await for (final chapterDir in comicDir.list()) {
            if (chapterDir is! Directory) continue;
            final metaFile = File(p.join(chapterDir.path, 'meta.json'));
            if (!await metaFile.exists()) continue;
            try {
              final data = Map<String, dynamic>.from(
                  jsonDecode(await metaFile.readAsString()) as Map);
              final comicId = data['comicId']?.toString() ?? '';
              final chapterId = data['chapterId']?.toString() ?? '';
              if (comicId.isEmpty) continue;
              final id = '$comicId|$chapterId';
              if (map.containsKey(id)) continue;
              final savedAt = DateTime.tryParse(
                      data['savedAt']?.toString() ?? '')
                  ?.millisecondsSinceEpoch ??
                  DateTime.now().millisecondsSinceEpoch;
              map[id] = ComicDownloadRecord(
                id: id,
                comicId: comicId,
                chapterId: chapterId.isEmpty ? null : chapterId,
                title: data['title']?.toString() ?? comicId,
                chapterTitle: chapterId.isEmpty ? '默认章节' : chapterId,
                coverUrl: data['coverUrl']?.toString() ?? '',
                status: DownloadStatus.completed,
                progress: 1,
                savedCount: (data['savedCount'] as num?)?.toInt() ?? 0,
                pageCount: (data['pageCount'] as num?)?.toInt() ?? 0,
                localDir: chapterDir.path,
                createdAt: savedAt,
                updatedAt: savedAt,
              );
            } catch (_) {}
          }
        }
      }
    } catch (_) {}
    _records = map.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      final file = await _recordFile();
      await file.writeAsString(
        jsonEncode(_records.map((item) => item.toJson()).toList()),
        flush: true,
      );
    } catch (_) {}
  }

  void _upsert(ComicDownloadRecord record) {
    final index = _records.indexWhere((item) => item.id == record.id);
    if (index >= 0) {
      _records[index] = record;
    } else {
      _records.insert(0, record);
    }
    notifyListeners();
  }

  static String _chapterTitle(ComicDetail comic, String chapterId) {
    for (final chapter in comic.chapters) {
      if (chapter.id == chapterId) {
        return chapter.title.isEmpty ? '第 ${chapter.number} 章' : chapter.title;
      }
    }
    return chapterId == 'default' ? '默认章节' : chapterId;
  }

  /// 开始下载：写一条 downloading 记录，返回记录 id 供进度回写。
  Future<String> start(ComicDetail comic) async {
    await load();
    final chapterId = comic.currentChapterId ?? 'default';
    final id = '${comic.id}|$chapterId';
    final now = DateTime.now().millisecondsSinceEpoch;
    _upsert(ComicDownloadRecord(
      id: id,
      comicId: comic.id,
      chapterId: chapterId,
      title: comic.title,
      chapterTitle: _chapterTitle(comic, chapterId),
      coverUrl: comic.coverUrl,
      imageUrls: comic.imageUrls,
      status: DownloadStatus.downloading,
      progress: 0,
      savedCount: 0,
      pageCount: comic.pageCount,
      createdAt: now,
      updatedAt: now,
    ));
    await _save();
    return id;
  }

  Future<void> progress(String id, int done, int total) async {
    final record = _records.where((item) => item.id == id).firstOrNull;
    if (record == null) return;
    _upsert(record.copyWith(
      progress: total > 0 ? done / total : 0,
      savedCount: done,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    ));
    // 进度不逐页落盘，避免几十次磁盘写；结束时 complete/fail 会落盘。
  }

  Future<void> complete(String id, int savedCount, String dir) async {
    final record = _records.where((item) => item.id == id).firstOrNull;
    if (record == null) return;
    _upsert(record.copyWith(
      status: DownloadStatus.completed,
      progress: 1,
      savedCount: savedCount,
      localDir: dir,
      clearError: true,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    ));
    await _save();
  }

  Future<void> fail(String id, String error) async {
    final record = _records.where((item) => item.id == id).firstOrNull;
    if (record == null) return;
    _upsert(record.copyWith(
      status: DownloadStatus.failed,
      error: error,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    ));
    await _save();
  }

  /// 重试：把记录放回下载中，UI 层拿到记录自行重新拉图。
  Future<ComicDownloadRecord?> retry(String id) async {
    final record = _records.where((item) => item.id == id).firstOrNull;
    if (record == null) return null;
    _upsert(record.copyWith(
      status: DownloadStatus.downloading,
      progress: 0,
      clearError: true,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    ));
    await _save();
    return _records.where((item) => item.id == id).firstOrNull;
  }

  Future<void> remove(String id) async {
    _records.removeWhere((item) => item.id == id);
    notifyListeners();
    await _save();
  }
}

final comicDownloadProvider =
    ChangeNotifierProvider<ComicDownloadStore>((ref) {
  return ComicDownloadStore.instance..load();
});
