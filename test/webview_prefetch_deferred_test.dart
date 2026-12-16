import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/han1me_repository.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_api.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_http_client.dart';
import 'package:han1me_win_plus/src/data/remote/jav/jav_api.dart';
import 'package:han1me_win_plus/src/core/request_priority.dart';
import 'package:han1me_win_plus/src/data/remote/webview_page_fetcher.dart';

void main() {
  test('下一项出队前，上一项的调用者已处理失败', () async {
    final gate = Completer<void>();
    final fetcher = WebViewPageFetcher(() async {
      await gate.future;
      throw StateError('offline');
    });
    addTearDown(fetcher.dispose);
    var failed = false;
    final first = fetcher.html('https://example.invalid/a').catchError((Object error) {
      failed = true;
      return null;
    });
    final second = fetcher.html('https://example.invalid/b', shouldRun: () => !failed);
    gate.complete();
    await first;
    expect(await second, isNull);
  });

  test('悬停经仓库到达 WebView 时仍是预取，延后只向调用方报告一次', () async {
    final http = _OfflineHttp();
    final web = _RecordPriority();
    final repo = Han1meRepository(Han1meApi(http, web), JavApi(http, web));
    await expectLater(repo.video('https://example.invalid', 'preview', preview: true),
        throwsA(isA<WebViewPrefetchDeferred>()));
    expect(web.seen, [RequestPriority.prefetch]);
  });

  test('未热身站点上的后台预取不发起 WebView 导航', () async {
    final fetcher = WebViewPageFetcher(() async => null);
    addTearDown(fetcher.dispose);

    await expectLater(
      fetcher.html(
        'https://example.com/page',
        priority: RequestPriority.prefetch,
      ),
      throwsA(isA<WebViewPrefetchDeferred>()),
    );
  });
}

class _OfflineHttp implements Han1meHttpClient {
  @override
  Future<Han1meHttpResponse> get(String url, {String? responseCharset, Map<String, String>? headers, bool followRedirects = true}) async =>
      Han1meHttpResponse(statusCode: 403, body: 'Just a moment', headers: const {}, url: url);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _RecordPriority implements WebViewPageFetcher {
  final seen = <RequestPriority>[];

  @override
  Future<String?> html(String url, {Duration timeout = const Duration(seconds: 30), RequestPriority priority = RequestPriority.normal, bool Function()? shouldRun}) async {
    seen.add(priority);
    throw const WebViewPrefetchDeferred();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
