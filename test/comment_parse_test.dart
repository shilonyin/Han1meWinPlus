import 'package:flutter_test/flutter_test.dart';

import 'package:han1me_win_plus/src/data/remote/han1me_api.dart';

/// 评论解析必须同时认得新旧两版 DOM。
///
/// 站点 2025-11 改版：每条评论是一个完整的 `div.comment-item-block`。
/// 旧的「每 4 个兄弟节点一条」切法在改版后会把 4 条并成 1 条
/// （49 条只剩 13 条），且评论 id 取的是每组第一条的 —— `loadReplies`
/// 会拉到别人家的回复。
///
/// 这两个用例守住「新版优先、找不到才回退旧版」，站点回滚或再改版都不瞎。
void main() {
  /// 新版：每条评论一个 `comment-item-block`，容器上带 `data-comment-id`。
  String newVersionHtml(int count) {
    final blocks = List.generate(
      count,
      (i) => '''
      <div class="comment-item-block" data-comment-id="c$i">
        <div class="comment-index-text"><a href="/user/$i">user$i</a><span>1 小时前</span></div>
        <div class="comment-index-text">内容 $i</div>
        <div id="reply-section-wrapper-other$i"></div>
        <div id="comment-like-form-wrapper"><span style="x">1</span><span style="x">$i</span></div>
        <input name="comment-like-user-id" value="u$i">
      </div>''',
    ).join();
    return '''
      <html><body>
        <input name="_token" value="tok">
        <input name="comment-user-id" value="me">
        <div id="comment-start">$blocks</div>
        <div id="comment-scroll-sentinel" data-has-more="1" data-next-offset="20"></div>
      </body></html>''';
  }

  /// 旧版：一条评论占 4 个兄弟节点，id 挂在 `reply-section-wrapper` 后缀上。
  String oldVersionHtml(int count) {
    final groups = List.generate(count, (i) => '''
      <div class="comment-index-text"><a href="/user/$i">user$i</a><span>1 小时前</span></div>
      <div class="comment-index-text">内容 $i</div>
      <div id="reply-section-wrapper-c$i"></div>
      <div id="comment-like-form-wrapper"><span style="x">1</span><span style="x">$i</span></div>
      ''').join();
    return '''
      <html><body>
        <input name="_token" value="tok">
        <div id="comment-start">$groups</div>
      </body></html>''';
  }

  group('新版 DOM（comment-item-block）', () {
    test('每条评论各算一条，不会被 4 节点切法并掉', () async {
      final page = Han1meApi.debugParseComments(newVersionHtml(6), 'https://x');
      expect(page.comments.length, 6, reason: '6 条评论就该是 6 条');
    });

    test('id 优先取容器上的 data-comment-id', () async {
      final page = Han1meApi.debugParseComments(newVersionHtml(3), 'https://x');
      expect(page.comments.map((c) => c.id).toList(), ['c0', 'c1', 'c2']);
    });

    test('解析出分页哨兵', () async {
      final page = Han1meApi.debugParseComments(newVersionHtml(2), 'https://x');
      expect(page.hasMore, isTrue);
      expect(page.nextOffset, 20);
    });

    test('用户名为空或内容为空的条目被跳过', () async {
      final html = '''
        <html><body><div id="comment-start">
          <div class="comment-item-block" data-comment-id="ok">
            <div class="comment-index-text"><a href="/u">有人</a></div>
            <div class="comment-index-text">有内容</div>
          </div>
          <div class="comment-item-block" data-comment-id="empty">
            <div class="comment-index-text"><a href="/u"></a></div>
            <div class="comment-index-text">  </div>
          </div>
        </div></body></html>''';
      final page = Han1meApi.debugParseComments(html, 'https://x');
      expect(page.comments.length, 1);
      expect(page.comments.single.id, 'ok');
    });
  });

  group('旧版 DOM（4 个兄弟节点一条）', () {
    test('回退到 4 节点切法', () async {
      final page = Han1meApi.debugParseComments(oldVersionHtml(4), 'https://x');
      expect(page.comments.length, 4);
    });

    test('id 取 reply-section-wrapper 的后缀', () async {
      final page = Han1meApi.debugParseComments(oldVersionHtml(3), 'https://x');
      expect(page.comments.map((c) => c.id).toList(), ['c0', 'c1', 'c2']);
    });

    test('没有哨兵时 hasMore 为 false', () async {
      final page = Han1meApi.debugParseComments(oldVersionHtml(2), 'https://x');
      expect(page.hasMore, isFalse);
      expect(page.nextOffset, isNull);
    });
  });

  group('边界', () {
    test('空评论区不崩', () async {
      const html = '<html><body><div id="comment-start"></div></body></html>';
      final page = Han1meApi.debugParseComments(html, 'https://x');
      expect(page.comments, isEmpty);
      expect(page.hasMore, isFalse);
    });

    test('完全没有 #comment-start 也不崩', () async {
      const html = '<html><body><div>别的</div></body></html>';
      final page = Han1meApi.debugParseComments(html, 'https://x');
      expect(page.comments, isEmpty);
    });

    test('哨兵写了 has-more=1 但没给 offset 时不算有下一页', () async {
      const html = '''
        <html><body>
          <div id="comment-start">
            <div class="comment-item-block" data-comment-id="a">
              <div class="comment-index-text"><a href="/u">人</a></div>
              <div class="comment-index-text">内容</div>
            </div>
          </div>
          <div id="comment-scroll-sentinel" data-has-more="1"></div>
        </body></html>''';
      final page = Han1meApi.debugParseComments(html, 'https://x');
      expect(page.hasMore, isFalse, reason: '拿不到 offset 就没法翻页，不能声称有下一页');
      expect(page.comments.length, 1);
    });
  });

  // 用户名里不能带时间。
  //
  // 站点的真实结构是 `<a>用户名&nbsp;&nbsp;<span>1個月前</span></a>`：时间 `<span>`
  // 嵌套在用户名的 `<a>` 里面。`Element.text` 会下钻到所有子元素，于是用户名变成
  // 「用户名  时间」；`timeAgo` 又从同一个 `<span>` 取一次，界面上就出现两个时间。
  //
  // 上面两组样本里时间是 `<a>` 的兄弟（`<a>user0</a><span>1 小时前</span>`），
  // 那种结构下不会重复，所以这里单独用真实结构守住。
  group('时间嵌套在用户名的 <a> 里（站点真实结构）', () {
    /// 头部：`<a>` 里是用户名加两个 `&nbsp;`，再嵌一个时间的 `<span>`。
    String nestedHead(String name, String time) =>
        '<div class="comment-index-text"><a style="color:#fff;">$name&nbsp;&nbsp;'
        '<span style="color:darkgray;">$time</span></a></div>';

    test('主评论：用户名不含时间，timeAgo 照常取到', () async {
      final html = '''
        <html><body><div id="comment-start">
          <div class="comment-item-block" data-comment-id="a">
            ${nestedHead('普瑞赛斯', '3天前')}
            <div class="comment-index-text">内容</div>
          </div>
        </div></body></html>''';
      final page = Han1meApi.debugParseComments(html, 'https://x');
      expect(page.comments.single.username, '普瑞赛斯', reason: '用户名里不能带时间');
      expect(page.comments.single.timeAgo, '3天前', reason: '时间仍要取到，只是不重复');
    });

    test('回复：用户名同样不含时间', () async {
      // 回复解析按「每 2 个兄弟节点一组」切：偶数位是 body（头部 + 正文两个
      // `.comment-index-text`），奇数位是 post（点赞那一片）。
      final fragment = '''
        <div id="reply-start-1">
          <div class="reply-body">
            ${nestedHead('Neprainu', '1個月前')}
            <div class="comment-index-text">回复内容</div>
          </div>
          <div class="reply-post"><span style="x">1</span><span style="x">2</span></div>
        </div>''';
      final page = Han1meApi.debugParseReplies(fragment, 'https://x');
      expect(page.comments.single.username, 'Neprainu', reason: '回复的用户名里也不能带时间');
      expect(page.comments.single.timeAgo, '1個月前');
    });

    test('没有时间 span 时用户名不受影响', () async {
      final html = '''
        <html><body><div id="comment-start">
          <div class="comment-item-block" data-comment-id="a">
            <div class="comment-index-text"><a>ghfghf</a></div>
            <div class="comment-index-text">内容</div>
          </div>
        </div></body></html>''';
      final page = Han1meApi.debugParseComments(html, 'https://x');
      expect(page.comments.single.username, 'ghfghf');
      expect(page.comments.single.timeAgo, isNull);
    });

    test('用户名两侧的空格被去掉（&nbsp; 也是空白）', () async {
      final html = '''
        <html><body><div id="comment-start">
          <div class="comment-item-block" data-comment-id="a">
            <div class="comment-index-text"><a>&nbsp;&nbsp;名字里有空格&nbsp;&nbsp;<span>1天前</span></a></div>
            <div class="comment-index-text">内容</div>
          </div>
        </div></body></html>''';
      final page = Han1meApi.debugParseComments(html, 'https://x');
      expect(page.comments.single.username, '名字里有空格');
    });
  });
}
