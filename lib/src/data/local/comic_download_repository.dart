import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../domain/models/comic.dart';
import '../../domain/models/download.dart';
import '../../features/comics/comic_download_service.dart';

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

  /// 直接注入一组记录（仅测试）：真实 [load] 要读平台目录，widget 测试里
  /// 那个 Future 永远不完成，pumpAndSettle 会一直等到超时。
  @visibleForTesting
  void debugSetRecords(List<ComicDownloadRecord> records) {
    _loaded = true;
    _records = [...records];
    notifyListeners();
  }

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
    // 默认落点与用户自定义目录都要扫：换过目录后旧章节仍在默认落点，
    // 只扫当前目录会让它们从「已缓存」里消失。
    final roots = <String>{
      p.join((await _support()).path, 'comic_downloads'),
      if (ComicDownloadService.instance.rootOverride != null)
        ComicDownloadService.instance.rootOverride!,
    };
    for (final rootPath in roots) {
      try {
        final root = Directory(rootPath);
        if (!await root.exists()) continue;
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
      } catch (_) {}
    }
    _records = map.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    notifyListeners();
  }

  /// 换过下载目录后重扫磁盘：load 只跑一次，不重扫的话新目录里已有的章节
  /// 要等下次启动才出现。记录文件里的条目会在 load 里原样读回，不会丢。
  Future<void> rescan() async {
    _loaded = false;
    await load();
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

  /// 删除一个已下载章节：本地目录 + 记录一起清掉。
  ///
  /// 只删记录不删目录的话，下次 [load] 扫盘会把 meta.json 重新捡回来，
  /// 用户看到的就是「删了又出现」。目录删除失败（文件被占用等）时保留记录，
  /// 让列表如实反映磁盘上还剩什么。
  Future<void> removeChapter(String id) async {
    final record = _records.where((item) => item.id == id).firstOrNull;
    if (record == null) return;
    final dir = record.localDir;
    if (dir != null && dir.isNotEmpty) {
      try {
        final directory = Directory(dir);
        if (await directory.exists()) await directory.delete(recursive: true);
      } catch (_) {
        return;
      }
    }
    await remove(id);
  }
}

final comicDownloadProvider =
    ChangeNotifierProvider<ComicDownloadStore>((ref) {
  return ComicDownloadStore.instance..load();
});

/// 一本漫画在下载页里聚成的一张「文件夹卡」：与剧集侧按系列聚合的形态对齐。
class ComicChapterGroup {
  const ComicChapterGroup({
    required this.comicId,
    required this.title,
    required this.coverUrl,
    required this.chapters,
  });

  final String comicId;
  final String title;
  final String coverUrl;

  /// 同一本漫画的章节记录，按更新时间倒序（最新下的排最前）。
  final List<ComicDownloadRecord> chapters;

  bool get hasActive => chapters.any((record) =>
      record.status == DownloadStatus.downloading ||
      record.status == DownloadStatus.queued ||
      record.status == DownloadStatus.paused);
}

/// 按漫画聚合的章节分组：下载页「已缓存」页签的数据源。
///
/// 记录本身按「漫画 + 章节」一条，直接铺会把同一本漫画摊成几十行；
/// 剧集侧是系列聚成文件夹卡，这里对齐成同一形态。
final comicChapterGroupsProvider = Provider<List<ComicChapterGroup>>((ref) {
  final records = ref.watch(comicDownloadProvider).records;
  final byComic = <String, List<ComicDownloadRecord>>{};
  for (final record in records) {
    byComic.putIfAbsent(record.comicId, () => []).add(record);
  }
  final groups = [
    for (final entry in byComic.entries)
      ComicChapterGroup(
        comicId: entry.key,
        title: entry.value.first.title,
        coverUrl: entry.value
            .firstWhere((record) => record.coverUrl.isNotEmpty,
                orElse: () => entry.value.first)
            .coverUrl,
        chapters: entry.value.toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)),
      ),
  ];
  // 组间按「最近有动静的漫画」排，和组内排序同一个口径。
  groups.sort((a, b) =>
      b.chapters.first.updatedAt.compareTo(a.chapters.first.updatedAt));
  return groups;
});
