import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/han1me_repository.dart';
import '../../data/remote/han1me_http_client.dart';
import '../../data/remote/login_outcome.dart';
import '../../data/local/account_store.dart';
import '../../domain/models/account.dart';
import '../settings/settings_controller.dart';
import '../../data/local/library_repository.dart';

final accountStoreProvider = Provider((_) => AccountStore());
final accountProvider = AsyncNotifierProvider<AccountController, Account?>(AccountController.new);
final accountsProvider = FutureProvider<List<Account>>((ref) async {
  final baseUrl = await ref.watch(settingsProvider.selectAsync((settings) => settings.resolvedBaseUrl));
  return ref.read(accountStoreProvider).readAll(baseUrl);
});

class AccountController extends AsyncNotifier<Account?> {
  @override
  Future<Account?> build() async {
    // 只依赖「站点地址」这一个字段。
    // 原本这里是 await ref.watch(settingsProvider.future)（依赖整个设置对象），
    // 于是改任何设置都会重建账号状态，并连带把正在播放的视频详情页一起重载、
    // 把播放器拆掉重建。改成 select 之后，原先那个只在站点地址变化时失效自己的
    // ref.listen 也就多余了。
    final baseUrl = await ref.watch(settingsProvider.selectAsync((settings) => settings.resolvedBaseUrl));
    final store = ref.read(accountStoreProvider);
    final http = ref.read(han1meHttpClientProvider);
    ref.read(han1meRepositoryProvider).replaceCookie('');
    final cloudflareCookie = await store.readCloudflareCookie(baseUrl);
    if (cloudflareCookie?.isNotEmpty == true) {
      ref.read(han1meRepositoryProvider).setCloudflareCookie(cloudflareCookie!);
      if (!await http.hasCookie(baseUrl, 'cf_clearance')) {
        await http.saveCookies(cloudflareCookie, url: baseUrl);
      }
    }
    final account = await store.read(baseUrl);
    if (account == null || account.cookie.isEmpty) return null;
    final cookie = _withoutCloudflareCookie(account.cookie);
    final sanitizedAccount = account.copyWith(cookie: cookie);
    if (cookie != account.cookie) await store.write(baseUrl, sanitizedAccount);
    ref.read(han1meRepositoryProvider).setCookie(cookie);
    await http.saveCookies(cookie, url: baseUrl);
    unawaited(Future<void>.delayed(Duration.zero, () async {
      await _refresh(sanitizedAccount);
    }));
    return sanitizedAccount;
  }

  Future<void> saveCloudflareCookie(String cookie) async {
    final settings = await ref.read(settingsProvider.future);
    ref.read(han1meRepositoryProvider).setCloudflareCookie(cookie);
    await ref.read(han1meHttpClientProvider).saveCookies(cookie, url: settings.resolvedBaseUrl);
    await ref.read(accountStoreProvider).writeCloudflareCookie(settings.resolvedBaseUrl, cookie);
    await Han1meHttpClient.markCloudflareVerifiedViaWebView(settings.resolvedBaseUrl);
  }

  /// 用账号密码登录：直连提交到站点的登录接口，不经过站点的登录网页。
  ///
  /// 提交成功后会话已经存进网络客户端，这里把它接过来保存，和网页登录走到同一条路上。
  Future<LoginAttempt> login(String email, String password) async {
    final settings = await ref.read(settingsProvider.future);
    final attempt = await ref.read(han1meRepositoryProvider).login(settings.resolvedBaseUrl, email, password);
    if (attempt.outcome != LoginOutcome.success) return attempt;
    final cookie = ref.read(han1meHttpClientProvider).cookiesFor(settings.resolvedBaseUrl);
    if (_withoutCloudflareCookie(cookie).isEmpty) return const LoginAttempt(LoginOutcome.unknown, '登录接口没有返回会话');
    await saveCookie(cookie);
    return attempt;
  }

  /// 资料还没回来时再拉一次。
  ///
  /// 拉取失败很常见：首页被站点的防护拦一下，页面里就没有用户入口，账号只剩下登录信息。
  /// 所以每次进到要看名字的地方都补一次，但 [_profileRetryGap] 之内不重复。
  Future<void> ensureProfile() async {
    final account = state.valueOrNull;
    if (account == null || account.cookie.isEmpty || account.id != null) return;
    final last = _lastProfileAttempt;
    final now = DateTime.now();
    if (last != null && now.difference(last) < _profileRetryGap) return;
    _lastProfileAttempt = now;
    await _refresh(account);
  }

  DateTime? _lastProfileAttempt;

  /// 两次补拉取之间的最小间隔。
  static const _profileRetryGap = Duration(seconds: 20);

