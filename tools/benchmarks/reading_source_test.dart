// 在 Windows Release 目录加入当前进程的 PATH 后运行，使用真实 QuickJS 和本地测试源。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/features/comics/venerax_js_engine.dart';
import 'package:han1me_win_plus/src/features/comics/venerax_source_loader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('只初始化选中的源，并发读取合并，推荐、分类和搜索分别按页读取', () async {
    final directory = await Directory.systemTemp.createTemp('reading-source-');
    addTearDown(() => directory.delete(recursive: true));
    for (var index = 0; index < 33; index++) {
      await File('${directory.path}/sample$index.js').writeAsString('''
        class Demo extends ComicSource {
          key = 'sample$index'
          name = 'Demo $index'
          version = "1.0"
          async init() {
            globalThis.started = (globalThis.started || 0) + 1;
          }
          explore = [
            {title:"Latest", type:"multiPageComicList", load:async (p) =>
              ({comics:[{id:"book" + p}], maxPage: 2})},
            {title:"Fixed", type:"multiPartPage", load:async () =>
              [{comics:[{id:"book1"}, {id:"special"}]}]}
          ]
          categoryComics = {load:async (c, arg, opts, page) =>
              ({comics:[{id:c + page}], maxPage: 3})}
          search = {load:async (keyword, opts, page) =>
              ({comics:[{id:keyword + page}], maxPage: 2})}
        }
      ''');
    }
    final engine = VeneraJsEngine.instance;
    await engine.indexDirectory(directory.path);
    expect(engine.sources, hasLength(33));
    expect(engine.ready, isFalse);
    await engine.loadFromDirectory(directory.path);
    expect(engine.ready, isFalse);
    const key = 'sample11';
    await Future.wait([for (var i = 0; i < 5; i++) engine.prepareSource(key)]);
    expect(engine.ready, isTrue, reason: engine.error);
    expect(engine.eval('globalThis.started'), 1);
    expect(engine.eval('Object.keys(ComicSource.sources).length'), 1);
    final loader = VeneraSourceLoader();
    final first = await loader.explore(key);
    expect(first.items.map((e) => e.id), ['book1', 'special']);
    expect(first.totalPages, 2);
    final second = await loader.explore(key, page: 2);
    expect(second.items.single.id, 'book2');
    expect(second.totalPages, 2);
    expect((await loader.explorePartition(key, 1)).totalPages, 1);
    expect((await loader.explorePartition(key, 0, page: 2)).items.single.id, 'book2');
    const category = VeneraCategoryItem(part: 'group', name: 'cat', param: '');
    final third = await loader.categoryComics(key, category, page: 3);
    expect(third.items.single.id, 'cat3');
    expect(third.totalPages, 3);
    expect((await loader.search(key, 'demo', page: 2)).items.single.id, 'demo2');
  });
}
