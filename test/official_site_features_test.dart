import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/core/video_language.dart';
import 'package:han1me_win_plus/src/data/han1me_repository.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_api.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_http_client.dart';
import 'package:han1me_win_plus/src/data/remote/jav/jav_api.dart';
import 'package:han1me_win_plus/src/domain/models/account.dart';
import 'package:han1me_win_plus/src/domain/models/site_notification.dart';
import 'package:han1me_win_plus/src/domain/models/video.dart';
import 'package:han1me_win_plus/src/features/account/account_controller.dart';
import 'package:han1me_win_plus/src/features/navigation/app_shell.dart';
import 'package:han1me_win_plus/src/features/notifications/site_notifications_page.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';
import 'package:han1me_win_plus/src/features/shared/comments_page.dart';
import 'package:han1me_win_plus/src/features/video/video_actions.dart';
import 'package:han1me_win_plus/src/features/video/video_controller.dart';

void main() {
  group('2026-12 子评论新旧 DOM 兼容解析', () {
    test('JSON 包裹的 div[data-reply-id] 新版单容器每条不漏，且标明 isReply=true', () {
      final payload = jsonEncode({
        'replies': '''
          <div id="reply-start-900">
            <div data-reply-id="1001">
              <img src="/avatar/1.jpg" />
              <div class="comment-index-text"><a href="/user/1">甲<span>1天前</span></a></div>
              <div class="comment-index-text">第一条回复</div>
              <span class="report-btn" data-reportable-id="1001" data-reportable-type="reply"></span>
              <input id="foreign_id" value="1001" />
              <input name="comment-like-user-id" value="42" />
              <input name="comment-likes-count" value="5" />
              <input name="comment-likes-sum" value="4" />
              <input name="like-comment-status" value="1" />
              <input name="unlike-comment-status" value="0" />
            </div>
            <div data-reply-id="1002">
              <img src="/avatar/2.jpg" />
              <div class="comment-index-text"><a href="/user/2">乙<span>2小时前</span></a></div>
              <div class="comment-index-text">第二条回复</div>
              <span>thumb_up</span><span>12</span>
            </div>
            <div data-reply-id="1003">
              <img src="/avatar/3.jpg" />
              <div class="comment-index-text"><a href="/user/3">丙<span>刚刚</span></a></div>
              <div class="comment-index-text">第三条回复</div>
            </div>
          </div>
        ''',
      });

      final page = Han1meApi.debugParseReplies(payload, 'https://hanime1.me');
      expect(page.comments, hasLength(3));
      expect(page.comments[0].id, '1001');
      expect(page.comments[0].isReply, isTrue);
      expect(page.comments[0].username, '甲');
      expect(page.comments[0].content, '第一条回复');
      expect(page.comments[0].liked, isTrue);
      expect(page.comments[0].likesSum, 4);
      expect(page.comments[1].id, '1002');
      expect(page.comments[1].likeCount, '12');
      expect(page.comments[2].id, '1003');
    });

    test('旧版两兄弟节点成对回复仍完整兼容', () {
      const legacyHtml = '''
        <div id="reply-start-900">
          <div>
            <img src="/a.jpg" />
            <div class="comment-index-text"><a href="/user/7">旧用户<span>3天前</span></a></div>
            <div class="comment-index-text">旧格式回复</div>
          </div>
          <div>
            <input id="foreign_id" value="77" />
            <input name="comment-likes-count" value="3" />
            <input name="comment-likes-sum" value="3" />
          </div>
        </div>
      ''';
      final page = Han1meApi.debugParseReplies(legacyHtml, 'https://hanime1.me');
      expect(page.comments, hasLength(1));
      expect(page.comments.first.isReply, isTrue);
      expect(page.comments.first.foreignId, '77');
      expect(page.comments.first.content, '旧格式回复');
    });
  });

  group('影片多版本解析与切换', () {
    test('提取 playbackVersions 与 activeKey 并支持多版本片源切换', () {
      const html = '''
        <html>
          <head>
            <meta property="og:title" content="测试番剧 - Hanime1.me" />
            <meta property="og:image" content="https://hanime1.me/cover.jpg" />
            <meta name="csrf-token" content="tok-1" />
          </head>
          <body>
            <video id="player" poster="https://hanime1.me/poster.jpg">
              <source size="1080" src="https://cdn.example/v1-1080p.mp4" type="video/mp4" />
            </video>
            <div class="video-description-panel">
              <a id="video-artist-name">某社团</a>
            </div>
            <script>
              var activeKey = "uncensored";
              var playbackVersions = [
                {
                  "key": "normal",
                  "title": "常规版",
                  "duration_text": "20:00",
                  "qualities": {
                    "720": "https://cdn.example/normal-720p.mp4",
                    "1080": "https://cdn.example/normal-1080p.mp4"
                  }
                },
                {
                  "key": "uncensored",
                  "title": "无码版",
                  "duration_text": "22:30",
                  "sd": "https://cdn.example/uncensored-2160p.mp4"
                }
              ];
            </script>
          </body>
        </html>
      ''';

      final parsed = Han1meApi.debugParseVideo(html, 'https://hanime1.me', '100');
      final rawVersions = parsed['versions'] as List;
      expect(rawVersions, hasLength(2));
      expect(parsed['activeVersionKey'], 'uncensored');

      final detail = VideoDetail(
        id: '100',
        title: parsed['title'] as String,
        sources: [
          for (final s in parsed['sources'] as List)
            VideoSource(quality: s['quality'] as String, url: s['url'] as String),
        ],
        versions: [
          for (final v in rawVersions)
            VideoVersion(
              key: v['key'] as String,
              title: v['title'] as String,
              durationText: v['durationText'] as String?,
              sources: [
                for (final s in v['sources'] as List)
                  VideoSource(quality: s['quality'] as String, url: s['url'] as String),
              ],
            ),
        ],
        activeVersionKey: parsed['activeVersionKey'] as String?,
        tags: const [],
        playlist: const [],
        related: const [],
      );

      // 默认优先匹配 activeVersionKey。
      final defaultResolved = detail.resolveVersion(null);
      expect(defaultResolved.activeVersionKey, 'uncensored');
      expect(defaultResolved.duration, '22:30');
      expect(defaultResolved.sources.single.quality, '2160');

      // 切换到常规版后清晰度按高到低排序（1080 在 720 之前）。
      final normalResolved = detail.resolveVersion('normal');
      expect(normalResolved.activeVersionKey, 'normal');
      expect(normalResolved.duration, '20:00');
      expect(normalResolved.sources.map((s) => s.quality).toList(), ['1080', '720']);
    });
  });

  group('站内通知与个人评论档案解析', () {
    test('解析 /notifications/dropdown JSON 与 /notifications 分页 HTML', () {
      final dropdownJson = jsonEncode({
        'unread_count': 3,
        'csrf_token': 'csrf-notif',
        'html': '''
          <a class="notif-dropdown-item is-unread" data-notif-id="n1" data-notif-kind="reply" href="/watch?v=5566&comment=88&reply=99">
            <div class="notif-item-avatar"><img src="/av/1.jpg" /></div>
            <span class="notif-item-actor">路人甲</span>
            <span class="notif-item-message">回复了你的评论</span>
            <span class="notif-item-time">5分钟前</span>
            <div class="notif-item-thumb"><img src="/th/5566.jpg" /></div>
          </a>
          <a class="notif-dropdown-item" data-notif-id="n2" data-notif-kind="like" href="/watch?v=5566&comment=88">
            <span class="notif-item-actor">路人乙</span>
            <span class="notif-item-message">赞了你的评论</span>
            <span class="notif-item-time">1小时前</span>
          </a>
        ''',
      });

      final dropdown = Han1meApi.debugParseNotificationDropdown(
        dropdownJson,
        'https://hanime1.me',
      );
      expect(dropdown.unreadCount, 3);
      expect(dropdown.csrfToken, 'csrf-notif');
      expect(dropdown.items, hasLength(2));
      expect(dropdown.items[0].isUnread, isTrue);
      expect(dropdown.items[0].displayType, SiteNotificationDisplayType.reply);
      expect(dropdown.items[0].target?.videoCode, '5566');
      expect(dropdown.items[0].target?.commentId, '88');
      expect(dropdown.items[0].target?.replyId, '99');
      expect(dropdown.items[1].displayType, SiteNotificationDisplayType.like);

      const pageHtml = '''
        <html>
          <head><meta name="csrf-token" content="page-tok" /></head>
          <body>
            <div class="notif-page-list">
              <a class="notif-page-item is-unread" data-notif-id="p1" href="/watch?v=1234&comment=10">
                <span class="notif-page-actor">作者A</span>
                <span class="notif-page-message">回复了你</span>
                <span class="notif-page-meta">刚刚</span>
              </a>
            </div>
            <ul class="pagination">
              <li class="page-item"><a class="page-link" href="/notifications?page=1">1</a></li>
              <li class="page-item"><a class="page-link" href="/notifications?page=3">3</a></li>
            </ul>
          </body>
        </html>
      ''';
      final page = Han1meApi.debugParseNotificationPage(
        pageHtml,
        'https://hanime1.me',
        1,
      );
      expect(page.items, hasLength(1));
      expect(page.currentPage, 1);
      expect(page.totalPages, 3);
      expect(page.hasMore, isTrue);
      expect(page.csrfToken, 'page-tok');
    });

    test('解析 /user/{id}/comments 评论与回复档案及空状态', () {
      const html = '''
        <div class="user-activity-row" id="user-tab-item-comments-comment-501">
          <img class="main-thumb" src="/t1.jpg" />
          <div class="meta-author"><a href="/watch?v=777">测试影片一</a></div>
          <h4 class="video-title"><a href="/watch?v=777&comment=501">我的主评论内容</a></h4>
          <div class="meta-stats"><span>icon</span><span>1,234</span><span>2026-12-20</span></div>
        </div>
        <div class="user-activity-row" id="user-tab-item-comments-reply-602">
          <img class="main-thumb" src="/t2.jpg" />
          <div class="meta-author"><a href="/watch?v=888">原楼层内容</a></div>
          <h4 class="video-title"><a href="/watch?v=888&comment=500&reply=602">我的子回复内容</a></h4>
          <div class="meta-stats"><span>icon</span><span>8</span><span>2026-12-25</span></div>
        </div>
        <ul class="pagination">
          <li class="page-item"><a class="page-link" href="/user/42/comments?page=2">2</a></li>
        </ul>
      ''';
      final result = Han1meApi.debugParseUserCommentHistory(
        html,
        'https://hanime1.me',
        1,
      );
      expect(result.items, hasLength(2));
      expect(result.totalPages, 2);
      expect(result.items[0].kind, UserCommentHistoryKind.comment);
      expect(result.items[0].videoCode, '777');
      expect(result.items[0].commentId, '501');
      expect(result.items[0].replyId, isNull);
      expect(result.items[0].likeCount, 1234);
      expect(result.items[1].kind, UserCommentHistoryKind.reply);
      expect(result.items[1].videoCode, '888');
      expect(result.items[1].commentId, '500');
      expect(result.items[1].replyId, '602');

      final empty = Han1meApi.debugParseUserCommentHistory(
        '<div class="user-activity-empty">暂无</div>',
        'https://hanime1.me',
        1,
      );
      expect(empty.items, isEmpty);
      expect(empty.hasMore, isFalse);

      // 兼容 /user/{id}/likes?sub=comment|reply 的 user-tab-item-likes-* 行 ID。
      const likedHtml = '''
        <div class="user-activity-row" id="user-tab-item-likes-comment-701">
          <div class="meta-author"><a href="/watch?v=901">点赞评论影片</a></div>
          <h4 class="video-title"><a href="/watch?v=901&comment=701">赞过的主评论</a></h4>
          <div class="meta-stats"><span>icon</span><span>25</span><span>2天前</span></div>
        </div>
        <div class="user-activity-row" id="user-tab-item-likes-reply-802">
          <div class="meta-author"><a href="/watch?v=902">原评论</a></div>
          <h4 class="video-title"><a href="/watch?v=902&comment=700&reply=802">赞过的回复</a></h4>
          <div class="meta-stats"><span>icon</span><span>3</span><span>1天前</span></div>
        </div>
      ''';
      final likedParsed = Han1meApi.debugParseUserCommentHistory(
        likedHtml,
        'https://hanime1.me',
        1,
      );
      expect(likedParsed.items, hasLength(2));
      expect(likedParsed.items[0].kind, UserCommentHistoryKind.comment);
      expect(likedParsed.items[0].commentId, '701');
      expect(likedParsed.items[1].kind, UserCommentHistoryKind.reply);
      expect(likedParsed.items[1].replyId, '802');
    });
  });

  group('官网语言 Cookie 与 2026-12 搜索字典同步', () {
    test('videoLanguageCookieValue 准确映射简/繁/英', () {
      expect(videoLanguageCookieValue(AppLanguage.simplifiedChinese), 'zhs');
      expect(videoLanguageCookieValue(AppLanguage.traditionalChinese), 'zht');
      expect(videoLanguageCookieValue(AppLanguage.english), 'zhs');
    });

    test('tags.json 与 sort_option.json 已同步 4K、12 个新标签及最新排序顺序', () {
      final tagsJson = jsonDecode(
        File('assets/search_options/tags.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final allKeys = <String>{};
      for (final group in tagsJson.values) {
        for (final item in group as List) {
          allKeys.add((item as Map)['search_key'] as String);
        }
      }
      expect(allKeys, contains('4K'));
      expect(allKeys, isNot(contains('1080p')));
      for (final added in const [
        '大屁股',
        '黑屌',
        '體育倉庫',
        '剪刀手',
        '哭泣',
        '監禁',
        '看護手交',
        '玩乳頭',
        '吸乳頭',
        '側面位',
        '壓頭',
        '臀浪',
      ]) {
        expect(allKeys, contains(added), reason: '缺少官网新增标签 $added');
      }

      final sorts = (jsonDecode(
        File('assets/search_options/sort_option.json').readAsStringSync(),
      ) as List)
          .map((e) => (e as Map)['search_key'])
          .toList();
      final durationIdx = sorts.indexOf('時長最長');
      final trendingIdx = sorts.indexOf('他們在看');
      expect(durationIdx, greaterThan(0));
      expect(trendingIdx, greaterThan(durationIdx));
    });
  });

  group('网络请求：主评论分页、回复投票、点踩与云端列表分页', () {
    test('comments(offset)、voteComment(reply)、setVideoDislike、libraryTabPage 与 playlist(page) 均按协议发出', () async {
      HttpOverrides.global = null;
      final recorded = <({String method, String path, Map<String, String> query, String body})>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        final body = await utf8.decoder.bind(req).join();
        recorded.add((
          method: req.method,
          path: req.uri.path,
          query: req.uri.queryParameters,
          body: body,
        ));
        if (req.uri.path == '/loadComment') {
          final offset = req.uri.queryParameters['offset'];
          if (offset == null) {
            req.response.write('''
              <div id="comment-start">
                <div class="comment-item-block" data-comment-id="c1">
                  <div class="comment-index-text"><a>甲<span>1分前</span></a></div>
                  <div class="comment-index-text">首屏评论</div>
                </div>
              </div>
              <div id="comment-scroll-sentinel" data-has-more="1" data-next-offset="100"></div>
            ''');
          } else {
            req.response.write('''
              <div id="comment-start">
                <div class="comment-item-block" data-comment-id="c2">
                  <div class="comment-index-text"><a>乙<span>2分前</span></a></div>
                  <div class="comment-index-text">第二批评论</div>
                </div>
              </div>
              <div id="comment-scroll-sentinel" data-has-more="0"></div>
            ''');
          }
        } else if (req.uri.path == '/user/42/likes') {
          final sub = req.uri.queryParameters['sub'];
          if (sub == 'comment' || sub == 'reply') {
            req.response.write('''
              <div class="user-activity-row" id="user-tab-item-likes-$sub-321">
                <div class="meta-author"><a href="/watch?v=9003">被点赞关联片</a></div>
                <h4 class="video-title"><a href="/watch?v=9003&comment=321">点赞$sub文本</a></h4>
              </div>
            ''');
          } else {
            req.response.write('''
              <div class="user-tab-item-wrapper">
                <a href="/watch?v=9001"><img src="/c.jpg" /></a>
                <div class="title">第二页收藏</div>
              </div>
              <ul class="pagination">
                <li class="page-item"><a class="page-link" href="/user/42/likes?page=3">3</a></li>
              </ul>
            ''');
          }
        } else if (req.uri.path == '/user/42/histories') {
          req.response.write('''
            <div class="user-tab-item-wrapper">
              <a href="/watch?v=9004"><img src="/h.jpg" /></a>
              <div class="title">热门历史影片</div>
            </div>
          ''');
        } else if (req.uri.path == '/playlist') {
          req.response.write('''
            <div class="playlist-title">测试片单</div>
            <div id="sidebar-video-count">50</div>
            <div class="playlist-video-list">
              <div class="user-tab-item-wrapper" id="playlist-item-88">
                <a href="/watch?v=9002"></a>
                <img class="main-thumb" src="/p.jpg" />
                <div class="video-title">第二页片单视频</div>
              </div>
            </div>
            <ul class="pagination">
              <li class="page-item"><a class="page-link" href="/playlist?list=pl1&page=2">2</a></li>
            </ul>
          ''');
        } else {
          req.response.write('ok');
        }
        await req.response.close();
      });

      final base = 'http://127.0.0.1:${server.port}';
      final api = Han1meApi(Han1meHttpClient());

      final firstPage = await api.comments(base, '100');
      expect(firstPage.hasMore, isTrue);
      expect(firstPage.nextOffset, 100);
      final secondPage = await api.comments(base, '100', offset: 100);
      expect(secondPage.hasMore, isFalse);
      expect(secondPage.comments.single.id, 'c2');

      await api.voteComment(
        base,
        'tok',
        const Comment(id: '1001', username: '甲', content: '回复', foreignId: '1001', isReply: true),
        true,
      );
      await api.setVideoDislike(base, 'tok', '42', '100', true);
      final libPage = await api.libraryTabPage(base, '42', 'favorites', 2);
      expect(libPage.page, 2);
      expect(libPage.totalPages, 3);
      expect(libPage.videos.single.videoCode, '9001');

      final popularHistory = await api.libraryTabPage(
        base,
        '42',
        'history',
        1,
        sort: 'popular',
      );
      expect(popularHistory.videos.single.videoCode, '9004');
      final histReq = recorded.firstWhere((r) => r.path == '/user/42/histories');
      expect(histReq.query['sort'], 'popular');

      final likedReplies = await api.userLikedComments(
        base,
        '42',
        filter: UserCommentHistoryFilter.reply,
      );
      expect(likedReplies.items.single.kind, UserCommentHistoryKind.reply);
      final likedReq = recorded.firstWhere(
        (r) => r.path == '/user/42/likes' && r.query['sub'] == 'reply',
      );
      expect(likedReq.query['page'], '1');

      final plPage = await api.playlist(base, 'pl1', 'latest', page: 2);
      expect(plPage.page, 2);
      expect(plPage.totalPages, 2);
      expect(plPage.videos.single.videoCode, '9002');

      final voteReq = recorded.firstWhere((r) => r.path == '/commentLike');
      expect(voteReq.body, contains('foreign_type=reply'));

      final dislikeReq = recorded.firstWhere((r) => r.path == '/like');
      expect(dislikeReq.body, contains('like-is-positive=0'));
      expect(dislikeReq.body, contains('like-foreign-id=100'));
    });
  });

  group('新增 UI 交互回归测试', () {
    testWidgets('VideoVersionChips 渲染多版本胶囊并切换选中版本', (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      const detail = VideoDetail(
        id: 'v-ver',
        title: '多版本番剧',
        sources: [VideoSource(quality: '1080', url: 'https://cdn.example/a.mp4')],
        versions: [
          VideoVersion(
            key: 'normal',
            title: '常规版',
            durationText: '20:00',
            sources: [VideoSource(quality: '1080', url: 'https://cdn.example/a.mp4')],
          ),
          VideoVersion(
            key: 'uncensored',
            title: '无码版',
            durationText: '22:00',
            sources: [VideoSource(quality: '2160', url: 'https://cdn.example/b.mp4')],
          ),
        ],
        activeVersionKey: 'normal',
        tags: [],
        playlist: [],
        related: [],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: appTheme(null, const Color(0xffb3265a), brightness: Brightness.dark),
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(body: VideoVersionChips(video: detail)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('常规版 (20:00)'), findsOneWidget);
      expect(find.text('无码版 (22:00)'), findsOneWidget);

      await tester.tap(find.text('无码版 (22:00)'));
      await tester.pumpAndSettle();
      expect(container.read(videoVersionProvider('v-ver')), 'uncensored');
    });

    testWidgets('CommentCard 对带 data-reply-id 的新版子回复隐藏回复按钮并支持高亮', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: appTheme(null, const Color(0xffb3265a), brightness: Brightness.dark),
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: CommentCard(
                comment: const Comment(
                  id: '9001',
                  username: '回复者',
                  content: '新版回复内容',
                  isReply: true,
                ),
                token: 'tok',
                highlighted: true,
                onChanged: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('新版回复内容'), findsOneWidget);
      expect(find.text('回复'), findsNothing, reason: '子回复不应显示回复入口');
    });

    test('debugParsePendingUploads 兼容 user-tab 与 horizontal-card 两种审核队列 DOM', () {
      const tabHtml = '''
      <div class="user-tab-item-wrapper" id="pending-1">
        <a href="https://hanime1.me/watch?v=88001">
          <img src="/thumb/88001.jpg" alt="待审核测试片" />
        </a>
        <div class="video-title">待审核测试片</div>
        <span class="status-badge">审核中</span>
      </div>
      <ul class="pagination">
        <li class="page-item"><a class="page-link" href="?page=1">1</a></li>
        <li class="page-item"><a class="page-link" href="?page=2">2</a></li>
      </ul>
      ''';
      final result = Han1meApi.debugParsePendingUploads(
        tabHtml,
        'https://hanime1.me',
        1,
      );
      expect(result.items, hasLength(1));
      expect(result.items.single.id, '88001');
      expect(result.items.single.title, '待审核测试片');
      expect(result.items.single.uploadTime, '审核中');
      expect(result.totalPages, 2);
    });

    testWidgets('SiteNotificationsPage 宽屏保留顶栏、胶囊分组筛选、未读红点与一键全部标为已读', (
      tester,
    ) async {
      final repo = _StubNotificationRepo([
        const SiteNotification(
          id: 'n1',
          kind: 'reply',
          actor: '路人甲',
          message: '回复了你的评论：讲得真好',
          time: '5分钟前',
          isUnread: true,
        ),
        const SiteNotification(
          id: 'n2',
          kind: 'like',
          actor: '路人乙',
          message: '赞了你的评论',
          time: '2天前',
          isUnread: false,
        ),
      ]);
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsProvider.overrideWith(() => _StubNotifSettings()),
            accountProvider.overrideWith(() => _StubNotifAccount()),
            han1meRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            theme: appTheme(null, const Color(0xffb3265a), brightness: Brightness.dark),
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const SiteNotificationsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AppTopNavBar), findsOneWidget);
      expect(find.byKey(const Key('notifications_filter_pill_bar')), findsOneWidget);
      expect(find.text('1 条未读'), findsOneWidget);
      expect(find.byKey(const Key('notification_unread_dot_n1')), findsOneWidget);
      expect(find.byKey(const Key('notification_unread_dot_n2')), findsNothing);

      // 切换分组胶囊筛选。
      await tester.tap(find.byKey(const Key('notifications_filter_replies')));
      await tester.pumpAndSettle();
      expect(repo.requestedFilters, contains(SiteNotificationFilter.replies));

      // 一键全部标为已读后红点消失且状态更新为全部已读。
      await tester.tap(find.byKey(const Key('notifications_mark_all_read_button')));
      await tester.pumpAndSettle();
      expect(repo.markedReadIds, ['n1']);
      expect(find.byKey(const Key('notification_unread_dot_n1')), findsNothing);
      expect(find.text('全部已读'), findsOneWidget);
    });
  });
}

