// ignore_for_file: prefer_interpolation_to_compose_strings
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../domain/models/comic.dart';
import 'venerax_js_engine.dart';

/// 把 参考实现 JS 源的方法结果映射成项目的 ComicCard / ComicDetail / 图片列表。
///
/// 调用契约来自 参考实现 的 parser.dart：
/// - explore[i].load(page) / load()  -> {comics: [...]}
/// - search.load(keyword, option, page) -> {comics: [...]}
/// - comic.loadInfo(id) -> 详情 Map（含 chapters）
/// - comic.loadEp(id, ep) -> {images: [...]}


/// 当前源的 explore 分区元数据（标题直接来自源脚本）。
class VeneraExploreSection {
  const VeneraExploreSection({required this.index, required this.title});
  final int index;
  final String title;
}

/// 当前源的分类项：part 是分组名（如「主题」），param 是源所需参数。
class VeneraCategoryItem {
  const VeneraCategoryItem({required this.part, required this.name, required this.param});
  final String part;
  final String name;
  final String param;
}

class VeneraSourceLoader {
  VeneraSourceLoader({VeneraJsEngine? engine}) : _engine = engine ?? VeneraJsEngine.instance;

  final VeneraJsEngine _engine;

  /// JS 侧把结果 JSON.stringify 再回传，彻底绕开 flutter_qjs 的
  /// JS 对象 -> Dart Map 转换（之前正是这里解析出 0 张卡）。
  Future<dynamic> _callJson(String expr, {bool reportFailure = false}) async {
    try {
      final code = '(async () => JSON.stringify(await (' + expr + ')))()';
      final raw = _engine.eval(code);
      final value = raw is Future ? await raw : raw;
      if (value == null) return null;
      final text = value.toString();
      if (text.isEmpty || text == 'undefined' || text == 'null') return null;
      return jsonDecode(text);
    } catch (error) {
      debugPrint('[VeneraX] callJson failed: ' + error.toString());
      if (reportFailure) rethrow;
      return null;
    }
  }

  String _src(String key) => "ComicSource.sources['" + key + "']";

  ComicCard? _card(dynamic value) {
    if (value is! Map) return null;
    final id = value['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    return ComicCard(
      id: id,
      title: value['title']?.toString() ?? '',
      coverUrl: value['cover']?.toString() ?? '',
    );
  }

  List<ComicCard> _cards(dynamic res) {
    final out = <ComicCard>[];
    _collectCards(res, out);
    return out;
  }

  /// 参考实现 的 explore 有三种返回形态：
  /// - multiPageComicList: {comics: [Comic], maxPage}
  /// - singlePageWithMultiPart: {分区名: [Comic]}
  /// - multiPartPage: [{title, comics: [Comic], viewMore}]  <- 之前漏了这个，
  ///   每个分区对象没有 id，被当成漫画跳过，所以 manga_dex/jm/picacg
  ///   全部 explore result 0 cards。
  void _collectCards(dynamic value, List<ComicCard> out) {
    if (value is Map) {
      final comics = value['comics'];
      if (comics is List) {
        _collectCards(comics, out);
        return;
      }
      var foundNested = false;
      for (final nested in value.values) {
        if (nested is List) {
          foundNested = true;
          _collectCards(nested, out);
        }
      }
      if (foundNested) return;
      final single = _card(value);
      if (single != null) out.add(single);
    } else if (value is List) {
      for (final item in value) {
        if (item is Map && item.containsKey('comics')) {
          _collectCards(item, out);
        } else {
          final card = _card(item);
          if (card != null) out.add(card);
        }
      }
    }
  }

  ComicSearchResult _page(dynamic raw, int page, {bool paged = true}) {
    final items = _cards(raw);
    final limit = raw is Map ? int.tryParse('${raw['maxPage'] ?? raw['totalPages']}') : null;
    // 部分源只返回列表，没有总页数。多试一页，由空页或整页重复终止。
    final more = paged && items.isNotEmpty && (limit == null || limit > page);
    return ComicSearchResult(items: items, page: page, totalPages: more ? limit ?? page + 1 : page);
  }

