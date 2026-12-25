import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../data/remote/cdn_host_rewriter.dart';
import 'app_logger.dart';

/// 注册在本地流式代理上的上游片源描述。
class _RegisteredStream {
  const _RegisteredStream({required this.url, required this.headers});

  final String url;
  final Map<String, String> headers;
}

/// 预热缓存的前段字节（加速 mpv 探测 MP4 头与首帧解析）。
class _WarmHeadEntry {
  const _WarmHeadEntry({
    required this.bytes,
    required this.totalLength,
    required this.contentType,
    required this.cachedAt,
  });

  final Uint8List bytes;
  final int totalLength;
  final String contentType;
  final DateTime cachedAt;
}

/// 供 libmpv 复用 Dart 网络栈的本机环回流式代理。
///
/// 原生 `libmpv` 不走 Dart 的 `HttpOverrides`，存在三类实测故障（issue #27）：
/// 1. `mpv v0.42` 默认 `tls-verify=yes` 走 Schannel，遇到本地自签 CA 代理（如
///    `hakimi Local CA`）会报 `0x80090325` 直接掐断握手；
/// 2. FFmpeg `httpproxy` 发出的 `CONNECT` 请求把代理地址填进 `Host` 头，易被严格代理拒收；
/// 3. 直连模式下无法享受 `CdnHostRewriter`、内置优选 IP、DoH 与 TLS ECH。
///
/// 本类仅监听 `127.0.0.1` 随机端口，以随机 token 鉴权后将 mpv 的 `GET`/`HEAD` 及
/// `Range` 请求透明流式转发给应用共享的 Dart `HttpClient`，使在线播放与下载器、
/// 浏览器保持完全一致的网络连通性。
class LocalMediaProxy {
  LocalMediaProxy._();

  static final LocalMediaProxy instance = LocalMediaProxy._();

  /// 供测试创建相互隔离的实例。
  factory LocalMediaProxy.forTesting({HttpClient Function()? clientFactory}) =>
      LocalMediaProxy._testing(clientFactory);

  LocalMediaProxy._testing(this._clientFactory);

  HttpClient Function()? _clientFactory;
  HttpServer? _server;
  Future<HttpServer>? _starting;
  HttpClient? _client;
  final _streams = <String, _RegisteredStream>{};
  final _headCache = <String, _WarmHeadEntry>{};
  final _warming = <String>{};
  final _random = Random.secure();

  static const _maxRedirects = 5;
  static const _warmHeadBytes = 262144; // 256KB：容纳 MP4 moov 头与首段关键帧。
  static const _warmHeadTtl = Duration(seconds: 45);
  static const _warmHeadMaxEntries = 6;
  static const _flushBatchBytes = 131072; // 每 128KB 刷一次，避免逐 8KB chunk flush 卡死吞吐。

  /// 判断一个片源地址是否适合走本地流式桥接。
  ///
  /// 仅接管渐进式网络单文件流（MP4/WebM/MKV 等）；HLS（`.m3u8`）与 DASH（`.mpd`）
  /// 清单内包含大量相对子分片路径，仍交由 mpv 原生解复用器处理。
  static bool isProgressiveNetworkUrl(String? raw) {
    if (raw == null || raw.isEmpty) return false;
    final uri = Uri.tryParse(raw);
    if (uri == null) return false;
    if (!uri.isScheme('http') && !uri.isScheme('https')) return false;
    final host = uri.host.toLowerCase();
    if (host.isEmpty || host == 'localhost' || host == '127.0.0.1' || host == '::1') {
      return false;
    }
    final lowerPath = uri.path.toLowerCase();
    if (lowerPath.endsWith('.m3u8') ||
        lowerPath.endsWith('.mpd') ||
        lowerPath.contains('.m3u8')) {
      return false;
    }
    return true;
  }

  /// 注册一个待播网络片源，返回供 mpv 打开的环回地址与注销令牌。
  Future<({String token, String proxyUrl})> register(
    String url, {
    Map<String, String> headers = const {},
  }) async {
    final server = await _ensureStarted();
    final token = _generateToken();
    _streams[token] = _RegisteredStream(
      url: url,
      headers: Map<String, String>.unmodifiable(headers),
    );
    return (
      token: token,
      proxyUrl: 'http://127.0.0.1:${server.port}/stream/$token',
    );
  }

