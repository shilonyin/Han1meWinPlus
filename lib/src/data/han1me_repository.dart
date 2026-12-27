import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/request_priority.dart';
import '../domain/models/video.dart';
import '../domain/models/account.dart';
import '../domain/models/library.dart';
import '../domain/models/site_notification.dart';
import 'local/author_id_cache.dart';
import 'remote/han1me_api.dart';
import 'remote/han1me_http_client.dart';
import 'remote/jav/jav_api.dart';
import 'remote/jav/jav_site.dart';
import 'remote/webview_environment.dart';
import 'remote/webview_page_fetcher.dart';
import 'remote/login_outcome.dart';

/// HTTP 客户端。这里把「WebView 正在用的那个 WebView2 环境」传给它 ——
/// 网页登录写进自定义环境（`%APPDATA%\<产品名>\webview2`）的 cookie，必须由
/// 同一个环境来读，否则读的是默认环境（exe 同目录）那份空库，登录态永远读不到。
/// 闭包是**惰性**的：环境要异步创建，取的时候可能还没好，那时先退回默认实例。
final han1meHttpClientProvider = Provider((ref) => Han1meHttpClient(webViewEnvironment: () => ref.read(webViewEnvironmentProvider).valueOrNull));
final han1meRepositoryProvider = Provider((ref) {
  final http = ref.read(han1meHttpClientProvider);
  // AV 源在 Dart 被 Cloudflare 按 TLS 指纹拦下时会改用真实 Chromium 代取。
  return Han1meRepository(Han1meApi(http, ref.read(webViewPageFetcherProvider)), JavApi(http, ref.read(webViewPageFetcherProvider)));
});

/// 站点数据的统一入口。
///
/// hanime1 系（含它的镜像站）走 [Han1meApi]；AV 视频源走 [JavApi]。两者是两套完全
/// 不同的站点，只能靠当前的站点地址来分辨，所以每个方法都先问一次
/// [javSiteFor]。账号、清单、评论这些只有 hanime1 才有的能力，在 AV 源下会降级为
/// 「空结果」而不是报错，界面才不会弹一堆无意义的失败提示。
class Han1meRepository {
  Han1meRepository(this._api, this._jav);

  final Han1meApi _api;
  final JavApi _jav;
  final _requests = <String, Future<dynamic>>{};

  Future<T> _merge<T>(String key, Future<T> Function() request) {
    final existing = _requests[key];
    if (existing != null) return existing as Future<T>;
    final future = request();
    _requests[key] = future;
    // remove 的返回值就是原 Future，直接返回会让清理链再次抛出同一个异常。
    void remove() {
      if (identical(_requests[key], future)) _requests.remove(key);
    }
    future.then<void>((_) => remove(), onError: (Object _) => remove());
    return future;
  }

  /// [onSectionFilled] 只对 hanime1 系生效（见 [Han1meApi.home]）；AV 源的首页
  /// 没有补齐这一步，回调不会被调用。
  Future<HomeFeed> home(String baseUrl, {void Function(int index, HomeSection section)? onSectionFilled, int minRailItems = Han1meApi.defaultRailItems}) {
    final jav = javSiteFor(baseUrl);
    if (jav != null) return _merge('jav-home:$baseUrl', () => _jav.home(jav));
    // 同一站点的首页只拿一次：首页首屏与搜索页取分类会几乎同时调到这里，
    // 不合并就是两次完整的首页请求。回调跟随最先发起的那次（首页首屏），
    // 后到的一方拿到同一份数据、不需要补齐回调。
    // 去重键带上补齐数量：全屏和窗口模式要的张数不同，不能共用一次请求的结果。
    return _merge('home:$baseUrl:$minRailItems', () => _api.home(baseUrl, onSectionFilled: onSectionFilled, minRailItems: minRailItems));
  }

  Future<SearchResult> search({
    required String baseUrl,
    required String query,
    required String genre,
    required String sort,
    required String date,
    required String duration,
    required List<String> tags,
    required bool broad,
    required String type,
    required int page,
    RequestPriority priority = RequestPriority.normal,
  }) {
    final jav = javSiteFor(baseUrl);
    if (jav != null) return _merge('jav-search:$baseUrl:$query:$genre:$page', () => _jav.search(jav, keyword: query, genre: genre, page: page));
    final priorityKey = priority == RequestPriority.normal ? '' : ':${priority.name}';
    return _merge(
      'search:$baseUrl:$query:$genre:$sort:$date:$duration:${tags.join(',')}:$broad:$type:$page$priorityKey',
      () => _api.search(
        baseUrl: baseUrl,
        query: query,
        genre: genre,
        sort: sort,
        date: date,
        duration: duration,
        tags: tags,
        broad: broad,
        type: type,
        page: page,
        priority: priority,
      ),
    );
  }

