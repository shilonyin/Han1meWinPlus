import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../../core/platform_paths.dart';
import '../../domain/models/comic.dart';
import '../remote/han1me_http_client.dart';
import 'comic_download_repository.dart';
import 'json_store.dart';

/// 阅读进度分两份：progress 按漫画聚合供书架展示，chapterProgress 按
/// 「漫画 id:章节 id」精确恢复，切章节时不会把上一章的页码带过来。
/// 旧配置没有 chapterProgress，读取时退回 progress 兼容。
/// history 是最近阅读快照（哪本书、哪一章、第几页、什么时候），
/// 与 progress 的分工：progress 只回答「读到第几页」，history 还回答「最近读的是哪本」，
/// 并且自带标题与封面，换源或下架后历史区仍显示当时读的内容。
class ComicReaderState {
  const ComicReaderState({
    this.mode = 0,
    this.background = 'black',
    this.progress = const {},
    this.chapterProgress = const {},
    this.history = const [],
    this.overrides = const {},
    this.pageEffect = 0,
    this.doubleSpread = false,
    this.prefetchCount = 3,
    this.tapTurn = true,
    this.swipeTurn = true,
    this.showStatusBar = true,
    this.showToolbar = true,
    this.rightToLeft = false,
    this.pagePadding = 16,
    this.spreadGap = 10,
    // 页眉 / 页脚边距（左右+上下各一组，参考实现 的「页眉 / 页脚」）。
    this.headerLeft = 16,
    this.headerRight = 16,
    this.headerTop = 8,
    this.footerLeft = 16,
    this.footerRight = 16,
    this.footerBottom = 4,
    this.turnLevel = 1,
    this.inkScreen = false,
    this.reverseTap = false,
    this.volumeKeyTurn = false,
    this.singleHand = false,
    this.tapZones = const [1, 2, 3, 1, 2, 3, 1, 2, 3],
    this.keepScreenOn = false,
    this.trimEdges = false,
    this.stripWidthPercent = 65,
  });
  final int mode;
  final String background;
  final Map<String, int> progress;
  final Map<String, int> chapterProgress;

  /// 最近阅读，最新的在前，同一本书只留一条，最多 [ComicHistoryEntry.maxCount] 条。
  final List<ComicHistoryEntry> history;

  /// 每本漫画单独记住翻页模式与底色，不被别的书改掉（参考实现 的 reader_override）。
  final Map<String, Map<String, dynamic>> overrides;

  /// 翻页动效：0 右左 / 1 左右 / 2 消散 / 3 无动画 / 4 仿真卷曲。
  final int pageEffect;

  /// 双页模式是独立开关，不占用阅读模式档位（参考实现 的「双页模式」）。
  final bool doubleSpread;

  /// 相邻页预加载数量。
  final int prefetchCount;
  final bool tapTurn;
  final bool swipeTurn;
  final bool showStatusBar;
  final bool showToolbar;
  final bool rightToLeft;
  final double pagePadding;
  final double spreadGap;
  final double headerLeft;
  final double headerRight;
  final double headerTop;
  final double footerLeft;
  final double footerRight;
  final double footerBottom;
  final int turnLevel;

  /// 漫画墨水屏模式：灰度 + 柔和，缓解纯白刺眼。
  final bool inkScreen;

  /// 反向点击：左右三分区的行为对调。
  final bool reverseTap;

  /// 音量键翻页（下=下一页，上=上一页）。
  final bool volumeKeyTurn;

  /// 单手模式：屏幕左右点击都是下一页。
  final bool singleHand;

  /// 点击区域九宫格（行优先 3×3）：0=无操作 1=上一页 2=菜单 3=下一页。
  final List<int> tapZones;

  /// 屏幕常亮（阅读时阻止息屏）。
  final bool keepScreenOn;

  /// 自动去白边：裁掉页面四周的白边并铺满。
  final bool trimEdges;

