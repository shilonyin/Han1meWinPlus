import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:package_info_plus/package_info_plus.dart';

import '../../core/app_identity.dart';
import '../../core/platform_service.dart';
import '../local/json_store.dart';

class UpdateInfo {
  const UpdateInfo({
    required this.tagName,
    required this.htmlUrl,
    required this.body,
    required this.createdAt,
    required this.downloadUrl,
    required this.prerelease,
    this.sha256,
  });

  final String tagName;
  final String htmlUrl;
  final String body;
  final String createdAt;
  final String downloadUrl;
  final bool prerelease;
  final String? sha256;

  Map<String, dynamic> toJson() => {
        'tagName': tagName,
        'htmlUrl': htmlUrl,
        'body': body,
        'createdAt': createdAt,
        'downloadUrl': downloadUrl,
        'prerelease': prerelease,
        if (sha256 case final value?) 'sha256': value,
      };

  static UpdateInfo? fromJson(Object? json) {
    if (json is! Map) return null;
    final tagName = '${json['tagName'] ?? ''}'.trim();
    if (tagName.isEmpty) return null;
    return UpdateInfo(
      tagName: tagName,
      htmlUrl: '${json['htmlUrl'] ?? ''}',
      body: '${json['body'] ?? ''}',
      createdAt: '${json['createdAt'] ?? ''}',
      downloadUrl: '${json['downloadUrl'] ?? ''}',
      prerelease: json['prerelease'] == true,
      sha256: json['sha256'] as String?,
    );
  }
}

class UpdateChecker {
  UpdateChecker(this._dio, {ReleaseCache? cache}) : _cache = cache;

  final Dio _dio;
  final ReleaseCache? _cache;

  /// 上一次取发布信息是否失败（网络不可用或额度用尽）。
  ///
  /// 失败时 [latestRelease]/[check] 会回退到缓存；调用方可以用它区分
  /// 「确实没有新版本」和「根本没查到」，避免给出误导提示。
  bool get lastCallFailed => _lastCallFailed;
  var _lastCallFailed = false;

  Future<UpdateInfo?> check({String? currentVersion}) async {
    try {
      final release = await latestRelease();
      if (release == null) return null;
      final installedVersion = currentVersion ?? (await PackageInfo.fromPlatform()).version;
      if (release.tagName.isEmpty || !_newer(release.tagName, installedVersion)) return null;
      return release;
    } catch (_) {
      return null;
    }
  }