  /// 作者页的数据源：站点的用户上传页（`/user/<id>/uploaded`）。
  ///
  /// 与 [search] 的区别：搜索是按关键字模糊匹配，会把作者名只出现在标题里的
  /// 别人的片子一起带回来；这个页面才是「这个用户上传过的全部影片」。
  Future<UserUploadPage> userUploads({
    required String baseUrl,
    required String artistId,
    required String sort,
    required int page,
  }) => _merge(
    'user-uploads:$baseUrl:$artistId:$sort:$page',
    () => _api.userUploads(baseUrl: baseUrl, artistId: artistId, sort: sort, page: page),
  );

  /// 当前登录用户的审核中视频列表（`/user/<id>/pending`）。
  Future<SearchResult> userPendingUploads({
    required String baseUrl,
    required String userId,
    int page = 1,
  }) {
    if (javSiteFor(baseUrl) != null) {
      return Future.value(const SearchResult(items: [], page: 1, totalPages: 1));
    }
    return _merge(
      'user-pending-uploads:$baseUrl:$userId:$page',
      () => _api.userPendingUploads(baseUrl: baseUrl, userId: userId, page: page),
    );
  }

  Future<PreviewFeed> previews(String baseUrl, String month) => _merge('previews:$baseUrl:$month', () => _api.previews(baseUrl, month));

  static const Duration _videoDetailTtl = Duration(minutes: 3);
  static const int _videoDetailCacheLimit = 32;
  final _videoDetailCache = <String, ({VideoDetail detail, DateTime at})>{};

  void setCookie(String cookie) => _api.setCookie(cookie);
  void clearVideoDetailCache() => _videoDetailCache.clear();
  void _invalidateAccountCache() {
    _accountCache = null;
    _accountCacheKey = null;
    _accountCacheAt = null;
  }

  void _invalidateLibraryCache() {
    _libraryCache = null;
    _libraryCacheKey = null;
    _libraryCacheAt = null;
  }

  void replaceCookie(String cookie) {
    _requests.clear();
    _videoDetailCache.clear();
    _invalidateAccountCache();
    _invalidateLibraryCache();
    _api.replaceCookie(cookie);
  }
  void setCloudflareCookie(String cookie) => _api.setCookie(cookie);

  /// 同步读取尚未过期的已解析视频详情，供悬停预览转点击详情时零延迟复用。
  VideoDetail? peekCachedVideo(String baseUrl, String id) {
    final key = '$baseUrl:$id';
    final cached = _videoDetailCache[key];
    if (cached == null) return null;
    if (DateTime.now().difference(cached.at) >= _videoDetailTtl) {
      _videoDetailCache.remove(key);
      return null;
    }
    return cached.detail;
  }

  /// [preview] 为真时走悬停预览的并发通道：鼠标划过卡片触发的详情请求不该
  /// 堵住用户真正点进去的那一个（见 `Han1meApi.previewRequestConcurrency`）。
  ///
  /// 若该视频近期已由悬停预览、预取或上一轮详情解析完成，直接命中内存缓存，
  /// 避免点击卡片后再次走网络与 HTML 解析。
  Future<VideoDetail> video(
    String baseUrl,
    String id, {
    bool preview = false,
    RequestPriority priority = RequestPriority.normal,
  }) {
    final jav = javSiteFor(baseUrl);
    if (jav != null) return _merge('jav-video:$baseUrl:$id', () => _jav.video(jav, id));
    final cached = peekCachedVideo(baseUrl, id);
    if (cached != null) return Future<VideoDetail>.value(cached);
    final priorityKey = priority == RequestPriority.normal ? '' : ':${priority.name}';
    return _merge(
      'video:$baseUrl:$id${preview ? ':preview' : ''}$priorityKey',
      () async {
        final detail = await _api.video(
          baseUrl,
          id,
          preview: preview,
          priority: priority,
        );
        AuthorIdCache.remember(baseUrl, detail.artist, detail.artistId);
        final cacheKey = '$baseUrl:$id';
        _videoDetailCache.remove(cacheKey);
        _videoDetailCache[cacheKey] = (detail: detail, at: DateTime.now());
        if (_videoDetailCache.length > _videoDetailCacheLimit) {
          _videoDetailCache.remove(_videoDetailCache.keys.first);
        }
        return detail;
      },
    );
  }

