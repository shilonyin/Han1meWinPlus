import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/scheduler.dart';

import '../navigation/app_shell.dart';
import '../shared/cinema_hero_backdrop.dart';
import '../shared/hero_glass_search_field.dart';
import '../shared/hero_theme.dart';
import 'package:g1455/g1455.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../core/scroll_tuning.dart';
import '../../data/assets/search_option_catalog.dart';
import '../../data/remote/han1me_api.dart'
    show CloudflareChallengeException, SearchResult;
import '../../data/remote/jav/jav_site.dart';
import '../../domain/models/search_query.dart';
import '../../domain/models/video.dart';
import '../settings/settings_controller.dart';
import '../shared/app_error.dart';
import '../shared/press_scale.dart';
import '../shared/scroll_actions.dart';
import '../shared/underline_tab_strip.dart';
import '../../data/local/video_meta_cache.dart';
import '../shared/video_card.dart';
import '../video/play_window.dart';
import 'search_controller.dart';
import 'search_suggestions.dart';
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
  const SearchPage({super.key, required this.request});

  final SearchRouteRequest request;

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final _textController = TextEditingController();
  final _scrollController = ScrollController();
  ScheduleLayout _scheduleLayout = ScheduleLayout.poster;
  DateTime? _selectedDate;
  /// 详情页 uploadDate（「2026-11-23」）按视频 id 缓存，用于按具体日期分组。
  final _uploadDates = <String, DateTime>{};
  final _uploadDateRequests = <String, Future<void>>{};

  /// 为每个番剧预取详情页 uploadDate（「2026-11-23」），用于按具体日期分组。
  void _prefetchUploadDates(List<VideoCard> items) {
    final settings = ref.read(settingsProvider).valueOrNull;
    if (settings == null) return;
    final repository = ref.read(han1meRepositoryProvider);
    for (final video in items) {
      if (video.id.isEmpty ||
          _uploadDates.containsKey(video.id) ||
          _uploadDateRequests.containsKey(video.id)) {
        continue;
      }
      final request = repository
          .video(settings.resolvedBaseUrl, video.id)
          .then<void>((detail) {
            final date = detail.uploadDate;
            if (!mounted || date == null || date.isEmpty) return;
            final parsed = DateTime.tryParse(date);
            if (parsed == null) return;
            setState(() => _uploadDates[video.id] = parsed);
          })
          .catchError((_) {});
      _uploadDateRequests[video.id] = request;
      unawaited(request.whenComplete(() {
        _uploadDateRequests.remove(video.id);
      }));
    }
  }
  final _searchFocus = FocusNode();

  /// body 的几何 key（滚动容器锚点）。
  final _panelHostKey = GlobalKey();
  final _fieldKey = GlobalKey();

  /// 输入框聚焦时在它下方铺开「搜索历史 + 热门」面板。
  var _panelOpen = false;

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
    _searchFocus.addListener(_onFocusChange);
  }

  void _onFocusChange() {
    final open = _searchFocus.hasFocus;
    if (!mounted || open == _panelOpen) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _panelOpen = _searchFocus.hasFocus);
      });
      return;
    }
    setState(() => _panelOpen = open);
  }

  void _closePanel() {
    _searchFocus.unfocus();
    if (_panelOpen) setState(() => _panelOpen = false);
  }

  @override
  void didUpdateWidget(covariant SearchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.request == widget.request) return;
    _textController.text = ref.read(searchQueryProvider(widget.request)).text;
  }

  @override
  void dispose() {
    _searchFocus.removeListener(_onFocusChange);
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
    final settings = ref.watch(settingsProvider).valueOrNull;
    final pageBackground =
        (settings?.amoledApplies(Theme.of(context).brightness) ?? false)
        ? Colors.black
        : AppPageColors.of(Theme.of(context).brightness);
    final javSource = javSiteFor(baseUrl) != null;
    final l10n = AppLocalizations.of(context)!;
    // 往下接的页（瀑布流）。首屏由上面那条 provider 负责，这里只管第 2 页往后。
    final more = ref.watch(searchMoreResultsProvider(request));
    final paging = ref.read(searchMoreResultsProvider(request).notifier);
    final page = result.valueOrNull;
    // 只有新番预告使用放送表；里番、泡面番等分类继续走原分类浏览。
    final scheduleMode = query.text.trim().isEmpty &&
        (query.genre == '新番預告' || query.genre == '新番预告');
    final scheduleItems = page?.items ?? const <VideoCard>[];
    // 从详情页预取 uploadDate（「2026-11-23」），按具体日期分组。
    if (scheduleMode) _prefetchUploadDates(scheduleItems);
    final scheduleGroups = <DateTime, List<VideoCard>>{};
    for (final v in scheduleItems) {
      final date = _uploadDates[v.id] ?? parseUploadTime(v.uploadTime);
      if (date == null) continue;
      final day = DateTime(date.year, date.month, date.day);
      scheduleGroups.putIfAbsent(day, () => []).add(v);
    }
    final scheduleDates = scheduleGroups.keys.toList()
      ..sort((a, b) => b.compareTo(a));
    // 首屏换了（新关键词 / 新标签）时要重新数页码，否则会把上一组条件的「已翻到第几页」
    // 带过来，表现是「换了条件第一次滚动就跳页」。
    if (page != null) {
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
      if (_textController.text != next.text) {
        _textController.value = _textController.value.copyWith(
          text: next.text,
          selection: TextSelection.collapsed(offset: next.text.length),
        );
      }
    });
    void submit(String value) {
      notifier.text(value.trim());
      unawaited(
        ref
            .read(searchHistoryProvider.notifier)
            .record(ref.read(searchQueryProvider(request))),
      );
    }

    Future<void> loadMore() async {
      final current = ref.read(searchResultsProvider(request)).valueOrNull;
      if (current == null) return;
      await ref
          .read(searchMoreResultsProvider(request).notifier)
          .next(query, totalPages: current.totalPages);
    }

    // 分类浏览模式：无关键词、只指定了分类（侧栏「里番 / 泡面番」点进来就是这种）。
    // 设计稿的「分类列表页」和「搜索结果页」是两种布局：分类页没有顶栏搜索框，
    // 而是「页头大标题 + 统计行」，也没有分类页签行。
    final browseMode = query.text.trim().isEmpty && query.genre.isNotEmpty;
    // 内容区限宽 1600 居中后的左右留白，hero 文字与统计行共用同一条线。
    final pageGutter = AppResponsive.pageGutterFor(
      MediaQuery.sizeOf(context).width,
    );
    // 浅色没有背景图，标题区收紧；深色保持原来的沉浸式 hero 高度。
    final heroHeight = heroIsDark(context)
        ? cinemaHeroHeight(MediaQuery.sizeOf(context))
        : (MediaQuery.sizeOf(context).height * 0.40).clamp(340.0, 460.0);
    // 放送表只压缩前景内容占位，背景仍按完整 Hero 高度绘制。
    final scheduleContentHeroHeight = heroIsDark(context)
        ? (heroHeight * .40).clamp(220.0, 280.0)
        : heroHeight;
    // 分类 hero 的背景直接用列表页已经拿到的封面。
    //
    // 原来这里对前 5 个作品各读一次 `videoDetailProvider`，也就是一进分区页
    // 就额外拉 5 个 `/watch?v=` 详情页，只为换成横版视频帧。代价是：
    //   * 多 5 个请求（每个 1.3–1.8 秒），和列表页自己抢带宽；
    //   * 详情图没回来之前 hero 只有深色底 —— 首屏会先黑一块再出图。
    // 列表封面本来就是这张卡要显示的图，放大后配合渐隐与光晕足够用，
    // 而且首屏立即有画面。
    // 优先用缓存里的**横版**封面（详情页的 `player.poster`，高清、构图对），
    // 没有缓存时才退回列表的竖版海报。
    //
    // 这样两条路都不吃亏：
    //   * 曾经为这张卡补过元数据（主页预热 / 悬停 / 之前进过这个分区）→ 直接用高清横版，
    //     且**不再发请求**，分区页保持半秒内出内容；
    //   * 完全没缓存 → 立刻用竖版海报铺满（放大后有渐隐和光晕遮罩），不会先黑一块。
    final metaCache = ref.read(videoMetaCacheProvider);
    final heroItems = (result.valueOrNull?.items ?? const <VideoCard>[])
        .where((item) => item.id.isNotEmpty)
        .take(5)
        .toList(growable: false);
    final heroCovers = <String>[];
    for (var i = 0; i < heroItems.length; i++) {
      final item = heroItems[i];
      final cachedCard = metaCache.read(item.id);
      var url = cachedCard?.heroCoverUrl ?? '';
      // 兼容旧缓存：`heroCoverUrl` 是这次新加的字段，之前写进去的记录没有它；
      // 但那些记录的 `coverUrl` 存的正是详情页的横版图（`videoCardMetaProvider`
      // 写入的就是 `detail.coverUrl`），可以直接拿来用。
      if (url.isEmpty) url = cachedCard?.coverUrl ?? '';
      if (url.isEmpty) {
        // 轮播的每一张都要横版：只用竖版兜底时，除首图外几张放大后会明显发虚。
        // 代价是首次进入最多并发 5 个详情页（实测 page ready 约 1.3 秒）；
        // 这些结果会连同 `heroCoverUrl` 一起落盘，**第二次起直接命中缓存、零请求**。
        // 也就是说：只有第一次慢，之后又快又清晰。
        url = ref.watch(videoCardMetaProvider(item.id)).valueOrNull?.heroCoverUrl ?? '';
      }
      if (url.isEmpty) url = item.coverUrl;
      if (url.isNotEmpty) heroCovers.add(url);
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
                  children: const [
                    Icon(
                      Symbols.local_fire_department_rounded,
                      size: 15,
                      color: Color(0xFFFF3B47),
                    ),
                    SizedBox(width: 4),
                    Text(
                      '分类浏览',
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
                  '完整目录：按标题搜索，或让筛选为你推荐要看的内容。',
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
                  child: KeyedSubtree(
                    key: _fieldKey,
                    child: HeroGlassSearchField(
                      controller: _textController,
                      focusNode: _searchFocus,
                      hintText: '按标题搜索',
                      onSubmitted: submit,
                      onClear: () {
                        _textController.clear();
                        notifier.text('');
                      },
                    ),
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

    final pageWidget = Scaffold(
      // 设计稿顶栏：左侧返回按钮 32×32 圆角10，右侧搜索框撑满剩余宽度
      // （1280 画布里 1000 宽，即内容区左右各留 204-176=28 边距）。
      appBar: browseMode
          ? null
          : AppBar(
              // 设计稿搜索页：← 与搜索框那一行落在 y64~111（框高 48），页头总高 112。
              toolbarHeight: 112,
              leadingWidth: 0,
              automaticallyImplyLeading: false,
              backgroundColor: pageBackground,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              titleSpacing: 0,
              title: Padding(
                padding: EdgeInsets.fromLTRB(
                  AppResponsive.pageGutterFor(MediaQuery.sizeOf(context).width),
                  64,
                  AppResponsive.pageGutterFor(MediaQuery.sizeOf(context).width),
                  0,
                ),
                child: Row(
                  children: [
                    PressScale(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                        onTap: () => context.pop(),
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: AppDesignTokens.fieldFillOf(context),
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                          ),
                          child: Icon(
                            Symbols.arrow_back_rounded,
                            size: 16,
                            color: AppDesignTokens.inkSubtleOf(context),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: KeyedSubtree(
                        key: _fieldKey,
                        child: _SearchInput(
                          controller: _textController,
                          focusNode: _searchFocus,
                          hintText: l10n.searchHint,
                          autoFocus:
                              request.initialUrl == null &&
                              request.initialQuery == null,
                          compact: false,
                          onSubmitted: submit,
                          onClear: () {
                            _textController.clear();
                            notifier.text('');
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
      body: Stack(
        key: _panelHostKey,
        children: [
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
                      builder: (context, _) => Transform.translate(
                        offset: Offset(
                          0,
                          _scrollController.hasClients
                              ? -_scrollController.offset
                              : 0,
                        ),
                        child: WeeboxScheduleHeroBackdrop(
                          coverUrls: heroCovers,
                          background: pageBackground,
                          height: heroHeight +
                              (heroIsDark(context)
                                  ? cinemaHeroBackdropOverflow
                                  : 0),
                        ),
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

                    // 搜索框缩小放左下方，与右侧排版切换同一行（Weebox 的 Filter titles + 切换）。
                    Padding(
                      padding: EdgeInsets.fromLTRB(pageGutter, 20, pageGutter, 12),
                      child: Row(
                        children: [
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 400),
                            child: KeyedSubtree(
                              key: _fieldKey,
                              child: HeroGlassSearchField(
                                controller: _textController,
                                focusNode: _searchFocus,
                                hintText: '按标题搜索',
                                onSubmitted: submit,
                                onClear: () {
                                  _textController.clear();
                                  notifier.text('');
                                },
                              ),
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
                        total: result.valueOrNull?.totalPages,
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
                                WeeboxScheduleBody(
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
                                      label: const Text('加载失败，点击重试'),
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
                    builder: (context, _) => Transform.translate(
                      offset: Offset(
                        0,
                        _scrollController.hasClients ? -_scrollController.offset : 0,
                      ),
                      child: browseBackdrop,
                    ),
                  ),
                ),
                CustomScrollView(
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
                        total: result.valueOrNull?.totalPages,
                      ),
                    ),
                    _BrowseResults(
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
                // AV 视频源只有关键词搜索（没有 hanime1 那套分类/排序/标签筛选），
                // 所以整行筛选控件直接不渲染，避免点了没效果的假控件。
                //
                // 分类浏览模式也不显示「分类页签行 / 整排排序胶囊」——设计稿的分类页
                // 是「统计行 + 右侧 3 个排序胶囊」，见 _CategoryStatsBar。
                if (!javSource) ...[
                  _GenreTabs(
                    options: options,
                    query: query,
                    notifier: notifier,
                  ),
                  _SortRow(options: options, query: query, notifier: notifier),
                ],
                Expanded(
                  child: Stack(
                    children: [
                      result.when(
                        // 与分类浏览同一套骨架：结果区先把网格结构摆出来，数据到了原地换内容。
                        loading: () => const _BrowseSkeleton(),
                        error: (error, stackTrace) => AppErrorView(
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
                            ? _EmptyState(
                                message:
                                    javSource &&
                                        query.text.trim().isEmpty &&
                                        query.genre.isEmpty
                                    ? l10n.javSourceSearchHint
                                    : l10n.noSearchResults,
                              )
                            : _SearchResultsGrid(
                                key: ValueKey(query),
                                result: page,
                                more: more,
                                query: query,
                                scrollController: _scrollController,
                                // B 方案重画：搜索结果统一走竖版海报网格。
                                posterLayout: true,
                                // 搜索结果页有「搜索结果 共 N 条」这一行；
                                // 分类浏览页走整页滚动，不经过这里。
                                showTitle: true,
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
          if (_buildSuggestionsPanel(context) case final panel?) panel,
        ],
      ),
    );

    // 设计稿的搜索页/分类页左侧都是同一条常驻侧栏（`base_search.png` 与
    // `base_category_hentai.png` 两张都画了 logo+导航+账号卡），但 `/search` 挂在
    // 根导航器上（它会被视频页这类全屏页 push），拿不到 StatefulNavigationShell，
    // 所以这里直接复用公开的侧栏组件，桌面宽度下把它摆在左侧。
    // 顶部导航框架下，搜索页是 push 的全屏页，不再自绘左侧栏（原宽屏左栏已移除）。
    // 分类浏览（里番 / 泡面番）属于顶层导航的一个分栏，补一条与首页一致的
    // 半透明浮层导航，页面整体下移让出导航高度；搜索结果态是临时页，不加。
    if (browseMode) {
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
    return pageWidget;
  }

  void _applySuggestion(SearchQuery query) {
    _closePanel();
    ref.read(searchQueryProvider(widget.request).notifier).replace(query);
  }

  Widget? _buildSuggestionsPanel(BuildContext context) {
    final fieldBox = _fieldKey.currentContext?.findRenderObject() as RenderBox?;
    final hostBox =
        _panelHostKey.currentContext?.findRenderObject() as RenderBox?;
    if (fieldBox == null ||
        hostBox == null ||
        !fieldBox.hasSize ||
        !hostBox.hasSize) {
      return null;
    }
    final fieldTopLeft =
        fieldBox.localToGlobal(Offset.zero) -
        hostBox.localToGlobal(Offset.zero);
    final width = fieldBox.size.width.clamp(240.0, 640.0);
    final left = fieldTopLeft.dx.clamp(
      0.0,
      (hostBox.size.width - width).clamp(0.0, double.infinity),
    );
    final top = (fieldTopLeft.dy + fieldBox.size.height + 6).clamp(
      0.0,
      double.infinity,
    );
    return Positioned(
      left: left,
      top: top,
      width: width,
      child: IgnorePointer(
        ignoring: !_panelOpen,
        child: AnimatedSlide(
          duration: AppMotion.standard,
          curve: AppMotion.settle,
          offset: _panelOpen ? Offset.zero : const Offset(0, -0.03),
          child: AnimatedOpacity(
            duration: AppMotion.brief,
            opacity: _panelOpen ? 1 : 0,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(AppRadius.md),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x55000000),
                    blurRadius: 20,
                    offset: Offset(0, 8),
                  ),
                ],
              ),
              child: SearchSuggestions(
                width: width,
                maxHeight: (MediaQuery.sizeOf(context).height - 220).clamp(
                  200.0,
                  560.0,
                ),
                onSelected: _applySuggestion,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 搜索页顶部输入框：圆角填充、右侧「清除 + 搜索」，样式对齐主流视频站点。
class _SearchInput extends StatelessWidget {
  const _SearchInput({
    required this.controller,
    required this.focusNode,
    required this.hintText,
    required this.autoFocus,
    required this.onSubmitted,
    required this.onClear,
    this.compact = false,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hintText;
  final bool autoFocus;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;

  /// 分类浏览页页头用更矮、灰底、更圆的紧凑款（设计稿 34 高、圆角接近药丸、
  /// 底色是灰 #ECECF0 而不是白）。
  final bool compact;

  @override
  Widget build(BuildContext context) {
    // 设计稿 searchBox：1000×48、圆角 12、白底。左侧放大镜 18、文字 14、
    // 右侧清除按钮 26×26 圆角 8 底色 #EDEDF2。不用玻璃胶囊（浅底上和白底同色、
    // 占位字被压得看不见）。
    final height = compact ? 34.0 : 48.0;
    final radius = compact ? AppRadius.pill : AppRadius.md;
    final fill = compact
        ? AppDesignTokens.fieldFillOf(context)
        : AppDesignTokens.surfaceOf(context);
    final verticalPad = compact ? 8.0 : 14.0;
    final iconSize = compact ? 16.0 : 18.0;
    final fontSize = compact ? 12.5 : 14.0;
    return SizedBox(
      height: height,
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        autofocus: autoFocus,
        textInputAction: TextInputAction.search,
        onSubmitted: onSubmitted,
        style: TextStyle(
          fontSize: fontSize,
          color: AppDesignTokens.inkOf(context),
        ),
        decoration: InputDecoration(
          isDense: true,
          hintText: hintText,
          hintStyle: TextStyle(
            fontSize: fontSize,
            color: AppDesignTokens.fieldHint,
          ),
          filled: true,
          fillColor: fill,
          contentPadding: EdgeInsets.symmetric(
            horizontal: 16,
            vertical: verticalPad,
          ),
          prefixIcon: Icon(
            Symbols.search_rounded,
            size: iconSize,
            color: AppDesignTokens.fieldHint,
          ),
          prefixIconConstraints: BoxConstraints(
            minWidth: compact ? 40 : 52,
            minHeight: height,
          ),
          suffixIcon: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: controller,
                builder: (context, value, _) => value.text.isEmpty
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: PressScale(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                            onTap: onClear,
                            child: Container(
                              width: 26,
                              height: 26,
                              decoration: BoxDecoration(
                                color: compact
                                    ? AppDesignTokens.surfaceOf(context)
                                    : AppDesignTokens.fieldFillOf(context),
                                borderRadius: BorderRadius.circular(
                                  AppRadius.sm,
                                ),
                              ),
                              child: Icon(
                                Symbols.close_rounded,
                                size: 14,
                                color: AppDesignTokens.inkSubtleOf(context),
                              ),
                            ),
                          ),
                        ),
                      ),
              ),
              const SizedBox(width: 12),
            ],
          ),
          suffixIconConstraints: BoxConstraints(minHeight: height),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(radius),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(radius),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(radius),
            borderSide: const BorderSide(
              color: AppDesignTokens.accent,
              width: 1.4,
            ),
          ),
        ),
      ),
    );
  }
}

/// 第一行：内容分类页签（全部 / 各分类），选中项染色 + 下划线。
class _GenreTabs extends StatelessWidget {
  const _GenreTabs({
    required this.options,
    required this.query,
    required this.notifier,
  });

  final SearchOptionCatalog? options;
  final SearchQuery query;
  final SearchQueryNotifier notifier;

  @override
  Widget build(BuildContext context) {
    final catalog = options;
    if (catalog == null) return const SizedBox(height: 40);
    final l10n = AppLocalizations.of(context)!;
    final locale = searchOptionLocaleKey(Localizations.localeOf(context));
    final items = catalog.genres.options;
    return SizedBox(
      height: 44,
      child: UnderlineTabStrip(
        center: true,
        // 与首页顶栏同一支胭脂粉：同一个控件在两个页面必须是同一个强调色。
        selectedColor: AppDesignTokens.accent,
        labels: [
          for (final item in items)
            item.searchKey == null ? l10n.all : item.labelFor(locale),
        ],
        index: items.indexWhere(
          (item) => (item.searchKey ?? '') == query.genre,
        ),
        onSelected: (value) => notifier.genre(items[value].searchKey ?? ''),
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
    // 设计稿分类页只露三个排序：综合 / 最新 / 热门（视觉优先，写死这三个名字）。
    // 站点真实的排序键不一定叫这两个名字，所以这里用「第 0/1/2 个排序项」来承载，
    // 名字按设计稿显示，点击仍切到真实排序键。
    final catalog = options;
    final real = catalog?.sorts.options.take(3).toList() ?? const [];
    const designLabels = ['综合', '最新', '热门'];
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
              '共 $total 部作品',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: AppDesignTokens.inkOf(context),
              ),
            ),
            const SizedBox(width: 16),
            Text(
              '按更新时间倒序 · 向下滚动自动加载',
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

/// 第二行：排序方式（文本胶囊）+ 右侧「更多筛选」。
class _SortRow extends StatelessWidget {
  const _SortRow({
    required this.options,
    required this.query,
    required this.notifier,
  });

  final SearchOptionCatalog? options;
  final SearchQuery query;
  final SearchQueryNotifier notifier;

  @override
  Widget build(BuildContext context) {
    final catalog = options;
    final l10n = AppLocalizations.of(context)!;
    if (catalog == null) return const SizedBox(height: 48);
    final locale = searchOptionLocaleKey(Localizations.localeOf(context));
    return SizedBox(
      height: 46,
      child: Stack(
        children: [
          // 排序胶囊居中；两侧留出「更多筛选」的宽度，窄窗时内容仍可横向滚动。
          Center(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 112),
              child: Row(
                children: [
                  for (final item in catalog.sorts.options)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _SortChip(
                        label: item.searchKey == null
                            ? l10n.searchSortGeneral
                            : item.labelFor(locale),
                        selected: (item.searchKey ?? '') == query.sort,
                        onTap: () => notifier.sort(item.searchKey ?? ''),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(right: 12),
              child: _MoreFiltersMenu(
                options: catalog,
                query: query,
                notifier: notifier,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SortChip extends StatelessWidget {
  const _SortChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PressScale(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? scheme.primary : scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          child: Text(
            label,
            maxLines: 1,
            style: TextStyle(
              fontSize: 12.5,
              color: selected ? scheme.onPrimary : scheme.onSurfaceVariant,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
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
    return MenuAnchor(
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
      ],
      builder: (context, controller, child) => PressScale(
        child: TextButton.icon(
          onPressed: controller.open,
          icon: const Icon(Symbols.tune_rounded, size: 18),
          label: Text(l10n.searchMoreFilters),
        ),
      ),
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
      for (var year = DateTime.now().year; year >= 1990; year--) '$year 年',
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
              thumbColor: Theme.of(context).colorScheme.primary,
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
                                  '$month 月',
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
  late bool _broad;
  late String _group;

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
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final availableHeight =
        MediaQuery.sizeOf(context).height -
        MediaQuery.viewInsetsOf(context).vertical;
    final dialogHeight = (availableHeight - 120).clamp(180.0, 520.0).toDouble();
    return AlertDialog(
      title: Text(l10n.tags),
      // 对话框基准宽随文字缩放，放大后内容不被挤窄，上限取内容区宽保证小窗不溢出。
      content: SizedBox(
        width: AppResponsive.scaled(context, 560).clamp(
          0.0,
          AppResponsive.contentWidthFor(MediaQuery.sizeOf(context).width),
        ),
        height: dialogHeight,
        child: Column(
          children: [
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.broadMatch),
              subtitle: Text(l10n.broadMatchDescription),
              value: _broad,
              onChanged: (value) => setState(() => _broad = value),
            ),
            TabBar(
              controller: _tabController,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              tabs: widget.catalog.tags.keys
                  .map((group) => Tab(text: _tagGroupLabel(l10n, group)))
                  .toList(growable: false),
              onTap: (index) => setState(
                () => _group = widget.catalog.tags.keys.elementAt(index),
              ),
            ),
            Expanded(
              child: ListView(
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
  final isRecommendations = query.text.trim().isEmpty && query.genre.isEmpty;
  return isRecommendations
      ? result.items
      : [...result.items, ...?appended];
}

/// 还能不能往下接。
///
/// 推荐位没有分页（总页数恒为 1），天然不会触发加载。
/// 看的是「已经被要走的页码」（[loadedPages]，由页面喂进来的分页状态提供），
/// 而不是站点给的总页数：页码只是分页条的遗留概念，瀑布流不显示它。
bool _hasMorePages(SearchResult result, SearchQuery query, int loadedPages) {
  final isRecommendations = query.text.trim().isEmpty && query.genre.isEmpty;
  return !isRecommendations &&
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
    required this.posterLayout,
    required this.showTitle,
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

  /// 里番 / 泡麵番走竖版海报排版（见 [_posterGenres]）：整张封面可见，且一排六个。
  final bool posterLayout;

  /// 要不要显示「搜索结果 共 N 条」这一行。
  ///
  /// 设计稿把两种页面画成了两套布局：**搜索结果页**有这一行（右侧还带
  /// 全部/视频/作者/标签 四个胶囊），而**分类浏览页**（`base_category_hentai.png`）
  /// 统计行下面直接就是卡片，没有这一行 —— 分类页已经在上面写了「共 N 部作品」，
  /// 再来一行「搜索结果 共 N 条」是两个说法重复，还把整片卡片往下顶了 40px。
  final bool showTitle;

  /// 首屏之后已经接上的页数（由分页状态提供，页面 watch 到变化后传进来）。
  final int loadedPages;

  final Future<void> Function() onLoadMore;
  final VoidCallback onRetryMore;


  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final screenW = MediaQuery.sizeOf(context).width;
    final isRecommendations = query.text.trim().isEmpty && query.genre.isEmpty;
    final videos = _mergedVideos(result, more.valueOrNull, query);
    final hasMore = _hasMorePages(result, query, loadedPages);
    final loading = more.isLoading;
    final failure = more.error;
    final aspectRatio = posterLayout ? _posterAspectRatio : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 没输关键词时这页给的是推荐内容，加个小标题说明一下来源，
        // 免得被当成搜索结果的兜底。
        if (isRecommendations)
          Padding(
            padding: EdgeInsets.fromLTRB(
              AppResponsive.gutterFor(MediaQuery.sizeOf(context).width),
              12,
              AppResponsive.gutterFor(MediaQuery.sizeOf(context).width),
              0,
            ),
            child: Text(
              l10n.recommendedVideos,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        if (showTitle)
          Padding(
            padding: EdgeInsets.fromLTRB(
              AppResponsive.gutterFor(MediaQuery.sizeOf(context).width),
              12,
              AppResponsive.gutterFor(MediaQuery.sizeOf(context).width),
              8,
            ),
            child: Row(
              children: [
                Text(
                  '搜索结果',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  '共 ${videos.length} 条',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        Builder(
          builder: (context) {
            final grid = VideoCardGrid(
              videos: videos,
              cardsPerRow: posterLayout
                  ? (screenW >= 1600
                        ? 8
                        : (screenW >= 1200 ? 7 : (screenW >= 900 ? 6 : 4)))
                  : (screenW >= 1200 ? 5 : (screenW >= 900 ? 4 : 3)),
              horizontal: true,
              // 这页右下角浮着刷新 / 回到顶部，末尾得把高度让出来，
              // 否则滚到底时最后一行右侧那张卡被按钮压住点不到。
              bottomPadding: floatingActionsClearance + (hasMore ? 56 : 0),
              // 竖版海报结果按海报比例留高，不再裁成 16:9 的一条。
              coverAspectRatio: aspectRatio,
              controller: scrollController,
              itemBuilder: (context, index, video, _) {
                final tile = VideoCardTile(
                  video: video,
                  horizontal: true,
                  coverAspectRatio: aspectRatio,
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
            );
            return Expanded(child: grid);
          },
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
    required this.videos,
    required this.hasMore,
    required this.loading,
    required this.failure,
    required this.onLoadMore,
    required this.onRetryMore,
    required this.retryLabel,
    required this.emptyMessage,
  });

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
    return SliverMainAxisGroup(
      slivers: [
        SliverLayoutBuilder(
          builder: (context, constraints) {
            // 列数、卡片宽度都按这一格的真实可用宽度算（同首页分区）。
            final width = constraints.crossAxisExtent;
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
            return SliverPadding(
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
            );
          },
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
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Symbols.search_off_rounded, size: 56),
        const SizedBox(height: 12),
        Text(message, style: Theme.of(context).textTheme.bodyLarge),
        const SizedBox(height: 6),
        Text(
          '试试换个关键词，或清空筛选条件',
          style: TextStyle(
            fontSize: 12,
            color: AppDesignTokens.inkMutedOf(context),
          ),
        ),
      ],
    ),
  );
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
    Widget card() => Column(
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
      ],
    );
    return FadeTransition(
      key: const ValueKey('browse-skeleton'),
      opacity: Tween<double>(begin: .35, end: .6).animate(_controller),
      child: Padding(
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
    );
  }
}
