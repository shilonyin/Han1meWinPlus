import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../../core/platform_paths.dart';
import '../../domain/models/comic.dart';
import '../remote/han1me_http_client.dart';
import 'json_store.dart';

/// 阅读进度分两份：progress 按漫画聚合供书架展示，chapterProgress 按
/// 「漫画 id:章节 id」精确恢复，切章节时不会把上一章的页码带过来。
/// 旧配置没有 chapterProgress，读取时退回 progress 兼容。
class ComicReaderState {
  const ComicReaderState({
    this.mode = 0,
    this.background = 'black',
    this.progress = const {},
    this.chapterProgress = const {},
    this.overrides = const {},
    this.pageEffect = 0,
    this.doubleSpread = false,
    this.prefetchCount = 3,
    this.tapTurn = true,
    this.swipeTurn = true,
    this.showStatusBar = true,
    this.pagePadding = 16,
    this.spreadGap = 10,
    this.turnLevel = 1,
  });
  final int mode;
  final String background;
  final Map<String, int> progress;
  final Map<String, int> chapterProgress;

  /// 每本漫画单独记住翻页模式与底色，不被别的书改掉（Cmbok 的 reader_override）。
  final Map<String, Map<String, dynamic>> overrides;

  /// 翻页动效：0 右左 / 1 左右 / 2 消散 / 3 无动画 / 4 仿真卷曲。
  final int pageEffect;

  /// 双页模式是独立开关，不占用阅读模式档位（Cmbok 的「双页模式」）。
  final bool doubleSpread;

  /// 相邻页预加载数量。
  final int prefetchCount;
  final bool tapTurn;
  final bool swipeTurn;
  final bool showStatusBar;
  final double pagePadding;
  final double spreadGap;
  final int turnLevel;
  Map<String, dynamic> toJson() => {
        'mode': mode,
        'background': background,
        'progress': progress,
        'chapterProgress': chapterProgress,
        'overrides': overrides,
        'pageEffect': pageEffect,
        'doubleSpread': doubleSpread,
        'prefetchCount': prefetchCount,
        'tapTurn': tapTurn,
        'swipeTurn': swipeTurn,
        'showStatusBar': showStatusBar,
        'pagePadding': pagePadding,
        'spreadGap': spreadGap,
        'turnLevel': turnLevel,
      };
  factory ComicReaderState.fromJson(Map<String, dynamic> json) => ComicReaderState(
        mode: ((json['mode'] as int? ?? 0).clamp(0, 6)),
        background: json['background'] as String? ?? 'black',
        progress: _intMap(json['progress']),
        chapterProgress: _intMap(json['chapterProgress']),
        overrides: (json['overrides'] as Map? ?? const {}).map(
          (key, value) => MapEntry('$key', value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{}),
        ),
        pageEffect: ((json['pageEffect'] as int? ?? 0).clamp(0, 4)),
        doubleSpread: json['doubleSpread'] as bool? ?? false,
        prefetchCount: ((json['prefetchCount'] as int? ?? 3).clamp(1, 20)),
        tapTurn: json['tapTurn'] as bool? ?? true,
        swipeTurn: json['swipeTurn'] as bool? ?? true,
        showStatusBar: json['showStatusBar'] as bool? ?? true,
        pagePadding: (json['pagePadding'] as num? ?? 16).toDouble(),
        spreadGap: (json['spreadGap'] as num? ?? 10).toDouble(),
        turnLevel: ((json['turnLevel'] as int? ?? 1).clamp(0, 2)),
      );
  static Map<String, int> _intMap(Object? value) =>
      (value as Map? ?? const {}).map((key, value) => MapEntry('$key', value as int? ?? 0));
}

class ComicReaderStore {
  final _store = JsonStore();
  Future<ComicReaderState> load() async => ComicReaderState.fromJson(await _store.read('comic_reader.json'));
  Future<void> save(ComicReaderState state) => _store.write('comic_reader.json', state.toJson());
}

/// 章节目录快照：章节接口失败时仍能显示目录，也避免每次进详情都拉 100 章。
class ComicChapterCache {
  final _store = JsonStore();
  static const _file = 'comic_chapter_snapshot.json';

