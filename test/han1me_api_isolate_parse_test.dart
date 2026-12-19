import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_api.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_http_client.dart';

/// 假 HTTP 客户端：按调用预设返回指定 HTML，避免触碰真实网络。
class _StubHttpClient extends Han1meHttpClient {
  _StubHttpClient(this._responder);

  final String Function(String url) _responder;

  @override
  Future<Han1meHttpResponse> get(
    String url, {
    String? responseCharset,
    Map<String, String>? headers,
    bool followRedirects = true,
  }) async => Han1meHttpResponse(
    statusCode: 200,
    body: _responder(url),
    headers: const {},
    url: url,
  );
}

/// 守住 search / userUploads / comments 经后台 `Isolate.run` 解析后的行为一致性。
///
/// 不仅验证字段提取与分页边界，更直接走通真实的 `Isolate.run` 消息边界，
/// 确保异步上下文里不会意外捕获不可发送对象（`unsendable`）。
void main() {
  const baseUrl = 'https://hanime1.me';

  group('Han1meApi.search 后台 isolate 解析', () {
    test('解析普通横版卡片与分页信息', () async {
      const html = '''
        <html><body>
          <div class="content-padding-new">
            <div class="horizontal-card">
              <a class="video-link" href="https://hanime1.me/watch?v=1001"></a>
              <img class="main-thumb" src="https://cdn.example/1001.jpg" alt="fallback" />
              <div class="title">测试影片 A</div>
              <div class="duration">18:45</div>
              <div class="stats-container">
                <div class="stat-item">98%</div>
                <div class="stat-item">12.3萬次</div>
              </div>
              <div class="subtitle">
                <a href="/user/42">作者甲</a>
                <span class="subtitle-time">· 2天前</span>
              </div>
              <div class="single-video-tag"><a href="/search?tags[]=纯爱">纯爱</a></div>
            </div>
          </div>
          <ul class="pagination">
            <li class="page-item active"><span class="page-link">2</span></li>
            <li class="page-item"><a class="page-link" href="?page=5">5</a></li>
          </ul>
        </body></html>
      ''';
      final api = Han1meApi(_StubHttpClient((_) => html));

      final result = await api.search(
        baseUrl: baseUrl,
        query: '测试',
        genre: '',
        sort: '',
        date: '',
        duration: '',
        tags: const [],
        broad: false,
        type: '',
        page: 2,
      );

      expect(result.page, 2);
      expect(result.totalPages, 5);
      expect(result.items, hasLength(1));
      final card = result.items.single;
      expect(card.id, '1001');
      expect(card.title, '测试影片 A');
      expect(card.coverUrl, 'https://cdn.example/1001.jpg');
      expect(card.duration, '18:45');
      expect(card.rating, '98%');
      expect(card.views, '12.3萬次');
      expect(card.artist, '作者甲');
      expect(card.uploadTime, '2天前');
      expect(card.tags, ['纯爱']);
    });

    test('普通卡片缺失时回退到简化卡片列表', () async {
      const html = '''
        <html><body>
          <div class="home-rows-videos-wrapper">
            <a href="/watch?v=2002">
              <img src="https://cdn.example/2002.jpg" />
              <div class="home-rows-videos-title">里番条目</div>
            </a>
          </div>
        </body></html>
      ''';
      final api = Han1meApi(_StubHttpClient((_) => html));

      final result = await api.search(
        baseUrl: baseUrl,
        query: '',
        genre: '裏番',
        sort: '',
        date: '',
        duration: '',
        tags: const [],
        broad: false,
        type: '',
        page: 1,
      );

      expect(result.page, 1);
      expect(result.totalPages, 1);
      expect(result.items, hasLength(1));
      expect(result.items.single.id, '2002');
      expect(result.items.single.title, '里番条目');
      expect(result.items.single.coverUrl, 'https://cdn.example/2002.jpg');
    });

    test('type 为 artist 且无视频卡片时解析作者卡片', () async {
      const html = '''
        <html><body>
          <div class="search-artist-card">
            <a class="overlay" href="/search?query=StudioX"></a>
            <img style="object-fit: cover;" src="/img/artist.png" />
            <div class="search-artist-title">StudioX</div>
            <div class="search-artist-count">42 部影片</div>
          </div>
        </body></html>
      ''';
      final api = Han1meApi(_StubHttpClient((_) => html));

      final result = await api.search(
        baseUrl: baseUrl,
        query: 'StudioX',
        genre: '',
        sort: '',
        date: '',
        duration: '',
        tags: const [],
        broad: false,
        type: 'artist',
        page: 1,
      );

      expect(result.items, hasLength(1));
      final artist = result.items.single;
      expect(artist.id, '');
      expect(artist.title, 'StudioX');
      expect(artist.coverUrl, 'https://hanime1.me/img/artist.png');
      expect(artist.artist, '42 部影片');
      expect(artist.uploadTime, 'StudioX');
    });
  });

  group('Han1meApi.userUploads 后台 isolate 解析', () {
    test('解析作者资料（含千分位计数）与上传列表', () async {
      const html = '''
        <html><body>
          <h1 class="profile-display-name">人气作者</h1>
          <div class="profile-sub-stats-id">@77889</div>
          <div class="profile-sub-stats-new-line">49,943 位訂閱者 • 1,234 部影片</div>
          <div class="profile-avatar-wrapper"><img src="/avatars/77889.jpg" /></div>
          <div id="home-rows-wrapper">
            <div class="video-item-container">
              <div class="horizontal-card">
                <a class="video-link" href="/watch?v=3003"></a>
                <img class="main-thumb" src="https://cdn.example/3003.jpg" />
                <div class="video-title">作者作品一</div>
                <div class="meta-stats"><span>2026-03-05</span></div>
              </div>
            </div>
          </div>
          <ul class="pagination">
            <li class="page-item active"><span class="page-link">1</span></li>
            <li class="page-item"><a class="page-link" href="?page=3">3</a></li>
          </ul>
        </body></html>
      ''';
      final api = Han1meApi(_StubHttpClient((_) => html));

      final page = await api.userUploads(
        baseUrl: baseUrl,
        artistId: '77889',
        sort: 'latest',
        page: 1,
      );

      expect(page.result.page, 1);
      expect(page.result.totalPages, 3);
      expect(page.result.items, hasLength(1));
      expect(page.result.items.single.id, '3003');
      expect(page.result.items.single.uploadTime, '2026-03-05');
      expect(page.profile, isNotNull);
      expect(page.profile!.name, '人气作者');
      expect(page.profile!.artistId, '77889');
      expect(page.profile!.avatarUrl, 'https://hanime1.me/avatars/77889.jpg');
      expect(page.profile!.subscriberCount, 49943);
      expect(page.profile!.videoCount, 1234);
    });
  });

  group('Han1meApi.comments 后台 isolate 解析', () {
    test('支持 JSON 包装的新版 comment-item-block 与分页哨兵', () async {
      const fragment = '''
        <input name="_token" value="csrf-123" />
        <input name="comment-user-id" value="u-me" />
        <div id="comment-start">
          <div class="comment-item-block" data-comment-id="cm-1">
            <img src="/avatars/a.png" />
            <div class="comment-index-text"><a>读者A&nbsp;&nbsp;<span>3天前</span></a></div>
            <div class="comment-index-text">非常流畅</div>
            <div id="comment-like-form-wrapper"><span style="x">1</span><span style="x">12</span></div>
          </div>
        </div>
        <div id="comment-scroll-sentinel" data-has-more="1" data-next-offset="30"></div>
      ''';
      final payload = jsonEncode({'comments': fragment});
      final api = Han1meApi(_StubHttpClient((_) => payload));

      final page = await api.comments(baseUrl, '1001');

      expect(page.csrfToken, 'csrf-123');
      expect(page.currentUserId, 'u-me');
      expect(page.hasMore, isTrue);
      expect(page.nextOffset, 30);
      expect(page.comments, hasLength(1));
      final item = page.comments.single;
      expect(item.id, 'cm-1');
      expect(item.username, '读者A');
      expect(item.timeAgo, '3天前');
      expect(item.content, '非常流畅');
      expect(item.avatarUrl, 'https://hanime1.me/avatars/a.png');
    });

    test('replies 后台 isolate 解析回复列表', () async {
      const fragment = '''
        <div id="reply-start-1">
          <div>
            <img src="/avatars/r.png" />
            <div class="comment-index-text"><a>回复者&nbsp;<span>1小时前</span></a></div>
            <div class="comment-index-text">已验证生效</div>
          </div>
          <div>
            <span style="x">0</span><span style="x">5</span>
            <input id="foreign_id" value="rep-9" />
          </div>
        </div>
      ''';
      final payload = jsonEncode({'replies': fragment});
      final api = Han1meApi(_StubHttpClient((_) => payload));

      final page = await api.replies(baseUrl, 'cm-1');
      expect(page.comments, hasLength(1));
      expect(page.comments.single.username, '回复者');
      expect(page.comments.single.content, '已验证生效');
      expect(page.comments.single.foreignId, 'rep-9');
    });
  });

  group('Han1meApi 其余高频入口后台 isolate 解析', () {
    test('previews 后台 isolate 解析新番预告', () async {
      const html = '''
        <html><body>
          <div class="preview-top-content">
            <h1>2026年12月新番</h1>
            <p>本月预告摘要</p>
          </div>
          <div id="player-div-wrapper"><img src="/covers/banner.jpg" /></div>
          <div class="content-padding">
            <div class="row" id="prev-1">
              <h4>新作一</h4>
              <div class="preview-info-cover"><img src="/covers/p1.jpg" /></div>
              <div class="preview-info-content-padding">
                <h4>新作一完整标题</h4>
                <h5><a>品牌A</a></h5>
                <h5>2026-12-20</h5>
                <h5 class="caption">剧情简介</h5>
                <div class="single-video-tag"><a>纯爱</a></div>
              </div>
            </div>
          </div>
        </body></html>
      ''';
      final api = Han1meApi(_StubHttpClient((_) => html));
      final feed = await api.previews(baseUrl, '202612');
      expect(feed.title, '2026年12月新番');
      expect(feed.coverUrl, 'https://hanime1.me/covers/banner.jpg');
      expect(feed.items, hasLength(1));
      expect(feed.items.single.id, 'prev-1');
      expect(feed.items.single.brand, '品牌A');
      expect(feed.items.single.tags, ['纯爱']);
    });

    test('library 后台 isolate 并发解析书库多页', () async {
      final api = Han1meApi(
        _StubHttpClient((url) {
          if (url.contains('/saves') || url.contains('/likes') || url.contains('/histories')) {
            return '''
              <html><body>
                <meta name="csrf-token" content="tok-lib" />
                <div id="user-tab"></div>
                <div class="user-tab-item-wrapper">
                  <a href="/watch?v=9001"><img src="/img/9001.jpg" /></a>
                  <div class="title">收藏片单测试</div>
                </div>
              </body></html>
            ''';
          }
          if (url.contains('/playlists')) {
            return '''
              <html><body>
                <div id="user-tab"></div>
                <div class="playlist-card">
                  <a href="/playlist?list=pl-7"><img src="/img/pl7.jpg" /></a>
                  <div class="playlist-title">精选片单</div>
                  <div class="playlist-count">8 部影片</div>
                </div>
              </body></html>
            ''';
          }
          if (url.contains('/subscriptions')) {
            return '''
              <html><body>
                <div class="subscriptions-nav">
                  <div class="subscriptions-artist-card">
                    <img src="/img/a1.jpg" />
                    <div class="card-mobile-title">作者乙</div>
                  </div>
                </div>
                <div class="content-padding-new">
                  <div class="video-item-container" title="订阅更新一">
                    <a class="video-link" href="/watch?v=9002"></a>
                    <img class="main-thumb" src="/img/9002.jpg" />
                  </div>
                </div>
              </body></html>
            ''';
          }
          return '<html></html>';
        }),
      );

      final lib = await api.library(baseUrl, '42');
      expect(lib.failed, isEmpty);
      expect(lib.csrfToken, 'tok-lib');
      expect(lib.watchLater.single.videoCode, '9001');
      expect(lib.playlists.single.id, 'pl-7');
      expect(lib.subscriptionArtists.single.name, '作者乙');
      expect(lib.subscriptions.single.videoCode, '9002');
    });

    test('playlist 后台 isolate 解析片单详情', () async {
      const html = '''
        <html><body>
          <div id="sidebar-video-count">3</div>
          <div class="playlist-stats">观看次数: 256</div>
          <div class="playlist-title">深夜合集</div>
          <img class="playlist-main-thumbnail" src="/img/pl.jpg" />
          <div class="playlist-author-info"><a>作者丙</a></div>
          <div class="playlist-video-list">
            <div class="user-tab-item-wrapper" id="playlist-item-55">
              <a href="/watch?v=8801"></a>
              <img class="main-thumb" src="/img/8801.jpg" />
              <div class="video-title">合集第一部</div>
            </div>
          </div>
        </body></html>
      ''';
      final api = Han1meApi(_StubHttpClient((_) => html));
      final detail = await api.playlist(baseUrl, 'pl-7', 'latest');
      expect(detail.playlist.title, '深夜合集');
      expect(detail.playlist.count, 3);
      expect(detail.viewCount, 256);
      expect(detail.author, '作者丙');
      expect(detail.videos.single.videoCode, '8801');
      expect(detail.videos.single.playlistItemId, '55');
    });
  });
}
