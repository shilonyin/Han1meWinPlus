// 回归测试：看过的漫画，详情页先用磁盘上的章节快照渲染，再走网络刷新。
//
// 背景：`comicDetailProvider` 原先只等网络。冷启动后进一本看过的书，要等
// 详情接口回来才看到目录；但目录已经落在 `ComicChapterCache` 里了。
// 现在同一个 provider 先交快照、网络回来后替换成完整数据，和首页
//「先用缓存、后台刷新」是同一个思路。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/features/comics/comic_detail_snapshot.dart';
import 'package:han1me_win_plus/src/domain/models/comic.dart';

ComicDetail _full() => const ComicDetail(
  id: 'b1',
  title: '完整数据',
  coverUrl: 'https://example.invalid/c.jpg',
  pageCount: 30,
  tags: [],
  imageUrls: ['https://example.invalid/1.jpg'],
  chapters: [
    ComicChapter(id: 'c1', number: '1', title: '第一话', language: 'zh', pages: 30),
  ],
);

void main() {
  test('有快照时先交快照，网络回来后替换成完整数据', () async {
    final network = Completer<ComicDetail>();
    final snapshot = await ComicDetailSnapshot.load(
      'b1',
      cached: () async => [
        const ComicChapter(id: 'c1', number: '1', title: '第一话', language: 'zh', pages: 30),
        const ComicChapter(id: 'c2', number: '2', title: '第二话', language: 'zh', pages: 28),
      ],
      fresh: () => network.future,
    );

    // 快照立刻可用：目录能点，标题和封面先留空，等网络回来补上。
    expect(snapshot.detail.chapters.map((c) => c.id), ['c1', 'c2']);
    expect(snapshot.isSnapshot, isTrue);

    network.complete(_full());
    final refreshed = await snapshot.network;
    expect(refreshed.title, '完整数据');
    expect(refreshed.chapters.length, 1);
  });

  test('没有快照时直接等网络，不交空壳', () async {
    // 没有快照时 load() 会一直等到网络返回，所以网络得先就绪。
    final snapshot = await ComicDetailSnapshot.load(
      'b2',
      cached: () async => null,
      fresh: () async => _full(),
    );

    expect(snapshot.isSnapshot, isFalse);
    expect(snapshot.detail.title, '完整数据');
    expect((await snapshot.network).title, '完整数据');
  });

  test('有快照时没人等网络，源站失败也不冒未处理异常', () async {
    // 界面拿到快照就去渲染了，不会 await network。若不给这个 Future 的错误
    // 一个归属，它会冒成未处理异步异常。这里只验证 load() 能干净返回，
    // 并让事件循环转一圈：真有未处理异常，测试框架会直接判失败。
    final snapshot = await ComicDetailSnapshot.load(
      'b4',
      cached: () async => [
        const ComicChapter(id: 'c1', number: '1', title: '', language: '', pages: 0),
      ],
      fresh: () => Future<ComicDetail>.error(StateError('源站 502')),
    );
    await Future<void>.delayed(Duration.zero);

    expect(snapshot.isSnapshot, isTrue);
    expect(snapshot.detail.chapters.length, 1);
  });

  test('网络失败时保留快照，目录仍可看', () async {
    final snapshot = await ComicDetailSnapshot.load(
      'b3',
      cached: () async => [
        const ComicChapter(id: 'c1', number: '1', title: '', language: '', pages: 0),
      ],
      fresh: () => Future<ComicDetail>.error(StateError('源站 502')),
    );

    expect(snapshot.detail.chapters.length, 1);
    await expectLater(snapshot.network, throwsStateError);
  });
}
