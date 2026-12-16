import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_api.dart';
import 'package:han1me_win_plus/src/domain/models/search_query.dart';
import 'package:han1me_win_plus/src/domain/models/video.dart';
import 'package:han1me_win_plus/src/features/search/search_controller.dart';

void main() {
  test('卡住的作者详情会超时并被忽略，避免搜索页一直转圈', () async {
    final items = <VideoCard>[
      const VideoCard(id: 'ok', title: 'ok', coverUrl: ''),
      const VideoCard(id: 'slow', title: 'slow', coverUrl: ''),
      const VideoCard(id: 'other', title: 'other', coverUrl: ''),
    ];

    final result = await verifyAuthorMatches(
      items: items,
      expectedAuthor: 'alice',
      detailLoader: (id) async {
        switch (id) {
          case 'ok':
            return const VideoDetail(
              id: 'ok',
              title: 'ok',
              artist: 'alice',
              tags: [],
              sources: [],
              playlist: [],
              related: [],
            );
          case 'slow':
            await Future<void>.delayed(const Duration(milliseconds: 200));
            return const VideoDetail(
              id: 'slow',
              title: 'slow',
              artist: 'alice',
              tags: [],
              sources: [],
              playlist: [],
              related: [],
            );
          default:
            return const VideoDetail(
              id: 'other',
              title: 'other',
              artist: 'bob',
              tags: [],
              sources: [],
              playlist: [],
              related: [],
            );
        }
      },
      timeout: const Duration(milliseconds: 50),
    );

    expect(result.map((video) => video.id), ['ok']);
  });

  test('改排序立即清空旧分页和在途结果，即使新条件只有一页', () async {
    final request = SearchRouteRequest();
    final latePage = Completer<SearchResult>();
    final container = ProviderContainer(overrides: [
      searchPageLoaderProvider(request).overrideWithValue((query, page) async {
        if (page == 3) return latePage.future;
        return const SearchResult(
          items: [VideoCard(id: 'second', title: 'second', coverUrl: '')],
          page: 2,
          totalPages: 3,
        );
      }),
    ]);
    addTearDown(container.dispose);
    final more = searchMoreResultsProvider(request);
    final subscription = container.listen(more, (_, __) {});
    addTearDown(subscription.close);
    final first = searchQueryProvider(request);
    container.read(first.notifier).text('海岸');
    final query = container.read(first);
    final controller = container.read(more.notifier);
    await controller.next(query, totalPages: 3);
    expect(container.read(more).requireValue.single.id, 'second');
    final pending = controller.next(query, totalPages: 3);
    container.read(first.notifier).sort('最新上市');
    expect(container.read(more).requireValue, isEmpty);
    expect(controller.page, 1);
    latePage.complete(const SearchResult(
      items: [VideoCard(id: 'third', title: 'third', coverUrl: '')],
      page: 3,
      totalPages: 3,
    ));
    await pending;
    expect(container.read(more).requireValue, isEmpty);
    expect(controller.page, 1);
  });

  test('切换查询后，旧分页成功回包不能写入新列表', () async {
    final request = SearchRouteRequest();
    final pending = <String, Completer<SearchResult>>{};
    final container = ProviderContainer(overrides: [
      searchPageLoaderProvider(request).overrideWithValue((query, page) {
        final completer = Completer<SearchResult>();
        pending[query.text] = completer;
        return completer.future;
      }),
    ]);
    addTearDown(container.dispose);
    final subscription = container.listen(
      searchMoreResultsProvider(request),
      (_, __) {},
    );
    addTearDown(subscription.close);
    final controller = container.read(searchMoreResultsProvider(request).notifier);
    await container.read(searchMoreResultsProvider(request).future);

    final oldRequest = controller.next(const SearchQuery(text: 'A'), totalPages: 3);
    await Future<void>.delayed(Duration.zero);
    await controller.next(const SearchQuery(text: 'B'), totalPages: 3);
    pending['A']!.complete(const SearchResult(
      items: [VideoCard(id: 'old-a', title: 'old-a', coverUrl: '')],
      page: 2,
      totalPages: 3,
    ));
    await oldRequest;

    expect(controller.state.valueOrNull, isEmpty);
    expect(controller.page, 1);

    final newRequest = controller.next(const SearchQuery(text: 'B'), totalPages: 3);
    await Future<void>.delayed(Duration.zero);
    pending['B']!.complete(const SearchResult(
      items: [VideoCard(id: 'new-b', title: 'new-b', coverUrl: '')],
      page: 2,
      totalPages: 3,
    ));
    await newRequest;
    expect(controller.state.valueOrNull?.map((item) => item.id), ['new-b']);
  });

  test('切换查询后，旧分页异常回包不能覆盖新状态', () async {
    final request = SearchRouteRequest();
    final pending = <String, Completer<SearchResult>>{};
    final container = ProviderContainer(overrides: [
      searchPageLoaderProvider(request).overrideWithValue((query, page) {
        final completer = Completer<SearchResult>();
        pending[query.text] = completer;
        return completer.future;
      }),
    ]);
    addTearDown(container.dispose);
    final subscription = container.listen(
      searchMoreResultsProvider(request),
      (_, __) {},
    );
    addTearDown(subscription.close);
    final controller = container.read(searchMoreResultsProvider(request).notifier);
    await container.read(searchMoreResultsProvider(request).future);

    final oldRequest = controller.next(const SearchQuery(text: 'A'), totalPages: 3);
    await Future<void>.delayed(Duration.zero);
    await controller.next(const SearchQuery(text: 'B'), totalPages: 3);
    pending['A']!.completeError(StateError('old failure'));
    await oldRequest;

    expect(controller.state.hasError, isFalse);
  });
}
