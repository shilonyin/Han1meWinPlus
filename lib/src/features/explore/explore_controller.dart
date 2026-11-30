import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_logger.dart';
import '../../data/han1me_repository.dart';
import '../../data/local/home_cache.dart';
import '../../data/local/preferences_store.dart';
import '../../domain/models/video.dart';
import '../account/account_controller.dart';
import '../settings/settings_controller.dart';

final homeCacheProvider = Provider((_) => HomeCache());
final homeSectionsProvider = AsyncNotifierProvider<HomeSectionsController, HomeFeed>(HomeSectionsController.new);

/// 切换站点（或换账号、改镜像、清缓存）后重新取首页。
///
/// 只 `invalidate` 是不够的：Riverpod 会把旧值当作新 `AsyncLoading` 的 previous 保留下来，
/// 首页又是用 `when(skipLoadingOnReload: true)` 画的，于是它继续显示**上一个站点**的卡片；
/// 而新站点往往要走 WebView 代取，要等好几秒——用户看到的就是「换了源首页却没变化、
/// 不加载该源的内容」。先把状态清成没有数据的 loading，界面才会老实地转圈。
void resetHomeFeed(WidgetRef ref) {
  ref.read(homeSectionsProvider.notifier).clear();
  ref.invalidate(homeSectionsProvider);
}

/// Bumped every time the feed is fetched again, so the rows can drop the extra
/// pages they accumulated while scrolling and start over from the first page.
final homeRefreshTokenProvider = StateProvider<int>((_) => 0);

/// 首屏缓存里每个分区可能只有 12 张（补拉结果还没写回）。
/// 用已经落盘的补充卡片就地补齐，让「打开即铺满」，不用等后台刷新回来。
Future<HomeFeed> fillCachedRailExtras(HomeFeed cached, String baseUrl) async {
  const minRailItems = 24;
  const prefix = 'rail_extra_v1:';
  final store = PreferencesStore.instance;
  final sections = <HomeSection>[];
  for (final section in cached.sections) {
    final more = section.moreUrl;
    if (section.videos.length >= minRailItems || more == null || more.isEmpty) {
      sections.add(section);
      continue;
    }
    try {
      final raw = await store.getString('$prefix$baseUrl|$more');
      if (raw == null) {
        sections.add(section);
        continue;
      }
      final decoded = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final ts = decoded['ts'] as int? ?? 0;
      if (DateTime.now().millisecondsSinceEpoch - ts >
          const Duration(hours: 6).inMilliseconds) {
        sections.add(section);
        continue;
      }
      final items = (decoded['items'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => VideoCard.fromJson(Map<String, dynamic>.from(item)))
          .toList();
      final seen = section.videos.map((video) => video.id).toSet();
      final merged = <VideoCard>[...section.videos];
      for (final video in items) {
        if (merged.length >= minRailItems) break;
        if (seen.add(video.id)) merged.add(video);
      }
      sections.add(
        HomeSection(
          title: section.title,
          videos: merged,
          moreUrl: section.moreUrl,
          isFeatured: section.isFeatured,
        ),
      );
    } catch (_) {
      sections.add(section);
    }
  }
  return HomeFeed(sections: sections, featured: cached.featured);
}

class HomeSectionsController extends AsyncNotifier<HomeFeed> {
  @override
  Future<HomeFeed> build() async {
    ref.listen(accountProvider, (previous, next) {
      if (previous?.valueOrNull?.id != next.valueOrNull?.id) ref.invalidateSelf();
    });
    // 只读一次，不用 watch：watch 会在账号状态每次变化（loading → data、统计数据
    // 刷新）时重建整个首页，而上面对 [accountProvider] 的 listen 已经负责在
    // **登录身份真的变了**时 invalidate。两套一起用就是双触发 —— 实测冷启动后
    // 十几秒内把首页 `/` 完整拉了 4 次，每次都和别的请求抢同一条代理。
    final account = await ref.read(accountProvider.future);
    final settings = await ref.read(settingsProvider.future);
    final cached = await ref.read(homeCacheProvider).read(settings.homeBaseUrl, account?.id);
    if (cached != null) {
      // 先拿缓存渲染，再后台刷新。这里必须是「即发即忘」（不能让首屏等网络），
      // 所以异常得自己接住 —— 漏出去没人接的话会直接弹到界面上。
      unawaited(refresh().catchError((_) => cached));
      return fillCachedRailExtras(cached, settings.homeBaseUrl);
    }
    return refresh();
  }

  /// 首屏先出首页给的卡片，各分区的补充卡片到了再逐行补进去。
  ///
  /// 原来等全部补齐才落定：补齐要走 6–8 个分类页、且共用一条串行代取队列，
  /// 首屏被最慢的分区拖住。返回的是补齐前的快照，所以调用方 await 到首屏即可。
  Future<HomeFeed> refresh() async {
    final watch = Stopwatch()..start();
    final account = await ref.read(accountProvider.future);
    final settings = await ref.read(settingsProvider.future);
    var filled = 0;
    final feed = await ref.read(han1meRepositoryProvider).home(
      settings.homeBaseUrl,
      onSectionFilled: (index, section) {
        filled++;
        AppLogger.instance.info('[home] section filled: #$index +${section.videos.length} at ${watch.elapsedMilliseconds}ms', tag: 'home');
        _applySectionFill(settings.homeBaseUrl, account?.id, index, section);
      },
    );
    await ref.read(homeCacheProvider).write(settings.homeBaseUrl, account?.id, feed);
    state = AsyncData(feed);
    ref.read(homeRefreshTokenProvider.notifier).state++;
    // 与 `[startup]` 同一风格的常驻埋点：首屏快照落定的耗时，用来区分
    // 「首页本身慢」和「补齐慢」。$filled 此刻通常还是 0（补齐在后台）。
    AppLogger.instance.info('[home] first paint: ${watch.elapsedMilliseconds}ms, ${feed.sections.length} rows, $filled filled', tag: 'home');
    return feed;
  }

  /// 把补齐后的 [section] 换进当前首页的第 [index] 行。
  ///
  /// 刷新期间可能又被刷新过一次（切站点、手动重试），这时行数或标题会对不上；
  /// 旧行直接丢弃，别让上一次的补齐覆盖新一轮的内容。
  void _applySectionFill(String baseUrl, String? accountId, int index, HomeSection section) {
    final current = state.valueOrNull;
    if (current == null || index >= current.sections.length) return;
    if (current.sections[index].title != section.title) return;
    final sections = [...current.sections]..[index] = section;
    state = AsyncData(HomeFeed(sections: sections, featured: current.featured));
    // 补齐后的版本写盘，下次冷启动直接拿它铺满，不必等后台补齐。
    unawaited(ref.read(homeCacheProvider).write(baseUrl, accountId, state.valueOrNull ?? current));
  }

  /// 丢掉当前内容（见 [resetHomeFeed]）。
  void clear() => state = const AsyncLoading<HomeFeed>();
}
