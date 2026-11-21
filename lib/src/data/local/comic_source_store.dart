// ignore_for_file: prefer_interpolation_to_compose_strings
import 'dart:convert';
import 'dart:io' show Platform;

import '../../features/comics/venerax_js_engine.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../remote/comic_source_config.dart';
import 'json_store.dart';

/// 配置化漫画源的本地存储。
///
/// 文件格式与 Cmbok 的 `sources.json` 完全一致：
/// ```json
/// { "version": 1, "sources": [ {"type":"config","config":{...}} ] }
/// ```
/// 所以可以直接把 Cmbok 导出的源文件粘进来，也能把我们导出的文件给 Cmbok 用。
class ComicSourceStore {
  ComicSourceStore([JsonStore? store]) : _store = store ?? JsonStore();

  final JsonStore _store;
  static const _file = 'comic_sources.json';

  Future<List<ComicSourceConfig>> load() async {
    final data = await _store.read(_file);
    return _parseList(data['sources']);
  }

  Future<void> save(List<ComicSourceConfig> sources) =>
      _store.write(_file, {'version': 1, 'sources': sources.map((source) => source.toJson()).toList()});

  /// 导入一段 JSON 文本（Cmbok 的 `sources.json`、单个源、或裸数组都行）。
  ///
  /// 返回详细结果而不是「成功/失败」：UI 要能告诉用户到底是 JSON 语法错、
  /// 条目缺字段、还是已经导入过 —— 一句「JSON 无效」等于没说。
  Future<SourceImportOutcome> importJson(String text) async {
    if (looksLikeCmbokEncryptedPack(text)) {
      return const SourceImportOutcome(encrypted: true);
    }
    final decoded = _decode(text);
    if (decoded.error != null) {
      return SourceImportOutcome(syntaxError: decoded.error);
    }
    final parsed = _parseDecoded(decoded.value);
    if (parsed.isEmpty) {
      return const SourceImportOutcome(candidates: 0);
    }
    final existing = await load();
    final ids = existing.map((source) => source.id).toSet();
    final added = <ComicSourceConfig>[];
    var duplicates = 0;
    for (final source in parsed) {
      if (ids.add(source.id)) {
        added.add(source);
      } else {
        duplicates += 1;
      }
    }
    if (added.isNotEmpty) await save([...existing, ...added]);
    return SourceImportOutcome(added: added, candidates: parsed.length, duplicates: duplicates);
  }

  Future<void> remove(String id) async {
    final existing = await load();
    await save(existing.where((source) => source.id != id).toList());
  }

  /// 纯函数：把 JSON 文本解析成源列表，供导入与单测共用。
  static List<ComicSourceConfig> parseSourcesJson(String text) {
    final decoded = _decode(text);
    if (decoded.error != null) return const [];
    return _parseDecoded(decoded.value);
  }

  static _Decoded _decode(String text) {
    try {
      return _Decoded(value: jsonDecode(text));
    } catch (error) {
      return _Decoded(error: '$error');
    }
  }

  static List<ComicSourceConfig> _parseDecoded(Object? decoded) {
    if (decoded is List) {
      return decoded.map(ComicSourceConfig.tryParse).whereType<ComicSourceConfig>().toList();
    }
    if (decoded is Map) {
      final map = Map<String, dynamic>.from(decoded);
      final sources = map['sources'];
      if (sources is List) return _parseList(sources);
      final single = ComicSourceConfig.tryParse(map);
      if (single != null) return [single];
    }
    return const [];
  }

  static List<ComicSourceConfig> _parseList(Object? raw) {
    if (raw is! List) return const [];
    return raw.map(ComicSourceConfig.tryParse).whereType<ComicSourceConfig>().toList();
  }
}

/// 已导入的源列表；`comicSourcesProvider` 的依赖，导入后调用 invalidate 刷新。
/// 当前生效的漫画源清单。
///
/// 舍弃 Cmbok 的 comic_sources.json：数据源统一改用本机 VeneraX 安装的
/// comic_source/*.js（33 个），由 QuickJS 执行。这里只把已注册的源包装成
/// ComicSourceConfig 供仓库页展示，抓取逻辑全走 VeneraSourceLoader。
Future<List<ComicSourceConfig>> loadActiveComicSourceConfigs() async {
  final engine = VeneraJsEngine.instance;
  await engine.init();
  final appData = Platform.environment['APPDATA'];
  if (appData != null) {
    await engine.loadFromDirectory(
      appData + '/io.github.kyosee/venera/comic_source',
    );
  }
  return engine.sources.entries
      .map(
        (entry) => ComicSourceConfig(
          id: 'venera:' + entry.key,
          name: entry.value,
          url: '',
          kind: 'venera',
          categoryListDom: '.',
          categoryUrl: '/',
        ),
      )
      .toList();
}

final comicSourcesProvider =
    FutureProvider<List<ComicSourceConfig>>((ref) => loadActiveComicSourceConfigs());

/// 是否是 Cmbok 的加密源包。
///
/// 格式是 `CMS1` + 版本 + AES 密文，外面套一层 Base64。它**不是 JSON**，
/// 直接粘进来只会得到「Unexpected character at character 1」。
/// 这里的检测只为了给出可执行的提示，不做解密（密钥由 Cmbok 内部派生）。
bool looksLikeCmbokEncryptedPack(String text) {
  final t = text.trimLeft();
  if (t.startsWith('CMS1')) return true;
  // Base64 后的 CMS1 固定以 Q01TMQ 开头。
  return t.startsWith('Q01TMQ');
}

/// 一次导入的结果。字段分开是为了让 UI 能说清楚失败在哪一步。
class SourceImportOutcome {
  const SourceImportOutcome({
    this.added = const [],
    this.candidates = 0,
    this.duplicates = 0,
    this.syntaxError,
    this.encrypted = false,
  });

  /// 本次真正写进存储的源。
  final List<ComicSourceConfig> added;

  /// JSON 里被识别为「有效源」的条目数（缺 name / 缺地址的不算）。
  final int candidates;

  /// 因为 id 已存在而跳过的条目数。
  final int duplicates;

  /// JSON 语法错误原文；为 null 表示语法没问题。
  final String? syntaxError;

  /// 是 Cmbok 的加密源包（CMS1），不是 JSON —— 需要先用 Cmbok 导入。
  final bool encrypted;

  bool get isEmpty => added.isEmpty;
}

class _Decoded {
  const _Decoded({this.value, this.error});
  final Object? value;
  final String? error;
}
