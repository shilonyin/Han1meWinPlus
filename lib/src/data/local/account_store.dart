import 'dart:convert';

import '../../domain/models/account.dart';
import 'preferences_store.dart';

class AccountStore {
  static const _accountsKey = 'accounts_v2';
  static const _activeAccountKey = 'active_account_v2';
  static const _cloudflareKey = 'cloudflare_cookie_v2';
  final _preferences = PreferencesStore.instance;

  Future<Account?> read(String baseUrl) async {
    final accounts = await readAll(baseUrl);
    if (accounts.isEmpty) return null;
    final activeId = await _preferences.getString('$_activeAccountKey:${_host(baseUrl)}');
    if (activeId == null) {
      await activate(baseUrl, accounts.first.id!);
      return accounts.first;
    }
    for (final account in accounts) {
      if (account.id == activeId) return account;
    }
    return null;
  }

  Future<List<Account>> readAll(String baseUrl) async {
    final accounts = await _readRaw(baseUrl);
    if (accounts.isEmpty) return accounts;
    return _fillMissingAvatars(accounts, _host(baseUrl));
  }

  /// 站点换域名后，新域的账号记录常常只有 cookie、没有 profile：
  /// `Han1meApi.account` 要访问首页，被 Cloudflare 挡下就抛异常，
  /// 于是头像/昵称永远刷不进来。头像是同一套 CDN 地址，跨域通用，
  /// 所以这里从「同 id 的其他域记录」借一个补上。
  Future<List<Account>> _fillMissingAvatars(
    List<Account> accounts,
    String currentHost,
  ) async {
    if (accounts.every((account) => account.avatarUrl?.isNotEmpty == true)) {
      return accounts;
    }
    final others = <Account>[];
    for (final host in const ['hanime1.me', 'hanime1.com', 'hanimeone.me']) {
      if (host == currentHost) continue;
      // 必须带 scheme：_readRaw 内部用 Uri.parse(...).host 取域，
      // 裸域名解析出来的 host 是空串，会去读一个不存在的 key。
      others.addAll(await _readRaw('https://$host'));
    }
    if (others.isEmpty) return accounts;
    return [
      for (final account in accounts)
        if (account.avatarUrl?.isNotEmpty == true)
          account
        else
          account.copyWith(
            avatarUrl: _avatarFor(account.id, others),
          ),
    ];
  }

  String? _avatarFor(String? id, List<Account> others) {
    if (id == null) return null;
    for (final other in others) {
      if (other.id == id && other.avatarUrl?.isNotEmpty == true) {
        return other.avatarUrl;
      }
    }
    return null;
  }

  Future<List<Account>> _readRaw(String baseUrl) async {
    final value = await _preferences.getString('$_accountsKey:${_host(baseUrl)}');
    if (value == null) {
      if (_host(baseUrl) != 'hanimeone.me') return const [];
      final legacy = await _preferences.getString('account_v1');
      if (legacy == null) return const [];
      try {
        final account = Account.fromJson(Map<String, dynamic>.from(jsonDecode(legacy) as Map));
        return account.id == null || account.cookie.isEmpty ? const [] : [account];
      } catch (_) {
        return const [];
      }
    }
    try {
      return (jsonDecode(value) as List)
          .map((item) => Account.fromJson(Map<String, dynamic>.from(item as Map)))
          .where((account) => account.id != null && account.cookie.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<void> write(String baseUrl, Account account) async {
    if (account.id == null) return;
    final accounts = await readAll(baseUrl);
    final next = [account, ...accounts.where((item) => item.id != account.id)];
    await _preferences.setString('$_accountsKey:${_host(baseUrl)}', jsonEncode(next.map((item) => item.toJson()).toList()));
    await _preferences.setString('$_activeAccountKey:${_host(baseUrl)}', account.id!);
  }

  Future<void> activate(String baseUrl, String accountId) => _preferences.setString('$_activeAccountKey:${_host(baseUrl)}', accountId);

  Future<void> remove(String baseUrl, String accountId) async {
    final accounts = await readAll(baseUrl);
    await _preferences.setString('$_accountsKey:${_host(baseUrl)}', jsonEncode(accounts.where((account) => account.id != accountId).map((account) => account.toJson()).toList()));
    if (await _preferences.getString('$_activeAccountKey:${_host(baseUrl)}') == accountId) {
      await _preferences.remove('$_activeAccountKey:${_host(baseUrl)}');
    }
  }

  Future<String?> readCloudflareCookie(String baseUrl) async {
    final value = await _preferences.getString('$_cloudflareKey:${_host(baseUrl)}');
    if (value != null || _host(baseUrl) != 'hanimeone.me') return value;
    return _preferences.getString('cloudflare_cookie_v1');
  }
  Future<void> writeCloudflareCookie(String baseUrl, String value) => _preferences.setString('$_cloudflareKey:${_host(baseUrl)}', value);

  String _host(String baseUrl) => Uri.parse(baseUrl).host;
}
