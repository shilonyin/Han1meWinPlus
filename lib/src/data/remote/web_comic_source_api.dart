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

  Future<dom.Document> _get(String url) async {
    final request = await _client.getUrl(Uri.parse(url)).timeout(
          const Duration(seconds: 20),
        );
    request.headers.set(HttpHeaders.userAgentHeader, _ua);
    final response = await request.close().timeout(const Duration(seconds: 20));
    final body = await response.transform(utf8.decoder).join();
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
    var path = cfg.categoryUrl ?? '/';
    for (final entry in filter.entries) {
      path = path.replaceAll('{${entry.key}}', entry.value);
    }
    if (page > 1) {
      path = '$path$page';
    }
    final document = await _get(_absolute(cfg, path));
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
    final document = await _get(url);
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
    final document = await _get(chapterUrl);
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