  // 只记每个分区最近一页的 ID。个别排行榜标记为多页，实际上总返回相同的卡片。
  final _lastPartition = <(String, int), ({int page, Set<String> ids, bool ended})>{};

  /// 首屏并发拉取所有可用分区后按原脚本顺序聚合，后续只请求可翻页的分区。
  Future<ComicSearchResult> explore(
    String key, {
    int page = 1,
    void Function(int index, ComicSearchResult result)? onPartition,
  }) async {
    final types = await _callJson(_src(key) + '.explore?.map(e => e.type) || []', reportFailure: true);
    final out = <ComicCard>[];
    final seen = <String>{};
    var hasMore = false;
    Object? failure;
    if (types is List) {
      final targets = <({int index, bool paged})>[];
      for (var i = 0; i < types.length; i++) {
        final type = types[i];
        final paged = type == 'multiPageComicList';
        if (!paged && (page > 1 || (type != 'singlePageWithMultiPart' && type != 'multiPartPage'))) continue;
        final section = (key, i);
        final previous = _lastPartition[section];
        if (page > 1 && previous != null && previous.ended && page > previous.page) continue;
        targets.add((index: i, paged: paged));
      }
      final results = await Future.wait<({int index, ComicSearchResult? result, Object? error})>(
        targets.map((target) async {
          try {
            final res = await _partition(key, target.index, page, target.paged);
            return (index: target.index, result: res, error: null);
          } catch (error) {
            return (index: target.index, result: null, error: error);
          }
        }),
      );
      for (final entry in results) {
        if (entry.error != null) {
          failure ??= entry.error;
          continue;
        }
        final result = entry.result;
        if (result == null) continue;
        final section = (key, entry.index);
        final previous = _lastPartition[section];
        final ids = result.items.map((item) => item.id).toSet();
        final repeated = previous != null && previous.page == page - 1 && previous.ids.containsAll(ids);
        final ended = repeated || ids.isEmpty || result.totalPages <= page;
        _lastPartition[section] = (page: page, ids: ids, ended: ended);
        if (ids.isEmpty || repeated) continue;
        if (!ended) hasMore = true;
        onPartition?.call(entry.index, result);
        for (final card in result.items) {
          if (seen.add(card.id)) out.add(card);
        }
      }
    }
    if (out.isEmpty && failure != null) throw failure;
    return ComicSearchResult(items: out, page: page, totalPages: hasMore ? page + 1 : page);
  }

  // 聚合推荐和点进单个分区可能相遇，两处只执行一次脚本。
  final _loading = <(String, int, int), Future<ComicSearchResult>>{};

  Future<ComicSearchResult> _partition(String key, int index, int page, bool paged) {
    if (!paged && page > 1) {
      return Future.value(ComicSearchResult(items: const [], page: page, totalPages: page));
    }
    final request = (key, index, page);
    return _loading.putIfAbsent(request, () {
      final arg = paged ? page.toString() : '';
      return _callJson('${_src(key)}.explore[$index].load($arg)', reportFailure: true)
          .then((raw) => _page(raw, page, paged: paged))
          .whenComplete(() { _loading.remove(request); });
    });
  }

  Future<ComicSearchResult> search(String key, String keyword, {int page = 1}) async {
    final source = _src(key);
    final raw = await _callJson(
      '$source.search?.load(${jsonEncode(keyword)}, [], $page)',
      reportFailure: true,
    );
    return _page(raw, page);
  }

