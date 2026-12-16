import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/data/han1me_repository.dart';
import 'package:han1me_win_plus/src/data/local/home_cache.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_api.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_http_client.dart';
import 'package:han1me_win_plus/src/data/remote/jav/jav_api.dart';
import 'package:han1me_win_plus/src/domain/models/account.dart';
import 'package:han1me_win_plus/src/domain/models/video.dart';
import 'package:han1me_win_plus/src/features/account/account_controller.dart';
import 'package:han1me_win_plus/src/features/explore/explore_controller.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';

class _StubSettings extends SettingsController {
  void changeSite() => state = const AsyncData(AppSettings(baseUrl: 'https://b.invalid'));

  @override
  Future<AppSettings> build() async => AppSettings();
}

class _EmptyAccount extends AccountController {
  @override
  Future<Account?> build() async => null;
}

class _RecordingHomeCache extends HomeCache {
  final writes = <HomeFeed>[];

  @override
  Future<HomeFeed?> read(String baseUrl, String? accountId) async => null;

  @override
  Future<void> write(String baseUrl, String? accountId, HomeFeed feed) async {
    writes.add(feed);
  }
}

class _FakeRepository extends Han1meRepository {
  _FakeRepository(this.feed)
      : super(Han1meApi(Han1meHttpClient()), JavApi(Han1meHttpClient()));

  HomeFeed feed;
  void Function(int index, HomeSection section)? onSectionFilled;

  @override
  Future<HomeFeed> home(
    String baseUrl, {
    void Function(int index, HomeSection section)? onSectionFilled,
    int minRailItems = Han1meApi.defaultRailItems,
  }) async {
    this.onSectionFilled = onSectionFilled;
    return feed;
  }
}

VideoCard _card(String id) =>
    VideoCard(id: id, title: id, coverUrl: 'https://example.com/$id.jpg');

void main() {
  testWidgets('切站后旧分区回调不能覆盖同名分区或替换帧末的缓存', (tester) async {
    HomeFeed feed(String id) => HomeFeed(sections: [
      HomeSection(title: '同名分区', videos: [_card(id)]),
    ]);
    final repository = _FakeRepository(feed('a'));
    final cache = _RecordingHomeCache();
    final settings = _StubSettings();
    final container = ProviderContainer(overrides: [
      settingsProvider.overrideWith(() => settings),
      accountProvider.overrideWith(_EmptyAccount.new),
      han1meRepositoryProvider.overrideWithValue(repository),
      homeCacheProvider.overrideWithValue(cache),
    ]);
    addTearDown(container.dispose);
    await container.read(homeSectionsProvider.future);
    await tester.pump();
    cache.writes.clear();
    final oldFill = repository.onSectionFilled!;
    settings.changeSite();
    repository.feed = feed('b');
    container.read(homeSectionsProvider.notifier).clear();
    container.invalidate(homeSectionsProvider);
    await container.read(homeSectionsProvider.future);
    oldFill(0, feed('stale').sections.first);
    await tester.pump(const Duration(milliseconds: 1));
    expect(container.read(homeSectionsProvider).requireValue.sections.first.videos.first.id, 'b');
    expect(cache.writes.single.sections.first.videos.first.id, 'b');
  });

  testWidgets('同一帧多个分区补齐只写一次首页缓存', (tester) async {
    final initial = HomeFeed(
      sections: [
        HomeSection(title: 'A', videos: [_card('a1')]),
        HomeSection(title: 'B', videos: [_card('b1')]),
      ],
    );
    final repository = _FakeRepository(initial);
    final cache = _RecordingHomeCache();
    final container = ProviderContainer(
      overrides: [
        settingsProvider.overrideWith(_StubSettings.new),
        accountProvider.overrideWith(_EmptyAccount.new),
        han1meRepositoryProvider.overrideWithValue(repository),
        homeCacheProvider.overrideWithValue(cache),
      ],
    );
    addTearDown(container.dispose);

    final ready = container.read(homeSectionsProvider.future);
    await tester.pump();
    await ready;
    await tester.pump();
    cache.writes.clear();

    repository.onSectionFilled!(
      0,
      HomeSection(title: 'A', videos: [_card('a1'), _card('a2')]),
    );
    repository.onSectionFilled!(
      1,
      HomeSection(title: 'B', videos: [_card('b1'), _card('b2')]),
    );
    expect(cache.writes, isEmpty, reason: '分区补齐在帧末统一落盘');

    await tester.pump();
    expect(cache.writes, hasLength(1));
    expect(cache.writes.single.sections[0].videos, hasLength(2));
    expect(cache.writes.single.sections[1].videos, hasLength(2));
  });
}
