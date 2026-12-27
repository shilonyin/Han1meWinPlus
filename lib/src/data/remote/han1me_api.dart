import 'package:flutter/foundation.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:html/dom.dart' as dom;

import '../../core/app_logger.dart';
import '../../core/request_priority.dart';
import '../../core/video_quality.dart';
import '../../domain/models/account.dart';
import '../../domain/models/library.dart';
import '../../domain/models/site_notification.dart';
import '../../domain/models/video.dart';
import 'han1me_http_client.dart';
import 'webview_page_fetcher.dart';
import '../local/feed_cache_store.dart';
import 'login_outcome.dart';

/// Cloudflare 拦截。
///
/// 分两种，处理方式完全不同：
/// - **可解挑战**（`Just a moment...`，[blocked] 为 false）：走 WebView 过一次
///   就能拿到 `cf_clearance`，界面给「完成验证」入口。
/// - **硬封锁**（`Attention Required!`，[blocked] 为 true）：WAF 直接拒绝，
///   不给任何挑战页面。此时让用户去点验证是白试 —— 页面上根本没有可点的东西。
///   这种只能换网络/换 IP（常见于机房、代理 IP 被拉黑）。
class CloudflareChallengeException implements Exception {
  const CloudflareChallengeException(this.url, {this.blocked = false});

  final String url;

  /// 是否属于不给挑战的硬封锁。
  final bool blocked;

  @override
  String toString() => blocked ? 'Cloudflare blocked this network ($url)' : 'Cloudflare browser verification is required';
}

class SearchResult {
  const SearchResult({required this.items, required this.page, required this.totalPages});
  final List<VideoCard> items;
  final int page;
  final int totalPages;
}

/// 用户上传页上顺带拿到的作者资料。
///
/// 订阅数只有两个地方给：本人编辑页（[Account]）和这个公开的用户上传页。
/// 影片详情页里没有订阅数，所以「看别人的订阅者有多少」只能从这里来。
class AuthorProfile {
  const AuthorProfile({
    required this.name,
    required this.artistId,
    required this.avatarUrl,
    this.subscriberCount,
    this.videoCount,
  });

  final String name;
  final String artistId;
  final String avatarUrl;
  final int? subscriberCount;
  final int? videoCount;
}

/// `/user/<id>/uploaded` 一页的结果：影片列表 + 作者资料。
class UserUploadPage {
  const UserUploadPage({required this.result, this.profile});

  final SearchResult result;
  final AuthorProfile? profile;
}

class Han1meApi {
  Han1meApi(this._http, [this._webView]);

  final Han1meHttpClient _http;

  /// Dart 请求被 Cloudflare 按 TLS 指纹拦截时，改用真实 Chromium 取页面。
  final WebViewPageFetcher? _webView;
  String? _cookie;
  final _resolvedOrigins = <String, String>{};

  /// 站点整站跳到了另一个域名（镜像站轮换），等待用户确认。
  ///
  /// 镜像站被 301 到新域名后，播放器的 Referer 仍是配置里的旧域名，CDN 的防盗链，
  /// 校验不过 —— 不返回真正的 MP4，而是给一份只含 10 秒占位影片的 HLS 清单。
  /// 用户看到的是「页面正常、视频能点、但只有 10 秒」，很难自己诊断出原因。
  ///
  /// 只提案不自动改：换站点地址会影响登录态（cookie 按域存）与用户的镜像站设置，
  /// 得由用户自己点确认。同一进程只提示一次。
  ///
  /// **只覆盖 Dart 请求这条路**。站点被 Cloudflare 拦时走 WebView 代取，而
  /// `WebViewPageFetcher.html()` 只返回 HTML、拿不到重定向后的最终 URL ——
  /// 那条路检测不到。要补齐得给 WebView 加一个「当前 URL」的读接口。
  static String? _proposedSite;
  static String? get proposedSite => _proposedSite;
  static void clearProposedSite() => _proposedSite = null;

  /// 记下「配置站点被整站跳到了另一个 origin」。
  ///
  /// [configured] 是用户配置/当前解析出的站点，[resolved] 是跟随重定向后的最终，
  /// origin。两者不同才提案 —— 只看发往配置站点自己的请求，别处跳的不算。
  void _noteSiteRotation(String configured, String resolved) {
    if (configured == resolved) return;
    if (_proposedSite != null) return;
    // 只认「同一条路径、只换了 host」：那是整站轮换的特征。
    // 路径都变了的是跳到别的页面（比如登录页），不该当成换站。
    if (Uri.parse(configured).path != Uri.parse(resolved).path) return;
    _proposedSite = resolved;
    AppLogger.instance.warning(
      '站点整站跳转：$configured → $resolved。播放器的 Referer 仍是旧域名，'
      'CDN 防盗链会返回 10 秒占位影片 —— 建议在设置里把站点地址改成新域名。',
      tag: 'site',
    );
  }

  /// 分区补拉结果的缓存前缀与有效期。
  ///
  /// 补拉走的是分类页第 2/3 页，每个分区最多两个请求；不缓存的话每次启动
  /// 后台刷新都要重打一遍，界面就会「先显示旧的 12 张、等一会儿才补齐」。
  static const String _railExtraPrefix = 'rail_extra_v1:';
  static const Duration _railExtraTtl = Duration(hours: 6);

  final Map<String, List<VideoCard>> _railExtraMemory = {};

  /// WebView / 播放器请求头用的浏览器 UA —— 都是真正需要「像浏览器」的场景。
  /// 桌面 Dart 请求不要用它，原因见 [Han1meHttpClient.userAgentFor]。
  static String get userAgent => Han1meHttpClient.browserUserAgent;

  void setCookie(String value) => _cookie = _mergeCookies(_cookie, value);
  void replaceCookie(String value) => _cookie = value;

  /// 取某个分区的补充卡片：内存 → 磁盘 → 网络，优先复用已拉过的结果。
  Future<List<VideoCard>> _railExtra(
    String baseUrl,
    HomeSection section,
    int minRailItems, {
    RequestPriority priority = RequestPriority.normal,
  }) async {
    final more = section.moreUrl ?? '';
    if (more.isEmpty) return const <VideoCard>[];
    final key = '$_railExtraPrefix$baseUrl|$more';

    final memory = _railExtraMemory[key];
    if (memory != null && memory.isNotEmpty) return memory;

    try {
      final decoded = await FeedCacheStore.instance.read(key);
      if (decoded != null) {
        final ts = decoded['ts'] as int? ?? 0;
        if (DateTime.now().millisecondsSinceEpoch - ts <
            _railExtraTtl.inMilliseconds) {
          final items = (decoded['items'] as List? ?? const [])
              .whereType<Map>()
              .map((item) =>
                  VideoCard.fromJson(Map<String, dynamic>.from(item)))
              .toList();
          if (items.isNotEmpty) {
            _railExtraMemory[key] = items;
            return items;
          }
        }
      }
    } catch (_) {
      // 缓存坏了就当没有，重新拉。
    }

    final uri = Uri.tryParse(more);
    if (uri == null) return const <VideoCard>[];
    final q = uri.queryParameters;
    final collected = <VideoCard>[];
    // 第 2 页不够就继续第 3 页，直到凑够或站点没更多页。
    for (var page = 2; page <= 3; page++) {
      if (section.videos.length + collected.length >= minRailItems) break;
      try {
        final result = await search(
          baseUrl: baseUrl,
          query: q['query'] ?? '',
          genre: q['genre'] ?? '',
          sort: q['sort'] ?? '',
          date: q['date'] ?? '',
          duration: q['duration'] ?? '',
          tags: uri.queryParametersAll['tags[]'] ?? const <String>[],
          broad: q['broad'] == 'on',
          type: q['type'] ?? '',
          page: page,
          priority: priority,
        );
        final fresh =
            result.items.where((video) => video.id.isNotEmpty).toList();
        if (fresh.isEmpty) break;
        collected.addAll(fresh);
      } catch (_) {
        break;
      }
    }
    if (collected.isNotEmpty) {
      _railExtraMemory[key] = collected;
      try {
        await FeedCacheStore.instance.write(
          key,
          {
            'ts': DateTime.now().millisecondsSinceEpoch,
            'items': collected.map((video) => video.toJson()).toList(),
          },
        );
      } catch (_) {
        // 写盘失败不影响本次补齐。
      }
    }
    return collected;
  }

  /// 把一个分区的补充卡片并进首页给的那批，凑到 [minRailItems] 为止。
  ///
  /// 没有新增时原样返回 [section]，调用方据此跳过无意义的重建。
  static HomeSection mergeRailExtra(HomeSection section, List<VideoCard> extra, int minRailItems) {
    if (extra.isEmpty) return section;
    final seen = section.videos.map((v) => v.id).toSet();
    final merged = <VideoCard>[...section.videos];
    for (final video in extra) {
      if (merged.length >= minRailItems) break;
      if (seen.add(video.id)) merged.add(video);
    }
    if (merged.length == section.videos.length) return section;
    return HomeSection(title: section.title, videos: merged, moreUrl: section.moreUrl, isFeatured: section.isFeatured);
  }

  /// 首页每行的横向列表只渲染 12 张卡，全屏（2777 宽）需要约 10 列 × 2 排
  /// 才铺得满，右侧会空一大块。
  ///
  /// 项目已有的「自动加载更多」（explore_page 的 _fetchPage）是按 moreUrl
  /// 调用方没指定时的分区补齐数量：窗口模式（4 列 × 6 行）刚好铺满。
  static const defaultRailItems = 24;

  /// 用 search() 拉后续页；这里复用同一条路，对每个分区都生效。
  /// 注意必须拉第 2 页：第 1 页就是首页那 12 张，去重后没有任何新增，
  /// 这正是之前「只有部分分区补齐、下面仍有缺失」的原因。

