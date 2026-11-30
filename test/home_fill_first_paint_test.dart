import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/platform_paths.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_api.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_http_client.dart';

/// 回归「首页要等所有分区补齐才出首屏」。
///
/// 补齐要走 6–8 个分类页、且共用一条串行的代取队列；实测日志里首页 HTML 本身被
/// 这些请求挤到 30 秒超时。现在 [Han1meApi.home] 给了回调就先返回首页那批卡片，
/// 哪个分区补齐先回来就先回调哪个。
///
/// 补齐结果会写进偏好存储，所以存储目录指到临时目录，测试不碰真实的 %APPDATA%。
void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('home_fill_test_');
    debugAppStorageRoot = temp.path;
  });

  tearDown(() async {
    debugAppStorageRoot = null;
    await temp.delete(recursive: true);
  });

  test('给了回调时不等补齐：首页解析完就返回原本的卡片', () async {
    final http = _GatedClient();
    final api = Han1meApi(http);
    final fills = <(int, int)>[];

    final feed = await api.home('https://hanime1.me', onSectionFilled: (index, section) => fills.add((index, section.videos.length)));

    // 补齐页还被卡着，home() 已经返回了，且是首页给的那 12 张。
    expect(http.searchGate.isCompleted, isFalse, reason: '补齐页还没放行，home() 不该等它');
    expect(feed.sections, hasLength(1));
    expect(feed.sections.first.videos, hasLength(12));
    expect(fills, isEmpty, reason: '补齐还没回来，不该有回调');

    // 放行补齐页：它走的是网络，回调带来补齐后的那一行（凑到 24 张），行号对得上。
    http.searchGate.complete();
    final watch = Stopwatch()..start();
    while (fills.isEmpty && watch.elapsed < const Duration(seconds: 3)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(http.searchHits, 1, reason: '补齐必须真的去取分类页');
    expect(fills, [(0, 24)]);
  });
}

/// 首页给一行 12 张卡；分类页（补齐）的响应由 [searchGate] 手动放行，放行后给 12 张新卡。
class _GatedClient implements Han1meHttpClient {
  final searchGate = Completer<void>();
  var searchHits = 0;

  @override
  Future<Han1meHttpResponse> get(String url, {String? responseCharset, Map<String, String>? headers, bool followRedirects = true}) async {
    if (url.contains('/search')) {
      searchHits++;
      await searchGate.future;
      return Han1meHttpResponse(statusCode: 200, body: _page(_row('s', 12)), headers: const {}, url: url);
    }
    return Han1meHttpResponse(statusCode: 200, body: _page(_row('h', 12)), headers: const {}, url: url);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  static String _page(String cards) => '<html><body><div id="home-rows-wrapper">'
      '<a class="horizontal-row-title" href="/search?query=&genre=weekly"><h3>本周热门</h3></a>'
      '<div class="wrapper"><div class="home-rows-videos-wrapper horizontal-row">$cards</div></div>'
      '</div></body></html>';

  static String _row(String prefix, int count) => [
    for (var i = 0; i < count; i++)
      '<div class="horizontal-card" data-href="/watch?v=$prefix$i">'
      '<img class="main-thumb" src="https://cdn.example/$prefix$i.jpg" alt="video $prefix$i">'
      '<div class="home-rows-videos-title">video $prefix$i</div></div>',
  ].join();
}
