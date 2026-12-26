// ignore_for_file: prefer_interpolation_to_compose_strings, unnecessary_import, unused_import
import 'dart:convert';
import 'dart:math' as math;
import 'package:crypto/crypto.dart' as crypto;
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:html/dom.dart' as html_dom;
import 'package:pointycastle/export.dart' as pc;

import '../../data/remote/windows_http_overrides.dart';
import 'comic_http_transport.dart';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_qjs/flutter_qjs.dart';

/// 参考实现 漫画源的 QuickJS 运行时（参照参考实现 的 js_engine.dart）。
/// 源是 comic_source 目录下的 js，靠 assets/venerax_init.js 里定义的
/// ComicSource / Network / Convert 全局对象运行；JS 通过 sendMessage 回调 Dart。
class VeneraJsEngine {
  VeneraJsEngine._();
  static final VeneraJsEngine instance = VeneraJsEngine._();

  FlutterQjs? _engine;
  bool _ready = false;
  Future<bool>? _initFuture;
  String? _error;
  String? _dataDir;
  final Map<String, String> _filePaths = {};
  final Map<String, String> _versions = {};

  /// 源脚本声明的版本号，检查更新时与来源库比对。
  String sourceVersion(String key) => _versions[key] ?? '';

  /// 源脚本落盘路径，更新时按原路径覆盖，不产生重复文件。
  String? sourceFilePath(String key) => _filePaths[key];
  final Map<String, Map<String, dynamic>> _data = {};
  final Map<String, String> _meta = {};
  /// 每个源 settings 里各 option 的默认值，供 load_setting 返回。
  final Map<String, Map<String, dynamic>> _settings = {};
  final CookieJar _cookieJar = CookieJar();
  // 照抄 参考实现 的 handleHtmlCallback：HtmlDocument.parse / querySelector
  // 等 API 需要一个文档 -> 元素 id 的映射表。
  final Map<int, html_dom.Document> _htmlDocuments = {};
  final Map<int, Map<int, html_dom.Element>> _htmlElements = {};
  int _nextElementId = 1;
  /// 声明了 account.login 的源 key（实例化时判定，避免 build 里 eval）。
  final Set<String> _loginSources = {};

  bool get ready => _ready;
  String? get error => _error;
  Map<String, String> get sources => Map.unmodifiable(_meta);

  Future<bool> init() {
    final running = _initFuture;
    if (running != null) return running;
    return _initFuture = _doInit();
  }

  Future<bool> _doInit() async {
    if (_ready) return true;
    try {
      _engine = FlutterQjs();
      _engine!.dispatch();
      final setGlobal = _engine!.evaluate(
        '(key, value) => { this[key] = value; }',
      ) as JSInvokable;
      setGlobal(['sendMessage', _receiver]);
      setGlobal(['appVersion', '3.0.0']);
      setGlobal.free();
      final initJs = await rootBundle.loadString('assets/venerax_init.js');
      _engine!.evaluate(initJs, name: '<venerax_init>');
      _ready = true;
      return true;
    } catch (error) {
      _error = error.toString();
      debugPrint('[VeneraX] init failed: ' + _error!);
      try {
        _engine?.close();
      } catch (_) {}
      _engine = null;
      _initFuture = null;
      return false;
    }
  }