  /// 取首页。
  ///
  /// 给了 [onSectionFilled] 时**不等补齐**：首页 HTML 解析完就返回每行原本的
  /// 卡片，哪个分区的补充卡片先回来就先回调哪个（给出行号和补齐后的那一行）。
  ///
  /// 等全部补齐再返回的代价实测过：补齐要走 6–8 个分类页，而且所有页面请求
  /// 共用一条串行的代取队列，首屏要等最慢的那个分区；这期间推荐位、账号页、
  /// 卡片详情的请求排在后面，一起把总等待拖长。先出首屏，补齐到了再补。
  /// [minRailItems]：每个分区凑够多少张算铺满，由调用方按当前列数算（见 `HomeRailFill`）。
  /// 不传用 [defaultRailItems]。
  Future<HomeFeed> home(String baseUrl, {void Function(int index, HomeSection section)? onSectionFilled, int minRailItems = Han1meApi.defaultRailItems}) async {
    // 这里只拿 HTML 文本，不拿 `dom.Document`：文档树发不进 isolate，而首页这份
    // HTML 的解析加几十次 querySelectorAll 正是帧监控里 `build最慢=1200ms` 的来源。
    // 解析与字段提取整体下沉到 [_parseHome]，只把纯数据传回来。
    final html = await _html('$baseUrl/');
    final parsed = await _runParseHome(html, baseUrl);
    final sections = <HomeSection>[
      for (final raw in parsed.sections)
        HomeSection(
          title: raw['title'] as String,
          moreUrl: raw['moreUrl'] as String?,
          videos: (raw['videos'] as List).map(_cardFromMap).toList(growable: false),
        ),
    ];
    // 首页每行的横向列表只渲染 12 张卡，全屏（2777 宽）需要约 10 列 × 2 排
    // 才铺得满，右侧会空一大块。
    //
    // 项目已有的「自动加载更多」（explore_page 的 _fetchPage）是按 moreUrl
    // 用 search() 拉后续页；这里复用同一条路，对每个分区都生效。
    // 注意必须拉第 2 页：第 1 页就是首页那 12 张，去重后没有任何新增，
    // 这正是之前「只有部分分区补齐、下面仍有缺失」的原因。
    final fillers = <Future<List<VideoCard>>>[];
    for (final section in sections) {
      fillers.add(
        section.videos.length >= minRailItems
            ? Future<List<VideoCard>>.value(const <VideoCard>[])
            : _railExtra(
                baseUrl,
                section,
                minRailItems,
                priority: RequestPriority.prefetch,
              ),
      );
    }

    final featured = parsed.featured.map(_cardFromMap).toList(growable: false);
    final feed = HomeFeed(sections: sections, featured: featured);
    if (onSectionFilled == null) {
      // 不回调的调用方（搜索页取分类等）仍拿到补齐完的版本，行为与之前一致。
      final extras = await Future.wait(fillers);
      return HomeFeed(
        sections: [for (var i = 0; i < sections.length; i++) mergeRailExtra(sections[i], extras[i], minRailItems)],
        featured: featured,
      );
    }
    for (var i = 0; i < fillers.length; i++) {
      // 补齐失败只影响这一行（保持首页给的那几张），不影响其它分区，也不往上抛。
      unawaited(
        fillers[i].then(
          (extra) {
            if (extra.isNotEmpty) onSectionFilled(i, mergeRailExtra(sections[i], extra, minRailItems));
          },
          onError: (Object _) {},
        ),
      );
    }
    return feed;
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
  }) async {
    final queryParameters = <String, dynamic>{
      'page': '$page',
      if (query.trim().isNotEmpty) 'query': query.trim(),
      if (genre.isNotEmpty) 'genre': genre,
      if (sort.isNotEmpty) 'sort': sort,
      if (date.isNotEmpty) 'date': date,
      if (duration.isNotEmpty) 'duration': duration,
      if (broad) 'broad': 'on',
      if (type.isNotEmpty) 'type': type,
    };
    final searchUri = Uri.parse('$baseUrl/search').replace(
      queryParameters: {...queryParameters, if (tags.isNotEmpty) 'tags[]': tags},
    );
    final html = await _html(
      searchUri.toString(),
      priority: priority,
    );
    final parsed = await _runParseSearch(html, baseUrl, page, type);
    return SearchResult(
      items: parsed.items.map(_cardFromMap).toList(growable: false),
      page: parsed.page,
      totalPages: parsed.totalPages,
    );
  }

  /// 用户的上传页：`/user/<id>/uploaded`（站点真实的「作者页」）。
  ///
  /// [search] 是关键字模糊匹配 —— 拿作者名去搜，会把「作者名只出现在标题里」
  /// 的别人的片子一起带回来，还得在客户端再筛一遍；这个页面才是「这个用户
  /// 上传过的全部影片」，而且有自己的分页。
  Future<UserUploadPage> userUploads({
    required String baseUrl,
    required String artistId,
    required String sort,
    required int page,
  }) async {
    final uri = Uri.parse('$baseUrl/user/$artistId/uploaded').replace(
      queryParameters: {'page': '$page', if (sort.isNotEmpty) 'sort': sort},
    );
    final html = await _html(uri.toString());
    final parsed = await _runParseUserUploads(html, baseUrl, page);
    final profileMap = parsed.profile;
    return UserUploadPage(
      result: SearchResult(
        items: parsed.items.map(_cardFromMap).toList(growable: false),
        page: parsed.page,
        totalPages: parsed.totalPages,
      ),
      profile: profileMap == null
          ? null
          : AuthorProfile(
              name: profileMap['name'] as String? ?? '',
              artistId: profileMap['artistId'] as String? ?? '',
              avatarUrl: profileMap['avatarUrl'] as String? ?? '',
              subscriberCount: profileMap['subscriberCount'] as int?,
              videoCount: profileMap['videoCount'] as int?,
            ),
    );
  }

  /// 用户的审核中视频页：`/user/<id>/pending`（若站点使用 `/review` 路径则自动回退）。
  Future<SearchResult> userPendingUploads({
    required String baseUrl,
    required String userId,
    int page = 1,
  }) async {
    final safePage = page < 1 ? 1 : page;
    final primary = Uri.parse(
      '$baseUrl/user/$userId/pending',
    ).replace(queryParameters: {'page': '$safePage'}).toString();
    String html;
    try {
      html = await _html(primary, skipCache: true);
    } on DioException catch (error) {
      if (error.message?.contains('HTTP 404') != true) rethrow;
      final fallback = Uri.parse(
        '$baseUrl/user/$userId/review',
      ).replace(queryParameters: {'page': '$safePage'}).toString();
      html = await _html(fallback, skipCache: true);
    }
    return _runParsePendingUploads(html, baseUrl, safePage);
  }

  /// 仅供单元测试直接验证审核中视频列表解析。
  @visibleForTesting
  static SearchResult debugParsePendingUploads(
    String html,
    String baseUrl,
    int page,
  ) => _parsePendingUploads(html, baseUrl, page);

  Future<PreviewFeed> previews(String baseUrl, String month) async {
    final html = await _html('$baseUrl/previews/$month');
    return _runParsePreviews(html, baseUrl, month);
  }

  /// [preview] 为真时走悬停预览的并发通道（见 [previewRequestConcurrency]）：
  /// 鼠标划过卡片触发的详情请求不该堵住用户真正点进去的那一个。
  Future<VideoDetail> video(
    String baseUrl,
    String id, {
    bool preview = false,
    RequestPriority priority = RequestPriority.normal,
  }) async {
    await Han1meHttpClient.ensureVideoLanguage(baseUrl);
    // 详情页是几百 KB 的完整 HTML，解析加几十次 querySelectorAll 在 UI isolate 上
    // 要几十毫秒到上百毫秒；它和 [home] 一样只拿原文，解析与提取整体下沉到
    // [_parseVideo]，传回来的只有纯数据。
    final html = await _html(
      '$baseUrl/watch?v=$id',
      referer: '$baseUrl/',
      preview: preview,
      priority: preview ? RequestPriority.prefetch : priority,
    );
    final parsed = await _runParseVideo(html, baseUrl, id);
    // 必需字段缺失 = 站点 DOM 变了。记一条带字段名的警告，下次改版能第一时间定位，
    // 而不是等用户报「页面打不开」。
    final missing = (parsed['missing'] as List?)?.cast<String>() ?? const <String>[];
    if (missing.isNotEmpty) {
      AppLogger.instance.warning(
        '详情页解析缺字段：${missing.join(', ')}（站点可能改版）$baseUrl/watch?v=$id',
        tag: 'parse',
      );
    }
    final versions = [
      for (final raw in (parsed['versions'] as List? ?? const []))
        VideoVersion(
          key: raw['key'] as String,
          title: raw['title'] as String,
          durationText: raw['durationText'] as String?,
          sources: [
            for (final src in raw['sources'] as List)
              VideoSource(
                quality: src['quality'] as String,
                url: src['url'] as String,
                type: src['type'] as String?,
              ),
          ],
        ),
    ];
    final activeVersionKey = parsed['activeVersionKey'] as String?;
    return VideoDetail(
      id: id,
      title: parsed['title'] as String? ?? 'Untitled',
      coverUrl: parsed['coverUrl'] as String?,
      duration: parsed['duration'] as String?,
      artist: parsed['artist'] as String?,
      artistId: parsed['artistId'] as String?,
      artistAvatarUrl: parsed['artistAvatarUrl'] as String?,
      uploader: parsed['uploader'] as String?,
      uploaderAvatarUrl: parsed['uploaderAvatarUrl'] as String?,
      genre: parsed['genre'] as String?,
      views: parsed['views'] as String?,
      rating: parsed['rating'] as String?,
      uploadDate: parsed['uploadDate'] as String?,
      captionTitle: parsed['captionTitle'] as String?,
      description: parsed['description'] as String?,
      downloadUrl: parsed['downloadUrl'] as String?,
      csrfToken: parsed['csrfToken'] as String?,
      currentUserId: parsed['currentUserId'] as String?,
      subscriptionUserId: parsed['subscriptionUserId'] as String?,
      commentCount: parsed['commentCount'] as int?,
      tags: [
        for (final raw in parsed['tags'] as List)
          VideoTag(name: raw['name'] as String, count: raw['count'] as int?, href: raw['href'] as String?),
      ],
      sources: [
        for (final raw in parsed['sources'] as List)
          VideoSource(quality: raw['quality'] as String, url: raw['url'] as String, type: raw['type'] as String?),
      ],
      versions: versions,
      activeVersionKey: activeVersionKey,
      playlist: (parsed['playlist'] as List).map(_cardFromMap).toList(growable: false),
      related: (parsed['related'] as List).map(_cardFromMap).toList(growable: false),
    );
  }

  /// 仅供单元测试直接验证详情页与多版本解析。
  @visibleForTesting
  static Map<String, Object?> debugParseVideo(String html, String baseUrl, String id) =>
      _parseVideo([html, baseUrl, id]);

  Future<Account> account(String baseUrl) async {
    // 不再 `skipCache: true`：首页首屏刚把同一份 HTML 拉过（[home]），
    // 这里再强制重拉一次要 3.4 秒，而两次要的是同一页。30 秒的页面缓存
    // 足够新，登录态变化后账号控制器会自己再刷一次。
    final homeHtml = await _html('$baseUrl/', referer: '$baseUrl/');
    final id = await _runExtractAccountId(homeHtml);
    if (id == null) {
      // Cloudflare 拦截或未登录时，首页拿不到 `#user-modal-trigger`。
      // 这里返回「只有 cookie、没有资料」的账号，让上层按未登录处理 ——
      // 抛异常会变成未捕获异常（日志里的 `Bad state: Account profile is
      // unavailable`），严重时把整棵树打成白屏。
      return Account(cookie: _cookie ?? '');
    }
    final editHtml = await _html('$baseUrl/user/$id/edit', referer: '$baseUrl/', skipCache: true);
    return _runParseAccount(homeHtml, editHtml, baseUrl, id, _cookie ?? '');
  }

  /// 直连提交账号密码：先取登录页的防伪令牌，再把邮箱和密码表单提交到站点的登录接口。
  ///
  /// 不经过站点的登录网页，也就没有网页里那个人机验证控件。站点要不要带验证结果由它的后端决定：要时这里报 [LoginOutcome.captchaRequired]，上层转去站点的登录页。
  Future<LoginAttempt> login(String baseUrl, String email, String password) async {
    final origin = _resolvedOrigin(baseUrl);
    final loginUrl = _atOrigin('$baseUrl/login', origin);
    try {
      final page = await _document(loginUrl, referer: '$origin/');
      final token = page.querySelector('meta[name="csrf-token"]')?.attributes['content'] ?? page.querySelector('input[name="_token"]')?.attributes['value'];
      if (token == null || token.isEmpty) return const LoginAttempt(LoginOutcome.unknown, '登录页里没有防伪令牌');
      final response = await _http.post(
        loginUrl,
        {'_token': token, 'email': email, 'password': password},
        headers: {'X-CSRF-TOKEN': token, 'Referer': loginUrl},
      );
      if (cloudflareError(response.statusCode, response.headers, response.body, loginUrl) case final error?) {
        return LoginAttempt(LoginOutcome.cloudflareBlocked, error.url);
      }
      return classifyLoginResponse(statusCode: response.statusCode, landedPath: Uri.tryParse(response.url)?.path ?? '', body: response.body);
    } on CloudflareChallengeException catch (error) {
      return LoginAttempt(LoginOutcome.cloudflareBlocked, error.url);
    }
  }

  Future<void> updateProfile(String baseUrl, String userId, String token, String name, String email) => _form('$baseUrl/user/$userId', {'_token': token, '_method': 'patch', 'type': 'profile', 'name': name, 'email': email}, token);

  Future<void> updatePassword(String baseUrl, String userId, String token, String oldPassword, String password, String confirmation) => _form('$baseUrl/user/$userId', {'_token': token, '_method': 'patch', 'type': 'password', 'password_old': oldPassword, 'password_new': password, 'password_new_confirm': confirmation}, token);

  Future<RemoteLibrary> library(String baseUrl, String userId) async {
    // 五个首屏页面并发拉取原文，解析全部下沉到后台 isolate：
    // 真实日志里 library 同步解析 5-7 个页面会在 UI 线程拉出 139ms 的 build 尖峰。
    // 四个主分区各自独立失败，哪个失败就那个分区空着，别的照常显示。
    final initialHtmls = await Future.wait([
      _htmlOrNull('$baseUrl/user/$userId/saves', skipCache: true),
      _htmlOrNull('$baseUrl/user/$userId/likes', skipCache: true),
      _htmlOrNull('$baseUrl/user/$userId/playlists', skipCache: true),
      _htmlOrNull('$baseUrl/user/$userId/histories?sort=latest&page=1', skipCache: true),
      _htmlOrNull('$baseUrl/subscriptions?page=1', skipCache: true),
    ]);
    final firstSubscriptionHtml = initialHtmls[4];
    final subscriptionPages = firstSubscriptionHtml == null
        ? 1
        : await _runParsePageCount(firstSubscriptionHtml);
    final extraSubscriptionHtmls = subscriptionPages <= 1
        ? const <String?>[]
        : await Future.wait([
            for (var number = 2; number <= subscriptionPages; number++)
              _htmlOrNull('$baseUrl/subscriptions?page=$number', skipCache: true),
          ]);
    return _runParseLibrary(
      baseUrl: baseUrl,
      savesHtml: initialHtmls[0],
      likesHtml: initialHtmls[1],
      playlistsHtml: initialHtmls[2],
      historyHtml: initialHtmls[3],
      subscriptionHtmls: <String?>[firstSubscriptionHtml, ...extraSubscriptionHtmls],
    );
  }

  Future<void> saveToPlaylist(String baseUrl, String token, String listId, String videoId, bool checked) => _form('$baseUrl/save', {'_token': token, 'input_id': listId, 'video_id': videoId, 'is_checked': '$checked', 'user_id': ''}, token);
  Future<void> setSubscription(String baseUrl, String token, String userId, String artistId, bool enabled) => _form('$baseUrl/subscribe', {'_token': token, 'subscribe-user-id': userId, 'subscribe-artist-id': artistId, 'subscribe-status': enabled ? '' : '1'}, token);
  Future<void> createPlaylist(String baseUrl, String token, String videoId, String title, String description) => _form('$baseUrl/createPlaylist', {'_token': token, 'create-playlist-video-id': videoId, 'playlist-title': title, 'playlist-description': description}, token);
  Future<void> setFavorite(String baseUrl, String token, String userId, String videoId, bool enabled) => _form('$baseUrl/like', {'like-foreign-id': videoId, 'like-status': enabled ? '' : '1', '_token': token, 'like-user-id': userId, 'like-is-positive': '1'}, token);

  /// 对影片点踩或取消点踩（官网与点赞共用 `/like`，`like-is-positive` 取 `0`）。
  Future<void> setVideoDislike(String baseUrl, String token, String userId, String videoId, bool enabled) => _form('$baseUrl/like', {'like-foreign-id': videoId, 'like-status': enabled ? '' : '1', '_token': token, 'like-user-id': userId, 'like-is-positive': '0'}, token);

  /// 拉取云端账号列表的指定分页与排序（`watchLater` / `favorites` / `playlists` / `history`）。
  Future<RemoteLibraryPage> libraryTabPage(
    String baseUrl,
    String userId,
    String section,
    int page, {
    String sort = 'latest',
  }) async {
    final safePage = page < 1 ? 1 : page;
    final safeSort = switch (sort) {
      'popular' || 'oldest' => sort,
      _ => 'latest',
    };
    final url = switch (section) {
      'watchLater' => '$baseUrl/user/$userId/saves?sort=$safeSort&page=$safePage',
      'favorites' => '$baseUrl/user/$userId/likes?sort=$safeSort&page=$safePage',
      'playlists' => '$baseUrl/user/$userId/playlists?page=$safePage',
      'history' => '$baseUrl/user/$userId/histories?sort=$safeSort&page=$safePage',
      _ => throw ArgumentError.value(section, 'section', 'Unknown library section'),
    };
    final html = await _html(url, skipCache: true);
    return _runParseLibraryTabPage(html, baseUrl, section, safePage);
  }

  Future<PlaylistDetail> playlist(String baseUrl, String playlistId, String sort, {int page = 1}) async {
    final safePage = page < 1 ? 1 : page;
    final html = await _html('$baseUrl/playlist?list=$playlistId&sort=$sort&page=$safePage', skipCache: true);
    return _runParsePlaylist(html, baseUrl, playlistId, safePage);
  }
  Future<void> deletePlaylist(String baseUrl, String token, String playlistId) => _form('$baseUrl/playlist/$playlistId', {'_token': token, '_method': 'PUT', 'playlist-title': '', 'playlist-description': '', 'playlist-delete': 'on'}, token);
  Future<void> updatePlaylist(String baseUrl, String token, String playlistId, String title, String description, bool delete) => _form('$baseUrl/playlist/$playlistId', {'_token': token, '_method': 'PUT', 'playlist-title': title, 'playlist-description': description, if (delete) 'playlist-delete': 'on'}, token);
  Future<void> removePlaylistItem(String baseUrl, String token, String itemId) async {
    final origin = _resolvedOrigin(baseUrl);
    final currentToken = await _csrfToken(origin) ?? token;
    final response = await _http.delete('$origin/playlist/items/$itemId', const {}, headers: {'X-CSRF-TOKEN': currentToken, 'Accept': 'application/json', 'Referer': '$origin/'}, json: true);
    if (response.statusCode >= 400) throw DioException(requestOptions: RequestOptions(path: '$baseUrl/playlist/items/$itemId'), message: 'Request failed: HTTP ${response.statusCode}');
    final body = jsonDecode(response.body);
    if (body is! Map || body['success'] != true) throw DioException(requestOptions: RequestOptions(path: '$baseUrl/playlist/items/$itemId'), message: 'Playlist item removal failed');
  }
  Future<void> deleteHistory(String baseUrl, String token, String videoId) async {
    final origin = _resolvedOrigin(baseUrl);
    final currentToken = await _csrfToken(origin) ?? token;
    final response = await _http.delete('$origin/user/tab-item/$videoId', {'tab': 'histories'}, headers: {'X-CSRF-TOKEN': currentToken, 'Referer': '$origin/'});
    if (cloudflareError(response.statusCode, response.headers, response.body, '$baseUrl/user/tab-item/$videoId') case final error?) throw error;
    if (response.statusCode >= 400) throw DioException(requestOptions: RequestOptions(path: '$baseUrl/user/tab-item/$videoId'), message: 'Request failed: HTTP ${response.statusCode}');
    try {
      final body = jsonDecode(response.body);
      if (body is Map && body['success'] != true) throw DioException(requestOptions: RequestOptions(path: '$baseUrl/user/tab-item/$videoId'), message: 'History deletion failed');
    } on FormatException {
      throw DioException(requestOptions: RequestOptions(path: '$baseUrl/user/tab-item/$videoId'), message: 'History deletion returned an invalid response');
    }
  }

  Future<List<VideoCard>> related(String baseUrl, String id) async {
    return (await video(baseUrl, id)).related;
  }

  Future<CommentPage> comments(String baseUrl, String videoId, {String type = 'video', int? offset}) async {
    final base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    final query = <String, String>{
      'type': type,
      'id': videoId,
      if (offset != null) 'offset': '$offset',
    };
    final response = await _http.get(Uri.parse('$base/loadComment').replace(queryParameters: query).toString());
    if (cloudflareError(response.statusCode, response.headers, response.body, '$base/watch?v=$videoId') case final error?) throw error;
    if (response.statusCode >= 400) {
       throw DioException(requestOptions: RequestOptions(path: '$base/loadComment'), message: 'Comment request failed: HTTP ${response.statusCode}');
    }
    final parsed = await _runParseComments(response.body, base);
    if (parsed.usedLegacyFallback) {
      AppLogger.instance.info(
        '评论区是旧版 DOM（无 comment-item-block），按 4 节点切分；'
        '若评论偏少或回复错位，说明站点又改版了',
        tag: 'parse',
      );
    }
    return parsed.page;
  }

  /// 把评论接口的响应体解析成 [CommentPage]。
  ///
  /// 抽出来是为了能单测 —— `comments()` 要走网络，而解析是纯逻辑。
  /// 仅供测试与 [comments] 共用。
  @visibleForTesting
  static CommentPage debugParseComments(String body, String base) {
    final parsed = _parseCommentsBodyRaw(body, base);
    if (parsed.usedLegacyFallback) {
      AppLogger.instance.info(
        '评论区是旧版 DOM（无 comment-item-block），按 4 节点切分；'
        '若评论偏少或回复错位，说明站点又改版了',
        tag: 'parse',
      );
    }
    return parsed.page;
  }

  static ({CommentPage page, bool usedLegacyFallback}) _parseCommentsBodyRaw(String rawBody, String base) {
    var body = rawBody;
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['comments'] is String) body = decoded['comments'] as String;
    } catch (_) {}
    final document = html_parser.parse(body);
    final root = document.querySelector('#comment-start');
    final csrfToken = document.querySelector('input[name="_token"]')?.attributes['value'];
    final currentUserId = document.querySelector('input[name="comment-user-id"]')?.attributes['value'];
    final children = root?.children ?? const <dom.Element>[];
    final comments = <Comment>[];

    // 站点 2025-11 改版：每条评论是一个完整的 `div.comment-item-block`。
    // 旧逻辑按「每 4 个兄弟节点一条」切，改版后会把 4 条并成 1 条（49 条只剩 13 条），
    // 且评论 id 取的是每组第一条的 —— loadReplies 会拉到别人家的回复。
    //
    // 新版优先；找不到就回退旧切法，这样站点回滚或改回来也不会瞎。
    final blocks = root?.querySelectorAll('.comment-item-block') ?? const <dom.Element>[];
    if (blocks.isNotEmpty) {
      for (final block in blocks) {
        final parsed = _commentFromBlock(base, block);
        if (parsed != null) comments.add(parsed);
      }
    } else {
      for (var index = 0; index < children.length; index += 4) {
        final group = children.skip(index).take(4).toList();
        if (group.isEmpty) continue;
        final wrapper = dom.Element.tag('div')
          ..nodes.addAll(group.map((element) => element.clone(true)));
        final parsed = _commentFromBlock(base, wrapper);
        if (parsed != null) comments.add(parsed);
      }
    }

    // 新版首屏只给一部分，尾部带分页哨兵。旧版没有它 —— 那时首屏就是全部。
    final sentinel = document.querySelector('#comment-scroll-sentinel');
    final hasMore = sentinel?.attributes['data-has-more'] == '1';
    final nextOffset = int.tryParse(sentinel?.attributes['data-next-offset'] ?? '');
    return (
      page: CommentPage(
        comments: comments,
        csrfToken: csrfToken,
        currentUserId: currentUserId,
        hasMore: hasMore && nextOffset != null,
        nextOffset: nextOffset,
      ),
      usedLegacyFallback: blocks.isEmpty,
    );
  }

  /// 取评论头部里的用户名，**不含时间**。
  ///
  /// 站点的结构是 `<a>用户名&nbsp;&nbsp;<span>1個月前</span></a>`。
  /// 时间 `<span>` 嵌套在 `<a>` 里面，而 `Element.text` 会下钻到所有子元素，
  /// 取到的是「用户名  时间」。
  /// `timeAgo` 又从同一个 `<span>` 取一次，于是界面上出现两个时间。
  ///
  /// 所以这里只取 `<a>` 的**直接文本节点**，不碰子元素。
  static String _usernameOf(dom.Element head) {
    final anchor = head.querySelector('a');
    if (anchor == null) return '';
    final buffer = StringBuffer();
    for (final node in anchor.nodes) {
      if (node is dom.Text) buffer.write(node.data);
    }
    // `trim()` 会把 `&nbsp;`（U+00A0）一起去掉，正好是用户名后面的那两个分隔空格。
    return buffer.toString().trim();
  }

  /// 从一个「评论容器」里解析出一条评论。解析不出必需字段时返回 null。
  ///
  /// 新版（`div.comment-item-block`）与旧版（4 个兄弟节点拼出来的容器），
  /// 共用这一份 —— 两者内部结构一致，区别只在容器怎么来。
  static Comment? _commentFromBlock(String base, dom.Element wrapper) {
    final fields = wrapper.querySelectorAll('.comment-index-text');
    if (fields.length < 2) return null;

    final username = _usernameOf(fields.first);
    final content = fields[1].text.trim();
    if (username.isEmpty || content.isEmpty) return null;

    final avatarUrl = _absoluteOf(base, wrapper.querySelector('img')?.attributes['src']);
    final timeAgo = fields.first.querySelector('span')?.text.trim();
    final likes = wrapper.querySelectorAll('#comment-like-form-wrapper span[style]');
    final replyWrapper = wrapper.querySelector('div[id^="reply-section-wrapper"]');
    final replyButtonText = wrapper.querySelectorAll('div.load-replies-btn').map((item) => item.text).join(' ');
    final replyCount = int.tryParse(RegExp(r'\d+').firstMatch(replyButtonText)?.group(0) ?? '');

    // 评论 id：新版直接挂在容器上（`data-comment-id`），比 reply-section-wrapper
    // 的后缀可靠 —— 后者在旧切法下会取到「每组第一条」的 id。
    final explicitId = wrapper.attributes['data-comment-id']?.trim() ?? '';
    return Comment(
      id: explicitId.isNotEmpty
          ? explicitId
          : (replyWrapper?.id.split('-').last ?? '${username}_${javaStringHashOf(content)}'),
      username: username,
      content: content,
      avatarUrl: avatarUrl.isEmpty ? null : avatarUrl,
      timeAgo: timeAgo == null || timeAgo.isEmpty ? null : timeAgo,
      likeCount: likes.length > 1 ? likes[1].text.trim() : null,
      replyCount: replyCount,
      hasMoreReplies: wrapper.querySelector('div[class^="load-replies-btn"]') != null,
      foreignId: wrapper.querySelector('#foreign_id')?.attributes['value'],
      reportableId: wrapper.querySelector('span.report-btn')?.attributes['data-reportable-id'],
      reportableType: wrapper.querySelector('span.report-btn')?.attributes['data-reportable-type'],
      likeUserId: wrapper.querySelector('input[name="comment-like-user-id"]')?.attributes['value'],
      likesCount: int.tryParse(wrapper.querySelector('input[name="comment-likes-count"]')?.attributes['value'] ?? ''),
      likesSum: int.tryParse(wrapper.querySelector('input[name="comment-likes-sum"]')?.attributes['value'] ?? ''),
      liked: wrapper.querySelector('input[name="like-comment-status"]')?.attributes['value'] == '1',
      disliked: wrapper.querySelector('input[name="unlike-comment-status"]')?.attributes['value'] == '1',
    );
  }

  Future<CommentPage> replies(String baseUrl, String commentId) async {
    final response = await _http.get(Uri.parse('$baseUrl/loadReplies').replace(queryParameters: {'id': commentId}).toString());
    if (cloudflareError(response.statusCode, response.headers, response.body, '$baseUrl/loadReplies') case final error?) throw error;
    return _runParseReplies(response.body, baseUrl);
  }

  /// 把 `loadReplies` 返回的回复片段解析成 [CommentPage]。
  ///
  /// 抽出来是为了能单测 —— `replies()` 要走网络，而解析是纯逻辑。
  /// 仅供测试与 [replies] 共用。
  @visibleForTesting
  static CommentPage debugParseReplies(String fragment, String base) =>
      _parseRepliesBody(fragment, base);

  static CommentPage _parseRepliesBody(String rawBody, String baseUrl) {
    // 2026-12 网站 `/loadReplies` 返回 JSON（含 `replies` HTML 字段）；
    // 同时兼容直接传入 HTML 片段的单测或旧接口响应。
    var fragment = rawBody;
    try {
      final decoded = jsonDecode(rawBody);
      if (decoded is Map && decoded['replies'] is String) {
        fragment = decoded['replies'] as String;
      }
    } catch (_) {}
    final document = html_parser.parse(fragment);
    final root = document.querySelector('div[id^="reply-start"]');
    final comments = <Comment>[];
    final children = root?.children ?? const <dom.Element>[];
    var index = 0;
    while (index < children.length) {
      final current = children[index];
      // 新版一条回复是一个完整的 `div[data-reply-id]`（正文与点赞表单同容器）；
      // 旧版则是「基本信息节点 + 点赞表单节点」成对出现，两者并存兼容。
      if (current.attributes.containsKey('data-reply-id')) {
        final replyId = current.attributes['data-reply-id']?.trim() ?? '';
        final parsed = _replyFromElements(current, current, baseUrl, replyId: replyId);
        if (parsed != null) comments.add(parsed);
        index += 1;
      } else {
        final next = index + 1 < children.length ? children[index + 1] : null;
        if (next != null && !next.attributes.containsKey('data-reply-id')) {
          final parsed = _replyFromElements(current, next, baseUrl);
          if (parsed != null) comments.add(parsed);
          index += 2;
        } else {
          final parsed = _replyFromElements(current, current, baseUrl);
          if (parsed != null) comments.add(parsed);
          index += 1;
        }
      }
    }
    return CommentPage(comments: comments);
  }

  static Comment? _replyFromElements(
    dom.Element body,
    dom.Element post,
    String baseUrl, {
    String replyId = '',
  }) {
    final fields = body.querySelectorAll('.comment-index-text');
    if (fields.length < 2) return null;
    final username = _usernameOf(fields.first);
    final content = fields[1].text.trim();
    if (username.isEmpty || content.isEmpty) return null;

    // 匿名或新版样式下无 hidden input 时，退回点赞图标旁的可见数字。
    String? likeText = post.querySelector('input[name="comment-likes-count"]')?.attributes['value']?.trim();
    if (likeText == null || likeText.isEmpty) {
      final spans = post.querySelectorAll('span');
      for (var i = 0; i < spans.length; i++) {
        if (spans[i].text.trim() == 'thumb_up' && i + 1 < spans.length) {
          likeText = spans[i + 1].text.trim();
          break;
        }
      }
    }
    likeText ??= post.querySelectorAll('span[style]').skip(1).firstOrNull?.text.trim();

    return Comment(
      id: replyId,
      username: username,
      content: content,
      avatarUrl: _absolute(baseUrl, body.querySelector('img')?.attributes['src']),
      timeAgo: fields.first.querySelector('span')?.text.trim(),
      likeCount: likeText?.isEmpty == true ? null : likeText,
      foreignId: post.querySelector('#foreign_id')?.attributes['value'],
      likeUserId: post.querySelector('input[name="comment-like-user-id"]')?.attributes['value'],
      likesCount: int.tryParse(post.querySelector('input[name="comment-likes-count"]')?.attributes['value'] ?? ''),
      likesSum: int.tryParse(post.querySelector('input[name="comment-likes-sum"]')?.attributes['value'] ?? ''),
      liked: post.querySelector('input[name="like-comment-status"]')?.attributes['value'] == '1',
      disliked: post.querySelector('input[name="unlike-comment-status"]')?.attributes['value'] == '1',
      reportableId: body.querySelector('span.report-btn')?.attributes['data-reportable-id'],
      reportableType: body.querySelector('span.report-btn')?.attributes['data-reportable-type'],
      isReply: true,
    );
  }

  /// 拉取顶栏铃铛通知预览与未读角标（`GET /notifications/dropdown`）。
  Future<SiteNotificationDropdown> notificationDropdown(String baseUrl) async {
    final origin = _resolvedOrigin(baseUrl);
    final url = '$origin/notifications/dropdown';
    final response = await _http.get(
      url,
      headers: {'Accept': 'application/json', 'Referer': '$origin/'},
    );
    if (cloudflareError(response.statusCode, response.headers, response.body, url) case final error?) {
      throw error;
    }
    if (response.statusCode >= 400) {
      throw DioException(
        requestOptions: RequestOptions(path: url),
        message: 'Notification dropdown failed: HTTP ${response.statusCode}',
      );
    }
    return _runParseNotificationDropdown(response.body, origin);
  }

  /// 拉取完整站内通知分页列表（`GET /notifications?filter=...&page=...`）。
  Future<SiteNotificationPage> notifications(
    String baseUrl, {
    SiteNotificationFilter filter = SiteNotificationFilter.all,
    int page = 1,
  }) async {
    final safePage = page < 1 ? 1 : page;
    final origin = _resolvedOrigin(baseUrl);
    final uri = Uri.parse('$origin/notifications').replace(
      queryParameters: {'filter': filter.queryValue, 'page': '$safePage'},
    );
    final html = await _html(uri.toString(), referer: '$origin/', skipCache: true);
    return _runParseNotificationPage(html, origin, safePage);
  }

  /// 标记单条站内通知已读（`POST /notifications/{id}/read`）。
  Future<void> markNotificationRead(
    String baseUrl,
    String? token,
    String notificationId,
  ) async {
    final origin = _resolvedOrigin(baseUrl);
    final currentToken = (token != null && token.isNotEmpty)
        ? token
        : await _csrfToken(origin);
    final url = '$origin/notifications/$notificationId/read';
    final response = await _http.post(
      url,
      {if (currentToken != null) '_token': currentToken},
      headers: {
        if (currentToken != null) 'X-CSRF-TOKEN': currentToken,
        'Accept': 'application/json',
        'Referer': '$origin/notifications',
      },
    );
    if (cloudflareError(response.statusCode, response.headers, response.body, url) case final error?) {
      throw error;
    }
    if (response.statusCode >= 400) {
      throw DioException(
        requestOptions: RequestOptions(path: url),
        message: 'Mark notification read failed: HTTP ${response.statusCode}',
      );
    }
  }

  /// 拉取用户个人评论与回复档案（`GET /user/{userId}/comments?sub=...&page=...`）。
  Future<UserCommentHistoryPage> userCommentHistory(
    String baseUrl,
    String userId, {
    UserCommentHistoryFilter filter = UserCommentHistoryFilter.all,
    int page = 1,
  }) async {
    final safePage = page < 1 ? 1 : page;
    final origin = _resolvedOrigin(baseUrl);
    final uri = Uri.parse('$origin/user/$userId/comments').replace(
      queryParameters: {'sub': filter.queryValue, 'page': '$safePage'},
    );
    final html = await _html(uri.toString(), referer: '$origin/', skipCache: true);
    return _runParseUserCommentHistory(html, origin, safePage);
  }

  /// 拉取用户点赞过的评论或回复列表（`GET /user/{userId}/likes?sub=comment|reply&page=...`）。
  Future<UserCommentHistoryPage> userLikedComments(
    String baseUrl,
    String userId, {
    required UserCommentHistoryFilter filter,
    int page = 1,
  }) async {
    final safePage = page < 1 ? 1 : page;
    final origin = _resolvedOrigin(baseUrl);
    final sub = filter == UserCommentHistoryFilter.reply ? 'reply' : 'comment';
    final uri = Uri.parse('$origin/user/$userId/likes').replace(
      queryParameters: {'sub': sub, 'page': '$safePage'},
    );
    final html = await _html(uri.toString(), referer: '$origin/', skipCache: true);
    return _runParseUserCommentHistory(
      html,
      origin,
      safePage,
      fallbackKind: filter == UserCommentHistoryFilter.reply
          ? UserCommentHistoryKind.reply
          : UserCommentHistoryKind.comment,
    );
  }

  /// 仅供单元测试验证通知下拉 JSON 解析。
  @visibleForTesting
  static SiteNotificationDropdown debugParseNotificationDropdown(String body, String baseUrl) =>
      _parseNotificationDropdown(body, baseUrl);

  /// 仅供单元测试验证完整通知页 HTML 解析。
  @visibleForTesting
  static SiteNotificationPage debugParseNotificationPage(String html, String baseUrl, int page) =>
      _parseNotificationPage(html, baseUrl, page);

  /// 仅供单元测试验证个人评论与回复档案 HTML 解析。
  @visibleForTesting
  static UserCommentHistoryPage debugParseUserCommentHistory(String html, String baseUrl, int page) =>
      _parseUserCommentHistory(html, baseUrl, page);

  Future<void> postComment(String baseUrl, String token, String userId, String type, String targetId, String text) => _form('$baseUrl/createComment', {'_token': token, 'comment-user-id': userId, 'comment-type': type, 'comment-foreign-id': targetId, 'comment-text': text, 'comment-count': '1'}, token);
  Future<void> replyComment(String baseUrl, String token, String commentId, String text) => _form('$baseUrl/replyComment', {'_token': token, 'reply-comment-id': commentId, 'reply-comment-text': text}, token);
  Future<void> voteComment(String baseUrl, String token, Comment comment, bool positive) => _form('$baseUrl/commentLike', {'_token': token, 'foreign_type': (comment.isReply || comment.id.isEmpty) ? 'reply' : 'comment', 'foreign_id': comment.foreignId ?? '', 'is_positive': positive ? '1' : '0', 'comment-like-user-id': comment.likeUserId ?? '', 'comment-likes-count': '${comment.likesCount ?? 0}', 'comment-likes-sum': '${comment.likesSum ?? 0}', 'like-comment-status': comment.liked ? '1' : '0', 'unlike-comment-status': comment.disliked ? '1' : '0'}, token);
  Future<void> reportComment(String baseUrl, String token, String userId, Comment comment, String reason) => _form('$baseUrl/user/$userId/report', {'redirect-url': '', 'reportable-id': comment.reportableId ?? comment.foreignId ?? '', 'reportable-type': comment.reportableType ?? ((comment.isReply || comment.id.isEmpty) ? 'reply' : 'comment'), 'reason': reason}, token);

  /// 与 [_html] 同，但**取不到就返回 null 而不是抛异常**。
  ///
  /// 给 [library] 这类「多分区拼一页」的场景用：站点把 `hanime1.com` 301 到
  /// `hanime1.me`，每个请求都要多一跳，再叠加代理，首字节本来就在 500ms 量级 ——
  /// 四个并发请求里偶尔有一个超时是常态。整页因此报错太脆，哪个分区失败就让它空着。
  Future<String?> _htmlOrNull(String url, {String? referer, bool skipCache = false}) async {
    try {
      return await _html(url, referer: referer, skipCache: skipCache);
    } catch (error) {
      AppLogger.instance.warning('页面取不到（该分区留空）: $url | $error', tag: 'api');
      return null;
    }
  }
  /// 已经确认「Dart 请求必被 Cloudflare 按 TLS 指纹拦下」的站点。
  ///
  /// 实测同一次启动里每个请求都会先吃一次 403（经代理 400–500ms，直连最坏 2s），
  /// 然后才轮到 WebView 代取 —— 这一趟是纯粹的浪费。记住之后同站直接走代取。
  /// 只记在实例上、不落盘：网络环境可能变（换 IP、挂上有效 cf_clearance），
  /// 下次启动重新判定一次。
  final _dartBlockedOrigins = <String>{};

  /// WebView 代取也撞上挑战页的站点，以及冷却到什么时候。
  ///
  /// 2026-12-12 的日志：一次启动里连续 8 个请求（首页 + 7 个详情页）各自花
  /// 12–44 秒走完 WebView 挑战、全部失败。挑战失败后没有记忆，每个新请求
  /// 都要再等一遍 —— 用户看到的是界面一直转圈，而「这个网络环境下 WebView
  /// 过不了挑战」这件事在第一次失败时就已经确定了。
  ///
  /// 冷却期内直接快速失败，把时间还给用户（UI 能立刻显示「需要验证」而不是
  /// 转 40 秒圈）。冷却只记在实例上、不落盘：网络环境可能变（换 IP、用户
  /// 手动过了一次挑战），下次启动重新判定。
  /// 挑战失败后的冷却时长。
  ///
  /// 30 秒是权衡：太短则冷却期内的新请求仍然白等一遍；太长则用户过完挑战后
  /// 还要干等。30 秒足够用户点完「重新连接」再试，也够短到不会让人觉得卡死。
  static const Duration challengeCooldown = Duration(seconds: 30);

  final _challengeCooldown = ChallengeCooldown(challengeCooldown);

  /// 该站点是否还在「WebView 挑战失败」的冷却期里。
  bool _challengeCoolingDown(String origin) =>
      _challengeCooldown.isCoolingDown(origin);

  /// 记下「这个站点的 WebView 挑战也没过」，进入冷却期。
  void _markChallengeFailed(String origin, String url) {
    _challengeCooldown.markFailed(origin);
    AppLogger.instance.warning(
      'WebView 挑战未通过，${challengeCooldown.inSeconds}s 内不再重试：$url',
      tag: 'doc',
    );
  }

  /// 页面级短缓存。
  ///
  /// 同一个 URL 在一次启动里会被多处各要一次：首页 `/` 会同时被首页首屏、
  /// 账号资料（从首页 HTML 里取用户 id）、搜索页取分类各拉一遍，实测冷启动
  /// 完整拉了 4 次；详情页 `/watch?v=` 也会被预热和卡片补元数据各拉一次。
  /// 每次都是 1.3–1.5 秒的完整往返，而这几次要的是同一份 HTML。
  ///
  /// 有效期取得很短（[docCacheTtl]）：这些页面的内容本来就变得快，
  /// 长缓存会让「刚发的评论没出现」这类问题变得难解释。
  ///
  /// 缓存只存原文这一份：[home] 与 [video] 要的是文本（解析在 isolate 里做），
  /// [_document] 只是把同一份原文再 `html_parser.parse` 一次。
  /// 两种入口共用一份缓存，才不会把同一页拉两遍。
  static const Duration docCacheTtl = Duration(seconds: 30);
  static const int _docCacheLimit = 64;
  final _htmlCache = <String, ({String html, DateTime at})>{};
  final _inFlightHtml = <String, Future<String>>{};

  /// 详情页请求的并发上限。
  ///
  /// 详情页（`/watch?v=`）是几百 KB 的完整 HTML，实测单次要 1.3–8.9 秒。
  /// 首页和分类页会一次性触发好几个（Hero 海报、卡片补元数据），它们并发跑起来
  /// 会把代理带宽吃干，于是用户点开的**分类页**请求只能排在后面 —— 日志里
  /// `[search]` 2.1 秒的同时，旁边挂着三个 3.5–8.9 秒的 `[video]`。
  ///
  /// 这里把详情页限制成一次两个：单个更快（带宽集中），分类页和首页不被挤。
  static const int heavyRequestConcurrency = 2;

  /// 仅供测试：拿一个独立的闸门来验证并发 / FIFO / 名额归还。
  ///
  /// 真实的两条通道是 [_heavyGate] 与 [_previewGate]，绑在实例上、测起来要起
  /// 整个 API（要网络）。闸门本身是纯逻辑，抽一个出来单测。
  @visibleForTesting
  static RequestSlotGate debugSlotGate(int limit) => RequestSlotGate(limit);

  /// 悬停预览的并发上限（独立于 [heavyRequestConcurrency]）。
  ///
  /// 悬停预览拉的是同一个详情页（它只要 `sources.first`，但网络开销一样是整个，
  /// HTML）。和「用户真的点进去」共用名额时，鼠标划过几张卡片就能把 2 个名额占满，
  /// 用户点进详情页只能排在队尾 —— 实测日志里 5 个 `[video]` 请求一个接一个，
  /// 间隔 4–10 秒，其中大部分是排队而不是传输。
  ///
  /// 所以给它一条独立通道：预览自己排队，不堵用户真正要看的那个请求。
  /// 上限仍保守（2）—— 预览是「顺带」的，不该把带宽吃干。
  static const int previewRequestConcurrency = 2;

  final _heavyGate = RequestSlotGate(heavyRequestConcurrency);
  final _interactiveHeavyGate = RequestSlotGate(heavyRequestConcurrency);
  final _previewGate = RequestSlotGate(previewRequestConcurrency);

  bool _isHeavy(String url) => url.contains('/watch?');

  Future<dom.Document> _document(
    String url, {
    String? referer,
    bool skipCache = false,
    bool preview = false,
    RequestPriority priority = RequestPriority.normal,
  }) async =>
      html_parser.parse(
        await _html(
          url,
          referer: referer,
          skipCache: skipCache,
          preview: preview,
          priority: priority,
        ),
      );

  /// 从调用栈里取出「谁在要这个页面」。
  ///
  /// 排查加载慢时最费时间的就是不知道几十个请求分别是谁发的，只能一个一个猜。
  /// 这里取调用栈里第一个不是本层内部方法的帧名，日志里就能直接按来源分组。
  /// 只在记日志时算一次，代价可以忽略。
  static String _callerTag() {
    final lines = StackTrace.current.toString().split('\n');
    for (final line in lines.skip(2).take(8)) {
      final match = RegExp(r'#\d+\s+[\w<>]*\.?(\w+) ').firstMatch(line);
      final name = match?.group(1);
      if (name == null || name.isEmpty) continue;
      if (name.startsWith('_document') || name.startsWith('_html') || name.startsWith('_body') || name == '_callerTag' || name == 'current') continue;
      return name;
    }
    return 'unknown';
  }

  /// 取页面原文，解析留给 isolate 里的顶层函数。
  ///
  /// 先归一化已解析 origin 并查询缓存与在途合并，命中后零排队立即返回；
  /// 未命中才进入对应闸门，且用户交互级详情请求走独立快车道，不被后台预热阻塞。
  Future<String> _html(
    String url, {
    String? referer,
    bool skipCache = false,
    bool preview = false,
    RequestPriority priority = RequestPriority.normal,
  }) async {
    final origin = _resolvedOrigin(url);
    final effectiveUrl = _atOrigin(url, origin);
    final effectiveReferer = referer == null ? null : _atOrigin(referer, origin);

    if (!skipCache) {
      final hit = _htmlCache[effectiveUrl];
      if (hit != null && DateTime.now().difference(hit.at) < docCacheTtl) {
        AppLogger.instance.info('cache $effectiveUrl', tag: 'doc');
        return hit.html;
      }
      final pending = _inFlightHtml[effectiveUrl];
      if (pending != null) {
        AppLogger.instance.info('coalesce $effectiveUrl', tag: 'doc');
        return pending;
      }
    }

    Future<String> runFetch() => _body(
          effectiveUrl,
          referer: effectiveReferer,
          priority: priority,
        );

    final Future<String> request;
    if (!_isHeavy(effectiveUrl)) {
      request = runFetch();
    } else {
      final gate = preview
          ? _previewGate
          : priority == RequestPriority.interactive
          ? _interactiveHeavyGate
          : _heavyGate;
      final gatePriority = preview ? RequestPriority.prefetch : priority;
      request = gate.run(runFetch, priority: gatePriority);
    }

    if (!skipCache) _inFlightHtml[effectiveUrl] = request;
    try {
      final html = await request;
      if (!skipCache) {
        _htmlCache[effectiveUrl] = (html: html, at: DateTime.now());
        if (_htmlCache.length > _docCacheLimit) {
          _htmlCache.remove(_htmlCache.keys.first);
        }
      }
      return html;
    } finally {
      if (!skipCache && identical(_inFlightHtml[effectiveUrl], request)) {
        _inFlightHtml.remove(effectiveUrl);
      }
    }
  }

  Future<String> _body(
    String url, {
    String? referer,
    RequestPriority priority = RequestPriority.normal,
  }) async {
    final watch = Stopwatch()..start();
    final caller = _callerTag();
    final origin = Uri.parse(url).origin;
    // 冷却期内不再走 WebView 挑战：上次已经确认过这个网络环境过不了，
    // 再等一遍 40 秒只是让用户多转一圈圈。快速失败，UI 能立刻显示状态。
    if (_challengeCoolingDown(origin)) {
      AppLogger.instance.info('challenge cooldown, skip webview: $url', tag: 'doc');
      throw CloudflareChallengeException(url);
    }
    final knownBlocked = _dartBlockedOrigins.contains(origin);
    if (!knownBlocked) {
      final response = await _http.get(url, headers: referer == null ? null : {'Referer': referer});
      final dartMs = watch.elapsedMilliseconds;
      if (cloudflareError(response.statusCode, response.headers, response.body, url) case final error?) {
        _dartBlockedOrigins.add(origin);
        // 与 JavApi 共用已有的无头 WebView：真实 Chromium 的 TLS 指纹能通过，
        // 也避免把「无需交互的指纹拦截」误当成必须手动完成的验证。
        final web = await _webViewHtml(
          origin,
          url,
          priority: priority,
        );
        final html = web.html;
        final webMs = web.elapsedMs;
        AppLogger.instance.info('dart=${dartMs}ms 403 → webview=${webMs}ms $url', tag: 'doc');
        if (web.skipped) throw error;
        if (html != null && html.isNotEmpty && !WebViewPageFetcher.isChallengeBody(html)) {
          // 挑战过了：解除冷却，用户手动验证后的后续请求不该再被挡。
          _challengeCooldown.markSucceeded(origin);
          return html;
        }
        _markChallengeFailed(origin, url);
        throw error;
      }
      if (response.statusCode < 400) {
        AppLogger.instance.info('dart=${dartMs}ms [$caller] $url', tag: 'doc');
      }
      if (response.statusCode >= 400) {
        throw DioException(requestOptions: RequestOptions(path: url), message: 'Request failed: HTTP ${response.statusCode}');
      }
      final requestedOrigin = Uri.parse(url).origin;
      final resolvedOrigin = Uri.tryParse(response.url)?.origin;
      if (resolvedOrigin != null && resolvedOrigin != requestedOrigin) {
        _resolvedOrigins[requestedOrigin] = resolvedOrigin;
        _noteSiteRotation(requestedOrigin, resolvedOrigin);
      }
      return response.body;
    }
    // 已知该站点 Dart 请求必被拦：直接代取，省掉那一趟必然失败的往返。
    final web = await _webViewHtml(
      origin,
      url,
      priority: priority,
    );
    final html = web.html;
    final webMs = web.elapsedMs;
    AppLogger.instance.info('webview(direct)=${webMs}ms $url', tag: 'doc');
    if (web.skipped) throw CloudflareChallengeException(url);
    if (html == null || html.isEmpty || WebViewPageFetcher.isChallengeBody(html)) {
      _markChallengeFailed(origin, url);
      throw CloudflareChallengeException(url);
    }
    _challengeCooldown.markSucceeded(origin);
    return html;
  }

  /// 走 WebView 代取，并在调度器真正开始任务前复查冷却。
  ///
  /// 排在队里的时候冷却可能才刚生效。
  /// 只在入队前检查的话，已经排在前面的请求仍会再等一遍 40 秒挑战。
  /// `skipped` 为真时由调用方保留原始错误并直接结束。
  ///
  /// 耗时随结果一起返回，不用实例字段存 —— 多个请求并发时字段会互相覆盖。
  Future<({String? html, int elapsedMs, bool skipped})> _webViewHtml(
    String origin,
    String url, {
    RequestPriority priority = RequestPriority.normal,
  }) async {
    if (_challengeCoolingDown(origin)) {
      AppLogger.instance.info('challenge cooldown, skip webview: $url', tag: 'doc');
      return (html: null, elapsedMs: 0, skipped: true);
    }
    final webWatch = Stopwatch()..start();
    var loggedSkip = false;
    final html = await _webView?.html(
      url,
      priority: priority,
      shouldRun: () {
        if (!_challengeCoolingDown(origin)) return true;
        if (!loggedSkip) {
          loggedSkip = true;
          AppLogger.instance.info(
            'challenge cooldown after queue, skip webview: $url',
            tag: 'doc',
          );
        }
        return false;
      },
    );
    if (html == null && _challengeCoolingDown(origin)) {
      return (
        html: null,
        elapsedMs: webWatch.elapsedMilliseconds,
        skipped: true,
      );
    }
    return (
      html: html,
      elapsedMs: webWatch.elapsedMilliseconds,
      skipped: false,
    );
  }



  Future<void> _form(String url, Map<String, String> data, String token) async {
    final origin = _resolvedOrigin(url);
    final requestUrl = _atOrigin(url, origin);
    final currentToken = await _csrfToken(origin) ?? token;
    final formData = {...data, '_token': currentToken};
    final response = await _http.post(
      requestUrl,
      formData,
      headers: {'X-CSRF-TOKEN': currentToken, 'Referer': '$origin/'},
    );
    if (cloudflareError(response.statusCode, response.headers, response.body, url) case final error?) throw error;
    if (Uri.tryParse(response.url)?.path == '/login') {
      throw DioException(requestOptions: RequestOptions(path: url), message: 'Authentication expired');
    }
    if (response.statusCode >= 400 && response.statusCode != 302) throw DioException(requestOptions: RequestOptions(path: url), message: 'Request failed: HTTP ${response.statusCode}');
  }

  Future<String?> _csrfToken(String baseUrl) async {
    final response = await _http.get('$baseUrl/', headers: {'Referer': '$baseUrl/'});
    if (cloudflareError(response.statusCode, response.headers, response.body, baseUrl) case final error?) throw error;
    if (response.statusCode >= 400) return null;
    final document = html_parser.parse(response.body);
    return document.querySelector('meta[name="csrf-token"]')?.attributes['content'] ?? document.querySelector('input[name="_token"]')?.attributes['value'];
  }

  String _resolvedOrigin(String url) => _resolvedOrigins[Uri.parse(url).origin] ?? Uri.parse(url).origin;

  String _atOrigin(String url, String origin) {
    final target = Uri.parse(url);
    final base = Uri.parse(origin);
    return target.replace(scheme: base.scheme, host: base.host, port: base.hasPort ? base.port : null).toString();
  }

  /// 403 且是 Cloudflare 的拦截页（两种拦截都算，见 [cloudflareError]）。
  static bool isCloudflareResponse(int? statusCode, Map<String, List<String>> headers, String body) => statusCode == 403 &&
      ((headers['cf-mitigated'] ?? headers['CF-Mitigated'] ?? const <String>[]).any((value) => value.toLowerCase() == 'challenge') ||
          body.contains('cf-chl-') ||
          body.contains('challenge-form') ||
          body.contains('Just a moment') ||
          body.contains('Attention Required'));

  /// 是 Cloudflare 拦截就返回对应异常，否则返回 null（调用方 `throw` 它）。
  ///
  /// 故意把**两种性质不同**的 403 都收在这里：`Just a moment...` 是可解的 JS 挑战，
  /// `Attention Required!` 是 WAF 硬封锁（连挑战页面都不给）。界面据此决定要不要给
  /// 「完成验证」入口 —— 硬封锁时给了也没用，用户点进去只会看到一个没有可点内容的页面。
  /// 区分逻辑只写在这一处，避免 6 个请求点各判一次、改一处漏一处。
  static CloudflareChallengeException? cloudflareError(int? statusCode, Map<String, List<String>> headers, String body, String url) {
    if (!isCloudflareResponse(statusCode, headers, body)) return null;
    return CloudflareChallengeException(url, blocked: isCloudflareBlock(statusCode, body));
  }

  /// Cloudflare 的**硬封锁**（`Attention Required!`）——不是可解的人机校验。
  ///
  /// 这种 403 是因为出口 IP 被 WAF 规则直接拒绝（换 IP / 关代理才会恢复），
  /// 让用户去点「Cloudflare 校验」是没有意义的：页面上不会出现可点的挑战。
  static bool isCloudflareBlock(int? statusCode, String body) => statusCode == 403 && body.contains('Attention Required') && !body.contains('Just a moment');

  /// 把相对路径补成绝对地址。
  /// 不读实例状态，所以是静态的：回复解析抽成静态方法后要调它。
  static String _absolute(String baseUrl, String? path) {
    if (path == null || path.isEmpty) return '';
    return Uri.parse(baseUrl).resolve(path).toString();
  }

  String _mergeCookies(String? current, String next) {
    final values = <String, String>{};
    for (final value in [current, next].whereType<String>().expand((cookie) => cookie.split(';'))) {
      final pair = value.trim();
      final index = pair.indexOf('=');
      if (index <= 0) continue;
      final name = pair.substring(0, index).trim();
      if (const {'domain', 'expires', 'httponly', 'max-age', 'partitioned', 'path', 'priority', 'samesite', 'secure'}.contains(name.toLowerCase())) continue;
      values[name] = pair.substring(index + 1).trim();
    }
    return values.entries.map((entry) => '${entry.key}=${entry.value}').join('; ');
  }

  /// 把 isolate 传回来的卡片 Map 还原成 [VideoCard]。
  ///
  /// 字段名与 [VideoCard.toJson] 一致，这样缓存里那份 JSON 的形状也通用。
  static VideoCard _cardFromMap(Object? raw) {
    final map = (raw! as Map).cast<String, Object?>();
    return VideoCard(
      id: map['id'] as String? ?? '',
      title: map['title'] as String? ?? '',
      coverUrl: map['coverUrl'] as String? ?? '',
      duration: map['duration'] as String?,
      views: map['views'] as String?,
      rating: map['rating'] as String?,
      artist: map['artist'] as String?,
      uploadTime: map['uploadTime'] as String?,
      tags: (map['tags'] as List? ?? const <String>[]).whereType<String>().toList(),
    );
  }
}