  /// 取最新一次发布，不比较版本（用于「更新日志」；已是最新版本时也要看得到）。
  ///
  /// 带本地缓存与 `If-None-Match` 条件请求：内容没变时服务端返回 304，而 **304 不
  /// 计入 GitHub 的速率额度**，所以反复检查几乎不消耗额度；网络不可用或额度用尽
  /// （未认证只有每 IP 每小时 60 次）时回退到上一次缓存的结果。
  Future<UpdateInfo?> latestRelease() async {
    final cached = await _cache?.read();
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        'https://api.github.com/repos/$repoOwner/$repoName/releases/latest',
        options: Options(
          responseType: ResponseType.json,
          headers: {
            'Accept': 'application/vnd.github+json',
            'X-GitHub-Api-Version': '2022-11-28',
            // 校验清单请求失败不会改变发布信息的 ETag，下次仍要重试。
            if (cached?.etag != null && _normalizeSha256(cached?.info.sha256) != null)
              'If-None-Match': cached!.etag!,
          },
          // 304 表示缓存仍有效，按成功处理（Dio 默认会把 3xx 当异常抛）。
          validateStatus: (status) => status != null && (status == 304 || (status >= 200 && status < 300)),
        ),
      );
      if (response.statusCode == 304) {
        _lastCallFailed = false;
        return cached?.info;
      }
      final data = response.data;
      if (data == null) return cached?.info;
      final tag = '${data['tag_name'] ?? ''}'.trim();
      if (tag.isEmpty) return cached?.info;
      final assets = (data['assets'] as List? ?? const []).whereType<Map>().cast<Map>();
      final asset = await _selectAsset(assets);
      final downloadUrl = Platform.isMacOS
          ? '$repoUrl/releases/latest'
          : '${asset?['browser_download_url'] ?? ''}'.trim();
      final htmlUrl = '${data['html_url'] ?? ''}'.trim();
      final digest = await _resolveSha256(assets, asset, tag);
      final info = UpdateInfo(
        tagName: tag,
        htmlUrl: htmlUrl.isEmpty ? '$repoUrl/releases/tag/${Uri.encodeComponent(tag)}' : htmlUrl,
        body: '${data['body'] ?? ''}',
        createdAt: '${data['published_at'] ?? data['created_at'] ?? ''}',
        downloadUrl: downloadUrl.isNotEmpty || Platform.isAndroid ? downloadUrl : htmlUrl,
        prerelease: data['prerelease'] == true,
        sha256: digest,
      );
      await _writeCache(info, response.headers.value('etag'));
      _lastCallFailed = false;
      return info;
    } catch (_) {
      // 额度用尽/断网：先用不计额度的 Atom 源（信息最新），再退到上次缓存。
      final fallback = await _latestFromFeed();
      _lastCallFailed = fallback == null;
      return fallback ?? cached?.info;
    }
  }

  /// 无额度兜底：从 `releases.atom` 取最新一次发布。
  ///
  /// 这个源由 github.com 直接提供，不占用 REST API 每 IP 每小时 60 次的额度，
  /// 所以额度用尽时仍能拿到版本号与更新说明（正文是 HTML，转成纯文本显示）。
  /// 免额度路径拿不到资产列表，Windows 下载地址按安装包名约定拼出。
  Future<UpdateInfo?> _latestFromFeed() async {
    if (!Platform.isWindows) return null;
    try {
      final response = await _dio.get<String>(
        '$repoUrl/releases.atom',
        options: Options(responseType: ResponseType.plain, headers: {'Accept': 'application/atom+xml, text/xml, */*'}),
      );
      final entry = RegExp(r'<entry>(.*?)</entry>', dotAll: true).firstMatch(response.data ?? '')?.group(1);
      if (entry == null) return null;
      final tag = RegExp(r'/releases/tag/([^"<\s]+)').firstMatch(entry)?.group(1)?.trim() ?? '';
      if (tag.isEmpty) return null;
      final content = RegExp(r'<content[^>]*>(.*?)</content>', dotAll: true).firstMatch(entry)?.group(1) ?? '';
      // 保证安装包与校验清单来自同一个版本，避免检查和下载之间 latest 变化。
      final releaseDir = '$repoUrl/releases/download/${Uri.encodeComponent(tag)}';
      const installerName = '$installerBaseName.exe';
      return UpdateInfo(
        tagName: tag,
        htmlUrl: RegExp(r'<link rel="alternate"[^>]*href="([^"]+)"').firstMatch(entry)?.group(1) ?? '$repoUrl/releases/tag/$tag',
        body: _htmlToText(_unescapeXml(content)),
        createdAt: RegExp(r'<updated>(.*?)</updated>').firstMatch(entry)?.group(1) ?? '',
        downloadUrl: '$releaseDir/$installerName',
        prerelease: false,
        sha256: await _resolveSha256FromUrl('$releaseDir/SHA256SUMS.txt', installerName),
      );
    } catch (_) {
      return null;
    }
  }

  /// 缓存落盘失败（磁盘/权限等）不影响本次结果。
  Future<void> _writeCache(UpdateInfo info, String? etag) async {
    try {
      await _cache?.write(info, etag);
    } catch (_) {}
  }

  Future<String?> _resolveSha256(
    Iterable<Map> assets,
    Map? installer,
    String tag,
  ) async {
    if (installer == null) return null;
    final fromDigest = _normalizeSha256(installer['digest']);
    if (fromDigest != null) return fromDigest;
    final installerName = '${installer['name'] ?? ''}'.trim();
    Map? checksumAsset;
    for (final candidate in assets) {
      final name = '${candidate['name'] ?? ''}'.trim().toLowerCase();
      if (name == 'sha256sums.txt') {
        checksumAsset = candidate;
        break;
      }
      if (const {'sha256sums', 'checksums.txt', 'checksums.sha256'}.contains(name)) {
        checksumAsset ??= candidate;
      }
    }
    final checksumUrl = '${checksumAsset?['browser_download_url'] ?? ''}'.trim();
    return _resolveSha256FromUrl(
      checksumUrl.isNotEmpty
          ? checksumUrl
          : '$repoUrl/releases/download/${Uri.encodeComponent(tag)}/SHA256SUMS.txt',
      installerName,
    );
  }

  Future<String?> _resolveSha256FromUrl(String url, String installerName) async {
    if (url.trim().isEmpty || installerName.trim().isEmpty) return null;
    try {
      final response = await _dio.get<String>(
        url,
        options: Options(
          responseType: ResponseType.plain,
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 8),
          validateStatus: (status) =>
              status != null && status >= 200 && status < 300,
        ),
      );
      return _parseSha256Sums(response.data ?? '', installerName);
    } on DioException catch (error) {
      debugPrint('[update] 校验清单请求失败 ${error.type.name} HTTP ${error.response?.statusCode}');
      return null;
    }
  }

  static String? _normalizeSha256(Object? raw) {
    if (raw == null) return null;
    return RegExp(r'^(?:sha256:)?([0-9a-f]{64})$').firstMatch('$raw'.trim().toLowerCase())?.group(1);
  }

  static String? _parseSha256Sums(String text, String installerName) {
    final target = _basename(installerName).toLowerCase();
    final matches = <String>{};
    for (final rawLine in text.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final hashFirst = RegExp(
        r'^([0-9a-fA-F]{64})\s+[*]?(.+?)\s*$',
      ).firstMatch(line);
      if (hashFirst != null &&
          _basename(hashFirst.group(2)!).toLowerCase() == target) {
        matches.add(hashFirst.group(1)!.toLowerCase());
        continue;
      }
      final nameFirst = RegExp(
        r'^(.+?)\s+([0-9a-fA-F]{64})\s*$',
      ).firstMatch(line);
      if (nameFirst != null &&
          _basename(nameFirst.group(1)!).toLowerCase() == target) {
        matches.add(nameFirst.group(2)!.toLowerCase());
        continue;
      }
      final openssl = RegExp(
        r'^SHA256\s*\((.+)\)\s*=\s*([0-9a-fA-F]{64})$',
        caseSensitive: false,
      ).firstMatch(line);
      if (openssl != null &&
          _basename(openssl.group(1)!).toLowerCase() == target) {
        matches.add(openssl.group(2)!.toLowerCase());
      }
    }
    return matches.length == 1 ? matches.single : null;
  }

  /// 供回归测试验证常见 SHA256SUMS 文件格式。
  @visibleForTesting
  static String? parseSha256SumsForTest(String text, String installerName) =>
      _parseSha256Sums(text, installerName);

  static String _basename(String value) =>
      value.replaceAll('\\', '/').split('/').last.trim();

  Future<Map?> _selectAsset(Iterable<Map> assets) async {
    if (Platform.isAndroid) {
      final abi = await PlatformService.androidUpdateAbi();
      final variant = switch (abi) {
        'arm64-v8a' => 'arm64',
        'armeabi-v7a' => 'arm32',
        'x86_64' => 'x64',
        _ => null,
      };
      return variant == null
          ? null
          : assets
              .where((asset) => '${asset['name'] ?? ''}'.toLowerCase() == 'android.$variant.apk')
              .firstOrNull;
    }
    return switch (Platform.operatingSystem) {
      'linux' => _firstMatching(assets, const ['.tar.gz', '.tar.xz', '.deb']),
      'windows' => _windowsAsset(assets),
      'ios' => _firstMatching(assets, const ['.ipa']),
      'macos' => _firstMatching(assets, const ['.dmg']),
      _ => null,
    };
  }

  Map? _windowsAsset(Iterable<Map> assets) {
    final exes = assets
        .where((asset) => '${asset['name'] ?? ''}'.toLowerCase().endsWith('.exe'))
        .toList(growable: false);
    if (exes.isEmpty) return null;
    return exes.firstWhere(
      (asset) {
        final name = '${asset['name'] ?? ''}'.toLowerCase();
        return name.contains('setup') || name.contains('installer');
      },
      orElse: () => exes.first,
    );
  }

  Map? _firstMatching(Iterable<Map> assets, List<String> suffixes) {
    for (final suffix in suffixes) {
      final match = assets
          .where((asset) => '${asset['name'] ?? ''}'.toLowerCase().endsWith(suffix))
          .firstOrNull;
      if (match != null) return match;
    }
    return null;
  }

  bool _newer(String remote, String local) {
    final remoteParts = _parts(remote);
    final localParts = _parts(local);
    for (var index = 0; index < 3; index++) {
      if (remoteParts[index] != localParts[index]) {
        return remoteParts[index] > localParts[index];
      }
    }
    return false;
  }

  List<int> _parts(String value) {
    final parts = value
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split('-')
        .first
        .split('+')
        .first
        .split('.');
    return List.generate(
      3,
      (index) => index < parts.length ? int.tryParse(parts[index]) ?? 0 : 0,
    );
  }
}

