// ignore_for_file: prefer_interpolation_to_compose_strings
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/models/comic.dart';
import 'remote/mangadex_api.dart';
import 'local/comic_store.dart';
import '../features/comics/comic_source_manager.dart';
import '../features/comics/venerax_source_loader.dart';

/// 漫画内容只走「漫画源仓库」里用户选中的当前源（参考 VeneraX 的多源
/// 管理：管理器注册全部源，调用方按 key 取，单源失败不影响其它源）。
///
/// 不再回退内置 MangaDex：用户切到一个坏源时悄悄换成另一个源，看到的内容和
/// 自己选的对不上，还以为切源没生效；现在失败就把源的真实原因报出来。
final comicRepositoryProvider = Provider(
  (ref) => ComicRepository(ComicSourceManager.instance),
);

/// 当前漫画源取不到内容时抛给界面的错误，[message] 是直接给人看的一句话。
class ComicSourceException implements Exception {
  const ComicSourceException(this.message);
  final String message;
  @override
  String toString() => message;
}

class ComicRepository {
  ComicRepository(this._manager, {ComicChapterCache? chapterCache})
      : _chapterCache = chapterCache ?? ComicChapterCache();
  final ComicSourceManager _manager;
  final ComicChapterCache _chapterCache;
  final _requests = <String, Future<dynamic>>{};
  Future<T> _merge<T>(String key, Future<T> Function() request) { final existing = _requests[key]; if (existing != null) return existing as Future<T>; final future = request(); _requests[key] = future; future.whenComplete(() => _requests.remove(key)); return future; }
  /// 只走当前源：没选源、能力不足、抓取失败都直接报原因，不回退别的源。
  ///
  /// [capability] 是给用户看的能力名（「首页列表」「章节图」……），源不支持时
  /// 报「当前源 X 不支持 Y」；[allowEmpty] 为真时空结果按空态返回，不报错。
  Future<T> _viaCurrentSource<T>(
    String capability,
    bool Function(ManagedComicSource) capable,
    Future<T> Function(ManagedComicSource) load, {
    bool allowEmpty = true,
  }) async {
    await _manager.ensureInit();
    final source = _manager.active;
    debugPrint('[VeneraX] repo active=' + (source?.key ?? 'NONE') +
        ' total=' + _manager.sources.length.toString());
    if (source == null) {
      throw const ComicSourceException('还没有选择漫画源 · 在「数据源 → 管理」里添加并启用一个');
    }
    if (!capable(source)) {
      throw ComicSourceException('当前源「${source.name}」不支持$capability · 换一个源再试');
    }
    try {
      final value = await load(source);
      if (!_isEmpty(value) || !allowEmpty) return value;
      return _emptyResult<T>();
    } catch (error) {
      debugPrint('[VeneraX] 当前源失败：' + error.toString());
      // 把源自己的真实原因（Not logged in / HTTP 404 / 登录失效……）原样报上去。
      rethrow;
    }
  }

  T _emptyResult<T>() {
    if (T == ComicHome) {
      return ComicHome(trending: const [], latest: const []) as T;
    }
    if (T == ComicSearchResult) {
      return ComicSearchResult(items: const [], page: 1, totalPages: 1) as T;
    }
    if (T == List<String>) return <String>[] as T;
    throw StateError('无法构造空结果：$T');
  }

  static bool _isEmpty(Object? value) {
    if (value is List) return value.isEmpty;
    if (value is ComicHome) return value.trending.isEmpty && value.latest.isEmpty;
    if (value is ComicSearchResult) return value.items.isEmpty;
    return false;
  }

  Future<ComicHome> home() => _merge(
        'home',
        () => _viaCurrentSource(
          '首页列表',
          (source) => source.canBrowse,
          (source) async {
            final items = await _manager.loadPage(source.key);
            return ComicHome(
              trending: items.take(8).toList(),
              latest: items.skip(8).take(24).toList(),
            );
          },
        ),
      );

