import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/platform_paths.dart';
import '../../domain/models/comic.dart';
import '../../domain/models/download.dart';
import '../../features/comics/comic_download_service.dart';
import 'json_store.dart';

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
    this.archivePath,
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

  /// 整本归档缓存的记录固定用 `<漫画id>|archive` 作 id。
  static String archiveRecordId(String comicId) => '$comicId|archive';

  /// 这条记录是不是整本归档缓存（重试走归档管线而不是章节下载）。
  bool get isArchive => archivePath != null || id == archiveRecordId(comicId);

  /// 整本归档缓存（Comic/*.zip）的落点；非空时本条记录代表一份归档而非章节目录。
  ///
  /// 阅读器「缓存」走归档管线（comic_cache.json），下载页「已缓存」读的是本仓库；
  /// 桥接记录靠这个字段让占用统计、打开、删除认得归档，两条管线不再各显各的。
  final String? archivePath;
  final String? error;
  final int createdAt;
  final int updatedAt;

  ComicDownloadRecord copyWith({
    DownloadStatus? status,
    double? progress,
    int? savedCount,
    String? localDir,
    String? archivePath,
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
        archivePath: archivePath ?? this.archivePath,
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
        'archivePath': archivePath,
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
        archivePath: json['archivePath'] as String?,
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

  /// 进程内正在跑的整本缓存（按记录 id）。记录状态不够用：同一流程里
  /// 详情页先登记、cache() 再进来，不能把自己判成「正在缓存中」。
  final Set<String> _activeArchives = <String>{};

  List<ComicDownloadRecord> get records => List.unmodifiable(_records);

  /// 直接注入一组记录（仅测试）：真实 [load] 要读平台目录，widget 测试里
  /// 那个 Future 永远不完成，pumpAndSettle 会一直等到超时。
  @visibleForTesting
  void debugSetRecords(List<ComicDownloadRecord> records) {
    _loaded = true;
    _records = [...records];
    notifyListeners();
  }

  // 与全应用同一套存储根（见 platform_paths.dart）：getApplicationSupportDirectory
  // 在 Windows 上按 exe VERSIONINFO 拼路径，会落到历史遗留目录，设置/下载都对不上账。
  Future<Directory> _support() async => appStorageDirectory();

  Future<File> _recordFile() async =>
      File(p.join((await _support()).path, 'comic_download_records.json'));

  Future<bool> _isValidChapterDirectory(Directory directory) async {
    try {
      final metaFile = File(p.join(directory.path, 'meta.json'));
      if (!await metaFile.exists()) return false;
      final raw = jsonDecode(await metaFile.readAsString());
      if (raw is! Map) return false;
      final data = Map<String, dynamic>.from(raw);
      final comicId = data['comicId']?.toString() ?? '';
      final savedCount = (data['savedCount'] as num?)?.toInt() ?? 0;
      if (comicId.isEmpty || savedCount <= 0) return false;
      var imageCount = 0;
      await for (final entity in directory.list()) {
        if (entity is File &&
            p.extension(entity.path).toLowerCase() == '.jpg' &&
            await entity.length() > 0) {
          imageCount++;
        }
      }
      return imageCount == savedCount;
    } catch (_) {
      return false;
    }
  }

  /// 比较两个 `.bak_<token>` 目录的新旧顺序，优先把较新的时间戳/序号排在前面。
  static int _compareBackupNewestFirst(Directory a, Directory b) {
    final nameA = p.basename(a.path);
    final nameB = p.basename(b.path);
    final tokenA = nameA.substring(nameA.lastIndexOf('.bak_') + 5);
    final tokenB = nameB.substring(nameB.lastIndexOf('.bak_') + 5);
    final partsA = tokenA.split('_');
    final partsB = tokenB.split('_');
    final tsA = int.tryParse(partsA.first);
    final tsB = int.tryParse(partsB.first);
    if (tsA != null && tsB != null && tsA != tsB) {
      return tsB.compareTo(tsA);
    }
    final seqA = partsA.length > 1 ? int.tryParse(partsA[1]) : null;
    final seqB = partsB.length > 1 ? int.tryParse(partsB[1]) : null;
    if (seqA != null && seqB != null && seqA != seqB) {
      return seqB.compareTo(seqA);
    }
    return nameB.compareTo(nameA);
  }

  Future<void> _recoverChapterBackups(Directory root) async {
    if (!await root.exists()) return;
    final downloadService = ComicDownloadService.instance;
    await for (final comicEntity in root.list()) {
      if (comicEntity is! Directory) continue;
      final comicDir = comicEntity;
      final backups = <Directory>[];
      final staleTemps = <Directory>[];
      await for (final chapterEntity in comicDir.list()) {
        if (chapterEntity is! Directory) continue;
        // 正在下载或原子替换中的活跃工作目录绝不触碰，防止与 rescan 产生并发冲突。
        if (downloadService.isActiveWorkDir(chapterEntity.path)) continue;
        final name = p.basename(chapterEntity.path);
        if (!name.startsWith('.')) continue;
        if (name.contains('.bak_')) {
          backups.add(chapterEntity);
        } else if (name.contains('.tmp_')) {
          staleTemps.add(chapterEntity);
        }
      }
      // 同一章节若存在多份崩溃备份，按时间倒序优先恢复最新合法版本。
      backups.sort(_compareBackupNewestFirst);
      for (final backup in backups) {
        final backupName = p.basename(backup.path);
        final marker = backupName.lastIndexOf('.bak_');
        if (marker <= 1) {
          await backup.delete(recursive: true).catchError((Object _) => backup);
          continue;
        }
        final chapterName = backupName.substring(1, marker);
        if (chapterName.isEmpty ||
            chapterName == '.' ||
            chapterName == '..' ||
            chapterName.contains('/') ||
            chapterName.contains(r'\')) {
          await backup.delete(recursive: true).catchError((Object _) => backup);
          continue;
        }
        final formal = Directory(p.join(comicDir.path, chapterName));
        if (await formal.exists()) {
          // 正式目录已经存在，备份只可能是替换成功后尚未来得及清理的残留。
          await backup.delete(recursive: true).catchError((Object _) => backup);
          continue;
        }
        if (!await _isValidChapterDirectory(backup)) {
          await backup.delete(recursive: true).catchError((Object _) => backup);
          continue;
        }
        try {
          await backup.rename(formal.path);
        } catch (_) {
          // 另一个启动流程或安全软件可能暂时占用目录，保留备份等待下次恢复。
        }
      }
      // 顺手清理非活跃的孤儿暂存目录，避免上次强杀残留长期占用磁盘。
      for (final tempDir in staleTemps) {
        await tempDir.delete(recursive: true).catchError((Object _) => tempDir);
      }
    }
  }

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
        // 进程在「正式目录移到备份目录」之后被强杀时，启动必须先恢复有效备份，
        // 否则记录会指向不存在的正式目录，旧缓存也会长期占用磁盘。
        await _recoverChapterBackups(root);
        await for (final comicDir in root.list()) {
          if (comicDir is! Directory) continue;
          await for (final chapterDir in comicDir.list()) {
            if (chapterDir is! Directory) continue;
            final chapterBase = p.basename(chapterDir.path);
            // 跳过下载暂存或原子替换备份目录，避免中途崩溃或并发扫盘误录入残影。
            if (chapterBase.startsWith('.') &&
                (chapterBase.contains('.tmp_') ||
                    chapterBase.contains('.bak_'))) {
              continue;
            }
            final metaFile = File(p.join(chapterDir.path, 'meta.json'));
            if (!await metaFile.exists()) continue;
            try {
              final data = Map<String, dynamic>.from(
                  jsonDecode(await metaFile.readAsString()) as Map);
              final comicId = data['comicId']?.toString() ?? '';
              final chapterId = data['chapterId']?.toString() ?? '';
              if (comicId.isEmpty) continue;
              final id = '$comicId|$chapterId';
              final savedAt = DateTime.tryParse(
                      data['savedAt']?.toString() ?? '')
                  ?.millisecondsSinceEpoch ??
                  DateTime.now().millisecondsSinceEpoch;
              final scanned = ComicDownloadRecord(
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
              final existing = map[id];
              if (existing == null ||
                  existing.localDir == null ||
                  !await Directory(existing.localDir!).exists()) {
                map[id] = scanned;
              }
            } catch (_) {}
          }
        }
      } catch (_) {}
    }
    // 归档缓存（comic_cache.json）与本仓库对账：阅读器「缓存」走归档管线，
    // 下载页「已缓存」读这里，不对账的话用户看到「完成」却哪里都找不到内容。
    // 有效归档补成桥接记录（旧版本缓存过的条目不必重下）；zip 已失效的桥接
    // 记录移除，删除过的内容不留残影。
    try {
      final items =
          (await JsonStore().read('comic_cache.json'))['items'] as List? ??
              const [];
      final validArchives = <String>{};
      for (final item in items) {
        if (item is! Map) continue;
        final entry = Map<String, dynamic>.from(item);
        final id = entry['id']?.toString() ?? '';
        final archive = entry['archivePath']?.toString() ?? '';
        if (id.isEmpty || archive.isEmpty) continue;
        final file = File(archive);
        // 22 字节是空 zip 壳（只有结束目录记录）：假成功留下的残骸，不算内容。
        if (!await file.exists() || await file.length() <= 22) continue;
        validArchives.add(id);
        final recordId = '$id|archive';
        final existing = map[recordId];
        final now = DateTime.now().millisecondsSinceEpoch;
        final pageCount = (entry['pageCount'] as num?)?.toInt() ?? 0;
        map[recordId] = ComicDownloadRecord(
          id: recordId,
          comicId: id,
          title: entry['title']?.toString() ?? id,
          chapterTitle: '整本缓存',
          coverUrl: entry['coverUrl']?.toString() ?? '',
          status: DownloadStatus.completed,
          progress: 1,
          savedCount: pageCount,
          pageCount: pageCount,
          archivePath: archive,
          createdAt: existing?.createdAt ?? now,
          updatedAt: existing?.updatedAt ?? now,
        );
      }
      map.removeWhere((_, record) =>
          record.archivePath != null && !validArchives.contains(record.comicId));
    } catch (_) {}
    // 上次运行没跑完的任务不会自己续上：原样留着就是一条永远「下载中」的
    // 僵尸。如实改成失败并保留已下页数，下载页留下原因和重试入口。
    for (final record in map.values.toList(growable: false)) {
      if (record.status != DownloadStatus.downloading &&
          record.status != DownloadStatus.queued) {
        continue;
      }
      map[record.id] = record.copyWith(
        status: DownloadStatus.failed,
        error: '应用关闭时缓存被中断',
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      );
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

  /// 整本归档缓存开始时登记：「下载中」页签读的就是这里。
  ///
  /// 不登记的话归档缓存在下载页里全程隐身 —— 触发后去看是空态，
  /// 失败了也不留痕。原图地址一并存进记录，失败后靠它重试。
  Future<String> startArchive(ComicDetail comic) async {
    await load();
    final id = ComicDownloadRecord.archiveRecordId(comic.id);
    if (_activeArchives.contains(id)) {
      throw StateError('这本漫画正在缓存中');
    }
    _activeArchives.add(id);
    final existing = _records.where((item) => item.id == id).firstOrNull;
    final now = DateTime.now().millisecondsSinceEpoch;
    // 页数以实际图数为准：进度分母要和下载循环一致。
    final pageCount = comic.imageUrls.length;
    _upsert(ComicDownloadRecord(
      id: id,
      comicId: comic.id,
      title: comic.title,
      chapterTitle: '整本缓存',
      coverUrl: comic.coverUrl,
      imageUrls: comic.imageUrls,
      status: DownloadStatus.downloading,
      progress: 0,
      savedCount: 0,
      pageCount: pageCount,
      createdAt: existing?.createdAt ?? now,
      updatedAt: now,
    ));
    await _save();
    return id;
  }

  /// 归档缓存完成后的桥接入口：ComicCacheController.cache 成功时调这里，
  /// 「已缓存」列表随即出现整本条目。load 的对账兜底重启后的同一份事实。
  Future<void> registerArchive({
    required String comicId,
    required String title,
    required String coverUrl,
    required String archivePath,
    required int pageCount,
  }) async {
    await load();
    final id = ComicDownloadRecord.archiveRecordId(comicId);
    _activeArchives.remove(id);
    final existing = _records.where((item) => item.id == id).firstOrNull;
    final now = DateTime.now().millisecondsSinceEpoch;
    _upsert(ComicDownloadRecord(
      id: id,
      comicId: comicId,
      title: title,
      chapterTitle: '整本缓存',
      coverUrl: coverUrl,
      imageUrls: existing?.imageUrls ?? const [],
      status: DownloadStatus.completed,
      progress: 1,
      savedCount: pageCount,
      pageCount: pageCount,
      archivePath: archivePath,
      createdAt: existing?.createdAt ?? now,
      updatedAt: now,
    ));
    await _save();
  }

  Future<void> fail(String id, String error) async {
    final record = _records.where((item) => item.id == id).firstOrNull;
    if (record == null) return;
    _activeArchives.remove(id);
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
    _activeArchives.remove(id);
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
    final archive = record.archivePath;
    if (archive != null && archive.isNotEmpty) {
      // 归档条目删的是 zip 文件；comic_cache.json 那一份由调用方走
      // ComicCacheController.delete 级联过来，这里只清记录与磁盘。
      try {
        final file = File(archive);
        if (await file.exists()) await file.delete();
      } catch (_) {
        return;
      }
    } else {
      final dir = record.localDir;
      if (dir != null && dir.isNotEmpty) {
        try {
          final directory = Directory(dir);
          if (await directory.exists()) await directory.delete(recursive: true);
        } catch (_) {
          return;
        }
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
