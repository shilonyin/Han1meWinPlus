import 'package:flutter/foundation.dart';

/// Cmbok 式「配置化漫画源」定义。
///
/// 字段与 Cmbok 的 `manga_source.json` / `sources.json` 一一对应（共 21 个），
/// 详见 `docs/cmbok-reference.md` §5.3。设计目标是：**不写代码就能接入一个新站**，
/// 只要目标站的列表/详情/章节是 HTML，就能用一批 CSS 选择器描述出来。
///
/// 与 Cmbok 的差异：`imgDecodeScript` 需要 QuickJS 执行，本版本只保存不执行；
/// 图片直接走 `imgDom` 选出来的 `src`。
@immutable
class ComicSourceConfig {
  const ComicSourceConfig({
    required this.id,
    required this.name,
    required this.url,
    this.icon,
    this.kind = 'config',
    this.useFrame = 0,
    this.categories = const {},
    this.categoryUrl,
    this.categoryPageUrl,
    this.categoryPageSize,
    this.categoryPageStart = 0,
    this.categoryListDom,
    this.categoryCoverDom,
    this.categoryTitleDom,
    this.categoryUrlDom,
    this.home = const [],
    this.comicCoverDom,
    this.comicNameDom,
    this.comicAuthorDom,
    this.authorLabel,
    this.comicDescDom,
    this.comicTagsDom,
    this.chapterLinkDom,
    this.chapterNameDom,
    this.chapterUrlPattern,
    this.imgDom,
    this.imgDecodeScript,
    this.needsMagic = false,
    this.rawConfig = const {},
  });

  /// 源 id：`config:` + name（与 Cmbok 的派生规则一致）。
  final String id;
  final String name;
  /// 站点地址。Cmbok 的 api 源（copymanga / zaimanhua / manhuaren）这个字段是空串，
  /// 真实地址在 `config.base`；`tryParse` 会把 base 合并进来。
  final String url;
  final String? icon;

  /// `config`（网页源，可用 CSS 选择器抓）或 `api`（写死的协议引擎，只能存不能抓）。
  final String kind;

  /// 是否在 iframe/WebView 里请求（1 = 是）。部分站点必须走浏览器环境。
  final int useFrame;

  /// 发现页筛选：`{分组键: {title, options: [{value, name}]}}`。
  final Map<String, dynamic> categories;
  final String? categoryUrl;

  /// 分类后续页的 URL 模板（Cmbok 2.0.12 新增）。
  /// 第一页用 [categoryUrl]，之后用这个，里面用 `{page}` 占位。
  final String? categoryPageUrl;
  final int? categoryPageSize;

  /// 页码起始偏移（Cmbok 的 `category_page_start`）。
  final int categoryPageStart;
  final String? categoryListDom;
  final String? categoryCoverDom;
  final String? categoryTitleDom;
  final String? categoryUrlDom;

  /// 首页分区：`[{id, title, url, listIndex}]`。
  final List<dynamic> home;

  final String? comicCoverDom;
  final String? comicNameDom;
  final String? comicAuthorDom;
  final String? authorLabel;
  final String? comicDescDom;
  final String? comicTagsDom;
  final String? chapterLinkDom;
  final String? chapterNameDom;
  final String? chapterUrlPattern;

  /// 章节页里漫画图片的选择器（Cmbok 网页源四个必填字段之一）。
  final String? imgDom;

  /// Cmbok 用 QuickJS 执行的图片解密脚本；本版本只保存，不执行。
  final String? imgDecodeScript;

  /// Cmbok 的 `needsMagic`：该源需要额外处理（推测是 JS 注入/反爬）。
  final bool needsMagic;

  /// 原始 `config` JSON（含本类还没建模的字段）。
  ///
  /// Cmbok 2.0.12 起源格式扩展了 `img_script` / `search_url` / `recommend_*` /
  /// `use_webview_fetch` 等十几个字段。只按已知字段读写的化，导入后再导出会
  /// 把它们全丢掉 —— 用户拿我们的导出文件回 Cmbok 就少了一半配置。
  /// 这里原样保留，`toJson` 以它为底再覆盖已知字段。
  final Map<String, dynamic> rawConfig;