  Future<ComicSearchResult> browse(String path, int page) => _merge(
        'browse:$path:$page',
        () => _viaCurrentSource(
          '分类浏览',
          (source) => source.canBrowse,
          (source) async {
            final items = await _manager.loadPage(source.key, page: page);
            return ComicSearchResult(
              items: items,
              page: page,
              totalPages: items.length < 12 ? page : page + 1,
            );
          },
        ),
      );
  /// 这本书上次成功拉到的章节目录，没有则返回 null。
  ///
  /// 详情页先用它渲染，再走 [detail] 拉新：打开一本看过的书不必等网络回来才看到目录。
  /// 和首页「先用缓存、后台刷新」是同一个思路。
  Future<List<ComicChapter>?> cachedChapters(String id) => _chapterCache.read(id);

  Future<ComicDetail> detail(String id) => _merge('detail:$id', () async {
        final detail = await _viaCurrentSource(
      '详情',
      (source) => source.canDetail,
      (source) => _manager.loadDetail(source.key, id),
      allowEmpty: false,
    );
        if (detail.chapters.isNotEmpty) {
          await _chapterCache.write(id, detail.chapters);
          return detail;
        }
        // 章节接口失败时用快照兜底，目录仍可看（Cmbok 的章节快照思路）。
        final cached = await _chapterCache.read(id);
        return cached == null || cached.isEmpty ? detail : detail.copyWith(chapters: cached);
      });
  Future<List<String>> chapterImages(String chapterId) => _merge(
        'chapter:$chapterId',
        () => _viaCurrentSource(
          '章节图',
          (source) => source.canChapterImages,
          (source) => _manager.loadChapterImages(source.key, chapterId),
          allowEmpty: false,
        ),
      );
  /// 当前源的 explore 分区：阅读页的分区筛选直接来自源脚本。
  Future<List<VeneraExploreSection>> sourceExploreSections() async {
    await _manager.ensureInit();
    final source = _manager.active;
    if (source == null || !source.isVenera) return const [];
    try {
      return await _manager.exploreSections(source.key);
    } catch (_) {
      return const [];
    }
  }

  /// 当前源的 category.parts 分类项。
  Future<List<VeneraCategoryItem>> sourceCategories() async {
    await _manager.ensureInit();
    final source = _manager.active;
    if (source == null || !source.isVenera) return const [];
    try {
      return await _manager.categories(source.key);
    } catch (_) {
      return const [];
    }
  }

  /// 当前源必须就位：没选源、不是脚本源都直接报原因。
  ManagedComicSource _requireVeneraSource() {
    final source = _manager.active;
    if (source == null) {
      throw const ComicSourceException('还没有选择漫画源 · 在「数据源 → 管理」里添加并启用一个');
    }
    if (!source.isVenera) {
      throw ComicSourceException('当前源「${source.name}」不支持分区与分类 · 换一个脚本源再试');
    }
    return source;
  }

  /// 分区 / 分类 feed：只走当前源，失败把源的真实原因报出来，不吞成空列表。
  Future<ComicSearchResult> sectionFeed(int index) async {
    await _manager.ensureInit();
    final source = _requireVeneraSource();
    final items = await _manager.explorePartition(source.key, index);
    return ComicSearchResult(items: items, page: 1, totalPages: 1);
  }

  Future<ComicSearchResult> categoryFeed(VeneraCategoryItem item) async {
    await _manager.ensureInit();
    final source = _requireVeneraSource();
    final items = await _manager.categoryComics(source.key, item);
    return ComicSearchResult(items: items, page: 1, totalPages: 1);
  }

  Future<ComicSearchResult> feed({required MangaDexCategory category, required MangaDexSort sort, String query = '', int page = 1}) =>
      _merge(
        'feed:$category:$sort:$query:$page',
        () => _viaCurrentSource(
          '搜索',
          (source) => source.canBrowse,
          (source) async {
            final items = await _manager.loadPage(
              source.key,
              page: page,
              filter: query.isEmpty ? const {} : {'q': query},
            );
            return ComicSearchResult(
              items: items,
              page: page,
              totalPages: items.length < 12 ? page : page + 1,
            );
          },
        ),
      );
}