  Future<List<ComicChapter>?> read(String id) async {
    final data = await _store.read(_file);
    final entry = data[id] as Map?;
    if (entry == null) return null;
    return (entry['chapters'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => ComicChapter.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  Future<void> write(String id, List<ComicChapter> chapters) async {
    final data = await _store.read(_file);
    data[id] = {
      'fetchedAt': DateTime.now().millisecondsSinceEpoch,
      'chapters': chapters.map((chapter) => chapter.toJson()).toList(),
    };
    await _store.write(_file, data);
  }
}

class ComicLibraryState {
  const ComicLibraryState({this.watchLater = const [], this.favorites = const []});
  final List<ComicCard> watchLater;
  final List<ComicCard> favorites;
  Map<String, dynamic> toJson() => {'watchLater': watchLater.map((item) => item.toJson()).toList(), 'favorites': favorites.map((item) => item.toJson()).toList()};
  factory ComicLibraryState.fromJson(Map<String, dynamic> json) => ComicLibraryState(watchLater: _cards(json['watchLater']), favorites: _cards(json['favorites']));
  static List<ComicCard> _cards(Object? value) => (value as List? ?? const []).whereType<Map>().map((item) => ComicCard.fromJson(Map<String, dynamic>.from(item))).toList();
}

final comicLibraryProvider = AsyncNotifierProvider<ComicLibraryController, ComicLibraryState>(ComicLibraryController.new);

class ComicLibraryController extends AsyncNotifier<ComicLibraryState> {
  final _store = JsonStore();
  @override Future<ComicLibraryState> build() async => ComicLibraryState.fromJson(await _store.read('comic_library.json'));
  Future<void> setWatchLater(ComicCard comic, bool enabled) => _set(comic, enabled, watchLater: true);
  Future<void> setFavorite(ComicCard comic, bool enabled) => _set(comic, enabled, watchLater: false);
  Future<void> _set(ComicCard comic, bool enabled, {required bool watchLater}) async {
    final current = state.value ?? const ComicLibraryState();
    final items = (watchLater ? current.watchLater : current.favorites).where((item) => item.id != comic.id).toList();
    if (enabled) items.insert(0, comic);
    final next = watchLater ? ComicLibraryState(watchLater: items, favorites: current.favorites) : ComicLibraryState(watchLater: current.watchLater, favorites: items);
    state = AsyncData(next);
    await _store.write('comic_library.json', next.toJson());
  }
}

class ComicCacheEntry {
  const ComicCacheEntry({required this.id, required this.title, required this.coverUrl, required this.archivePath, required this.pageCount, required this.category});
  final String id;
  final String title;
  final String coverUrl;
  final String archivePath;
  final int pageCount;
  final String category;
  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'coverUrl': coverUrl, 'archivePath': archivePath, 'pageCount': pageCount, 'category': category};
  factory ComicCacheEntry.fromJson(Map<String, dynamic> json) => ComicCacheEntry(id: json['id'] as String? ?? '', title: json['title'] as String? ?? '', coverUrl: json['coverUrl'] as String? ?? '', archivePath: json['archivePath'] as String? ?? '${json['directory'] ?? ''}.zip', pageCount: json['pageCount'] as int? ?? 0, category: json['category'] as String? ?? defaultComicCategory);
}

const defaultComicCategory = '默认';

final comicCacheProvider = AsyncNotifierProvider<ComicCacheController, List<ComicCacheEntry>>(ComicCacheController.new);

class ComicCacheController extends AsyncNotifier<List<ComicCacheEntry>> {
  final _store = JsonStore();
  static const _categoriesKey = 'comic_cache_categories.json';
  @override Future<List<ComicCacheEntry>> build() async => ((await _store.read('comic_cache.json'))['items'] as List? ?? const []).whereType<Map>().map((item) => ComicCacheEntry.fromJson(Map<String, dynamic>.from(item))).toList();
  Future<void> cache(ComicDetail detail, {String category = defaultComicCategory}) async {
    final storage = await appStorageDirectory();
    final rootDirectory = Directory(path.join(storage.path, 'Comic'));
    await rootDirectory.create(recursive: true);
    final directory = Directory(path.join(rootDirectory.path, '.${detail.id}'));
    final archiveFile = File(path.join(rootDirectory.path, '${detail.id}.zip'));
    final temporaryArchive = File('${archiveFile.path}.part');
    if (await temporaryArchive.exists()) await temporaryArchive.delete();
    if (await directory.exists()) await directory.delete(recursive: true);
    await directory.create(recursive: true);
    try {
      for (var index = 0; index < detail.imageUrls.length; index++) {
        final output = File(path.join(directory.path, '${index + 1}.image'));
        await _downloadImage(detail.imageUrls[index], output);
      }
    } catch (_) {
      if (await directory.exists()) await directory.delete(recursive: true);
      rethrow;
    }
    final encoder = ZipFileEncoder();
    encoder.create(temporaryArchive.path);
    await encoder.addDirectory(directory, includeDirName: false);
    await encoder.close();
    if (!await temporaryArchive.exists() || await temporaryArchive.length() == 0) throw StateError('Comic archive was not created');
    if (await archiveFile.exists()) await archiveFile.delete();
    await temporaryArchive.rename(archiveFile.path);
    await directory.delete(recursive: true);
    final entry = ComicCacheEntry(id: detail.id, title: detail.title, coverUrl: detail.coverUrl, archivePath: archiveFile.path, pageCount: detail.pageCount, category: category);
    final next = [entry, ...?state.value?.where((item) => item.id != detail.id)];
    state = AsyncData(next);
    await _store.write('comic_cache.json', {'items': next.map((item) => item.toJson()).toList()});
  }

  Future<void> _downloadImage(String url, File output) async {
    Object? lastError;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        await Han1meHttpClient().download(url, output.path);
        if (await output.length() > 0) return;
      } catch (error) {
        lastError = error;
        if (await output.exists()) await output.delete();
        await Future<void>.delayed(Duration(milliseconds: 500 * (attempt + 1)));
      }
    }
    throw StateError('Unable to download comic image: $lastError');
  }

