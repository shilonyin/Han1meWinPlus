import 'dart:convert';
import 'dart:io';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../../domain/models/comic.dart';
import 'comic_source_config.dart';

/// 用 Cmbok 的「CSS 选择器规则」抓网页漫画源。
///
/// 只实现主链路：列表 → 详情 → 章节 → 图片。
/// `imgDecodeScript` 需要 QuickJS，本版本不执行；图片走 `img_dom` 的 src。
class WebComicSourceApi {
  WebComicSourceApi({HttpClient? client}) : _client = client ?? HttpClient();

  final HttpClient _client;

  /// 释放底层连接。页面退出时必须调用，否则每个源页都会漏一个连接池。
  void dispose() => _client.close(force: true);

  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

  Future<dom.Document> _get(String url, {String? referer}) async {
    final request = await _client.getUrl(Uri.parse(url)).timeout(
          const Duration(seconds: 20),
        );
    request.headers.set(HttpHeaders.userAgentHeader, _ua);
    // 大量漫画站按 Referer 判防盗链：不带就直接 403。
    // 默认用源自身的主页当来源，和浏览器里点进去的行为一致。
    if (referer != null && referer.isNotEmpty) {
      request.headers.set(HttpHeaders.refererHeader, referer);
    }
    request.headers.set(HttpHeaders.acceptHeader,
        'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8');
    request.headers.set(HttpHeaders.acceptLanguageHeader, 'zh-CN,zh;q=0.9,en;q=0.8');
    final response = await request.close().timeout(const Duration(seconds: 20));
    final body = await response.transform(utf8.decoder).join();
    // 非 200 必须抛出来：之前直接 parse 空 body，页面上只会显示
    // 「这个源的列表页没有抓到内容」，把「网络不通 / 403 / 404」
    // 全都糊成同一句话，根本没法排查。
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException(
        'HTTP ${response.statusCode}：${request.uri}',
        uri: request.uri,
      );
    }
    return html_parser.parse(body);
  }

  String _absolute(ComicSourceConfig cfg, String? href) {
    if (href == null || href.isEmpty) return '';
    final uri = Uri.tryParse(href);
    if (uri != null && uri.hasScheme) return href;
    final base = Uri.parse(cfg.url);
    return base.resolve(href).toString();
  }

  String _text(dom.Element element, String? selector) {
    if (selector == null || selector.isEmpty) return '';
    final target = element.querySelector(selector);
    return target?.text.trim() ?? '';
  }

  /// 首页/分类列表。`categoryUrl` 里的 `{key}` 用 [filter] 替换。
  Future<List<ComicCard>> fetchList(
    ComicSourceConfig cfg, {
    Map<String, String> filter = const {},
    int page = 1,
  }) async {
    final listDom = cfg.categoryListDom;
    if (listDom == null || listDom.isEmpty) return const [];

    // 1) 默认参数：categories 里每个分组取第一个 option。
    //    Cmbok 的 category_url 常带多个占位符，例如
    //    '/classify?type={theme}&region={region}&state={status}&filter={english}'，
    //    不填默认值就会把字面量 {theme} 拼进 URL，请求必然失败 —— 这正是
    //    「很多源抓不到列表」的原因。
    final params = <String, String>{};
    for (final entry in cfg.categories.entries) {
      final group = entry.value;
      if (group is! Map) continue;
      final options = group['options'];
      if (options is! List || options.isEmpty) continue;
      final first = options.first;
      if (first is Map && first['value'] != null) {
        params[entry.key] = first['value'].toString();
      }
    }
    params.addAll(filter);

    // 2) 模板：第一页用 category_url，后续页用 category_page_url。
    final template = page <= 1
        ? (cfg.categoryUrl ?? '/')
        : (cfg.categoryPageUrl ?? cfg.categoryUrl ?? '/');
    var path = template;
    for (final entry in params.entries) {
      path = path.replaceAll('{${entry.key}}', entry.value);
    }
    path = path
        .replaceAll('{page}', (page + cfg.categoryPageStart).toString())
        .replaceAll('{slug}', '');

    // 3) 还有没替换掉的占位符，说明 categories 缺配置：直接报清楚，
    //    而不是拿一个带 {xxx} 的 URL 去请求然后显示「没抓到内容」。
    final left = RegExp(r'\{[a-zA-Z_][a-zA-Z0-9_]*\}').firstMatch(path);
    if (left != null) {
      throw StateError('分类参数 ${left.group(0)} 没有默认值，检查源的 categories 配置');
    }
    final document = await _get(_absolute(cfg, path), referer: cfg.url);
    final items = document.querySelectorAll(listDom);
    final result = <ComicCard>[];
    for (final item in items) {
      final coverEl = cfg.categoryCoverDom == null
          ? null
          : item.querySelector(cfg.categoryCoverDom!);
      final linkEl = cfg.categoryUrlDom == null
          ? null
          : item.querySelector(cfg.categoryUrlDom!);
      final href = linkEl?.attributes['href'];
      final title = _text(item, cfg.categoryTitleDom);
      if (title.isEmpty || href == null) continue;
      final cover = coverEl?.attributes['src'] ??
          coverEl?.attributes['data-src'] ??
          coverEl?.attributes['data-original'] ??
          '';
      result.add(ComicCard(
        id: _absolute(cfg, href),
        title: title,
        coverUrl: _absolute(cfg, cover),
      ));
    }
    return result;
  }

  /// 详情页：标题/封面/作者/简介/标签。
  Future<ComicDetail> fetchDetail(ComicSourceConfig cfg, String url) async {
    final document = await _get(url, referer: cfg.url);
    final root = document.documentElement;
    if (root == null) {
      throw StateError('页面为空：$url');
    }
    final title = _text(root, cfg.comicNameDom);
    final coverEl =
        cfg.comicCoverDom == null ? null : root.querySelector(cfg.comicCoverDom!);
    final cover = coverEl?.attributes['src'] ??
        coverEl?.attributes['data-src'] ??
        coverEl?.attributes['data-original'] ??
        '';
    final author = _text(root, cfg.comicAuthorDom);
    final description = _text(root, cfg.comicDescDom);
    final tagElements = cfg.comicTagsDom == null
        ? const <dom.Element>[]
        : root.querySelectorAll(cfg.comicTagsDom!);
    final tags = [
      for (final element in tagElements)
        ComicTag(type: '题材', name: element.text.trim(), path: ''),
    ];
    final chapters = _chaptersFrom(root, cfg, url);
    return ComicDetail(
      id: url,
      title: title.isEmpty ? url : title,
      coverUrl: _absolute(cfg, cover),
      pageCount: chapters.isEmpty ? 1 : chapters.first.pages,
      tags: tags,
      imageUrls: const [],
      artist: author,
      description: description,
      chapters: chapters,
    );
  }

  List<ComicChapter> _chaptersFrom(
    dom.Element root,
    ComicSourceConfig cfg,
    String pageUrl,
  ) {
    final linkDom = cfg.chapterLinkDom;
    if (linkDom == null || linkDom.isEmpty) return const [];
    final links = root.querySelectorAll(linkDom);
    final chapters = <ComicChapter>[];
    var index = 0;
    for (final link in links) {
      final href = link.attributes['href'];
      if (href == null || href.isEmpty) continue;
      final pattern = cfg.chapterUrlPattern;
      if (pattern != null && pattern.isNotEmpty && !href.contains(pattern)) {
        continue;
      }
      index += 1;
      final name = cfg.chapterNameDom == null
          ? link.text.trim()
          : _text(link, cfg.chapterNameDom);
      chapters.add(ComicChapter(
        id: _absolute(cfg, href),
        number: '$index',
        title: name.isEmpty ? '第 $index 话' : name,
        language: 'zh',
        pages: 0,
      ));
    }
    return chapters;
  }

  /// 章节图片：优先用 `img_dom` 直接选；没有就找页面里最大的几张图。
  Future<List<String>> fetchChapterImages(
    ComicSourceConfig cfg,
    String chapterUrl,
  ) async {
    final document = await _get(chapterUrl, referer: cfg.url);
    final root = document.documentElement;
    if (root == null) return const [];
    // img_dom 是章节页图片的选择器；没配就退回所有 img（很多站也够用）。
    final selector = cfg.imgDom;
    final elements = (selector != null && selector.isNotEmpty)
        ? root.querySelectorAll(selector)
        : root.querySelectorAll('img');
    final urls = <String>[];
    for (final element in elements) {
      final src = element.attributes['src'] ??
          element.attributes['data-src'] ??
          element.attributes['data-original'] ??
          '';
      if (src.isEmpty) continue;
      final absolute = _absolute(cfg, src);
      if (absolute.isEmpty) continue;
      if (urls.contains(absolute)) continue;
      urls.add(absolute);
    }
    return urls;
  }
}
