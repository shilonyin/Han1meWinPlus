import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../../data/local/comic_feed_cache.dart';
import '../../../l10n/app_localizations.dart';
import '../../data/local/comic_source_store.dart';
import '../../data/local/preferences_store.dart';
import '../../data/remote/comic_source_config.dart';
import '../../data/remote/web_comic_source_api.dart';
import '../../domain/models/comic.dart';
import 'venerax_source_loader.dart';
import 'venerax_js_engine.dart';

/// 一个已注册的漫画源（对应 参考实现 的 ComicSource）。
///
/// 源只声明「我能做什么」，抓取细节统一交给 WebComicSourceApi。
/// 新增站点只要导入一份 JSON 配置即可，不写代码。
class ComicSourceUpdate {
  const ComicSourceUpdate({
    required this.key,
    required this.url,
    required this.sha256,
  });

  final String key;
  final String url;
  final String sha256;
}

typedef ComicSourceUpdateCallback = Future<bool> Function(ComicSourceUpdate update);

/// 远程 JS 的信任边界：协议、内容摘要与用户确认，全部通过后才允许执行。
abstract final class ComicSourceTrust {
  static Uri validate(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      throw StateError('漫画源地址必须是有效的 HTTPS URL');
    }
    return uri;
  }

  static String digest(String script) =>
      sha256.convert(utf8.encode(script)).toString();

  static Future<bool> confirm(
    ComicSourceUpdate update,
    ComicSourceUpdateCallback? callback,
  ) async => callback == null ? false : callback(update);
}

class ManagedComicSource {
  const ManagedComicSource(this.config);

  final ComicSourceConfig config;

  String get key => config.id;
  String get name => config.name;

  /// 是否为 参考实现 的 JS 源（舍弃 参考实现 配置源后，全部都是）。
  bool get isVenera => config.kind == 'venera';

  /// 参考实现 源在 ComicSource.sources 里的 key。
  String get veneraKey => config.id.replaceFirst('venera:', '');

  /// 列表 / 发现页：参考实现 源天然支持；配置源需要站点地址和列表选择器。
  bool get canBrowse => isVenera ||
      (config.url.isNotEmpty &&
          (config.categoryListDom != null &&
              config.categoryListDom!.isNotEmpty));

  /// 详情页：参考实现 源用 comic.loadInfo，配置源才需要章节选择器。
  bool get canDetail => isVenera ||
      (config.chapterLinkDom != null && config.chapterLinkDom!.isNotEmpty);

  /// 章节图：需要 iframe/WebView 的源（useFrame=1）本版本还不支持。
  bool get canChapterImages => isVenera || config.useFrame == 0;

  /// 能力标签（「列表 / 详情 / 章节图」）。需要 l10n，因为文案跟语言走。
  String capabilityLabelWith(AppLocalizations l10n) {
    final parts = <String>[];
    if (canBrowse) parts.add(l10n.sourceCapabilityList);
    if (canDetail) parts.add(l10n.sourceCapabilityDetail);
    if (canChapterImages) parts.add(l10n.sourceCapabilityChapterImages);
    return parts.isEmpty ? l10n.sourceCapabilityConfigOnly : parts.join(' / ');
  }
}

/// 漫画源管理器（参照参考实现 的 ComicSourceManager）。
///
/// 注册全部已导入的源，由用户在「漫画源仓库」里选当前源；管理器只负责
/// 查找、排序、启停、持久化和单源失败隔离，不替用户做选择。
class ComicSourceManager extends ChangeNotifier {
  ComicSourceManager._();

  static final ComicSourceManager instance = ComicSourceManager._();

  /// 阅读页固定展示的两个源。其它源仍保留在源管理器里，供高级管理入口使用，
  /// 但不会出现在阅读页的外层切换栏。
  static const readingSourceKeys = <String>['venera:jm', 'venera:picacg'];

  static String readingSourceLabel(String key) => switch (key) {
    'venera:jm' => '禁漫',
    'venera:picacg' => 'Pica',
    _ => key,
  };