  dynamic _receiver(dynamic message) {
    if (message is! Map) return null;
    final key = message['key']?.toString() ?? '';
    final dataKey = message['data_key']?.toString() ?? '';
    final settingKey = message['setting_key']?.toString() ?? '';
    final method = message['method']?.toString() ?? '';
    switch (method) {
      case 'log':
        return null;
      case 'delay':
        return Future.delayed(
          Duration(milliseconds: (message['time'] as num?)?.toInt() ?? 0),
        );
      case 'load_data':
        return _data[key]?[dataKey];
      case 'save_data':
        _data.putIfAbsent(key, () => {})[dataKey] = message['data'];
        return _writeSourceData(key);
      case 'delete_data':
        _data[key]?.remove(dataKey);
        return _writeSourceData(key);
      case 'load_setting':
        // 关键：sendMessage 是 JS 调 Dart 的回调，这里再 eval 会重入
        // QuickJS 运行时，picacg 的 load() 就会 native 爆栈(0xc00000fd)。
        // 所有值都在 loadSource 时缓存好，这里只查表。
        final saved = _data[key]?['settings'];
        if (saved is Map && saved[settingKey] != null) {
          return saved[settingKey];
        }
        return _settings[key]?[settingKey];
      case 'random':
        final min = (message['min'] as num?)?.toInt() ?? 0;
        final max = (message['max'] as num?)?.toInt() ?? 1;
        return min + math.Random().nextInt((max - min + 1).clamp(1, 1 << 30));
      case 'cookie':
        return null;
      case 'compute':
        return null;
      case 'convert':
        return _convert(Map<String, dynamic>.from(message));
      case 'html':
        return _handleHtml(Map<String, dynamic>.from(message));
      case 'uuid':
        return DateTime.now().microsecondsSinceEpoch.toString();
      case 'isLogged':
        // 参考实现 的 isLogged 本质就是看登录态数据；不重入 eval。
        final token = _data[key]?['token'];
        if (token != null && token.toString().isNotEmpty) return true;
        final account = _data[key]?['account'];
        return account is List && account.isNotEmpty;
      case 'getLocale':
        return 'zh_CN';
      case 'getPlatform':
        return 'windows';
      case 'http':
        return _http(Map<String, dynamic>.from(message));
      default:
        return null;
    }
  }

  /// 源脚本发起的 HTTP 请求。连接池与代理规则都在 [_transport] 里只建一次，
  /// 这里只负责把 JS 传来的请求描述翻译成 Dio 调用、再把结果翻回 Map。
  ///
  /// 返回值永不抛异常：成败由 `error` 字段表达，JS 侧靠它判断。
  Future<Map<String, dynamic>> _http(Map<String, dynamic> req) async {
    final headers = <String, dynamic>{};
    final rawHeaders = req['headers'];
    if (rawHeaders is Map) {
      rawHeaders.forEach((name, value) {
        headers[name.toString()] = value;
      });
    }
    final result = await _transport.request(
      req['url'].toString(),
      method: (req['http_method'] as String?) ?? 'GET',
      body: req['data'],
      headers: headers,
      bytes: req['bytes'] == true,
    );
    // 只在异常响应时留诊断，正常请求不刷日志。
    final status = result['status'];
    if (status is int && status != 200) {
      final body = result['body'];
      final text = body is String
          ? body.substring(0, body.length > 180 ? 180 : body.length)
          : 'bytes(${(body as List?)?.length ?? 0})';
      debugPrint('[VeneraX] http status=$status url=${req['url']} body=$text');
    }
    return result;
  }

  /// 进程级单例：与引擎同生命周期，连接池全程复用（对齐 参考实现 的全局 `_dio`）。
  late final ComicHttpTransport _transport = ComicHttpTransport(cookieJar: _cookieJar);