  /// 条漫/拼页模式在桌面宽屏下的居中宽度百分比（40–100，默认 65%）。
  final int stripWidthPercent;
  Map<String, dynamic> toJson() => {
        'mode': mode,
        'background': background,
        'progress': progress,
        'chapterProgress': chapterProgress,
        'history': history.map((item) => item.toJson()).toList(),
        'overrides': overrides,
        'pageEffect': pageEffect,
        'doubleSpread': doubleSpread,
        'prefetchCount': prefetchCount,
        'tapTurn': tapTurn,
        'swipeTurn': swipeTurn,
        'showStatusBar': showStatusBar,
        'showToolbar': showToolbar,
        'rightToLeft': rightToLeft,
        'pagePadding': pagePadding,
        'spreadGap': spreadGap,
        'headerLeft': headerLeft,
        'headerRight': headerRight,
        'headerTop': headerTop,
        'footerLeft': footerLeft,
        'footerRight': footerRight,
        'footerBottom': footerBottom,
        'turnLevel': turnLevel,
        'inkScreen': inkScreen,
        'reverseTap': reverseTap,
        'volumeKeyTurn': volumeKeyTurn,
        'singleHand': singleHand,
        'tapZones': tapZones,
        'keepScreenOn': keepScreenOn,
        'trimEdges': trimEdges,
        'stripWidthPercent': stripWidthPercent,
      };
  factory ComicReaderState.fromJson(Map<String, dynamic> json) => ComicReaderState(
        mode: ((json['mode'] as int? ?? 0).clamp(0, 6)),
        background: json['background'] as String? ?? 'black',
        progress: _intMap(json['progress']),
        chapterProgress: _intMap(json['chapterProgress']),
        history: (json['history'] as List? ?? const []).whereType<Map>().map((item) => ComicHistoryEntry.fromJson(Map<String, dynamic>.from(item))).toList(),
        overrides: (json['overrides'] as Map? ?? const {}).map(
          (key, value) => MapEntry('$key', value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{}),
        ),
        pageEffect: ((json['pageEffect'] as int? ?? 0).clamp(0, 4)),
        doubleSpread: json['doubleSpread'] as bool? ?? false,
        prefetchCount: ((json['prefetchCount'] as int? ?? 3).clamp(1, 20)),
        tapTurn: json['tapTurn'] as bool? ?? true,
        swipeTurn: json['swipeTurn'] as bool? ?? true,
        showStatusBar: json['showStatusBar'] as bool? ?? true,
        showToolbar: json['showToolbar'] as bool? ?? true,
        rightToLeft: json['rightToLeft'] as bool? ?? json['pageEffect'] == 1,
        pagePadding: (json['pagePadding'] as num? ?? 16).toDouble(),
        spreadGap: (json['spreadGap'] as num? ?? 10).toDouble(),
        headerLeft: (json['headerLeft'] as num? ?? 16).toDouble(),
        headerRight: (json['headerRight'] as num? ?? 16).toDouble(),
        headerTop: (json['headerTop'] as num? ?? 8).toDouble(),
        footerLeft: (json['footerLeft'] as num? ?? 16).toDouble(),
        footerRight: (json['footerRight'] as num? ?? 16).toDouble(),
        footerBottom: (json['footerBottom'] as num? ?? 4).toDouble(),
        turnLevel: ((json['turnLevel'] as int? ?? 1).clamp(0, 2)),
        inkScreen: json['inkScreen'] as bool? ?? false,
        reverseTap: json['reverseTap'] as bool? ?? false,
        volumeKeyTurn: json['volumeKeyTurn'] as bool? ?? false,
        singleHand: json['singleHand'] as bool? ?? false,
        tapZones: ((json['tapZones'] as List?) ?? const [1, 2, 3, 1, 2, 3, 1, 2, 3])
            .whereType<num>()
            .map((value) => value.toInt().clamp(0, 3))
            .toList(growable: false),
        keepScreenOn: json['keepScreenOn'] as bool? ?? false,
        trimEdges: json['trimEdges'] as bool? ?? false,
        stripWidthPercent: ((json['stripWidthPercent'] as num?)?.round() ?? 65)
            .clamp(40, 100),
      );
  static Map<String, int> _intMap(Object? value) =>
      (value as Map? ?? const {}).map((key, value) => MapEntry('$key', value as int? ?? 0));
}