  // v2：舍弃 参考实现 后重选默认源（v1 里自动落到了依赖特殊域名的 jm）。
  static const String activeKey = 'comic_source_active_v2';
  static const String orderKey = 'comic_source_order_v1';
  static const String disabledKey = 'comic_source_disabled_v1';

  /// 所有源共用一个抓取器，复用 HttpClient 连接池。
  final WebComicSourceApi api = WebComicSourceApi();
  final VeneraSourceLoader _venera = VeneraSourceLoader();

  final List<ManagedComicSource> _sources = [];
  final Set<String> _disabled = <String>{};
  String? _activeId;
  Future<void>? _indexFuture;
  Future<void>? _initFuture;

  List<ManagedComicSource> get sources => List.unmodifiable(_sources);
  String? get activeId => _activeId;

  /// 阅读页固定的候选源，顺序与外层标签保持一致。
  List<ManagedComicSource> get readingSources => [
    for (final key in readingSourceKeys)
      if (find(key) case final source?) source,
  ];

  /// 对外展示的实际可用阅读源数量，与阅读页数据源切换栏保持同一口径。
  int get readingSourceCount => readingSources.length;

  /// 进入阅读页时把历史上选中的其它源切到固定源集合内。
  Future<void> ensureReadingSource() async {
    await ensureInit();
    final current = active;
    if (current != null && readingSourceKeys.contains(current.key)) return;
    for (final key in readingSourceKeys) {
      final source = find(key);
      if (source != null && isEnabled(key)) {
        await setActive(key);
        return;
      }
    }
  }

  // 只在切源或重载脚本时换代。调整源排序不应清掉正在看的内容。
  int _feedRevision = 0;
  int get feedRevision => _feedRevision;
  bool isActive(String key) => key == _activeId;
  bool isEnabled(String key) => !_disabled.contains(key);

  /// 当前源：被禁用或已删除时自动回到 null（调用方报「还没有选择漫画源」）。
  ManagedComicSource? get active {
    if (_activeId == null) return null;
    for (final source in _sources) {
      if (source.key == _activeId && isEnabled(source.key)) return source;
    }
    return null;
  }

  /// 主窗口首帧后预读目录和用户已选源，不运行源脚本或发起列表请求。
  Future<void> warmDirectory() => _indexFuture ??=
      _load(indexOnly: true).catchError((Object error, StackTrace trace) {
        _indexFuture = null;
        Error.throwWithStackTrace(error, trace);
      });

  /// 只初始化一次；多个页面同时首帧读取也只扫一遍磁盘。
  Future<void> ensureInit() {
    final running = _initFuture;
    if (running != null) return running;
    return _initFuture = warmDirectory().then((_) => _load(indexOnly: false))
        .catchError((Object error, StackTrace trace) {
          _initFuture = null;
          Error.throwWithStackTrace(error, trace);
        });
  }

  Future<void> _load({required bool indexOnly}) async {
    final configs = await loadActiveComicSourceConfigs(indexOnly: indexOnly);
    if (!indexOnly && active != null && configs.length == _sources.length && _feedRevision == 0) return;
    _sources
      ..clear()
      ..addAll(configs.map(ManagedComicSource.new));

    final prefs = PreferencesStore.instance;
    _activeId = await prefs.getString(activeKey);
    if (_activeId != null && _activeId!.isEmpty) _activeId = null;
    // 舍弃 参考实现 配置源后，默认启用第一个 参考实现 源；没有当前源时仓库层
    // 直接报「还没有选择漫画源」，首页就什么都看不到。
    if (_activeId == null && _sources.isNotEmpty && !indexOnly) {
      // 默认用真机实测能出 43 张卡的拷贝漫画（copy_manga）；
      // baozi 站点返回 403、picacg 需要登录，不能当默认源。
      final first = _sources.firstWhere(
        (source) => source.key == 'venera:copy_manga',
        orElse: () => _sources.firstWhere(
          (source) => source.canBrowse,
          orElse: () => _sources.first,
        ),
      );
      _activeId = first.key;
      try {
        await prefs.setString(activeKey, _activeId!);
      } catch (_) {}
    }

    final disabled = await prefs.getString(disabledKey);
    _disabled
      ..clear()
      ..addAll((disabled ?? '').split('|').where((e) => e.isNotEmpty));

    await _applyOrder(await prefs.getString(orderKey));
    notifyListeners();
  }

