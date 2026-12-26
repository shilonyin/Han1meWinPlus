import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../data/remote/cdn_host_rewriter.dart';
import 'app_logger.dart';

class _RegisteredStream {
  const _RegisteredStream({
    required this.url,
    required this.headers,
  });

  final String url;
  final Map<String, String> headers;
}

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

class _ChunkCacheEntry {
  const _ChunkCacheEntry({
    required this.bytes,
    required this.cachedAt,
  });

  final Uint8List bytes;
  final DateTime cachedAt;
}

/// 面向 libmpv 的本地流式 HTTP 桥接代理。
///
/// 在应用网络层与 libmpv 之间提供一层可控的 `127.0.0.1` 渐进式流中继：
/// - 复用应用统一代理、DoH、ECH 与 CDN 备用主机改写策略，避免 mpv 独立建连抖动；
/// - 预热首段与 `moov`-at-end 尾段并复用在途预热，点击播放瞬间零 RTT 吐出首包；
/// - 首 64KB 立即 flush 缩短解复用首帧延迟，稳态按 128KB 批刷维持高吞吐；
/// - 对大于 2MB 的渐进式长视频启用多并发 Range 分块滑窗预读与内存分块 LRU 缓存，
///   在单连接限速 CDN 下成倍提升缓冲速度，回拖或悬停转正片直接命中内存；
/// - 按 `token` 追踪活跃上游，注销或客户端断开时秒断旧连接，避免无效带宽占用。
class LocalMediaProxy {
  LocalMediaProxy._({HttpClient Function()? clientFactory})
      : _clientFactory = clientFactory;

  /// 全局单例，供播放器平台层按需注册网络流。
  static final LocalMediaProxy instance = LocalMediaProxy._();

  /// 仅供单元测试创建隔离实例，可注入自定义上游 [HttpClient] 工厂。
  factory LocalMediaProxy.forTesting({HttpClient Function()? clientFactory}) =>
      LocalMediaProxy._(clientFactory: clientFactory);

  HttpClient Function()? _clientFactory;
  HttpServer? _server;
  Future<HttpServer>? _starting;
  HttpClient? _client;
  final _streams = <String, _RegisteredStream>{};
  final _headCache = <String, _WarmHeadEntry>{};
  final _warming = <String, Future<_WarmHeadEntry?>>{};
  final _chunkCache = <String, _ChunkCacheEntry>{};
  final _activeByToken = <String, Set<void Function()>>{};
  final _random = Random.secure();
  int _chunkCacheBytes = 0;

  static const _maxRedirects = 5;
  static const _warmHeadBytes = 262144; // 256KB：容纳常规 MP4 moov 头与首段关键帧。
  static const _warmTailBytes = 262144; // 256KB：覆盖 moov-at-end 片源的尾部索引。
  static const _warmHeadTtl = Duration(seconds: 180);
  static const _warmHeadMaxEntries = 8;
  static const _inFlightWarmWait = Duration(milliseconds: 400);
  static const _firstFlushBytes = 65536; // 首 64KB 立即刷出，加速解复用器解析头信息。
  static const _flushBatchBytes = 131072; // 稳态每 128KB 刷一次，避免逐 8KB flush 拖慢吞吐。

  /// 启用多并发 Range 滑窗预读的最小文件与剩余区间阈值（2MB）。
  static const _segmentedMinFileBytes = 2 * 1024 * 1024;
  static const _chunkSize = 1024 * 1024; // 1MB 分块，兼顾吞吐与 Seek 粒度。
  static const _prefetchAheadChunks = 3; // 最多提前并发预读 3 块（3MB 滑窗）。
  static const _chunkCacheMaxBytes = 32 * 1024 * 1024; // 32MB 内存分块 LRU 上限。
  static const _chunkTtl = Duration(seconds: 180);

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