  /// 播放器销毁时注销对应片源令牌。
  void unregister(String? token) {
    if (token == null || token.isEmpty) return;
    _streams.remove(token);
  }

  /// 预热本地环回服务器、上游连接池与前 256KB 头字节（详情页就绪或预取下一集时静默调用）。
  Future<void> warmUp(
    String url, {
    Map<String, String> headers = const {},
    bool allowLoopbackForTest = false,
  }) async {
    if (!allowLoopbackForTest && !isProgressiveNetworkUrl(url)) return;
    await _ensureStarted();
    final now = DateTime.now();
    final existing = _headCache[url];
    if (existing != null && now.difference(existing.cachedAt) < _warmHeadTtl) {
      return;
    }
    if (!_warming.add(url)) return;
    try {
      final client = _httpClient();
      final initialHost = Uri.tryParse(url)?.host.toLowerCase() ?? '';
      var currentUri = Uri.parse(CdnHostRewriter.rewriteUrl(url));
      HttpClientResponse? response;
      for (var hop = 0; ; hop++) {
        final req = await client.openUrl('GET', currentUri);
        req.followRedirects = false;
        final sameOrigin =
            hop == 0 ||
            currentUri.host.toLowerCase() == initialHost ||
            CdnHostRewriter.canonicalHost(currentUri.host).toLowerCase() ==
                initialHost;
        headers.forEach((name, value) {
          if (!sameOrigin && name.toLowerCase() == HttpHeaders.cookieHeader) {
            return;
          }
          req.headers.set(name, value);
        });
        req.headers.set(
          HttpHeaders.rangeHeader,
          'bytes=0-${_warmHeadBytes - 1}',
        );
        final res = await req.close().timeout(const Duration(seconds: 6));
        final location = res.headers.value(HttpHeaders.locationHeader);
        if (_isRedirect(res.statusCode) &&
            location != null &&
            hop < _maxRedirects) {
          await res.drain<void>().catchError((Object _) {});
          final next = currentUri.resolve(location);
          currentUri = Uri.parse(CdnHostRewriter.rewriteUrl(next.toString()));
          continue;
        }
        response = res;
        break;
      }
      if (response.statusCode != HttpStatus.partialContent) {
        await response.drain<void>().catchError((Object _) {});
        return;
      }
      final contentRange = response.headers.value(HttpHeaders.contentRangeHeader);
      final totalMatch = contentRange == null
          ? null
          : RegExp(r'/(\d+)$').firstMatch(contentRange);
      final totalLength = totalMatch == null
          ? -1
          : int.tryParse(totalMatch.group(1)!) ?? -1;
      if (totalLength <= 0) {
        await response.drain<void>().catchError((Object _) {});
        return;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response) {
        builder.add(chunk);
        if (builder.length > _warmHeadBytes + 4096) break;
      }
      final bytes = builder.takeBytes();
      if (bytes.isEmpty) return;
      _headCache.remove(url);
      _headCache[url] = _WarmHeadEntry(
        bytes: bytes,
        totalLength: totalLength,
        contentType:
            response.headers.value(HttpHeaders.contentTypeHeader) ?? 'video/mp4',
        cachedAt: DateTime.now(),
      );
      while (_headCache.length > _warmHeadMaxEntries) {
        _headCache.remove(_headCache.keys.first);
      }
    } catch (_) {
      // 预热是纯优化，失败静默忽略。
    } finally {
      _warming.remove(url);
    }
  }

  /// 网络设置变化时重建上游客户端，使新的代理/Hosts/DoH/ECH 规则立即生效。
  void resetHttpClient() {
    _headCache.clear();
    final old = _client;
    _client = null;
    old?.close(force: false);
  }

