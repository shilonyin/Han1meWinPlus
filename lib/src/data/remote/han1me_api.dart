import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:html/dom.dart' as dom;

import '../../core/app_logger.dart';
import '../../domain/models/account.dart';
import '../../domain/models/library.dart';
import '../../domain/models/video.dart';
import 'han1me_http_client.dart';
import 'webview_page_fetcher.dart';
import '../local/preferences_store.dart';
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

  /// 首页推荐位的条数上限。站点横幅只有一条，不够翻页，用首页各行的视频补到这里为止。
  static const int _featuredLimit = 5;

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
    int minRailItems,
  ) async {
    final more = section.moreUrl ?? '';
    if (more.isEmpty) return const <VideoCard>[];
    final key = '$_railExtraPrefix$baseUrl|$more';

    final memory = _railExtraMemory[key];
    if (memory != null && memory.isNotEmpty) return memory;

    try {
      final raw = await PreferencesStore.instance.getString(key);
      if (raw != null) {
        final decoded = Map<String, dynamic>.from(jsonDecode(raw) as Map);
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
        await PreferencesStore.instance.setString(
          key,
          jsonEncode({
            'ts': DateTime.now().millisecondsSinceEpoch,
            'items': collected.map((video) => video.toJson()).toList(),
          }),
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
    final document = await _document('$baseUrl/');
    final sections = <HomeSection>[];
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
      final items = row.querySelectorAll('div.horizontal-card').map(_card).where((video) => video.id.isNotEmpty).toList();
      if (items.isEmpty) continue;
      final moreUrl = titleAnchor.attributes['href'] ?? '';
      sections.add(HomeSection(title: title, moreUrl: moreUrl, videos: items));
    }
    // 首页每行的横向列表只渲染 12 张卡，全屏（2777 宽）需要约 10 列 × 2 排
    // 才铺得满，右侧会空一大块。
    //
    // 项目已有的「自动加载更多」（explore_page 的 _fetchPage）是按 moreUrl
    // 用 search() 拉后续页；这里复用同一条路，对每个分区都生效。
    // 注意必须拉第 2 页：第 1 页就是首页那 12 张，去重后没有任何新增，
    // 这正是之前「只有部分分区补齐、下面仍有缺失」的原因。
    final fillers = <Future<List<VideoCard>>>[];
    for (final section in sections) {
      fillers.add(section.videos.length >= minRailItems ? Future<List<VideoCard>>.value(const <VideoCard>[]) : _railExtra(baseUrl, section, minRailItems));
    }

    final banner = document.querySelector('#home-banner-wrapper');
    final bannerImage = document.querySelector('div[style*="aspect-ratio"] img');
    final bannerTitle = banner?.querySelector('h1')?.text.trim();
    final bannerMeta = banner?.querySelector('h4')?.text.trim();
    final bannerCover = _absolute(baseUrl, bannerImage?.attributes['src']);
    final bannerId = RegExp(r'thumbnail/(\d+)').firstMatch(bannerCover)?.group(1) ?? '';
    // 站点的首页横幅只有一条，照搬过来轮播就只有一屏、翻不动。
    // 这里用首页各行的视频补到 5 条：它们本来就是最新上架的那批，
    // 按 id 与封面去重，避免和横幅本身重复。
    final featured = <VideoCard>[];
    if (bannerTitle != null && bannerTitle.isNotEmpty) {
      featured.add(
        VideoCard(
          id: bannerId,
          title: bannerTitle,
          coverUrl: bannerCover,
          artist: bannerMeta?.split('•').first.trim(),
          views: bannerMeta?.split('•').skip(1).firstOrNull?.trim(),
        ),
      );
    }
    for (final section in sections) {
      if (featured.length >= _featuredLimit) break;
      for (final video in section.videos) {
        if (featured.length >= _featuredLimit) break;
        if (video.id.isEmpty) continue;
        if (featured.any((item) => item.id == video.id || (item.coverUrl.isNotEmpty && item.coverUrl == video.coverUrl))) continue;
        featured.add(video);
      }
    }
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
    final document = await _document(searchUri.toString());
    final normalCards = document.querySelectorAll('.content-padding-new div.horizontal-card, .content-padding div.horizontal-card');
    final videoItems = normalCards.isNotEmpty
        ? normalCards.map(_card).where((video) => video.id.isNotEmpty).toList(growable: false)
        : document.querySelectorAll('.home-rows-videos-wrapper').expand((wrapper) => wrapper.children).map(_simplifiedCard)
            .where((video) => video.id.isNotEmpty)
            .toList(growable: false);
    final items = videoItems.isNotEmpty || type != 'artist'
        ? videoItems
        : document.querySelectorAll('.search-artist-card').map((card) {
            final title = card.querySelector('.search-artist-title')?.text.trim() ?? '';
            final href = card.querySelector('a.overlay')?.attributes['href'];
            final artistQuery = Uri.tryParse(href ?? '')?.queryParameters['query'] ?? title;
            return VideoCard(
              id: '',
              title: title,
              coverUrl: _absolute(baseUrl, card.querySelector('img[style*="object-fit"]')?.attributes['src']),
              artist: card.querySelector('.search-artist-count')?.text.trim(),
              uploadTime: artistQuery,
            );
          }).where((artist) => artist.title.isNotEmpty && artist.coverUrl.isNotEmpty).toList(growable: false);
    final (currentPage, totalPages) = _pagination(document, page);
    return SearchResult(items: items, page: currentPage, totalPages: totalPages);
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
    final document = await _document(uri.toString());
    // 用户上传页的卡片不在 `.content-padding*` 里（那一层只有搜索页有），它是
    // `#home-rows-wrapper` 下的一批 `.video-item-container > .horizontal-card`，
    // 所以这里直接按 `div.horizontal-card` 取 —— 这一页本来就只列这位作者的片子。
    final items = document
        .querySelectorAll('div.horizontal-card')
        .map(_card)
        .where((video) => video.id.isNotEmpty)
        .toList(growable: false);
    final (currentPage, totalPages) = _pagination(document, page);
    return UserUploadPage(
      result: SearchResult(items: items, page: currentPage, totalPages: totalPages),
      profile: _authorProfile(baseUrl, document),
    );
  }

  /// 用户上传页顶部的资料栏：头像、名字、`@id`、订阅数/影片数。
  AuthorProfile? _authorProfile(String baseUrl, dom.Document document) {
    final name = document.querySelector('h1.profile-display-name')?.text.trim() ?? '';
    final idText = document.querySelector('.profile-sub-stats-id')?.text ?? '';
    final stats = document.querySelector('.profile-sub-stats-new-line')?.text ?? '';
    final artistId = RegExp(r'\d+').firstMatch(idText)?.group(0) ?? document.querySelector('input[name="subscribe-artist-id"]')?.attributes['value'] ?? '';
    if (name.isEmpty && artistId.isEmpty) return null;
    return AuthorProfile(
      name: name,
      artistId: artistId,
      avatarUrl: _absolute(baseUrl, document.querySelector('.profile-avatar-wrapper img')?.attributes['src']),
      subscriberCount: _statNumber(stats, const ['位訂閱者', '位订阅者', 'subscribers', 'subscriber']),
      videoCount: _statNumber(stats, const ['部影片', 'videos', 'video']),
    );
  }

  /// 从「49,943 位訂閱者 • 42 部影片」这类文案里取数字。
  ///
  /// 站点用千分位逗号，直接 `\d+` 会把 49,943 读成 49 —— 个人页那边原来就是
  /// 这么读的，订阅数一上万就显示错。单位按语言都试一遍，取不到就返回 null。
  int? _statNumber(String text, List<String> units) {
    for (final unit in units) {
      final match = RegExp('([\\d,]+)\\s*$unit').firstMatch(text);
      final value = match == null ? null : int.tryParse(match.group(1)!.replaceAll(',', ''));
      if (value != null) return value;
    }
    return null;
  }

  List<int> _statNumbers(String text) => RegExp(r'[\d,]+')
      .allMatches(text)
      .map((match) => int.tryParse(match.group(0)!.replaceAll(',', '')) ?? 0)
      .toList(growable: false);

  /// 从 `ul.pagination` 解析「当前页 / 总页数」。搜索页与用户上传页用的是
  /// 同一个分页组件，所以两处共用这一份解析。
  (int, int) _pagination(dom.Document document, int fallbackPage) {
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

  Future<PreviewFeed> previews(String baseUrl, String month) async {
    final document = await _document('$baseUrl/previews/$month');
    final header = document.querySelector('.preview-top-content');
    final rows = document.querySelectorAll('.content-padding > div.row[id]');
    final items = rows.map((row) {
      final content = row.querySelector('.preview-info-content-padding');
      return PreviewItem(
        id: row.id,
        title: row.querySelector('h4, h3')?.text.trim() ?? '',
        coverUrl: _absolute(baseUrl, row.querySelector('.preview-info-cover > img')?.attributes['src']),
        videoTitle: content?.querySelector('h4')?.text.trim(),
        brand: content?.querySelector('h5 a')?.text.trim(),
        releaseDate: content?.querySelectorAll('h5').skip(1).firstOrNull?.text.trim(),
        description: content?.querySelector('h5.caption')?.text.trim(),
        tags: content?.querySelectorAll('.single-video-tag > a').map((tag) => tag.text.trim()).where((tag) => tag.isNotEmpty).toList() ?? const [],
        previewImages: content?.querySelectorAll('img.preview-image-modal-trigger').map((image) => _absolute(baseUrl, image.attributes['src'])).where((url) => url.isNotEmpty).toList() ?? const [],
      );
    }).where((item) => item.title.isNotEmpty && item.coverUrl.isNotEmpty).toList(growable: false);
    return PreviewFeed(
      title: header?.querySelector('h1')?.text.trim() ?? '$month previews',
      description: header?.querySelector('p')?.text.trim() ?? '',
      coverUrl: _absolute(baseUrl, document.querySelector('#player-div-wrapper > img')?.attributes['src']),
      items: items,
    );
  }

  Future<VideoDetail> video(String baseUrl, String id) async {
    final document = await _document('$baseUrl/watch?v=$id', referer: '$baseUrl/');
    final player = document.querySelector('video#player');
    final sources = (player == null ? const <dom.Element>[] : player.querySelectorAll('source'))
        .map((source) => VideoSource(
               quality: source.attributes['size'] ?? 'Default',
              url: _absolute(baseUrl, source.attributes['src']),
              type: source.attributes['type'],
            ))
        .where((source) => source.url.isNotEmpty)
        .toList();
    if (sources.isEmpty) sources.addAll(_embeddedSources(baseUrl, document, player));
    final title = (document.querySelector('meta[property="og:title"]')?.attributes['content'] ?? document.querySelector('title')?.text ?? '').trim();
    final finalTitle = title.contains('- Hanime1.me') || title.contains('- H\u52d5\u6f2b/\u88cf\u756a') ? title.split(' - ').first.trim() : title;
    final cover = _absolute(baseUrl, player?.attributes['poster'] ?? document.querySelector('meta[property="og:image"]')?.attributes['content']);
    final duration = _formatDuration(int.tryParse(document.querySelector('meta[property="og:video:duration"]')?.attributes['content'] ?? ''));
    final downloadUrl = _absolute(baseUrl, document.querySelector('#downloadBtn')?.attributes['href']);
    final descriptionPanel = document.querySelector('div.video-description-panel');
    final uploaderRow = descriptionPanel?.children.where((element) => (element.attributes['style'] ?? '').contains('display: flex')).firstOrNull;
    final uploader = uploaderRow?.querySelector('a[href*="/user/"] span')?.text.trim();
    final uploaderAvatarUrl = _absolute(baseUrl, uploaderRow?.querySelector('img')?.attributes['src']);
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
          return VideoTag(name: name, count: count == null ? null : int.parse(count), href: href);
        })
        .where((tag) => tag.name.isNotEmpty)
        .fold<List<VideoTag>>([], (list, tag) => list.any((item) => item.name == tag.name) ? list : [...list, tag]);
    final detail = descriptionPanel;
    final artistAnchor = document.querySelector('#video-user-avatar + img') ?? document.querySelector('#video-user-avatar') ?? detail?.querySelector('a[href*="/user/"] img');
    final artistName = document.querySelector('#video-artist-name')?.text.trim() ?? detail?.querySelector('a[href*="/user/"]')?.nextElementSibling?.querySelector('span')?.text.trim();
    final artistArea = document.querySelector('#video-artist-name')?.parent;
    final genreAnchor = artistArea?.querySelector('a[href*="genre"]') ?? document.querySelector('.video-description-panel a[href*="genre"], .video-details a[href*="genre"], #video-detail a[href*="genre"]');
    final genre = genreAnchor?.text.trim();
    final artistId = document.querySelector('#video-subscribe-form input[name="subscribe-artist-id"]')?.attributes['value'];
    final subscriptionUserId = document.querySelector('#video-subscribe-form input[name="subscribe-user-id"]')?.attributes['value'];
    final currentUserId = document.querySelector('input[name="like-user-id"]')?.attributes['value'];
    final csrfToken = document.querySelector('meta[name="csrf-token"]')?.attributes['content'] ?? document.querySelector('input[name="_token"]')?.attributes['value'];
    final artistAvatarUrl = _absolute(baseUrl, artistAnchor?.attributes['src']);
    final viewsLine = detail?.querySelector('div.hidden-xs')?.text.trim() ?? '';
    final views = _extractViews(viewsLine);
    final uploadDate = _extractDate(viewsLine);
    final commentCountText = document.querySelector('#tab-comments-count')?.text.replaceAll(RegExp(r'\D'), '') ?? '';
    final commentCount = int.tryParse(commentCountText);
    final playlistRaw = document.querySelectorAll('#playlist-scroll .playlist-hover-wrap').map(_card).where((video) => video.id.isNotEmpty).fold<List<VideoCard>>([], _addUniqueCard);
    // 站内集数命名不规范、列表顺序常常是倒的；用标题里的真实集数（「第N話/集」或末尾数字）升序，
    // 让位置编号 01/02… 与真实集数对齐。
    int epOrder(String t) {
      final cn = RegExp(r'第\s*(\d+)\s*[话話集回]').firstMatch(t);
      if (cn != null) return int.parse(cn.group(1)!);
      final tail = RegExp(r'(\d+)\s*$').firstMatch(t.trim());
      if (tail != null) return int.parse(tail.group(1)!);
      return 1 << 30;
    }
    final playlist = List<VideoCard>.of(playlistRaw)
      ..sort((a, b) => epOrder(a.title).compareTo(epOrder(b.title)));
    final rating = playlist.where((video) => video.id == id).firstOrNull?.rating;
    return VideoDetail(
      id: id,
       title: finalTitle.isEmpty ? 'Untitled' : finalTitle,
      coverUrl: cover,
      duration: duration,
      artist: artistName?.isEmpty == true ? null : artistName,
      artistId: artistId?.isEmpty == true ? null : artistId,
      artistAvatarUrl: artistAvatarUrl,
       uploader: uploader?.isEmpty == true ? null : uploader,
      uploaderAvatarUrl: uploaderAvatarUrl,
       genre: genre?.isEmpty == true ? null : genre,
       views: views,
       rating: rating,
       uploadDate: uploadDate,
       captionTitle: captionTitle,
       description: (description ?? '').isEmpty ? null : description,
      downloadUrl: downloadUrl,
      csrfToken: csrfToken,
      currentUserId: currentUserId,
      subscriptionUserId: subscriptionUserId,
      commentCount: commentCount,
      tags: tags,
      sources: sources,
        playlist: playlist,
        related: document
            .querySelectorAll('#related-tabcontent .horizontal-card, #related-tabcontent .related-video-margin-bottom')
            .map((element) => element.classes.contains('related-video-margin-bottom') ? _simplifiedCard(element.parent ?? element) : _card(element))
            .where((video) => video.id.isNotEmpty)
            .fold<List<VideoCard>>([], _addUniqueCard),
      );
  }

  Future<Account> account(String baseUrl) async {
    // 不再 `skipCache: true`：首页首屏刚把同一份 HTML 拉过（[home]），
    // 这里再强制重拉一次要 3.4 秒，而两次要的是同一页。30 秒的页面缓存
    // 足够新，登录态变化后账号控制器会自己再刷一次。
    final home = await _document('$baseUrl/', referer: '$baseUrl/');
    final profile = home.querySelector('#user-modal-trigger');
    final id = RegExp(r'/user/(\d+)').firstMatch(profile?.attributes['href'] ?? '')?.group(1) ??
        RegExp(r'\d+').firstMatch(home.querySelector('.profile-sub-stats-id')?.text ?? '')?.group(0);
    if (id == null) {
      // Cloudflare 拦截或未登录时，首页拿不到 `#user-modal-trigger`。
      // 这里返回「只有 cookie、没有资料」的账号，让上层按未登录处理 ——
      // 抛异常会变成未捕获异常（日志里的 `Bad state: Account profile is
      // unavailable`），严重时把整棵树打成白屏。
      return Account(cookie: _cookie ?? '');
    }
    final document = await _document('$baseUrl/user/$id/edit', referer: '$baseUrl/', skipCache: true);
    // 订阅者/影片数只在个人编辑页上（首页的 user-modal 里没有这两个元素）。
    // 原来在 home 上取 `.profile-sub-stats-new-line`，恒为空 → 副标题永远显示
    // 「0 位订阅者 · 0 部影片」。
    final stats = document.querySelector('.profile-sub-stats-new-line')?.text ?? '';
    final numbers = _statNumbers(stats);
    // 站点改版会换容器名，这里按可能性从具体到宽泛依次兜底；
    // 都取不到时宁可留空（界面显示人形占位），也不要拼出一个 404 的地址。
    final avatar = document.querySelector('img#playlist-avatar') ??
        home.querySelector('#user-modal-dp-wrapper img') ??
        home.querySelector('.profile-avatar-wrapper img') ??
        home.querySelector('.user-avatar img') ??
        home.querySelector('img[alt*="avatar" i]') ??
        home.querySelector('img[src*="/avatar"]');
    return Account(
      cookie: _cookie ?? '',
      id: id,
      name: document.querySelector('input[name="name"]')?.attributes['value']?.trim() ?? home.querySelector('#user-modal-name, .profile-display-name')?.text.trim(),
      email: document.querySelector('input[name="email"]')?.attributes['value']?.trim(),
      avatarUrl: _absolute(baseUrl, avatar?.attributes['src']),
      csrfToken: document.querySelector('meta[name="csrf-token"]')?.attributes['content'] ?? document.querySelector('input[name="_token"]')?.attributes['value'],
      joinedLabel: home.querySelector('#user-modal-created')?.text.trim(),
      subscriberCount: numbers.isEmpty ? null : numbers.first,
      videoCount: numbers.length < 2 ? null : numbers[1],
    );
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
    // 四个页面**各自独立失败**，不再用 `Future.wait` 一起抛。
    //
    // 原来的写法下，任一请求超时（站点把 .com 301 到 .me，每个请求都多一跳，再叠加
    // 代理，首字节本来就在 500ms 量级）就会让整页「我的」报错 —— 实测日志里出现过
    // `HttpException: 信号灯超时时间已到, uri = .../user/605056/likes`，而其余三个页面
    // 明明都拿到了。现在改成：哪个失败就那个分区空着，别的照常显示。
    final pages = await Future.wait([
      _documentOrNull('$baseUrl/user/$userId/saves', skipCache: true),
      _documentOrNull('$baseUrl/user/$userId/likes', skipCache: true),
      _documentOrNull('$baseUrl/user/$userId/playlists', skipCache: true),
      _documentOrNull('$baseUrl/user/$userId/histories?sort=latest&page=1', skipCache: true),
    ]);
    final subscriptionPage = await _documentOrNull('$baseUrl/subscriptions?page=1', skipCache: true);
    final subscriptionArtists = _subscriptionArtists(baseUrl, subscriptionPage);
    final subscriptionPages = _pageCount(subscriptionPage);
    final subscriptionVideos = <FollowingVideo>[
      ..._subscriptionVideosOrEmpty(baseUrl, subscriptionPage),
      for (final page in await Future.wait([
        for (var number = 2; number <= subscriptionPages; number++) _documentOrNull('$baseUrl/subscriptions?page=$number', skipCache: true),
      ]))
        ..._subscriptionVideosOrEmpty(baseUrl, page),
    ];
    final playlistPage = pages[2];
    final playlists = playlistPage == null ? const <Playlist>[] : playlistPage.querySelectorAll('.user-tab-item-wrapper, .playlist-item-wrapper, .playlist-card').map((element) {
      final href = element.querySelector('a.video-link, a[href*="playlist?list="]')?.attributes['href'] ?? '';
      return Playlist(id: Uri.tryParse(href)?.queryParameters['list'] ?? RegExp(r'[?&]list=([^&]+)').firstMatch(href)?.group(1) ?? '', title: element.querySelector('.title, .playlist-title')?.text.trim() ?? '', count: int.tryParse(RegExp(r'\d+').firstMatch(element.querySelector('.stat-item, .playlist-count')?.text ?? '')?.group(0) ?? '') ?? 0, coverUrl: _absolute(baseUrl, element.querySelector('img.main-thumb, img')?.attributes['src']));
    }).where((item) => item.id.isNotEmpty && item.title.isNotEmpty).toList(growable: false);
    // 哪个页面没取到就记进 failed：调用方据此跳过覆盖，不会把本地数据清成空。
    //
    // 「没取到」不只是抛异常这一种：站点被 Cloudflare 拦下时 403 会走 WebView 代取，
    // 代取到的若是错误页 / 登录页，`_documentOrNull` 不抛异常，但解析出 0 张卡片 ——
    // 于是 failed 里没有它，cacheRemote 判定「拉到了，是空的」，把本地收藏整体清掉
    // （实测 60 条收藏就是这样归零的）。所以这里再按页面结构判一次：
    // 真正的清单页即使为空也带分页或页头标记，没有这些标记就当没取到。
    bool isListPage(dom.Document? page) =>
        page != null &&
        (page.querySelector('div[class^="user-tab-item-wrapper"]') != null ||
            page.querySelector('.pagination, .page-item, [class*="pagination"]') != null ||
            page.querySelector('#user-tab, .user-tab, [class*="user-tab"]') != null);
    final failed = <String>{
      if (!isListPage(pages[0])) 'watchLater',
      if (!isListPage(pages[1])) 'favorites',
      if (!isListPage(pages[2])) 'playlists',
      if (!isListPage(pages[3])) 'history',
      // 订阅页有它自己的结构标记（.subscriptions-nav），不能套清单页那套。
      if (subscriptionPage == null || subscriptionPage.querySelector('.subscriptions-nav, .subscriptions-artist-card') == null) 'artists',
    };
    return RemoteLibrary(watchLater: _libraryVideosOrEmpty(baseUrl, pages[0]), favorites: _libraryVideosOrEmpty(baseUrl, pages[1]), playlists: playlists, subscriptionArtists: subscriptionArtists, subscriptions: subscriptionVideos, history: _libraryVideosOrEmpty(baseUrl, pages[3]), failed: failed, csrfToken: [playlistPage, pages[0], pages[1], pages[3]].whereType<dom.Document>().map((page) => page.querySelector('meta[name="csrf-token"]')?.attributes['content'] ?? page.querySelector('input[name="_token"]')?.attributes['value']).whereType<String>().firstOrNull);
  }

  Future<void> saveToPlaylist(String baseUrl, String token, String listId, String videoId, bool checked) => _form('$baseUrl/save', {'_token': token, 'input_id': listId, 'video_id': videoId, 'is_checked': '$checked', 'user_id': ''}, token);
  Future<void> setSubscription(String baseUrl, String token, String userId, String artistId, bool enabled) => _form('$baseUrl/subscribe', {'_token': token, 'subscribe-user-id': userId, 'subscribe-artist-id': artistId, 'subscribe-status': enabled ? '' : '1'}, token);
  Future<void> createPlaylist(String baseUrl, String token, String videoId, String title, String description) => _form('$baseUrl/createPlaylist', {'_token': token, 'create-playlist-video-id': videoId, 'playlist-title': title, 'playlist-description': description}, token);
  Future<void> setFavorite(String baseUrl, String token, String userId, String videoId, bool enabled) => _form('$baseUrl/like', {'like-foreign-id': videoId, 'like-status': enabled ? '' : '1', '_token': token, 'like-user-id': userId, 'like-is-positive': '1'}, token);
  Future<PlaylistDetail> playlist(String baseUrl, String playlistId, String sort) async {
    final document = await _document('$baseUrl/playlist?list=$playlistId&sort=$sort&page=1', skipCache: true);
    final count = int.tryParse(document.querySelector('#sidebar-video-count')?.text.trim() ?? '');
    final views = int.tryParse(RegExp(r'(?:觀看次數|观看次数)\s*[:：]\s*(\d+)').firstMatch(document.querySelector('.playlist-stats')?.text ?? '')?.group(1) ?? '');
    final playlist = Playlist(id: playlistId, title: document.querySelector('.playlist-title')?.text.trim() ?? '', count: count ?? 0, coverUrl: _absolute(baseUrl, document.querySelector('.playlist-main-thumbnail')?.attributes['src']));
    return PlaylistDetail(playlist: playlist, author: document.querySelector('.playlist-author-info a')?.text.trim(), description: document.querySelector('.playlist-description')?.text.trim(), viewCount: views, videos: _playlistVideos(baseUrl, document));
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

  Future<CommentPage> comments(String baseUrl, String videoId, {String type = 'video'}) async {
    final base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    final response = await _http.get(Uri.parse('$base/loadComment').replace(queryParameters: {'type': type, 'id': videoId}).toString());
    if (cloudflareError(response.statusCode, response.headers, response.body, '$base/watch?v=$videoId') case final error?) throw error;
    if (response.statusCode >= 400) {
       throw DioException(requestOptions: RequestOptions(path: '$base/loadComment'), message: 'Comment request failed: HTTP ${response.statusCode}');
    }
    var body = response.body;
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

    for (var index = 0; index < children.length; index += 4) {
      final group = children.skip(index).take(4).toList();
      if (group.isEmpty) continue;
      final wrapper = dom.Element.tag('div')
        ..nodes.addAll(group.map((element) => element.clone(true)));
      final fields = wrapper.querySelectorAll('.comment-index-text');
      if (fields.length < 2) continue;

      final username = fields.first.querySelector('a')?.text.trim() ?? '';
      final content = fields[1].text.trim();
      if (username.isEmpty || content.isEmpty) continue;

      final avatarUrl = _absolute(base, wrapper.querySelector('img')?.attributes['src']);
      final timeAgo = fields.first.querySelector('span')?.text.trim();
      final likes = wrapper.querySelectorAll('#comment-like-form-wrapper span[style]');
      final replyWrapper = wrapper.querySelector('div[id^="reply-section-wrapper"]');
      final replyButtonText = wrapper.querySelectorAll('div.load-replies-btn').map((item) => item.text).join(' ');
      final replyCount = int.tryParse(RegExp(r'\d+').firstMatch(replyButtonText)?.group(0) ?? '');

      comments.add(Comment(
        id: replyWrapper?.id.split('-').last ?? '${username}_${_javaStringHash(content)}',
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
      ));
    }
    return CommentPage(comments: comments, csrfToken: csrfToken, currentUserId: currentUserId);
  }

  Future<CommentPage> replies(String baseUrl, String commentId) async {
    final response = await _http.get(Uri.parse('$baseUrl/loadReplies').replace(queryParameters: {'id': commentId}).toString());
    if (cloudflareError(response.statusCode, response.headers, response.body, '$baseUrl/loadReplies') case final error?) throw error;
    final decoded = jsonDecode(response.body) as Map;
    final document = html_parser.parse(decoded['replies'] as String? ?? '');
    final root = document.querySelector('div[id^="reply-start"]');
    final comments = <Comment>[];
    final children = root?.children ?? const <dom.Element>[];
    for (var index = 0; index + 1 < children.length; index += 2) {
      final body = children[index];
      final post = children[index + 1];
      final fields = body.querySelectorAll('.comment-index-text');
      if (fields.length < 2) continue;
      comments.add(Comment(id: '', username: fields.first.querySelector('a')?.text.trim() ?? '', content: fields[1].text.trim(), avatarUrl: _absolute(baseUrl, body.querySelector('img')?.attributes['src']), timeAgo: fields.first.querySelector('span')?.text.trim(), likeCount: post.querySelectorAll('span[style]').skip(1).firstOrNull?.text.trim(), foreignId: post.querySelector('#foreign_id')?.attributes['value'], likeUserId: post.querySelector('input[name="comment-like-user-id"]')?.attributes['value'], likesCount: int.tryParse(post.querySelector('input[name="comment-likes-count"]')?.attributes['value'] ?? ''), likesSum: int.tryParse(post.querySelector('input[name="comment-likes-sum"]')?.attributes['value'] ?? ''), liked: post.querySelector('input[name="like-comment-status"]')?.attributes['value'] == '1', disliked: post.querySelector('input[name="unlike-comment-status"]')?.attributes['value'] == '1', reportableId: body.querySelector('span.report-btn')?.attributes['data-reportable-id'], reportableType: body.querySelector('span.report-btn')?.attributes['data-reportable-type']));
    }
    return CommentPage(comments: comments);
  }

  Future<void> postComment(String baseUrl, String token, String userId, String type, String targetId, String text) => _form('$baseUrl/createComment', {'_token': token, 'comment-user-id': userId, 'comment-type': type, 'comment-foreign-id': targetId, 'comment-text': text, 'comment-count': '1', 'comment-is-political': '0'}, token);
  Future<void> replyComment(String baseUrl, String token, String commentId, String text) => _form('$baseUrl/replyComment', {'_token': token, 'reply-comment-id': commentId, 'reply-comment-text': text}, token);
  Future<void> voteComment(String baseUrl, String token, Comment comment, bool positive) => _form('$baseUrl/commentLike', {'_token': token, 'foreign_type': comment.id.isEmpty ? 'reply' : 'comment', 'foreign_id': comment.foreignId ?? '', 'is_positive': positive ? '1' : '0', 'comment-like-user-id': comment.likeUserId ?? '', 'comment-likes-count': '${comment.likesCount ?? 0}', 'comment-likes-sum': '${comment.likesSum ?? 0}', 'like-comment-status': comment.liked ? '1' : '0', 'unlike-comment-status': comment.disliked ? '1' : '0'}, token);
  Future<void> reportComment(String baseUrl, String token, String userId, Comment comment, String reason) => _form('$baseUrl/user/$userId/report', {'redirect-url': '', 'reportable-id': comment.reportableId ?? comment.foreignId ?? '', 'reportable-type': comment.reportableType ?? (comment.id.isEmpty ? 'reply' : 'comment'), 'reason': reason}, token);

  /// 与 [_document] 同，但**取不到就返回 null 而不是抛异常**。
  ///
  /// 给 [library] 这类「多分区拼一页」的场景用：站点把 `hanime1.com` 301 到
  /// `hanime1.me`，每个请求都要多一跳，再叠加代理，首字节本来就在 500ms 量级 ——
  /// 四个并发请求里偶尔有一个超时是常态。整页因此报错太脆，哪个分区失败就让它空着。
  Future<dom.Document?> _documentOrNull(String url, {String? referer, bool skipCache = false}) async {
    try {
      return await _document(url, referer: referer, skipCache: skipCache);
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

  /// 页面级短缓存。
  ///
  /// 同一个 URL 在一次启动里会被多处各要一次：首页 `/` 会同时被首页首屏、
  /// 账号资料（从首页 HTML 里取用户 id）、搜索页取分类各拉一遍，实测冷启动
  /// 完整拉了 4 次；详情页 `/watch?v=` 也会被预热和卡片补元数据各拉一次。
  /// 每次都是 1.3–1.5 秒的完整往返，而这几次要的是同一份 HTML。
  ///
  /// 有效期取得很短（[docCacheTtl]）：这些页面的内容本来就变得快，
  /// 长缓存会让「刚发的评论没出现」这类问题变得难解释。
  static const Duration docCacheTtl = Duration(seconds: 30);
  static const int _docCacheLimit = 64;
  final _docCache = <String, ({dom.Document doc, DateTime at})>{};

  /// 详情页请求的并发上限。
  ///
  /// 详情页（`/watch?v=`）是几百 KB 的完整 HTML，实测单次要 1.3–8.9 秒。
  /// 首页和分类页会一次性触发好几个（Hero 海报、卡片补元数据），它们并发跑起来
  /// 会把代理带宽吃干，于是用户点开的**分类页**请求只能排在后面 —— 日志里
  /// `[search]` 2.1 秒的同时，旁边挂着三个 3.5–8.9 秒的 `[video]`。
  ///
  /// 这里把详情页限制成一次两个：单个更快（带宽集中），分类页和首页不被挤。
  static const int heavyRequestConcurrency = 2;
  int _heavyActive = 0;
  final _heavyWaiting = <Completer<void>>[];

  bool _isHeavy(String url) => url.contains('/watch?');

  Future<dom.Document> _document(String url, {String? referer, bool skipCache = false}) async {
    if (!_isHeavy(url)) return _documentCached(url, referer: referer, skipCache: skipCache);
    // 详情页：先排队拿一个名额，跑完再还回去。
    if (_heavyActive >= heavyRequestConcurrency) {
      final waiter = Completer<void>();
      _heavyWaiting.add(waiter);
      await waiter.future;
    }
    _heavyActive++;
    try {
      return await _documentCached(url, referer: referer, skipCache: skipCache);
    } finally {
      _heavyActive--;
      if (_heavyWaiting.isNotEmpty) _heavyWaiting.removeAt(0).complete();
    }
  }

  Future<dom.Document> _documentCached(String url, {String? referer, bool skipCache = false}) async {
    if (!skipCache) {
      final hit = _docCache[url];
      if (hit != null && DateTime.now().difference(hit.at) < docCacheTtl) {
        AppLogger.instance.info('cache $url', tag: 'doc');
        return hit.doc;
      }
    }
    final doc = await _documentUncached(url, referer: referer);
    if (!skipCache) {
      _docCache[url] = (doc: doc, at: DateTime.now());
      if (_docCache.length > _docCacheLimit) _docCache.remove(_docCache.keys.first);
    }
    return doc;
  }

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
      if (name.startsWith('_document') || name == '_callerTag' || name == 'current') continue;
      return name;
    }
    return 'unknown';
  }

  Future<dom.Document> _documentUncached(String url, {String? referer}) async {
    final watch = Stopwatch()..start();
    final caller = _callerTag();
    final origin = Uri.parse(url).origin;
    final knownBlocked = _dartBlockedOrigins.contains(origin);
    if (!knownBlocked) {
      final response = await _http.get(url, headers: referer == null ? null : {'Referer': referer});
      final dartMs = watch.elapsedMilliseconds;
      if (cloudflareError(response.statusCode, response.headers, response.body, url) case final error?) {
        _dartBlockedOrigins.add(origin);
        // 与 JavApi 共用已有的无头 WebView：真实 Chromium 的 TLS 指纹能通过，
        // 也避免把「无需交互的指纹拦截」误当成必须手动完成的验证。
        final webWatch = Stopwatch()..start();
        final html = await _webView?.html(url);
        AppLogger.instance.info('dart=${dartMs}ms 403 → webview=${webWatch.elapsedMilliseconds}ms $url', tag: 'doc');
        if (html != null && html.isNotEmpty && !WebViewPageFetcher.isChallengeBody(html)) {
          return html_parser.parse(html);
        }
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
      if (resolvedOrigin != null && resolvedOrigin != requestedOrigin) _resolvedOrigins[requestedOrigin] = resolvedOrigin;
      return html_parser.parse(response.body);
    }
    // 已知该站点 Dart 请求必被拦：直接代取，省掉那一趟必然失败的往返。
    final webWatch = Stopwatch()..start();
    final html = await _webView?.html(url);
    AppLogger.instance.info('webview(direct)=${webWatch.elapsedMilliseconds}ms $url', tag: 'doc');
    if (html == null || html.isEmpty || WebViewPageFetcher.isChallengeBody(html)) {
      throw CloudflareChallengeException(url);
    }
    return html_parser.parse(html);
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

  /// 与 [_libraryVideos] 同，但页面没取到时返回空列表（见 [library] 的容错说明）。
  List<FollowingVideo> _libraryVideosOrEmpty(String baseUrl, dom.Document? document) =>
      document == null ? const [] : _libraryVideos(baseUrl, document);

  List<FollowingVideo> _libraryVideos(String baseUrl, dom.Document document) => document.querySelectorAll('div[class^="user-tab-item-wrapper"]').map((card) {
        final link = card.querySelector('a')?.attributes['href'] ?? '';
        final image = card.querySelector('img');
        return FollowingVideo(videoCode: Uri.tryParse(link)?.queryParameters['v'] ?? '', title: card.querySelector('.title, .video-title')?.text.trim() ?? image?.attributes['alt']?.trim() ?? '', coverUrl: _absolute(baseUrl, image?.attributes['src']), artistName: card.querySelector('.subtitle a, .meta-author a')?.text.trim(), duration: card.querySelector('.duration')?.text.trim(), views: _statText(card.querySelectorAll('.stats-container .stat-item').skip(1).firstOrNull), rating: _statText(card.querySelector('.stats-container .stat-item')), uploadTime: card.querySelector('.meta-stats span')?.text.trim(), addedAt: 0, playlistItemId: null);
      }).where((video) => video.videoCode.isNotEmpty && video.title.isNotEmpty).toList(growable: false);

  List<FollowingVideo> _playlistVideos(String baseUrl, dom.Document document) => document.querySelectorAll('.playlist-video-list > div.user-tab-item-wrapper').map((card) {
        final link = card.querySelector('a[href*="watch"]')?.attributes['href'] ?? card.querySelector('[data-href]')?.attributes['data-href'] ?? '';
        final image = card.querySelector('img.main-thumb');
        return FollowingVideo(videoCode: Uri.tryParse(link)?.queryParameters['v'] ?? '', title: card.querySelector('.video-title')?.text.trim() ?? '', coverUrl: _absolute(baseUrl, image?.attributes['src']), artistName: card.querySelector('.meta-author a')?.text.trim(), duration: card.querySelector('.duration')?.text.trim(), views: _statText(card.querySelectorAll('.stats-container .stat-item').skip(1).firstOrNull), rating: _statText(card.querySelector('.stats-container .stat-item')), uploadTime: card.querySelector('.meta-stats span')?.text.trim(), addedAt: 0, playlistItemId: RegExp(r'playlist-item-(\d+)').firstMatch(card.id)?.group(1));
      }).where((video) => video.videoCode.isNotEmpty && video.title.isNotEmpty).toList(growable: false);

  List<SubscribedArtist> _subscriptionArtists(String baseUrl, dom.Document? document) => document == null ? const [] : document.querySelectorAll('.subscriptions-nav .subscriptions-artist-card').map((card) {
        final images = card.querySelectorAll('img');
        final name = card.querySelector('.card-mobile-title')?.text.trim() ?? '';
        return SubscribedArtist(id: name, name: name, avatarUrl: _absolute(baseUrl, images.length > 1 ? images[1].attributes['src'] : images.firstOrNull?.attributes['src']), addedAt: 0);
      }).where((artist) => artist.name.isNotEmpty).toList(growable: false);

  List<FollowingVideo> _subscriptionVideosOrEmpty(String baseUrl, dom.Document? document) =>
      document == null ? const [] : _subscriptionVideos(baseUrl, document);

  List<FollowingVideo> _subscriptionVideos(String baseUrl, dom.Document document) => document.querySelectorAll('.content-padding-new div[class^="video-item-container"]').map((card) {
        final link = card.querySelector('a[class^="video-link"]')?.attributes['href'] ?? '';
        final image = card.querySelector('img[class^="main-thumb"]');
        return FollowingVideo(videoCode: Uri.tryParse(link)?.queryParameters['v'] ?? '', title: card.attributes['title']?.trim() ?? '', coverUrl: _absolute(baseUrl, image?.attributes['src']), artistName: card.querySelector('.subtitle a')?.text.trim(), duration: card.querySelector('.duration')?.text.trim(), views: _statText(card.querySelectorAll('.stats-container .stat-item').skip(1).firstOrNull), rating: _statText(card.querySelector('.stats-container .stat-item')), uploadTime: card.querySelector('.meta-stats span')?.text.trim(), addedAt: 0);
      }).where((video) => video.videoCode.isNotEmpty && video.title.isNotEmpty).toList(growable: false);

  int _pageCount(dom.Document? document) => document == null ? 1 : document.querySelectorAll('ul.pagination a.page-link[href]').map((link) => int.tryParse(Uri.tryParse(link.attributes['href'] ?? '')?.queryParameters['page'] ?? '') ?? 1).fold(1, (count, page) => page > count ? page : count);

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

  VideoCard _card(dom.Element element) {
    final dataHref = element.attributes['data-href'] ?? '';
    final link = element.querySelector('a.video-link[href*="watch"], a[href*="watch?v="]');
    final href = link?.attributes['href'] ?? dataHref;
    final id = Uri.tryParse(href)?.queryParameters['v'] ?? '';
    final image = element.querySelector('img.main-thumb, img');
    final rating = _statText(element.querySelector('.stats-container .stat-item'));
    final views = element.querySelectorAll('.stats-container .stat-item').length > 1
        ? _statText(element.querySelectorAll('.stats-container .stat-item')[1])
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
    return VideoCard(
      id: id,
      title: title,
      coverUrl: image?.attributes['src'] ?? '',
      duration: duration,
      views: views,
      rating: rating,
      artist: artistNode?.text.trim(),
      uploadTime:
          element.querySelector('.meta-stats span')?.text.trim() ??
              subtitleTime,
      tags: tags,
    );
  }

  String? _statText(dom.Element? element) {
    if (element == null) return null;
    final text = element.nodes.whereType<dom.Text>().map((node) => node.text.trim()).join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    return text.isEmpty ? element.text.trim() : text;
  }

  List<VideoCard> _addUniqueCard(List<VideoCard> cards, VideoCard video) => cards.any((item) => item.id == video.id) ? cards : [...cards, video];

  VideoCard _simplifiedCard(dom.Element element) {
    final href = element.attributes['href'] ?? element.attributes['data-href'] ?? element.querySelector('a')?.attributes['href'] ?? element.parent?.attributes['href'] ?? element.parent?.attributes['data-href'] ?? '';
    final id = Uri.tryParse(href)?.queryParameters['v'] ?? element.attributes['data-id'] ?? element.querySelector('[data-id]')?.attributes['data-id'] ?? '';
    final image = element.querySelector('img');
    return VideoCard(
      id: id,
      title: element.querySelector('.home-rows-videos-title, .owl-home-rows-title')?.text.trim() ?? element.parent?.querySelector('.home-rows-videos-title, .owl-home-rows-title')?.text.trim() ?? image?.attributes['alt']?.trim() ?? '',
      coverUrl: image?.attributes['src'] ?? '',
    );
  }

  /// 部分镜像站（如 javchu）不再输出 `<source>`，播放地址改放在 `<link rel="preload" as="video">`
  /// 或内联脚本（`const source = '...'`）里，只有在取不到 `<source>` 时才做这里的兜底解析。
  List<VideoSource> _embeddedSources(String baseUrl, dom.Document document, dom.Element? player) {
    final direct = <String?>[
      player?.attributes['src'],
      document.querySelector('link[rel="preload"][as="video"]')?.attributes['href'],
    ];
    for (final candidate in direct) {
      final url = _playableUrl(baseUrl, candidate);
      if (url != null) return [VideoSource(quality: 'Default', url: url, type: _sourceType(url))];
    }
    final scripts = document.querySelectorAll('script').map((script) => script.text).join('\n');
    for (final pattern in _sourcePatterns) {
      final match = RegExp(pattern, caseSensitive: false).firstMatch(scripts);
      final value = match == null ? null : (match.groupCount >= 1 ? match.group(1) : match.group(0));
      if (value != null && !_isStreamLike(value)) continue;
      final url = _playableUrl(baseUrl, value);
      if (url != null) return [VideoSource(quality: 'Default', url: url, type: _sourceType(url))];
    }
    final url = _playableUrl(baseUrl, _streamPattern.firstMatch(document.documentElement?.outerHtml ?? '')?.group(0));
    return url == null ? const <VideoSource>[] : [VideoSource(quality: 'Default', url: url, type: _sourceType(url))];
  }

  /// 依次尝试：命名为 source 的变量、带媒体扩展名的键值对、脚本里任意 HLS/MP4 地址。
  static const _sourcePatterns = <String>[
    r'''(?:const|let|var)\s*[\w$]*source[\w$]*\s*=\s*["']([^"']+)["']''',
    r'''["']?(?:file|source|src|url|hls|hlsUrl|sourceUrl)["']?\s*[:=]\s*["']([^"']+\.(?:m3u8|mp4)[^"']*)["']''',
    r'''https?://[^\s"'<>\\]+\.(?:m3u8|mp4)[^\s"'<>\\]*''',
  ];

  static final _streamPattern = RegExp(r'''https?://[^\s"'<>\\]+\.(?:m3u8|mp4)[^\s"'<>\\]*''', caseSensitive: false);

  bool _isStreamLike(String value) => value.startsWith('http://') || value.startsWith('https://') || value.startsWith('//') || _streamPattern.hasMatch(value);

  String? _playableUrl(String baseUrl, String? path) {
    final value = path?.trim() ?? '';
    if (value.isEmpty || value.startsWith('blob:') || value.startsWith('data:')) return null;
    final url = _absolute(baseUrl, value);
    return url.isEmpty ? null : url;
  }

  String? _sourceType(String url) => url.contains('.m3u8') ? 'application/x-mpegURL' : null;

  String _absolute(String baseUrl, String? path) {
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

  String? _extractViews(String text) {
    final match = RegExp(r'(?:观看次数|觀看次數)\s*[:：]?\s*([^\s&]+(?:次)?)').firstMatch(text);
    return match?.group(1)?.trim();
  }

  String? _extractDate(String text) {
    final match = RegExp(r'(\d{4}-\d{2}-\d{2})').firstMatch(text);
    return match?.group(1);
  }

  String? _formatDuration(int? seconds) {
    if (seconds == null || seconds <= 0) return null;
    final duration = Duration(seconds: seconds);
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final remainingSeconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    return duration.inHours > 0 ? '${duration.inHours}:$minutes:$remainingSeconds' : '$minutes:$remainingSeconds';
  }

  int _javaStringHash(String text) {
    var hash = 0;
    for (final codeUnit in text.codeUnits) {
      hash = (31 * hash + codeUnit) & 0xffffffff;
    }
    return hash >= 0x80000000 ? hash - 0x100000000 : hash;
  }
}