/// 以下是跑在后台 isolate 里的解析与字段提取。
///
/// `dom.Document` 发不过 isolate 边界，所以这里不是「把 `parse()` 挪出去」，
/// 而是把「解析 + 提取」整体下沉：入口拿 HTML 文本，
/// 回来的是 `List<Map>` 与原始类型。三个约束决定了它们的形状：
///
/// 1. 必须是顶层函数，`Isolate.run` 才能把闭包发过去
///    （与 `face_focus_service.dart` 的 `_detectJob` 同理）；
/// 2. 入参只能是一个位置参数列表，闭包捕获不了实例字段；
/// 3. 返回值必须是可发送的 —— 模型类本身可发送，但这里统一降到 Map，
///    这样 isolate 只需要引用 `dart:core` 的类型，不依赖任何模型库。
///
/// 提取逻辑与 UI isolate 上原来的写法逐行一致：这里只换了执行位置，
/// 行为（去重、排序、兜底顺序）不许顺手「优化」。
///
/// ## 为什么这些入口要下沉到后台 isolate
///
/// 首页、详情页（含悬停预热）、搜索结果页（单页常含 50+ 张卡）、作者上传页、
/// 评论与回复区、新番预告、账号资料、书库多页（收藏/稍后看/片单/历史/订阅）与片单详情
/// 都会解析大量 HTML 并执行多次 `querySelectorAll`：全部下沉到后台 isolate，
/// 避免在数据到达帧阻塞 UI 线程拉出 `build` 尖峰。
///
/// 扩展时照 [_parseHome] / [_parseVideo] / [_parseSearch] 的形状做：入口拿原文，
/// 顶层函数里「解析 + 提取」，返回值只放 Map 与原始类型。

