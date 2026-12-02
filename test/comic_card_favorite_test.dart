// 回归测试：阅读区卡片不能每张都订阅整个书库。
//
// 背景：`_ComicGridCard.build` 原先 `ref.watch(comicLibraryProvider)`，再对
// 收藏列表做 `any()`。30 张卡 = 30 个订阅 + 30 次线性扫描；书库一变，
// 30 张卡全部重建。这是全屏滚动卡顿的第二大原因（第一是封面解码过大）。
// 现在用 `select` 只订阅「这本书是否在收藏里」，别本书的收藏变化不会重建它。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/local/comic_store.dart';
import 'package:han1me_win_plus/src/domain/models/comic.dart';
import 'package:han1me_win_plus/src/features/reading/comic_card_favorite.dart';

void main() {
  const a = ComicCard(id: 'a', title: '甲', coverUrl: '');
  const b = ComicCard(id: 'b', title: '乙', coverUrl: '');

  test('select 只看这本书是否收藏，书库里别的条目变化不触发重建', () async {
    final container = ProviderContainer(
      overrides: [
        comicLibraryProvider.overrideWith(_FakeLibrary.new),
      ],
    );
    addTearDown(container.dispose);

    var builds = 0;
    Widget probe() => Consumer(
          builder: (context, ref, _) {
            builds += 1;
            final saved = ref.watch(isComicSavedProvider(a.id));
            return Text('saved=$saved');
          },
        );

    // AsyncNotifier 的 build() 是异步的，先等书库就绪再订阅。
    await container.read(comicLibraryProvider.future);

    // 先订阅「a 是否收藏」。
    final sub = container.listen(isComicSavedProvider(a.id), (_, __) {});
    expect(sub.read(), isTrue);

    // 往书库里加一本无关的书：a 的收藏状态没变，不该触发通知。
    container.read(comicLibraryProvider.notifier).state =
        const AsyncData(ComicLibraryState(favorites: [a, b]));

    expect(sub.read(), isTrue);
    expect(builds, 0);
    sub.close();
  });

  test('收藏 100 本时，查询末尾那本仍是 true', () async {
    final many = [
      for (var i = 0; i < 99; i++)
        ComicCard(id: 'c$i', title: '第$i本', coverUrl: ''),
      const ComicCard(id: 'last', title: '最后一本', coverUrl: ''),
    ];
    final container = ProviderContainer(
      overrides: [
        comicLibraryProvider.overrideWith(_FakeLibrary.new),
      ],
    );
    addTearDown(container.dispose);

    await container.read(comicLibraryProvider.future);
    container.read(comicLibraryProvider.notifier).state =
        AsyncData(ComicLibraryState(favorites: many));

    expect(container.read(isComicSavedProvider('last')), isTrue);
    expect(container.read(isComicSavedProvider('c0')), isTrue);
    expect(container.read(isComicSavedProvider('missing')), isFalse);
  });
}

class _FakeLibrary extends ComicLibraryController {
  @override
  Future<ComicLibraryState> build() async =>
      const ComicLibraryState(favorites: [ComicCard(id: 'a', title: '甲', coverUrl: '')]);
}