  /// 是否有足够字段支撑「首页列表 → 详情 → 章节」这条主链路。
  bool get canBrowse =>
      (categoryListDom != null && categoryUrl != null) ||
      home.isNotEmpty;

  /// 从 Cmbok 的 `{type:"config", config:{...}}` 或我们的扁平格式解析。
  ///
  /// 两种输入都接受：Cmbok 导出的 `sources.json` 每一项外层带 `type`/`config`，
  /// 我们自己的存档是扁平的。识别不了就返回 null，由调用方报错。
  static ComicSourceConfig? tryParse(Object? raw) {
    if (raw is! Map) return null;
    try {
      return _parseMap(raw);
    } catch (_) {
      // 任何一个字段类型不对（Cmbok 的 categories 有的源是 List、
      // home 有的是 Map）都只跳过这一条，不能让整次导入抛异常。
      return null;
    }
  }

  static ComicSourceConfig? _parseMap(Map raw) {
    final map = Map<String, dynamic>.from(raw);
    Map<String, dynamic> cfg;
    if (map['type'] == 'config' && map['config'] is Map) {
      cfg = Map<String, dynamic>.from(map['config'] as Map);
    } else if (map['config'] is Map && map['name'] == null) {
      cfg = Map<String, dynamic>.from(map['config'] as Map);
    } else {
      cfg = map;
    }
    final name = (cfg['name'] as String?)?.trim();
    final url = (cfg['url'] as String?)?.trim() ?? '';
    final type = (map['type'] as String?) ?? 'config';
    if (name == null || name.isEmpty) return null;
    // 网页源必须有可抓的地址；api 源允许为空（协议引擎自带 base）。
    final base = (cfg['base'] as String?)?.trim() ?? '';
    if (type != 'api' && url.isEmpty && base.isEmpty) return null;
    final id = (cfg['id'] as String?)?.trim();
    return ComicSourceConfig(
      id: (id != null && id.isNotEmpty)
          ? id
          : '${type == 'api' ? 'api' : 'config'}:$name',
      name: name,
      // api 源的 url 通常是空的，真实地址在 base；网页源两者取其一。
      url: url.isNotEmpty ? url : ((cfg['base'] as String?)?.trim() ?? ''),
      icon: cfg['icon'] as String?,
      kind: type,
      useFrame: (cfg['use_frame'] as num?)?.toInt() ?? 0,
      categories: _asMap(cfg['categories']),
      categoryUrl: cfg['category_url'] as String?,
      categoryPageUrl: cfg['category_page_url'] as String?,
      categoryPageSize: (cfg['category_page_size'] as num?)?.toInt(),
      categoryPageStart: (cfg['category_page_start'] as num?)?.toInt() ?? 0,
      categoryListDom: cfg['category_list_dom'] as String?,
      categoryCoverDom: cfg['category_cover_dom'] as String?,
      categoryTitleDom: cfg['category_title_dom'] as String?,
      categoryUrlDom: cfg['category_url_dom'] as String?,
      home: _asList(cfg['home']),
      comicCoverDom: cfg['comic_cover_dom'] as String?,
      comicNameDom: cfg['comic_name_dom'] as String?,
      comicAuthorDom: cfg['comic_author_dom'] as String?,
      authorLabel: cfg['author_label'] as String?,
      comicDescDom: cfg['comic_desc_dom'] as String?,
      comicTagsDom: cfg['comic_tags_dom'] as String?,
      chapterLinkDom: cfg['chapter_link_dom'] as String?,
      chapterNameDom: cfg['chapter_name_dom'] as String?,
      chapterUrlPattern: cfg['chapter_url_pattern'] as String?,
      imgDom: cfg['img_dom'] as String?,
      imgDecodeScript: cfg['img_decode_script'] as String?,
      needsMagic: map['needsMagic'] == true,
      rawConfig: cfg,
    );
  }