  Future<List<String>> categories() async {
    final saved = (await _store.read(_categoriesKey))['items'] as List? ?? const [];
    return {defaultComicCategory, ...saved.whereType<String>()}.toList();
  }

  Future<void> addCategory(String category) async {
    final value = category.trim();
    if (value.isEmpty || value == defaultComicCategory) return;
    final currentCategories = await categories();
    if (currentCategories.contains(value)) return;
    await _store.write(_categoriesKey, {'items': [...currentCategories.where((item) => item != defaultComicCategory), value]});
  }

  Future<void> deleteCategory(String category) async {
    if (category == defaultComicCategory) return;
    final current = state.value ?? const [];
    final next = current.map((entry) => entry.category == category ? ComicCacheEntry(id: entry.id, title: entry.title, coverUrl: entry.coverUrl, archivePath: entry.archivePath, pageCount: entry.pageCount, category: defaultComicCategory) : entry).toList();
    state = AsyncData(next);
    await _store.write('comic_cache.json', {'items': next.map((item) => item.toJson()).toList()});
    final currentCategories = await categories();
    await _store.write(_categoriesKey, {'items': currentCategories.where((item) => item != defaultComicCategory && item != category).toList()});
  }
  Future<void> delete(ComicCacheEntry entry) async {
    final archive = File(entry.archivePath);
    if (await archive.exists()) await archive.delete();
    final next = (state.value ?? const []).where((item) => item.id != entry.id).toList();
    state = AsyncData(next);
    await _store.write('comic_cache.json', {'items': next.map((item) => item.toJson()).toList()});
  }

  Future<List<String>> extract(ComicCacheEntry entry) async {
    final root = await getTemporaryDirectory();
    final directory = Directory(path.join(root.path, 'comic_reader', entry.id));
    if (!await directory.exists() || (await directory.list().length) < entry.pageCount) {
      if (await directory.exists()) await directory.delete(recursive: true);
      await directory.create(recursive: true);
      final archive = ZipDecoder().decodeBytes(await File(entry.archivePath).readAsBytes());
      extractArchiveToDisk(archive, directory.path);
    }
    return List.generate(entry.pageCount, (index) => path.join(directory.path, '${index + 1}.image'));
  }
}