class ComicReaderStore {
  ComicReaderStore({Directory? directory}) : _store = JsonStore(directory: directory);

  final JsonStore _store;
  ComicReaderState? _pendingState;
  Timer? _flushTimer;

  Future<ComicReaderState> load() async {
    final pending = _pendingState;
    if (pending != null) return pending;
    return ComicReaderState.fromJson(await _store.read('comic_reader.json'));
  }

  Future<void> save(ComicReaderState state) async {
    _flushTimer?.cancel();
    _flushTimer = null;
    _pendingState = null;
    await _store.write('comic_reader.json', state.toJson());
  }

  /// 防抖写盘：高频翻页与条漫滚动时只在内存更新快照，静默 [delay] 后批量落盘。
  void saveDeferred(
    ComicReaderState state, {
    Duration delay = const Duration(seconds: 2),
  }) {
    _pendingState = state;
    _flushTimer?.cancel();
    _flushTimer = Timer(delay, () {
      unawaited(flush());
    });
  }

  /// 立即将防抖队列中的最新阅读进度落盘，并清理定时器。
  Future<void> flush() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    final pending = _pendingState;
    if (pending == null) return;
    _pendingState = null;
    await _store.write('comic_reader.json', pending.toJson());
  }

  /// 清空阅读历史，连带清掉按漫画 / 按章节的阅读进度；阅读设置原样保留。
  ///
  /// 进度必须一起清：历史区会把「只有旧进度、没有历史快照」的书回退成一条记录，
  /// 只删 history 的话刷新后同一条又冒出来，看起来就是「清空没反应」。
  /// [ComicReaderState] 没有 copyWith（字段三十多个），这里在 json 层面改键再写回，
  /// 比手抄一份全部字段稳妥，少抄一个字段就把用户的阅读设置清空了。
  Future<void> clearHistory() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    _pendingState = null;
    final current = await load();
    await _store.write('comic_reader.json', {
      ...current.toJson(),
      'history': <Object>[],
      'progress': <String, int>{},
      'chapterProgress': <String, int>{},
    });
  }
}

/// 一条阅读历史快照。
class ComicHistoryEntry {
  const ComicHistoryEntry({required this.id, required this.title, required this.coverUrl, required this.page, required this.pageCount, required this.at, this.chapterId, this.chapterTitle = ''});

  /// 保留上限：历史区只横向排最近几本，存几十条既占文件也没有入口能看到。
  static const maxCount = 24;

  final String id;
  final String title;
  final String coverUrl;

  /// 0 起的页码，与 [ComicReaderState.progress] 同一口径。
  final int page;
  final int pageCount;
  final String? chapterId;
  final String chapterTitle;

  /// 最近一次阅读的毫秒时间戳。
  final int at;
  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'coverUrl': coverUrl, 'page': page, 'pageCount': pageCount, 'chapterId': chapterId, 'chapterTitle': chapterTitle, 'at': at};
  factory ComicHistoryEntry.fromJson(Map<String, dynamic> json) => ComicHistoryEntry(id: json['id'] as String? ?? '', title: json['title'] as String? ?? '', coverUrl: json['coverUrl'] as String? ?? '', page: json['page'] as int? ?? 0, pageCount: json['pageCount'] as int? ?? 0, chapterId: json['chapterId'] as String?, chapterTitle: json['chapterTitle'] as String? ?? '', at: json['at'] as int? ?? 0);

  /// 把一条记录顶到最前：同一本书只留最新的一条，超出上限的截掉。
  static List<ComicHistoryEntry> touch(List<ComicHistoryEntry> history, ComicHistoryEntry entry) => [entry, ...history.where((item) => item.id != entry.id)].take(maxCount).toList();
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
  const ComicCacheEntry({
    required this.id,
    required this.title,
    required this.coverUrl,
    required this.archivePath,
    required this.pageCount,
    required this.category,
    this.coverPath,
    this.chapterId,
  });
  final String id;
  final String title;
  final String coverUrl;
  final String archivePath;
  final int pageCount;
  final String category;

  /// 本地封面图（缓存时一并落盘）。为空则回退 [coverUrl] 走网络。
  ///
  /// 已缓存的漫画必须能离线看到自己长什么样：封面只在网络上，断网或源站挂了
  /// 就只剩一个空书本图标，看起来像「没下载成功」。
  final String? coverPath;

  /// 归档对应的章节 id：多章节漫画只归档了某一章时，据此防打开其它章节串读。
  final String? chapterId;

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'coverUrl': coverUrl,
    'archivePath': archivePath,
    'pageCount': pageCount,
    'category': category,
    'coverPath': coverPath,
    if (chapterId != null) 'chapterId': chapterId,
  };

  factory ComicCacheEntry.fromJson(Map<String, dynamic> json) => ComicCacheEntry(
    id: json['id'] as String? ?? '',
    title: json['title'] as String? ?? '',
    coverUrl: json['coverUrl'] as String? ?? '',
    archivePath: json['archivePath'] as String? ?? '${json['directory'] ?? ''}.zip',
    pageCount: json['pageCount'] as int? ?? 0,
    category: json['category'] as String? ?? defaultComicCategory,
    coverPath: json['coverPath'] as String?,
    chapterId: json['chapterId'] as String?,
  );
}