  /// 直连提交账号密码（见 [Han1meApi.login]）。AV 源没有站内账号，一律当作拿不准。
  Future<LoginAttempt> login(String baseUrl, String email, String password) => javSiteFor(baseUrl) == null ? _api.login(baseUrl, email, password) : Future.value(const LoginAttempt(LoginOutcome.unknown, '这个站点没有站内账号'));

  /// AV 源没有站内账号，直接当作「未登录」。
  /// 账号资料也有缓存：它为了取用户名/头像会把整个首页拉一遍（实测 3.4 秒），
  /// 而启动时账号控制器会先后要两次（首帧一次、补资料再一次）。
  static const Duration _accountTtl = Duration(seconds: 30);
  Account? _accountCache;
  String? _accountCacheKey;
  DateTime? _accountCacheAt;

  Future<Account> account(String baseUrl) async {
    if (javSiteFor(baseUrl) != null) return const Account(cookie: '');
    final cached = _accountCache;
    final at = _accountCacheAt;
    if (cached != null && _accountCacheKey == baseUrl && at != null && DateTime.now().difference(at) < _accountTtl) {
      return cached;
    }
    final value = await _merge('account:$baseUrl', () => _api.account(baseUrl));
    _accountCache = value;
    _accountCacheKey = baseUrl;
    _accountCacheAt = DateTime.now();
    return value;
  }
  Future<void> updateProfile(String baseUrl, String id, String token, String name, String email) async {
    await _api.updateProfile(baseUrl, id, token, name, email);
    _invalidateAccountCache();
  }
  Future<void> updatePassword(String baseUrl, String id, String token, String oldPassword, String password, String confirmation) => _api.updatePassword(baseUrl, id, token, oldPassword, password, confirmation);
  /// 库（收藏 / 稍后观看 / 历史 / 订阅）的短缓存。
  ///
  /// 一次 `library()` 要拉 9 个页面（5 个 user 子页 + 订阅分页），而它会被
  /// 账号刷新、库页控制器各调一次；`_merge` 只合并「同时在飞」的那批，先后
  /// 调用就各拉一遍。实测冷启动 18 秒内 user 13 次、subscriptions 11 次。
  static const Duration _libraryTtl = Duration(seconds: 40);
  RemoteLibrary? _libraryCache;
  String? _libraryCacheKey;
  DateTime? _libraryCacheAt;

  Future<RemoteLibrary> library(String baseUrl, String id) {
    final key = '$baseUrl:$id';
    final cached = _libraryCache;
    final at = _libraryCacheAt;
    if (cached != null && _libraryCacheKey == key && at != null && DateTime.now().difference(at) < _libraryTtl) {
      return Future<RemoteLibrary>.value(cached);
    }
    return _merge('library:$key', () async {
      final value = await _api.library(baseUrl, id);
      _libraryCache = value;
      _libraryCacheKey = key;
      _libraryCacheAt = DateTime.now();
      return value;
    });
  }

  Future<void> setSubscription(String baseUrl, String token, String userId, String artistId, bool enabled) async {
    await _api.setSubscription(baseUrl, token, userId, artistId, enabled);
    _invalidateLibraryCache();
  }

  Future<void> setFavorite(String baseUrl, String token, String userId, String videoId, bool enabled) async {
    await _api.setFavorite(baseUrl, token, userId, videoId, enabled);
    _invalidateLibraryCache();
  }

  Future<void> setVideoDislike(String baseUrl, String token, String userId, String videoId, bool enabled) =>
      _api.setVideoDislike(baseUrl, token, userId, videoId, enabled);

  Future<RemoteLibraryPage> libraryTabPage(
    String baseUrl,
    String userId,
    String section,
    int page, {
    String sort = 'latest',
  }) => _merge(
    'library-page:$baseUrl:$userId:$section:$sort:$page',
    () => _api.libraryTabPage(baseUrl, userId, section, page, sort: sort),
  );

  Future<void> saveToPlaylist(String baseUrl, String token, String listId, String videoId, bool checked) async {
    await _api.saveToPlaylist(baseUrl, token, listId, videoId, checked);
    _invalidateLibraryCache();
  }

  Future<void> createPlaylist(String baseUrl, String token, String videoId, String title, String description) async {
    await _api.createPlaylist(baseUrl, token, videoId, title, description);
    _invalidateLibraryCache();
  }

  Future<PlaylistDetail> playlist(String baseUrl, String id, String sort, {int page = 1}) =>
      _api.playlist(baseUrl, id, sort, page: page);

