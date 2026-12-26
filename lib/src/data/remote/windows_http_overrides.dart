import 'dart:io';

import 'windows_connection_factory.dart';
import 'windows_proxy.dart';
import 'windows_registry.dart';

class WindowsHttpOverrides extends HttpOverrides {
  WindowsHttpOverrides({
    required this.proxy,
    required this.useBuiltInHosts,
    required this.useDoh,
    required this.dohPreset,
    required this.dohCustomUrl,
    required this.dohBootstrapIps,
    required this.dohTimeoutSeconds,
    this.customHosts = '',
    this.useEch = true,
  });

  final String proxy;
  final bool useBuiltInHosts;
  final bool useDoh;
  final String dohPreset;
  final String dohCustomUrl;
  final String dohBootstrapIps;
  final int dohTimeoutSeconds;
  final String customHosts;
  final bool useEch;

  /// 按设置里的代理模式解析出 Dart `findProxy` 用的规则。
  ///
  /// `direct` 返回 `DIRECT`——只有这时「内置 Hosts」与 DoH 才真正生效，因为走代理时
  /// 连接工厂会把连接交给代理，内置地址一律被绕过（实测直连内置 IP 反而更快）。
  ///
  /// `custom` 模式下地址非法（缺少端口、scheme 不支持等）时同样返回 `DIRECT`：
  /// 报错在设置页给出（见 [WindowsProxy.validate]），网络栈这边只保证不崩、
  /// 不把 SOCKS 端口当 HTTP 代理去说话。
  static Future<String> resolveRule({required String mode, required String custom}) async {
    if (mode == 'direct') return 'DIRECT';
    if (mode == 'custom') return WindowsProxy.rule(custom) ?? 'DIRECT';
    return systemProxy();
  }

  /// 用户手填的代理地址 → 规则串；填得不对/不支持时返回 null。
  ///
  /// 单独暴露出来给 WebView 那条路用：WebView 跟随系统代理（见
  /// `webViewProxyRule`），但当用户明确手填了代理时应当以用户的为准。
  static String? ruleForCustom(String custom) => WindowsProxy.rule(custom);

  static const Duration _systemProxyCacheTtl = Duration(seconds: 5);
  static ({String rule, DateTime at})? _systemProxyCache;
  static Future<String>? _systemProxyInFlight;

  /// 清空系统代理短缓存（在用户手动切换网络设置或刷新诊断时调用）。
  static void invalidateSystemProxyCache() {
    _systemProxyCache = null;
  }

  static Future<String> systemProxy({bool forceRefresh = false}) async {
    final environmentProxy = Platform.environment['HTTPS_PROXY'] ??
        Platform.environment['https_proxy'] ??
        Platform.environment['HTTP_PROXY'] ??
        Platform.environment['http_proxy'];
    final environmentRule = WindowsProxy.rule(environmentProxy);
    if (environmentRule != null) return environmentRule;
    if (!forceRefresh) {
      final cached = _systemProxyCache;
      if (cached != null &&
          DateTime.now().difference(cached.at) < _systemProxyCacheTtl) {
        return cached.rule;
      }
      final pending = _systemProxyInFlight;
      if (pending != null) return pending;
    }
    final task = _readSystemProxy().then((rule) {
      _systemProxyCache = (rule: rule, at: DateTime.now());
      return rule;
    });
    _systemProxyInFlight = task;
    try {
      return await task;
    } finally {
      if (identical(_systemProxyInFlight, task)) _systemProxyInFlight = null;
    }
  }

  static Future<String> _readSystemProxy() async {
    if (Platform.isMacOS) return _macosSystemProxy();
    if (Platform.isLinux) return _linuxSystemProxy();
    if (!Platform.isWindows) return 'DIRECT';
    try {
      const subKey =
          r'Software\Microsoft\Windows\CurrentVersion\Internet Settings';
      final enabled = WindowsRegistry.readDword(
        WindowsRegistry.hkeyCurrentUser,
        subKey,
        'ProxyEnable',
      );
      if (enabled != 1) return 'DIRECT';
      final value = WindowsRegistry.readString(
        WindowsRegistry.hkeyCurrentUser,
        subKey,
        'ProxyServer',
      );
      return WindowsProxy.rule(value) ?? 'DIRECT';
    } catch (_) {
      return 'DIRECT';
    }
  }

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context)
      ..connectionTimeout = const Duration(seconds: 20)
      ..idleTimeout = const Duration(seconds: 45)
      ..maxConnectionsPerHost = 10;
    final hasCustomHosts = customHosts.trim().isNotEmpty;
    if (useBuiltInHosts || useDoh || useEch || hasCustomHosts) {
      client.connectionFactory = WindowsConnectionFactory(
        useBuiltInHosts: useBuiltInHosts,
        useDoh: useDoh,
        dohPreset: dohPreset,
        dohCustomUrl: dohCustomUrl,
        dohBootstrapIps: dohBootstrapIps,
        dohTimeoutSeconds: dohTimeoutSeconds,
        customHosts: customHosts,
        useEch: useEch,
      ).call;
    }
    client.findProxy = (_) => proxy;
    if (useBuiltInHosts || hasCustomHosts) {
      client.badCertificateCallback = (cert, host, port) => WindowsConnectionFactory.hanimeHosts.contains(host);
    }
    return client;
  }

  static Future<String> _linuxSystemProxy() async {
    try {
      Future<String?> setting(String schema, String key) async {
        final result = await Process.run('gsettings', ['get', schema, key]);
        if (result.exitCode != 0) return null;
        final value = result.stdout.toString().trim();
        if (value.isEmpty || value == "''") return null;
        return value.replaceAll(RegExp(r"^'|'$"), '');
      }

      final mode = await setting('org.gnome.system.proxy', 'mode');
      if (mode == null || mode == 'none' || mode == 'auto') return 'DIRECT';
      Future<String?> pair(String prefix) async {
        final host = await setting('org.gnome.system.proxy.$prefix', 'host');
        if (host == null || host.isEmpty) return null;
        final port = await setting('org.gnome.system.proxy.$prefix', 'port');
        return WindowsProxy.rule('$host:$port');
      }

      final https = await pair('https');
      if (https != null) return https;
      final http = await pair('http');
      if (http != null) return http;
      return await pair('socks') ?? 'DIRECT';
    } catch (_) {
      return 'DIRECT';
    }
  }

  static Future<String> _macosSystemProxy() async {
    try {
      final result = await Process.run('scutil', ['--proxy']);
      if (result.exitCode != 0) return 'DIRECT';
      final output = result.stdout.toString();
      String? proxyRule(String enableKey, String hostKey, String portKey) {
        if (!RegExp('$enableKey\\s*:\\s*1').hasMatch(output)) return null;
        final host = RegExp('$hostKey\\s*:\\s*(\\S+)').firstMatch(output)?.group(1);
        final port = RegExp('$portKey\\s*:\\s*(\\d+)').firstMatch(output)?.group(1);
        if (host == null || port == null) return null;
        return WindowsProxy.rule('$host:$port');
      }
      return proxyRule('HTTPSEnable', 'HTTPSProxy', 'HTTPSPort') ??
          proxyRule('HTTPEnable', 'HTTPProxy', 'HTTPPort') ??
          proxyRule('SOCKSEnable', 'SOCKSProxy', 'SOCKSPort') ??
          'DIRECT';
    } catch (_) {
      return 'DIRECT';
    }
  }
}