/// Windows 保留设备名（忽略大小写，含带扩展名形式如 `CON.txt`）。
final _windowsReservedDeviceName = RegExp(
  r'^(?:con|prn|aux|nul|com[1-9]|lpt[1-9])(?:\.|$)',
  caseSensitive: false,
);

/// 非法 Windows 路径字符与控制字符。
final _unsafePathChars = RegExp(r'[\\/:*?"<>|\x00-\x1F]');

/// 统一的漫画归档/封面/临时目录安全文件名映射。
///
/// - 若 [comicId] 本身已是合法的短安全名称（兼容旧版 `Comic/<id>.zip` / `<id>.cover.jpg`），
///   原样返回，保证老缓存零迁移直读；
/// - 只要包含非法路径字符、首尾点/空白、超长、空串或命中 Windows 保留设备名，
///   则清洗并追加基于原始 [comicId] 的 SHA-256 前 8 位稳定短哈希，彻底避免不同 ID 碰撞（如 `a/b` 与 `a\b`）。
String comicSafeBasename(String comicId) {
  final alreadySafe =
      comicId.isNotEmpty &&
      comicId.length <= 96 &&
      !_unsafePathChars.hasMatch(comicId) &&
      !comicId.startsWith('.') &&
      !comicId.endsWith('.') &&
      comicId.trim() == comicId &&
      !_windowsReservedDeviceName.hasMatch(comicId);
  if (alreadySafe) return comicId;

  final hash8 = sha256.convert(utf8.encode(comicId)).toString().substring(0, 8);
  var sanitized = comicId
      .replaceAll(_unsafePathChars, '_')
      .replaceAll(RegExp(r'^[.\s]+|[.\s]+$'), '');
  if (sanitized.isEmpty) {
    return 'comic_$hash8';
  }
  if (_windowsReservedDeviceName.hasMatch(sanitized)) {
    sanitized = '_$sanitized';
  }
  if (sanitized.length > 80) {
    sanitized = sanitized.substring(0, 80);
  }
  return '${sanitized}_$hash8';
}

/// 一本书的本地封面文件：`<数据目录>/Comic/<安全id>.cover.jpg`。
///
/// 与归档写入共用 [comicSafeBasename]，保证写入、读取、补抽和删除始终指向同一文件；
/// 纯安全旧 ID 原样映射，兼容历史版本数据。
Future<File> comicCoverFile(String comicId) async {
  final storage = await appStorageDirectory();
  final safeId = comicSafeBasename(comicId);
  return File(path.join(storage.path, 'Comic', '$safeId.cover.jpg'));
}

const defaultComicCategory = '默认';

/// 失败原因给用户看：StateError 带着人话，别把「Bad state:」前缀也端上去。
String describeError(Object error) =>
    error is StateError ? error.message : error.toString();

final comicCacheProvider = AsyncNotifierProvider<ComicCacheController, List<ComicCacheEntry>>(ComicCacheController.new);

