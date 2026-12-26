import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../../core/app_logger.dart';
import '../../domain/models/getchu_preview.dart';
import 'han1me_http_client.dart';

class GetchuApi {
  GetchuApi(this._http);

  static const _baseUrl = 'https://www.getchu.com/';

  /// Getchu 对移动端 UA 会返回精简页面：没有预告视频（第三方播放器嵌入）、
  /// 没有规格表与 #soft-title，所以这里始终用桌面 UA。
  static const _desktopUserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
  static const _headers = {'Cookie': 'getchu_adalt_flag=getchu.com; gc=gc', 'Referer': _baseUrl, 'User-Agent': _desktopUserAgent};
  final Han1meHttpClient _http;

  Future<GetchuPreviewFeed> previews(String month) async {
    final uri = Uri.parse('${_baseUrl}all/month_title.html').replace(queryParameters: {
      'genre': 'anime_dvd',
      'gage': 'adult',
      'year': month.substring(0, 4),
      'month': month.substring(4, 6),
      'gc': 'gc',
    });
    final page = await _page(uri.toString());
    final groups = <GetchuPreviewGroup>[];
    for (final header in page.document.querySelectorAll('div.category_anime_t2')) {
      final container = _nextCategoryBody(header);
      if (container == null) continue;
      final items = container.querySelectorAll('div.div_product').map(_previewItem).whereType<GetchuPreviewItem>();
      final uniqueItems = {for (final item in items) item.id: item}.values.toList(growable: false);
      if (uniqueItems.isNotEmpty) groups.add(GetchuPreviewGroup(releaseDate: _clean(header.text.replaceAll('発売タイトル', '')), items: uniqueItems));
    }
    final total = groups.fold<int>(0, (sum, group) => sum + group.items.length);
    // 这条最要紧：此前 Getchu 全链路一行日志都没有，出问题时只能靠手工 curl 猜。
    AppLogger.instance.info('Getchu 预告 $month: ${groups.length} 组 / $total 条', tag: 'getchu');
    if (groups.isEmpty) {
      AppLogger.instance.warning('Getchu 预告 $month 取到了页面但没有条目（category_anime_t2 匹配到 ${page.document.querySelectorAll('div.category_anime_t2').length} 个）', tag: 'getchu');
    }
    return GetchuPreviewFeed(month: month, groups: groups);
  }