/// 还原 Atom 正文里被转义的 HTML 实体。
String _unescapeXml(String value) => value
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&apos;', "'")
    .replaceAll('&amp;', '&');

/// 把发布说明的 HTML 转成 **Markdown**（复用已有的 html 包，不引新依赖）。
///
/// 不能只取 `body.text`：那样会把 `<h2>` / `<ul><li>` / `<table>` 的层级全丢掉，
/// 界面上只剩一堆挤在一起的纯文本（用户反馈「全都挤到一块」）。
/// GitHub 的 Atom feed 里 body 是完整的 HTML。
/// 转成 Markdown 之后 `parseReleaseNotes` 才认得出结构。
String _htmlToText(String html) {
  final body = html_parser.parse(html).body;
  if (body == null) return '';
  final out = StringBuffer();
  void walk(dom.Node node, {int listDepth = 0}) {
    if (node is dom.Element) {
      final tag = node.localName?.toLowerCase() ?? '';
      switch (tag) {
        case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
          final level = int.parse(tag.substring(1));
          out.write('\n${'#' * level} ${_inlineText(node).trim()}\n\n');
          return;
        case 'li':
          out.write('${'  ' * listDepth}- ${_inlineText(node).trim()}\n');
          return;
        case 'ul' || 'ol':
          for (final child in node.nodes) {
            walk(child, listDepth: listDepth + 1);
          }
          out.write('\n');
          return;
        case 'table':
          _writeTable(out, node);
          return;
        case 'p' || 'div' || 'blockquote':
          final text = _inlineText(node).trim();
          if (text.isNotEmpty) out.write('$text\n\n');
          return;
        case 'br':
          out.write('\n');
          return;
        case 'strong' || 'b':
          out.write('**${node.text.trim()}**');
          return;
        case 'code' || 'tt':
          out.write('`${node.text.trim()}`');
          return;
        case 'a':
          final href = node.attributes['href'] ?? '';
          final label = node.text.trim();
          if (label.isEmpty) return;
          // 链接标签自己就是 URL 时（CI 生成的 `v2.0.0...v2.0.1`）直接写裸链接，
          // 省掉一层 `[url](url)` 的冗余。
          out.write(href.isEmpty ? label : (label == href ? href : '[$label]($href)'));
          return;
      }
    }
    for (final child in node.nodes) {
      walk(child, listDepth: listDepth);
    }
  }

  walk(body);
  return out
      .toString()
      .split('\n')
      .map((line) => line.trimRight())
      .where((line) => line.trim().isNotEmpty)
      .join('\n');
}

/// 一个元素里的行内文本：子元素按 [_htmlToText] 的行内规则展开，其余取文本。
String _inlineText(dom.Node node) {
  final out = StringBuffer();
  for (final child in node.nodes) {
    if (child is dom.Element) {
      final tag = child.localName?.toLowerCase() ?? '';
      final text = child.text.trim();
      if (text.isEmpty) continue;
      switch (tag) {
        case 'strong' || 'b':
          out.write('**$text**');
        case 'code' || 'tt':
          out.write('`$text`');
        case 'a':
          final href = child.attributes['href'] ?? '';
          out.write(href.isEmpty || href == text ? text : '[$text]($href)');
        case 'br':
          out.write('\n');
        default:
          out.write(text);
      }
    } else {
      out.write(child.text ?? '');
    }
  }
  return out.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// 表格 → Markdown 表格（首行当表头）。
///
/// 分隔行必须写出来：`parseReleaseNotes` 靠 `| --- |` 那一行认出表格。
void _writeTable(StringBuffer out, dom.Element table) {
  final rows = <List<String>>[];
  for (final row in table.querySelectorAll('tr')) {
    final cells = row.querySelectorAll('th, td').map((cell) => _inlineText(cell)).toList();
    if (cells.isNotEmpty) rows.add(cells);
  }
  if (rows.isEmpty) return;
  final columns = rows.map((row) => row.length).reduce((a, b) => a > b ? a : b);
  for (var i = 0; i < rows.length; i++) {
    final cells = [...rows[i], ...List.filled(columns - rows[i].length, '')];
    out.write('| ${cells.join(' | ')} |\n');
    // 表头之后补分隔行。
    if (i == 0) out.write('| ${List.filled(columns, '---').join(' | ')} |\n');
  }
  out.write('\n');
}

/// 最近一次成功获取的发布信息及它的 ETag。
class CachedRelease {
  const CachedRelease({required this.info, this.etag});

  final UpdateInfo info;
  final String? etag;
}

/// 发布信息缓存（`release_cache.json`）。
class ReleaseCache {
  ReleaseCache([JsonStore? store]) : _store = store ?? JsonStore();

  final JsonStore _store;
  static const _fileName = 'release_cache.json';

  Future<CachedRelease?> read() async {
    final json = await _store.read(_fileName);
    final info = UpdateInfo.fromJson(json['release']);
    if (info == null) return null;
    final etag = '${json['etag'] ?? ''}';
    return CachedRelease(info: info, etag: etag.isEmpty ? null : etag);
  }

  Future<void> write(UpdateInfo info, String? etag) => _store.write(_fileName, {'etag': etag, 'release': info.toJson()});
}

/// 全局共享的更新检查器（带缓存），避免每个调用点各建一个实例。
final updateCheckerProvider = Provider<UpdateChecker>((ref) => UpdateChecker(Dio(), cache: ReleaseCache()));