class ComicCacheController extends AsyncNotifier<List<ComicCacheEntry>> {
  final _store = JsonStore();
  static const _categoriesKey = 'comic_cache_categories.json';
  @override Future<List<ComicCacheEntry>> build() async => ((await _store.read('comic_cache.json'))['items'] as List? ?? const []).whereType<Map>().map((item) => ComicCacheEntry.fromJson(Map<String, dynamic>.from(item))).toList();
  /// 整本缓存。全程向下载页登记：进行中带进度，失败留下记录与原因。
  ///
  /// [recordId]：调用方已经替这本漫画登记过（详情页为了取图失败也能留痕）
  /// 时把它那条记录的 id 传进来，这里复用；留空则自己登记，同一本正在
  /// 缓存中会直接拒绝，不会两个流程写同一个暂存目录。
  Future<void> cache(ComicDetail detail,
      {String category = defaultComicCategory, String? recordId}) async {
    // 空图必须报错：参考实现 详情不带分页图，调用方忘了先取图时，这里曾照样
    // 产出 22 字节的空 zip 并登记条目、弹「完成」——用户看到完成，归档里一页都没有。
    if (detail.imageUrls.isEmpty) {
      throw StateError('这个章节没有图片');
    }
    final store = ComicDownloadStore.instance;
    final id = recordId ?? await store.startArchive(detail);
    try {
      await _cacheIntoArchive(detail, category, id);
    } catch (error) {
      // 下载页要能看到失败原因，而不是只剩一条一闪而过的 SnackBar。
      await store.fail(id, describeError(error));
      rethrow;
    }
  }

  /// 重试失败的整本缓存：原图地址存在记录里，直接回到归档管线。
  Future<void> retryArchive(ComicDownloadRecord record) async {
    final urls = record.imageUrls;
    if (urls.isEmpty) {
      throw StateError('缺少原图地址，请回到详情页重新缓存');
    }
    await cache(ComicDetail(
      id: record.comicId,
      title: record.title,
      coverUrl: record.coverUrl,
      pageCount: urls.length,
      tags: const [],
      imageUrls: urls,
    ));
  }