  Future<ComicDetail> detail(String key, String id) async {
    if (!await _engine.init()) {
      throw StateError(_engine.error ?? 'VeneraX 引擎未就绪');
    }
    // loadInfo 返回的 chapters 是 JS Map，JSON.stringify 会把它变成 {}。
    // 照 参考实现 原版直接 await 原始结果：flutter_qjs 把 JS 对象/Map
    // 转成 Dart Map，章节才不会丢。
    final res = await _engine.eval(
        _src(key) + '.comic.loadInfo(' + jsonEncode(id) + ')');
    if (res is! Map) throw StateError('详情数据无效：$id');
    final title = res['title']?.toString() ?? id;
    final cover = res['cover']?.toString() ?? '';
    final chapters = <ComicChapter>[];
    void addChapter(String epId, String chapterTitle) {
      chapters.add(ComicChapter(
        // 章节 id 编码 comicId|epId，chapterImages 里再拆开。
        id: id + '|' + epId,
        number: chapters.length.toString(),
        title: chapterTitle,
        language: '',
        pages: 0,
      ));
    }
    void collectChapters(dynamic value) {
      if (value is! Map) return;
      value.forEach((key, val) {
        if (val is Map) {
          collectChapters(val); // 分组：{分组名: {uuid: 标题}}
        } else {
          // getChapters 是 eps.set(uuid, title)：key 才是 epId。
          addChapter(key.toString(), val.toString());
        }
      });
    }
    collectChapters(res['chapters']);
    // 源返回的 chapters 常按更新时间倒序，目录应按话号升序；
    // 从标题提取数字（第01話 / 第2卷 / 3.5），取不到的保持原顺序。
    final indexed = <MapEntry<int, ComicChapter>>[
      for (var i = 0; i < chapters.length; i++) MapEntry(i, chapters[i]),
    ];
    double orderOf(MapEntry<int, ComicChapter> entry) {
      final chapter = entry.value;
      final match = RegExp(r'(\d+(?:\.\d+)?)')
          .firstMatch(chapter.title.isEmpty ? chapter.number : chapter.title);
      if (match == null) return double.nan;
      return double.tryParse(match.group(1)!) ?? double.nan;
    }
    indexed.sort((a, b) {
      final left = orderOf(a);
      final right = orderOf(b);
      if (left.isNaN && right.isNaN) return a.key.compareTo(b.key);
      if (left.isNaN) return 1;
      if (right.isNaN) return -1;
      final byNumber = left.compareTo(right);
      return byNumber != 0 ? byNumber : a.key.compareTo(b.key);
    });
    chapters
      ..clear()
      ..addAll(indexed.map((entry) => entry.value));
    debugPrint('[VeneraX] detail chapters=' + chapters.length.toString() +
        ' first=' + (chapters.isEmpty ? 'none' : chapters.first.id));
    final tags = <ComicTag>[];
    final rawTags = res['tags'];
    if (rawTags is Map) {
      rawTags.forEach((type, values) {
        if (values is List) {
          for (final name in values) {
            tags.add(ComicTag(
              type: type.toString(),
              name: name.toString(),
              path: '',
            ));
          }
        }
      });
    }
    return ComicDetail(
      id: id,
      title: title,
      coverUrl: cover,
      pageCount: chapters.isEmpty ? 1 : 1,
      tags: tags,
      imageUrls: const [],
      artist: null,
      description: res['description']?.toString(),
      chapters: chapters,
    );
  }

  Future<List<String>> chapterImages(String key, String encodedId) async {
    debugPrint('[VeneraX] chapterImages encodedId=' + encodedId);
    final separator = encodedId.indexOf('|');
    if (separator < 0) return const <String>[];
    final comicId = encodedId.substring(0, separator);
    final epId = encodedId.substring(separator + 1);
    debugPrint('[VeneraX] loadEp comicId=' + comicId + ' epId=' + epId);
    try {
      final res = await _callJson(_src(key) +
          '.comic.loadEp(' + jsonEncode(comicId) + ', ' +
          jsonEncode(epId) + ')');
      debugPrint('[VeneraX] loadEp res type=' + res.runtimeType.toString() +
          ' images=' + (res is Map && res['images'] is List
              ? (res['images'] as List).length.toString()
              : 'none'));
      if (res is Map && res['images'] is List) {
        return (res['images'] as List)
            .map((item) => item.toString())
            .where((url) => url.isNotEmpty)
            .toList();
      }
    } catch (error) {
      debugPrint('[VeneraX] loadEp failed: ' + error.toString());
    }
    return const <String>[];
  }