  Future<void> deletePlaylist(String baseUrl, String token, String id) async {
    await _api.deletePlaylist(baseUrl, token, id);
    _invalidateLibraryCache();
  }

  Future<void> updatePlaylist(String baseUrl, String token, String id, String title, String description, bool delete) async {
    await _api.updatePlaylist(baseUrl, token, id, title, description, delete);
    _invalidateLibraryCache();
  }

  Future<void> removePlaylistItem(String baseUrl, String token, String id) async {
    await _api.removePlaylistItem(baseUrl, token, id);
    _invalidateLibraryCache();
  }

  Future<void> deleteHistory(String baseUrl, String token, String id) async {
    await _api.deleteHistory(baseUrl, token, id);
    _invalidateLibraryCache();
  }

  Future<List<VideoCard>> related(String baseUrl, String id) {
    final jav = javSiteFor(baseUrl);
    if (jav != null) return _jav.related(jav, id);
    return _merge('related:$baseUrl:$id', () => _api.related(baseUrl, id));
  }

  /// AV 源没有评论系统，返回空列表（详情页的评论页签会显示「暂无评论」）。
  Future<CommentPage> comments(String baseUrl, String id, {String type = 'video', int? offset}) {
    if (javSiteFor(baseUrl) != null) return Future.value(const CommentPage(comments: []));
    final offsetKey = offset == null ? '' : ':$offset';
    return _merge('comments:$baseUrl:$type:$id$offsetKey', () => _api.comments(baseUrl, id, type: type, offset: offset));
  }

  /// 顶栏通知下拉与未读角标（AV 源无站内通知，直接返回空）。
  Future<SiteNotificationDropdown> notificationDropdown(String baseUrl) {
    if (javSiteFor(baseUrl) != null) {
      return Future.value(const SiteNotificationDropdown(items: [], unreadCount: 0));
    }
    return _merge('notif-dropdown:$baseUrl', () => _api.notificationDropdown(baseUrl));
  }

  /// 完整站内通知分页列表。
  Future<SiteNotificationPage> notifications(
    String baseUrl, {
    SiteNotificationFilter filter = SiteNotificationFilter.all,
    int page = 1,
  }) {
    if (javSiteFor(baseUrl) != null) {
      return Future.value(SiteNotificationPage(items: const [], currentPage: page, totalPages: page));
    }
    return _merge(
      'notif-page:$baseUrl:${filter.queryValue}:$page',
      () => _api.notifications(baseUrl, filter: filter, page: page),
    );
  }

  Future<void> markNotificationRead(String baseUrl, String? token, String id) =>
      _api.markNotificationRead(baseUrl, token, id);

  /// 用户个人评论与回复档案分页列表。
  Future<UserCommentHistoryPage> userCommentHistory(
    String baseUrl,
    String userId, {
    UserCommentHistoryFilter filter = UserCommentHistoryFilter.all,
    int page = 1,
  }) {
    if (javSiteFor(baseUrl) != null) {
      return Future.value(UserCommentHistoryPage(items: const [], currentPage: page, totalPages: page));
    }
    return _merge(
      'user-comments:$baseUrl:$userId:${filter.queryValue}:$page',
      () => _api.userCommentHistory(baseUrl, userId, filter: filter, page: page),
    );
  }

  /// 用户点赞过的评论或回复分页列表（`/user/{id}/likes?sub=comment|reply`）。
  Future<UserCommentHistoryPage> userLikedComments(
    String baseUrl,
    String userId, {
    required UserCommentHistoryFilter filter,
    int page = 1,
  }) {
    if (javSiteFor(baseUrl) != null) {
      return Future.value(UserCommentHistoryPage(items: const [], currentPage: page, totalPages: page));
    }
    return _merge(
      'user-liked-comments:$baseUrl:$userId:${filter.queryValue}:$page',
      () => _api.userLikedComments(baseUrl, userId, filter: filter, page: page),
    );
  }

  Future<CommentPage> replies(String baseUrl, String id) => _api.replies(baseUrl, id);
  Future<void> postComment(String baseUrl, String token, String userId, String type, String targetId, String text) => _api.postComment(baseUrl, token, userId, type, targetId, text);
  Future<void> replyComment(String baseUrl, String token, String id, String text) => _api.replyComment(baseUrl, token, id, text);
  Future<void> voteComment(String baseUrl, String token, Comment comment, bool positive) => _api.voteComment(baseUrl, token, comment, positive);
  Future<void> reportComment(String baseUrl, String token, String userId, Comment comment, String reason) => _api.reportComment(baseUrl, token, userId, comment, reason);
}