  Future<void> _cacheIntoArchive(
      ComicDetail detail, String category, String recordId) async {
    final total = detail.imageUrls.length;
    final storage = await appStorageDirectory();
    final rootDirectory = Directory(path.join(storage.path, 'Comic'));
    await rootDirectory.create(recursive: true);
    final safeId = comicSafeBasename(detail.id);
    final directory = Directory(path.join(rootDirectory.path, '.$safeId'));
    final archiveFile = File(path.join(rootDirectory.path, '$safeId.zip'));
    final temporaryArchive = File('${archiveFile.path}.part');
    if (await temporaryArchive.exists()) await temporaryArchive.delete();
    if (await directory.exists()) await directory.delete(recursive: true);
    await directory.create(recursive: true);
    try {
      // 4 页以上常规漫画启用 5 路并发拉图，大幅缩短整本缓存耗时；极小样本顺序拉取。
      final concurrency = total <= 3 ? 1 : 5;
      var nextIndex = 0;
      var completed = 0;
      Object? failure;
      StackTrace? failureTrace;

      Future<void> worker() async {
        while (failure == null) {
          final index = nextIndex;
          if (index >= detail.imageUrls.length) return;
          nextIndex++;
          final output = File(path.join(directory.path, '${index + 1}.image'));
          try {
            await _downloadImage(detail.imageUrls[index], output);
          } catch (error, stackTrace) {
            failure ??= error;
            failureTrace ??= stackTrace;
            return;
          }
          completed++;
          // 单调递增回写进度：下载页「下载中」卡片的进度条读的就是这条记录。
          await ComicDownloadStore.instance.progress(recordId, completed, total);
        }
      }

      final workers = concurrency < total ? concurrency : total;
      await Future.wait(List<Future<void>>.generate(workers, (_) => worker()));
      if (failure != null) {
        Error.throwWithStackTrace(failure!, failureTrace ?? StackTrace.current);
      }
      // 空 zip 壳有 22 字节，能溜过下面的「length > 0」检查：
      // 按暂存目录的实际文件数核一遍页数，缺页就不许打包登记。
      final staged = await directory.list().where((entity) => entity is File).length;
      if (staged != detail.imageUrls.length) {
        throw StateError('归档页数不全：$staged / ${detail.imageUrls.length}');
      }
      // 在独立 Isolate 中使用 STORE 无压缩打包：漫画页本身已是 JPG/PNG/WebP，
      // DEFLATE 既压不动又会阻塞主线程数秒，切到 STORE 后毫秒级完成且零掉帧。
      await _packComicArchive(directory.path, temporaryArchive.path);
      if (!await temporaryArchive.exists() || await temporaryArchive.length() == 0) {
        throw StateError('Comic archive was not created');
      }
      if (await archiveFile.exists()) await archiveFile.delete();
      await temporaryArchive.rename(archiveFile.path);
      await directory.delete(recursive: true);
    } catch (_) {
      if (await temporaryArchive.exists()) {
        await temporaryArchive.delete().catchError((Object _) => temporaryArchive);
      }
      if (await directory.exists()) {
        await directory.delete(recursive: true).catchError((Object _) => directory);
      }
      rethrow;
    }
    // 封面一并落盘：已缓存的漫画必须能离线看到自己长什么样。
    // 封面是次要资源，下载失败只留空（卡片回退网络图），不能让整本缓存失败。
    final coverFile = File(path.join(rootDirectory.path, '$safeId.cover.jpg'));
    if (detail.coverUrl.isNotEmpty) {
      try {
        if (await coverFile.exists()) await coverFile.delete();
        await _downloadImage(detail.coverUrl, coverFile);
      } catch (_) {
        if (await coverFile.exists()) await coverFile.delete();
      }
    }
    final entry = ComicCacheEntry(
      id: detail.id,
      title: detail.title,
      coverUrl: detail.coverUrl,
      archivePath: archiveFile.path,
      pageCount: detail.pageCount,
      category: category,
      coverPath: await coverFile.exists() ? coverFile.path : null,
      chapterId: detail.currentChapterId,
    );
    final next = [entry, ...?state.value?.where((item) => item.id != detail.id)];
    state = AsyncData(next);
    await _store.write('comic_cache.json', {'items': next.map((item) => item.toJson()).toList()});
    // 桥接到下载页「已缓存」：那侧读 ComicDownloadStore，不写一条桥接记录，
    // 归档缓存就永远不出现在列表里（重启后由 load 的对账兜同一份事实）。
    await ComicDownloadStore.instance.registerArchive(
      comicId: detail.id,
      title: detail.title,
      coverUrl: detail.coverUrl,
      archivePath: archiveFile.path,
      pageCount: detail.pageCount,
    );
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
    final cover = await comicCoverFile(entry.id);
    if (await cover.exists()) {
      await cover.delete().catchError((Object _) => cover);
    }
    final next = (state.value ?? const []).where((item) => item.id != entry.id).toList();
    state = AsyncData(next);
    await _store.write('comic_cache.json', {'items': next.map((item) => item.toJson()).toList()});
    // 级联清掉下载页的桥接记录，否则「已缓存」里留着一条指向空 zip 的残影。
    await ComicDownloadStore.instance.removeChapter('${entry.id}|archive');
  }

  Future<List<String>> extract(ComicCacheEntry entry) => extractEntry(entry);

  /// 没有本地封面时，从归档里抽第一页生成封面文件。
  ///
  /// 用来兜住「修复前就已缓存」的老数据：它们的 zip 在、封面没有，
  /// 而源站封面这会儿可能已经拉不到。抽一页比重新联网可靠得多。
  /// 返回封面文件，失败返回 null（卡片继续回退网络图）。
  static Future<File?> ensureCoverFromArchive(
      String comicId, String archivePath) async {
    try {
      final coverFile = await comicCoverFile(comicId);
      if (await coverFile.exists() && await coverFile.length() > 0) {
        return coverFile;
      }
      final archiveFile = File(archivePath);
      if (!await archiveFile.exists() || await archiveFile.length() <= 22) {
        return null;
      }
      await coverFile.parent.create(recursive: true);
      final extracted = await _extractFirstComicImage(
        archiveFile.path,
        coverFile.path,
      );
      if (extracted) return coverFile;
    } catch (_) {}
    return null;
  }