  /// 用户排序：只重排点名的 key，未点名的保持当前位置
  ///（对齐 参考实现 的 mergeOrder 语义，新增源不会被挤掉）。
  Future<void> _applyOrder(String? raw) async {
    if (raw == null || raw.isEmpty) return;
    final ordered = raw.split('|').where((e) => e.isNotEmpty).toList();
    final known = _sources.map((s) => s.key).toList();
    final moving = ordered.where(known.contains).toList();
    if (moving.isEmpty) return;
    final slots = <int>[];
    for (var i = 0; i < known.length; i++) {
      if (moving.contains(known[i])) slots.add(i);
    }
    final reordered = List<ManagedComicSource>.from(_sources);
    for (var i = 0; i < slots.length && i < moving.length; i++) {
      final source = _sources.firstWhere((s) => s.key == moving[i]);
      reordered[slots[i]] = source;
    }
    _sources
      ..clear()
      ..addAll(reordered);
  }

  ManagedComicSource? find(String key) {
    for (final source in _sources) {
      if (source.key == key) return source;
    }
    return null;
  }

  Future<void> setActive(String? key) async {
    if (_activeId == key) return;
    _activeId = key;
    _feedRevision++;
    try {
      await PreferencesStore.instance.setString(activeKey, key ?? '');
    } catch (_) {}
    // 换源后上一个源的列表不该再出现：阅读区按「先显示缓存、后台刷新」工作，
    // 不清掉的话进阅读区会先闪一下旧源的内容。
    try {
      await ComicFeedCache().clear();
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setEnabled(String key, bool enabled) async {
    if (enabled) {
      _disabled.remove(key);
    } else {
      _disabled.add(key);
      if (_activeId == key) {
        _activeId = null;
        _feedRevision++;
        try { await ComicFeedCache().clear(); } catch (_) {}
      }
    }
    try {
      await PreferencesStore.instance.setString(disabledKey, _disabled.join('|'));
      if (_activeId == null) {
        await PreferencesStore.instance.setString(activeKey, '');
      }
    } catch (_) {}
    notifyListeners();
  }

  /// 登录态：源仓库据此显示「已登录 / 未登录」徽标。
  bool loggedIn(String key) {
    final source = find(key);
    if (source == null || !source.isVenera) return false;
    return VeneraJsEngine.instance.isLoggedIn(source.veneraKey);
  }

  /// 连接状态：null=未检测，true=最近正常，false=最近异常。
  final Map<String, bool> _health = {};
  final Set<String> _checking = {};

  bool? healthOf(String key) => _health[key];
  bool isChecking(String key) => _checking.contains(key);

  /// 单源连接检测：拉首页，成功且非空记正常，否则记异常。
  Future<bool> checkSource(String key) async {
    final source = find(key);
    if (source == null || _checking.contains(key)) return false;
    _checking.add(key);
    notifyListeners();
    try {
      if (source.isVenera) {
        await VeneraJsEngine.instance.prepareSource(source.veneraKey);
        final cards = await _venera.explore(source.veneraKey);
        _health[key] = cards.items.isNotEmpty;
      } else {
        await api.fetchList(source.config, page: 1);
        _health[key] = true;
      }
    } catch (_) {
      _health[key] = false;
    }
    _checking.remove(key);
    notifyListeners();
    return _health[key] ?? false;
  }

  String get _sourceDir {
    final appData = Platform.environment['APPDATA'] ?? '';
    return '$appData/io.github.kyosee/venera/comic_source';
  }

  /// 从 URL 添加漫画源：HTTPS 校验 → 摘要确认 → 落盘 → 注册。
  Future<String> addSourceFromUrl(
    String url, {
    ComicSourceUpdateCallback? confirm,
  }) async {
    final uri = ComicSourceTrust.validate(url);
    final text = await VeneraJsEngine.instance.downloadText(uri.toString());
    final segments = uri.pathSegments;
    final name = segments.isEmpty ? 'source.js' : segments.last;
    final update = ComicSourceUpdate(
      key: name,
      url: uri.toString(),
      sha256: ComicSourceTrust.digest(text),
    );
    if (!await ComicSourceTrust.confirm(update, confirm)) {
      throw StateError('未确认漫画源 $name，已取消导入');
    }
    return addSourceFromText(text, name);
  }

  /// 从脚本内容添加：解析失败或重复 key 不会留下垃圾文件。
  Future<String> addSourceFromText(String text, String fileName) async {
    await ensureInit();
    if (!text.contains('extends ComicSource')) {
      throw StateError('不是有效的漫画源脚本');
    }
    final dir = Directory(_sourceDir);
    if (!await dir.exists()) await dir.create(recursive: true);
    final base = fileName.endsWith('.js') ? fileName : '$fileName.js';
    var file = File('${dir.path}/$base');
    var index = 1;
    while (await file.exists()) {
      file = File('${dir.path}/${base.replaceAll('.js', '_$index.js')}');
      index++;
    }
    await file.writeAsString(text);
    final parsed =
        await VeneraJsEngine.instance.loadSource(text, name: file.path);
    if (parsed == null) {
      await file.delete();
      throw StateError('脚本解析失败');
    }
    await reload();
    return parsed['name'] ?? parsed['key'] ?? base;
  }

  /// 检查更新：拉来源库 index，按 key 覆盖本地脚本并重新注册。
  Future<String> checkUpdates({ComicSourceUpdateCallback? confirm}) async {
    await ensureInit();
    final library =
        await PreferencesStore.instance.getString('comic_source_library_url');
    if (library == null || library.isEmpty) {
      throw StateError('请先在「来源库」里设置来源库地址');
    }
    final libraryUri = ComicSourceTrust.validate(library);
    final decoded = jsonDecode(
        await VeneraJsEngine.instance.downloadText(libraryUri.toString()));
    if (decoded is! List) throw StateError('来源库格式不正确');
    var updated = 0;
    var latest = 0;
    for (final entry in decoded) {
      if (entry is! Map) continue;
      final key = entry['key']?.toString() ?? '';
      final url = entry['url']?.toString() ?? '';
      if (key.isEmpty || url.isEmpty) continue;
      final existing = find('venera:$key');
      if (existing == null) continue;
      final version = entry['version']?.toString() ?? '';
      if (version.isNotEmpty &&
          VeneraJsEngine.instance.sourceVersion(key) == version) {
        latest++;
        continue;
      }
      try {
        final uri = ComicSourceTrust.validate(url);
        final js = await VeneraJsEngine.instance.downloadText(uri.toString());
        final update = ComicSourceUpdate(
          key: key,
          url: uri.toString(),
          sha256: ComicSourceTrust.digest(js),
        );
        if (!await ComicSourceTrust.confirm(update, confirm)) continue;
        final path = VeneraJsEngine.instance.sourceFilePath(key);
        if (path == null || path.isEmpty) continue;
        await File(path).writeAsString(js);
        await VeneraJsEngine.instance.loadSource(js, name: path);
        updated++;
      } catch (_) {}
    }
    await reload();
    return '已更新 $updated 个源，$latest 个已是最新';
  }

  /// 导入 / 删除源后重新扫描（对齐 参考实现 的 reload()）。
  Future<void> reload() async {
    _feedRevision++;
    _initFuture = null;
    await ensureInit();
  }

  Future<List<VeneraExploreSection>> exploreSections(String key) async {
    final source = find(key);
    if (source == null || !source.isVenera) return const [];
    await VeneraJsEngine.instance.prepareSource(source.veneraKey);
    return _venera.exploreSections(source.veneraKey);
  }

  Future<ComicSearchResult> explorePartition(String key, int index, {int page = 1}) async {
    final source = find(key);
    if (source == null || !source.isVenera) throw StateError('漫画源不可用');
    await VeneraJsEngine.instance.prepareSource(source.veneraKey);
    return _venera.explorePartition(source.veneraKey, index, page: page);
  }

  Future<List<VeneraCategoryItem>> categories(String key) async {
    final source = find(key);
    if (source == null || !source.isVenera) return const [];
    await VeneraJsEngine.instance.prepareSource(source.veneraKey);
    return _venera.categories(source.veneraKey);
  }

  Future<ComicSearchResult> categoryComics(
    String key,
    VeneraCategoryItem item, {
    int page = 1,
  }) async {
    final source = find(key);
    if (source == null || !source.isVenera) throw StateError('漫画源不可用');
    await VeneraJsEngine.instance.prepareSource(source.veneraKey);
    return _venera.categoryComics(source.veneraKey, item, page: page);
  }

  /// 懒探测某个源能否抓到列表；失败只返回 false，绝不抛到界面。
  Future<bool> probe(String key) async {
    await ensureInit();
    final source = find(key);
    if (source == null || !source.canBrowse) return false;
    try {
      final items = await api
          .fetchList(source.config)
          .timeout(const Duration(seconds: 10));
      return items.length >= 4;
    } catch (_) {
      return false;
    }
  }

  /// 登录能力：转发到 参考实现 的 QuickJS 源（account.login）。
  bool hasLogin(String key) {
    final source = find(key);
    if (source == null || !source.isVenera) return false;
    return VeneraJsEngine.instance.hasLogin(source.veneraKey);
  }

  Future<String?> login(String key, String account, String password) async {
    await ensureInit();
    final source = find(key);
    if (source == null || !source.isVenera) return '源不存在';
    await VeneraJsEngine.instance.prepareSource(source.veneraKey);
    return VeneraJsEngine.instance.login(
      source.veneraKey,
      account,
      password,
    );
  }

  Future<String?> logout(String key) async {
    await ensureInit();
    final source = find(key);
    if (source == null || !source.isVenera) return '源不存在';
    await VeneraJsEngine.instance.prepareSource(source.veneraKey);
    return VeneraJsEngine.instance.logout(source.veneraKey);
  }

  Future<ComicSearchResult> loadPage(
    String key, {
    int page = 1,
    Map<String, String> filter = const {},
    void Function(int index, ComicSearchResult result)? onPartition,
  }) async {
    await ensureInit();
    final source = find(key);
    if (source == null) throw StateError('源不存在：$key');
    try {
      if (source.isVenera) {
        await VeneraJsEngine.instance.prepareSource(source.veneraKey);
        final keyword = filter['q'] ?? '';
        final cards = keyword.isEmpty
            ? await _venera.explore(source.veneraKey, page: page, onPartition: onPartition)
            : await _venera.search(source.veneraKey, keyword, page: page);
        _health[key] = cards.items.isNotEmpty;
        return cards;
      }
      final result =
          await api.fetchList(source.config, filter: filter, page: page);
      _health[key] = true;
      return ComicSearchResult(items: result, page: page, totalPages: result.isEmpty ? page : page + 1);
    } catch (_) {
      _health[key] = false;
      rethrow;
    }
  }

  Future<ComicDetail> loadDetail(String key, String id) async {
    await ensureInit();
    final source = find(key);
    if (source == null) throw StateError('源不存在：$key');
    if (source.isVenera) {
      await VeneraJsEngine.instance.prepareSource(source.veneraKey);
      return _venera.detail(source.veneraKey, id);
    }
    return api.fetchDetail(source.config, id);
  }

  Future<List<String>> loadChapterImages(String key, String id) async {
    await ensureInit();
    final source = find(key);
    if (source == null) throw StateError('源不存在：$key');
    if (source.isVenera) {
      await VeneraJsEngine.instance.prepareSource(source.veneraKey);
      return _venera.chapterImages(source.veneraKey, id);
    }
    return api.fetchChapterImages(source.config, id);
  }
}