/// 搜索页（`/search`）的解析结果。
class _SearchParsed {
  const _SearchParsed(this.items, this.page, this.totalPages);

  final List<Map<String, Object?>> items;
  final int page;
  final int totalPages;
}

/// 作者上传页（`/user/<id>/uploaded`）的解析结果。
class _UserUploadsParsed {
  const _UserUploadsParsed(this.items, this.page, this.totalPages, this.profile);

  final List<Map<String, Object?>> items;
  final int page;
  final int totalPages;
  final Map<String, Object?>? profile;
}

/// 首页（`/`）的解析结果。
class _HomeParsed {
  const _HomeParsed(this.sections, this.featured);

  /// 每个分区的 `{'title', 'moreUrl', 'videos': List<Map>}`。
  final List<Map<String, Object?>> sections;

  /// 轮播推荐位，同样是卡片 Map。
  final List<Map<String, Object?>> featured;
}

/// 首页的解析 + 提取：分区卡片与推荐位。
///
/// 站点的首页横幅只有一条，照搬过来轮播就只有一屏、翻不动。
/// 这里用首页各行的视频补到 [featuredLimit] 条：它们本来就是最新上架的那批，
/// 按 id 与封面去重，避免和横幅本身重复。
/// 在 isolate 里解析首页。
///
/// ## 为什么单独抽一个**同步**方法
///
/// `Isolate.run` 的闭包若直接写在 `home()` 这个 `async` 方法里（在 `await` 之后），
/// Dart 会把整个异步上下文一起打包发过去 —— 实测堆栈里是 `Context num_variables: 5`，
/// 里面躺着 `onSectionFilled` 这类闭包参数，它经 Riverpod provider 链持有 `Future`，
/// 于是抛 `Illegal argument in isolate message: object is unsendable`，
/// 首页数据整个拿不回来。
///
/// 抽成同步方法后，闭包只捕获它自己的两个 String 参数。
Future<_HomeParsed> _runParseHome(String html, String baseUrl) =>
    Isolate.run(() => _parseHome(<Object?>[html, baseUrl]));

