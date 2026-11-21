// ignore_for_file: prefer_interpolation_to_compose_strings
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/models/comic.dart';
import 'remote/mangadex_api.dart';
import 'local/comic_store.dart';
import '../features/comics/comic_source_manager.dart';
import '../features/comics/venerax_source_loader.dart';

/// 漫画内容优先走「漫画源仓库」里用户选中的当前源（参考 VeneraX 的多源
/// 管理：管理器注册全部源，调用方按 key 取，单源失败不影响其它源）。
/// 没选源或该源抓不到内容时回退 MangaDex，避免首页白屏。
final comicRepositoryProvider = Provider(
  (ref) => ComicRepository(MangaDexApi(), ComicSourceManager.instance),
);

class ComicRepository {
  ComicRepository(this._api, this._manager);
  final MangaDexApi _api;
  final ComicSourceManager _manager;
  final _requests = <String, Future<dynamic>>{};
  Future<T> _merge<T>(String key, Future<T> Function() request) { final existing = _requests[key]; if (existing != null) return existing as Future<T>; final future = request(); _requests[key] = future; future.whenComplete(() => _requests.remove(key)); return future; }
  /// 当前源优先；没选源、能力不足、异常或空结果都回退 MangaDex。
  Future<T> _viaCurrentSource<T>(
    bool Function(ManagedComicSource) capable,
    Future<T> Function(ManagedComicSource) load,
    Future<T> Function() fallback, {
    bool allowEmpty = true,
  }) async {
    await _manager.ensureInit();
    final source = _manager.active;
    debugPrint('[VeneraX] repo active=' + (source?.key ?? 'NONE') +
        ' total=' + _manager.sources.length.toString());
    Object? primaryError;
    if (source != null && capable(source)) {
      try {
        final value = await load(source);
        if (!_isEmpty(value)) return value;
      } catch (error) {
        // 记住 VeneraX 源自己的真实原因（如 Not logged in / HTTP 404）。
        primaryError = error;
      }
    }
    try {
      return await fallback();
    } catch (error) {
      debugPrint('[VeneraX] 兜底源失败：' + error.toString());
      // 详情页/章节图不做空结果，优先抛当前源的原始错误；
      // 首页/列表才返回空态，避免整页崩掉。
      if (!allowEmpty) throw primaryError ?? error;
      return _emptyResult<T>();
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
          (source) => source.canBrowse,
          (source) async {
            final items = await _manager.loadPage(source.key);
            return ComicHome(
              trending: items.take(8).toList(),
              latest: items.skip(8).take(24).toList(),
            );
          },
          _api.home,
        ),
      );

  Future<ComicSearchResult> browse(String path, int page) => _merge(
        'browse:$path:$page',
        () => _viaCurrentSource(
          (source) => source.canBrowse,
          (source) async {
            final items = await _manager.loadPage(source.key, page: page);
            return ComicSearchResult(
              items: items,
              page: page,
              totalPages: items.length < 12 ? page : page + 1,
            );
          },
          () => _api.browse(path, page),
        ),
      );
  final _chapterCache = ComicChapterCache();
  Future<ComicDetail> detail(String id) => _merge('detail:$id', () async {
        final detail = await _viaCurrentSource(
      (source) => source.canDetail,
      (source) => _manager.loadDetail(source.key, id),
      () => _api.detail(id),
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
          (source) => source.canChapterImages,
          (source) => _manager.loadChapterImages(source.key, chapterId),
          () => _api.chapterImages(chapterId),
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

  /// 分区 / 分类 feed：只走当前源，失败给空态，不回退 MangaDex。
  Future<ComicSearchResult> sectionFeed(int index) async {
    await _manager.ensureInit();
    final source = _manager.active;
    if (source == null || !source.isVenera) {
      return ComicSearchResult(items: const [], page: 1, totalPages: 1);
    }
    try {
      final items = await _manager.explorePartition(source.key, index);
      return ComicSearchResult(items: items, page: 1, totalPages: 1);
    } catch (_) {
      return ComicSearchResult(items: const [], page: 1, totalPages: 1);
    }
  }

  Future<ComicSearchResult> categoryFeed(VeneraCategoryItem item) async {
    await _manager.ensureInit();
    final source = _manager.active;
    if (source == null || !source.isVenera) {
      return ComicSearchResult(items: const [], page: 1, totalPages: 1);
    }
    try {
      final items = await _manager.categoryComics(source.key, item);
      return ComicSearchResult(items: items, page: 1, totalPages: 1);
    } catch (_) {
      return ComicSearchResult(items: const [], page: 1, totalPages: 1);
    }
  }

  Future<ComicSearchResult> feed({required MangaDexCategory category, required MangaDexSort sort, String query = '', int page = 1}) =>
      _merge(
        'feed:$category:$sort:$query:$page',
        () => _viaCurrentSource(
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
          () => _api.feed(category: category, sort: sort, query: query, page: page),
        ),
      );
}
