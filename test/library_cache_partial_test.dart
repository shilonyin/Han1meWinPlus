// 回归：「没拉到」不能覆盖本地清单。
//
// 背景：站点被 Cloudflare 拦下时 403 会走 WebView 代取，代取到的是错误页 /
// 登录页，解析出 0 张卡片 —— 于是 `cacheRemote` 判定「拉到了，是空的」，
// 把本地收藏整体清掉。实测发生过，60 条收藏一夜归零。
//
// 这个文件钉住 `cacheRemote` 的行为：`remote.failed` 里记着的分区保持本地原样，
// 只有真拉到（哪怕是空列表）的分区才覆盖。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/local/json_store.dart';
import 'package:han1me_win_plus/src/data/local/library_repository.dart';
import 'package:han1me_win_plus/src/data/local/watch_repository.dart';
import 'package:han1me_win_plus/src/domain/models/library.dart';

void main() {
  late Directory temp;
  late ProviderContainer container;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('lib_partial_failure');
    final store = JsonStore(directory: temp);
    container = ProviderContainer(
      overrides: [
        libraryRepositoryProvider.overrideWithValue(LibraryRepository(store)),
        watchProvider.overrideWith(() => WatchController(store: store)),
      ],
    );
  });

  tearDown(() {
    container.dispose();
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  /// 直接写一份本地清单，模拟用户已经攒了东西。
  Future<void> seedLocal() async {
    final file = File('${temp.path}/following_store.json');
    await file.writeAsString(jsonEncode({
      'watchLater': [
        {'videoCode': 'w1', 'title': '稍后看 1', 'addedAt': 1},
      ],
      'favorites': [
        {'videoCode': 'f1', 'title': '收藏 1', 'addedAt': 1},
        {'videoCode': 'f2', 'title': '收藏 2', 'addedAt': 2},
      ],
      'playlists': [],
      'subscribedArtists': [],
      'subscriptionVideos': {},
    }));
    // 让 controller 读一遍，state 里才是这份数据。
    await container.read(libraryProvider.future);
    container.invalidate(libraryProvider);
    await container.read(libraryProvider.future);
  }

  RemoteLibrary remote({Set<String> failed = const {}}) => RemoteLibrary(
        watchLater: const [],
        favorites: const [],
        playlists: const [],
        subscriptionArtists: const [],
        subscriptions: const [],
        history: const [],
        failed: failed,
      );

  test('收藏分区没拉到：本地收藏原样保留', () async {
    await seedLocal();
    await container.read(libraryProvider.notifier).cacheRemote(remote(failed: {'favorites'}));

    final state = container.read(libraryProvider).valueOrNull!;
    expect(state.favorites.map((item) => item.videoCode), ['f1', 'f2'], reason: '没拉到的分区不能用空列表覆盖');
  });

  test('收藏分区真拉到且为空：照实清空', () async {
    await seedLocal();
    await container.read(libraryProvider.notifier).cacheRemote(remote());

    final state = container.read(libraryProvider).valueOrNull!;
    expect(state.favorites, isEmpty, reason: '「拉到空」和「没拉到」是两回事，前者要照实清空');
  });

  test('只失败一个分区：其余分区照常更新', () async {
    await seedLocal();
    await container.read(libraryProvider.notifier).cacheRemote(
          RemoteLibrary(
            watchLater: const [FollowingVideo(videoCode: 'w9', title: '新的', addedAt: 9)],
            favorites: const [],
            playlists: const [],
            subscriptionArtists: const [],
            subscriptions: const [],
            history: const [],
            failed: {'favorites'},
          ),
        );

    final state = container.read(libraryProvider).valueOrNull!;
    expect(state.watchLater.map((item) => item.videoCode), ['w9'], reason: '拉到的分区要更新');
    expect(state.favorites.map((item) => item.videoCode), ['f1', 'f2'], reason: '没拉到的分区保持原样');
  });
}