  /// 照抄 参考实现 的 ComicSource.loadData / saveData：每个源的登录态、
  /// token、设置都存在 comic_source 目录下以源 key 命名的 .data 文件里。
  /// 复用本机 参考实现 的
  /// 数据文件，已登录的源（如 picacg）就能直接访问。
  Future<Map<String, dynamic>> _readSourceData(String key) async {
    final dir = _dataDir;
    if (dir == null) return <String, dynamic>{};
    try {
      final file = File(dir + '/' + key + '.data');
      if (!await file.exists()) return <String, dynamic>{};
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return <String, dynamic>{};
  }

  Future<void> _writeSourceData(String key) async {
    final dir = _dataDir;
    final data = _data[key];
    if (dir == null || data == null) return;
    try {
      await File(dir + '/' + key + '.data')
          .writeAsString(jsonEncode(data), flush: true);
      debugPrint('[VeneraX] saved data ' + key);
    } catch (error) {
      debugPrint('[VeneraX] save data failed ' + key + ': ' + error.toString());
    }
  }

  /// init.js 的 HtmlDocument / HtmlElement 桥接（照 参考实现 的
  /// handleHtmlCallback）：文档按 key 存，元素按自增 id 返回给 JS。
  Object? _handleHtml(Map<String, dynamic> data) {
    final function = data['function']?.toString() ?? '';
    int intOf(Object? value) => (value as num?)?.toInt() ?? 0;
    final docKey = intOf(data['key']);
    final parent = intOf(data['doc']);
    switch (function) {
      case 'parse':
        if (_htmlDocuments.length > 8) {
          _htmlDocuments.remove(_htmlDocuments.keys.first);
          _htmlElements.remove(_htmlElements.keys.first);
        }
        final html = data['data']?.toString() ?? '';
        // 放宽限额至 512KB 以兼容常规漫画站长列表页，仍防止超大畸形文档栈溢出。
        if (html.length > 524288) {
          _htmlDocuments[docKey] = html_parser.parse('<html></html>');
        } else {
          _htmlDocuments[docKey] = html_parser.parse(html);
        }
        _htmlElements[docKey] = <int, html_dom.Element>{};
        return null;
      case 'querySelector':
      case 'getElementById':
        final doc = _htmlDocuments[docKey];
        if (doc == null) return null;
        final html_dom.Element? element = function == 'getElementById'
            ? doc.getElementById(data['id']?.toString() ?? '')
            : doc.querySelector(data['query']?.toString() ?? '');
        if (element == null) return null;
        final id = _nextElementId++;
        _htmlElements[docKey]![id] = element;
        return id;
      case 'querySelectorAll':
        final doc = _htmlDocuments[docKey];
        if (doc == null) return <int>[];
        final ids = <int>[];
        for (final element
            in doc.querySelectorAll(data['query']?.toString() ?? '')) {
          final id = _nextElementId++;
          _htmlElements[docKey]![id] = element;
          ids.add(id);
        }
        return ids;
      case 'dom_querySelector':
        final owner = _htmlElements[parent]?[intOf(data['key'])];
        final found = owner?.querySelector(data['query']?.toString() ?? '');
        if (found == null) return null;
        final id = _nextElementId++;
        _htmlElements[parent]![id] = found;
        return id;
      case 'dom_querySelectorAll':
        final owner = _htmlElements[parent]?[intOf(data['key'])];
        final ids = <int>[];
        if (owner != null) {
          for (final element
              in owner.querySelectorAll(data['query']?.toString() ?? '')) {
            final id = _nextElementId++;
            _htmlElements[parent]![id] = element;
            ids.add(id);
          }
        }
        return ids;
      case 'getText':
      case 'node_text':
        return _htmlElements[parent]?[intOf(data['key'])]?.text ?? '';
      case 'getAttributes':
        final element = _htmlElements[parent]?[intOf(data['key'])];
        return element == null
            ? <String, String>{}
            : Map<String, String>.from(element.attributes);
      case 'getInnerHTML':
        return _htmlElements[parent]?[intOf(data['key'])]?.innerHtml ?? '';
      case 'getClassNames':
        return _htmlElements[parent]?[intOf(data['key'])]?.classes.toList() ??
            <String>[];
      case 'getId':
        return _htmlElements[parent]?[intOf(data['key'])]?.id ?? '';
      case 'getLocalName':
        return _htmlElements[parent]?[intOf(data['key'])]?.localName ?? '';
      case 'node_type':
        return 1;
      case 'dispose':
        _htmlDocuments.remove(docKey);
        _htmlElements.remove(docKey);
        return null;
      default:
        return null;
    }
  }

  static List<int> _bytes(dynamic value) {
    if (value is Uint8List) return value;
    if (value is List) {
      // JS ArrayBuffer 回传时可能是 List<dynamic>，cast<int>() 会抛错；
      // 之前正是这里被 catch 吞掉，decodeUtf8 得到空串，JSON.parse 报
      // Unexpected end of JSON input。
      return value.map((item) => item is num ? item.toInt() : 0).toList();
    }
    if (value is String) return utf8.encode(value);
    return utf8.encode(value.toString());
  }

  /// 对应 init.js 的 Convert。照抄 参考实现 的 _convert：
  /// md5/sha*/base64-decode 返回 Uint8List（字节），不是 hex 字符串；
  /// 之前返回字符串让 JS 侧 JSON.parse 拿到乱码，正是 SyntaxError 的根因。
  Object? _convert(Map<String, dynamic> data) {
    final type = data['type']?.toString() ?? '';
    final value = data['value'];
    final isEncode = data['isEncode'] == true;
    try {
      switch (type) {
        case 'utf8':
          if (isEncode) return utf8.encode(value.toString());
          final decoded = value is String
              ? value
              : utf8.decode(_bytes(value), allowMalformed: true);
          // 只在结果不像 JSON 时留线索，正常响应不刷日志。
          if (decoded.isNotEmpty &&
              decoded[0] != '{' && decoded[0] != '[') {
            debugPrint('[VeneraX] decodeUtf8 suspicious len=' +
                decoded.length.toString() + ' head=' +
                decoded.substring(0, decoded.length > 120 ? 120 : decoded.length));
          }
          return decoded;
        case 'base64':
          return isEncode
              ? base64Encode(_bytes(value))
              : base64Decode(value.toString());
        case 'md5':
          return Uint8List.fromList(crypto.md5.convert(_bytes(value)).bytes);
        case 'sha1':
          return Uint8List.fromList(crypto.sha1.convert(_bytes(value)).bytes);
        case 'sha256':
          return Uint8List.fromList(crypto.sha256.convert(_bytes(value)).bytes);
        case 'sha512':
          return Uint8List.fromList(crypto.sha512.convert(_bytes(value)).bytes);
        case 'hmac':
          final hash = data['hash']?.toString() ?? 'sha256';
          final algorithm = switch (hash) {
            'md5' => crypto.md5,
            'sha1' => crypto.sha1,
            'sha512' => crypto.sha512,
            _ => crypto.sha256,
          };
          final hmac = crypto.Hmac(algorithm, _bytes(data['key']));
          final result = hmac.convert(_bytes(value));
          return data['isString'] == true
              ? result.toString()
              : Uint8List.fromList(result.bytes);
        case 'aes-ecb':
          final keyBytes = Uint8List.fromList(_bytes(data['key']));
          final input = Uint8List.fromList(_bytes(value));
          final cipher = pc.ECBBlockCipher(pc.AESEngine());
          cipher.init(isEncode, pc.KeyParameter(keyBytes));
          final result = Uint8List(input.length);
          var offset = 0;
          while (offset < input.length) {
            offset += cipher.processBlock(input, offset, result, offset);
          }
          return result;
        case 'gbk':
          // 项目没有 GbkCodec，退化 latin1，至少不让源脚本崩。
          return isEncode
              ? Uint8List.fromList(latin1.encode(value.toString()))
              : latin1.decode(_bytes(value), allowInvalid: true);
        default:
          return null;
      }
    } catch (_) {
      return null;
    }
  }

  /// 源是否声明了账号密码登录（对应 参考实现 的 AccountConfig.login）。
  bool hasLogin(String key) => _loginSources.contains(key);

  /// 登录态读取：与桥接 isLogged 同口径，只看 .data 里的 token/账号。
  bool isLoggedIn(String key) {
    final token = _data[key]?['token'];
    if (token != null && token.toString().isNotEmpty) return true;
    final account = _data[key]?['account'];
    return account is List && account.isNotEmpty;
  }

  /// 调用源的 account.login(account, password)。源内部会 saveData 保存
  /// token / 账号，_writeSourceData 会写回 参考实现 的源数据文件。
  Future<String?> login(String key, String account, String password) async {
    try {
      final code = 'ComicSource.sources[' + jsonEncode(key) +
          '].account.login(' + jsonEncode(account) + ', ' +
          jsonEncode(password) + ')';
      final raw = eval(code);
      final value = raw is Future ? await raw : raw;
      if (value == false) return '登录失败：账号或密码错误';
      return null;
    } catch (error) {
      return error.toString();
    }
  }

  Future<String?> logout(String key) async {
    try {
      final raw = eval('ComicSource.sources[' + jsonEncode(key) +
          '].account.logout && ComicSource.sources[' + jsonEncode(key) +
          '].account.logout()');
      final value = raw is Future ? await raw : raw;
      if (value == false) return '退出登录失败';
      return null;
    } catch (error) {
      return error.toString();
    }
  }

  dynamic eval(String code, {String? name}) =>
      _engine!.evaluate(code, name: name);

  /// 加载一个源脚本：找出 class X extends ComicSource，实例化后
  /// 注册进 ComicSource.sources。单个源失败返回 null，不影响其它源。
  Future<Map<String, String>?> loadSource(String js, {String? name, String? expectedKey}) async {
    if (!await init()) return null;
    js = js.replaceAll('\r\n', '\n');
    String? className;
    for (final line in js.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.startsWith('class ') &&
          trimmed.contains('extends ComicSource')) {
        className =
            trimmed.split('class')[1].split('extends ComicSource')[0].trim();
        break;
      }
    }
    if (className == null || className.isEmpty) return null;
    try {
      eval('(() => { ' + js + '\nthis["temp"] = new ' + className +
          '()\n}).call()', name: name);
      final sourceName = eval('this["temp"].name')?.toString() ?? '';
      final key = eval('this["temp"].key')?.toString() ?? '';
      final version = eval('this["temp"].version')?.toString() ?? '';
      if (key.isEmpty || (expectedKey != null && key != expectedKey)) return null;
      // 不同源可能同时等待读盘。跨 await 后始终按 key 取回各自实例。
      final registered = 'ComicSource.sources[${jsonEncode(key)}]';
      eval('$registered = this["temp"]');
      _loginSources.remove(key);
      try {
        final hasAccountLogin = eval(
          '!!(this["temp"].account && typeof this["temp"].account.login === "function")',
        );
        if (hasAccountLogin == true ||
            hasAccountLogin.toString() == 'true') {
          _loginSources.add(key);
        }
      } catch (_) {}
      // 必须先加载 .data 与默认 settings，再调 init()：
      // jm.js 等源的 init() 会同步调用 loadSetting('apiDomain') 读取默认域名列表，
      // 顺序颠倒会导致未定义空引用 TypeError。
      _data[key] = await _readSourceData(key);
      try {
        final rawSettings = eval('$registered.settings');
        if (rawSettings is Map) {
          final defaults = <String, dynamic>{};
          rawSettings.forEach((name, option) {
            if (option is! Map) return;
            if (option.containsKey('default')) {
              defaults[name.toString()] = option['default'];
              return;
            }
            // jm 的 apiDomain 等只有 options 没有 default：取首项 value。
            final options = option['options'];
            if (options is List && options.isNotEmpty) {
              final first = options.first;
              if (first is Map && first.containsKey('value')) {
                defaults[name.toString()] = first['value'];
              }
            }
          });
          _settings[key] = defaults;
        }
      } catch (_) {}
      // 照抄 参考实现 parser：注册并填充默认设置后调用源的 init()。
      try {
        final hasInit = eval('typeof $registered.init === "function"');
        if (hasInit == true) {
          final result = eval('$registered.init()');
          if (result is Future) await result;
        }
      } catch (error) {
        debugPrint('[VeneraX] init failed ' + key + ': ' + error.toString());
      }
      _deferred.remove(key);
      _meta[key] = sourceName;
      _versions[key] = version;
      if (name != null) _filePaths[key] = name;
      return <String, String>{
        'name': sourceName,
        'key': key,
        'version': version,
      };
    } catch (error) {
      debugPrint('[VeneraX] parse failed ' + (name ?? '') + ': ' +
          error.toString());
      return null;
    }
  }