  /// 按漫画 id 查归档条目：阅读器不是 ConsumerState、拿不到 ref，
  /// 本地恢复走这个静态入口直接读 comic_cache.json。
  static Future<ComicCacheEntry?> entryFor(String comicId) async {
    final items = (await JsonStore().read('comic_cache.json'))['items'] as List? ?? const [];
    for (final item in items) {
      if (item is! Map) continue;
      final entry = ComicCacheEntry.fromJson(Map<String, dynamic>.from(item));
      if (entry.id == comicId) return entry;
    }
    return null;
  }

  /// 解压归档到临时目录，返回按页序排好的本地路径。
  static Future<List<String>> extractEntry(ComicCacheEntry entry) async {
    final archiveFile = File(entry.archivePath);
    // 22 字节空壳解不出任何页：直接报错，让调用方退回网络而不是渲染一堆死路径。
    if (!await archiveFile.exists() || await archiveFile.length() <= 22) {
      throw StateError('归档不存在或为空：${entry.archivePath}');
    }
    final root = await getTemporaryDirectory();
    final directory = Directory(
      path.join(root.path, 'comic_reader', comicSafeBasename(entry.id)),
    );
    // 缓存目录可能被清理到只剩一半：页数不够就整份重解，别拿残缺目录凑合。
    if (!await directory.exists() ||
        (await directory.list().length) < entry.pageCount) {
      if (await directory.exists()) await directory.delete(recursive: true);
      await directory.create(recursive: true);
      await _extractComicArchive(archiveFile.path, directory.path);
    }
    // 按磁盘上真实存在的文件回报，而不是 List.generate(pageCount) 拼路径：
    // 拼出来的路径可能对应一个没解出来的空壳，阅读器只会画成破图。
    // 返回的实际页数就是阅读器显示的总页数，进度条与「x / y」才对得上。
    final pages = <(int, String)>[];
    await for (final entity in directory.list()) {
      if (entity is! File) continue;
      final name = path.basenameWithoutExtension(entity.path);
      final index = int.tryParse(name);
      if (index == null) continue;
      if (await entity.length() == 0) continue;
      pages.add((index, entity.path));
    }
    pages.sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final page in pages) page.$2];
  }
}

/// 流式无压缩打包目录到 ZIP；放在独立 isolate 里，不阻塞主线程。
Future<void> _packComicArchive(String directoryPath, String archivePath) {
  return Isolate.run(() => _packComicArchiveSync(directoryPath, archivePath));
}

void _packComicArchiveSync(String directoryPath, String archivePath) {
  final encoder = ZipFileEncoder();
  encoder.create(archivePath, level: ZipFileEncoder.store);
  encoder.addDirectorySync(
    Directory(directoryPath),
    includeDirName: false,
    level: ZipFileEncoder.store,
  );
  encoder.closeSync();
}

/// 流式解压到目标目录；放在独立 isolate 里，不阻塞阅读器首帧。
Future<void> _extractComicArchive(String archivePath, String outputPath) {
  return Isolate.run(() => extractFileToDisk(archivePath, outputPath));
}

/// 从归档里抽出第一张非空文件作为封面；流式读取，不把整本归档读入内存。
Future<bool> _extractFirstComicImage(
  String archivePath,
  String outputPath,
) {
  return Isolate.run(
    () => _extractFirstComicImageSync(archivePath, outputPath),
  );
}

bool _extractFirstComicImageSync(String archivePath, String outputPath) {
  final input = InputFileStream(archivePath);
  try {
    final archive = ZipDecoder().decodeStream(input);
    for (final item in archive.files) {
      if (!item.isFile || item.size == 0) continue;
      final bytes = item.readBytes();
      if (bytes == null || bytes.isEmpty) continue;
      File(outputPath).writeAsBytesSync(bytes);
      return true;
    }
  } finally {
    input.closeSync();
  }
  return false;
}
