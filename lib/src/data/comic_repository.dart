import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/models/comic.dart';
import 'remote/mangadex_api.dart';
import 'local/comic_store.dart';

/// 数据源换成 MangaDex：原 hanimeone.me/comics 已关闭且被 Cloudflare 硬封锁。
final comicRepositoryProvider = Provider((ref) => ComicRepository(MangaDexApi()));

class ComicRepository {
  ComicRepository(this._api);
  final MangaDexApi _api;
  final _requests = <String, Future<dynamic>>{};
  Future<T> _merge<T>(String key, Future<T> Function() request) { final existing = _requests[key]; if (existing != null) return existing as Future<T>; final future = request(); _requests[key] = future; future.whenComplete(() => _requests.remove(key)); return future; }
  Future<ComicHome> home() => _merge('home', _api.home);
  Future<ComicSearchResult> browse(String path, int page) => _merge('browse:$path:$page', () => _api.browse(path, page));
  final _chapterCache = ComicChapterCache();
  Future<ComicDetail> detail(String id) => _merge('detail:$id', () async {
        final detail = await _api.detail(id);
        if (detail.chapters.isNotEmpty) {
          await _chapterCache.write(id, detail.chapters);
          return detail;
        }
        // 章节接口失败时用快照兜底，目录仍可看（Cmbok 的章节快照思路）。
        final cached = await _chapterCache.read(id);
        return cached == null || cached.isEmpty ? detail : detail.copyWith(chapters: cached);
      });
  Future<List<String>> chapterImages(String chapterId) => _merge('chapter:$chapterId', () => _api.chapterImages(chapterId));
  Future<ComicSearchResult> feed({required MangaDexCategory category, required MangaDexSort sort, String query = '', int page = 1}) =>
      _merge('feed:$category:$sort:$query:$page', () => _api.feed(category: category, sort: sort, query: query, page: page));
}
