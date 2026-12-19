/// 把易被运营商按 SNI 单独拦截的图片 CDN 域名改写到同一集群的备用域名。
///
/// 参考 Han1meViewer 的 `CdnHostRewriter`：
/// `vdownload.hembed.com` 与 `1497203185.rsc.cdn77.org` 指向同一组 CDN77 边缘节点、
/// 共用同一张覆盖两者的 TLS 证书，且 `?secure=` 防盗链签名不绑定 Host。
/// 仅在直连且开启内置 Hosts 或 TLS ECH 时生效；走代理时保持原域名，避免干扰代理分流规则。
abstract final class CdnHostRewriter {
  /// 被按域名拦截的 CDN 主机 → 同集群备用主机。
  static const Map<String, String> alternateHosts = <String, String>{
    'vdownload.hembed.com': '1497203185.rsc.cdn77.org',
  };

  /// 反向映射：用于缓存键归一化，避免改写前后把同一张封面各存一份。
  static const Map<String, String> canonicalHosts = <String, String>{
    '1497203185.rsc.cdn77.org': 'vdownload.hembed.com',
  };

  /// 根据网络设置判断是否启用 CDN 备用域名改写。
  ///
  /// TLS ECH 功能的设计承诺包含图片备用源，因此单独开启 ECH 也必须打开这条改写，
  /// 不能把它错误地绑在内置 Hosts 上。代理模式始终关闭改写，避免绕过代理分流。
  static bool shouldEnable({
    required bool useBuiltInHosts,
    required bool useEch,
    required String proxyMode,
  }) =>
      proxyMode == 'direct' && (useBuiltInHosts || useEch);

  /// 当前是否启用 CDN 备用域名改写。
  static bool enabled = false;

  /// 按当前开关改写图片/媒体请求 URL；未命中或未开启时原样返回。
  static String rewriteUrl(String url, {bool? forceEnabled}) {
    if (!(forceEnabled ?? enabled) || url.isEmpty) return url;
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return url;
    final alt = alternateHosts[uri.host.toLowerCase()];
    if (alt == null) return url;
    return uri.replace(host: alt).toString();
  }

  /// 把备用域名还原回原始规范域名，供 `imageCacheKey` 复用已有磁盘缓存。
  static String canonicalHost(String host) =>
      canonicalHosts[host.toLowerCase()] ?? host;
}