/// [_runParseHome] 的详情页版本，理由相同。
Future<Map<String, Object?>> _runParseVideo(String html, String baseUrl, String id) =>
    Isolate.run(() => _parseVideo(<Object?>[html, baseUrl, id]));

/// [_runParseHome] 的搜索页版本，理由相同。
Future<_SearchParsed> _runParseSearch(String html, String baseUrl, int page, String type) =>
    Isolate.run(() => _parseSearch(<Object?>[html, baseUrl, page, type]));

/// [_runParseHome] 的作者上传页版本，理由相同。
Future<_UserUploadsParsed> _runParseUserUploads(String html, String baseUrl, int page) =>
    Isolate.run(() => _parseUserUploads(<Object?>[html, baseUrl, page]));

/// [_runParseHome] 的评论区版本，理由相同。
Future<({CommentPage page, bool usedLegacyFallback})> _runParseComments(String rawBody, String base) =>
    Isolate.run(() => Han1meApi._parseCommentsBodyRaw(rawBody, base));

/// [_runParseHome] 的评论回复版本，理由相同。
///
/// 直接交由 [_parseRepliesBody] 统一处理 JSON 与纯 HTML 片段双格式，避免重复解码或绕过降级逻辑。
Future<CommentPage> _runParseReplies(String rawBody, String baseUrl) =>
    Isolate.run(() => Han1meApi._parseRepliesBody(rawBody, baseUrl));

/// [_runParseHome] 的审核中视频页版本，理由相同。
Future<SearchResult> _runParsePendingUploads(String html, String baseUrl, int page) =>
    Isolate.run(() => _parsePendingUploads(html, baseUrl, page));

/// [_runParseHome] 的个人库分页版本，理由相同。
Future<RemoteLibraryPage> _runParseLibraryTabPage(
  String html,
  String baseUrl,
  String section,
  int page,
) => Isolate.run(() => _parseLibraryTabPage(html, baseUrl, section, page));

/// [_runParseHome] 的通知下拉预览版本，理由相同。
Future<SiteNotificationDropdown> _runParseNotificationDropdown(
  String body,
  String baseUrl,
) => Isolate.run(() => _parseNotificationDropdown(body, baseUrl));

/// [_runParseHome] 的完整站内通知分页版本，理由相同。
Future<SiteNotificationPage> _runParseNotificationPage(
  String html,
  String baseUrl,
  int page,
) => Isolate.run(() => _parseNotificationPage(html, baseUrl, page));

/// [_runParseHome] 的个人评论与点赞评论历史版本，理由相同。
Future<UserCommentHistoryPage> _runParseUserCommentHistory(
  String html,
  String baseUrl,
  int page, {
  UserCommentHistoryKind fallbackKind = UserCommentHistoryKind.comment,
}) => Isolate.run(
  () => _parseUserCommentHistory(
    html,
    baseUrl,
    page,
    fallbackKind: fallbackKind,
  ),
);

/// [_runParseHome] 的新番预告页版本，理由相同。
Future<PreviewFeed> _runParsePreviews(String html, String baseUrl, String month) =>
    Isolate.run(() => _parsePreviews(html, baseUrl, month));

/// [_runParseHome] 的账号 ID 提取版本，理由相同。
Future<String?> _runExtractAccountId(String homeHtml) =>
    Isolate.run(() => _extractAccountId(homeHtml));

/// [_runParseHome] 的账号资料页版本，理由相同。
Future<Account> _runParseAccount(
  String homeHtml,
  String editHtml,
  String baseUrl,
  String id,
  String cookie,
) =>
    Isolate.run(() => _parseAccount(homeHtml, editHtml, baseUrl, id, cookie));

/// [_runParseHome] 的分页数解析版本，理由相同。
Future<int> _runParsePageCount(String html) =>
    Isolate.run(() => _pageCountOf(html_parser.parse(html)));

/// [_runParseHome] 的书库多页联合解析版本，理由相同。
Future<RemoteLibrary> _runParseLibrary({
  required String baseUrl,
  required String? savesHtml,
  required String? likesHtml,
  required String? playlistsHtml,
  required String? historyHtml,
  required List<String?> subscriptionHtmls,
}) =>
    Isolate.run(
      () => _parseLibrary(
        baseUrl: baseUrl,
        savesHtml: savesHtml,
        likesHtml: likesHtml,
        playlistsHtml: playlistsHtml,
        historyHtml: historyHtml,
        subscriptionHtmls: subscriptionHtmls,
      ),
    );

/// [_runParseHome] 的片单详情页版本，理由相同。
Future<PlaylistDetail> _runParsePlaylist(String html, String baseUrl, String playlistId, int page) =>
    Isolate.run(() => _parsePlaylist(html, baseUrl, playlistId, page));

PreviewFeed _parsePreviews(String html, String baseUrl, String month) {
  final document = html_parser.parse(html);
  final header = document.querySelector('.preview-top-content');
  final rows = document.querySelectorAll('.content-padding > div.row[id]');
  final items = rows
      .map((row) {
        final content = row.querySelector('.preview-info-content-padding');
        return PreviewItem(
          id: row.id,
          title: row.querySelector('h4, h3')?.text.trim() ?? '',
          coverUrl: _absoluteOf(baseUrl, row.querySelector('.preview-info-cover > img')?.attributes['src']),
          videoTitle: content?.querySelector('h4')?.text.trim(),
          brand: content?.querySelector('h5 a')?.text.trim(),
          releaseDate: content?.querySelectorAll('h5').skip(1).firstOrNull?.text.trim(),
          description: content?.querySelector('h5.caption')?.text.trim(),
          tags: content?.querySelectorAll('.single-video-tag > a').map((tag) => tag.text.trim()).where((tag) => tag.isNotEmpty).toList() ?? const [],
          previewImages: content?.querySelectorAll('img.preview-image-modal-trigger').map((image) => _absoluteOf(baseUrl, image.attributes['src'])).where((url) => url.isNotEmpty).toList() ?? const [],
        );
      })
      .where((item) => item.title.isNotEmpty && item.coverUrl.isNotEmpty)
      .toList(growable: false);
  return PreviewFeed(
    title: header?.querySelector('h1')?.text.trim() ?? '$month previews',
    description: header?.querySelector('p')?.text.trim() ?? '',
    coverUrl: _absoluteOf(baseUrl, document.querySelector('#player-div-wrapper > img')?.attributes['src']),
    items: items,
  );
}

String? _extractAccountId(String homeHtml) {
  final home = html_parser.parse(homeHtml);
  final profile = home.querySelector('#user-modal-trigger');
  return RegExp(r'/user/(\d+)').firstMatch(profile?.attributes['href'] ?? '')?.group(1) ??
      RegExp(r'\d+').firstMatch(home.querySelector('.profile-sub-stats-id')?.text ?? '')?.group(0);
}

Account _parseAccount(
  String homeHtml,
  String editHtml,
  String baseUrl,
  String id,
  String cookie,
) {
  final home = html_parser.parse(homeHtml);
  final document = html_parser.parse(editHtml);
  final stats = document.querySelector('.profile-sub-stats-new-line')?.text ?? '';
  final numbers = _statNumbersOf(stats);
  final subscriberCount =
      _statNumberOf(stats, const ['位訂閱者', '位订阅者', 'subscribers', 'subscriber']) ??
      (numbers.isEmpty ? null : numbers.first);
  final videoCount =
      _statNumberOf(stats, const ['个视频', '個視頻', '個影片', '部影片', 'videos', 'video']) ??
      (numbers.length < 2 ? null : numbers[1]);
  final avatar = document.querySelector('img#playlist-avatar') ??
      home.querySelector('#user-modal-dp-wrapper img') ??
      home.querySelector('.profile-avatar-wrapper img') ??
      home.querySelector('.user-avatar img') ??
      home.querySelector('img[alt*="avatar" i]') ??
      home.querySelector('img[src*="/avatar"]');
  return Account(
    cookie: cookie,
    id: id,
    name: document.querySelector('input[name="name"]')?.attributes['value']?.trim() ??
        home.querySelector('#user-modal-name, .profile-display-name')?.text.trim(),
    email: document.querySelector('input[name="email"]')?.attributes['value']?.trim(),
    avatarUrl: _absoluteOf(baseUrl, avatar?.attributes['src']),
    csrfToken: document.querySelector('meta[name="csrf-token"]')?.attributes['content'] ??
        document.querySelector('input[name="_token"]')?.attributes['value'],
    joinedLabel: home.querySelector('#user-modal-created')?.text.trim(),
    subscriberCount: subscriberCount,
    videoCount: videoCount,
  );
}

RemoteLibrary _parseLibrary({
  required String baseUrl,
  required String? savesHtml,
  required String? likesHtml,
  required String? playlistsHtml,
  required String? historyHtml,
  required List<String?> subscriptionHtmls,
}) {
  final savesDoc = savesHtml == null ? null : html_parser.parse(savesHtml);
  final likesDoc = likesHtml == null ? null : html_parser.parse(likesHtml);
  final playlistDoc = playlistsHtml == null ? null : html_parser.parse(playlistsHtml);
  final historyDoc = historyHtml == null ? null : html_parser.parse(historyHtml);
  final subscriptionDocs = [
    for (final raw in subscriptionHtmls) raw == null ? null : html_parser.parse(raw),
  ];
  final firstSubDoc = subscriptionDocs.isEmpty ? null : subscriptionDocs.first;
  final subscriptionArtists = _subscriptionArtistsOf(baseUrl, firstSubDoc);
  final subscriptionVideos = <FollowingVideo>[
    for (final doc in subscriptionDocs) ..._subscriptionVideosOrEmptyOf(baseUrl, doc),
  ];
  final playlists = _playlistsOf(baseUrl, playlistDoc);
  bool isListPage(dom.Document? page) =>
      page != null &&
      (page.querySelector('div[class^="user-tab-item-wrapper"]') != null ||
          page.querySelector('.pagination, .page-item, [class*="pagination"]') != null ||
          page.querySelector('#user-tab, .user-tab, [class*="user-tab"]') != null);
  final failed = <String>{
    if (!isListPage(savesDoc)) 'watchLater',
    if (!isListPage(likesDoc)) 'favorites',
    if (!isListPage(playlistDoc)) 'playlists',
    if (!isListPage(historyDoc)) 'history',
    if (firstSubDoc == null || firstSubDoc.querySelector('.subscriptions-nav, .subscriptions-artist-card') == null) 'artists',
  };
  return RemoteLibrary(
    watchLater: _libraryVideosOrEmptyOf(baseUrl, savesDoc),
    favorites: _libraryVideosOrEmptyOf(baseUrl, likesDoc),
    playlists: playlists,
    subscriptionArtists: subscriptionArtists,
    subscriptions: subscriptionVideos,
    history: _libraryVideosOrEmptyOf(baseUrl, historyDoc),
    failed: failed,
    sectionTotalPages: <String, int>{
      'watchLater': _pageCountOf(savesDoc),
      'favorites': _pageCountOf(likesDoc),
      'playlists': _pageCountOf(playlistDoc),
      'history': _pageCountOf(historyDoc),
    },
    csrfToken: [playlistDoc, savesDoc, likesDoc, historyDoc]
        .whereType<dom.Document>()
        .map(
          (page) =>
              page.querySelector('meta[name="csrf-token"]')?.attributes['content'] ??
              page.querySelector('input[name="_token"]')?.attributes['value'],
        )
        .whereType<String>()
        .firstOrNull,
  );
}