  /// 当前源声明的 explore 分区列表，用于阅读页的分区筛选。
  Future<List<VeneraExploreSection>> exploreSections(String key) async {
    final raw = await _callJson(_src(key) +
        '.explore ? ' +
        _src(key) +
        '.explore.map((e, i) => ({index: i, title: e.title || ("分区" + (i + 1))})) : []');
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((item) => VeneraExploreSection(
              index: (item['index'] as num?)?.toInt() ?? 0,
              title: item['title']?.toString() ?? '',
            ))
        .toList();
  }

  /// 只取一个 explore 分区，不再把整源所有分区合并成一锅。
  Future<ComicSearchResult> explorePartition(
    String key,
    int index, {
    int page = 1,
  }) async {
    final type =
        (await _callJson(_src(key) + '.explore[' + index.toString() + '].type', reportFailure: true))
            .toString();
    return _partition(key, index, page, type == 'multiPageComicList');
  }

  /// category.parts 的分组与分类项：copy_manga 的「排行」「主题」就走这里。
  Future<List<VeneraCategoryItem>> categories(String key) async {
    final raw = await _callJson(
        _src(key) + '.category ? ' + _src(key) + '.category.parts : []');
    if (raw is! List) return const [];
    final out = <VeneraCategoryItem>[];
    for (final part in raw.whereType<Map>()) {
      final partName = part['name']?.toString() ?? '分类';
      final names = part['categories'];
      final params = part['categoryParams'];
      if (names is! List) continue;
      for (var i = 0; i < names.length; i++) {
        final param = (params is List && i < params.length)
            ? params[i]?.toString() ?? ''
            : '';
        out.add(VeneraCategoryItem(
          part: partName,
          name: names[i].toString(),
          param: param,
        ));
      }
    }
    return out;
  }

  /// 分类内容：兼容源脚本的动态 `optionLoader` 与旧的 `optionsLoader` 写法，
  /// 并把空分类参数转成 null，让各源按自己的默认参数处理。
  Future<ComicSearchResult> categoryComics(
    String key,
    VeneraCategoryItem item, {
    int page = 1,
  }) async {
    var options = <String>['', ''];
    try {
      final raw = await _callJson(
        '(async () => { '
        'const source = ${_src(key)}; '
        'const loader = source.optionLoader || '
        '(source.categoryComics && source.categoryComics.optionsLoader); '
        'if (loader) return await loader(${jsonEncode(item.name)}, '
        '${jsonEncode(item.param.isEmpty ? null : item.param)}); '
        'return (source.categoryComics && source.categoryComics.optionList) || '
        'source.optionList || []; '
        '})()',
      );
      if (raw is List) {
        options = raw.map((option) {
          if (option is Map && option['options'] is Map) {
            final values = option['options'] as Map;
            return values.isEmpty ? '' : values.keys.first.toString();
          }
          if (option is Map && option['options'] is List) {
            final values = option['options'] as List;
            final first = values.firstOrNull?.toString() ?? '';
            return first.split('-').first;
          }
          return '';
        }).toList();
      }
    } catch (_) {
      // 选项加载失败时退回空占位，分类本身仍可试。
    }
    final res = await _callJson(_src(key) +
        '.categoryComics.load(' +
        jsonEncode(item.name) +
        ', ' +
        jsonEncode(item.param.isEmpty ? null : item.param) +
        ', ' +
        jsonEncode(options) +
        ', ' +
        jsonEncode(page) +
        ')', reportFailure: true);
    return _page(res, page);
  }
}