class _StubNotifSettings extends SettingsController {
  @override
  Future<AppSettings> build() async => const AppSettings();
}

class _StubNotifAccount extends AccountController {
  @override
  Future<Account?> build() async => const Account(
    cookie: 'c',
    id: '42',
    name: 'tester',
    csrfToken: 'tok',
  );
}

class _StubNotificationRepo extends Han1meRepository {
  _StubNotificationRepo(this.seed)
    : super(Han1meApi(Han1meHttpClient()), JavApi(Han1meHttpClient()));

  final List<SiteNotification> seed;
  final List<SiteNotificationFilter> requestedFilters = [];
  final List<String> markedReadIds = [];

  @override
  Future<SiteNotificationPage> notifications(
    String baseUrl, {
    SiteNotificationFilter filter = SiteNotificationFilter.all,
    int page = 1,
  }) async {
    requestedFilters.add(filter);
    return SiteNotificationPage(
      items: seed,
      currentPage: 1,
      totalPages: 1,
      csrfToken: 'tok',
    );
  }

  @override
  Future<SiteNotificationDropdown> notificationDropdown(
    String baseUrl,
  ) async => const SiteNotificationDropdown(items: [], unreadCount: 0);

  @override
  Future<void> markNotificationRead(
    String baseUrl,
    String? token,
    String notificationId,
  ) async {
    markedReadIds.add(notificationId);
  }
}
