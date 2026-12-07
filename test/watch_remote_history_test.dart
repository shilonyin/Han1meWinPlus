// 回归测试：站点观看历史并进本地历史。
//
// 站点历史（`/user/{id}/histories`）只有「看过哪部」，本地历史还有「看了多久」。
// `cacheRemote` 以前拿到 `remote.history` 直接丢掉，历史页因此只有本机记录。
// 这里守住合并的三条规则：
//   · 本地已有的同一部片子保留本地的观看时长，只补封面；
//   · 本地没有的才新建，且能认出是站点来的；
//   · 同一批站点记录重复合并不会把历史翻倍。
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/data/local/json_store.dart';
import 'package:han1me_win_plus/src/data/local/library_repository.dart';
import 'package:han1me_win_plus/src/data/local/watch_repository.dart';
import 'package:han1me_win_plus/src/domain/models/library.dart';

void main() {
  late Directory sandbox;
  late ProviderContainer container;
  late WatchController controller;

  setUp(() {
    // 每次测试一个临时目录，不碰真实的 %APPDATA%。
    sandbox = Directory.systemTemp.createTempSync('watch_history_test');
    container = ProviderContainer(overrides: [
      watchProvider.overrideWith(() => WatchController(store: JsonStore(directory: sandbox))),
    ]);
    controller = container.read(watchProvider.notifier);
  });

  tearDown(() {
    container.dispose();
    if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
  });

  /// 读当前状态：AsyncNotifier 的 `future` 要在容器里才有 ref。
  Future<WatchState> state() => container.read(watchProvider.future);

  test('本地没有的片子：按站点记录新建，能认出是站点来的', () async {
    await controller.mergeRemoteHistory(const [
      FollowingVideo(videoCode: 'v1', title: '第一集', addedAt: 1700000000000, duration: '16:29', coverUrl: 'https://x/1.jpg'),
    ]);
    final items = (await state()).histories;
    expect(items, hasLength(1));
    expect(items.single.videoCode, 'v1');
    expect(items.single.id, 'site:v1', reason: 'id 带 site: 前缀，删除时能看出是站点来的');
    expect(items.single.watchedMs, 989000, reason: '16:29 → 989 秒');
    expect(items.single.coverUrl, 'https://x/1.jpg');
    // 日期按**本地**时区取（历史页按本地日期分组），所以期望值也用同一套算式推出来，
    // 不写死一个日期 —— 否则测试结果会跟着机器时区变。
    final when = DateTime.fromMillisecondsSinceEpoch(1700000000000);
    expect(items.single.date, '${when.year}-${when.month.toString().padLeft(2, '0')}-${when.day.toString().padLeft(2, '0')}');
  });

  test('本地已有的片子：保留本地的观看时长，只补封面', () async {
    await controller.addTime('v1', '第一集', 60000);
    final local = (await state()).histories.single;
    expect(local.watchedMs, 60000);

    await controller.mergeRemoteHistory(const [
      FollowingVideo(videoCode: 'v1', title: '第一集', addedAt: 1700000000000, duration: '16:29', coverUrl: 'https://x/1.jpg'),
    ]);
    final merged = (await state()).histories;
    expect(merged, hasLength(1), reason: '同一部片子不该出现两条');
    expect(merged.single.id, local.id, reason: '保留本地的 id');
    expect(merged.single.watchedMs, 60000, reason: '本地看了多久，站点不知道，不能被覆盖');
    expect(merged.single.coverUrl, 'https://x/1.jpg', reason: '本地没有封面时补上站点的');
  });

  test('重复合并不把历史翻倍', () async {
    const remote = [
      FollowingVideo(videoCode: 'v1', title: '第一集', addedAt: 1700000000000),
      FollowingVideo(videoCode: 'v2', title: '第二集', addedAt: 1700000100000),
    ];
    await controller.mergeRemoteHistory(remote);
    await controller.mergeRemoteHistory(remote);
    expect((await state()).histories, hasLength(2));
  });

  test('本地记录与站点记录并存，站点记录排在它自己的时间上', () async {
    await controller.addTime('local', '本地看过的', 30000);
    await controller.mergeRemoteHistory(const [
      FollowingVideo(videoCode: 'v1', title: '第一集', addedAt: 1700000000000),
    ]);
    final items = (await state()).histories;
    expect(items, hasLength(2));
    // 按时间升序存（历史页自己倒序显示）。
    expect(items.map((item) => item.videoCode), ['v1', 'local']);
  });

  test('解析不出的时长按 0 处理，不让一条记录变成负数或崩溃', () async {
    await controller.mergeRemoteHistory(const [
      FollowingVideo(videoCode: 'v1', title: '第一集', addedAt: 1, duration: '未知'),
      FollowingVideo(videoCode: 'v2', title: '第二集', addedAt: 2, duration: null),
    ]);
    final items = (await state()).histories;
    expect(items.map((item) => item.watchedMs), [0, 0]);
  });

  test('空列表不改动本地历史', () async {
    await controller.addTime('v1', '第一集', 60000);
    await controller.mergeRemoteHistory(const []);
    expect((await state()).histories, hasLength(1));
  });

  test('cacheRemote 会把站点历史交给 watchProvider', () async {
    // 这条是之前丢数据的那一处：拿到的 history 必须真的落到本地历史里。
    final scoped = ProviderContainer(overrides: [
      watchProvider.overrideWith(() => WatchController(store: JsonStore(directory: sandbox))),
      libraryProvider.overrideWith(() => LibraryController()),
    ]);
    addTearDown(scoped.dispose);
    await scoped.read(watchProvider.future);
    await scoped.read(libraryProvider.future);
    await scoped.read(libraryProvider.notifier).cacheRemote(const RemoteLibrary(
      watchLater: [],
      favorites: [],
      playlists: [],
      subscriptionArtists: [],
      subscriptions: [],
      history: [FollowingVideo(videoCode: 'v1', title: '第一集', addedAt: 1700000000000)],
    ));
    final histories = scoped.read(watchProvider).valueOrNull?.histories ?? const [];
    expect(histories.map((item) => item.videoCode), ['v1'], reason: '站点历史不再被丢弃');
  });

  group('没拉到的分区不能清空本地', () {
    // 实测发生过：一次网络抖动让四个页面都取不到，cacheRemote 拿空列表整体覆盖，
    // 60 条收藏一夜归零。这里守住「没拉到」与「拉到空」的区别。

    late ProviderContainer scoped;

    Future<void> seed() async {
      scoped = ProviderContainer(overrides: [
        watchProvider.overrideWith(() => WatchController(store: JsonStore(directory: sandbox))),
        libraryProvider.overrideWith(() => LibraryController()),
      ]);
      addTearDown(scoped.dispose);
      await scoped.read(watchProvider.future);
      await scoped.read(libraryProvider.future);
      // 先放一份本地数据。
      await scoped.read(libraryProvider.notifier).replace(const LibraryState(
        watchLater: [FollowingVideo(videoCode: 'w1', title: '稍后', addedAt: 1)],
        favorites: [FollowingVideo(videoCode: 'f1', title: '收藏', addedAt: 1)],
        artists: [SubscribedArtist(id: 'a1', name: '作者', addedAt: 1)],
      ));
      await scoped.read(watchProvider.notifier).addTime('h1', '看过的', 60000);
    }

    test('全部分区都失败：本地数据原样保留', () async {
      await seed();
      await scoped.read(libraryProvider.notifier).cacheRemote(const RemoteLibrary(
        watchLater: [],
        favorites: [],
        playlists: [],
        subscriptionArtists: [],
        subscriptions: [],
        history: [],
        failed: {'watchLater', 'favorites', 'playlists', 'artists', 'history'},
      ));
      final library = scoped.read(libraryProvider).valueOrNull!;
      expect(library.favorites.map((item) => item.videoCode), ['f1'], reason: '收藏不能被空列表盖掉');
      expect(library.watchLater.map((item) => item.videoCode), ['w1']);
      expect(library.artists.map((item) => item.id), ['a1']);
      final histories = scoped.read(watchProvider).valueOrNull?.histories ?? const [];
      expect(histories.map((item) => item.videoCode), ['h1'], reason: '本地历史不能被清空');
    });

    test('只有收藏分区失败：别的分区照常更新，收藏保留', () async {
      await seed();
      await scoped.read(libraryProvider.notifier).cacheRemote(const RemoteLibrary(
        watchLater: [FollowingVideo(videoCode: 'w2', title: '新的稍后', addedAt: 2)],
        favorites: [],
        playlists: [],
        subscriptionArtists: [],
        subscriptions: [],
        history: [],
        failed: {'favorites'},
      ));
      final library = scoped.read(libraryProvider).valueOrNull!;
      expect(library.favorites.map((item) => item.videoCode), ['f1'], reason: '失败的分区保留本地');
      expect(library.watchLater.map((item) => item.videoCode), ['w2'], reason: '成功的分区照常更新');
    });

    test('站点确实返回空（不是失败）：照实清空', () async {
      await seed();
      await scoped.read(libraryProvider.notifier).cacheRemote(const RemoteLibrary(
        watchLater: [],
        favorites: [],
        playlists: [],
        subscriptionArtists: [],
        subscriptions: [],
        history: [],
      ));
      final library = scoped.read(libraryProvider).valueOrNull!;
      expect(library.favorites, isEmpty, reason: '站点上真的没有了，就该清空');
    });
  });
}
