// ignore_for_file: prefer_interpolation_to_compose_strings, unnecessary_import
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
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_qjs/flutter_qjs.dart';

/// VeneraX 漫画源的 QuickJS 运行时（参考 venera 的 js_engine.dart）。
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
  // 照抄 VeneraX 的 handleHtmlCallback：HtmlDocument.parse / querySelector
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
      return false;
    }
  }

  dynamic _receiver(dynamic message) {
    if (message is! Map) return null;
    final key = message['key']?.toString() ?? '';
    final dataKey = message['data_key']?.toString() ?? '';
    final settingKey = message['setting_key']?.toString() ?? '';
    final method = message['method']?.toString() ?? '';
    if (method != 'log' && method != 'delay') {
      debugPrint('[VeneraX] bridge ' + method + ' key=' + key +
          ' setting=' + settingKey);
    }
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
        // VeneraX 的 isLogged 本质就是看登录态数据；不重入 eval。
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

  Future<Map<String, dynamic>> _http(Map<String, dynamic> req) async {
    final url = req['url'].toString();
    final uri = Uri.parse(url);
    final host = uri.host.toLowerCase();
    // MangaDex 官方 API 经本机代理会命中 bot challenge（返回 HTML），
    // 直连才返回 JSON。用裸 HttpClient 强制 DIRECT，彻底绕开 dio adapter
    // 与全局 HttpOverrides 的代理设置。
    if (host == 'api.mangadex.org' || host.endsWith('.mangadex.org')) {
      final client = HttpClient();
      client.findProxy = (_) => 'DIRECT';
      try {
        final request = await client.getUrl(uri);
        final headers = req['headers'];
        if (headers is Map) {
          headers.forEach((name, value) {
            final lower = name.toString().toLowerCase();
            if (lower != 'accept-encoding') {
              request.headers.set(name.toString(), value.toString());
            }
          });
        }
        final response = await request.close();
        final bytes = await response.fold<List<int>>(
          <int>[],
          (previous, element) => previous..addAll(element),
        );
        final responseHeaders = <String, dynamic>{};
        response.headers.forEach((name, values) {
          responseHeaders[name] = values.join(',');
        });
        return <String, dynamic>{
          'status': response.statusCode,
          'headers': responseHeaders,
          'body': utf8.decode(bytes, allowMalformed: true),
          'error': null,
        };
      } catch (error) {
        return <String, dynamic>{'error': error.toString()};
      } finally {
        client.close(force: true);
      }
    }
    try {
      // 对照 VeneraX：dio + IOHttpClientAdapter(proxy) + CookieManager。
      // 代理规则直接复用项目自己的 WindowsHttpOverrides（等价于 getProxy()）。
      final rule = await WindowsHttpOverrides.systemProxy();
      // flutter_qjs 这版把 Dart Uint8List 传给 JS、再传回来会丢字节，
      // 导致 Convert.decodeUtf8 得到乱码 / 空串，res.json() 就报
      // SyntaxError。这里统一用 plain 并在 Dart 侧解成文本：
      // init.js 的 fetch().text()/json() 都只需要字符串。
      final dio = Dio(
        BaseOptions(
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
        ),
      );
      dio.httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () {
          final client = HttpClient();
          client.findProxy = (uri) {
            // MangaDex 官方 API 经本机代理会命中 bot challenge（返回 HTML），
            // JSON.parse 就报 SyntaxError；实测直连才返回正常 JSON。
            final host = uri.host.toLowerCase();
            if (host == 'api.mangadex.org' ||
                host.endsWith('.mangadex.org')) {
              return 'DIRECT';
            }
            return rule;
          };
          return client;
        },
      );
      dio.interceptors.add(CookieManager(_cookieJar));

      final headers = <String, dynamic>{};
      final rawHeaders = req['headers'];
      var hasUserAgent = false;
      if (rawHeaders is Map) {
        rawHeaders.forEach((name, value) {
          final lower = name.toString().toLowerCase();
          // Accept-Encoding 交给 dart:io，否则 br/zstd 拿不到解压文本。
          if (lower == 'accept-encoding') return;
          headers[name.toString()] = value;
          if (lower == 'user-agent') hasUserAgent = true;
        });
      }
      if (!hasUserAgent) headers['User-Agent'] = _ua;

      final response = await dio.request<dynamic>(
        url,
        data: req['data'],
        options: Options(
          method: (req['http_method'] as String?) ?? 'GET',
          headers: headers,
        ),
      );
      final responseHeaders = <String, dynamic>{};
      response.headers.forEach((name, values) {
        responseHeaders[name] = values.join(',');
      });
      dynamic body = response.data;
      if (body is Uint8List || body is List<int>) {
        body = utf8.decode((body as List<int>).cast<int>(),
            allowMalformed: true);
      } else if (body != null && body is! String) {
        body = body.toString();
      }
      // 只在异常响应时留诊断，正常请求不刷日志。
      if (response.statusCode != 200) {
        debugPrint('[VeneraX] http rule=' + rule +
            ' status=' + response.statusCode.toString() +
            ' url=' + req['url'].toString() +
            ' body=' +
            (body is String
                ? body.substring(0, body.length > 180 ? 180 : body.length)
                : 'bytes(' + (body?.length ?? 0).toString() + ')'));
      }
      return <String, dynamic>{
        'status': response.statusCode,
        'headers': responseHeaders,
        'body': body,
        'error': null,
      };
    } catch (error) {
      return <String, dynamic>{'error': error.toString()};
    }
  }

  /// 照抄 VeneraX 的 ComicSource.loadData / saveData：每个源的登录态、
  /// token、设置都存在 comic_source 目录下以源 key 命名的 .data 文件里。
  /// 复用本机 VeneraX 的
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

  /// init.js 的 HtmlDocument / HtmlElement 桥接（照 VeneraX 的
  /// handleHtmlCallback）：文档按 key 存，元素按自增 id 返回给 JS。
  Object? _handleHtml(Map<String, dynamic> data) {
    final function = data['function']?.toString() ?? '';
    debugPrint('[VeneraX] html fn=' + function +
        ' key=' + (data['key']?.toString() ?? ''));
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
        // package:html 是递归下降解析，畸形/极深嵌套的站点首页会在
        // native 栈上爆掉（0xc00000fd）。超长页面直接给空文档，
        // 源拿不到公告/域名也不会把整个应用带崩。
        if (html.length > 32768) {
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

  /// 对应 init.js 的 Convert。照抄 VeneraX 的 _convert：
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

  /// 源是否声明了账号密码登录（对应 VeneraX 的 AccountConfig.login）。
  bool hasLogin(String key) => _loginSources.contains(key);

  /// 登录态读取：与桥接 isLogged 同口径，只看 .data 里的 token/账号。
  bool isLoggedIn(String key) {
    final token = _data[key]?['token'];
    if (token != null && token.toString().isNotEmpty) return true;
    final account = _data[key]?['account'];
    return account is List && account.isNotEmpty;
  }

  /// 调用源的 account.login(account, password)。源内部会 saveData 保存
  /// token / 账号，_writeSourceData 会写回 VeneraX 的源数据文件。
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

  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

  dynamic eval(String code, {String? name}) =>
      _engine!.evaluate(code, name: name);

  /// 加载一个源脚本：找出 class X extends ComicSource，实例化后
  /// 注册进 ComicSource.sources。单个源失败返回 null，不影响其它源。
  Future<Map<String, String>?> loadSource(String js, {String? name}) async {
    if (!_ready) return null;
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
      if (key.isEmpty) return null;
      eval('ComicSource.sources["' + key + '"] = this["temp"]');
      try {
        final hasAccountLogin = eval(
          '!!(this["temp"].account && typeof this["temp"].account.login === "function")',
        );
        if (hasAccountLogin == true ||
            hasAccountLogin.toString() == 'true') {
          _loginSources.add(key);
        }
      } catch (_) {}
      // 必须先加载 .data，再调 init()：jm/picacg 的 init 会读登录态。
      _data[key] = await _readSourceData(key);
      // 照抄 VeneraX parser：注册后调用源的 init()。jm 等源的域名列表、
      // 密钥都在这里初始化；漏掉它就会在 explore 时读 undefined 报错。
      try {
        final hasInit = eval('typeof this["temp"].init === "function"');
        if (hasInit == true) {
          final result = eval('this["temp"].init()');
          if (result is Future) await result;
        }
      } catch (error) {
        debugPrint('[VeneraX] init failed ' + key + ': ' + error.toString());
      }
      try {
        final rawSettings = eval('this["temp"].settings');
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
      'method': 'GET',
      'headers': <String, String>{},
    });
    return res['body']?.toString() ?? '';
  }

  Future<int>? _loadFuture;

  /// 只允许一次扫描：comicSourcesProvider 与 ComicSourceManager 都会调用
  /// loadActiveComicSourceConfigs，两条 Future 并发进来会让 33 个源脚本
  /// 被 eval 两遍、this["temp"] 互相覆盖，QuickJS 运行时直接爆栈。
  Future<int> loadFromDirectory(String directory) {
    final running = _loadFuture;
    if (running != null) return running;
    return _loadFuture = _doLoadFromDirectory(directory);
  }

  Future<int> _doLoadFromDirectory(String directory) async {
    if (!await init()) return 0;
    final dir = Directory(directory);
    if (!await dir.exists()) return 0;
    _dataDir = directory;
    if (_meta.isNotEmpty) return _meta.length;
    var loaded = 0;
    await for (final entity in dir.list()) {
      if (entity is File && entity.path.endsWith('.js')) {
        try {
          final js = await entity.readAsString();
          if (await loadSource(js, name: entity.uri.pathSegments.last) != null) {
            loaded++;
          }
        } catch (_) {}
      }
    }
    debugPrint('[VeneraX] loaded ' + loaded.toString() + ' sources');
    return loaded;
  }
}