List<Playlist> _playlistsOf(String baseUrl, dom.Document? playlistDoc) =>
    playlistDoc == null
        ? const <Playlist>[]
        : playlistDoc
            .querySelectorAll('.user-tab-item-wrapper, .playlist-item-wrapper, .playlist-card')
            .map((element) {
              final href = element.querySelector('a.video-link, a[href*="playlist?list="]')?.attributes['href'] ?? '';
              return Playlist(
                id: Uri.tryParse(href)?.queryParameters['list'] ?? RegExp(r'[?&]list=([^&]+)').firstMatch(href)?.group(1) ?? '',
                title: element.querySelector('.title, .playlist-title')?.text.trim() ?? '',
                count: int.tryParse(RegExp(r'\d+').firstMatch(element.querySelector('.stat-item, .playlist-count')?.text ?? '')?.group(0) ?? '') ?? 0,
                coverUrl: _absoluteOf(baseUrl, element.querySelector('img.main-thumb, img')?.attributes['src']),
              );
            })
            .where((item) => item.id.isNotEmpty && item.title.isNotEmpty)
            .toList(growable: false);

RemoteLibraryPage _parseLibraryTabPage(
  String html,
  String baseUrl,
  String section,
  int requestedPage,
) {
  final document = html_parser.parse(html);
  final totalPages = _pageCountOf(document);
  final safeTotal = totalPages < requestedPage ? requestedPage : totalPages;
  if (section == 'playlists') {
    return RemoteLibraryPage(
      playlists: _playlistsOf(baseUrl, document),
      page: requestedPage,
      totalPages: safeTotal,
    );
  }
  return RemoteLibraryPage(
    videos: _libraryVideosOf(baseUrl, document),
    page: requestedPage,
    totalPages: safeTotal,
  );
}

PlaylistDetail _parsePlaylist(String html, String baseUrl, String playlistId, int requestedPage) {
  final document = html_parser.parse(html);
  final count = int.tryParse(document.querySelector('#sidebar-video-count')?.text.trim() ?? '');
  final views = int.tryParse(
    RegExp(r'(?:觀看次數|观看次数)\s*[:：]\s*(\d+)').firstMatch(document.querySelector('.playlist-stats')?.text ?? '')?.group(1) ?? '',
  );
  final totalPages = _pageCountOf(document);
  final playlist = Playlist(
    id: playlistId,
    title: document.querySelector('.playlist-title')?.text.trim() ?? '',
    count: count ?? 0,
    coverUrl: _absoluteOf(baseUrl, document.querySelector('.playlist-main-thumbnail')?.attributes['src']),
  );
  return PlaylistDetail(
    playlist: playlist,
    author: document.querySelector('.playlist-author-info a')?.text.trim(),
    description: document.querySelector('.playlist-description')?.text.trim(),
    viewCount: views,
    videos: _playlistVideosOf(baseUrl, document),
    page: requestedPage,
    totalPages: totalPages < requestedPage ? requestedPage : totalPages,
  );
}

List<int> _statNumbersOf(String text) => RegExp(r'[\d,]+')
    .allMatches(text)
    .map((match) => int.tryParse(match.group(0)!.replaceAll(',', '')) ?? 0)
    .toList(growable: false);

List<FollowingVideo> _libraryVideosOrEmptyOf(String baseUrl, dom.Document? document) =>
    document == null ? const [] : _libraryVideosOf(baseUrl, document);

List<FollowingVideo> _libraryVideosOf(String baseUrl, dom.Document document) =>
    document.querySelectorAll('div[class^="user-tab-item-wrapper"]').map((card) {
      final link = card.querySelector('a')?.attributes['href'] ?? '';
      final image = card.querySelector('img');
      return FollowingVideo(
        videoCode: Uri.tryParse(link)?.queryParameters['v'] ?? '',
        title: card.querySelector('.title, .video-title')?.text.trim() ?? image?.attributes['alt']?.trim() ?? '',
        coverUrl: _absoluteOf(baseUrl, image?.attributes['src']),
        artistName: card.querySelector('.subtitle a, .meta-author a')?.text.trim(),
        duration: card.querySelector('.duration')?.text.trim(),
        views: _statTextOf(card.querySelectorAll('.stats-container .stat-item').skip(1).firstOrNull),
        rating: _statTextOf(card.querySelector('.stats-container .stat-item')),
        uploadTime: card.querySelector('.meta-stats span')?.text.trim(),
        addedAt: 0,
        playlistItemId: null,
      );
    }).where((video) => video.videoCode.isNotEmpty && video.title.isNotEmpty).toList(growable: false);

List<FollowingVideo> _playlistVideosOf(String baseUrl, dom.Document document) =>
    document.querySelectorAll('.playlist-video-list > div.user-tab-item-wrapper').map((card) {
      final link = card.querySelector('a[href*="watch"]')?.attributes['href'] ?? card.querySelector('[data-href]')?.attributes['data-href'] ?? '';
      final image = card.querySelector('img.main-thumb');
      return FollowingVideo(
        videoCode: Uri.tryParse(link)?.queryParameters['v'] ?? '',
        title: card.querySelector('.video-title')?.text.trim() ?? '',
        coverUrl: _absoluteOf(baseUrl, image?.attributes['src']),
        artistName: card.querySelector('.meta-author a')?.text.trim(),
        duration: card.querySelector('.duration')?.text.trim(),
        views: _statTextOf(card.querySelectorAll('.stats-container .stat-item').skip(1).firstOrNull),
        rating: _statTextOf(card.querySelector('.stats-container .stat-item')),
        uploadTime: card.querySelector('.meta-stats span')?.text.trim(),
        addedAt: 0,
        playlistItemId: RegExp(r'playlist-item-(\d+)').firstMatch(card.id)?.group(1),
      );
    }).where((video) => video.videoCode.isNotEmpty && video.title.isNotEmpty).toList(growable: false);

List<SubscribedArtist> _subscriptionArtistsOf(String baseUrl, dom.Document? document) =>
    document == null
        ? const []
        : document.querySelectorAll('.subscriptions-nav .subscriptions-artist-card').map((card) {
            final images = card.querySelectorAll('img');
            final name = card.querySelector('.card-mobile-title')?.text.trim() ?? '';
            return SubscribedArtist(
              id: name,
              name: name,
              avatarUrl: _absoluteOf(baseUrl, images.length > 1 ? images[1].attributes['src'] : images.firstOrNull?.attributes['src']),
              addedAt: 0,
            );
          }).where((artist) => artist.name.isNotEmpty).toList(growable: false);

List<FollowingVideo> _subscriptionVideosOrEmptyOf(String baseUrl, dom.Document? document) =>
    document == null ? const [] : _subscriptionVideosOf(baseUrl, document);

List<FollowingVideo> _subscriptionVideosOf(String baseUrl, dom.Document document) =>
    document.querySelectorAll('.content-padding-new div[class^="video-item-container"]').map((card) {
      final link = card.querySelector('a[class^="video-link"]')?.attributes['href'] ?? '';
      final image = card.querySelector('img[class^="main-thumb"]');
      return FollowingVideo(
        videoCode: Uri.tryParse(link)?.queryParameters['v'] ?? '',
        title: card.attributes['title']?.trim() ?? '',
        coverUrl: _absoluteOf(baseUrl, image?.attributes['src']),
        artistName: card.querySelector('.subtitle a')?.text.trim(),
        duration: card.querySelector('.duration')?.text.trim(),
        views: _statTextOf(card.querySelectorAll('.stats-container .stat-item').skip(1).firstOrNull),
        rating: _statTextOf(card.querySelector('.stats-container .stat-item')),
        uploadTime: card.querySelector('.meta-stats span')?.text.trim(),
        addedAt: 0,
      );
    }).where((video) => video.videoCode.isNotEmpty && video.title.isNotEmpty).toList(growable: false);

int _pageCountOf(dom.Document? document) =>
    document == null
        ? 1
        : document
            .querySelectorAll('ul.pagination a.page-link[href]')
            .map((link) => int.tryParse(Uri.tryParse(link.attributes['href'] ?? '')?.queryParameters['page'] ?? '') ?? 1)
            .fold(1, (count, page) => page > count ? page : count);

_SearchParsed _parseSearch(List<Object?> args) {
  final html = args[0]! as String;
  final baseUrl = args[1]! as String;
  final page = args[2]! as int;
  final type = args[3]! as String;
  final document = html_parser.parse(html);

  final normalCards = document.querySelectorAll('.content-padding-new div.horizontal-card, .content-padding div.horizontal-card');
  final videoItems = normalCards.isNotEmpty
      ? normalCards.map(_cardToMap).where((video) => video['id'] != '').toList(growable: false)
      : document.querySelectorAll('.home-rows-videos-wrapper').expand((wrapper) => wrapper.children).map(_simplifiedCardToMap)
          .where((video) => video['id'] != '')
          .toList(growable: false);
  final items = videoItems.isNotEmpty || type != 'artist'
      ? videoItems
      : document.querySelectorAll('.search-artist-card').map((card) {
          final title = card.querySelector('.search-artist-title')?.text.trim() ?? '';
          final href = card.querySelector('a.overlay')?.attributes['href'];
          final artistQuery = Uri.tryParse(href ?? '')?.queryParameters['query'] ?? title;
          return <String, Object?>{
            'id': '',
            'title': title,
            'coverUrl': _absoluteOf(baseUrl, card.querySelector('img[style*="object-fit"]')?.attributes['src']),
            'artist': card.querySelector('.search-artist-count')?.text.trim(),
            'uploadTime': artistQuery,
          };
        }).where((artist) => (artist['title'] as String? ?? '').isNotEmpty && (artist['coverUrl'] as String? ?? '').isNotEmpty).toList(growable: false);
  final (currentPage, totalPages) = _paginationOf(document, page);
  return _SearchParsed(items, currentPage, totalPages);
}

_UserUploadsParsed _parseUserUploads(List<Object?> args) {
  final html = args[0]! as String;
  final baseUrl = args[1]! as String;
  final page = args[2]! as int;
  final document = html_parser.parse(html);

  // 用户上传页的卡片不在 `.content-padding*` 里（那一层只有搜索页有），它是
  // `#home-rows-wrapper` 下的一批 `.video-item-container > .horizontal-card`，
  // 所以这里直接按 `div.horizontal-card` 取 —— 这一页本来就只列这位作者的片子。
  final items = document
      .querySelectorAll('div.horizontal-card')
      .map(_cardToMap)
      .where((video) => video['id'] != '')
      .toList(growable: false);
  final (currentPage, totalPages) = _paginationOf(document, page);
  return _UserUploadsParsed(items, currentPage, totalPages, _authorProfileOf(baseUrl, document));
}

/// 用户上传页顶部的资料栏：头像、名字、`@id`、订阅数/影片数。
Map<String, Object?>? _authorProfileOf(String baseUrl, dom.Document document) {
  final name = document.querySelector('h1.profile-display-name')?.text.trim() ?? '';
  final idText = document.querySelector('.profile-sub-stats-id')?.text ?? '';
  final stats = document.querySelector('.profile-sub-stats-new-line')?.text ?? '';
  final artistId = RegExp(r'\d+').firstMatch(idText)?.group(0) ?? document.querySelector('input[name="subscribe-artist-id"]')?.attributes['value'] ?? '';
  if (name.isEmpty && artistId.isEmpty) return null;
  return <String, Object?>{
    'name': name,
    'artistId': artistId,
    'avatarUrl': _absoluteOf(baseUrl, document.querySelector('.profile-avatar-wrapper img')?.attributes['src']),
    'subscriberCount': _statNumberOf(stats, const ['位訂閱者', '位订阅者', 'subscribers', 'subscriber']),
    'videoCount': _statNumberOf(stats, const ['个视频', '個視頻', '個影片', '部影片', 'videos', 'video']),
  };
}

/// 解析「审核中的视频」页：兼容 `.user-tab-item-wrapper` 与 `div.horizontal-card` 两种官网卡片形态。
SearchResult _parsePendingUploads(String html, String baseUrl, int requestedPage) {
  final document = html_parser.parse(html);
  final tabCards = document.querySelectorAll('div[class^="user-tab-item-wrapper"]');
  final items = <VideoCard>[];
  if (tabCards.isNotEmpty) {
    for (final card in tabCards) {
      final link = card.querySelector('a')?.attributes['href'] ?? '';
      final id = Uri.tryParse(link)?.queryParameters['v'] ??
          RegExp(r'(\d+)').firstMatch(card.id)?.group(1) ??
          '';
      final image = card.querySelector('img');
      final title = card.querySelector('.title, .video-title')?.text.trim() ??
          image?.attributes['alt']?.trim() ??
          '';
      if (title.isEmpty) continue;
      final statusBadge = card
          .querySelector('.status-badge, .video-status, .badge, .meta-stats span')
          ?.text
          .trim();
      items.add(
        VideoCard(
          id: id,
          title: title,
          coverUrl: _absoluteOf(baseUrl, image?.attributes['src']),
          artist: card.querySelector('.subtitle a, .meta-author a')?.text.trim(),
          duration: card.querySelector('.duration')?.text.trim(),
          uploadTime: statusBadge?.isNotEmpty == true ? statusBadge : null,
        ),
      );
    }
  } else {
    for (final card in document.querySelectorAll('div.horizontal-card')) {
      final map = _cardToMap(card);
      final title = map['title'] as String? ?? '';
      if (title.isEmpty) continue;
      items.add(
        VideoCard(
          id: map['id'] as String? ?? '',
          title: title,
          coverUrl: _absoluteOf(baseUrl, map['coverUrl'] as String?),
          duration: map['duration'] as String?,
          views: map['views'] as String?,
          rating: map['rating'] as String?,
          artist: map['artist'] as String?,
          uploadTime: map['uploadTime'] as String?,
        ),
      );
    }
  }
  final (currentPage, totalPages) = _paginationOf(document, requestedPage);
  return SearchResult(
    items: items,
    page: currentPage,
    totalPages: totalPages < requestedPage ? requestedPage : totalPages,
  );
}

/// 从「49,943 位訂閱者 • 42 部影片」这类文案里取数字。
///
/// 站点用千分位逗号，直接 `\d+` 会把 49,943 读成 49 —— 个人页那边原来就是
/// 这么读的，订阅数一上万就显示错。单位按语言都试一遍，取不到就返回 null。
int? _statNumberOf(String text, List<String> units) {
  for (final unit in units) {
    final match = RegExp('([\\d,]+)\\s*$unit').firstMatch(text);
    final value = match == null ? null : int.tryParse(match.group(1)!.replaceAll(',', ''));
    if (value != null) return value;
  }
  return null;
}

/// 从 `ul.pagination` 解析「当前页 / 总页数」。搜索页与用户上传页共用这一份解析。
(int, int) _paginationOf(dom.Document document, int fallbackPage) {
  final numbers = document
      .querySelectorAll('ul.pagination li.page-item > a.page-link')
      .map((node) => int.tryParse(node.text.trim()) ?? 0)
      .where((value) => value > 0)
      .toList(growable: false);
  final totalPages = numbers.isEmpty ? fallbackPage : numbers.reduce((a, b) => a > b ? a : b);
  final active = document.querySelector('ul.pagination li.page-item.active > span.page-link');
  final currentPage = active == null ? fallbackPage : (int.tryParse(active.text.trim()) ?? fallbackPage);
  return (currentPage, totalPages);
}