  /// 播放器销毁或切源时注销对应片源令牌，并立刻中止该令牌关联的在途上游连接。
  void unregister(String? token) {
    if (token == null || token.isEmpty) return;
    _streams.remove(token);
    final aborters = _activeByToken.remove(token);
    if (aborters != null) {
      for (final abort in aborters.toList(growable: false)) {
        try {
          abort();
        } catch (_) {}
      }
    }
  }

  /// 预热本地环回服务器、上游连接池与前 256KB 头字节（详情页就绪、菜单展开或预取下一集时静默调用）。
  ///
  /// 对大于 2MB 且头部未包含 `moov` 原子的 MP4，顺带异步预热末尾 256KB，消除起播二次寻尾 RTT。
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
    final inflight = _warming[url];
    if (inflight != null) {
      await inflight;
      return;
    }
    final task = _runWarmUp(url, headers: headers);
    _warming[url] = task;
    try {
      await task;
    } finally {
      if (identical(_warming[url], task)) {
        _warming.remove(url);
      }
    }
  }

  Future<_WarmHeadEntry?> _runWarmUp(
    String url, {
    required Map<String, String> headers,
  }) async {
    HttpClientRequest? activeReq;
    HttpClientResponse? activeRes;
    try {
      final client = _httpClient();
      final initialHost = Uri.tryParse(url)?.host.toLowerCase() ?? '';
      var currentUri = Uri.parse(CdnHostRewriter.rewriteUrl(url));
      HttpClientResponse? response;
      for (var hop = 0; ; hop++) {
        final req = await client.openUrl('GET', currentUri);
        activeReq = req;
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
        activeRes = res;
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
        // CDN 不支持 Range 回了 200 整文件时立刻中止连接，严禁 drain 下完几百 MB 挤爆带宽。
        try {
          activeReq.abort();
        } catch (_) {}
        await response.listen(null).cancel().catchError((Object _) {});
        return null;
      }
      final contentRange = response.headers.value(HttpHeaders.contentRangeHeader);
      final totalMatch = contentRange == null
          ? null
          : RegExp(r'/(\d+)$').firstMatch(contentRange);
      final totalLength = totalMatch == null
          ? -1
          : int.tryParse(totalMatch.group(1)!) ?? -1;
      if (totalLength <= 0) {
        try {
          activeReq.abort();
        } catch (_) {}
        await response.listen(null).cancel().catchError((Object _) {});
        return null;
      }
      final builder = BytesBuilder(copy: false);
      final iterator = StreamIterator<List<int>>(response);
      try {
        while (await iterator.moveNext()) {
          builder.add(iterator.current);
          if (builder.length >= _warmHeadBytes + 4096) break;
        }
      } finally {
        await iterator.cancel().catchError((Object _) {});
      }
      final bytes = builder.takeBytes();
      if (bytes.isEmpty) return null;
      final entry = _WarmHeadEntry(
        bytes: bytes,
        totalLength: totalLength,
        contentType:
            response.headers.value(HttpHeaders.contentTypeHeader) ?? 'video/mp4',
        cachedAt: DateTime.now(),
      );
      _headCache.remove(url);
      _headCache[url] = entry;
      while (_headCache.length > _warmHeadMaxEntries) {
        _headCache.remove(_headCache.keys.first);
      }
      // 真实大视频（> 2MB）若前 256KB 未见 MP4 `moov` 盒，异步预热末尾 256KB 加速寻尾起播。
      if (totalLength >= _segmentedMinFileBytes && !_containsMoovBox(bytes)) {
        unawaited(_warmUpTail(url, headers: headers, totalLength: totalLength));
      }
      return entry;
    } catch (_) {
      try {
        activeReq?.abort();
      } catch (_) {}
      try {
        await activeRes?.listen(null).cancel();
      } catch (_) {}
      return null;
    }
  }

  /// 粗检字节切片中是否已包含 MP4 `moov` 原子标记。
  static bool _containsMoovBox(Uint8List bytes) {
    if (bytes.length < 8) return false;
    // ASCII: 'm'(109) 'o'(111) 'o'(111) 'v'(118)
    for (var i = 4; i + 4 <= bytes.length; i++) {
      if (bytes[i] == 109 &&
          bytes[i + 1] == 111 &&
          bytes[i + 2] == 111 &&
          bytes[i + 3] == 118) {
        return true;
      }
    }
    return false;
  }

  Future<void> _warmUpTail(
    String url, {
    required Map<String, String> headers,
    required int totalLength,
  }) async {
    final tailStart = max(0, totalLength - _warmTailBytes);
    final tailEnd = totalLength - 1;
    final key = _chunkKey(url, tailStart, tailEnd);
    if (_readChunk(key) != null) return;
    HttpClientRequest? activeReq;
    try {
      final upstream = await _openUpstream(
        method: 'GET',
        rawUrl: url,
        configuredHeaders: headers,
        incomingHeaders: null,
        overrideRange: 'bytes=$tailStart-$tailEnd',
        onRequestCreated: (req) => activeReq = req,
      );
      final res = upstream.response;
      if (res.statusCode != HttpStatus.partialContent) {
        try {
          activeReq?.abort();
        } catch (_) {}
        await res.listen(null).cancel().catchError((Object _) {});
        return;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in res) {
        builder.add(chunk);
        if (builder.length > _warmTailBytes + 4096) break;
      }
      final bytes = builder.takeBytes();
      if (bytes.length == tailEnd - tailStart + 1) {
        _putChunk(key, bytes);
      }
    } catch (_) {
      try {
        activeReq?.abort();
      } catch (_) {}
    }
  }

  String _chunkKey(String url, int start, int end) => '$url|$start-$end';

  Uint8List? _readChunk(String key) {
    final entry = _chunkCache[key];
    if (entry == null) return null;
    if (DateTime.now().difference(entry.cachedAt) >= _chunkTtl) {
      _chunkCache.remove(key);
      _chunkCacheBytes -= entry.bytes.length;
      return null;
    }
    // 命中提至 LRU 尾部。
    _chunkCache.remove(key);
    _chunkCache[key] = entry;
    return entry.bytes;
  }

  void _putChunk(String key, Uint8List bytes) {
    if (bytes.isEmpty || bytes.length > _chunkCacheMaxBytes) return;
    final old = _chunkCache.remove(key);
    if (old != null) _chunkCacheBytes -= old.bytes.length;
    _chunkCache[key] = _ChunkCacheEntry(
      bytes: bytes,
      cachedAt: DateTime.now(),
    );
    _chunkCacheBytes += bytes.length;
    while (_chunkCacheBytes > _chunkCacheMaxBytes && _chunkCache.isNotEmpty) {
      final firstKey = _chunkCache.keys.first;
      final removed = _chunkCache.remove(firstKey);
      if (removed != null) _chunkCacheBytes -= removed.bytes.length;
    }
  }

  /// 在已缓存的尾块或对齐块中查找覆盖 `[start, end]` 的切片（零上游返回）。
  Uint8List? _findCachedSlice(String url, int start, int end, int totalLength) {
    final tailStart = max(0, totalLength - _warmTailBytes);
    final tailEnd = totalLength - 1;
    if (start >= tailStart && end <= tailEnd) {
      final tail = _readChunk(_chunkKey(url, tailStart, tailEnd));
      if (tail != null) {
        return Uint8List.sublistView(
          tail,
          start - tailStart,
          end - tailStart + 1,
        );
      }
    }
    final chunkIndex = start ~/ _chunkSize;
    final chunkStart = chunkIndex * _chunkSize;
    final chunkEnd = min(totalLength - 1, chunkStart + _chunkSize - 1);
    if (start >= chunkStart && end <= chunkEnd) {
      final chunk = _readChunk(_chunkKey(url, chunkStart, chunkEnd));
      if (chunk != null) {
        return Uint8List.sublistView(
          chunk,
          start - chunkStart,
          end - chunkStart + 1,
        );
      }
    }
    return null;
  }

  /// 网络设置变化时重建上游客户端，使新的代理/Hosts/DoH/ECH 规则立即生效。
  void resetHttpClient() {
    _headCache.clear();
    _chunkCache.clear();
    _chunkCacheBytes = 0;
    final old = _client;
    _client = null;
    old?.close(force: false);
  }

  /// 关闭本地代理服务器与上游连接（测试收尾或退出时使用）。
  Future<void> close() async {
    for (final token in _streams.keys.toList(growable: false)) {
      unregister(token);
    }
    _streams.clear();
    _headCache.clear();
    _warming.clear();
    _chunkCache.clear();
    _chunkCacheBytes = 0;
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
    ..idleTimeout = const Duration(seconds: 45)
    ..maxConnectionsPerHost = 16;

  String _generateToken() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  void _trackTokenAbort(String token, void Function() aborter) {
    _activeByToken.putIfAbsent(token, () => <void Function()>{}).add(aborter);
  }

  void _untrackTokenAbort(String token, void Function() aborter) {
    final set = _activeByToken[token];
    if (set == null) return;
    set.remove(aborter);
    if (set.isEmpty) _activeByToken.remove(token);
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
    final token = segments[1];
    final entry = _streams[token];
    if (entry == null) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    // 复用在途预热：若刚发出 warmUp，短等最多 400ms 复用其结果，避免重复建连。
    _WarmHeadEntry? warm = _headCache[entry.url];
    if (warm != null && DateTime.now().difference(warm.cachedAt) >= _warmHeadTtl) {
      _headCache.remove(entry.url);
      warm = null;
    }
    if (warm == null && method == 'GET') {
      final inflightWarm = _warming[entry.url];
      if (inflightWarm != null) {
        try {
          warm = await inflightWarm.timeout(_inFlightWarmWait);
        } catch (_) {
          warm = null;
        }
      }
    }

    if (warm != null && method == 'GET') {
      final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
      final parsed = _parseSimpleRange(rangeHeader, warm.totalLength);
      if (parsed != null) {
        // 1. 闭合小区间完全落在头部预热缓存内 → 0ms 零上游返回。
        if (parsed.start < warm.bytes.length && parsed.end < warm.bytes.length) {
          await _writeMemorySlice(
            request: request,
            slice: Uint8List.sublistView(warm.bytes, parsed.start, parsed.end + 1),
            start: parsed.start,
            end: parsed.end,
            totalLength: warm.totalLength,
            contentType: warm.contentType,
            hasRange: parsed.hasRange,
          );
          return;
        }
        // 2. 命中已预热尾块（moov-at-end）或内存分块 LRU 缓存 → 0ms 零上游返回。
        final cachedSlice = _findCachedSlice(
          entry.url,
          parsed.start,
          parsed.end,
          warm.totalLength,
        );
        if (cachedSlice != null) {
          await _writeMemorySlice(
            request: request,
            slice: cachedSlice,
            start: parsed.start,
            end: parsed.end,
            totalLength: warm.totalLength,
            contentType: warm.contentType,
            hasRange: parsed.hasRange,
          );
          return;
        }
        // 3. 起点落在头部预热内、终点跨出头部 → 并行续传（大视频自动升级为并发滑窗分块预读）。
        if (parsed.start < warm.bytes.length) {
          await _serveWarmSpliced(
            token: token,
            request: request,
            entry: entry,
            warm: warm,
            start: parsed.start,
            end: parsed.end,
            hasRange: parsed.hasRange,
          );
          return;
        }
        // 4. 大视频中后段 Seek 大区间请求 → 直接走并发分块滑窗预读 + 内存 LRU 缓存。
        if (warm.totalLength >= _segmentedMinFileBytes &&
            (parsed.end - parsed.start + 1) >= _segmentedMinFileBytes) {
          await _serveSegmentedRange(
            token: token,
            request: request,
            entry: entry,
            contentType: warm.contentType,
            totalLength: warm.totalLength,
            start: parsed.start,
            end: parsed.end,
            hasRange: parsed.hasRange,
          );
          return;
        }
      }
    }

    await _serveDirectPassthrough(
      token: token,
      method: method,
      request: request,
      entry: entry,
    );
  }

  Future<void> _writeMemorySlice({
    required HttpRequest request,
    required Uint8List slice,
    required int start,
    required int end,
    required int totalLength,
    required String contentType,
    required bool hasRange,
  }) async {
    request.response.statusCode =
        hasRange ? HttpStatus.partialContent : HttpStatus.ok;
    request.response.headers.set(HttpHeaders.contentTypeHeader, contentType);
    request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    if (hasRange) {
      request.response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/$totalLength',
      );
    }
    request.response.headers.contentLength = slice.length;
    request.response.add(slice);
    await request.response.close();
  }

  /// 直通流式转发（支持首 64KB 立即 flush 与客户端断开秒断上游）。
  Future<void> _serveDirectPassthrough({
    required String token,
    required String method,
    required HttpRequest request,
    required _RegisteredStream entry,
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

    _trackTokenAbort(token, abortForClientDisconnect);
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
      var sentTotal = 0;
      var unflushedBytes = 0;
      var flushedFirst = false;
      try {
        while (!clientDisconnected && await iterator.moveNext()) {
          if (clientDisconnected) break;
          final chunk = iterator.current;
          socket.add(chunk);
          sentTotal += chunk.length;
          unflushedBytes += chunk.length;
          final threshold = flushedFirst ? _flushBatchBytes : _firstFlushBytes;
          if (unflushedBytes >= threshold) {
            unflushedBytes = 0;
            flushedFirst = true;
            await socket.flush();
          }
        }
        if (!clientDisconnected) {
          if (unflushedBytes > 0 || sentTotal == 0) await socket.flush();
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
      _untrackTokenAbort(token, abortForClientDisconnect);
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

  /// 先 0ms 吐出预热缓存的前段字节，并**并行**发起剩余区间续传（大视频启用多并发滑窗预读）。
  Future<void> _serveWarmSpliced({
    required String token,
    required HttpRequest request,
    required _RegisteredStream entry,
    required _WarmHeadEntry warm,
    required int start,
    required int end,
    required bool hasRange,
  }) async {
    final tailStart = warm.bytes.length;
    final remaining = end - tailStart + 1;
    // 真实大视频（>= 2MB）且剩余区间 >= 2MB：头段直吐后接入多并发分块滑窗预读引擎。
    if (warm.totalLength >= _segmentedMinFileBytes &&
        remaining >= _segmentedMinFileBytes) {
      await _serveSegmentedRange(
        token: token,
        request: request,
        entry: entry,
        contentType: warm.contentType,
        totalLength: warm.totalLength,
        start: start,
        end: end,
        hasRange: hasRange,
        warmHead: warm,
      );
      return;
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

    void abortForClientDisconnect() {
      clientDisconnected = true;
      if (!upstreamCompleted) {
        try {
          activeUpstreamRequest?.abort();
        } catch (_) {}
        unawaited(activeUpstreamIterator?.cancel().catchError((Object _) {}));
      }
    }

    _trackTokenAbort(token, abortForClientDisconnect);
    try {
      // 在把预热前段刷给 mpv 的同时立即并行发起上游续传，消除串行等待 1 RTT。
      final upstreamFuture = tailStart <= end
          ? _openUpstream(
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
            )
          : null;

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

      final headSlice = Uint8List.sublistView(warm.bytes, start);
      socket.add(headSlice);
      await socket.flush();
      if (clientDisconnected) {
        socket.destroy();
        if (upstreamFuture != null) {
          unawaited(
            upstreamFuture.then((u) => u.response.listen(null).cancel()).catchError((Object _) {}),
          );
        }
        return;
      }

      if (upstreamFuture == null) {
        upstreamCompleted = true;
        await socket.close();
        return;
      }

      final upstream = await upstreamFuture;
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
      var flushedFirst = false;
      try {
        while (!clientDisconnected && await iterator.moveNext()) {
          if (clientDisconnected) break;
          final chunk = iterator.current;
          socket.add(chunk);
          unflushedBytes += chunk.length;
          final threshold = flushedFirst ? _flushBatchBytes : _firstFlushBytes;
          if (unflushedBytes >= threshold) {
            unflushedBytes = 0;
            flushedFirst = true;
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
      _untrackTokenAbort(token, abortForClientDisconnect);
      await clientReadSub?.cancel().catchError((Object _) {});
    }
  }

  /// 多并发 Range 分块滑窗预读 + 内存分块 LRU 引擎（用于 >= 2MB 的渐进式视频流）。
  ///
  /// 同时保持最多 [_prefetchAheadChunks] 个 1MB 分块在途下载，按顺序无缝喂给 mpv；
  /// 已完成的块自动进入 32MB 全局 LRU，回拖或重开直接零延迟命中内存。
  Future<void> _serveSegmentedRange({
    required String token,
    required HttpRequest request,
    required _RegisteredStream entry,
    required String contentType,
    required int totalLength,
    required int start,
    required int end,
    required bool hasRange,
    _WarmHeadEntry? warmHead,
  }) async {
    final out = request.response;
    Socket? clientSocket;
    StreamSubscription<List<int>>? clientReadSub;
    var clientDisconnected = false;
    final activeReqs = <HttpClientRequest>{};

    void abortAll() {
      clientDisconnected = true;
      for (final req in activeReqs.toList(growable: false)) {
        try {
          req.abort();
        } catch (_) {}
      }
      activeReqs.clear();
    }

    _trackTokenAbort(token, abortAll);

    Future<Uint8List?> fetchRangeChunk(int cStart, int cEnd) async {
      final key = _chunkKey(entry.url, cStart, cEnd);
      final cached = _readChunk(key);
      if (cached != null) return cached;
      if (clientDisconnected) return null;
      // 跨境弱网对单个 1MB 分块偶发丢包拖尾：设首字节 4s / 整块 12s 上限并允许自动重试 1 次。
      for (var attempt = 0; attempt < 2 && !clientDisconnected; attempt++) {
        HttpClientRequest? reqRef;
        try {
          final upstream = await _openUpstream(
            method: 'GET',
            rawUrl: entry.url,
            configuredHeaders: entry.headers,
            incomingHeaders: null,
            overrideRange: 'bytes=$cStart-$cEnd',
            onRequestCreated: (req) {
              reqRef = req;
              activeReqs.add(req);
              if (clientDisconnected) {
                try {
                  req.abort();
                } catch (_) {}
              }
            },
          ).timeout(const Duration(seconds: 5));
          final res = upstream.response;
          if (clientDisconnected || res.statusCode != HttpStatus.partialContent) {
            await res.listen(null).cancel().catchError((Object _) {});
            if (clientDisconnected) return null;
            continue;
          }
          final expectedLen = cEnd - cStart + 1;
          final builder = BytesBuilder(copy: false);
          final iterator = StreamIterator<List<int>>(res);
          try {
            final readWatch = Stopwatch()..start();
            while (!clientDisconnected &&
                await iterator.moveNext().timeout(const Duration(seconds: 6))) {
              builder.add(iterator.current);
              if (readWatch.elapsedMilliseconds > 12000) {
                throw TimeoutException('chunk download stalled');
              }
            }
          } finally {
            await iterator.cancel().catchError((Object _) {});
          }
          if (clientDisconnected) return null;
          final data = builder.takeBytes();
          if (data.length != expectedLen) continue;
          _putChunk(key, data);
          return data;
        } catch (_) {
          try {
            reqRef?.abort();
          } catch (_) {}
        } finally {
          if (reqRef != null) activeReqs.remove(reqRef);
        }
      }
      return null;
    }

    try {
      var cursor = start;
      // 计算需要并行滑窗拉取的对齐块列表。
      final firstNetworkOffset =
          (warmHead != null && cursor < warmHead.bytes.length)
              ? warmHead.bytes.length
              : cursor;

      final blocks = <({int start, int end})>[];
      if (firstNetworkOffset <= end) {
        var pos = firstNetworkOffset;
        while (pos <= end) {
          final nextAligned = ((pos ~/ _chunkSize) + 1) * _chunkSize;
          final blockEnd = min(end, nextAligned - 1);
          blocks.add((start: pos, end: blockEnd));
          pos = blockEnd + 1;
        }
      }

      // 立刻启动首批滑窗分块并发拉取（与头部直吐同时进行，零 RTT 间隙）。
      final inflight = <int, Future<Uint8List?>>{};
      void scheduleWindow(int nextIndex) {
        for (var i = nextIndex;
            i < blocks.length && inflight.length < _prefetchAheadChunks;
            i++) {
          if (clientDisconnected) break;
          inflight.putIfAbsent(
            i,
            () => fetchRangeChunk(blocks[i].start, blocks[i].end),
          );
        }
      }

      scheduleWindow(0);

      out.bufferOutput = false;
      out.persistentConnection = false;
      out.headers.chunkedTransferEncoding = false;
      out.statusCode = hasRange ? HttpStatus.partialContent : HttpStatus.ok;
      out.headers.set(HttpHeaders.contentTypeHeader, contentType);
      out.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      if (hasRange) {
        out.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$end/$totalLength',
        );
      }
      out.headers.contentLength = end - start + 1;
      await request.drain<void>().catchError((Object _) {});
      final socket = await out.detachSocket(writeHeaders: true);
      clientSocket = socket;
      unawaited(
        socket.done.catchError((Object _) {}).whenComplete(abortAll),
      );
      clientReadSub = socket.listen(
        (_) {},
        onError: (Object _) => abortAll(),
        cancelOnError: true,
      );

      // 若起点命中预热头，立刻 0ms 吐出。
      if (warmHead != null && cursor < warmHead.bytes.length) {
        final headEnd = min(end, warmHead.bytes.length - 1);
        socket.add(Uint8List.sublistView(warmHead.bytes, cursor, headEnd + 1));
        await socket.flush();
        cursor = headEnd + 1;
      }

      // 依次写出滑窗中就绪的分块，每消费一块立刻推进滑窗保持满并发。
      for (var i = 0; i < blocks.length && !clientDisconnected; i++) {
        scheduleWindow(i);
        final fut = inflight.remove(i) ??
            fetchRangeChunk(blocks[i].start, blocks[i].end);
        scheduleWindow(i + 1);
        final data = await fut;
        if (clientDisconnected || data == null) {
          socket.destroy();
          return;
        }
        // 分片 128KB 写出并 flush，兼顾背压与低抖动。
        var offset = 0;
        while (offset < data.length && !clientDisconnected) {
          final sliceEnd = min(data.length, offset + _flushBatchBytes);
          socket.add(Uint8List.sublistView(data, offset, sliceEnd));
          await socket.flush();
          offset = sliceEnd;
        }
        cursor = blocks[i].end + 1;
      }

      if (!clientDisconnected && cursor > end) {
        await socket.close();
      } else {
        socket.destroy();
      }
    } catch (_) {
      abortAll();
      clientSocket?.destroy();
    } finally {
      abortAll();
      _untrackTokenAbort(token, abortAll);
      await clientReadSub?.cancel().catchError((Object _) {});
    }
  }

  Future<({HttpClientResponse response, Uri uri})> _openUpstream({
    required String method,
    required String rawUrl,
    required Map<String, String> configuredHeaders,
    required HttpHeaders? incomingHeaders,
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

      final range = overrideRange ?? incomingHeaders?.value(HttpHeaders.rangeHeader);
      if (range != null && range.isNotEmpty) {
        upstreamRequest.headers.set(HttpHeaders.rangeHeader, range);
      }
      final ifRange = incomingHeaders?.value(HttpHeaders.ifRangeHeader);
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