  /// 保存一次登录拿到的 cookie。[hint] 是已经知道的账号资料，比如从登录后的网页上读到的。
  ///
  /// 先把登录态立起来，界面此时显示资料的占位骨架；资料随后补上，拉取失败也不回退成未登录。
  Future<void> saveCookie(String cookie, {Account? hint}) async {
    final cloudflareCookie = _cloudflareCookie(cookie);
    final account = Account(cookie: _withoutCloudflareCookie(cookie));
    final http = ref.read(han1meHttpClientProvider);
    final settings = await ref.read(settingsProvider.future);
    ref.read(han1meRepositoryProvider).replaceCookie(account.cookie);
    if (cloudflareCookie.isNotEmpty) {
      ref.read(han1meRepositoryProvider).setCloudflareCookie(cloudflareCookie);
      await http.saveCookies(cloudflareCookie, url: settings.resolvedBaseUrl);
      await ref.read(accountStoreProvider).writeCloudflareCookie(settings.resolvedBaseUrl, cloudflareCookie);
      await Han1meHttpClient.markCloudflareVerifiedViaWebView(settings.resolvedBaseUrl);
    }
    await http.saveCookies(account.cookie, url: settings.resolvedBaseUrl);
    state = AsyncData(account);
    if (hint != null) {
      final seeded = _seed(account, hint);
      state = AsyncData(seeded);
      await ref.read(accountStoreProvider).write(settings.resolvedBaseUrl, seeded);
    }
    await _refresh(state.valueOrNull ?? account);
    ref.invalidate(accountsProvider);
  }

  /// 把抓到的资料 [profile] 合并进 [account]：空值不覆盖，抓取没拿到的字段保留原来的。
  Account _seed(Account account, Account profile) => Account(
        cookie: account.cookie,
        id: _nonEmpty(profile.id) ?? account.id,
        name: _nonEmpty(profile.name) ?? account.name,
        email: _nonEmpty(profile.email) ?? account.email,
        avatarUrl: _nonEmpty(profile.avatarUrl) ?? account.avatarUrl,
        csrfToken: _nonEmpty(profile.csrfToken) ?? account.csrfToken,
        joinedLabel: _nonEmpty(profile.joinedLabel) ?? account.joinedLabel,
        subscriberCount: profile.subscriberCount ?? account.subscriberCount,
        videoCount: profile.videoCount ?? account.videoCount,
      );

  static String? _nonEmpty(String? value) => value == null || value.trim().isEmpty ? null : value.trim();

  Future<void> activate(Account account) async {
    if (account.id == null) return;
    final settings = await ref.read(settingsProvider.future);
    final http = ref.read(han1meHttpClientProvider);
    await http.clearCookies(url: settings.resolvedBaseUrl);
    ref.read(han1meRepositoryProvider).replaceCookie('');
    final cloudflareCookie = await ref.read(accountStoreProvider).readCloudflareCookie(settings.resolvedBaseUrl);
    if (cloudflareCookie?.isNotEmpty == true) {
      ref.read(han1meRepositoryProvider).setCloudflareCookie(cloudflareCookie!);
      await http.saveCookies(cloudflareCookie, url: settings.resolvedBaseUrl);
    }
    ref.read(han1meRepositoryProvider).setCookie(account.cookie);
    await http.saveCookies(account.cookie, url: settings.resolvedBaseUrl);
    await ref.read(accountStoreProvider).activate(settings.resolvedBaseUrl, account.id!);
    state = AsyncData(account);
    ref.invalidate(accountsProvider);
  }

  Future<void> remove(Account account) async {
    if (account.id == null) return;
    final settings = await ref.read(settingsProvider.future);
    await ref.read(accountStoreProvider).remove(settings.resolvedBaseUrl, account.id!);
    if (account.id == state.valueOrNull?.id) {
      ref.read(han1meRepositoryProvider).replaceCookie('');
      await ref.read(han1meHttpClientProvider).clearCookies(url: settings.resolvedBaseUrl);
      final cloudflareCookie = await ref.read(accountStoreProvider).readCloudflareCookie(settings.resolvedBaseUrl);
      if (cloudflareCookie?.isNotEmpty == true) {
        ref.read(han1meRepositoryProvider).setCloudflareCookie(cloudflareCookie!);
        await ref.read(han1meHttpClientProvider).saveCookies(cloudflareCookie, url: settings.resolvedBaseUrl);
      }
      state = const AsyncData(null);
    }
    ref.invalidate(accountsProvider);
  }

  Future<void> refresh() async {
    final account = state.valueOrNull;
    if (account != null) await _refresh(account);
  }

