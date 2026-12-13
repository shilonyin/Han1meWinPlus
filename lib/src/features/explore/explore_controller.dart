import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter/widgets.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_logger.dart';
import '../../core/home_rail_fill.dart';
import '../../data/han1me_repository.dart';
import '../../data/local/home_cache.dart';
import '../../data/local/preferences_store.dart';
import '../../domain/models/video.dart';
import '../account/account_controller.dart';
import '../settings/settings_controller.dart';

/// 按**当前**窗口尺寸算每个分区要凑多少张。
///
/// 每次调用都读实时窗口：最大化、缩放之后刷新一次，就能拿到更大的列数和更多卡片。
/// 早先在 provider 初始化时算一次，启动窗口不是最大化，之后最大化也不会重算。
int railItemsForCurrentWindow() {
  final views = WidgetsBinding.instance.platformDispatcher.views;
  if (views.isEmpty) return HomeRailFill.minItems;
  final view = views.first;
  final dpr = view.devicePixelRatio;
  if (dpr <= 0) return HomeRailFill.minItems;
  final logicalWidth = view.physicalSize.width / dpr;
  final contentWidth = logicalWidth < 900
      ? logicalWidth
      : logicalWidth - AppDesignTokens.sidebarWidth;
  return HomeRailFill.itemsFor(
    columns: HomeRailFill.waterfallColumnsFor(contentWidth),
  );
}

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
Future<HomeFeed> fillCachedRailExtras(HomeFeed cached, String baseUrl, {int minRailItems = HomeRailFill.minItems}) async {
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
      return fillCachedRailExtras(cached, settings.homeBaseUrl, minRailItems: railItemsForCurrentWindow());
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
    // 补齐数量按当前列数算：全屏一屏要排的卡片比窗口模式多，固定 24 张铺不满。
    final minRailItems = railItemsForCurrentWindow();
    final feed = await ref.read(han1meRepositoryProvider).home(
      settings.homeBaseUrl,
      minRailItems: minRailItems,
      onSectionFilled: (index, section) {
        filled++;
        AppLogger.instance.info('[home] section filled: #$index +${section.videos.length} at ${watch.elapsedMilliseconds}ms', tag: 'home');
        _applySectionFill(settings.homeBaseUrl, account?.id, index, section);
      },
    );
    // 补齐回调可能已经在这之前把 state 更新成更全的版本（每个分区到 24 张）。
    // 直接 `state = AsyncData(feed)` 会把它覆盖回首屏那份 12 张的快照，
    // 表现就是「补齐日志打了、界面却还是 12 张」。逐分区取张数更多的那份。
    final filledState = state.valueOrNull;
    final sections = <HomeSection>[];
    for (var i = 0; i < feed.sections.length; i++) {
      final fresh = feed.sections[i];
      final current = (filledState != null && i < filledState.sections.length)
          ? filledState.sections[i]
          : null;
      sections.add(
        current != null &&
                current.title == fresh.title &&
                current.videos.length > fresh.videos.length
            ? current
            : fresh,
      );
    }
    final merged = HomeFeed(sections: sections, featured: feed.featured);
    await ref.read(homeCacheProvider).write(settings.homeBaseUrl, account?.id, merged);
    _noteFeedChange(sections);
    state = AsyncData(merged);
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
    if (current == null || index >= current.sections.length) {
      return;
    }
    if (current.sections[index].title != section.title) {
      return;
    }
    final sections = [...current.sections]..[index] = section;
    _noteFeedChange(sections);
    state = AsyncData(HomeFeed(sections: sections, featured: current.featured));
    // 补齐后的版本写盘，下次冷启动直接拿它铺满，不必等后台补齐。
    unawaited(ref.read(homeCacheProvider).write(baseUrl, accountId, state.valueOrNull ?? current));
  }

  /// 记下「首页数据变了」到「这一帧画完」之间的耗时，以及那一帧实际建了多少渲染对象。
  ///
  /// 帧统计里 52% 的 `build` 尖峰（40~50ms）落在数据到达后 2 秒内。
  /// 解析早已下沉 `Isolate.run`，说明瓶颈不在解析，
  /// 而在结果回到主 isolate 后一次性灌进 widget 树。
  /// 这里量的是「灌进去」那一帧本身：多少张卡片、整棵树多少渲染对象、build 花了多久，
  /// 用来判断分批填充值不值得做（分批会拖慢首屏，是取舍不是纯优化）。
  ///
  /// **一帧只记一条**：12 个分区补齐会在同一帧里连续 `state =` 十二次，
  /// 但 Flutter 只 rebuild 一次。
  /// 每条各记一次就会把同一帧量 12 遍（实测 5ms 内 12 条各报 23ms，合计 276ms，物理上不可能）。
  /// 耗时从这一帧**最早**那次变更算起。
  void _noteFeedChange(List<HomeSection> sections) {
    final cards = sections.fold<int>(0, (sum, section) => sum + section.videos.length);
    _pendingCards = cards;
    _pendingRows = sections.length;
    if (_framePending) return;
    _framePending = true;
    final started = Stopwatch()..start();
    // AsyncNotifier 没有 mounted：post-frame 回调里只做只读的统计，
    // 不碰 state 也不碰 ref，provider 已经 dispose 也照记一条。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _framePending = false;
      AppLogger.instance.info(
        '首页数据变更: $_pendingRows 排 $_pendingCards 张卡片 build=${started.elapsedMilliseconds}ms 渲染对象=${_countRenderObjects()}',
        tag: 'perf',
      );
    });
  }

  /// 这一帧已经排了 post-frame 回调没有：排过就不再排，同一帧只量一次。
  bool _framePending = false;
  int _pendingCards = 0;
  int _pendingRows = 0;

  /// 当前这棵树里有多少个渲染对象。
  ///
  /// 走 `RendererBinding` 的根节点数一遍；只数个数，不保留引用。
  int _countRenderObjects() {
    final root = WidgetsBinding.instance.rootElement;
    if (root == null) return 0;
    var count = 0;
    void walk(Element element) {
      if (element.renderObject != null) count++;
      element.visitChildren(walk);
    }
    walk(root);
    return count;
  }

  /// 丢掉当前内容（见 [resetHomeFeed]）。
  void clear() => state = const AsyncLoading<HomeFeed>();
}
