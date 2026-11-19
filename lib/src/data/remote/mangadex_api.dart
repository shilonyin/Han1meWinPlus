import 'dart:convert';
import 'dart:io';

import '../../domain/models/comic.dart';

/// 阅读分区：对齐 Weebox 的四个分类。
/// MangaDex 只收录漫画，[novel] 暂无可用公开源，界面会明确说明而不冒充。
enum MangaDexCategory { all, manga, manhwa, novel }

/// 列表排序档位。
enum MangaDexSort { popular, latest, rating }

/// 阅读数据源：MangaDex 公开 API v5（Weebox 的漫画源之一）。
///
/// 原来 [ComicApi] 抓 hanimeone.me/comics，该站已关闭且出口 IP 被 Cloudflare
/// 硬封锁，页面只剩错误态。MangaDex 的列表 / 封面 / 详情 / 章节图都是公开 JSON，
/// 沿用项目的 [Han1meHttpClient] 就能自动跟随用户配置的代理。
class MangaDexApi {
  MangaDexApi();
  static const baseUrl = 'https://api.mangadex.org';
  static const _coverBase = 'https://uploads.mangadex.org/covers';
  static const _pageSize = 20;

  Future<ComicHome> home() async {
    // 两个榜单并行取；单个榜单失败不拖垮整页，两个都失败才把错误交给界面重试。
    Object? lastError;
    Future<(List<ComicCard>, int)> guarded(String query) async {
      try {
        return await _list(query);
      } catch (error) {
        lastError = error;
        return (<ComicCard>[], 0);
      }
    }

    final results = await Future.wait([
      guarded('order[followedCount]=desc&limit=$_pageSize'),
      guarded('order[createdAt]=desc&limit=$_pageSize'),
    ]);
    if (results[0].$1.isEmpty && results[1].$1.isEmpty && lastError != null) {
      throw lastError!;
    }
    return ComicHome(trending: results[0].$1, latest: results[1].$1);
  }

  Future<ComicSearchResult> browse(String path, int page) async {
    // 旧漫画站的筛选路径在这里没有对应语义：识别成 MangaDex 标签 UUID
    // 或标题搜索，其余情况按页返回榜单。
    final uri = Uri.tryParse(path);
    final q = uri?.queryParameters['title'] ?? uri?.queryParameters['q'] ?? '';
    final tag = uri?.queryParameters['tag'] ??
        (RegExp(r'^[0-9a-f]{8}-[0-9a-f-]{27}$').hasMatch(path) ? path : '');
    final offset = (page - 1) * _pageSize;
    final encoded = Uri.encodeQueryComponent(q);
    final tagPart = tag.isEmpty ? '' : 'includedTags[]=$tag&';
    final query = q.isNotEmpty
        ? 'title=$encoded&limit=$_pageSize&offset=$offset'
        : '${tagPart}order[followedCount]=desc&limit=$_pageSize&offset=$offset';
    final (items, total) = await _list(query);
    final pages = (total / _pageSize).ceil();
    return ComicSearchResult(
      items: items,
      page: page,
      totalPages: pages < 1 ? 1 : (pages > 100 ? 100 : pages),
    );
  }

  /// 阅读分区的列表：分类 / 排序 / 全库标题搜索 / 分页一次成型。
  /// 轻小说在 MangaDex 上没有对应内容，返回空结果由界面给出明确说明。
  Future<ComicSearchResult> feed({
    required MangaDexCategory category,
    required MangaDexSort sort,
    String query = '',
    int page = 1,
  }) async {
    if (category == MangaDexCategory.novel) {
      return const ComicSearchResult(items: [], page: 1, totalPages: 1);
    }
    final filters = <String>[];
    if (category == MangaDexCategory.manga) filters.add('originalLanguage[]=ja');
    if (category == MangaDexCategory.manhwa) filters.add('originalLanguage[]=ko');
    final trimmed = query.trim();
    if (trimmed.isNotEmpty) {
      final encoded = Uri.encodeQueryComponent(trimmed);
      filters.add('title=$encoded');
    }
    final order = switch (sort) {
      MangaDexSort.popular => 'order[followedCount]=desc',
      MangaDexSort.latest => 'order[createdAt]=desc',
      MangaDexSort.rating => 'order[rating]=desc',
    };
    filters.add(order);
    final offset = (page - 1) * _pageSize;
    filters.add('limit=$_pageSize&offset=$offset');
    final (items, total) = await _list(filters.join('&'));
    final pages = (total / _pageSize).ceil();
    return ComicSearchResult(
      items: items,
      page: page,
      totalPages: pages < 1 ? 1 : (pages > 100 ? 100 : pages),
    );
  }