  Future<GetchuPreviewDetail> detail(String id) async {
    final page = await _page('${_baseUrl}item/$id/?gc=gc');
    final document = page.document;
    final body = page.body.replaceAll(r'\/', '/');
    final jsonLd = _productJsonLd(document, body);
    final specifications = _specifications(document, body);
    String? specification(String key) => specifications.entries.where((entry) => entry.key.contains(key)).firstOrNull?.value;
    final title = _clean(
      _jsonString(jsonLd, 'name') ??
          document.querySelector('#soft-title')?.text ??
          document.querySelector('meta[property="og:title"]')?.attributes['content'] ??
          document.querySelector('title')?.text.split(' | ').first ??
          '',
    );
    final jsonImages = _jsonImages(jsonLd);
    final cover = _absolute(
      jsonImages.firstOrNull ??
          document.querySelector('meta[property="og:image"]')?.attributes['content'] ??
          _metaContent(body, 'og:image') ??
          _metaContent(body, 'twitter:image:src') ??
          document.querySelector('#soft_table img[src*="package"]')?.attributes['src'] ??
          RegExp('href=["\']([^"\']*?/brandnew/$id/[^"\']*?package\\.jpg)["\']', caseSensitive: false).firstMatch(body)?.group(1),
    );
    final sections = _sections(document, body);
    final description = sections
        .where((section) => section.title.contains('商品紹介') || section.title.contains('ストーリー'))
        .map((section) => section.body)
        .join('\n\n');
    final samples = {
      ...document.querySelectorAll('div.item-Samplecard a[href]').map((element) => _absolute(element.attributes['href'])).whereType<String>(),
      ...RegExp('["\']([^"\']*?/brandnew/$id/c${id}sample\\d+\\.jpg)["\']', caseSensitive: false).allMatches(body).map((match) => _absolute(match.group(1))).whereType<String>(),
      ...jsonImages.skip(1).map(_absolute).whereType<String>(),
    }.map(_withGc).toList(growable: false);
    // 只认真正的条目容器。别用 div[class*="item-series"] —— 它会连
    // item-series-img / item-series-info 一起命中，而 info 是纯文字块、
    // 内部没有 img；按 id 去重是「后覆盖前」，info 排在 img 之后，
    // 于是每条商品的封面都被覆盖成 null，网格里全是占位破图。
    final inlineSeries = document.querySelectorAll('div.item-series-content, section.related-products li.product-item').map(_relatedItem).whereType<GetchuPreviewItem>();
    final parentId = RegExp('["\']parent_id_array["\']\\s*:\\s*["\']([^"\']+)["\']', caseSensitive: false).firstMatch(body)?.group(1);
    final trailersFuture = _trailers(document, body);
    final ajaxSeriesFuture = parentId == null
        ? Future<List<GetchuPreviewItem>>.value(const <GetchuPreviewItem>[])
        : _seriesItems(parentId);
    final trailers = await trailersFuture;
    final ajaxSeries = await ajaxSeriesFuture;
    final seriesItems = {for (final item in [...inlineSeries, ...ajaxSeries]) if (item.id != id) item.id: item}.values.toList(growable: false);
    final offer = jsonLd?['offers'];
    final jsonPrice = offer is Map ? offer['price']?.toString() : null;
    final releaseDate = RegExp(r'''["']?_crelease_date["']?\s*:\s*["']?(\d{4}-\d{2}-\d{2})''').firstMatch(body)?.group(1) ??
        document.querySelector('a[href*="start_date"]')?.text.trim() ??
        specification('発売日') ??
        RegExp(r'start_date=(\d{4}(?:/|%2F)\d{2}(?:/|%2F)\d{2})', caseSensitive: false).firstMatch(body)?.group(1)?.replaceAll(RegExp('%2F', caseSensitive: false), '/');
    return GetchuPreviewDetail(
      id: id,
      title: title,
      brand: _nullable(_clean(_jsonBrand(jsonLd) ?? document.querySelector('#brandsite')?.text ?? specification('ブランド') ?? '')),
      coverUrl: cover == null ? null : _withGc(cover),
      description: _nullable(description) ?? _nullable(_clean(_jsonString(jsonLd, 'description') ?? document.querySelector('meta[name="description"]')?.attributes['content'] ?? '')),
      releaseDate: releaseDate,
      price: _nullable(jsonPrice == null ? _clean(document.querySelector('span.redb2')?.text ?? specification('価格') ?? '') : '¥$jsonPrice'),
      productUrl: _absolute(offer is Map && offer['url'] is String ? offer['url'] as String : null) ?? '${_baseUrl}item/$id/?gc=gc',
      trailers: trailers,
      sections: sections,
      sampleImages: samples,
      seriesItems: seriesItems,
    );
  }