_HomeParsed _parseHome(List<Object?> args) {
  final html = args[0]! as String;
  final baseUrl = args[1]! as String;
  final document = html_parser.parse(html);

  final sections = <Map<String, Object?>>[];
  final rowsWrapper = document.querySelectorAll('#home-rows-wrapper > a.horizontal-row-title');
  for (final titleAnchor in rowsWrapper) {
    final title = titleAnchor
        .querySelector('h3')
        ?.nodes
        .whereType<dom.Text>()
        .map((node) => node.text.trim())
        .where((text) => text.isNotEmpty)
        .join(' ') ?? '';
    final wrapper = titleAnchor.nextElementSibling;
    final row = wrapper?.querySelector('.home-rows-videos-wrapper.horizontal-row');
    if (row == null) continue;
    final items = row.querySelectorAll('div.horizontal-card').map(_cardToMap).where((video) => video['id'] != '').toList();
    if (items.isEmpty) continue;
    final moreUrl = titleAnchor.attributes['href'] ?? '';
    sections.add(<String, Object?>{'title': title, 'moreUrl': moreUrl, 'videos': items});
  }

  final banner = document.querySelector('#home-banner-wrapper');
  final bannerImage = document.querySelector('div[style*="aspect-ratio"] img');
  final bannerTitle = banner?.querySelector('h1')?.text.trim();
  final bannerMeta = banner?.querySelector('h4')?.text.trim();
  final bannerCover = _absoluteOf(baseUrl, bannerImage?.attributes['src']);
  final bannerId = RegExp(r'thumbnail/(\d+)').firstMatch(bannerCover)?.group(1) ?? '';
  final featured = <Map<String, Object?>>[];
  if (bannerTitle != null && bannerTitle.isNotEmpty) {
    featured.add(
      <String, Object?>{
        'id': bannerId,
        'title': bannerTitle,
        'coverUrl': bannerCover,
        'artist': bannerMeta?.split('•').first.trim(),
        'views': bannerMeta?.split('•').skip(1).firstOrNull?.trim(),
      },
    );
  }
  for (final section in sections) {
    if (featured.length >= featuredLimit) break;
    for (final video in section['videos']! as List<Map<String, Object?>>) {
      if (featured.length >= featuredLimit) break;
      final id = video['id']! as String;
      final coverUrl = video['coverUrl']! as String;
      if (id.isEmpty) continue;
      if (featured.any((item) => item['id'] == id || (coverUrl.isNotEmpty && item['coverUrl'] == coverUrl))) continue;
      featured.add(video);
    }
  }
  return _HomeParsed(sections, featured);
}

/// 推荐位条数上限：站点横幅只有一条，不够翻页，用首页各行的视频补到这里为止。
const int featuredLimit = 5;

/// 详情页（`/watch?v=`）的解析 + 提取，返回一个纯 Map。
Map<String, Object?> _parseVideo(List<Object?> args) {
  final html = args[0]! as String;
  final baseUrl = args[1]! as String;
  final id = args[2]! as String;
  final document = html_parser.parse(html);

  final player = document.querySelector('video#player');
  final extractedVersions = _extractVersionsOf(baseUrl, html);
  final versions = extractedVersions.versions;
  final activeVersionKey = extractedVersions.activeKey;
  final sources = (player == null ? const <dom.Element>[] : player.querySelectorAll('source'))
      .map((source) => <String, Object?>{
            'quality': source.attributes['size'] ?? 'Default',
            'url': _absoluteOf(baseUrl, source.attributes['src']),
            'type': source.attributes['type'],
          })
      .where((source) => source['url'] != '')
      .toList();
  if (sources.isEmpty && versions.isNotEmpty) {
    final active = (activeVersionKey != null
            ? versions.where((v) => v['key'] == activeVersionKey).firstOrNull
            : null) ??
        versions.first;
    sources.addAll((active['sources'] as List).cast<Map<String, Object?>>());
  }
  if (sources.isEmpty) sources.addAll(_embeddedSourcesOf(baseUrl, document, player));
  final title = (document.querySelector('meta[property="og:title"]')?.attributes['content'] ?? document.querySelector('title')?.text ?? '').trim();
  final finalTitle = title.contains('- Hanime1.me') || title.contains('- H\u52d5\u6f2b/\u88cf\u756a') ? title.split(' - ').first.trim() : title;
  final cover = _absoluteOf(baseUrl, player?.attributes['poster'] ?? document.querySelector('meta[property="og:image"]')?.attributes['content']);
  final duration = _formatDurationOf(int.tryParse(document.querySelector('meta[property="og:video:duration"]')?.attributes['content'] ?? ''));
  final downloadUrl = _absoluteOf(baseUrl, document.querySelector('#downloadBtn')?.attributes['href']);
  final descriptionPanel = document.querySelector('div.video-description-panel');
  final uploaderRow = descriptionPanel?.children.where((element) => (element.attributes['style'] ?? '').contains('display: flex')).firstOrNull;
  final uploader = uploaderRow?.querySelector('a[href*="/user/"] span')?.text.trim();
  final uploaderAvatarUrl = _absoluteOf(baseUrl, uploaderRow?.querySelector('img')?.attributes['src']);
  final captionTitle = descriptionPanel
      ?.children
      .where((element) => element != uploaderRow && !element.classes.contains('hidden-xs') && !element.classes.contains('video-caption-text'))
      .map((element) => element.text.trim().replaceAll(RegExp(r'\s+'), ' '))
      .where((text) => text.isNotEmpty)
      .firstOrNull;
  final description = descriptionPanel?.querySelector('.video-caption-text')?.text.trim();
  final tags = document.querySelectorAll('.video-tags-wrapper .single-video-tag a')
      .where((tag) {
        final href = tag.attributes['href']?.trim() ?? '';
        dom.Element? element = tag;
        while (element != null && element.classes.contains('video-tags-wrapper') == false) {
          if (element.attributes.containsKey('data-target')) return false;
          if (element.attributes.containsKey('hidden') || element.classes.contains('hidden') || (element.attributes['style'] ?? '').replaceAll(' ', '').contains('display:none')) return false;
          element = element.parent;
        }
        return href.isNotEmpty;
      })
      .map((tag) {
        final text = tag.text.trim();
        final count = RegExp(r'\((\d+)\)').firstMatch(text)?.group(1);
        final href = tag.attributes['href']!.trim();
        final uri = Uri.tryParse(href);
        final name = uri?.queryParametersAll['tags[]']?.firstOrNull ?? uri?.queryParameters['tag'] ?? text.replaceFirst(RegExp(r'\s*\(\d+\)\s*$'), '').trim();
        return <String, Object?>{'name': name, 'count': count == null ? null : int.parse(count), 'href': href};
      })
      .where((tag) => tag['name'] != '')
      .fold<List<Map<String, Object?>>>([], (list, tag) => list.any((item) => item['name'] == tag['name']) ? list : [...list, tag]);
  final detail = descriptionPanel;
  final artistAnchor = document.querySelector('#video-user-avatar + img') ?? document.querySelector('#video-user-avatar') ?? detail?.querySelector('a[href*="/user/"] img');
  final artistName = document.querySelector('#video-artist-name')?.text.trim() ?? detail?.querySelector('a[href*="/user/"]')?.nextElementSibling?.querySelector('span')?.text.trim();
  final artistArea = document.querySelector('#video-artist-name')?.parent;
  final genreAnchor = artistArea?.querySelector('a[href*="genre"]') ?? document.querySelector('.video-description-panel a[href*="genre"], .video-details a[href*="genre"], #video-detail a[href*="genre"]');
  final genre = genreAnchor?.text.trim();
  final artistId = document.querySelector('#video-subscribe-form input[name="subscribe-artist-id"]')?.attributes['value'] ??
      _artistIdFromHref(
        artistArea?.querySelector('a[href*="/user/"]')?.attributes['href'] ??
            detail?.querySelector('a[href*="/user/"]')?.attributes['href'],
      );
  final subscriptionUserId = document.querySelector('#video-subscribe-form input[name="subscribe-user-id"]')?.attributes['value'];
  final currentUserId = document.querySelector('input[name="like-user-id"]')?.attributes['value'];
  final csrfToken = document.querySelector('meta[name="csrf-token"]')?.attributes['content'] ?? document.querySelector('input[name="_token"]')?.attributes['value'];
  final artistAvatarUrl = _absoluteOf(baseUrl, artistAnchor?.attributes['src']);
  final viewsLine = detail?.querySelector('div.hidden-xs')?.text.trim() ?? '';
  final views = _extractViewsOf(viewsLine);
  final uploadDate = _extractDateOf(viewsLine);
  final commentCountText = document.querySelector('#tab-comments-count')?.text.replaceAll(RegExp(r'\D'), '') ?? '';
  final commentCount = int.tryParse(commentCountText);
  final playlistRaw = document.querySelectorAll('#playlist-scroll .playlist-hover-wrap').map(_cardToMap).where((video) => video['id'] != '').fold<List<Map<String, Object?>>>([], _addUniqueCardMap);
  // 站内集数命名不规范、列表顺序常常是倒的；用标题里的真实集数（「第N話/集」或末尾数字）升序，
  // 让位置编号 01/02… 与真实集数对齐。
  int epOrder(String t) {
    final cn = RegExp(r'第\s*(\d+)\s*[话話集回]').firstMatch(t);
    if (cn != null) return int.parse(cn.group(1)!);
    final tail = RegExp(r'(\d+)\s*$').firstMatch(t.trim());
    if (tail != null) return int.parse(tail.group(1)!);
    return 1 << 30;
  }
  final playlist = List<Map<String, Object?>>.of(playlistRaw)
    ..sort((a, b) => epOrder(a['title']! as String).compareTo(epOrder(b['title']! as String)));
  final rating = playlist.where((video) => video['id'] == id).firstOrNull?['rating'] as String?;
  // 解析不到必需字段就是站点改版的信号 —— 界面会静默降级（标题变「Untitled」、
  // 播放地址为空），用户只看到「页面坏了」，日志里什么都查不到。
  // 这里在 isolate 里把缺失的字段名收集起来，随 Map 一起返回给调用方打日志
  // （isolate 里不能用 AppLogger）。
  final hasSubscribeForm = document.querySelector('#video-subscribe-form') != null;
  final missing = <String>[
    if (finalTitle.isEmpty) 'title',
    if (sources.isEmpty) 'sources',
    if (artistName?.isEmpty != false) 'artist',
    // 未登录或无订阅表单的页面（如部分里番）本来就不带数字 artistId，不误报成站点改版。
    if ((hasSubscribeForm || currentUserId?.isNotEmpty == true) &&
        artistId?.isEmpty != false)
      'artistId',
    if (csrfToken?.isEmpty != false) 'csrfToken',
    if (cover.isEmpty) 'coverUrl',
  ];
  return <String, Object?>{
    'missing': missing,
    'title': finalTitle.isEmpty ? 'Untitled' : finalTitle,
    'coverUrl': cover,
    'duration': duration,
    'artist': artistName?.isEmpty == true ? null : artistName,
    'artistId': artistId?.isEmpty == true ? null : artistId,
    'artistAvatarUrl': artistAvatarUrl,
    'uploader': uploader?.isEmpty == true ? null : uploader,
    'uploaderAvatarUrl': uploaderAvatarUrl,
    'genre': genre?.isEmpty == true ? null : genre,
    'views': views,
    'rating': rating,
    'uploadDate': uploadDate,
    'captionTitle': captionTitle,
    'description': (description ?? '').isEmpty ? null : description,
    'downloadUrl': downloadUrl,
    'csrfToken': csrfToken,
    'currentUserId': currentUserId,
    'subscriptionUserId': subscriptionUserId,
    'commentCount': commentCount,
    'tags': tags,
    'sources': sources,
    'versions': versions,
    'activeVersionKey': activeVersionKey,
    'playlist': playlist,
    'related': document
        .querySelectorAll('#related-tabcontent .horizontal-card, #related-tabcontent .related-video-margin-bottom')
        .map((element) => element.classes.contains('related-video-margin-bottom') ? _simplifiedCardToMap(element.parent ?? element) : _cardToMap(element))
        .where((video) => video['id'] != '')
        .fold<List<Map<String, Object?>>>([], _addUniqueCardMap),
  };
}

String? _artistIdFromHref(String? href) =>
    RegExp(r'/user/(\d+)').firstMatch(href ?? '')?.group(1);

/// 卡片元素 → 可发送的 Map（字段名与 `VideoCard.toJson` 一致）。
Map<String, Object?> _cardToMap(dom.Element element) {
  final dataHref = element.attributes['data-href'] ?? '';
  final link = element.querySelector('a.video-link[href*="watch"], a[href*="watch?v="]');
  final href = link?.attributes['href'] ?? dataHref;
  final id = Uri.tryParse(href)?.queryParameters['v'] ?? '';
  final image = element.querySelector('img.main-thumb, img');
  final rating = _statTextOf(element.querySelector('.stats-container .stat-item'));
  final views = element.querySelectorAll('.stats-container .stat-item').length > 1
      ? _statTextOf(element.querySelectorAll('.stats-container .stat-item')[1])
      : null;
  final duration = element.querySelector('.duration')?.text.trim();
  final titleNode = element.querySelector('.title, .video-title, .home-rows-videos-title, .owl-home-rows-title');
  final title = titleNode?.text.trim() ?? image?.attributes['alt']?.trim() ?? '';
  final artistNode = element.querySelector('.subtitle a, .meta-author a');
  // 官网卡片下方是「作者 · 1小时前」，整段在 .subtitle 里；
  // .meta-stats 只在新版卡片上有，旧结构只能从副标题里切出时间。
  // 站点结构（DevTools 实测）：
  //   <div class="subtitle"><a>作者</a><span class="subtitle-time">· 2个月前</span></div>
  // 时间在 .subtitle-time 里，文本带一个前导中点，去掉就是纯时间。
  final subtitleTime = element
      .querySelector('.subtitle-time')
      ?.text
      .replaceAll('·', '')
      .replaceAll('・', '')
      .replaceAll('•', '')
      .trim();
  final tags = element.querySelectorAll('.single-video-tag > a').map((tag) => tag.text.trim()).where((tag) => tag.isNotEmpty).toSet().toList();
  return <String, Object?>{
    'id': id,
    'title': title,
    'coverUrl': image?.attributes['src'] ?? '',
    'duration': duration,
    'views': views,
    'rating': rating,
    'artist': artistNode?.text.trim(),
    'uploadTime': element.querySelector('.meta-stats span')?.text.trim() ?? subtitleTime,
    'tags': tags,
  };
}

/// 首页那种只有链接与标题的简化卡片（轮播与首页行的 `related` 会用到）。
Map<String, Object?> _simplifiedCardToMap(dom.Element element) {
  final href = element.attributes['href'] ?? element.attributes['data-href'] ?? element.querySelector('a')?.attributes['href'] ?? element.parent?.attributes['href'] ?? element.parent?.attributes['data-href'] ?? '';
  final id = Uri.tryParse(href)?.queryParameters['v'] ?? element.attributes['data-id'] ?? element.querySelector('[data-id]')?.attributes['data-id'] ?? '';
  final image = element.querySelector('img');
  return <String, Object?>{
    'id': id,
    'title': element.querySelector('.home-rows-videos-title, .owl-home-rows-title')?.text.trim() ?? element.parent?.querySelector('.home-rows-videos-title, .owl-home-rows-title')?.text.trim() ?? image?.attributes['alt']?.trim() ?? '',
    'coverUrl': image?.attributes['src'] ?? '',
  };
}

List<Map<String, Object?>> _addUniqueCardMap(List<Map<String, Object?>> cards, Map<String, Object?> video) => cards.any((item) => item['id'] == video['id']) ? cards : [...cards, video];

String? _statTextOf(dom.Element? element) {
  if (element == null) return null;
  final text = element.nodes.whereType<dom.Text>().map((node) => node.text.trim()).join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  return text.isEmpty ? element.text.trim() : text;
}

String _absoluteOf(String baseUrl, String? path) {
  if (path == null || path.isEmpty) return '';
  return Uri.parse(baseUrl).resolve(path).toString();
}

/// [Han1meApi._javaStringHash] 的顶层版本，供静态解析方法使用。
///
/// 实现逐字相同 —— 顶层函数不需要 `this`，静态上下文里也能调。
int javaStringHashOf(String text) {
  var hash = 0;
  for (final codeUnit in text.codeUnits) {
    hash = (31 * hash + codeUnit) & 0xffffffff;
  }
  return hash >= 0x80000000 ? hash - 0x100000000 : hash;
}

