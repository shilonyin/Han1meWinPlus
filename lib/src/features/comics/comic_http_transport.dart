// ignore_for_file: prefer_interpolation_to_compose_strings

import 'dart:io';
import 'dart:typed_data';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';

import '../../data/remote/windows_http_overrides.dart';
import 'comic_request_cache.dart';

/// 漫画源 JS 发起的 HTTP 请求，由 Dart 侧代发。
///
/// 一次请求 = 一条 `Dio` + 一条 `HttpClient` 连接池，两者都**只建一次**，并与本对象同生命周期。
/// 原来是每个请求现造一套且从不 `close()`，连接池每次都是冷的，TLS 握手要每次重付。
/// 实测经本机代理握手 0.35 秒、直连 1.84 秒；进一本漫画要连发好几次请求，握手耗时叠起来就是「阅读区打开慢」里客户端能修的那部分。
///
/// 代理规则同样只解析一次：`systemProxy()` 在 Windows 上要跑一次 `reg query`，每个请求都跑一遍纯属浪费。
/// 用户改了网络设置后由调用方调 [resetProxy] 重新解析。
class ComicHttpTransport {
  /// [fixedProxyRule] 固定代理规则并跳过系统解析。
  /// 测试注入 `DIRECT`：否则开发机上的 `HTTPS_PROXY` 会替测试「成功」连上任何地址，连失败用例都过不了。
  ComicHttpTransport({
    CookieJar? cookieJar,
    HttpClient Function()? clientFactory,
    String? fixedProxyRule,
    ComicRequestCache? cache,
    Future<String> Function({String? mode, String? custom})? proxyResolver,
  })  : _cookieJar = cookieJar ?? CookieJar(),
        _clientFactory = clientFactory ?? _defaultClient,
        _proxyRule = fixedProxyRule,
        _cache = cache ?? ComicRequestCache(),
        _proxyResolver = proxyResolver {
    _dio = Dio(
      BaseOptions(
        responseType: ResponseType.plain,
        // 状态码原样交给 JS 侧判断，别在 Dio 层把 4xx 抛成异常。
        validateStatus: (_) => true,
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 15),
      ),
    );
    _dio.httpClientAdapter = IOHttpClientAdapter(createHttpClient: _newClient);
    _dio.interceptors.add(CookieManager(_cookieJar));
  }

  /// 底层客户端的创建来源。测试注入它来断言「只创建一次」。
  final HttpClient Function() _clientFactory;

  static HttpClient _defaultClient() => HttpClient()
    ..maxConnectionsPerHost = 10
    ..idleTimeout = const Duration(seconds: 45)
    ..connectionTimeout = const Duration(seconds: 12);

  final CookieJar _cookieJar;
  final Future<String> Function({String? mode, String? custom})? _proxyResolver;
  late final Dio _dio;

  HttpClient? _client;
  String? _proxyRule;
  Future<void>? _pendingProxyReset;
  int _proxyRevision = 0;
  bool _closed = false;
  final ComicRequestCache _cache;

  /// 当前生效的代理规则（供单测验证并发切换不会乱序回写）。
  String? get activeProxyRule => _proxyRule;

  /// 当前绑定的底层连接适配器（供单测验证 close 后在途代理解析不会恢复适配器）。
  HttpClientAdapter get debugHttpClientAdapter => _dio.httpClientAdapter;

  /// 新建底层客户端。同一实例内复用，只有首次请求才会真正走到这里。
  HttpClient _newClient() {
    final client = _clientFactory();
    client.findProxy = (uri) {
      // MangaDex 官方 API 经本机代理会命中 bot challenge（返回 HTML），
      // JSON.parse 就报 SyntaxError；实测直连才返回正常 JSON。
      final host = uri.host.toLowerCase();
      if (host == 'api.mangadex.org' || host.endsWith('.mangadex.org')) {
        return 'DIRECT';
      }
      return _proxyRule ?? 'DIRECT';
    };
    _client = client;
    return client;
  }

  /// 解析并记住代理规则。首次请求自动调用（并发去重，避免多路首屏请求互杀在途连接）；
  /// 网络设置变化后由调用方显式再调一次并按需重建连接池，并通过递增版本号阻止旧调用乱序覆盖。
  Future<void> resetProxy({String? mode, String? custom}) async {
    if (_closed) return;
    final explicitChange = mode != null;
    if (!explicitChange && _pendingProxyReset != null) {
      return _pendingProxyReset!;
    }
    final revision = ++_proxyRevision;
    final task = () async {
      final previous = _proxyRule;
      final resolver = _proxyResolver;
      final next = resolver != null
          ? await resolver(mode: mode, custom: custom)
          : mode != null
          ? await WindowsHttpOverrides.resolveRule(
              mode: mode,
              custom: custom ?? '',
            )
          : await WindowsHttpOverrides.systemProxy();
      // 若等待期间传输层已关闭或已有更新的 resetProxy 调用发起，放弃旧结果防止恢复适配器或乱序覆盖。
      if (_closed || revision != _proxyRevision) return;
      _proxyRule = next;
      // 首次初始化（previous == null）若已无遗留连接，或规则未变，不强杀正在进行的请求。
      if (previous == next && _client != null) return;
      if (!explicitChange && previous == null && _client == null) return;
      final oldClient = _client;
      _client = null;
      _dio.httpClientAdapter.close(force: explicitChange);
      oldClient?.close(force: explicitChange);
      _dio.httpClientAdapter = IOHttpClientAdapter(createHttpClient: _newClient);
    }();
    if (!explicitChange) {
      _pendingProxyReset = task;
    }
    try {
      await task;
    } finally {
      if (identical(_pendingProxyReset, task)) {
        _pendingProxyReset = null;
      }
    }
  }

  /// 发一次请求。永不抛异常：成败通过返回值里的 `error` 字段表达，
  /// JS 侧靠它判断。
  Future<Map<String, dynamic>> request(
    String url, {
    String method = 'GET',
    Object? body,
    Map<String, dynamic>? headers,
    Map<String, dynamic>? extra,
    bool bytes = false,
    Duration? connectTimeout,
    Duration? receiveTimeout,
  }) async {
    try {
      if (_proxyRule == null) await resetProxy();
      final requestHeaders = <String, dynamic>{};
      var hasUserAgent = false;
      headers?.forEach((name, value) {
        final lower = name.toString().toLowerCase();
        // Accept-Encoding 交给 dart:io，否则 br/zstd 拿不到解压文本。
        if (lower == 'accept-encoding') return;
        requestHeaders[name.toString()] = value;
        if (lower == 'user-agent') hasUserAgent = true;
      });
      if (!hasUserAgent) requestHeaders['User-Agent'] = userAgent;

      // 请求级缓存，只对 GET 生效（见 ComicRequestCache 的说明）。
      // 源脚本带 `cache-time: no` 时强制绕过：下拉刷新这类场景要用新数据。
      // 两个控制头不发给源站：一个是本层语义，一个会让校验值比对失去意义。
      final cacheKey = _cacheKey(url, requestHeaders);
      final bypass = requestHeaders['cache-time'] == 'no';
      final result = <String, dynamic>{};
      if (method == 'GET' && _cache.take(cacheKey, result, bypass: bypass)) {
        return result;
      }
      requestHeaders.remove('cache-time');
      requestHeaders.remove('prevent-parallel');

      // 超过 5 秒但没过期，按源站给不给校验值分两种处理。
      if (method == 'GET' && !bypass) {
        switch (_cache.revalidate(cacheKey)) {
          case Revalidation.trust:
            if (_cache.takeTrusted(cacheKey, result)) return result;
          case Revalidation.verify:
            final validator = _cache.validatorOf(cacheKey) ?? '';
            if (await _unchanged(url, validator) &&
                _cache.takeIfValidated(cacheKey, validator, result)) {
              return result;
            }
            _cache.drop(cacheKey);
          case Revalidation.none:
            break;
        }
      }

      Response<dynamic> response;
      try {
        response = await _dio.request<dynamic>(
          url,
          data: body,
          options: Options(
            method: method,
            responseType: bytes ? ResponseType.bytes : ResponseType.plain,
            headers: requestHeaders,
            extra: extra,
            // 调用方给了更紧的超时就用它（测试等不期望长等的场景）。
            connectTimeout: connectTimeout,
            receiveTimeout: receiveTimeout,
          ),
        );
      } on DioException catch (error) {
        // 地区弱网或复用空闲连接被对端断开时，对幂等 GET 自动瞬时重试一次。
        final retryable = method == 'GET' &&
            (error.type == DioExceptionType.connectionError ||
                error.type == DioExceptionType.connectionTimeout ||
                error.type == DioExceptionType.unknown);
        if (!retryable) rethrow;
        response = await _dio.request<dynamic>(
          url,
          data: body,
          options: Options(
            method: method,
            responseType: bytes ? ResponseType.bytes : ResponseType.plain,
            headers: requestHeaders,
            extra: extra,
            connectTimeout: connectTimeout,
            receiveTimeout: receiveTimeout,
          ),
        );
      }

      final responseHeaders = <String, String>{};
      response.headers.forEach((name, values) {
        responseHeaders[name] = values.join(',');
      });
      dynamic data = response.data;
      if (data is! Uint8List && data is List<int>) {
        data = Uint8List.fromList(data);
      }
      final status = response.statusCode ?? 0;
      if (method == 'GET' && status < 400 && !bypass) {
        _cache.put(
          cacheKey,
          {'status': status, 'headers': responseHeaders, 'body': data},
          responseHeaders['etag'] ?? '',
        );
      }
      return <String, dynamic>{
        'status': response.statusCode,
        'headers': responseHeaders,
        'body': data,
        'error': null,
      };
    } catch (error) {
      return <String, dynamic>{'error': error.toString()};
    }
  }

  /// 缓存按「地址 + 影响响应的请求头」区分：同一个地址带不同 UA 或 Cookie，
  /// 源站可能回不同内容，不能共用一份。
  String _cacheKey(String url, Map<String, dynamic> headers) {
    final relevant = headers.entries
        .where((e) => !_volatileHeaders.contains(e.key.toString().toLowerCase()))
        .map((e) => '${e.key}=${e.value}')
        .toList()
      ..sort();
    return '$url|${relevant.join('&')}';
  }

  static const _volatileHeaders = {'cache-time', 'prevent-parallel', 'accept-encoding'};

  /// 发 HEAD 比对校验值，判断缓存是否仍然有效。比对失败或出错都按「变了」处理。
  Future<bool> _unchanged(String url, String validator) async {
    try {
      final head = await _dio.head<dynamic>(
        url,
        options: Options(headers: {'User-Agent': userAgent}),
      );
      return head.statusCode == 200 && head.headers.value('etag') == validator;
    } catch (_) {
      return false;
    }
  }

  /// 释放连接池。不再使用时必须调用，否则空闲连接会一直挂着。
  void close() {
    _closed = true;
    _proxyRevision++;
    _pendingProxyReset = null;
    _dio.close(force: true);
    _client?.close(force: true);
    _client = null;
  }

  /// 源脚本没带 UA 时用它。与 参考实现 的 webUA 保持一致。
  static const userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';
}
