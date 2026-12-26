import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter/widgets.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_logger.dart';
import '../../core/home_rail_fill.dart';
import '../../data/han1me_repository.dart';
import '../../data/local/home_cache.dart';
import '../../data/local/feed_cache_store.dart';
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
  final store = FeedCacheStore.instance;
  final sections = <HomeSection>[];
  for (final section in cached.sections) {
    final more = section.moreUrl;
    if (section.videos.length >= minRailItems || more == null || more.isEmpty) {
      sections.add(section);
      continue;
    }
    try {
      final decoded = await store.read('$prefix$baseUrl|$more');
      if (decoded == null) {
        sections.add(section);
        continue;
      }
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
  int _generation = 0;
  Future<HomeFeed>? _refreshing;
  DateTime? _lastNetworkRefreshAt;

  /// 当前正在进行的首页网络刷新（供启动连通检查复用，避免重复拉整份首页 HTML）。
  Future<HomeFeed>? get activeRefresh => _refreshing;

  /// 最近一次成功通过网络刷新首页的时间。
  DateTime? get lastNetworkRefreshAt => _lastNetworkRefreshAt;

  void _cancelRefresh() {
    _generation++;
    _refreshing = null;
    _pendingCacheWrite = null;
  }

  @override
  Future<HomeFeed> build() async {
    ref.onDispose(_cancelRefresh);
    final generation = _generation;
    final watch = Stopwatch()..start();
    // 只在登录身份或站点变化时重建，资料和其它设置变化不触发首页请求。
    final accountId = await ref.watch(accountProvider.selectAsync((account) => account?.id));
    if (generation != _generation) return const HomeFeed(sections: []);
    final baseUrl = await ref.watch(settingsProvider.selectAsync((settings) => settings.homeBaseUrl));
    if (generation != _generation) return const HomeFeed(sections: []);
    final cached = await ref.read(homeCacheProvider).read(baseUrl, accountId);
    if (generation != _generation) return const HomeFeed(sections: []);
    final HomeFeed initial;
    if (cached == null) {
      initial = await refresh();
    } else {
      initial = await fillCachedRailExtras(cached, baseUrl, minRailItems: railItemsForCurrentWindow());
      if (generation != _generation) return initial;
      unawaited(refresh().catchError((_) => initial));
    }
    final source = cached == null ? 'network' : 'cache';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (generation != _generation) return;
      AppLogger.instance.info('[home] first paint: ${watch.elapsedMilliseconds}ms source=$source', tag: 'home');
    });
    return initial;
  }

  /// 同一轮并发刷新共享补齐回调，切站或更换账号时由 ref.onDispose 取消。
  Future<HomeFeed> refresh() {
    final active = _refreshing;
    if (active != null) return active;
    final generation = _generation;
    final request = _refresh(generation, ++_round).whenComplete(() {
      if (generation == _generation) _refreshing = null;
    });
    return _refreshing = request;
  }

  Future<HomeFeed> _refresh(int generation, int round) async {
    final watch = Stopwatch()..start();
    final account = await ref.read(accountProvider.future);
    if (generation != _generation) return const HomeFeed(sections: []);
    final settings = await ref.read(settingsProvider.future);
    if (generation != _generation) return const HomeFeed(sections: []);
    final baseUrl = settings.homeBaseUrl;
    final accountId = account?.id;
    // 本地命中的补齐可能早于首屏快照，只能合入本次请求，旧首页同名分区也不能复用。
    final early = <int, HomeSection>{};
    var ready = false;
    final feed = await ref.read(han1meRepositoryProvider).home(
      baseUrl,
      minRailItems: railItemsForCurrentWindow(),
      onSectionFilled: (index, section) {
        if (generation != _generation || round != _round) return;
        if (!ready) {
          early[index] = section;
          return;
        }
        final current = state.valueOrNull;
        if (current == null || index < 0 || index >= current.sections.length) return;
        if (current.sections[index].title != section.title) return;
        final sections = [...current.sections]..[index] = section;
        _publish(baseUrl, accountId, HomeFeed(sections: sections, featured: current.featured));
      },
    );
    if (generation != _generation || round != _round) return feed;
    final sections = [for (var i = 0; i < feed.sections.length; i++) early[i] ?? feed.sections[i]];
    final merged = HomeFeed(sections: sections, featured: feed.featured);
    ready = true;
    _lastNetworkRefreshAt = DateTime.now();
    _publish(baseUrl, accountId, merged);
    ref.read(homeRefreshTokenProvider.notifier).state++;
    AppLogger.instance.info('[home] refresh: ${watch.elapsedMilliseconds}ms, ${sections.length} rows', tag: 'home');
    return merged;
  }

  int _round = 0;

  void _publish(String baseUrl, String? accountId, HomeFeed feed) {
    _noteFeedChange(feed.sections);
    state = AsyncData(feed);
    _scheduleCacheWrite(baseUrl, accountId, feed);
  }

  ({String baseUrl, String? accountId, HomeFeed feed})? _pendingCacheWrite;
  var _cacheWriteScheduled = false;

  /// 同一帧内的刷新与多次分区补齐只落一次盘。
  ///
  /// 一次首页补齐会在十几毫秒内连续回来 12 个分区；
  /// 逐次写盘时即使存储层做了并发合并，也可能跨几轮 IO 各写一遍。
  /// 帧末统一写最新快照，且缓存写入不挡界面显示新数据。
  void _scheduleCacheWrite(String baseUrl, String? accountId, HomeFeed feed) {
    _pendingCacheWrite = (
      baseUrl: baseUrl,
      accountId: accountId,
      feed: feed,
    );
    if (_cacheWriteScheduled) return;
    _cacheWriteScheduled = true;
    final cache = ref.read(homeCacheProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _cacheWriteScheduled = false;
      final pending = _pendingCacheWrite;
      _pendingCacheWrite = null;
      if (pending == null) return;
      unawaited(
        cache.write(pending.baseUrl, pending.accountId, pending.feed),
      );
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// 记下「首页数据变了」到「这一帧画完」之间的耗时。
  ///
  /// 帧统计里 52% 的 `build` 尖峰（40~50ms）落在数据到达后 2 秒内。
  /// 解析早已下沉 `Isolate.run`，说明瓶颈不在解析，
  /// 而在结果回到主 isolate 后一次性灌进 widget 树。
  /// 这里记录从第一条变更到帧末的时间，含等待调度的时间。纯构建耗时看 FrameTiming。
  /// 设置 `HAN1ME_HOME_PROBE=1` 时再遍历整棵树统计渲染对象，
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
      final renderObjects = Platform.environment['HAN1ME_HOME_PROBE'] == '1'
          ? ' 渲染对象=${_countRenderObjects()}'
          : '';
      AppLogger.instance.info(
        '首页数据变更: $_pendingRows 排 $_pendingCards 张卡片 更新至帧末=${started.elapsedMilliseconds}ms$renderObjects',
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
  void clear() {
    _cancelRefresh();
    state = const AsyncLoading<HomeFeed>();
  }
}