  Future<void> logout() async {
    ref.read(han1meRepositoryProvider).replaceCookie('');
    final settings = await ref.read(settingsProvider.future);
    final active = state.valueOrNull;
    final cloudflareCookie = await ref.read(accountStoreProvider).readCloudflareCookie(settings.resolvedBaseUrl);
    if (cloudflareCookie?.isNotEmpty == true) ref.read(han1meRepositoryProvider).setCloudflareCookie(cloudflareCookie!);
    state = const AsyncData(null);
    if (active?.id != null) await ref.read(accountStoreProvider).remove(settings.resolvedBaseUrl, active!.id!);
    await ref.read(han1meHttpClientProvider).clearCookies(url: settings.resolvedBaseUrl);
    // `cf_clearance` 是 Cloudflare 给这台机器的通行证，跟登录哪个账号无关，退出登录
    // 不该把它一起丢掉 —— 丢掉的代价是下次开登录页先撞 CF 拦截，用户登录成功后
    // 跳转又可能被拦在首页前，登录页收不到「已离开登录页」的信号，于是又一次
    // 「网页里登录成功、应用里未登录」。这里只按域名清站点自己的会话 cookie。
    //
    // 走 `clearWebViewCookiesFor` 而不是直接 `deleteCookies`：后者拿
    // `resolvedBaseUrl`（`https://hanime1.me`，无尾斜杠、path 为空）只清到裸域，
    // 站点写在 `www.hanime1.me` 上的另一半会话会留下来，下次进登录页仍是已登录态。
    await ref.read(han1meHttpClientProvider).clearWebViewCookiesFor(settings.resolvedBaseUrl);
    if (cloudflareCookie?.isNotEmpty == true) await ref.read(han1meHttpClientProvider).saveCookies(cloudflareCookie!, url: settings.resolvedBaseUrl);
    ref.invalidate(accountsProvider);
  }

  Future<void> updateProfile(String name, String email) async {
    final account = state.valueOrNull;
    if (account?.id == null || account?.csrfToken == null) return;
    final settings = await ref.read(settingsProvider.future);
    await ref.read(han1meRepositoryProvider).updateProfile(settings.resolvedBaseUrl, account!.id!, account.csrfToken!, name, email);
    await refresh();
  }

  Future<void> updatePassword(String oldPassword, String password, String confirmation) async {
    final account = state.valueOrNull;
    if (account?.id == null || account?.csrfToken == null) return;
    final settings = await ref.read(settingsProvider.future);
    await ref.read(han1meRepositoryProvider).updatePassword(settings.resolvedBaseUrl, account!.id!, account.csrfToken!, oldPassword, password, confirmation);
  }

  Future<Account> _refresh(Account account) async {
    try {
      final settings = await ref.read(settingsProvider.future);
      final profile = await ref.read(han1meRepositoryProvider).account(settings.resolvedBaseUrl);
      final next = _seed(account, profile);
      state = AsyncData(next);
      await ref.read(accountStoreProvider).write(settings.resolvedBaseUrl, next);
      if (next.id != null) {
        // 库要拉 5 个页面（编辑 / 播放列表 / 收藏 / 点赞 / 历史 + 订阅分页），
        // 和首屏、卡片详情共用一条代理。启动瞬间就把它们发出去，用户点进任何
        // 页面都在等这批请求。这里延后到首屏稳定之后再做，库页自己还会再拉一次
        // （`remote_library_controller`），两处走同一个 `_merge` 不会重复太久。
        unawaited(
          Future<void>.delayed(const Duration(seconds: 12), () async {
            try {
              // 12 秒延迟期间用户可能已退出或切换账号，核对当前账号未变后再拉取与回写。
              if (state.valueOrNull?.id != next.id) return;
              final library = await ref.read(han1meRepositoryProvider).library(settings.resolvedBaseUrl, next.id!);
              if (state.valueOrNull?.id != next.id) return;
              await ref.read(libraryProvider.notifier).cacheRemote(library);
            } catch (_) {}
          }),
        );
      }
      ref.invalidate(accountsProvider);
      return next;
    } catch (_) {
      state = AsyncData(account);
      return account;
    }
  }

  String _withoutCloudflareCookie(String cookies) => cookies
      .split(';')
      .where((cookie) => cookie.trim().toLowerCase().split('=').first != 'cf_clearance')
      .join(';')
      .trim();

  String _cloudflareCookie(String cookies) => cookies
      .split(';')
      .where((cookie) => cookie.trim().toLowerCase().split('=').first == 'cf_clearance')
      .join(';')
      .trim();
}