String? _extractViewsOf(String text) {
  final match = RegExp(r'(?:观看次数|觀看次數)\s*[:：]?\s*([^\s&]+(?:次)?)').firstMatch(text);
  return match?.group(1)?.trim();
}

String? _extractDateOf(String text) {
  final match = RegExp(r'(\d{4}-\d{2}-\d{2})').firstMatch(text);
  return match?.group(1);
}

String? _formatDurationOf(int? seconds) {
  if (seconds == null || seconds <= 0) return null;
  final duration = Duration(seconds: seconds);
  final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
  final remainingSeconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
  return duration.inHours > 0 ? '${duration.inHours}:$minutes:$remainingSeconds' : '$minutes:$remainingSeconds';
}

/// 部分镜像站（如 javchu）不再输出 `<source>`，播放地址改放在 `<link rel="preload" as="video">`
/// 或内联脚本（`const source = '...'`）里，只有在取不到 `<source>` 时才做这里的兜底解析。
List<Map<String, Object?>> _embeddedSourcesOf(String baseUrl, dom.Document document, dom.Element? player) {
  final direct = <String?>[
    player?.attributes['src'],
    document.querySelector('link[rel="preload"][as="video"]')?.attributes['href'],
  ];
  for (final candidate in direct) {
    final url = _playableUrlOf(baseUrl, candidate);
    if (url != null) return [<String, Object?>{'quality': 'Default', 'url': url, 'type': _sourceTypeOf(url)}];
  }
  final scripts = document.querySelectorAll('script').map((script) => script.text).join('\n');
  for (final pattern in _sourcePatternsOf) {
    final match = RegExp(pattern, caseSensitive: false).firstMatch(scripts);
    final value = match == null ? null : (match.groupCount >= 1 ? match.group(1) : match.group(0));
    if (value != null && !_isStreamLikeOf(value)) continue;
    final url = _playableUrlOf(baseUrl, value);
    if (url != null) return [<String, Object?>{'quality': 'Default', 'url': url, 'type': _sourceTypeOf(url)}];
  }
  final url = _playableUrlOf(baseUrl, _streamPatternOf.firstMatch(document.documentElement?.outerHtml ?? '')?.group(0));
  return url == null ? const <Map<String, Object?>>[] : [<String, Object?>{'quality': 'Default', 'url': url, 'type': _sourceTypeOf(url)}];
}

/// 依次尝试：命名为 source 的变量、带媒体扩展名的键值对、脚本里任意 HLS/MP4 地址。
const _sourcePatternsOf = <String>[
  r'''(?:const|let|var)\s*[\w$]*source[\w$]*\s*=\s*["']([^"']+)["']''',
  r'''["']?(?:file|source|src|url|hls|hlsUrl|sourceUrl)["']?\s*[:=]\s*["']([^"']+\.(?:m3u8|mp4)[^"']*)["']''',
  r'''https?://[^\s"'<>\\]+\.(?:m3u8|mp4)[^\s"'<>\\]*''',
];

final _streamPatternOf = RegExp(r'''https?://[^\s"'<>\\]+\.(?:m3u8|mp4)[^\s"'<>\\]*''', caseSensitive: false);

bool _isStreamLikeOf(String value) => value.startsWith('http://') || value.startsWith('https://') || value.startsWith('//') || _streamPatternOf.hasMatch(value);

String? _playableUrlOf(String baseUrl, String? path) {
  final value = path?.trim() ?? '';
  if (value.isEmpty || value.startsWith('blob:') || value.startsWith('data:')) return null;
  final url = _absoluteOf(baseUrl, value);
  return url.isEmpty ? null : url;
}

String? _sourceTypeOf(String url) => url.contains('.m3u8') ? 'application/x-mpegURL' : null;

/// 提取详情页内嵌脚本提供的多版本片源（`var playbackVersions = [...];` 与 `var activeKey = "...";`）。
({List<Map<String, Object?>> versions, String? activeKey}) _extractVersionsOf(
  String baseUrl,
  String html,
) {
  final payload = RegExp(
    r'\bvar\s+playbackVersions\s*=\s*(\[[\s\S]*?\])\s*;',
  ).firstMatch(html)?.group(1);
  if (payload == null) {
    return (versions: const <Map<String, Object?>>[], activeKey: null);
  }
  final activeKey = RegExp(
    r'''\bvar\s+activeKey\s*=\s*["']([^"']*)["']''',
  ).firstMatch(html)?.group(1)?.trim();
  List<dynamic> decoded;
  try {
    final raw = jsonDecode(payload);
    if (raw is! List || raw.length < 2) {
      return (versions: const <Map<String, Object?>>[], activeKey: null);
    }
    decoded = raw;
  } catch (_) {
    return (versions: const <Map<String, Object?>>[], activeKey: null);
  }
  final versions = <Map<String, Object?>>[];
  for (final item in decoded) {
    if (item is! Map) continue;
    final map = Map<String, dynamic>.from(item);
    final key = (map['key']?.toString() ?? '').trim();
    if (key.isEmpty) continue;
    final title = (map['title']?.toString() ?? key).trim();
    final durationText = (map['duration_text']?.toString() ?? '').trim();
    final versionSources = _versionSourcesOf(map, baseUrl);
    if (versionSources.isEmpty) continue;
    versions.add(<String, Object?>{
      'key': key,
      'title': title.isEmpty ? key : title,
      'durationText': durationText.isEmpty ? null : durationText,
      'sources': versionSources,
    });
  }
  if (versions.length < 2) {
    return (versions: const <Map<String, Object?>>[], activeKey: null);
  }
  return (
    versions: versions,
    activeKey: activeKey?.isEmpty == true ? null : activeKey,
  );
}

List<Map<String, Object?>> _versionSourcesOf(
  Map<String, dynamic> item,
  String baseUrl,
) {
  final ordered = <Map<String, Object?>>[];
  final qualities = item['qualities'];
  if (qualities is Map && qualities.isNotEmpty) {
    final entries = qualities.entries
        .map((e) => (label: e.key.toString().trim(), url: e.value?.toString().trim() ?? ''))
        .where((e) => e.url.isNotEmpty)
        .toList()
      ..sort(
        (left, right) => (qualityNumberOf(right.label) ?? 0)
            .compareTo(qualityNumberOf(left.label) ?? 0),
      );
    for (final entry in entries) {
      final url = _absoluteOf(baseUrl, entry.url);
      if (url.isEmpty) continue;
      ordered.add(<String, Object?>{
        'quality': entry.label.isEmpty ? 'Default' : entry.label,
        'url': url,
        'type': _sourceTypeOf(url) ?? 'video/mp4',
      });
    }
  }
  if (ordered.isEmpty) {
    final sd = _absoluteOf(baseUrl, item['sd']?.toString());
    if (sd.isNotEmpty) {
      final inferred = RegExp(r'-(\d+)p\.', caseSensitive: false).firstMatch(sd)?.group(1);
      ordered.add(<String, Object?>{
        'quality': inferred ?? '720',
        'url': sd,
        'type': _sourceTypeOf(sd) ?? 'video/mp4',
      });
    }
  }
  return ordered;
}

SiteNotificationDropdown _parseNotificationDropdown(String body, String baseUrl) {
  final decoded = jsonDecode(body);
  if (decoded is! Map) {
    throw const FormatException('Notification dropdown response is not a JSON object');
  }
  final html = decoded['html']?.toString() ?? '';
  final unreadCount = (decoded['unread_count'] as num?)?.toInt() ?? 0;
  final csrfToken = decoded['csrf_token']?.toString();
  final doc = html_parser.parse(html);
  final items = _parseNotificationItems(doc, 'a.notif-dropdown-item', baseUrl);
  return SiteNotificationDropdown(
    items: items,
    unreadCount: unreadCount,
    csrfToken: csrfToken?.isEmpty == true ? null : csrfToken,
  );
}

SiteNotificationPage _parseNotificationPage(String html, String baseUrl, int requestedPage) {
  final doc = html_parser.parse(html);
  final items = _parseNotificationItems(doc, 'a.notif-page-item', baseUrl);
  final totalPages = _pageCountOf(doc);
  final csrfToken =
      doc.querySelector('meta[name="csrf-token"]')?.attributes['content'] ??
      doc.querySelector('input[name="_token"]')?.attributes['value'];
  return SiteNotificationPage(
    items: items,
    currentPage: requestedPage,
    totalPages: totalPages < requestedPage ? requestedPage : totalPages,
    csrfToken: csrfToken?.isEmpty == true ? null : csrfToken,
  );
}

List<SiteNotification> _parseNotificationItems(
  dom.Document document,
  String selector,
  String baseUrl,
) {
  final result = <SiteNotification>[];
  for (final row in document.querySelectorAll(selector)) {
    final id = row.attributes['data-notif-id']?.trim() ?? '';
    if (id.isEmpty) continue;
    final message = row.querySelector('.notif-page-message, .notif-item-message')?.text.trim() ?? '';
    if (message.isEmpty) continue;
    final href = row.attributes['href']?.trim();
    final avatarRaw = row.querySelector('.notif-page-avatar img, .notif-item-avatar img')?.attributes['src']?.trim();
    final thumbRaw = row.querySelector('.notif-page-thumb img, .notif-item-thumb img')?.attributes['src']?.trim();
    result.add(
      SiteNotification(
        id: id,
        kind: (row.attributes['data-notif-kind']?.trim() ?? '').isEmpty
            ? 'notification'
            : row.attributes['data-notif-kind']!.trim(),
        actor: row.querySelector('.notif-page-actor, .notif-item-actor')?.text.trim() ?? '',
        message: message,
        time: row.querySelector('.notif-page-meta, .notif-item-time')?.text.trim() ?? '',
        avatarUrl: avatarRaw == null || avatarRaw.isEmpty ? null : _absoluteOf(baseUrl, avatarRaw),
        thumbnailUrl: thumbRaw == null || thumbRaw.isEmpty ? null : _absoluteOf(baseUrl, thumbRaw),
        isUnread: row.classes.contains('is-unread'),
        target: _parseNotificationTarget(href),
        rawHref: href?.isEmpty == true ? null : href,
      ),
    );
  }
  return result;
}

SiteNotificationTarget? _parseNotificationTarget(String? href) {
  if (href == null || href.isEmpty || !href.toLowerCase().contains('/watch')) return null;
  final uri = Uri.tryParse(href);
  final videoCode = uri?.queryParameters['v']?.trim() ?? '';
  if (videoCode.isEmpty) return null;
  final commentId = uri?.queryParameters['comment']?.trim();
  final replyId = uri?.queryParameters['reply']?.trim();
  return SiteNotificationTarget(
    videoCode: videoCode,
    commentId: commentId?.isEmpty == true ? null : commentId,
    replyId: replyId?.isEmpty == true ? null : replyId,
  );
}

UserCommentHistoryPage _parseUserCommentHistory(
  String html,
  String baseUrl,
  int requestedPage, {
  UserCommentHistoryKind? fallbackKind,
}) {
  final doc = html_parser.parse(html);
  final rows = doc.querySelectorAll('div.user-activity-row');
  if (rows.isEmpty) {
    return UserCommentHistoryPage(
      items: const <UserCommentHistoryItem>[],
      currentPage: requestedPage,
      totalPages: requestedPage,
    );
  }
  final rowIdRegex = RegExp(
    r'^user-tab-item-(?:comments|likes)-(comment|reply)-(\d+)$',
  );
  final digitsRegex = RegExp(r'\d[\d,]*');
  final items = <UserCommentHistoryItem>[];
  for (final row in rows) {
    final match = rowIdRegex.firstMatch(row.id.trim());
    final anchor = row.querySelector('h4.video-title a');
    final content = anchor?.text.trim() ?? '';
    if (content.isEmpty) continue;
    final href = anchor?.attributes['href']?.trim() ?? '';
    final uri = Uri.tryParse(href);
    final UserCommentHistoryKind kind;
    final String ownId;
    if (match != null) {
      kind = match.group(1) == 'comment'
          ? UserCommentHistoryKind.comment
          : UserCommentHistoryKind.reply;
      ownId = match.group(2)!;
    } else {
      final hasReplyParam = uri?.queryParameters['reply']?.trim().isNotEmpty == true;
      kind = fallbackKind ??
          (hasReplyParam
              ? UserCommentHistoryKind.reply
              : UserCommentHistoryKind.comment);
      ownId = uri?.queryParameters['reply']?.trim() ??
          uri?.queryParameters['comment']?.trim() ??
          '${items.length + 1}';
    }
    final videoCode = uri?.queryParameters['v']?.trim();
    final commentId = kind == UserCommentHistoryKind.comment
        ? ((uri?.queryParameters['comment']?.trim().isNotEmpty == true)
              ? uri!.queryParameters['comment']!.trim()
              : ownId)
        : (uri?.queryParameters['comment']?.trim().isNotEmpty == true
              ? uri!.queryParameters['comment']!.trim()
              : null);
    final replyId = kind == UserCommentHistoryKind.reply
        ? ((uri?.queryParameters['reply']?.trim().isNotEmpty == true)
              ? uri!.queryParameters['reply']!.trim()
              : ownId)
        : null;
    final thumbRaw = row.querySelector('img.main-thumb')?.attributes['src']?.trim();
    final contextText = row.querySelector('div.meta-author a')?.text.trim();
    final statSpans = row.querySelector('div.meta-stats')?.querySelectorAll('span') ?? const <dom.Element>[];
    final likeMatch = statSpans.length > 1 ? digitsRegex.firstMatch(statSpans[1].text) : null;
    final likeCount = likeMatch == null
        ? null
        : int.tryParse(likeMatch.group(0)!.replaceAll(',', ''));
    final date = statSpans.length > 2 ? statSpans[2].text.trim() : '';
    items.add(
      UserCommentHistoryItem(
        id: ownId,
        kind: kind,
        videoCode: videoCode?.isEmpty == true ? null : videoCode,
        thumbnailUrl: thumbRaw == null || thumbRaw.isEmpty ? null : _absoluteOf(baseUrl, thumbRaw),
        context: contextText?.isEmpty == true ? null : contextText,
        content: content,
        likeCount: likeCount,
        date: date,
        commentId: commentId,
        replyId: replyId,
      ),
    );
  }
  final totalPages = _pageCountOf(doc);
  return UserCommentHistoryPage(
    items: items,
    currentPage: requestedPage,
    totalPages: totalPages < requestedPage ? requestedPage : totalPages,
  );
}

/// 并发名额闸门：同时最多 [limit] 个，多的排队等。
///
/// 详情页与悬停预览各用一个实例 —— 它们拉的是同一个 `/watch?v=`，共用名额时，
/// 鼠标划过几张卡片就能把用户真正要看的那个请求堵在队尾。
///
/// 等待按优先级出队，同级内保持 FIFO。
class RequestSlotGate {
  RequestSlotGate(this.limit);

  final int limit;
  int _active = 0;
  final _waiting = PriorityWaitQueue<Completer<void>>();

  Future<T> run<T>(
    Future<T> Function() task, {
    RequestPriority priority = RequestPriority.normal,
  }) async {
    if (_active < limit) {
      _active++;
    } else {
      final waiter = Completer<void>();
      _waiting.add(priority, waiter);
      await waiter.future;
    }
    try {
      return await task();
    } finally {
      _active--;
      final next = _waiting.takeNext();
      if (next != null && !next.isCompleted) {
        _active++;
        next.complete();
      }
    }
  }
}

/// 「某站点的 WebView 挑战失败过」的冷却表。
///
/// 抽成独立类是为了能单测 —— 冷却的判定是纯逻辑（时间比较 + 过期清理），
/// 而 [Han1meApi] 要起实例就得带上网络栈。
class ChallengeCooldown {
  ChallengeCooldown(this.duration, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final Duration duration;
  final DateTime Function() _clock;
  final _failedAt = <String, DateTime>{};

  /// 该 origin 是否还在冷却期。过期即清，不会让表无限长。
  bool isCoolingDown(String origin) {
    final at = _failedAt[origin];
    if (at == null) return false;
    if (_clock().isBefore(at.add(duration))) return true;
    _failedAt.remove(origin);
    return false;
  }

  /// 记一次失败，从现在起冷却 [duration]。
  void markFailed(String origin) => _failedAt[origin] = _clock();

  /// 成功过了一次就解除冷却 —— 用户手动完成验证后不该再被挡。
  void markSucceeded(String origin) => _failedAt.remove(origin);

  bool get isEmpty => _failedAt.isEmpty;
}
