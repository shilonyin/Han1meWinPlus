import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

import '../navigation/app_shell.dart';
import '../shared/cinema_hero_backdrop.dart';
import '../shared/hero_glass_search_field.dart';
import '../shared/hero_theme.dart';
import 'package:g1455/g1455.dart';
import '../../core/loading_indicators.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../../core/app_radius.dart';
import '../../core/drag_band.dart';
import '../../core/app_responsive.dart';
import '../../core/request_priority.dart';
import '../../data/remote/webview_page_fetcher.dart';
import '../../core/scroll_tuning.dart';
import '../../data/assets/search_option_catalog.dart';
import '../../data/remote/han1me_api.dart'
    show CloudflareChallengeException, SearchResult;
import '../../data/remote/jav/jav_site.dart';
import '../../domain/models/search_query.dart';
import '../../domain/models/video.dart';
import '../settings/settings_controller.dart';
import '../settings/settings_select.dart';
import '../shared/app_error.dart';
import '../shared/app_image_cache.dart';
import '../shared/app_page_transition.dart';
import '../shared/ink_action.dart';
import '../shared/press_scale.dart';
import '../shared/scroll_actions.dart';
import '../shared/underline_tab_strip.dart';
import '../../data/local/video_meta_cache.dart';
import '../shared/video_card.dart';
import '../video/play_window.dart';
import 'search_controller.dart';
import '../../core/app_design_tokens.dart';
import '../../app/app_page_colors.dart';
import '../../core/app_dialog.dart';
import '../../core/app_motion.dart';
import 'yume_schedule_view.dart';
import '../../data/han1me_repository.dart';

