import 'dart:convert';
import 'dart:io';

import '../../domain/models/comic.dart';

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
    // 旧漫画站的筛选路径（/comics?tag=…）在这里没有对应语义：
    // 忽略它，按页返回榜单；若路径里带了标题参数则当作搜索词。
    final uri = Uri.tryParse(path);
    final q = uri?.queryParameters['title'] ?? uri?.queryParameters['q'] ?? '';
    final offset = (page - 1) * _pageSize;
    final encoded = Uri.encodeQueryComponent(q);
    final query = q.isEmpty
        ? 'order[followedCount]=desc&limit=$_pageSize&offset=$offset'
        : 'title=$encoded&limit=$_pageSize&offset=$offset';
    final (items, total) = await _list(query);
    final pages = (total / _pageSize).ceil();
    return ComicSearchResult(
      items: items,
      page: page,
      totalPages: pages < 1 ? 1 : (pages > 100 ? 100 : pages),
    );
  }

  Future<ComicDetail> detail(String id) async {
    final meta = await _get('$baseUrl/manga/$id?includes[]=cover_art');
    final data = (jsonDecode(meta) as Map)['data'] as Map;
    final card = _card(data);
    final attrs = data['attributes'] as Map? ?? const {};
    final descriptionMap = attrs['description'] as Map? ?? const {};
    final description = descriptionMap.isEmpty
        ? ''
        : descriptionMap.values.first.toString();

    // 取第一个可读章节的分页图；没有章节时返回空列表，详情页照常显示元数据。
    final feed = await _get(
      '$baseUrl/manga/$id/feed?limit=1&translatedLanguage[]=en&order[chapter]=asc',
    );
    final chapters = (jsonDecode(feed) as Map)['data'] as List? ?? const [];
    if (chapters.isEmpty) {
      return ComicDetail(
        id: id,
        title: card.title,
        coverUrl: card.coverUrl,
        pageCount: 0,
        tags: const [],
        imageUrls: const [],
        description: description,
      );
    }
    final chapterId = (chapters.first as Map)['id'] as String;
    final atHome = jsonDecode(await _get('$baseUrl/at-home/server/$chapterId')) as Map;
    final base = atHome['baseUrl'] as String? ?? '';
    final chapter = atHome['chapter'] as Map? ?? const {};
    final hash = chapter['hash'] as String? ?? '';
    final files = (chapter['data'] as List? ?? const []).map((e) => e.toString()).toList();
    final imageUrls = base.isEmpty || hash.isEmpty
        ? const <String>[]
        : [for (final file in files) '$base/data/$hash/$file'];
    return ComicDetail(
      id: id,
      title: card.title,
      coverUrl: card.coverUrl,
      pageCount: imageUrls.length,
      tags: const [],
      imageUrls: imageUrls,
      description: description,
    );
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
