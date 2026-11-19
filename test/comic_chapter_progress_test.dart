import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/local/comic_store.dart';
import 'package:han1me_win_plus/src/domain/models/comic.dart';

void main() {
  test('章节进度序列化往返', () {
    final state = ComicReaderState(
      progress: {'m1': 5},
      chapterProgress: {'m1:c1': 3, 'm1:c2': 9},
    );
    final restored = ComicReaderState.fromJson(state.toJson());
    expect(restored.progress['m1'], 5);
    expect(restored.chapterProgress['m1:c1'], 3);
    expect(restored.chapterProgress['m1:c2'], 9);
  });

  test('旧配置没有 chapterProgress 时兼容', () {
    final restored = ComicReaderState.fromJson({
      'mode': 1,
      'background': 'black',
      'progress': {'m1': 7},
    });
    expect(restored.chapterProgress, isEmpty);
    expect(restored.progress['m1'], 7);
  });

  test('章节目录序列化往返', () {
    const chapter = ComicChapter(id: 'c1', number: '1', title: '第一章', language: 'en', pages: 20);
    expect(ComicChapter.fromJson(chapter.toJson()).id, 'c1');
  });

  test('每书阅读器配置覆盖序列化往返', () {
    final state = ComicReaderState(overrides: {
      'm1': {'mode': 2, 'background': 'white'},
    });
    final restored = ComicReaderState.fromJson(state.toJson());
    expect(restored.overrides['m1']?['mode'], 2);
    expect(restored.overrides['m1']?['background'], 'white');
  });

  test('旧配置没有 overrides 时兼容', () {
    final restored = ComicReaderState.fromJson({'progress': {}});
    expect(restored.overrides, isEmpty);
  });

  test('切章节时 copyWith 带上章节 id 且不改原对象', () {
    final base = ComicDetail(
      id: 'm1',
      title: 'x',
      coverUrl: '',
      pageCount: 10,
      tags: const [],
      imageUrls: const ['a'],
    );
    final next = base.copyWith(
      imageUrls: const ['b'],
      pageCount: 1,
      currentChapterId: 'c2',
    );
    expect(next.currentChapterId, 'c2');
    expect(next.imageUrls, ['b']);
    expect(base.currentChapterId, isNull);
  });
}