  Future<List<GetchuPreviewItem>> _seriesItems(String parentId) async {
    try {
      final response = await _http.post(
        '${_baseUrl}util/GetchuSearch/GetchuSearchAjax.php',
        {
          'product_id_array': '',
          'parent_id_array': parentId,
          'genre': 'anime_dvd',
          'sub_genre_array': '',
          'NA_sub_genre_array': '',
          'sub_genre_perfect_matching': '',
          'brand_id_array': '',
          'age': '',
          'stock_flag': '',
          'sort_condition': 'release_date',
          'sort_order': 'asc',
          'limit_count': '30',
          'limit_count_lower': '1',
          'image_exist': '',
          'start_date': '',
          'end_date': '',
          'novelty_flag': '',
          'template_html': 'item-series/item-series.html',
          'paging': '',
          'page_size': '',
          'javascript_id': '',
          'search_word': '',
          'limitless': '1',
          'lower_limit': '',
          'upper_limit': '',
          'image_size': 's',
          'add_query': '',
        },
        headers: _headers,
        responseCharset: 'EUC-JP',
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        AppLogger.instance.warning('Getchu 系列商品列表失败: parent=$parentId | HTTP ${response.statusCode}', tag: 'getchu');
        return const [];
      }
      final document = html_parser.parse(response.body, sourceUrl: _baseUrl);
      // 同 _inlineSeries：只认条目容器，别用 div[class*=]。见那里的说明。
      final items = document.querySelectorAll('div.item-series-content, li.product-item').map(_relatedItem).whereType<GetchuPreviewItem>().toList(growable: false);
      AppLogger.instance.info('Getchu 系列商品列表: parent=$parentId -> ${items.length} 条', tag: 'getchu');
      return items;
    } catch (error) {
      // 这个分支原来直接吞掉异常，系列商品空白时完全无从下手。
      AppLogger.instance.warning('Getchu 系列商品列表异常: parent=$parentId | $error', tag: 'getchu');
      return const [];
    }
  }