  /// 关闭本地代理服务器与上游连接（测试收尾或退出时使用）。
  Future<void> close() async {
    _streams.clear();
    _headCache.clear();
    _warming.clear();
    final server = _server;
    _server = null;
    _starting = null;
    final client = _client;
    _client = null;
    client?.close(force: true);
    if (server != null) await server.close(force: true);
  }

  Future<HttpServer> _ensureStarted() {
    final existing = _server;
    if (existing != null) return Future.value(existing);
    final inflight = _starting;
    if (inflight != null) return inflight;
    late final Future<HttpServer> future;
    future = _startServer(() => identical(_starting, future));
    _starting = future;
    return future;
  }

  Future<HttpServer> _startServer(bool Function() isCurrent) async {
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      if (!isCurrent()) {
        await server.close(force: true);
        throw StateError('local media proxy closed during startup');
      }
      _server = server;
      _starting = null;
      server.listen(
        (request) => unawaited(_handleRequest(request)),
        onError: (Object error) {
          AppLogger.instance.warning('local media proxy server error: $error', tag: 'player');
        },
      );
      return server;
    } catch (_) {
      if (isCurrent()) _starting = null;
      rethrow;
    }
  }

  HttpClient _httpClient() => _client ??= (_clientFactory?.call() ?? _defaultClient());

  static HttpClient _defaultClient() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..idleTimeout = const Duration(seconds: 30)
    ..maxConnectionsPerHost = 12;

  String _generateToken() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final remote = request.connectionInfo?.remoteAddress;
    if (remote == null || !remote.isLoopback) {
      request.response.statusCode = HttpStatus.forbidden;
      await request.response.close();
      return;
    }
    final method = request.method.toUpperCase();
    if (method != 'GET' && method != 'HEAD') {
      request.response.statusCode = HttpStatus.methodNotAllowed;
      await request.response.close();
      return;
    }
    final segments = request.uri.pathSegments;
    if (segments.length != 2 || segments.first != 'stream') {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    final entry = _streams[segments[1]];
    if (entry == null) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    // 命中预热前段缓存：
    // 1. 闭合小区间完全落在缓存内 → 直接内存零延迟返回；
    // 2. 开放区间（如 mpv 常见的 `Range: bytes=0-`）或跨尾请求 → 0ms 先把内存前段
    //    flush 给 mpv 解复用，同时后台向同源上游发 `Range: bytes=<cached>-<end>` 无缝拼接。
    final warm = _headCache[entry.url];
    if (warm != null &&
        DateTime.now().difference(warm.cachedAt) < _warmHeadTtl &&
        method == 'GET') {
      final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
      final parsed = _parseSimpleRange(rangeHeader, warm.totalLength);
      if (parsed != null && parsed.start < warm.bytes.length) {
        if (parsed.end < warm.bytes.length) {
          final slice = Uint8List.sublistView(
            warm.bytes,
            parsed.start,
            parsed.end + 1,
          );
          request.response.statusCode = parsed.hasRange
              ? HttpStatus.partialContent
              : HttpStatus.ok;
          request.response.headers.set(
            HttpHeaders.contentTypeHeader,
            warm.contentType,
          );
          request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
          if (parsed.hasRange) {
            request.response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes ${parsed.start}-${parsed.end}/${warm.totalLength}',
            );
          }
          request.response.headers.contentLength = slice.length;
          request.response.add(slice);
          await request.response.close();
          return;
        }
        await _serveWarmSpliced(
          request: request,
          entry: entry,
          warm: warm,
          start: parsed.start,
          end: parsed.end,
          hasRange: parsed.hasRange,
        );
        return;
      }
    }

    HttpClientRequest? activeUpstreamRequest;
    HttpClientResponse? activeUpstreamResponse;
    StreamIterator<List<int>>? activeUpstreamIterator;
    Socket? clientSocket;
    StreamSubscription<List<int>>? clientReadSub;
    final out = request.response;
    var clientDisconnected = false;
    var upstreamCompleted = false;
    var responseConsumed = false;
    var headersPrepared = false;
    var socketDetached = false;

    void abortForClientDisconnect() {
      clientDisconnected = true;
      if (!upstreamCompleted) {
        try {
          activeUpstreamRequest?.abort();
        } catch (_) {}
        unawaited(activeUpstreamIterator?.cancel().catchError((Object _) {}));
      }
    }

    unawaited(
      out.done.catchError((Object _) {}).whenComplete(() {
        if (!socketDetached) abortForClientDisconnect();
      }),
    );

    try {
      final upstream = await _openUpstream(
        method: method,
        rawUrl: entry.url,
        configuredHeaders: entry.headers,
        incomingHeaders: request.headers,
        onRequestCreated: (req) {
          activeUpstreamRequest = req;
          if (clientDisconnected) {
            try {
              req.abort();
            } catch (_) {}
          }
        },
      );
      final response = upstream.response;
      activeUpstreamResponse = response;
      if (clientDisconnected) {
        responseConsumed = true;
        await response.listen(null).cancel().catchError((Object _) {});
        return;
      }

      out.bufferOutput = false;
      out.statusCode = response.statusCode;
      _copyResponseHeaders(response.headers, out.headers);

      if (method == 'HEAD') {
        headersPrepared = true;
        responseConsumed = true;
        await response.drain<void>().catchError((Object _) {});
        upstreamCompleted = true;
        if (!clientDisconnected) await out.close();
        return;
      }

      // 通过 detachSocket 直接向原生 Socket 转发响应体，绕开 Dart HttpServer 的
      // _HttpOutgoing._ignoreError（会静默吞掉客户端断开的 SocketException）以及
      // Windows 下 Socket.addStream 失败时不取消上游订阅的 SDK 缺陷。
      out.persistentConnection = false;
      out.headers.chunkedTransferEncoding = false;
      headersPrepared = true;
      socketDetached = true;
      await request.drain<void>().catchError((Object _) {});
      final socket = await out.detachSocket(writeHeaders: true);
      clientSocket = socket;
      unawaited(socket.done.catchError((Object _) {}).whenComplete(abortForClientDisconnect));
      clientReadSub = socket.listen(
        (_) {},
        onError: (Object _) => abortForClientDisconnect(),
        cancelOnError: true,
      );

      responseConsumed = true;
      final iterator = StreamIterator<List<int>>(response);
      activeUpstreamIterator = iterator;
      var unflushedBytes = 0;
      try {
        while (!clientDisconnected && await iterator.moveNext()) {
          if (clientDisconnected) break;
          final chunk = iterator.current;
          socket.add(chunk);
          unflushedBytes += chunk.length;
          // 合并写出至 128KB 再刷出，避免逐包 flush 拖垮吞吐，同时保留背压与断连响应速度。
          if (unflushedBytes >= _flushBatchBytes) {
            unflushedBytes = 0;
            await socket.flush();
          }
        }
        if (!clientDisconnected) {
          if (unflushedBytes > 0) await socket.flush();
          upstreamCompleted = true;
          await socket.close();
        } else {
          socket.destroy();
        }
      } finally {
        activeUpstreamIterator = null;
        await iterator.cancel().catchError((Object _) {});
      }
    } catch (error) {
      try {
        activeUpstreamRequest?.abort();
      } catch (_) {}
      if (!responseConsumed && activeUpstreamResponse != null) {
        responseConsumed = true;
        await activeUpstreamResponse.listen(null).cancel().catchError((Object _) {});
      }
      final isClientWriteError = clientSocket != null && error is SocketException;
      if (clientDisconnected || isClientWriteError) {
        clientSocket?.destroy();
        return;
      }
      AppLogger.instance.warning(
        'local media proxy failed (${Uri.tryParse(entry.url)?.host ?? ''}): $error',
        tag: 'player',
      );
      if (clientSocket != null) {
        clientSocket.destroy();
      } else {
        if (!headersPrepared) {
          try {
            out.statusCode = HttpStatus.badGateway;
          } catch (_) {}
        }
        try {
          await out.close();
        } catch (_) {}
      }
    } finally {
      await clientReadSub?.cancel().catchError((Object _) {});
    }
  }

  static ({int start, int end, bool hasRange})? _parseSimpleRange(
    String? rangeHeader,
    int totalLength,
  ) {
    if (totalLength <= 0) return null;
    if (rangeHeader == null || rangeHeader.trim().isEmpty) {
      return (start: 0, end: totalLength - 1, hasRange: false);
    }
    final trimmed = rangeHeader.trim();
    if (!trimmed.startsWith('bytes=') || trimmed.contains(',')) return null;
    final spec = trimmed.substring('bytes='.length);
    final dash = spec.indexOf('-');
    if (dash <= 0) return null; // 后缀区间（bytes=-500）不走头部拼接。
    final start = int.tryParse(spec.substring(0, dash).trim());
    if (start == null || start < 0 || start >= totalLength) return null;
    final endText = spec.substring(dash + 1).trim();
    final end = endText.isEmpty
        ? totalLength - 1
        : int.tryParse(endText)?.clamp(start, totalLength - 1);
    if (end == null || end < start) return null;
    return (start: start, end: end, hasRange: true);
  }

  /// 先 0ms 吐出预热缓存的前段字节，再向上游无缝发起剩余区间续传并拼接到同一 socket。
  Future<void> _serveWarmSpliced({
    required HttpRequest request,
    required _RegisteredStream entry,
    required _WarmHeadEntry warm,
    required int start,
    required int end,
    required bool hasRange,
  }) async {
    HttpClientRequest? activeUpstreamRequest;
    HttpClientResponse? activeUpstreamResponse;
    StreamIterator<List<int>>? activeUpstreamIterator;
    Socket? clientSocket;
    StreamSubscription<List<int>>? clientReadSub;
    final out = request.response;
    var clientDisconnected = false;
    var upstreamCompleted = false;
    var responseConsumed = false;

    void abortForClientDisconnect() {
      clientDisconnected = true;
      if (!upstreamCompleted) {
        try {
          activeUpstreamRequest?.abort();
        } catch (_) {}
        unawaited(activeUpstreamIterator?.cancel().catchError((Object _) {}));
      }
    }

    try {
      out.bufferOutput = false;
      out.persistentConnection = false;
      out.headers.chunkedTransferEncoding = false;
      out.statusCode = hasRange ? HttpStatus.partialContent : HttpStatus.ok;
      out.headers.set(HttpHeaders.contentTypeHeader, warm.contentType);
      out.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      if (hasRange) {
        out.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$end/${warm.totalLength}',
        );
      }
      out.headers.contentLength = end - start + 1;
      await request.drain<void>().catchError((Object _) {});
      final socket = await out.detachSocket(writeHeaders: true);
      clientSocket = socket;
      unawaited(
        socket.done
            .catchError((Object _) {})
            .whenComplete(abortForClientDisconnect),
      );
      clientReadSub = socket.listen(
        (_) {},
        onError: (Object _) => abortForClientDisconnect(),
        cancelOnError: true,
      );

      // 立刻将预热前段刷给 mpv，不等后续上游连接完成即可开始解析 MP4 头。
      final headSlice = Uint8List.sublistView(warm.bytes, start);
      socket.add(headSlice);
      await socket.flush();
      if (clientDisconnected) {
        socket.destroy();
        return;
      }

      final tailStart = warm.bytes.length;
      if (tailStart > end) {
        upstreamCompleted = true;
        await socket.close();
        return;
      }

      final upstream = await _openUpstream(
        method: 'GET',
        rawUrl: entry.url,
        configuredHeaders: entry.headers,
        incomingHeaders: request.headers,
        overrideRange: 'bytes=$tailStart-$end',
        onRequestCreated: (req) {
          activeUpstreamRequest = req;
          if (clientDisconnected) {
            try {
              req.abort();
            } catch (_) {}
          }
        },
      );
      final response = upstream.response;
      activeUpstreamResponse = response;
      if (clientDisconnected ||
          response.statusCode != HttpStatus.partialContent) {
        responseConsumed = true;
        await response.listen(null).cancel().catchError((Object _) {});
        socket.destroy();
        return;
      }

      responseConsumed = true;
      final iterator = StreamIterator<List<int>>(response);
      activeUpstreamIterator = iterator;
      var unflushedBytes = 0;
      try {
        while (!clientDisconnected && await iterator.moveNext()) {
          if (clientDisconnected) break;
          final chunk = iterator.current;
          socket.add(chunk);
          unflushedBytes += chunk.length;
          if (unflushedBytes >= _flushBatchBytes) {
            unflushedBytes = 0;
            await socket.flush();
          }
        }
        if (!clientDisconnected) {
          if (unflushedBytes > 0) await socket.flush();
          upstreamCompleted = true;
          await socket.close();
        } else {
          socket.destroy();
        }
      } finally {
        activeUpstreamIterator = null;
        await iterator.cancel().catchError((Object _) {});
      }
    } catch (_) {
      try {
        activeUpstreamRequest?.abort();
      } catch (_) {}
      if (!responseConsumed && activeUpstreamResponse != null) {
        responseConsumed = true;
        await activeUpstreamResponse
            .listen(null)
            .cancel()
            .catchError((Object _) {});
      }
      clientSocket?.destroy();
    } finally {
      await clientReadSub?.cancel().catchError((Object _) {});
    }
  }

  Future<({HttpClientResponse response, Uri uri})> _openUpstream({
    required String method,
    required String rawUrl,
    required Map<String, String> configuredHeaders,
    required HttpHeaders incomingHeaders,
    required void Function(HttpClientRequest request) onRequestCreated,
    String? overrideRange,
  }) async {
    final client = _httpClient();
    final initialHost = Uri.tryParse(rawUrl)?.host.toLowerCase() ?? '';
    var currentUri = Uri.parse(CdnHostRewriter.rewriteUrl(rawUrl));

    for (var hop = 0; ; hop++) {
      final upstreamRequest = await client.openUrl(method, currentUri);
      onRequestCreated(upstreamRequest);
      upstreamRequest.followRedirects = false;

      final sameOrigin =
          hop == 0 ||
          currentUri.host.toLowerCase() == initialHost ||
          CdnHostRewriter.canonicalHost(currentUri.host).toLowerCase() == initialHost;
      configuredHeaders.forEach((name, value) {
        if (!sameOrigin && name.toLowerCase() == HttpHeaders.cookieHeader) {
          return;
        }
        upstreamRequest.headers.set(name, value);
      });

      final range = overrideRange ?? incomingHeaders.value(HttpHeaders.rangeHeader);
      if (range != null && range.isNotEmpty) {
        upstreamRequest.headers.set(HttpHeaders.rangeHeader, range);
      }
      final ifRange = incomingHeaders.value(HttpHeaders.ifRangeHeader);
      if (ifRange != null && ifRange.isNotEmpty) {
        upstreamRequest.headers.set(HttpHeaders.ifRangeHeader, ifRange);
      }

      final response = await upstreamRequest.close();
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (_isRedirect(response.statusCode) && location != null && hop < _maxRedirects) {
        await response.drain<void>().catchError((Object _) {});
        final next = currentUri.resolve(location);
        currentUri = Uri.parse(CdnHostRewriter.rewriteUrl(next.toString()));
        continue;
      }
      return (response: response, uri: currentUri);
    }
  }

  static bool _isRedirect(int statusCode) =>
      statusCode == HttpStatus.movedPermanently ||
      statusCode == HttpStatus.found ||
      statusCode == HttpStatus.seeOther ||
      statusCode == HttpStatus.temporaryRedirect ||
      statusCode == HttpStatus.permanentRedirect;

  static void _copyResponseHeaders(HttpHeaders source, HttpHeaders target) {
    const passThrough = [
      HttpHeaders.contentTypeHeader,
      HttpHeaders.contentLengthHeader,
      HttpHeaders.contentRangeHeader,
      HttpHeaders.acceptRangesHeader,
      HttpHeaders.etagHeader,
      HttpHeaders.lastModifiedHeader,
    ];
    for (final name in passThrough) {
      final value = source.value(name);
      if (value != null && value.isNotEmpty) {
        target.set(name, value);
      }
    }
  }
}
