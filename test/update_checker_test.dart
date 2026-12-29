import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/local/json_store.dart';
import 'package:han1me_win_plus/src/data/remote/update_checker.dart';

/// 内存版存储，避免测试写真实的应用数据目录。
class _MemoryStore extends JsonStore {
  final Map<String, Map<String, dynamic>> files = {};

  @override
  Future<Map<String, dynamic>> read(String fileName) async => files[fileName] ?? {};

  @override
  Future<void> write(String fileName, Map<String, dynamic> value) async => files[fileName] = value;
}

/// 用本地假 GitHub API 验证「ETag 条件请求 + 缓存兜底 + Atom 源兜底」：
/// 200 时缓存结果并记下 ETag；带 If-None-Match 时返回 304（304 不消耗真实额度）；
/// 请求失败（这里用 403 模拟额度用尽）时先试不计额度的 releases.atom，
/// 再退到缓存，都拿不到时把 [UpdateChecker.lastCallFailed] 置真。
void main() {
  late HttpServer server;
  late Dio dio;
  late _MemoryStore store;
  late UpdateChecker checker;

  var mode = 'ok';
  var feedOk = true;
  var requests = 0;
  var conditionalRequests = 0;
  final sumUrls = <String>[];
  var sums = '';
  var atomPrefix = '';
  final timeouts = <Duration?>[];

  const atom =
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<feed xmlns="http://www.w3.org/2005/Atom">'
      '<entry>'
      '<updated>2026-09-13T17:53:51Z</updated>'
      '<link rel="alternate" type="text/html" href="https://example.com/releases/tag/v9.9.9"/>'
      '<title>Demo v9.9.9</title>'
      '<content type="html">&lt;h2&gt;更新内容&lt;/h2&gt;\n&lt;ul&gt;\n&lt;li&gt;修复某个问题 (&lt;code&gt;abc1234&lt;/code&gt;)&lt;/li&gt;\n&lt;/ul&gt;</content>'
      '</entry>'
      '</feed>';

  setUp(() async {
    mode = 'ok';
    feedOk = true;
    requests = 0;
    conditionalRequests = 0;
    sumUrls.clear();
    atomPrefix = '';
    timeouts.clear();
    sums = "${'b' * 64}  Han1meWinPlus-windows-x64.zip\r\n${'c' * 64}  Han1meWinPlus-Setup.exe\r\n";
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      if (request.uri.path.contains('releases.atom')) {
        if (!feedOk) {
          request.response.statusCode = 404;
          request.response.close();
          return;
        }
        request.response.statusCode = 200;
        request.response.write(atom.replaceFirst('<entry>', '$atomPrefix<entry>'));
        request.response.close();
        return;
      }
      if (request.uri.path.endsWith('SHA256SUMS.txt')) {
        request.response.statusCode = 200;
        request.response.write(sums);
        request.response.close();
        return;
      }
      requests++;
      final etag = request.headers.value('if-none-match');
      if (mode == 'limited') {
        request.response.statusCode = 403;
        request.response.write('{"message":"API rate limit exceeded"}');
        request.response.close();
        return;
      }
      if (etag == '"v1"') {
        conditionalRequests++;
        request.response.statusCode = 304;
        request.response.headers.set('etag', '"v1"');
        request.response.close();
        return;
      }
      request.response.statusCode = 200;
      request.response.headers.set('etag', '"v1"');
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'tag_name': 'v9.9.9',
          'html_url': 'https://example.com/releases/v9.9.9',
          'body': 'release notes',
          'created_at': '2026-09-14T00:00:00Z',
          'prerelease': mode == 'preview',
          'assets': [
              if (mode == 'multiple' || mode == 'unknown')
                {'name': 'ExtraSetup.exe', 'browser_download_url': 'https://example.com/ExtraSetup.exe', 'digest': 'sha256:${'d' * 64}'},
              if (mode != 'unknown') {
                'name': 'Han1meWinPlus-Setup.exe',
                'browser_download_url': 'https://example.com/Han1meWinPlus-Setup.exe',
                if (mode == 'ok' || mode == 'multiple')
                  'digest': 'sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
              },
              {
                'name': 'SHA256SUMS.txt',
                'browser_download_url': 'https://example.com/SHA256SUMS.txt',
              },
          ],
        }),
      );
      request.response.close();
    });

    store = _MemoryStore();
    dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            timeouts.addAll([options.connectTimeout, options.receiveTimeout]);
            if (mode == 'timeout' && options.uri.host == 'api.github.com') {
              handler.reject(DioException(requestOptions: options, type: DioExceptionType.receiveTimeout));
              return;
            }
            final feed = options.path.contains('releases.atom');
            final sums = options.path.contains('SHA256SUMS.txt');
            if (sums) sumUrls.add(options.path);
            options.path = feed
                ? 'http://127.0.0.1:${server.port}/releases.atom'
                : sums
                ? 'http://127.0.0.1:${server.port}/SHA256SUMS.txt'
                : 'http://127.0.0.1:${server.port}/releases/latest';
            handler.next(options);
          },
        ),
      );
    checker = UpdateChecker(dio, cache: ReleaseCache(store));
  });

  tearDown(() async {
    dio.close(force: true);
    await server.close(force: true);
  });

  test('成功获取时写入缓存，重复请求走 304 且不算失败', () async {
    final first = await checker.latestRelease();
    expect(first, isNotNull);
    expect(first!.tagName, 'v9.9.9');
    expect(first.body, 'release notes');
    expect(first.downloadUrl, isNotEmpty);
    expect(first.sha256, 'a' * 64);
    expect(checker.lastCallFailed, isFalse);
    expect(store.files['release_cache.json']?['etag'], '"v1"');
    expect(requests, 1);

    final second = await checker.latestRelease();
    expect(second?.tagName, 'v9.9.9');
    expect(second?.sha256, 'a' * 64);
    expect(checker.lastCallFailed, isFalse);
    expect(requests, 2);
    expect(conditionalRequests, 1, reason: '第二次应该带上 If-None-Match 并收到 304');
    expect(sumUrls, isEmpty);
  });

  test('check() 只在远端版本更新时返回结果', () async {
    expect((await checker.check(currentVersion: '1.0.0'))?.tagName, 'v9.9.9');
    expect(await checker.check(currentVersion: '9.9.9'), isNull);
    expect(checker.lastCallFailed, isFalse);
  });

  test('额度用尽时回退到缓存并标记失败', () async {
    await checker.latestRelease();
    mode = 'limited';
    feedOk = false;

    final fallback = await checker.latestRelease();
    expect(fallback?.tagName, 'v9.9.9', reason: '应回退到缓存里的发布信息');
    expect(checker.lastCallFailed, isTrue);
  });

  test('额度用尽时用 Releases Atom 源兜底（不计额度）', () async {
    mode = 'limited';

    final feed = await checker.latestRelease();
    expect(feed?.tagName, 'v9.9.9', reason: '版本号来自 Atom 条目里的 release 链接');
    expect(feed?.body, contains('更新内容'));
    expect(feed?.body, contains('abc1234'), reason: 'HTML 正文应被转成纯文本');
    expect(feed?.sha256, 'c' * 64);
    expect(feed?.downloadUrl, endsWith('/releases/download/v9.9.9/Han1meWinPlus-Setup.exe'));
    expect(sumUrls.single, endsWith('/releases/download/v9.9.9/SHA256SUMS.txt'));
    expect(checker.lastCallFailed, isFalse, reason: '拿到了数据就不算失败');
    expect(timeouts, hasLength(6));
    expect(timeouts, everyElement(const Duration(seconds: 8)));
  });

  test('API 超时走 Atom，仍能取得稳定版校验值', () async {
    mode = 'timeout';
    final release = await checker.latestRelease();
    expect(release?.sha256, 'c' * 64);
    expect(sumUrls.single, endsWith('/v9.9.9/SHA256SUMS.txt'));
    expect(checker.lastCallFailed, isFalse);
  });

  test('过期缓存中的错误安装包不能通过 304 或断网回退复用', () async {
    await checker.latestRelease();
    final cached = store.files['release_cache.json']!['release'] as Map;
    cached['downloadUrl'] = 'https://example.com/ExtraSetup.exe';
    mode = 'limited';
    feedOk = false;
    expect(await checker.latestRelease(), isNull);
  });

  test('多个安装包只接受项目指定的文件', () async {
    mode = 'multiple';
    final info = await checker.latestRelease();
    expect(info?.downloadUrl, endsWith('/Han1meWinPlus-Setup.exe'));
    expect(info?.sha256, 'a' * 64);
  });

  test('仅有其他安装程序时保留发布页', () async {
    mode = 'unknown';
    final info = await checker.latestRelease();
    expect(info!.downloadUrl, isEmpty);
    expect(info.sha256, isNull);
    expect(info.htmlUrl, isNotEmpty);
  });

  test('API 明确标记的预发布版不进入稳定更新通道', () async {
    mode = 'limited';
    feedOk = false;
    expect(await checker.latestRelease(), isNull);
    expect(checker.lastCallFailed, isTrue);
    mode = 'preview';
    expect(await checker.check(currentVersion: '2.1.3'), isNull);
    expect(checker.lastCallFailed, isFalse);
    expect(sumUrls, isEmpty);
  });

  test('Atom 跳过测试版，只请求稳定版的清单', () async {
    mode = 'limited';
    atomPrefix = ['alpha', 'beta.1', 'rc.1'].map((suffix) =>
        '<entry><link rel="alternate" href="https://example.com/releases/tag/v10.0.0-$suffix"/></entry>').join();
    final info = await checker.check(currentVersion: '2.1.3');
    expect(info?.tagName, 'v9.9.9');
    expect(sumUrls.single, endsWith('/v9.9.9/SHA256SUMS.txt'));
  });

  test('GitHub 资产没有 digest 时从 SHA256SUMS.txt 回填安装包校验值', () async {
    mode = 'checksum';
    final info = await checker.latestRelease();
    expect(info?.downloadUrl, contains('Han1meWinPlus-Setup.exe'));
    expect(info?.sha256, 'c' * 64);
    expect(sumUrls, ['https://example.com/SHA256SUMS.txt']);
  });

  test('校验文件只有其他资产时保留发布页，下次检查能补回校验值', () async {
    mode = 'checksum';
    final complete = sums;
    sums = '${'b' * 64}  other.exe';
    final first = await checker.latestRelease();
    expect(first!.sha256, isNull);
    expect(first.htmlUrl, isNotEmpty);
    sums = complete;
    expect((await checker.latestRelease())?.sha256, 'c' * 64);
    expect(sumUrls, hasLength(2));
  });

  test('同一安装包出现冲突摘要时不自动安装', () async {
    mode = 'checksum';
    sums += '${'d' * 64} *Han1meWinPlus-Setup.exe';
    expect((await checker.latestRelease())!.sha256, isNull);
  });

  test('没有缓存且两端都失败时返回空并标记失败', () async {
    mode = 'limited';
    feedOk = false;
    expect(await checker.latestRelease(), isNull);
    expect(checker.lastCallFailed, isTrue);
  });

  test('解析 SHA256SUMS 的常见格式并按安装包文件名匹配', () {
    final hash = 'b' * 64;
    expect(
      UpdateChecker.parseSha256SumsForTest(
        '$hash *Han1meWinPlus-Setup.exe\n',
        'Han1meWinPlus-Setup.exe',
      ),
      hash,
    );
    expect(
      UpdateChecker.parseSha256SumsForTest(
        'Han1meWinPlus-Setup.exe  $hash\n',
        r'C:\Downloads\Han1meWinPlus-Setup.exe',
      ),
      hash,
    );
    expect(
      UpdateChecker.parseSha256SumsForTest(
        'SHA256 (Han1meWinPlus-Setup.exe) = $hash\n',
        'Han1meWinPlus-Setup.exe',
      ),
      hash,
    );
  });
}
