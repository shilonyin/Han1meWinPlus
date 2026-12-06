import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/data/local/comic_source_store.dart';
import 'package:han1me_win_plus/src/features/comics/comic_sources_page.dart';
import 'package:material_symbols_icons/symbols.dart';

void main() {
  const cmbokJson = '''
{
  "version": 1,
  "sources": [
    {
      "type": "config",
      "config": {
        "name": "追更漫画",
        "url": "https://www.zhuigeng.cc/",
        "use_frame": 1,
        "category_url": "/category/list/{region}",
        "category_list_dom": ".video-content-item",
        "category_title_dom": ".video-name a",
        "category_url_dom": ".video-name a",
        "comic_name_dom": "h1.detail-info-title a",
        "chapter_link_dom": "ul.playlist li a",
        "img_dom": "ul.playlist img"
      }
    }
  ]
}
''';

  test('解析 Cmbok 的 sources.json 格式', () {
    final sources = ComicSourceStore.parseSourcesJson(cmbokJson);
    expect(sources, hasLength(1));
    final s = sources.first;
    expect(s.name, '追更漫画');
    expect(s.id, 'config:追更漫画');
    expect(s.url, 'https://www.zhuigeng.cc/');
    expect(s.useFrame, 1);
    expect(s.categoryUrl, '/category/list/{region}');
    expect(s.comicNameDom, 'h1.detail-info-title a');
    expect(s.imgDom, 'ul.playlist img');
  });

  test('解析裸数组与单个源对象', () {
    final array = ComicSourceStore.parseSourcesJson('''
[{"type":"config","config":{"name":"A","url":"https://a.com/"}}]
''');
    expect(array.single.id, 'config:A');

    final single = ComicSourceStore.parseSourcesJson('''
{"type":"config","config":{"name":"B","url":"https://b.com/"}}
''');
    expect(single.single.id, 'config:B');
  });

  test('非法输入返回空而不是抛异常', () {
    expect(ComicSourceStore.parseSourcesJson('not json'), isEmpty);
    expect(ComicSourceStore.parseSourcesJson('{}'), isEmpty);
    expect(ComicSourceStore.parseSourcesJson('{"sources":"x"}'), isEmpty);
    // 缺 name 或 url 的条目会被跳过。
    expect(
      ComicSourceStore.parseSourcesJson(
          '[{"type":"config","config":{"name":"C"}}]'),
      isEmpty,
    );
  });

  test('导出结构与 Cmbok 兼容，导入能原样读回', () {
    final source = ComicSourceStore.parseSourcesJson(cmbokJson).first;
    final exported = source.toJson();
    final roundTrip = ComicSourceStore.parseSourcesJson(
      jsonEncode({'version': 1, 'sources': [exported]}),
    );
    expect(roundTrip.single.name, source.name);
    expect(roundTrip.single.imgDom, source.imgDom);
    expect(roundTrip.single.categoryUrl, source.categoryUrl);
  });

  testWidgets('漫画源页即使路由栈为空也显示返回按钮', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          // 页面文字走本地化，裸 MaterialApp 没有 delegates 时会崩在取值处。
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const ComicSourcesPage(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    // AppBar 的自动返回箭头依赖 canPop，根路由直达时会消失；
    // 我们显式给了 leading，必须能找到。
    expect(find.byTooltip('返回'), findsOneWidget);
    expect(find.byIcon(Symbols.arrow_back_rounded), findsOneWidget);
  });

  test('Cmbok 的 api 源 url 为空时用 base 兜底', () {
    final sources = ComicSourceStore.parseSourcesJson('''
{"version":1,"sources":[
  {"type":"api","engine":"copymanga","config":{"id":"copymanga","name":"拷贝漫画","base":"https://api.copy4000.com/"}}
]}
''');
    expect(sources, hasLength(1));
    final s = sources.single;
    expect(s.name, '拷贝漫画');
    expect(s.url, 'https://api.copy4000.com/');
    expect(s.kind, 'api');
    expect(s.id, 'copymanga');
  });

  test('网页源缺 url 也算无效，但 api 源缺 url 允许', () {
    expect(
      ComicSourceStore.parseSourcesJson(
          '{"type":"config","config":{"name":"无地址"}}'),
      isEmpty,
    );
    expect(
      ComicSourceStore.parseSourcesJson(
          '{"type":"api","config":{"name":"有协议","base":"https://x.com/"}}'),
      hasLength(1),
    );
  });

  test('导入结果能区分语法错误、无候选与重复', () async {
    final store = ComicSourceStore();
    final bad = await store.importJson('{not json');
    expect(bad.syntaxError, isNotNull);
    expect(bad.added, isEmpty);

    final none = await store.importJson('{"version":1,"sources":[]}');
    expect(none.syntaxError, isNull);
    expect(none.candidates, 0);

    final ok = await store.importJson(
      '{"version":1,"sources":[{"type":"config","config":{"name":"测试源","url":"https://t.example/"}}]}',
    );
    expect(ok.added, hasLength(1));
    expect(ok.duplicates, 0);

    // 再导一次同一条：应报重复而不是「无效」。
    final again = await store.importJson(
      '{"version":1,"sources":[{"type":"config","config":{"name":"测试源","url":"https://t.example/"}}]}',
    );
    expect(again.added, isEmpty);
    expect(again.duplicates, 1);
    expect(again.candidates, 1);
    // 清理，别污染真实数据目录。
    await store.remove('config:测试源');
  });

  test('Cmbok 实际导出的 15 个源全部可解析', () {
    final home = Platform.environment['USERPROFILE'] ?? '';
    final file = File('$home\\Desktop\\cmbok-sources.json');
    if (!file.existsSync()) {
      // 没导出过就跳过：这条测试用的是本机真实数据，不是固定 fixture。
      return;
    }
    final sources = ComicSourceStore.parseSourcesJson(file.readAsStringSync());
    expect(sources, hasLength(15));
    // 三个 api 源的 url 由 base 兜底，不能是空串。
    final copy = sources.firstWhere((s) => s.id == 'copymanga');
    expect(copy.kind, 'api');
    expect(copy.url, isNotEmpty);
    // 网页源至少要有列表选择器。
    final web = sources.where((s) => s.kind == 'config').toList();
    expect(web, isNotEmpty);
    expect(web.any((s) => (s.categoryListDom ?? '').isNotEmpty), isTrue);
  });

  test('识别 Cmbok 加密源包（CMS1）并给出专用结果', () async {
    // 真实文件的开头：Base64 解码后是 CMS1 + 版本 + AES 密文。
    const head = 'Q01TMQF+gZcA1g8ElcNSIvr0+K9C5aYLL4gzK7FaV6R6cpV2mJi45gOsh3Pz0P4Gd';
    final store = ComicSourceStore();
    final outcome = await store.importJson(head);
    expect(outcome.encrypted, isTrue);
    expect(outcome.syntaxError, isNull, reason: '加密包不该报 JSON 语法错');
    expect(outcome.added, isEmpty);
    expect(looksLikeCmbokEncryptedPack(head), isTrue);
    expect(looksLikeCmbokEncryptedPack('{"version":1}'), isFalse);
  });

  test('导入 Cmbok 2.0.12 新源后导出不丢扩展字段', () {
    final home = Platform.environment['USERPROFILE'] ?? '';
    final file = File('$home\\Desktop\\cmbok-sources-v2.json');
    if (!file.existsSync()) return; // 没导出过就跳过

    final sources = ComicSourceStore.parseSourcesJson(file.readAsStringSync());
    expect(sources, hasLength(15));

    // W漫画 在新版里多出 recommend_* / search_* / img_script 等字段。
    final w = sources.firstWhere((s) => s.name == 'W漫画');
    final cfg = Map<String, dynamic>.from(w.toJson()['config'] as Map);
    expect(cfg.containsKey('recommend_list_dom'), isTrue,
        reason: 'recommend_* 必须原样带出去');
    expect(cfg.containsKey('img_script'), isTrue, reason: 'img_script 不能丢');
    expect(cfg.containsKey('search_result_dom'), isTrue);
    // 已知字段仍要正确覆盖。
    expect(cfg['name'], 'W漫画');
  });
}


