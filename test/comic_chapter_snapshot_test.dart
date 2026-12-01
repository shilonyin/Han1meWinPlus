// 回归测试：看过的漫画，章节目录要能从磁盘快照直接读到，不必等网络。
//
// 背景：`ComicRepository.detail` 只在章节接口**失败**时才读快照，平时每次进
// 详情都重新拉一遍 eps。但打开一本看过的书是最常见的操作，目录几乎不会变。
// 现在 `cachedChapters` 让详情页先用快照渲染、再走网络刷新，和首页
//「先用缓存、后台刷新」是同一个思路。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/platform_paths.dart';
import 'package:han1me_win_plus/src/data/local/comic_store.dart';
import 'package:han1me_win_plus/src/domain/models/comic.dart';

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('comic_chapter_');
    debugAppStorageRoot = temp.path;
  });

  tearDown(() async {
    debugAppStorageRoot = null;
    if (await temp.existsSync()) await temp.delete(recursive: true);
  });

  const chapters = [
    ComicChapter(id: 'c1', number: '1', title: '第一话', language: 'zh', pages: 20),
    ComicChapter(id: 'c2', number: '2', title: '第二话', language: 'zh', pages: 22),
  ];

  test('写入快照后能原样读回', () async {
    final cache = ComicChapterCache();
    await cache.write('book-1', chapters);

    final read = await cache.read('book-1');

    expect(read?.map((c) => c.id), ['c1', 'c2']);
    expect(read?.map((c) => c.title), ['第一话', '第二话']);
  });

  test('没有快照时返回 null，而不是空列表或抛错', () async {
    final cache = ComicChapterCache();

    expect(await cache.read('never-seen'), isNull);
  });

  test('快照跨实例可见：详情页与仓库各自 new 也能命中', () async {
    await ComicChapterCache().write('book-2', chapters);

    final fromAnother = await ComicChapterCache().read('book-2');

    expect(fromAnother?.length, 2);
  });
}