  /// 下载源脚本/来源库文本：走与源请求相同的代理与 cookie 通道。
  Future<String> downloadText(String url) async {
    final res = await _http(<String, dynamic>{
      'url': url,
      'http_method': 'GET',
      'headers': <String, String>{},
    });
    final error = res['error'];
    if (error != null) throw StateError('下载失败：$error');
    final status = (res['status'] as num?)?.toInt() ?? 0;
    if (status >= 400) throw StateError('下载失败：HTTP $status');
    return res['body']?.toString() ?? '';
  }

  /// 代理设置变更后通知漫画传输层重置连接池与代理规则。
  Future<void> resetProxy({String? mode, String? custom}) =>
      _transport.resetProxy(mode: mode, custom: custom);

  final _deferred = <String, File>{};
  final _dynamicFiles = <String>{};
  final _preparing = <String, Future<void>>{};
  Future<void>? _indexFuture;
  Future<int>? _loadFuture;

  /// 首页首帧后只读本地目录。字段由表达式计算的源留给原来的脚本解析路径。
  Future<void> indexDirectory(String directory) => _indexFuture ??=
      _indexDirectory(directory).catchError((Object error, StackTrace trace) {
        _indexFuture = null;
        Error.throwWithStackTrace(error, trace);
      });

  Future<void> _indexDirectory(String directory) async {
    final dir = Directory(directory);
    _dataDir = directory;
    if (!await dir.exists()) return;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.js')) continue;
      if (_filePaths.containsValue(entity.path) || _dynamicFiles.contains(entity.path)) continue;
      try {
        final js = await entity.readAsString();
        final header = sourceHeader(js);
        if (header == null || _meta.containsKey(header.key)) {
          _dynamicFiles.add(entity.path);
          continue;
        }
        _deferred[header.key] = entity;
        _meta[header.key] = header.name;
        _versions[header.key] = header.version;
        _filePaths[header.key] = entity.path;
        if (header.hasLogin) _loginSources.add(header.key);
      } on FileSystemException catch (error) {
        debugPrint('[VeneraX] source index: $error');
      } on FormatException {
        continue;
      }
    }
  }

  Future<int> loadFromDirectory(String directory) => _loadFuture ??=
      _registerDynamicSources(directory).catchError((Object error, StackTrace trace) {
        _loadFuture = null;
        Error.throwWithStackTrace(error, trace);
      });

  Future<int> _registerDynamicSources(String directory) async {
    await indexDirectory(directory);
    for (final path in _dynamicFiles) {
      try {
        await loadSource(await File(path).readAsString(), name: path);
      } catch (error) {
        debugPrint('[VeneraX] parse failed: $error');
      }
    }
    return _meta.length;
  }

  /// 首次真正使用时才执行该源的初始化，分区、详情与列表共享同一次准备。
  Future<void> prepareSource(String key) {
    final file = _deferred[key];
    if (file == null) return Future.value();
    return _preparing.putIfAbsent(key, () async {
      try {
        final source = await loadSource(await file.readAsString(), name: file.path, expectedKey: key);
        if (source == null) throw StateError('漫画源初始化失败: $key');
      } finally {
        _preparing.remove(key);
      }
    });
  }
}

/// 只索引顶层类的字面量声明。实际执行前仍要用脚本注册结果核对 key。
({String key, String name, String version, bool hasLogin})? sourceHeader(String js) {
  if (!js.contains('extends ComicSource')) return null;
  final fields = <String, String>{};
  for (final match in _headerField.allMatches(js)) {
    final field = match[1]!;
    if (fields.containsKey(field)) return null;
    fields[field] = match[3]!;
  }
  final key = fields['key'];
  final name = fields['name'];
  if (key == null || name == null || !_sourceId.hasMatch(key)) return null;
  return (key: key, name: name, version: fields['version'] ?? '', hasLogin: _loginField.hasMatch(js));
}

final _headerField = RegExp(
  r'''^[ \t]*(key|name|version)[ \t]*=[ \t]*(["'])([^"'\\\r\n]+)\2[ \t]*;?[ \t]*(?://.*)?\r?$''',
  multiLine: true,
);
final _sourceId = RegExp(r'^[a-zA-Z0-9_-]+$');
final _loginField = RegExp(r'\blogin\s*(?:[:=(])');