  Future<ComicDetail> detail(String id) async {
    final meta = await _get(
      '$baseUrl/manga/$id?includes[]=cover_art&includes[]=author&includes[]=artist',
    );
    final data = (jsonDecode(meta) as Map)['data'] as Map;
    final card = _card(data);
    final attrs = data['attributes'] as Map? ?? const {};
    final descriptionMap = attrs['description'] as Map? ?? const {};
    final description = descriptionMap.isEmpty
        ? ''
        : (descriptionMap['en'] ?? descriptionMap.values.first).toString();
    final tags = [
      for (final tag in (attrs['tags'] as List? ?? const [])) _tag(tag as Map),
    ];
    final author = _relationshipName(data, 'author');

    // 评分接口并非每部漫画都有，404 时静默跳过，不影响详情页。
    double? rating;
    try {
      final stats = jsonDecode(await _get('$baseUrl/manga/$id/statistics')) as Map;
      final entry = (stats['statistics'] as Map? ?? const {})[id] as Map?;
      final value = (entry?['rating'] as Map?)?['bayesian'];
      if (value is num) rating = value.toDouble();
    } catch (_) {}

    // 章节列表：Weebox 的 reading_chapters 对应物，点击任意一章按 id 取图。
    List<ComicChapter> chapters = const [];
    try {
      final feed = jsonDecode(await _get(
        '$baseUrl/manga/$id/feed?limit=100&translatedLanguage[]=en&order[chapter]=asc',
      )) as Map;
      chapters = [
        for (final chapter in (feed['data'] as List? ?? const [])) _chapter(chapter as Map),
      ];
    } catch (_) {}
    final imageUrls = chapters.isEmpty
        ? const <String>[]
        : await _imagesFor(chapters.first.id);
    return ComicDetail(
      id: id,
      title: card.title,
      coverUrl: card.coverUrl,
      pageCount: imageUrls.length,
      tags: tags,
      imageUrls: imageUrls,
      description: description,
      chapters: chapters,
      status: attrs['status'] as String?,
      year: attrs['year'] as int?,
      rating: rating,
      lastChapter: attrs['lastChapter'] as String?,
      author: author,
      artist: author,
    );
  }

  /// 按章节 id 取 MangaDex at-home 分页图，供详情页切换章节。
  Future<List<String>> chapterImages(String chapterId) => _imagesFor(chapterId);

  Future<List<String>> _imagesFor(String chapterId) async {
    try {
      final atHome = jsonDecode(await _get('$baseUrl/at-home/server/$chapterId')) as Map;
      final base = atHome['baseUrl'] as String? ?? '';
      final chapter = atHome['chapter'] as Map? ?? const {};
      final hash = chapter['hash'] as String? ?? '';
      final files = (chapter['data'] as List? ?? const []).map((e) => e.toString()).toList();
      if (base.isEmpty || hash.isEmpty) return const <String>[];
      return [for (final file in files) '$base/data/$hash/$file'];
    } catch (_) {
      return const <String>[];
    }
  }

  ComicChapter _chapter(Map chapter) {
    final attrs = chapter['attributes'] as Map? ?? const {};
    return ComicChapter(
      id: chapter['id'] as String? ?? '',
      number: (attrs['chapter'] as String?) ?? '',
      title: (attrs['title'] as String?) ?? '',
      language: (attrs['translatedLanguage'] as String?) ?? '',
      pages: (attrs['pages'] as int?) ?? 0,
    );
  }

  ComicTag _tag(Map tag) {
    final attrs = tag['attributes'] as Map? ?? const {};
    final names = attrs['name'] as Map? ?? const {};
    final name = (names['en'] ?? (names.isEmpty ? '' : names.values.first)).toString();
    return ComicTag(type: '题材', name: name, path: tag['id'] as String? ?? '');
  }

  String? _relationshipName(Map manga, String type) {
    for (final relation in manga['relationships'] as List? ?? const []) {
      final item = relation as Map;
      if (item['type'] == type) {
        final attrs = item['attributes'] as Map? ?? const {};
        return attrs['name'] as String?;
      }
    }
    return null;
  }

  Future<(List<ComicCard>, int)> _list(String query) async {
    final body = await _get('$baseUrl/manga?$query&includes[]=cover_art');
    final data = jsonDecode(body) as Map;
    final items = [
      for (final manga in (data['data'] as List? ?? const [])) _card(manga as Map),
    ];
    final total = (data['total'] as int?) ?? items.length;
    return (items, total);
  }

  ComicCard _card(Map manga) {
    final id = manga['id'] as String? ?? '';
    final attrs = manga['attributes'] as Map? ?? const {};
    final titles = attrs['title'] as Map? ?? const {};
    final title = (titles['en'] ?? titles['ja-ro'] ??
            (titles.isEmpty ? '' : titles.values.first))
        .toString();
    final relationships = manga['relationships'] as List? ?? const [];
    String coverUrl = '';
    for (final relation in relationships) {
      if ((relation as Map)['type'] == 'cover_art') {
        final fileName = (relation['attributes'] as Map?)?['fileName'];
        if (fileName != null) coverUrl = '$_coverBase/$id/$fileName';
        break;
      }
    }
    return ComicCard(id: id, title: title.isEmpty ? 'Untitled' : title, coverUrl: coverUrl);
  }

  Future<String> _get(String url) => _fetch(url).timeout(const Duration(seconds: 20));

  Future<String> _fetch(String url) async {
    // 不用 Han1meHttpClient：它按页面字符集直解字节，MangaDex 返回压缩响应时
    // 会把压缩字节当 JSON。这里显式要 identity 并关掉自动解压；HttpOverrides.global
    // 仍由应用统一配置，代理照常生效。
    final client = HttpClient()..autoUncompress = false;
    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set(HttpHeaders.userAgentHeader, 'Han1meWinPlus/1.1.28');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode >= 400) {
        final status = response.statusCode;
        throw StateError('MangaDex request failed: HTTP $status');
      }
      return body;
    } finally {
      client.close(force: true);
    }
  }
}