/// 里番、泡麵番的列表封面是竖版海报（新番预告实测 268x394，这两类同源），
/// 塞进 16:9 的槽位会把海报按宽度放大再上下裁掉，只剩中间一条 —— 看上去就是放大的
/// 身体特写，海报全貌没了。这两类改按海报比例排版，并像 B 站「追番」页那样一排六个。
///
/// 判据是分类的**站点键**（`search_key`），不是界面文案：不同语言下这里显示的是
/// 「里番 / 裏番 / Hentai」，写死文案会在换语言或换站点时失效。调用方先用
/// `SearchOptionGroup.canonical` 归一，再和这里比。
const _posterAspectRatio = 3 / 4;

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({
    super.key,
    required this.request,
    this.showBrowseTopNav = true,
    this.inShellBranch = false,
  });

  final SearchRouteRequest request;

  /// 分类浏览模式下是否由本页自行叠加顶部导航栏。
  /// 路由层把顶栏常驻在过渡壳外层时传 false，避免切换分类时顶栏重建闪烁。
  final bool showBrowseTopNav;

  /// 是否挂载在主导航壳常驻分支内（新番／里番／泡面番）。
  /// 为真时提交关键词会 push 独立搜索页，保持当前常驻分类分支的列表与滚动状态不丢失。
  final bool inShellBranch;

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final _textController = TextEditingController();
  final _scrollController = ScrollController();
  ScheduleLayout _scheduleLayout = ScheduleLayout.poster;
  DateTime? _selectedDate;
  String _scheduleFilter = '';
  /// 详情页 uploadDate（「2026-11-23」）按视频 id 缓存，用于按具体日期分组。
  final _uploadDates = <String, DateTime>{};
  final _uploadDateRequests = <String>{};
  final _uploadDateQueue = <VideoCard>[];
  int _uploadDateActive = 0;
  StreamSubscription<void>? _dateRetry;

  /// 为每个番剧预取详情页 uploadDate（「2026-11-23」），用于按具体日期分组。
  ///
  /// 优先从持久化的 [VideoMetaCache] 同步复用已缓存日期，未命中项以最多 2 路并发
  /// 静默补齐并回写缓存，避免新番页首帧瞬发数十条详情页请求拖慢网络。
  void _prefetchUploadDates(List<VideoCard> items) {
    final settings = ref.read(settingsProvider).valueOrNull;
    if (settings == null) return;
    final metaCache = ref.read(videoMetaCacheProvider);
    final cachedHits = <String, DateTime>{};
    for (final video in items) {
      if (video.id.isEmpty ||
          _uploadDates.containsKey(video.id) ||
          _uploadDateRequests.contains(video.id)) {
        continue;
      }
      final cachedDate = metaCache.read(video.id)?.uploadTime;
      final parsedCached =
          cachedDate == null ? null : DateTime.tryParse(cachedDate);
      if (parsedCached != null) {
        cachedHits[video.id] = parsedCached;
        continue;
      }
      _uploadDateRequests.add(video.id);
      _uploadDateQueue.add(video);
    }
    if (cachedHits.isNotEmpty) {
      _uploadDates.addAll(cachedHits);
    }
    _pumpUploadDateQueue(settings.resolvedBaseUrl);
  }

  void _pumpUploadDateQueue(String baseUrl) {
    const maxConcurrency = 2;
    final repository = ref.read(han1meRepositoryProvider);
    final metaCache = ref.read(videoMetaCacheProvider);
    while (mounted &&
        _uploadDateActive < maxConcurrency &&
        _uploadDateQueue.isNotEmpty) {
      final video = _uploadDateQueue.removeAt(0);
      _uploadDateActive++;
      unawaited(() async {
        try {
          final cachedDate = metaCache.read(video.id)?.uploadTime;
          final parsedCached =
              cachedDate == null ? null : DateTime.tryParse(cachedDate);
          if (parsedCached != null) {
            setState(() => _uploadDates[video.id] = parsedCached);
            return;
          }
          final detail = await repository.video(
            baseUrl,
            video.id,
            priority: RequestPriority.prefetch,
          );
          final date = detail.uploadDate;
          if (date == null || date.isEmpty) return;
          final parsed = DateTime.tryParse(date);
          if (parsed == null) return;
          final prev = metaCache.read(video.id);
          unawaited(
            metaCache.put(
              VideoCard(
                id: video.id,
                title: prev?.title ?? video.title,
                coverUrl:
                    (prev?.coverUrl.isNotEmpty ?? false)
                        ? prev!.coverUrl
                        : (detail.coverUrl ?? video.coverUrl),
                duration: detail.duration ?? prev?.duration ?? video.duration,
                views: detail.views ?? prev?.views ?? video.views,
                rating: detail.rating ?? prev?.rating ?? video.rating,
                artist: detail.artist ?? prev?.artist ?? video.artist,
                uploadTime: date,
                tags: detail.tags.isNotEmpty
                    ? detail.tags
                          .map((tag) => tag.name)
                          .toList(growable: false)
                    : video.tags,
                heroCoverUrl: prev?.heroCoverUrl ?? video.heroCoverUrl,
              ),
            ),
          );
          if (!mounted) return;
          setState(() => _uploadDates[video.id] = parsed);
        } catch (error) {
          if (mounted && error is WebViewPrefetchDeferred) {
            _uploadDateRequests.remove(video.id);
            _dateRetry ??= error.whenReady?.listen((_) {
              _dateRetry = null;
              if (mounted) setState(() {});
            });
          }
        } finally {
          _uploadDateActive--;
          if (mounted) _pumpUploadDateQueue(baseUrl);
        }
      }());
    }
  }

  final _searchFocus = FocusNode();
  final _filterMenus = MenuController();
  CurvedAnimation? _expansion;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.request != AppTopNavBar.searchRequest) return;
    final route = ModalRoute.of(context)?.animation;
    if (route == null || route == _expansion?.parent) return;
    _expansion?.dispose();
    // 直接跟随路由。展开途中按 Esc 时，从当前宽度反向收回。
    _expansion = CurvedAnimation(
      parent: route,
      curve: AppMotion.standardCurve,
      reverseCurve: AppMotion.unsettle,
    );
  }

  void _setInput(String text) {
    if (_textController.text == text) return;
    _textController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  /// 上次把「首屏结果」喂给分页状态时的条件指纹，用于识别「首屏换了」。
  Object? _pagingKey;

  @override
  void initState() {
    super.initState();
    final query = ref.read(searchQueryProvider(widget.request));
    _textController.text = query.text;
    if (query.hasSearchCriteria) {
      unawaited(ref.read(searchHistoryProvider.notifier).record(query));
    }
  }

  @override
  void didUpdateWidget(covariant SearchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.request == widget.request) return;
    _textController.text = ref.read(searchQueryProvider(widget.request)).text;
  }

  @override
  void dispose() {
    _dateRetry?.cancel();
    _expansion?.dispose();
    _searchFocus.dispose();
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final request = widget.request;
    final result = ref.watch(searchResultsProvider(request));
    final query = ref.watch(searchQueryProvider(request));
    final notifier = ref.read(searchQueryProvider(request).notifier);
    final options = ref.watch(searchOptionCatalogProvider).valueOrNull;
    final baseUrl = ref.watch(
      settingsProvider.select(
        (settings) => settings.valueOrNull?.resolvedBaseUrl ?? '',
      ),
    );
    // Hero 渐隐终点必须与 AppBackdrop 画布同源（AppPageColors），
    // 不能取 pageBackgroundOf（#121215）：与画布 #070A12 差一个色阶，
    // 就会在 Hero 底部与内容区之间露出硬线。
    final brightness = Theme.of(context).brightness;
    final amoled = ref.watch(
      settingsProvider.select(
        (settings) => settings.valueOrNull?.amoledApplies(brightness) ?? false,
      ),
    );
    final pageBackground = amoled
        ? Colors.black
        : AppPageColors.of(brightness);
    final javSource = javSiteFor(baseUrl) != null;
    final l10n = AppLocalizations.of(context)!;
    // 往下接的页（瀑布流）。首屏由上面那条 provider 负责，这里只管第 2 页往后。
    final more = ref.watch(searchMoreResultsProvider(request));
    final paging = ref.read(searchMoreResultsProvider(request).notifier);
    final page = result.valueOrNull;
    // 只有从分类入口进入才展开 Hero。搜索页切换分类时，输入框和筛选始终留在原位。
    final initial =
        request.initialQuery ?? SearchQuery.fromUri(request.initialUrl);
    final browseMode =
        initial.genre.isNotEmpty &&
        initial.text.trim().isEmpty &&
        query.genre == initial.genre &&
        query.text.trim().isEmpty;
    final scheduleMode =
        browseMode && (query.genre == '新番預告' || query.genre == '新番预告');
    final scheduleItems = scheduleMode
        ? page?.items ?? const <VideoCard>[]
        : const <VideoCard>[];
    // 从详情页预取 uploadDate（「2026-11-23」），按具体日期分组。
    if (scheduleMode) _prefetchUploadDates(scheduleItems);
    final scheduleNeedle = _scheduleFilter.trim().toLowerCase();
    final filteredScheduleItems = scheduleNeedle.isEmpty
        ? scheduleItems
        : scheduleItems
              .where(
                (v) =>
                    v.title.toLowerCase().contains(scheduleNeedle) ||
                    (v.artist?.toLowerCase().contains(scheduleNeedle) ?? false),
              )
              .toList(growable: false);
    final scheduleGroups = <DateTime, List<VideoCard>>{};
    for (final v in filteredScheduleItems) {
      final date = _uploadDates[v.id] ?? parseUploadTime(v.uploadTime);
      if (date == null) continue;
      final day = DateTime(date.year, date.month, date.day);
      scheduleGroups.putIfAbsent(day, () => []).add(v);
    }
    final scheduleDates = scheduleGroups.keys.toList()
      ..sort((a, b) => b.compareTo(a));
    // 首屏换了（新关键词 / 新标签）时要重新数页码，否则会把上一组条件的「已翻到第几页」
    // 带过来，表现是「换了条件第一次滚动就跳页」。
    if (page != null && !result.isLoading && !result.hasError) {
      final resultKey = Object.hash(request.sessionId, query);
      if (_pagingKey != resultKey) {
        _pagingKey = resultKey;
        paging.adopt(page);
      }
    }
    ref.listen<SearchQuery>(searchQueryProvider(request), (previous, next) {
      if (previous != next && next.hasSearchCriteria) {
        unawaited(ref.read(searchHistoryProvider.notifier).record(next));
      }
      if (previous?.text != next.text) _setInput(next.text);
    });
    void submit(String value) {
      final text = value.trim();
      _setInput(text);
      if (widget.inShellBranch && text.isNotEmpty) {
        context.push<void>(
          '/search',
          extra: SearchRouteRequest(
            initialQuery: query.copyWith(text: text, page: 1),
          ),
        );
        return;
      }
      if (text == query.text) {
        unawaited(ref.read(searchHistoryProvider.notifier).record(query));
      } else {
        notifier.text(text);
      }
    }

    void goBack() {
      final router = GoRouter.maybeOf(context);
      if (router == null) {
        Navigator.maybePop(context);
      } else if (router.canPop()) {
        router.pop();
      } else {
        router.go('/');
      }
    }

    Future<void> loadMore() async {
      final current = ref.read(searchResultsProvider(request)).valueOrNull;
      if (current == null) return;
      await ref
          .read(searchMoreResultsProvider(request).notifier)
          .next(query, totalPages: current.totalPages);
    }

    // 页头、分类和海报网格共用页面留白。
    final pageGutter = AppResponsive.pageGutterFor(
      MediaQuery.sizeOf(context).width,
    );
    // 浅色收紧标题区，深色沿用首页 Hero 的高度。
    final heroHeight = heroIsDark(context)
        ? cinemaHeroHeight(MediaQuery.sizeOf(context))
        : (MediaQuery.sizeOf(context).height * 0.40).clamp(340.0, 460.0);
    // 放送表只压缩前景内容占位，背景仍按完整 Hero 高度绘制。
    final scheduleContentHeroHeight = heroIsDark(context)
        ? (heroHeight * .40).clamp(220.0, 280.0)
        : heroHeight;
    final heroCovers = <String>[];
    if (browseMode) {
      final metaCache = ref.read(videoMetaCacheProvider);
      final items = page?.items ?? const <VideoCard>[];
      for (final item in items.where((item) => item.id.isNotEmpty).take(5)) {
        final cached = metaCache.read(item.id);
        var url = cached?.heroCoverUrl ?? '';
        if (url.isNotEmpty && isSignedImageUrlExpired(url)) {
          url = '';
        }
        if (url.isEmpty) {
          final refreshed =
              ref.watch(videoHeroCoverProvider(item.id)).valueOrNull ?? '';
          if (refreshed.isNotEmpty && !isSignedImageUrlExpired(refreshed)) {
            url = refreshed;
          }
        }
        if (url.isEmpty) {
          final cachedCover = cached?.coverUrl ?? '';
          if (cachedCover.isNotEmpty && !isSignedImageUrlExpired(cachedCover)) {
            url = cachedCover;
          }
        }
        if (url.isEmpty) url = item.coverUrl;
        if (url.isNotEmpty) heroCovers.add(url);
      }
    }

    // 分类浏览：沿用首页 _CinemaHero 的同一套视觉底层（背景图 +
    // 水平/垂直渐变 + 径向光晕），导航浮层直接融合在图上。
    //
    // 整页滚动后背景与文案分两层：背景垫在滚动视图下面、跟着整页一起走，
    // 往下延伸出来的那截（深色主题的渐隐过渡）才能稳稳垫在统计行和结果区下面。
    // 背景若留在滚动内容里，它在滚动视口中溢出的部分会盖住后面几节的内容。
    final heroOverflow = heroIsDark(context) ? cinemaHeroBackdropOverflow : 0.0;
    final browseBackdrop = SizedBox(
      height: heroHeight + heroOverflow,
      child: CinemaHeroBackdrop(
        // 关键：`coverUrls` 的内容会从「竖版占位」变成「横版高清」（数量都是 5），
        // 而组件内部只在**长度变化**时才重建轮播，于是换图永远不生效、一直停在
        // 竖版。这里用内容做 key，内容一变就整体重建，高清图立刻顶上来。
        key: ValueKey(heroCovers.join('|')),
        coverUrls: heroCovers,
        background: pageBackground,
        indicatorBottom: heroOverflow + 26,
      ),
    );
    final browseHero = SizedBox(
      height: heroHeight,
      child: Stack(
        children: [
          // 文案与主页一样贴 Hero 左下，不再单独抬高 54。
          Positioned(
            left: pageGutter,
            right: pageGutter,
            bottom: 0,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const Icon(
                      Symbols.local_fire_department_rounded,
                      size: 15,
                      color: Color(0xFFFF3B47),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      l10n.browseCategories,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1,
                        color: Color(0xFFFF3B47),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  query.genre,
                  style: TextStyle(
                    fontSize: 46,
                    height: 1.1,
                    fontWeight: FontWeight.w900,
                    color: heroInkOf(context),
                    shadows: heroTitleShadowsOf(context),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  l10n.browseDescription,
                  style: TextStyle(
                    fontSize: 13,
                    color: heroInkSubtleOf(context),
                  ),
                ),
                const SizedBox(height: 20),
                ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: 1000,
                  ),
                  child: HeroGlassSearchField(
                    controller: _textController,
                    focusNode: _searchFocus,
                    hintText: l10n.scheduleSearchHint,
                    onSubmitted: submit,
                    onClear: () {
                      _textController.clear();
                      notifier.text('');
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    // 重试 / 就地过 Cloudflare 校验：搜索结果（固定页头 + 网格自己滚）与分类浏览
    // （整页滚动）两处走的是同一条恢复路径。
    void retrySearch() => ref.invalidate(searchResultsProvider(request));

    // 首页与播放页都能就地过 Cloudflare 校验，搜索页原来只有「重试」, 被挑战时用户只能
    // 干等。这里补上同一条恢复路径（走应用内 WebView 拿 cf_clearance，成功回来再重跑
    // 这次搜索）。
    Future<void> verifyCloudflare(Object error) async {
      final url = error is CloudflareChallengeException ? error.url : null;
      if (await context.push<bool>('/cloudflare', extra: url) == true) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        ref.invalidate(searchResultsProvider(request));
      }
    }

    final autofocus =
        request.initialUrl == null && request.initialQuery == null;
    final count = (page?.items.length ?? 0) + (more.valueOrNull?.length ?? 0);
    // 页面被视频详情盖住时 TickerMode 会关闭，保留组件层次，免得回来时网格和焦点重建。
    final expansion = _expansion != null && !motionEnabledOf(context)
        ? kAlwaysCompleteAnimation
        : _expansion;
    final backdrop = expansion?.drive(
      CurveTween(curve: const Interval(0, .56, curve: AppMotion.settle)),
    );
    final pageWidget = Scaffold(
      // 底色必须与 Hero 渐隐的终点同一个色（`pageBackground`）：Scaffold 不设时用
      // 主题默认的 pageBackgroundOf（深色 #121215），与画布 #070A12 差一个色阶，
      // Hero 底部渐隐走完就会在内容区上方露出一条明显的色带。
      backgroundColor: backdrop == null ? pageBackground : Colors.transparent,
      body: Stack(
        children: [
          if (backdrop != null)
            Positioned.fill(
              child: FadeTransition(
                opacity: backdrop,
                child: ColoredBox(color: pageBackground),
              ),
            ),
          if (scheduleMode)
            NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                // 整页只有一个滚动条：滚到底就接下一页（网格不再自己挂 probe）。
                if (notification.metrics.extentAfter < 400 &&
                    !more.isLoading &&
                    (result.valueOrNull?.totalPages ?? 1) > 1) {
                  loadMore();
                }
                return false;
              },
              // 与分类浏览页同一套结构：背景垫在滚动视图**下面**，前景只占位文案。
              //
              // 原来背景写在滚动内容的第一段里，进场首帧可见两处闪：翻页动画结束时
              // 顶栏已经压住内容，而 SingleChildScrollView 首帧的布局结果还没出来、
              // 甚至数据还在路上，Hero 那块就是空白；又因为背景图是「列表竖版」先上、
              // 详情横版回来后换 key 重建，换图还要再空一帧。
              // 提到外面之后：背景高度固定、位置固定，首帧就有画面；内容在它上面逐段
              // 出现，滚动时背景同步上移，页面底下的其它区域始终是页面底色。
              child: Stack(
                // 空结果时滚动内容不足一屏，默认的 loose 尺寸会让整个 Stack 缩到内容高度，
                // 把背后的 Hero 从中间截断。固定撑满视口，背景才能一直铺到页面底部。
                fit: StackFit.expand,
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    height:
                        heroHeight +
                        (heroIsDark(context) ? cinemaHeroBackdropOverflow : 0),
                    child: AnimatedBuilder(
                      animation: _scrollController,
                      child: RepaintBoundary(
                        child: WeeboxScheduleHeroBackdrop(
                          coverUrls: heroCovers,
                          background: pageBackground,
                          height: heroHeight +
                              (heroIsDark(context)
                                  ? cinemaHeroBackdropOverflow
                                  : 0),
                        ),
                      ),
                      builder: (context, child) => Transform.translate(
                        offset: Offset(
                          0,
                          _scrollController.hasClients
                              ? -_scrollController.offset
                              : 0,
                        ),
                        child: child,
                      ),
                    ),
                  ),
                  SingleChildScrollView(
                controller: _scrollController,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                        // 只留前景占位的 Hero；背景层在上面那条 Positioned 里。
                    WeeboxScheduleHero(
                      height: scheduleContentHeroHeight,
                      pageGutter: pageGutter,
                    ),
                    // 具体日期选择（11月23日…）。
                    Padding(
                      padding: EdgeInsets.fromLTRB(pageGutter, 20, pageGutter, 12),
                      child: WeeboxDatePicker(
                        dates: scheduleDates,
                        groups: scheduleGroups,
                        selected: _selectedDate,
                        onSelect: (date) => setState(() => _selectedDate = date),
                      ),
                    ),

                    // 搜索框缩小放左下方，与右侧排版切换同一行（参考实现 的 Filter titles + 切换）。
                    Padding(
                      padding: EdgeInsets.fromLTRB(pageGutter, 20, pageGutter, 12),
                      child: Row(
                        children: [
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 400),
                            child: HeroGlassSearchField(
                              controller: _textController,
                              focusNode: _searchFocus,
                              hintText: l10n.scheduleSearchHint,
                              onChanged: (value) {
                                if (_scheduleFilter != value) {
                                  setState(() => _scheduleFilter = value);
                                }
                              },
                              onSubmitted: (value) {
                                // 放送表页内搜索框直接原地过滤当季新番，不跳离放送表。
                                if (_scheduleFilter != value) {
                                  setState(() => _scheduleFilter = value);
                                }
                              },
                              onClear: () {
                                _textController.clear();
                                if (_scheduleFilter.isNotEmpty) {
                                  setState(() => _scheduleFilter = '');
                                }
                                notifier.text('');
                              },
                            ),
                          ),
                          const Spacer(),
                          WeeboxLayoutSwitch(
                            layout: _scheduleLayout,
                            onChanged: (layout) => setState(
                              () => _scheduleLayout = layout,
                            ),
                          ),
                        ],
                      ),
                    ),

                    if (!javSource && browseMode)
                      _CategoryStatsBar(
                        query: query,
                        options: options,
                        notifier: notifier,
                        showSort: false,
                        // 传**已加载的条数**，不是 `totalPages`。
                        // 站点搜索 / 分类页只给页码（`_pagination` 从页码按钮取最大值），
                        // 不给作品总数 —— 原来把页数当作品数显示，泡面番只有 2 页就写成
                        // 「共 2 部作品」，与实际几十部完全不符。
                        total: count,
                      ),

                    result.when(
                      // 分类页的第一页要过网络，通常 1.5–7 秒。原来这段时间整页只有一个
                      // 转圈，用户看不到「这页有什么」。改用同列数的骨架卡，结构先到位，
                      // 数据到了原地换内容，观感上是从「空转」变成「在加载」。
                      loading: () => const _BrowseSkeleton(),
                      error: (error, stackTrace) => AppErrorView(
                        error: error,
                        onRetry: () =>
                            ref.invalidate(searchResultsProvider(request)),
                        // 首页与播放页都能就地过 Cloudflare 校验，搜索页原来只有「重试」,
                        // 被挑战时用户只能干等。这里补上同一条恢复路径（走应用内 WebView 拿
                        // cf_clearance，成功回来再重跑这次搜索）。
                        onCloudflareVerified: () async {
                          final url = error is CloudflareChallengeException
                              ? error.url
                              : null;
                          if (await context.push<bool>(
                                '/cloudflare',
                                extra: url,
                              ) ==
                              true) {
                            await Future<void>.delayed(
                              const Duration(milliseconds: 250),
                            );
                            ref.invalidate(searchResultsProvider(request));
                          }
                        },
                      ),
                      data: (page) => page.items.isEmpty
                          // AV 源没有标签/分类筛选，从历史里带过来的条件会被清掉，空结果的原因
                          // 就变成「还没输关键词」，直接说清楚，别报成「没有找到匹配的视频」。
                          ? _EmptyState(
                              message:
                                  javSource &&
                                      query.text.trim().isEmpty &&
                                      query.genre.isEmpty
                                  ? l10n.javSourceSearchHint
                                  : l10n.noSearchResults,
                            )
                          : Column(
                              children: [
                                AppContentSwitcher(
                                  expand: false,
                                  child: KeyedSubtree(
                                    key: ValueKey(
                                      '${_selectedDate?.toIso8601String() ?? 'all'}|$_scheduleLayout',
                                    ),
                                    child: WeeboxScheduleBody(
                                      groups: _selectedDate == null
                                          ? scheduleGroups
                                          : {
                                              _selectedDate!:
                                                  scheduleGroups[_selectedDate!] ??
                                                  const <VideoCard>[],
                                            },
                                      layout: _scheduleLayout,
                                      pageGutter: pageGutter,
                                    ),
                                  ),
                                ),
                                if (more.isLoading)
                                  const Padding(
                                    padding: EdgeInsets.all(24),
                                    child: M3EContainedLoadingIndicator(),
                                  ),
                                if (more.hasError)
                                  Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: PressScale(child: FilledButton.tonalIcon(
                                      onPressed: () => ref.invalidate(
                                        searchMoreResultsProvider(request),
                                      ),
                                      icon: const Icon(Symbols.refresh_rounded),
                                      label: Text(l10n.seLoadFailedRetry),
                                    )),
                                  ),
                              ],
                            ),
                    ),
                  ],
                ),
              ),
                ],
              ),
            )
          else if (browseMode)
            // 与首页同一套整页滚动：Hero、统计行、结果同在一个 CustomScrollView 里，
            // 鼠标 / 触控板放在窗口哪儿拖动、滚轮压在哪儿，都是整页跟着走。
            // 不能把 Hero 与统计行钉在上方、只让结果网格自己滚：那样拖到 Hero 上没反应，
            // 与首页的手感对不上。滚动物理与缓存范围也取首页的那组值。
            Stack(
              children: [
                // 背景层：垫在整页最底下，随滚动同步上移，和 Hero 文案始终对齐。
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: heroHeight + heroOverflow,
                  child: AnimatedBuilder(
                    animation: _scrollController,
                    child: RepaintBoundary(child: browseBackdrop),
                    builder: (context, child) => Transform.translate(
                      offset: Offset(
                        0,
                        _scrollController.hasClients ? -_scrollController.offset : 0,
                      ),
                      child: child,
                    ),
                  ),
                ),
                LayoutBuilder(
                  builder: (context, constraints) => CustomScrollView(
                    controller: _scrollController,
                    dragStartBehavior: ScrollTuning.dragStartBehavior,
                    physics: const AlwaysScrollableScrollPhysics(),
                    scrollCacheExtent: const ScrollCacheExtent.pixels(1200),
                    slivers: [
                      SliverToBoxAdapter(child: browseHero),
                      SliverToBoxAdapter(
                        child: _CategoryStatsBar(
                          query: query,
                          options: options,
                          notifier: notifier,
                          // 同上：传已加载条数，不是页数。
                          total: count,
                        ),
                      ),
                      _BrowseResults(
                        viewportWidth: constraints.maxWidth,
                        results: result,
                        more: more,
                        query: query,
                        // 首屏算第 1 页，所以「已接上的页数」= 当前页码 - 1。
                        loadedPages:
                            ref
                                .read(searchMoreResultsProvider(request).notifier)
                                .page -
                            1,
                        emptyMessage: l10n.noSearchResults,
                        onRetry: retrySearch,
                        onCloudflareVerified: verifyCloudflare,
                        onLoadMore: loadMore,
                        onRetryMore: () => ref.invalidate(
                          searchMoreResultsProvider(request),
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: ScrollActions(
                    controller: _scrollController,
                    onRefresh: () async {
                      // 下拉/点刷新等于「从头看」：连同已经接上的页一起丢掉，
                      // 否则刷新后前面是第 1 页、后面还挂着第 5 页的内容。
                      ref.invalidate(searchMoreResultsProvider(request));
                      final refreshed = ref.refresh(
                        searchResultsProvider(request).future,
                      );
                      if (!context.mounted) return;
                      await refreshed;
                      // 与首页一致：刷新完滚回顶部，新结果立刻可见。
                      if (!mounted || !_scrollController.hasClients) return;
                      _scrollController.jumpTo(0);
                    },
                    onError: (error) => showAppErrorBar(
                      context,
                      error,
                      onRetry: retrySearch,
                    ),
                  ),
                ),
              ],
            )
          else
            Column(
              children: [
                if (!widget.inShellBranch)
                  AppTopNavBar(
                    // 让深色导航文字及时接替 Hero 上的浅色文字。
                    navigationOpacity: backdrop?.drive(CurveTween(curve: AppMotion.settle)),
                    searchField: _SearchInput(
                      expansion: expansion ?? kAlwaysCompleteAnimation,
                      controller: _textController,
                      focusNode: _searchFocus,
                      autoFocus: autofocus,
                      onSubmitted: submit,
                      onClear: () {
                        _textController.clear();
                        notifier.text('');
                        _searchFocus.requestFocus();
                      },
                    ),
                  )
                else
                  const SizedBox(height: 64),
                Expanded(
                  child: _SearchContentTransition(
                    expansion: expansion,
                    child: Column(
                      children: [
                        _SearchHeader(
                          menus: _filterMenus,
                          gutter: pageGutter,
                          onBack: goBack,
                          query: query,
                          notifier: notifier,
                          showFilters: !javSource,
                          options: options,
                          countLabel:
                              result.isLoading ||
                                  result.hasError ||
                                  page == null ||
                                  count == 0
                              ? null
                              : paging.page < page.totalPages
                              ? l10n.scheduleTotalWorks(count)
                              : l10n.seResultCount(count),
                        ),
                        if (!javSource && options != null)
                          _ActiveFilterChips(
                            gutter: pageGutter,
                            query: query,
                            options: options,
                            notifier: notifier,
                          ),
                        if (query.text.trim().isEmpty)
                          _SearchHistoryBar(
                            gutter: pageGutter,
                            onSelect: (historyQuery) {
                              _setInput(historyQuery.text);
                              notifier.replace(historyQuery);
                            },
                          ),
                        Expanded(
                          child: Stack(
                            children: [
                              AppContentSwitcher(
                                direction: 0,
                                child: result.when(
                                  loading: () => const SingleChildScrollView(
                                    key: ValueKey('search-loading'),
                                    child: _BrowseSkeleton(),
                                  ),
                                  error: (error, stackTrace) => AppErrorView(
                                    key: const ValueKey('search-error'),
                                    error: error,
                                    onRetry: retrySearch,
                                    // 首页与播放页都能就地过 Cloudflare 校验，搜索页原来只有「重试」,
                                    // 被挑战时用户只能干等。这里补上同一条恢复路径（走应用内 WebView 拿
                                    // cf_clearance，成功回来再重跑这次搜索）。
                                    onCloudflareVerified: () => verifyCloudflare(error),
                                  ),
                                  data: (page) => page.items.isEmpty
                                      // AV 源没有标签/分类筛选，从历史里带过来的条件会被清掉，空结果的原因
                                      // 就变成「还没输关键词」，直接说清楚，别报成「没有找到匹配的视频」。
                                      ? KeyedSubtree(
                                          key: ValueKey('search-empty|$query'),
                                          child: _EmptyState(
                                            message: query.hasSearchCriteria
                                                ? l10n.noSearchResults
                                                : javSource
                                                ? l10n.javSourceSearchHint
                                                : l10n.comicNoRecommendations,
                                          ),
                                        )
                                      : _SearchResultsGrid(
                                          // 用单一数据键避免交叉动画期间两份 Grid 同时绑定同一 _scrollController，
                                          // 分类/排序加载切换时由 loading ↔ data 完整承接柔和过渡。
                                          key: const ValueKey('search-data'),
                                          result: page,
                                          more: more,
                                          query: query,
                                          scrollController: _scrollController,
                                          // 首屏算第 1 页，所以「已接上的页数」= 当前页码 - 1。
                                          loadedPages:
                                              ref
                                                  .read(
                                                    searchMoreResultsProvider(
                                                      request,
                                                    ).notifier,
                                                  )
                                                  .page -
                                              1,
                                          onLoadMore: loadMore,
                                          onRetryMore: () => ref.invalidate(
                                            searchMoreResultsProvider(request),
                                          ),
                                        ),
                                ),
                              ),
                              Positioned(
                                right: 0,
                                bottom: 0,
                                child: ScrollActions(
                                  controller: _scrollController,
                                  onRefresh: () async {
                                    // 下拉/点刷新等于「从头看」：连同已经接上的页一起丢掉，
                                    // 否则刷新后前面是第 1 页、后面还挂着第 5 页的内容。
                                    ref.invalidate(searchMoreResultsProvider(request));
                                    final refreshed = ref.refresh(
                                      searchResultsProvider(request).future,
                                    );
                                    if (!context.mounted) return;
                                    await refreshed;
                                  },
                                  onError: (error) => showAppErrorBar(
                                    context,
                                    error,
                                    onRetry: () =>
                                        ref.invalidate(searchResultsProvider(request)),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );

    if (browseMode) {
      if (!widget.showBrowseTopNav) return pageWidget;
      return Stack(
        children: [
          Positioned.fill(child: pageWidget),
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: AppTopNavBar(overlay: true),
          ),
        ],
      );
    }
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () {
          if (_filterMenus.isOpen) _filterMenus.close();
          _searchFocus.requestFocus();
          _textController.selection = TextSelection(
            baseOffset: 0,
            extentOffset: _textController.text.length,
          );
        },
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_filterMenus.isOpen) {
            _filterMenus.close();
            return;
          }
          if (!_textController.value.composing.isCollapsed) return;
          if (_textController.text == query.text) {
            goBack();
          } else {
            _setInput(query.text);
          }
        },
      },
      // 鼠标点到结果区时输入框会失焦，把快捷键留在当前搜索页。
      child: FocusScope(autofocus: !autofocus, child: pageWidget),
    );
  }
}

class _SearchContentTransition extends StatelessWidget {
  const _SearchContentTransition({required this.expansion, required this.child});

  final Animation<double>? expansion;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final progress = expansion;
    if (progress == null) return child;
    // 底色先盖住上一页的文字，输入框还在展开时，分类和结果一起落位。
    final opacity = progress.drive(CurveTween(curve: const Interval(.28, .96)));
    return FadeTransition(
      opacity: opacity,
      child: AnimatedBuilder(
        animation: progress,
        child: child,
        builder: (context, child) => IgnorePointer(
          ignoring: opacity.value == 0,
          child: Transform.translate(
            offset: Offset(0, 12 * (1 - progress.value)),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _SearchInput extends StatelessWidget {
  const _SearchInput({
    required this.expansion,
    required this.controller,
    required this.focusNode,
    required this.autoFocus,
    required this.onSubmitted,
    required this.onClear,
  });

  final Animation<double> expansion;
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool autoFocus;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final l10n = AppLocalizations.of(context)!;
    final accent = AppDesignTokens.accentOf(context);
    final subtle = AppDesignTokens.inkSubtleOf(context);
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadius.md),
      borderSide: BorderSide(color: AppDesignTokens.strokeOf(context)),
    );
    final targetWidth = (width - AppResponsive.compactBreakpoint - 16)
        .clamp(AppTopNavBar.searchWidth, 360.0);
    return WindowDragExclusion(
      child: FadeTransition(
        opacity: expansion.drive(
          // 一开始移动就盖住原入口，避免两个放大镜同时可见。
          CurveTween(curve: const Interval(0, .04, curve: AppMotion.settle)),
        ),
        child: AnimatedBuilder(
          animation: expansion,
          builder: (context, child) {
            final t = expansion.value;
            // 左边的导航占满剩余空间，右侧的下载和头像始终不动。
            return SizedBox(
              width: AppTopNavBar.searchWidth + (targetWidth - AppTopNavBar.searchWidth) * t,
              height: AppTopNavBar.searchHeight + (36 - AppTopNavBar.searchHeight) * t,
              child: child,
            );
          },
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            autofocus: autoFocus,
            textInputAction: TextInputAction.search,
            textAlignVertical: TextAlignVertical.center,
            onEditingComplete: controller.clearComposing,
            onSubmitted: onSubmitted,
            cursorColor: accent,
            style: TextStyle(fontSize: 13, color: AppDesignTokens.inkOf(context)),
            decoration: InputDecoration(
              isDense: true,
              hintText: l10n.searchHint,
              hintStyle: TextStyle(fontSize: 13, color: subtle),
              filled: true,
              fillColor: AppDesignTokens.surfaceOf(context),
              contentPadding: const EdgeInsets.only(right: 12),
              prefixIconConstraints: const BoxConstraints.tightFor(
                width: 36,
                height: 36,
              ),
              prefixIcon: PressScale(
                child: IconButton(
                  tooltip: MaterialLocalizations.of(context).searchFieldLabel,
                  onPressed: () {
                    focusNode.requestFocus();
                    onSubmitted(controller.text);
                  },
                  padding: EdgeInsets.zero,
                  icon: Icon(Symbols.search_rounded, size: 18, color: subtle),
                ),
              ),
              suffixIconConstraints: const BoxConstraints(maxHeight: 36),
              suffixIcon: ValueListenableBuilder<TextEditingValue>(
                valueListenable: controller,
                builder: (context, value, child) =>
                    value.text.isEmpty ? const SizedBox(width: 8) : child!,
                child: PressScale(
                  child: IconButton(
                    tooltip: l10n.clear,
                    onPressed: onClear,
                    padding: EdgeInsets.zero,
                    icon: Icon(Symbols.close_rounded, size: 16, color: subtle),
                  ),
                ),
              ),
              enabledBorder: border,
              focusedBorder: border.copyWith(
                borderSide: BorderSide(color: accent, width: 1.4),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SearchHeader extends StatelessWidget {
  const _SearchHeader({
    required this.menus,
    required this.gutter,
    required this.onBack,
    required this.query,
    required this.notifier,
    required this.showFilters,
    required this.options,
    required this.countLabel,
  });

  final MenuController menus;
  final double gutter;
  final VoidCallback onBack;
  final SearchQuery query;
  final SearchQueryNotifier notifier;
  final bool showFilters;
  final SearchOptionCatalog? options;
  final String? countLabel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final locale = searchOptionLocaleKey(Localizations.localeOf(context));
    final catalog = options;
    final genres = catalog?.genres;
    final selectedGenre = genres?.canonical(query.genre);
    final compact = AppResponsive.isCompact(MediaQuery.sizeOf(context).width);
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 4, gutter, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PressScale(
                child: IconButton(
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  onPressed: onBack,
                  color: AppDesignTokens.inkSubtleOf(context),
                  icon: const Icon(Symbols.arrow_back_rounded, size: 20),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        query.hasSearchCriteria
                            ? l10n.seResults
                            : l10n.recommendedVideos,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 20,
                          color: AppDesignTokens.inkOf(context),
                        ),
                      ),
                    ),
                    if (countLabel != null && !compact) ...[
                      const SizedBox(width: 12),
                      Text(
                        countLabel!,
                        style: TextStyle(
                          fontSize: 12,
                          color: AppDesignTokens.inkSubtleOf(context),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (showFilters && catalog != null)
                RawMenuAnchorGroup(
                  controller: menus,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (catalog.sorts.options.isNotEmpty)
                        Tooltip(
                          message: l10n.sortOrder,
                          child: SettingsSelect<String>(
                            value: catalog.sorts.canonical(query.sort),
                            options: [
                              for (final option in catalog.sorts.options)
                                option.searchKey ?? '',
                            ],
                            label: (key) => key.isEmpty
                                ? l10n.searchSortGeneral
                                : catalog.sorts.localize(key, locale) ?? key,
                            onSelected: notifier.sort,
                          ),
                        ),
                      const SizedBox(width: 8),
                      _MoreFiltersMenu(
                        options: catalog,
                        query: query,
                        notifier: notifier,
                      ),
                    ],
                  ),
                ),
            ],
          ),
          if (showFilters) ...[
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 32),
              child: genres == null
                  ? null
                  : UnderlineTabStrip(
                      wrap: true,
                      spacing: 4,
                      labels: [
                        for (final item in genres.options)
                          item.searchKey == null
                              ? l10n.all
                              : item.labelFor(locale),
                      ],
                      index: genres.options.indexWhere(
                        (item) => (item.searchKey ?? '') == selectedGenre,
                      ),
                      onSelected: (index) =>
                          notifier.genre(genres.options[index].searchKey ?? ''),
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 分类浏览页的统计行：左「共 N 部作品」+ 提示，右侧「综合/最新/热门」排序胶囊。
///
/// 设计稿：`共 536 部作品` 14 Bold `#1B1B1F`；`按更新时间倒序 · 向下滚动自动加载`
/// 12 `#9595A0`；排序胶囊组 `#E7E7ED` 圆角8、28 高，选中项白底 + 墨字。
class _CategoryStatsBar extends StatelessWidget {
  const _CategoryStatsBar({
    required this.query,
    required this.options,
    required this.notifier,
    this.showSort = true,
    this.total,
  });

  final SearchQuery query;
  final SearchOptionCatalog? options;
  final SearchQueryNotifier notifier;
  final bool showSort;
  final int? total;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    // 设计稿分类页只露三个排序：综合 / 最新 / 热门（视觉优先，写死这三个名字）。
    // 站点真实的排序键不一定叫这两个名字，所以这里用「第 0/1/2 个排序项」来承载，
    // 名字按设计稿显示，点击仍切到真实排序键。
    final catalog = options;
    final real = catalog?.sorts.options.take(3).toList() ?? const [];
    final designLabels = [l10n.seSortComprehensive, l10n.seSortLatest, l10n.seSortPopular];
    final chips = <({String label, String? key})>[
      for (var i = 0; i < 3; i++)
        (
          label: designLabels[i],
          key: real.length > i ? (real[i].searchKey ?? '') : null,
        ),
    ];
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppResponsive.pageGutterFor(MediaQuery.sizeOf(context).width),
        18,
        AppResponsive.pageGutterFor(MediaQuery.sizeOf(context).width),
        10,
      ),
      child: Row(
        children: [
          if (total != null && total! > 0) ...[
            Text(
              l10n.scheduleTotalWorks(total!),
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: AppDesignTokens.inkOf(context),
              ),
            ),
            const SizedBox(width: 16),
            Text(
              l10n.scheduleSortHint,
              style: TextStyle(
                fontSize: 12,
                color: AppDesignTokens.inkMutedOf(context),
              ),
            ),
          ],
          if (showSort) const Spacer(),
          if (showSort)
            Container(
              height: 28,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: AppDesignTokens.fieldFillOf(context),
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final chip in chips)
                  Builder(
                    builder: (context) {
                      // 选中判定：综合 = 空排序键；其余按真实键比。
                      final selected = (chip.key ?? '') == query.sort;
                      return PressScale(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(AppRadius.xs),
                          onTap: chip.key == null
                              ? null
                              : () => notifier.sort(chip.key!),
                          child: Container(
                            width: 48,
                            height: 20,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: selected
                                  ? AppDesignTokens.surfaceOf(context)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(AppRadius.xs),
                            ),
                            child: Text(
                              chip.label,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: selected
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                                color: selected
                                    ? AppDesignTokens.inkOf(context)
                                    : AppDesignTokens.inkSubtleOf(context),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 「更多筛选」：把发布日期、时长、标签、作者收进一个菜单，菜单项直接显示当前取值。
class _MoreFiltersMenu extends StatelessWidget {
  const _MoreFiltersMenu({
    required this.options,
    required this.query,
    required this.notifier,
  });

  final SearchOptionCatalog options;
  final SearchQuery query;
  final SearchQueryNotifier notifier;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final locale = searchOptionLocaleKey(Localizations.localeOf(context));
    final dates = options.releaseDates;
    final durations = options.durations;
    final active = [
      query.date.isNotEmpty,
      query.duration.isNotEmpty,
      query.tags.isNotEmpty,
      query.type == 'artist',
    ].where((value) => value).length;
    return MenuAnchor(
      alignmentOffset: const Offset(0, 4),
      menuChildren: [
        SubmenuButton(
          leadingIcon: const Icon(Symbols.calendar_month_rounded, size: 18),
          menuChildren: [
            for (final item in dates.options)
              MenuItemButton(
                onPressed: () => notifier.date(item.searchKey ?? ''),
                child: Text(
                  (item.searchKey ?? '').isEmpty
                      ? l10n.all
                      : item.labelFor(locale),
                ),
              ),
            const Divider(height: 8),
            MenuItemButton(
              onPressed: () async {
                final date = await _showDateFilter(
                  context,
                  query.date,
                  dates.options,
                  locale,
                );
                if (date != null) notifier.date(date);
              },
              child: Text(l10n.specificYearMonth),
            ),
          ],
          child: Text(
            l10n.releaseDate(
              query.date.isEmpty
                  ? l10n.all
                  : dates.localize(query.date, locale) ?? query.date,
            ),
          ),
        ),
        SubmenuButton(
          leadingIcon: const Icon(Symbols.schedule_rounded, size: 18),
          menuChildren: [
            for (final item in durations.options)
              MenuItemButton(
                onPressed: () => notifier.duration(item.searchKey ?? ''),
                child: Text(
                  (item.searchKey ?? '').isEmpty
                      ? l10n.all
                      : item.labelFor(locale),
                ),
              ),
          ],
          child: Text(
            l10n.duration(
              query.duration.isEmpty
                  ? l10n.all
                  : durations.localize(query.duration, locale) ??
                        query.duration,
            ),
          ),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Symbols.sell_rounded, size: 18),
          onPressed: () async {
            final selection = await _showTagFilter(
              context,
              query.tags,
              query.broad,
              options,
              locale,
            );
            if (selection != null) {
              notifier.tags(selection.tags, selection.broad);
            }
          },
          child: Text(
            query.tags.isEmpty
                ? l10n.tags
                : l10n.tagsSelected(query.tags.length),
          ),
        ),
        MenuItemButton(
          leadingIcon: Icon(
            query.type == 'artist'
                ? Symbols.check_rounded
                : Symbols.person_search_rounded,
            size: 18,
          ),
          onPressed: () =>
              notifier.type(query.type == 'artist' ? '' : 'artist'),
          child: Text(l10n.searchAuthors),
        ),
        if (active > 0) ...[
          const Divider(height: 8),
          MenuItemButton(
            leadingIcon: const Icon(Symbols.filter_alt_off_rounded, size: 18),
            onPressed: () => notifier.replace(
              SearchQuery(
                text: query.text,
                genre: query.genre,
                sort: query.sort,
              ),
            ),
            child: Text(l10n.clear),
          ),
        ],
      ],
      builder: (context, controller, child) {
        final open = controller.isOpen;
        return PressScale(
          child: TextButton.icon(
            onPressed: open ? controller.close : controller.open,
            style: TextButton.styleFrom(
              overlayColor: Colors.transparent,
              foregroundColor: active > 0 || open
                  ? AppDesignTokens.accentOf(context)
                  : AppDesignTokens.inkSubtleOf(context),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
            ),
            icon: const Icon(Symbols.tune_rounded, size: 18),
            label: Text(
              active == 0
                  ? l10n.searchMoreFilters
                  : '${l10n.searchMoreFilters} · $active',
            ),
          ),
        );
      },
    );
  }
}

enum _DateMode { range, month }

Future<String?> _showDateFilter(
  BuildContext context,
  String currentDate,
  List<SearchOption> options,
  String locale,
) => showAppDialog<String>(
  context: context,
  builder: (context) => _DateFilterDialog(
    currentDate: currentDate,
    options: options,
    locale: locale,
  ),
);

class _DateFilterDialog extends StatefulWidget {
  const _DateFilterDialog({
    required this.currentDate,
    required this.options,
    required this.locale,
  });

  final String currentDate;
  final List<SearchOption> options;
  final String locale;

  @override
  State<_DateFilterDialog> createState() => _DateFilterDialogState();
}

class _DateFilterDialogState extends State<_DateFilterDialog> {
  _DateMode _mode = _DateMode.range;
  String _range = '';
  String _year = '';
  String _month = '';

  @override
  void initState() {
    super.initState();
    if (widget.options
        .map((item) => item.searchKey)
        .contains(widget.currentDate)) {
      _range = widget.currentDate;
    } else if (widget.currentDate.isNotEmpty) {
      final values = widget.currentDate.split(' ');
      _year = values.take(2).join(' ');
      _month = values.length > 2 ? values.skip(2).take(2).join(' ') : '';
      _mode = _DateMode.month;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final years = [
      for (var year = DateTime.now().year; year >= 1990; year--) l10n.seYearLabel('$year'),
    ];
    return AlertDialog(
      title: Text(l10n.releaseDateTitle),
      // 对话框基准宽随文字缩放，放大后内容不被挤窄，上限取内容区宽保证小窗不溢出。
      content: SizedBox(
        width: AppResponsive.scaled(context, 360).clamp(
          0.0,
          AppResponsive.contentWidthFor(MediaQuery.sizeOf(context).width),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 换成 g1455 的分段控件：按住时整条选中胶囊会像水珠一样抬起来。
            // 配色接回主题色，不然默认的 iOS 白胶囊在暗色弹窗里会显得没接上主题。
            GlassSegmentedControl(
              segments: [Text(l10n.dateRange), Text(l10n.specificYearMonth)],
              selectedIndex: _mode.index,
              onSelected: (index) =>
                  setState(() => _mode = _DateMode.values[index]),
              thumbColor: AppDesignTokens.accentOf(context),
            ),
            const SizedBox(height: 16),
            if (_mode == _DateMode.range)
              DropdownButtonFormField<String>(
                initialValue: _range,
                decoration: InputDecoration(labelText: l10n.releaseDateTitle),
                items: widget.options
                    .map(
                      (item) => DropdownMenuItem(
                        value: item.searchKey ?? '',
                        child: Text(
                          (item.searchKey?.isEmpty ?? true)
                              ? l10n.all
                              : item.labelFor(widget.locale),
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (value) => setState(() => _range = value ?? ''),
              )
            else
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField(
                      initialValue: _year,
                      decoration: InputDecoration(labelText: l10n.year),
                      items: ['', ...years]
                          .map(
                            (value) => DropdownMenuItem(
                              value: value,
                              child: Text(
                                value.isEmpty ? l10n.allYears : value,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (value) => setState(() => _year = value ?? ''),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField(
                      initialValue: _month,
                      decoration: InputDecoration(labelText: l10n.month),
                      items:
                          [
                                for (var month = 1; month <= 12; month++)
                                  l10n.seMonthLabel('$month'),
                                '',
                              ]
                              .map(
                                (value) => DropdownMenuItem(
                                  value: value,
                                  child: Text(
                                    value.isEmpty ? l10n.allMonths : value,
                                  ),
                                ),
                              )
                              .toList(),
                      onChanged: (value) =>
                          setState(() => _month = value ?? ''),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
      actions: [
        PressScale(
          child: TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.cancel),
          ),
        ),
        PressScale(
          child: FilledButton(
            onPressed: () => Navigator.pop(
              context,
              _mode == _DateMode.range
                  ? _range
                  : [
                      _year,
                      _month,
                    ].where((value) => value.isNotEmpty).join(' '),
            ),
            child: Text(l10n.apply),
          ),
        ),
      ],
    );
  }
}

class _TagSelection {
  const _TagSelection(this.tags, this.broad);

  final List<String> tags;
  final bool broad;
}

Future<_TagSelection?> _showTagFilter(
  BuildContext context,
  List<String> selectedTags,
  bool broad,
  SearchOptionCatalog catalog,
  String locale,
) => showAppDialog<_TagSelection>(
  context: context,
  builder: (context) => _TagFilterDialog(
    selectedTags: selectedTags,
    broad: broad,
    catalog: catalog,
    locale: locale,
  ),
);

class _TagFilterDialog extends StatefulWidget {
  const _TagFilterDialog({
    required this.selectedTags,
    required this.broad,
    required this.catalog,
    required this.locale,
  });

  final List<String> selectedTags;
  final bool broad;
  final SearchOptionCatalog catalog;
  final String locale;

  @override
  State<_TagFilterDialog> createState() => _TagFilterDialogState();
}

class _TagFilterDialogState extends State<_TagFilterDialog>
    with SingleTickerProviderStateMixin {
  late final Set<String> _selected;
  late final TabController _tabController;
  final _tagSearchController = TextEditingController();
  late bool _broad;
  late String _group;
  var _searchKeyword = '';

  @override
  void initState() {
    super.initState();
    _selected = widget.selectedTags.map(widget.catalog.canonicalTag).toSet();
    _broad = widget.broad;
    _group = widget.catalog.tags.keys.first;
    _tabController = TabController(
      length: widget.catalog.tags.length,
      vsync: this,
    );
  }

  @override
  void dispose() {
    _tagSearchController.dispose();
    _tabController.dispose();
    super.dispose();
  }

  List<SearchOption> _filteredAcrossGroups(String needle) {
    final lower = needle.trim().toLowerCase();
    final matched = <SearchOption>[];
    final seen = <String>{};
    for (final group in widget.catalog.tags.values) {
      for (final option in group.options) {
        final key = option.searchKey ?? '';
        if (key.isEmpty || !seen.add(key)) continue;
        final label = option.labelFor(widget.locale).toLowerCase();
        if (label.contains(lower) || key.toLowerCase().contains(lower)) {
          matched.add(option);
        }
      }
    }
    return matched;
  }

  String _labelForTagKey(String key) {
    for (final group in widget.catalog.tags.values) {
      for (final option in group.options) {
        if (option.searchKey == key) return option.labelFor(widget.locale);
      }
    }
    return key;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    final availableHeight =
        MediaQuery.sizeOf(context).height -
        MediaQuery.viewInsetsOf(context).vertical;
    final dialogHeight = (availableHeight - 120).clamp(220.0, 560.0).toDouble();
    final needle = _searchKeyword.trim();
    final searching = needle.isNotEmpty;
    final searchMatches = searching ? _filteredAcrossGroups(needle) : null;
    return AlertDialog(
      title: Row(
        children: [
          Text(
            _selected.isEmpty
                ? l10n.tags
                : '${l10n.tags} · ${_selected.length}',
          ),
          const Spacer(),
          if (_selected.isNotEmpty)
            PressScale(
              child: TextButton.icon(
                onPressed: () => setState(_selected.clear),
                icon: const Icon(Symbols.delete_sweep_rounded, size: 16),
                label: Text(isEn ? 'Clear all' : '清空已选'),
              ),
            ),
        ],
      ),
      // 对话框基准宽随文字缩放，放大后内容不被挤窄，上限取内容区宽保证小窗不溢出。
      content: SizedBox(
        width: AppResponsive.scaled(context, 560).clamp(
          0.0,
          AppResponsive.contentWidthFor(MediaQuery.sizeOf(context).width),
        ),
        height: dialogHeight,
        child: Column(
          children: [
            TextField(
              controller: _tagSearchController,
              onChanged: (value) => setState(() => _searchKeyword = value),
              decoration: InputDecoration(
                isDense: true,
                hintText: isEn ? 'Filter tags...' : '实时搜索标签…',
                prefixIcon: const Icon(Symbols.search_rounded, size: 18),
                suffixIcon: needle.isEmpty
                    ? null
                    : PressScale(
                        child: IconButton(
                          iconSize: 16,
                          tooltip: l10n.clear,
                          onPressed: () {
                            _tagSearchController.clear();
                            setState(() => _searchKeyword = '');
                          },
                          icon: const Icon(Symbols.close_rounded),
                        ),
                      ),
                border: OutlineInputBorder(
                  borderRadius: AppRadius.all(AppRadius.md),
                ),
              ),
            ),
            if (_selected.isNotEmpty) ...[
              const SizedBox(height: 8),
              SizedBox(
                height: 36,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final key in _selected)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: InputChip(
                          label: Text(
                            _labelForTagKey(key),
                            style: const TextStyle(fontSize: 12),
                          ),
                          onDeleted: () => setState(() => _selected.remove(key)),
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                  ],
                ),
              ),
            ],
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.broadMatch),
              subtitle: Text(l10n.broadMatchDescription),
              value: _broad,
              onChanged: (value) => setState(() => _broad = value),
            ),
            if (!searching)
              TabBar(
                controller: _tabController,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: widget.catalog.tags.keys
                    .map((group) => InkTab(text: _tagGroupLabel(l10n, group)))
                    .toList(growable: false),
                onTap: (index) => setState(
                  () => _group = widget.catalog.tags.keys.elementAt(index),
                ),
              ),
            const SizedBox(height: 8),
            Expanded(
              child: searching
                  ? (searchMatches!.isEmpty
                        ? Center(
                            child: Text(
                              l10n.noSearchResults,
                              style: TextStyle(
                                fontSize: 13,
                                color: AppDesignTokens.inkMutedOf(context),
                              ),
                            ),
                          )
                        : ListView(
                            children: [
                              _TagGroup(
                                tags: searchMatches,
                                locale: widget.locale,
                                selected: _selected,
                                onChanged: (tag, selected) {
                                  setState(() {
                                    if (selected) {
                                      _selected.add(tag);
                                    } else {
                                      _selected.remove(tag);
                                    }
                                  });
                                },
                              ),
                            ],
                          ))
                  : AppContentSwitcher(
                      direction: 0,
                      child: ListView(
                        key: ValueKey<String>(_group),
                        children: [
                          _TagGroup(
                            tags: widget.catalog.tags[_group]!.options,
                            locale: widget.locale,
                            selected: _selected,
                            onChanged: (tag, selected) {
                              setState(() {
                                if (selected) {
                                  _selected.add(tag);
                                } else {
                                  _selected.remove(tag);
                                }
                              });
                            },
                          ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
      actions: [
        PressScale(
          child: TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.cancel),
          ),
        ),
        PressScale(
          child: FilledButton(
            onPressed: () => Navigator.pop(
              context,
              _TagSelection(_selected.toList()..sort(), _broad),
            ),
            child: Text(l10n.apply),
          ),
        ),
      ],
    );
  }
}

/// 已生效的高级筛选条件平铺条：让日期、时长、作者与标签一目了然，支持单点删除或一键清空。
class _ActiveFilterChips extends StatelessWidget {
  const _ActiveFilterChips({
    required this.gutter,
    required this.query,
    required this.options,
    required this.notifier,
  });

  final double gutter;
  final SearchQuery query;
  final SearchOptionCatalog options;
  final SearchQueryNotifier notifier;

  String _tagLabel(String key, String locale) {
    for (final group in options.tags.values) {
      for (final option in group.options) {
        if (option.searchKey == key) return option.labelFor(locale);
      }
    }
    return key;
  }

  @override
  Widget build(BuildContext context) {
    final hasExtra =
        query.date.isNotEmpty ||
        query.duration.isNotEmpty ||
        query.type == 'artist' ||
        query.tags.isNotEmpty;
    if (!hasExtra) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context)!;
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    final locale = searchOptionLocaleKey(Localizations.localeOf(context));
    final accent = AppDesignTokens.accentOf(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 2, gutter, 6),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (query.date.isNotEmpty)
              InputChip(
                avatar: Icon(
                  Symbols.calendar_month_rounded,
                  size: 16,
                  color: accent,
                ),
                label: Text(
                  options.releaseDates.localize(query.date, locale) ??
                      query.date,
                  style: const TextStyle(fontSize: 12),
                ),
                visualDensity: VisualDensity.compact,
                onDeleted: () => notifier.date(''),
              ),
            if (query.duration.isNotEmpty)
              InputChip(
                avatar: Icon(
                  Symbols.schedule_rounded,
                  size: 16,
                  color: accent,
                ),
                label: Text(
                  options.durations.localize(query.duration, locale) ??
                      query.duration,
                  style: const TextStyle(fontSize: 12),
                ),
                visualDensity: VisualDensity.compact,
                onDeleted: () => notifier.duration(''),
              ),
            if (query.type == 'artist')
              InputChip(
                avatar: Icon(
                  Symbols.person_search_rounded,
                  size: 16,
                  color: accent,
                ),
                label: Text(
                  l10n.searchAuthors,
                  style: const TextStyle(fontSize: 12),
                ),
                visualDensity: VisualDensity.compact,
                onDeleted: () => notifier.type(''),
              ),
            for (final tag in query.tags)
              InputChip(
                avatar: Icon(Symbols.sell_rounded, size: 15, color: accent),
                label: Text(
                  _tagLabel(tag, locale),
                  style: const TextStyle(fontSize: 12),
                ),
                visualDensity: VisualDensity.compact,
                onDeleted: () {
                  final next = query.tags
                      .where((item) => item != tag)
                      .toList(growable: false);
                  notifier.tags(next, query.broad);
                },
              ),
            PressScale(
              child: TextButton.icon(
                onPressed: () => notifier.replace(
                  SearchQuery(
                    text: query.text,
                    genre: query.genre,
                    sort: query.sort,
                  ),
                ),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                ),
                icon: const Icon(Symbols.filter_alt_off_rounded, size: 16),
                label: Text(
                  isEn ? 'Clear filters' : '清空筛选',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 搜索历史胶囊条：在未输入关键词时展示最近搜索记录，支持点击复现、单条删除与一键清空。
class _SearchHistoryBar extends ConsumerWidget {
  const _SearchHistoryBar({
    required this.gutter,
    required this.onSelect,
  });

  final double gutter;
  final ValueChanged<SearchQuery> onSelect;

  String _summarize(SearchQuery query) {
    final parts = <String>[
      if (query.text.trim().isNotEmpty) query.text.trim(),
      if (query.genre.isNotEmpty) query.genre,
      if (query.tags.isNotEmpty) '#${query.tags.take(2).join(' #')}',
    ];
    return parts.isEmpty ? query.date : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(searchHistoryProvider).valueOrNull;
    if (history == null || history.isEmpty) return const SizedBox.shrink();
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    final recent = history.take(12).toList(growable: false);
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 2, gutter, 8),
      child: Row(
        children: [
          Icon(
            Symbols.history_rounded,
            size: 16,
            color: AppDesignTokens.inkMutedOf(context),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final item in recent)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InputChip(
                        label: Text(
                          _summarize(item),
                          style: const TextStyle(fontSize: 12),
                        ),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => onSelect(item),
                        onDeleted: () => unawaited(
                          ref.read(searchHistoryProvider.notifier).remove(item),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          PressScale(
            child: TextButton(
              onPressed: () =>
                  unawaited(ref.read(searchHistoryProvider.notifier).clear()),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              ),
              child: Text(
                isEn ? 'Clear' : '清空',
                style: TextStyle(
                  fontSize: 12,
                  color: AppDesignTokens.inkMutedOf(context),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TagGroup extends StatelessWidget {
  const _TagGroup({
    required this.tags,
    required this.locale,
    required this.selected,
    required this.onChanged,
  });

  final List<SearchOption> tags;
  final String locale;
  final Set<String> selected;
  final void Function(String tag, bool selected) onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: tags
              .map(
                (tag) => FilterChip(
                  label: Text(tag.labelFor(locale)),
                  selected: selected.contains(tag.searchKey),
                  onSelected: (value) => onChanged(tag.searchKey ?? '', value),
                ),
              )
              .toList(),
        ),
      ],
    ),
  );
}

String _tagGroupLabel(AppLocalizations l10n, String group) => switch (group) {
  'video_attributes' => l10n.tagVideoAttributes,
  'character_relationships' => l10n.tagRelationships,
  'characteristics' => l10n.tagCharacterSettings,
  'appearance_and_figure' => l10n.tagAppearance,
  'story_location' => l10n.tagSettings,
  'story_plot' => l10n.tagStory,
  'sex_positions' => l10n.tagPositions,
  _ => group,
};

/// 结果网格的行列间距，与 [VideoCardGrid] 里一致。
const _gridSpacing = 20.0;

/// 海报卡封面以下要留的高度，与 [VideoCardGrid] 的海报卡公式一致：
/// 有作者 / 评分 / 上传时间时同横版卡（56），都没有时只剩标题一行（40 + 间隙 8）。
double _posterCardMetaHeight(List<VideoCard> videos) =>
    videos.any(hasVideoCardMeta) ? 56 : 48;

/// 首屏 + 已经接上的页拼成的一条瀑布流；推荐位没有分页，只看首屏。
List<VideoCard> _mergedVideos(
  SearchResult result,
  List<VideoCard>? appended,
  SearchQuery query,
) {
  return !query.hasSearchCriteria
      ? result.items
      : [...result.items, ...?appended];
}

/// 还能不能往下接。
///
/// 推荐位没有分页（总页数恒为 1），天然不会触发加载。
/// 看的是「已经被要走的页码」（[loadedPages]，由页面喂进来的分页状态提供），
/// 而不是站点给的总页数：页码只是分页条的遗留概念，瀑布流不显示它。
bool _hasMorePages(SearchResult result, SearchQuery query, int loadedPages) {
  return query.hasSearchCriteria &&
      result.totalPages > 1 &&
      loadedPages < result.totalPages;
}

/// 结果区：首屏（[SearchResult]）+ 后续接上的页（[more]）拼成一条瀑布流。
///
/// 以前这里是「一页一屏 + 底部分页条」，滚到底要回头去点下一个箭头；站点本来就是
/// 一页一页给数据，所以改成滚到底自动往下列，翻页条整个去掉。分页条同时还挤在结果
/// 和右下角悬浮按钮之间，去掉之后列表能多吃一段高度。
class _SearchResultsGrid extends ConsumerWidget {
  const _SearchResultsGrid({
    super.key,
    required this.result,
    required this.more,
    required this.query,
    required this.scrollController,
    required this.loadedPages,
    required this.onLoadMore,
    required this.onRetryMore,
  });

  /// 首屏（已经是第 1 页）。
  final SearchResult result;

  /// 第 2 页往后的追加结果；还没接过页时是空的。
  final AsyncValue<List<VideoCard>> more;

  final SearchQuery query;
  final ScrollController scrollController;

  /// 首屏之后已经接上的页数（由分页状态提供，页面 watch 到变化后传进来）。
  final int loadedPages;

  final Future<void> Function() onLoadMore;
  final VoidCallback onRetryMore;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final screenW = MediaQuery.sizeOf(context).width;
    final videos = _mergedVideos(result, more.valueOrNull, query);
    final hasMore = _hasMorePages(result, query, loadedPages);
    final loading = more.isLoading;
    final failure = more.error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: VideoCardGrid(
            videos: videos,
            cardsPerRow: screenW >= 1600
                ? 8
                : (screenW >= 1200 ? 7 : (screenW >= 900 ? 6 : 4)),
            horizontal: true,
            // 这页右下角浮着刷新 / 回到顶部，末尾得把高度让出来，
            // 否则滚到底时最后一行右侧那张卡被按钮压住点不到。
            bottomPadding: floatingActionsClearance + (hasMore ? 56 : 0),
            // 竖版海报结果按海报比例留高，不再裁成 16:9 的一条。
            coverAspectRatio: _posterAspectRatio,
            controller: scrollController,
            itemBuilder: (context, index, video, _) {
              final tile = VideoCardTile(
                video: video,
                horizontal: true,
                coverAspectRatio: _posterAspectRatio,
                // 统一入口：Windows 上按设置弹出独立播放窗口，其余平台窗口内跳转。
                onTap: video.id.isEmpty
                    ? null
                    : () => openVideo(context, ref, video.id),
              );
              // 末尾卡片上挂 probe：它被建出来（滚进缓存区）时去要下一页。
              if (!hasMore || index != videos.length - 1) {
                return tile;
              }
              return _LoadMoreProbe(onProbe: onLoadMore, child: tile);
            },
          ),
        ),
        // 页尾只在「正在接下一页」或「接失败了」时才占位置：以前这里常驻一根
        // 「第几页 / 共几页」的分页条，瀑布流本来就靠滚动表达进度，留着只是噪音。
        if (hasMore && (loading || failure != null))
          SizedBox(
            height: 40,
            child: Center(
              child: loading
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  : PressScale(
                      child: TextButton.icon(
                        onPressed: onRetryMore,
                        icon: const Icon(Symbols.refresh_rounded, size: 18),
                        label: Text(l10n.retry),
                      ),
                    ),
            ),
          ),
      ],
    );
  }
}

/// 分类浏览页的结果区：整页滚动视图里的一节（sliver）。
///
/// 与首页分区同一套做法：结果是 CustomScrollView 里真正的 sliver 网格，卡片按需构建。
/// 不把 [VideoCardGrid] 撑高后塞进外层滚动视图：那样接上来的每一页都会立刻全部实例化，
/// 越往下翻越卡。末尾卡片上挂 [_LoadMoreProbe]，滚进缓存区就去要下一页；
/// 列数、卡片高度与 [VideoCardGrid] 的海报卡保持一致。
class _BrowseResults extends ConsumerWidget {
  const _BrowseResults({
    required this.viewportWidth,
    required this.results,
    required this.more,
    required this.query,
    required this.loadedPages,
    required this.emptyMessage,
    required this.onRetry,
    required this.onCloudflareVerified,
    required this.onLoadMore,
    required this.onRetryMore,
  });

  /// 外层视口的可用宽度（由外层 LayoutBuilder 提供，避免滚动时 SliverLayoutBuilder 每帧重建网格）。
  final double viewportWidth;

  /// 首屏的加载状态：加载中 / 出错 / 首屏数据三态都在结果区里自己消化。
  final AsyncValue<SearchResult> results;

  /// 第 2 页往后的追加结果；还没接过页时是空的。
  final AsyncValue<List<VideoCard>> more;

  final SearchQuery query;

  /// 首屏之后已经接上的页数。
  final int loadedPages;

  final String emptyMessage;
  final VoidCallback onRetry;
  final Future<void> Function(Object error) onCloudflareVerified;
  final Future<void> Function() onLoadMore;
  final VoidCallback onRetryMore;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final loading = more.isLoading;
    final appended = more.valueOrNull;
    final failure = more.error;
    return results.when(
      loading: () => const SliverFillRemaining(
        hasScrollBody: false,
        child: Center(child: M3EContainedLoadingIndicator()),
      ),
      error: (error, stackTrace) => SliverFillRemaining(
        hasScrollBody: false,
        child: AppErrorView(
          error: error,
          onRetry: onRetry,
          onCloudflareVerified: () => onCloudflareVerified(error),
        ),
      ),
      data: (page) => _BrowseResultsGrid(
        viewportWidth: viewportWidth,
        videos: _mergedVideos(page, appended, query),
        // 还能不能往下接，要等首屏数据到手才算得出来。
        hasMore: _hasMorePages(page, query, loadedPages),
        loading: loading,
        failure: failure,
        onLoadMore: onLoadMore,
        onRetryMore: onRetryMore,
        retryLabel: l10n.retry,
        emptyMessage: emptyMessage,
      ),
    );
  }
}

/// 分类浏览页结果区里真正铺卡片的几节 sliver：网格 + 页尾。
class _BrowseResultsGrid extends ConsumerWidget {
  const _BrowseResultsGrid({
    required this.viewportWidth,
    required this.videos,
    required this.hasMore,
    required this.loading,
    required this.failure,
    required this.onLoadMore,
    required this.onRetryMore,
    required this.retryLabel,
    required this.emptyMessage,
  });

  final double viewportWidth;
  final List<VideoCard> videos;
  final bool hasMore;
  final bool loading;
  final Object? failure;
  final Future<void> Function() onLoadMore;
  final VoidCallback onRetryMore;
  final String retryLabel;
  final String emptyMessage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (videos.isEmpty) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: _EmptyState(message: emptyMessage),
      );
    }
    // 列数与卡片宽度直接按外层视口宽度计算；不放进 SliverLayoutBuilder，
    // 否则每次滚动偏移变化都会在每帧触发 SliverGrid 全量重建。
    final width = viewportWidth;
    final gutter = AppResponsive.pageGutterFor(
      MediaQuery.sizeOf(context).width,
    );
    final columns = width >= 1600
        ? 8
        : (width >= 1200
              ? 7
              : (width >= 900 ? 6 : 4));
    final cardWidth =
        (width - gutter * 2 - _gridSpacing * (columns - 1)) / columns;
    return SliverMainAxisGroup(
      slivers: [
        SliverPadding(
          // 这页右下角浮着刷新 / 回到顶部，末尾得把高度让出来，
          // 否则滚到底时最后一行右侧那张卡被按钮压住点不到。
          padding: EdgeInsets.fromLTRB(
            gutter,
            12,
            gutter,
            floatingActionsClearance +
                (hasMore ? 56 : 0) +
                MediaQuery.paddingOf(context).bottom,
          ),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: _gridSpacing,
              crossAxisSpacing: _gridSpacing,
              mainAxisExtent:
                  cardWidth / _posterAspectRatio +
                  _posterCardMetaHeight(videos),
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                final video = videos[index];
                final tile = VideoCardTile(
                  video: video,
                  horizontal: true,
                  // 竖版海报结果按海报比例留高，不再裁成 16:9 的一条。
                  coverAspectRatio: _posterAspectRatio,
                  // 统一入口：Windows 上按设置弹出独立播放窗口，其余平台窗口内跳转。
                  onTap: video.id.isEmpty
                      ? null
                      : () => openVideo(context, ref, video.id),
                );
                if (!hasMore || index != videos.length - 1) {
                  return tile;
                }
                return _LoadMoreProbe(onProbe: onLoadMore, child: tile);
              },
              childCount: videos.length,
            ),
          ),
        ),
        // 页尾只在「正在接下一页」或「接失败了」时才占位置。
        if (hasMore && (loading || failure != null))
          SliverToBoxAdapter(
            child: SizedBox(
              height: 40,
              child: Center(
                child: loading
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      )
                    : PressScale(
                        child: TextButton.icon(
                          onPressed: onRetryMore,
                          icon: const Icon(
                            Symbols.refresh_rounded,
                            size: 18,
                          ),
                          label: Text(retryLabel),
                        ),
                      ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 末尾卡片上的探针：它被建出来（也就是滚进缓存区）时去要下一页。
///
/// 与首页分区用的是同一套做法 —— 只在 `initState` 里试一次的话，一次失败就会把
/// 这一行永久卡住；`didUpdateWidget` 让父级重建时还能再试。
class _LoadMoreProbe extends StatefulWidget {
  const _LoadMoreProbe({required this.onProbe, required this.child});

  final Future<void> Function() onProbe;
  final Widget child;

  @override
  State<_LoadMoreProbe> createState() => _LoadMoreProbeState();
}

class _LoadMoreProbeState extends State<_LoadMoreProbe> {
  @override
  void initState() {
    super.initState();
    _probe();
  }

  @override
  void didUpdateWidget(_LoadMoreProbe oldWidget) {
    super.didUpdateWidget(oldWidget);
    _probe();
  }

  void _probe() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(widget.onProbe());
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Symbols.search_off_rounded, size: 56),
        const SizedBox(height: 12),
        Text(message, style: Theme.of(context).textTheme.bodyLarge),
        const SizedBox(height: 6),
        Text(
          l10n.seNoMatchHint,
          style: TextStyle(
            fontSize: 12,
            color: AppDesignTokens.inkMutedOf(context),
          ),
        ),
      ],
    ),
    );
  }
}

/// 分类浏览 / 搜索结果首屏的骨架：按真实列数铺占位卡，带轻微呼吸。
///
/// 只画两排——首屏能看到的量。画更多没意义，反而让人以为加载了很多内容。
/// 入场淡入一次，系统「减少动画」时直接呈现终态。
class _BrowseSkeleton extends StatefulWidget {
  const _BrowseSkeleton();

  @override
  State<_BrowseSkeleton> createState() => _BrowseSkeletonState();
}

class _BrowseSkeletonState extends State<_BrowseSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppMotion.showcase,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 一次性淡入就停，不循环。
    //
    // 试过 `repeat(reverse: true)` 做呼吸：`pumpAndSettle` 永远等不到静止，
    // 整页测试全部超时；持续重绘对「只是等数据」的占位也没必要。
    // 这与 [FadeSlideIn] 的约定一致：入场只做一次，不回退、不循环。
    if (!motionEnabledOf(context)) {
      _controller.value = 1;
      return;
    }
    if (_controller.isDismissed) _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final gutter = AppResponsive.pageGutterFor(width);
    final columns = width >= 1600
        ? 8
        : (width >= 1200 ? 7 : (width >= 900 ? 6 : 4));
    final surface = AppDesignTokens.fieldFillOf(context);
    // 用 Column + Row 手工排，不用 GridView：骨架嵌在整页的 SingleChildScrollView
    // 里（见 [SearchPage] 的滚动结构），可滚动组件在里面拿不到有界高度，
    // 会直接报 `RenderBox was not laid out`。
    //
    // 卡片总高走与真实网格**同一个公式**（`cardWidth / 比例 + 文字区`），
    // 文字区取 [_posterCardMetaHeight] 的 56（骨架按「有作者/评分」那档画，
    // 多数结果都有）。原来只留 `8+9+6+9 = 32`，每行比真实矮 24，
    // 数据到达时每一排卡片都往上跳。
    final cardWidth =
        (width - gutter * 2 - _gridSpacing * (columns - 1)) / columns;
    final cardHeight = cardWidth / _posterAspectRatio + 56;
    Widget card() => SizedBox(
      height: cardHeight,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: _posterAspectRatio,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
            ),
          ),
          // 文字区按真实卡片的 56 排：标题一行 + 元信息一行，剩下的是底部留白。
          const SizedBox(height: 8),
          FractionallySizedBox(
            widthFactor: .78,
            alignment: Alignment.centerLeft,
            child: Container(
              height: 9,
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(AppRadius.xs),
              ),
            ),
          ),
          const SizedBox(height: 6),
          FractionallySizedBox(
            widthFactor: .45,
            alignment: Alignment.centerLeft,
            child: Container(
              height: 9,
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(AppRadius.xs),
              ),
            ),
          ),
          const Spacer(),
        ],
      ),
    );
    return FadeTransition(
      key: const ValueKey('browse-skeleton'),
      opacity: Tween<double>(begin: .35, end: .6).animate(_controller),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(gutter, 12, gutter, 12),
            child: Column(
              children: [
                for (var row = 0; row < 2; row++) ...[
                  if (row > 0) const SizedBox(height: _gridSpacing),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var col = 0; col < columns; col++) ...[
                        if (col > 0) const SizedBox(width: _gridSpacing),
                        Expanded(child: card()),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
