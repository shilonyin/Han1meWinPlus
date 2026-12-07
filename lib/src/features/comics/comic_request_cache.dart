/// 漫画源 GET 请求的内存缓存，对齐 参考实现 的 NetworkCacheManager。
///
/// 没有这一层时，退出漫画再进一次，「详情 → 章节图」全部重来，每次都重新握手、重新下载。
/// 进同一本书两次是阅读里最常见的操作，这一层省掉的就是这部分重复请求。
///
/// 按距上次写入的时间分三档：
///   * [freshWindow] 内直接用缓存，不发请求；
///   * 未过期：先发 HEAD 比对校验值，没变就用缓存，省掉正文的传输；
///   * 其余：调用方正常请求，成功后 [put] 写入。
///
/// 只缓存 GET 且状态码小于 400 的响应：POST 有副作用，失败响应缓存了只会让一次偶发错误变成「这本书一直打不开」。
/// 超过新鲜窗口后对一条缓存的处理方式。
enum Revalidation {
  /// 没有可用缓存，调用方正常请求。
  none,
  /// 源站给了校验值，先发 HEAD 核实再决定。
  verify,
  /// 源站没给校验值，有效期内直接信任。
  trust,
}

class ComicRequestCache {
  ComicRequestCache({
    this.freshWindow = const Duration(seconds: 5),
    this.expiry = const Duration(hours: 2),
    this.maxEntries = 200,
    this.maxBytes = 48 << 20,
  });

  final Duration freshWindow;
  final Duration expiry;
  final int maxEntries;

  /// 缓存的正文总字节上限。
  ///
  /// 只限条数是不够的：`response['body']` 存的是**完整响应体**。
  /// 漫画源返回的列表 JSON 单条就有几十到几百 KB，图片则是二进制，200 条能占几十 MB。
  /// 实测 20 分钟里私有内存从 612MB 涨到 933MB，这一层是其中一个来源。
  ///
  /// 48MB 的取法：默认预加载量级下，浏览一本书的列表 + 详情 + 前几话图片
  /// 差不多就这个量；再多靠 LRU 淘汰，代价是重进时重新下载一次。
  final int maxBytes;

  final _entries = <String, _Entry>{};

  /// 当前缓存的正文总字节。
  int get bytes => _bytes;
  int _bytes = 0;

  /// 是否直接命中、不必发请求。命中时把缓存的内容写进 [result] 并返回 true。
  ///
  /// [bypass] 为真（源脚本带了 `cache-time: no`）时跳过缓存并清掉这一条。
  bool take(String key, Map<String, dynamic> result, {bool bypass = false}) {
    if (bypass) {
      _remove(key);
      return false;
    }
    final entry = _entries[key];
    if (entry == null) return false;
    if (DateTime.now().difference(entry.at) >= freshWindow) return false;
    result
      ..addAll(entry.response)
      ..['headers'] = {...?entry.response['headers'] as Map?, 'venera-cache': 'true'};
    return true;
  }

  /// 超过新鲜窗口后该怎么处理这条缓存。
  Revalidation revalidate(String key) {
    final entry = _entries[key];
    if (entry == null) return Revalidation.none;
    if (DateTime.now().difference(entry.at) >= expiry) {
      _remove(key);
      return Revalidation.none;
    }
    // 没有校验值就没法向源站核实。picacg 这类源既不带 etag 也不带
    // Last-Modified，要求「必须有校验值」等于让它们永远命中不了缓存。
    // 有效期内直接信任：代价是源站在此期间更新了内容要等缓存过期才看得到。
    if (entry.validator.isEmpty) return Revalidation.trust;
    return Revalidation.verify;
  }

  /// 核实结果：源站仍认这个校验值就把缓存交出来。
  bool takeIfValidated(String key, String validator, Map<String, dynamic> result) {
    final entry = _entries[key];
    if (entry == null || entry.validator != validator) return false;
    result
      ..addAll(entry.response)
      ..['headers'] = {...?entry.response['headers'] as Map?, 'venera-cache': 'true'};
    return true;
  }

  /// 直接把仍在有效期内的缓存交出来（没有校验值可核实时用）。
  bool takeTrusted(String key, Map<String, dynamic> result) {
    final entry = _entries[key];
    if (entry == null) return false;
    result
      ..addAll(entry.response)
      ..['headers'] = {...?entry.response['headers'] as Map?, 'venera-cache': 'true'};
    return true;
  }

  /// 这条缓存的校验值；没有可用缓存或源站没给校验值时返回 null。
  String? validatorOf(String key) {
    final validator = _entries[key]?.validator;
    return validator == null || validator.isEmpty ? null : validator;
  }

  void put(String key, Map<String, dynamic> response, String validator) {
    // 同 key 覆盖时先减掉旧条目的字节，否则 `_bytes` 会越统计越多。
    _remove(key);
    final size = _sizeOf(response['body']);
    // 单条就超总量上限：不收。收进去会立刻把其他条目全挤掉，
    // 而它自己下次也未必命中（图片 URL 常带签名，同一张图换一次请求就换了 key）。
    if (size > maxBytes) return;
    // 条目数与字节数都要守住：写入顺序即 Map 的迭代顺序，淘汰最早的。
    while (_entries.length >= maxEntries || _bytes + size > maxBytes) {
      if (_entries.isEmpty) break;
      _remove(_entries.keys.first);
    }
    _entries[key] = _Entry(response, validator, DateTime.now(), size);
    _bytes += size;
  }

  /// 移除一条并同步扣减字节。`_entries` 的所有删除都要走这里。
  void _remove(String key) {
    final entry = _entries.remove(key);
    if (entry != null) _bytes -= entry.size;
  }

  /// 正文字节数。
  /// `String` 按 UTF-8 算（源码里的 `body` 是 `ResponseType.plain` 拿到的文本），
  /// `Uint8List` / `List<int>` 直接取长度。
  static int _sizeOf(Object? body) {
    if (body is String) return body.length * 3;
    if (body is List<int>) return body.length;
    return 0;
  }

  /// 校验没通过时由调用方清掉，避免下次再拿同一条去核实。
  void drop(String key) => _remove(key);

  void clear() {
    _entries.clear();
    _bytes = 0;
  }
}

class _Entry {
  const _Entry(this.response, this.validator, this.at, this.size);
  final Map<String, dynamic> response;
  final String validator;
  final DateTime at;

  /// 这条正文占的字节，写入时算一次存起来，淘汰时不必重算。
  final int size;
}