  /// Cmbok 的字段类型并不严格：`categories` 有的是 Map、有的是 List，
  /// `home` 也有 Map/List 两种。这里统一做安全转换，类型不对就退回空值。
  static Map<String, dynamic> _asMap(Object? value) {
    if (value is Map) return Map<String, dynamic>.from(value);
    return const {};
  }

  static List<dynamic> _asList(Object? value) =>
      value is List ? value : const [];

  /// 导出成 Cmbok 完全兼容的结构，便于和其它 Cmbok 用户交换源。
  Map<String, dynamic> toCmbokJson() => {
        'type': kind,
        'config': {
          'name': name,
          'url': url,
          if (icon != null) 'icon': icon,
          'use_frame': useFrame,
          if (categories.isNotEmpty) 'categories': categories,
          if (categoryUrl != null) 'category_url': categoryUrl,
          if (categoryPageUrl != null) 'category_page_url': categoryPageUrl,
          if (categoryPageSize != null) 'category_page_size': categoryPageSize,
          if (categoryPageStart != 0) 'category_page_start': categoryPageStart,
          if (categoryListDom != null) 'category_list_dom': categoryListDom,
          if (categoryCoverDom != null) 'category_cover_dom': categoryCoverDom,
          if (categoryTitleDom != null) 'category_title_dom': categoryTitleDom,
          if (categoryUrlDom != null) 'category_url_dom': categoryUrlDom,
          if (home.isNotEmpty) 'home': home,
          if (comicCoverDom != null) 'comic_cover_dom': comicCoverDom,
          if (comicNameDom != null) 'comic_name_dom': comicNameDom,
          if (comicAuthorDom != null) 'comic_author_dom': comicAuthorDom,
          if (authorLabel != null) 'author_label': authorLabel,
          if (comicDescDom != null) 'comic_desc_dom': comicDescDom,
          if (comicTagsDom != null) 'comic_tags_dom': comicTagsDom,
          if (chapterLinkDom != null) 'chapter_link_dom': chapterLinkDom,
          if (chapterNameDom != null) 'chapter_name_dom': chapterNameDom,
          if (chapterUrlPattern != null) 'chapter_url_pattern': chapterUrlPattern,
          if (imgDom != null) 'img_dom': imgDom,
          if (imgDecodeScript != null) 'img_decode_script': imgDecodeScript,
        },
        if (needsMagic) 'needsMagic': true,
      };

  /// 存我们自己的档：扁平 + 带 id，读回时不用再派生。
  Map<String, dynamic> toJson() {
    // 以原始 config 为底，再覆盖我们建模过的字段：
    // 这样 Cmbok 新增的、本类还不认识的字段也能原样带出去。
    final cfg = Map<String, dynamic>.from(rawConfig);
    cfg.addAll(Map<String, dynamic>.from(
      toCmbokJson()['config'] as Map,
    ));
    cfg['id'] = id;
    return {
      'type': kind,
      'config': cfg,
      if (needsMagic) 'needsMagic': true,
    };
  }

  ComicSourceConfig copyWith({String? name, String? url}) => ComicSourceConfig(
        id: id,
        name: name ?? this.name,
        url: url ?? this.url,
        icon: icon,
        useFrame: useFrame,
        categories: categories,
        categoryUrl: categoryUrl,
        categoryPageUrl: categoryPageUrl,
        categoryPageSize: categoryPageSize,
        categoryPageStart: categoryPageStart,
        categoryListDom: categoryListDom,
        categoryCoverDom: categoryCoverDom,
        categoryTitleDom: categoryTitleDom,
        categoryUrlDom: categoryUrlDom,
        home: home,
        comicCoverDom: comicCoverDom,
        comicNameDom: comicNameDom,
        comicAuthorDom: comicAuthorDom,
        authorLabel: authorLabel,
        comicDescDom: comicDescDom,
        comicTagsDom: comicTagsDom,
        chapterLinkDom: chapterLinkDom,
        chapterNameDom: chapterNameDom,
        chapterUrlPattern: chapterUrlPattern,
        imgDom: imgDom,
        imgDecodeScript: imgDecodeScript,
        needsMagic: needsMagic,
      );
}