  Future<_GetchuPage> _page(String url) async {
    final stopwatch = Stopwatch()..start();
    try {
      final response = await _http.get(url, responseCharset: 'EUC-JP', headers: _headers);
      stopwatch.stop();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        AppLogger.instance.warning('Getchu 请求失败: $url | HTTP ${response.statusCode} (${stopwatch.elapsedMilliseconds}ms)', tag: 'getchu');
        throw StateError('Getchu request failed: HTTP ${response.statusCode}');
      }
      // 耗时要记下来：月份页实测 3.8 秒，慢到会被当成卡死。
      AppLogger.instance.debug('Getchu 取页面: $url | HTTP ${response.statusCode} ${response.body.length} 字节 ${stopwatch.elapsedMilliseconds}ms', tag: 'getchu');
      return _GetchuPage(response.body, html_parser.parse(response.body, sourceUrl: url));
    } catch (error) {
      stopwatch.stop();
      AppLogger.instance.warning('Getchu 请求异常: $url | $error (${stopwatch.elapsedMilliseconds}ms)', tag: 'getchu');
      rethrow;
    }
  }

  Map<String, dynamic>? _productJsonLd(dom.Document document, String body) {
    final values = <String>[];
    values.addAll(document.querySelectorAll('script[type*="ld+json"]').map((element) => element.text.trim()).where((value) => value.isNotEmpty));
    values.addAll(RegExp(r'''<script[^>]*type=["'][^"']*ld\+json[^"']*["'][^>]*>([\s\S]*?)</script>''', caseSensitive: false).allMatches(body).map((match) => match.group(1)!.trim()));
    for (final value in values) {
      try {
        final decoded = jsonDecode(value);
        final candidates = decoded is Map && decoded['@graph'] is List ? decoded['@graph'] as List : [decoded];
        for (final candidate in candidates.whereType<Map>()) {
          if (candidate['@type'] == 'Product') return Map<String, dynamic>.from(candidate);
        }
      } catch (_) {}
    }
    return null;
  }

  Map<String, String> _specifications(dom.Document document, String body) {
    final result = <String, String>{};
    for (final row in document.querySelectorAll('#soft_table tr')) {
      final cells = row.children.where((element) => element.localName == 'td' || element.localName == 'th').toList();
      if (cells.length >= 2) result[_clean(cells[0].text).replaceAll(RegExp(r'[：:\s]+'), '')] = _clean(cells[1].text);
    }
    for (final entry in {'ブランド': 'ブランド', '定価': '定価', '発売日': '発売日'}.entries) {
      final match = RegExp('<td[^>]*>\\s*${entry.value}[:：]?\\s*</td>\\s*<td[^>]*>([\\s\\S]*?)</td>', caseSensitive: false).firstMatch(body);
      if (match != null) result.putIfAbsent(entry.key, () => _htmlText(match.group(1)!));
    }
    return result;
  }

  List<GetchuPreviewSection> _sections(dom.Document document, String body) {
    final sections = <GetchuPreviewSection>[];
    for (final entry in const {'tabletitle_1': '商品紹介', 'tabletitle_2': 'ストーリー', 'tabletitle_3': 'スタッフ'}.entries) {
      for (final heading in document.querySelectorAll('h3.${entry.key}')) {
        final content = _nextTableBody(heading);
        if (content == null || content.querySelector('video, source') != null) continue;
        final text = _clean(content.text);
        if (text.isNotEmpty) sections.add(GetchuPreviewSection(title: entry.value, body: text));
      }
    }
    for (final entry in const {'tabletitle_1': '商品紹介', 'tabletitle_2': 'ストーリー', 'tabletitle_3': 'スタッフ'}.entries) {
      final matches = RegExp(
        '<h3[^>]*class=["\'][^"\']*${entry.key}[^"\']*["\'][^>]*>[\\s\\S]*?</h3>\\s*<div[^>]*class=["\'][^"\']*tablebody[^"\']*["\'][^>]*>([\\s\\S]*?)</div>',
        caseSensitive: false,
      ).allMatches(body);
      for (final match in matches) {
        final content = match.group(1)!;
        if (RegExp(r'<(?:video|source)\b', caseSensitive: false).hasMatch(content)) continue;
        final text = _htmlText(content);
        if (text.isNotEmpty) sections.add(GetchuPreviewSection(title: entry.value, body: text));
      }
    }
    final result = <GetchuPreviewSection>[];
    for (final title in const ['商品紹介', 'ストーリー', 'スタッフ']) {
      final candidates = sections.where((section) => section.title == title).toList();
      if (candidates.isEmpty) continue;
      candidates.sort((left, right) => right.body.length.compareTo(left.body.length));
      result.add(candidates.first);
    }
    result.sort((left, right) => _sectionOrder(left.title).compareTo(_sectionOrder(right.title)));
    return result;
  }

  List<String> _videoUrls(dom.Document document, String body) {
    final urls = <String>{};
    for (final element in document.querySelectorAll('video[src], video source[src], source[src]')) {
      final url = _absolute(element.attributes['src']);
      if (url != null && _isVideoUrl(url)) urls.add(url);
    }
    final videoBlocks = RegExp(r'''<video\b[^>]*>[\s\S]*?</video>|<video\b[^>]*/?>''', caseSensitive: false).allMatches(body);
    for (final block in videoBlocks) {
      for (final source in RegExp(r'''(?:src|data-src)\s*=\s*["']([^"']+)["']''', caseSensitive: false).allMatches(block.group(0)!)) {
        final url = _absolute(source.group(1)?.replaceAll('&amp;', '&'));
        if (url != null && _isVideoUrl(url)) urls.add(url);
      }
    }
    for (final match in RegExp(r'''(?:https?:)?//[^"'<>\s\\]+?\.mp4(?:\?[^"'<>\s\\]*)?''', caseSensitive: false).allMatches(body.replaceAll(r'\/', '/'))) {
      final url = _absolute(match.group(0)?.replaceAll('&amp;', '&'));
      if (url != null) urls.add(url);
    }
    return urls.toList(growable: false);
  }

  /// Getchu 很少直接给 mp4，预告片大多放在第三方播放器的 iframe 里（如 chobit.cc）。
  /// 这两类来源在这里统一成「一条预告 = 一组清晰度」，交给应用内播放器。
  Future<List<GetchuPreviewTrailer>> _trailers(dom.Document document, String body) async {
    final trailers = <GetchuPreviewTrailer>[];
    final direct = _videoUrls(document, body);
    if (direct.isNotEmpty) trailers.add(GetchuPreviewTrailer(sources: [for (final url in direct) GetchuPreviewSource(url: url)]));
    final embeds = _embedUrls(document);
    if (embeds.isNotEmpty) {
      final fetched = await Future.wait(embeds.map(_embeddedTrailer));
      for (final trailer in fetched) {
        if (trailer != null && trailer.sources.isNotEmpty) {
          trailers.add(trailer);
        }
      }
    }
    return trailers;
  }

  List<String> _embedUrls(dom.Document document) {
    final urls = <String>{};
    for (final element in document.querySelectorAll('iframe[src]')) {
      final value = element.attributes['src']?.trim() ?? '';
      if (value.isEmpty || !RegExp(r'(?:chobit\.cc|chobit\.jp)/embed/', caseSensitive: false).hasMatch(value)) continue;
      urls.add(value.startsWith('//') ? 'https:$value' : value);
    }
    return urls.toList(growable: false);
  }

  static final _embedCache = <String, GetchuPreviewTrailer>{};

  Future<GetchuPreviewTrailer?> _embeddedTrailer(String embedUrl) async {
    final cached = _embedCache[embedUrl];
    if (cached != null) return cached;
    try {
      final response = await _http.get(embedUrl, headers: const {'Referer': _baseUrl, 'User-Agent': _desktopUserAgent});
      if (response.statusCode < 200 || response.statusCode >= 300) return null;
      final document = html_parser.parse(response.body, sourceUrl: embedUrl);
      final base = Uri.parse(embedUrl);
      final sources = <GetchuPreviewSource>[];
      final seen = <String>{};
      for (final element in document.querySelectorAll('video source[src], source[src], video[src]')) {
        final value = element.attributes['src']?.trim() ?? '';
        if (value.isEmpty) continue;
        final url = base.resolve(value).toString();
        if (!seen.add(url)) continue;
        final height = element.attributes['data-height']?.trim() ?? '';
        sources.add(GetchuPreviewSource(url: url, quality: height.isEmpty ? _nullable(element.attributes['data-res']) : '${height}p'));
      }
      if (sources.isEmpty) return null;
      final trailer = GetchuPreviewTrailer(sources: sources, posterUrl: _nullable(document.querySelector('video')?.attributes['data-poster']));
      _embedCache[embedUrl] = trailer;
      return trailer;
    } catch (_) {
      return null;
    }
  }

  GetchuPreviewItem? _previewItem(dom.Element product) {
    final links = product.querySelectorAll('td.dd > a[href*="/soft.phtml"], td.dd > a[href*="/item/"], a[href*="/soft.phtml"], a[href*="/item/"]');
    if (links.isEmpty) return null;
    // 第一个链接是封面链接（不含文字），标题要取第一个带文字的链接
    final link = links.firstWhere((candidate) => _clean(candidate.text).isNotEmpty, orElse: () => links.first);
    final id = _getId(link.attributes['href']);
    if (id == null) return null;
    final titleAndBrand = _clean(link.text);
    final brandMatch = RegExp(r'\(([^()]*)\)\s*$').firstMatch(titleAndBrand);
    final image = product.querySelector('img[src*="package"]');
    final title = titleAndBrand.replaceFirst(RegExp(r'\s*\([^()]+\)\s*$'), '').replaceAll(RegExp(r'[\u3000 ]+'), ' ').trim();
    final cover = _absolute(image?.attributes['src']?.replaceFirst('package_s.', 'package.'));
    return GetchuPreviewItem(id: id, title: title.isEmpty ? _clean(image?.attributes['alt'] ?? '') : title, brand: _nullable(brandMatch?.group(1)), coverUrl: cover == null ? null : _withGc(cover), detailUrl: '${_baseUrl}item/$id/', price: _nullable(_clean(product.querySelector('span.redb')?.text ?? '')));
  }

  GetchuPreviewItem? _relatedItem(dom.Element element) {
    final link = element.querySelector('a[href]');
    final id = _getId(link?.attributes['href']);
    if (link == null || id == null) return null;
    final image = element.querySelector('img');
    final title = _clean(image?.attributes['alt']?.replaceAll('パッケージ画像', '') ?? link.text);
    // 系列商品列表给的是 100×100 的 package_100 缩略图，铺到卡片上是放大
    // 两三倍的糊图。同目录下还有一张 package.jpg（实测 500×715 或 700×500），
    // 换成它。_previewItem 里对列表页的 package_s 也是同样的换法。
    final source = image?.attributes['src'];
    // 列表只给 package_100.jpg（100×100），铺到卡片上就是放大两三倍的糊图。
    // 同目录的 package.jpg 实测 500×715 或 700×500，6/6 个系列商品都有。
    final full = source?.replaceFirst(RegExp(r'package_100\.jpg$'), 'package.jpg');
    final cover = _absolute((full != null && full != source) ? full : source);
    return GetchuPreviewItem(
      id: id,
      title: title,
      brand: _nullable(_clean(element.querySelector('.table-003-brand')?.text.replaceAll(RegExp(r'^\(|\)$'), '') ?? element.querySelector('.table-003-releasedate')?.text ?? '')),
      coverUrl: cover == null ? null : _withGc(cover),
      detailUrl: '${_baseUrl}item/$id/',
      price: _nullable(_clean(element.querySelector('span.redb, span.gr_soft_carousel_price_num')?.text ?? '')),
    );
  }

  dom.Element? _nextCategoryBody(dom.Element header) {
    var element = header.parent?.nextElementSibling;
    while (element != null && !element.classes.contains('category_anime_b')) {
      element = element.nextElementSibling;
    }
    return element;
  }

  dom.Element? _nextTableBody(dom.Element heading) {
    var element = heading.nextElementSibling;
    while (element != null && element.localName != 'h3') {
      if (element.classes.contains('tablebody')) return element;
      element = element.nextElementSibling;
    }
    element = heading.parent?.children.skipWhile((child) => child != heading).skip(1).firstOrNull;
    while (element != null && element.localName != 'h3') {
      if (element.classes.contains('tablebody')) return element;
      element = element.nextElementSibling;
    }
    return null;
  }

  int _sectionOrder(String value) => value.contains('商品紹介') ? 0 : value.contains('ストーリー') ? 1 : 2;
  bool _isVideoUrl(String value) => RegExp(r'\.(?:mp4|m3u8)(?:$|\?)', caseSensitive: false).hasMatch(value);
  String _htmlText(String value) => _clean(html_parser.parseFragment(value.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')).text ?? '');
  String _clean(String value) => value.replaceAll('\u00a0', ' ').replaceAll(RegExp(r'[ \t\r\f\v]+'), ' ').replaceAll(RegExp(r' *\n *'), '\n').trim();
  String? _nullable(String? value) => value == null || value.trim().isEmpty ? null : value.trim();
  String? _absolute(String? value) => switch (value?.trim()) {
        null || '' => null,
        final url when url.startsWith('//') => 'https:$url',
        final url when url.startsWith('http') => url,
        final url => Uri.parse(_baseUrl).resolve(url).toString(),
      };
  String _withGc(String url) => !url.startsWith(_baseUrl) || url.contains('gc=gc') ? url : '$url${url.contains('?') ? '&' : '?'}gc=gc';
  String? _getId(String? value) => RegExp(r'(?:id=|/item/)(\d+)').firstMatch(value ?? '')?.group(1);
  String? _metaContent(String body, String name) => RegExp('<meta[^>]*(?:property|name)=["\']${RegExp.escape(name)}["\'][^>]*content=["\']([^"\']+)["\']', caseSensitive: false).firstMatch(body)?.group(1) ?? RegExp('<meta[^>]*content=["\']([^"\']+)["\'][^>]*(?:property|name)=["\']${RegExp.escape(name)}["\']', caseSensitive: false).firstMatch(body)?.group(1);
  String? _jsonString(Map<String, dynamic>? json, String key) => json?[key] is String ? json![key] as String : null;
  String? _jsonBrand(Map<String, dynamic>? json) => json?['brand'] is Map && (json!['brand'] as Map)['name'] is String ? (json['brand'] as Map)['name'] as String : null;
  List<String> _jsonImages(Map<String, dynamic>? json) => switch (json?['image']) { final String image => [image], final List images => images.whereType<String>().toList(), _ => const [] };
}

class _GetchuPage {
  const _GetchuPage(this.body, this.document);

  final String body;
  final dom.Document document;
}
