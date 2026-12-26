import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../core/app_shell.dart';
import '../../data/han1me_repository.dart';
import '../../data/local/author_id_cache.dart';
import '../../data/local/library_repository.dart';
import '../../data/local/video_meta_cache.dart';
import '../../domain/models/video.dart';
import '../account/account_controller.dart';
import '../library/remote_library_controller.dart';
import '../navigation/app_shell.dart';
import '../settings/settings_controller.dart';
import '../shared/app_image_cache.dart';
import '../shared/app_page_transition.dart';
import '../shared/app_toast.dart';
import '../shared/app_top_bar.dart';
import '../shared/fade_slide_in.dart';
import '../shared/hero_theme.dart';
import '../shared/press_scale.dart';
import '../shared/profile_hero_widgets.dart';
import '../shared/underline_tab_strip.dart';
import '../shared/video_card.dart';
import '../video/back_pill_button.dart';
import 'author_controller.dart';

/// 作者页：与「我的」页共享同一套全宽顶通沉浸式 Hero 频道样式。
///
/// 顶部 Hero 背景自动从作者最近更新的作品池中随机挑选一部，拉取该作品详情页的高清封面图
/// 作为全宽背景（底部 32 阶 smoothstep 无缝融进页面底色；详情图加载中或暂无作品时
/// 以星夜 / 晴空默认远景衔接），左侧纵排大头像、作者名、紧凑统计与胶囊按钮排，
/// 下方紧接「作品 / 简介」页签与自适应视频网格。
class AuthorPage extends ConsumerStatefulWidget {
  const AuthorPage({
    super.key,
    required this.artist,
    this.initialArtistId,
    @visibleForTesting this.debugBannerSeed,
  });

  final String artist;

  /// 上游详情页已解析出的站点用户 ID，透传后作者页可直接 1 跳直达上传页。
  final String? initialArtistId;

  /// 测试用随机种子：生产恒为 null，每次进入页面随机挑一部更新作品的详情高清图。
  final int? debugBannerSeed;

  @override
  ConsumerState<AuthorPage> createState() => _AuthorPageState();
}

class _AuthorPageState extends ConsumerState<AuthorPage> {
  /// Hero 资料段与页签区之间的统一留白。
  static const double _sectionGap = 24.0;

  /// 页面底部留白。
  static const double _pageInsetBottom = 40.0;

  /// 每次进入作者页时用于从最近更新作品里随机选图的基准种子。
  late int _bannerSeed;

  /// 用户点击「换一张背景」后的步进偏移。
  int _bannerStep = 0;

  /// 已因竖屏、柱边或加载失败被自动淘汰的作品 id，不再重复探测。
  final Set<String> _rejectedBannerIds = <String>{};

  /// 自动顺延尝试上限，避免全列表均为竖图时持续发网络详情请求。
  static const int _maxAutoBannerFallbacks = 8;

  /// 订阅状态的本地乐观值：点下去立刻变，请求失败再翻回来。
  bool? _override;

  /// 整页共享滚动控制器：同时驱动 Hero 背景平移与作品列表触底自动续分页。
  final ScrollController _pageScroll = ScrollController();

  /// 当前页签：0 = 作品，1 = 简介。
  int _tab = 0;

  /// 最近一次页签切换方向：`+1` 向右、`-1` 向左。
  int _tabDirection = 0;

  /// 作品页签的排序：latest / popular。
  String _sort = authorSortLatest;

  @override
  void initState() {
    super.initState();
    _primeInitialArtistId();
    _bannerSeed = widget.debugBannerSeed ?? math.Random().nextInt(1 << 30);
    _pageScroll.addListener(_onPageScroll);
  }

  void _primeInitialArtistId() {
    final id = widget.initialArtistId?.trim() ?? '';
    if (id.isEmpty) return;
    final baseUrl =
        ref.read(settingsProvider).valueOrNull?.resolvedBaseUrl ?? '';
    AuthorIdCache.remember(baseUrl, widget.artist, id);
  }

  @override
  void didUpdateWidget(covariant AuthorPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialArtistId != widget.initialArtistId ||
        oldWidget.artist != widget.artist) {
      _primeInitialArtistId();
    }
    if (oldWidget.artist != widget.artist) {
      _bannerSeed = widget.debugBannerSeed ?? math.Random().nextInt(1 << 30);
      _bannerStep = 0;
      _rejectedBannerIds.clear();
      _override = null;
      _tab = 0;
      _sort = authorSortLatest;
    }
  }

  @override
  void dispose() {
    _pageScroll.removeListener(_onPageScroll);
    _pageScroll.dispose();
    super.dispose();
  }

  /// 滚到接近页面底部时自动续下一分页。
  void _onPageScroll() {
    if (_tab != 0 || !_pageScroll.hasClients) return;
    final position = _pageScroll.position;
    if (position.pixels < position.maxScrollExtent - 400) return;
    final request = (artist: widget.artist, sort: _sort);
    final state = ref.read(authorVideosProvider(request)).valueOrNull;
    if (state == null || !state.hasMore || state.loadingMore) return;
    ref.read(authorVideosProvider(request).notifier).loadMore();
  }

  bool _persisted() {
    final account = ref.watch(accountProvider).valueOrNull;
    final remote = watchCachedRemoteLibrary(ref, account?.id);
    final library = ref.watch(libraryProvider).value ?? const LibraryState();
    final expected = widget.artist.trim().toLowerCase();
    return (remote?.subscriptionArtists ?? library.artists).any(
      (item) => item.name.trim().toLowerCase() == expected,
    );
  }

  /// 已登录时要有 artistId / token / userId 才能调站点的订阅接口；缺一个就禁用按钮。
  bool _canSubscribe(VideoDetail? profile, String artistId) {
    final account = ref.read(accountProvider).valueOrNull;
    if (account == null) return profile != null;
    return artistId.isNotEmpty &&
        (profile?.csrfToken ?? account.csrfToken) != null &&
        (profile?.subscriptionUserId ?? profile?.currentUserId ?? account.id) !=
            null;
  }

  Future<void> _toggleSubscription(
    VideoDetail? profile,
    String artistId,
  ) async {
    final account = ref.read(accountProvider).valueOrNull;
    final enabled = !(_override ?? _persisted());
    setState(() => _override = enabled);
    try {
      if (account == null) {
        await ref
            .read(libraryProvider.notifier)
            .setSubscription(profile!, enabled);
        return;
      }
      final settings = await ref.read(settingsProvider.future);
      await ref
          .read(han1meRepositoryProvider)
          .setSubscription(
            settings.resolvedBaseUrl,
            profile?.csrfToken ?? account.csrfToken!,
            profile?.subscriptionUserId ??
                profile?.currentUserId ??
                account.id!,
            artistId,
            enabled,
          );
      ref.invalidate(remoteLibraryProvider);
    } catch (_) {
      if (mounted) setState(() => _override = !enabled);
    }
  }

  /// 取第一个非空字符串：头像/名字/用户 id 都有多个来源，按优先级挑。
  String? _firstNonEmpty(List<String?> values) {
    for (final value in values) {
      final trimmed = value?.trim() ?? '';
      if (trimmed.isNotEmpty) return trimmed;
    }
    return null;
  }

  /// 按本次进入的随机种子对最近更新的前 12 部作品做确定性洗牌，并跳过已淘汰的竖屏条目。
  List<VideoCard> _shuffledBannerPool(List<VideoCard> latestItems) {
    final pool = latestItems
        .where((item) => item.id.isNotEmpty)
        .take(12)
        .toList();
    if (pool.length <= 1) return pool;
    final rng = math.Random(_bannerSeed);
    for (var i = pool.length - 1; i > 0; i--) {
      final j = rng.nextInt(i + 1);
      final tmp = pool[i];
      pool[i] = pool[j];
      pool[j] = tmp;
    }
    return pool;
  }

  /// 从随机洗牌后的最新更新作品池里挑出当前待展示的一部未淘汰作品。
  VideoCard? _pickBannerCandidate(List<VideoCard> latestItems) {
    final pool = _shuffledBannerPool(latestItems);
    if (pool.isEmpty) return null;
    final remaining = [
      for (final item in pool)
        if (!_rejectedBannerIds.contains(item.id)) item,
    ];
    if (remaining.isEmpty) return null;
    return remaining[_bannerStep % remaining.length];
  }

  /// 解析当前选中更新作品对应的详情页高清背景图候选列表。
  ///
  /// 优先采用作品详情页的高清横版海报（`videoHeroCoverProvider`），加载中返回空列表先展示
  /// 星夜 / 晴空默认远景避免先竖后横闪切；随后由 [ProfileHeroBackdrop] 实测分辨率与柱边，
  /// 若为竖屏或带柱边则触发回调自动顺延切换到下一部随机更新作品。
  List<String> _resolveAuthorHeroCandidates(VideoCard? candidate) {
    if (candidate == null || candidate.id.isEmpty) return const <String>[];
    final urls = <String>[];
    void addUnique(String raw) {
      final trimmed = raw.trim();
      if (!isValidNetworkImageUrl(trimmed)) return;
      final normalized = heroCoverUrlOf(trimmed);
      if (!urls.contains(normalized)) urls.add(normalized);
    }

    final metaCache = ref.read(videoMetaCacheProvider);
    final cached = metaCache.read(candidate.id);
    final cachedUrl = cached?.heroCoverUrl.trim() ?? '';
    if (isValidNetworkImageUrl(cachedUrl) &&
        !isSignedImageUrlExpired(cachedUrl)) {
      addUnique(cachedUrl);
      return urls;
    }

    final detailCoverAsync = ref.watch(videoHeroCoverProvider(candidate.id));
    final fetched = detailCoverAsync.valueOrNull?.trim() ?? '';
    if (isValidNetworkImageUrl(fetched) && !isSignedImageUrlExpired(fetched)) {
      addUnique(fetched);
      return urls;
    }
    if (detailCoverAsync.isLoading) return const <String>[];

    addUnique(candidate.coverUrl);
    return urls;
  }

  void _rejectBannerCandidate(String videoId) {
    if (!mounted || videoId.isEmpty) return;
    if (_rejectedBannerIds.contains(videoId)) return;
    if (_rejectedBannerIds.length >= _maxAutoBannerFallbacks) return;
    setState(() {
      _rejectedBannerIds.add(videoId);
    });
  }

  /// 「分享」：站点真实的关系页地址是 `/user/<id>/uploaded`。
  Future<void> _share(String name, String artistId) async {
    final settings = await ref.read(settingsProvider.future);
    final url = artistId.isEmpty
        ? Uri.parse(settings.resolvedBaseUrl)
              .replace(path: '/search', queryParameters: {'query': name})
              .toString()
        : Uri.parse(
            settings.resolvedBaseUrl,
          ).replace(path: '/user/$artistId/uploaded').toString();
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    showAppToast(
      context,
      isEn ? 'Author link copied' : '已复制作者主页链接',
      icon: Symbols.link_rounded,
    );
  }

  /// 一键屏蔽 / 取消屏蔽该作者。
  Future<void> _toggleBlockAuthor(String name) async {
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    var blockedNow = false;
    await ref.read(settingsProvider.notifier).saveChanges((current) {
      final exists = current.blockedAuthors.any(
        (item) => item.toLowerCase() == name.toLowerCase(),
      );
      if (exists) {
        blockedNow = false;
        return current.copyWith(
          blockedAuthors: current.blockedAuthors
              .where((item) => item.toLowerCase() != name.toLowerCase())
              .toList(growable: false),
        );
      }
      blockedNow = true;
      return current.copyWith(
        blockedAuthors: [...current.blockedAuthors, name],
      );
    });
    if (!mounted) return;
    showAppToast(
      context,
      blockedNow
          ? (isEn ? 'Blocked author: $name' : '已屏蔽作者：$name')
          : (isEn ? 'Unblocked author: $name' : '已取消屏蔽作者：$name'),
      icon: Symbols.block_rounded,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final request = (artist: widget.artist, sort: _sort);
    final async = ref.watch(authorVideosProvider(request));
    final data = async.valueOrNull;
    // 始终基于最新更新作品列表挑随机详情背景图；切「最热」排序时不闪烁换图。
    final latestData = _sort == authorSortLatest
        ? data
        : (ref
                  .watch(
                    authorVideosProvider((
                      artist: widget.artist,
                      sort: authorSortLatest,
                    )),
                  )
                  .valueOrNull ??
              data);
    final latestItems = latestData?.items ?? const <VideoCard>[];
    final bannerCandidate = _pickBannerCandidate(latestItems);
    final heroCandidates = _resolveAuthorHeroCandidates(bannerCandidate);
    final remainingEligibleCount = _shuffledBannerPool(latestItems)
        .where((item) => !_rejectedBannerIds.contains(item.id))
        .length;
    final canShuffleBanner = remainingEligibleCount > 1;

    final firstId = data == null || data.items.isEmpty
        ? ''
        : data.items.first.id;
    final profile = ref.watch(authorProfileProvider(firstId)).valueOrNull;
    // 主路径 userUploads 已带回完整头像、订阅数和影片数时，跳过冗余的作者卡搜索请求。
    final needAuthorCard = data != null && data.profile == null;
    final card = needAuthorCard
        ? ref.watch(authorCardProvider(widget.artist)).valueOrNull
        : null;
    final subscribed = _override ?? _persisted();

    final size = MediaQuery.sizeOf(context);
    final narrow = AppResponsive.isCompact(size.width);
    final isDark = heroIsDark(context);
    final pageBg = AppDesignTokens.pageBackgroundOf(context);
    final palette = ProfileHeroPalette.of(context);
    final heroHeight = narrow
        ? (size.height * 0.40).clamp(300.0, 360.0).toDouble()
        : (size.height * 0.48).clamp(340.0, 440.0).toDouble();
    final topInset = permanentNavigationDrawer(context)
        ? profileHeroTopNavHeight
        : AppTopBar.controlsInset + 12;
    final contentWidth = AppResponsive.contentWidthFor(
      size.width,
      cap: AppResponsive.wideContentCap,
    );

    return Scaffold(
      backgroundColor: pageBg,
      body: Stack(
        children: [
          // 全宽顶通 Hero 背景：随机取作者更新作品的详情页高清封面，
          // 底部通过 32 阶 smoothstep 无缝融进页面底色，无内部圆角边框。
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: heroHeight + profileHeroBackdropOverflow,
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _pageScroll,
                child: RepaintBoundary(
                  child: ProfileHeroBackdrop(
                    key: const Key('author_hero_backdrop'),
                    isDark: isDark,
                    pageBackground: pageBg,
                    remoteCandidateUrls: heroCandidates,
                    onAllRemoteRejected: bannerCandidate == null
                        ? null
                        : () => _rejectBannerCandidate(bannerCandidate.id),
                  ),
                ),
                builder: (context, child) {
                  final offset = _pageScroll.hasClients
                      ? _pageScroll.offset
                      : 0.0;
                  return Transform.translate(
                    offset: Offset(0, -offset),
                    child: child,
                  );
                },
              ),
            ),
          ),
          ListView(
            controller: _pageScroll,
            padding: const EdgeInsets.fromLTRB(24, 0, 24, _pageInsetBottom),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: contentWidth),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      FadeSlideIn(
                        child: _authorHeroHeader(
                          theme: theme,
                          l10n: l10n,
                          card: card,
                          profile: profile,
                          data: data,
                          subscribed: subscribed,
                          narrow: narrow,
                          heroHeight: heroHeight,
                          topInset: topInset,
                          palette: palette,
                          canShuffleBanner: canShuffleBanner,
                        ),
                      ),
                      const SizedBox(height: _sectionGap),
                      FadeSlideIn(
                        order: 1,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: UnderlineTabStrip(
                                      labels: [
                                        l10n.auTabWorks,
                                        l10n.auTabBio,
                                      ],
                                      index: _tab.clamp(0, 1),
                                      selectedColor: AppDesignTokens.accentOf(
                                        context,
                                      ),
                                      spacing: 8,
                                      onSelected: (index) {
                                        if (index == _tab) return;
                                        setState(() {
                                          _tabDirection = index > _tab ? 1 : -1;
                                          _tab = index;
                                        });
                                      },
                                    ),
                                  ),
                                ),
                                if (_tab == 0) ...[
                                  _sortChip(l10n.latest, authorSortLatest),
                                  const SizedBox(width: 8),
                                  _sortChip(l10n.popular, authorSortPopular),
                                ],
                              ],
                            ),
                            const SizedBox(height: 16),
                            AppContentSwitcher(
                              direction: _tabDirection,
                              expand: false,
                              child: KeyedSubtree(
                                key: ValueKey<int>(_tab),
                                child: _tab == 1
                                    ? _aboutTab(theme, l10n, profile, data)
                                    : _videosTab(
                                        theme,
                                        l10n,
                                        async,
                                        data,
                                        request,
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
          // 仅在大屏挂载顶部透明浮层主导航（与 AppShell 同一断点），窄屏不硬塞避免溢出。
          if (permanentNavigationDrawer(context))
            const Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: AppTopNavBar(overlay: true),
            ),
        ],
      ),
    );
  }

  /// 参考图同款左侧频道式作者资料头：顶部左上返回胶囊，底部叠压大圆头像、
  /// 大粗体作者名、紧凑图标数据行、副标题与胶囊操作按钮排。
  Widget _authorHeroHeader({
    required ThemeData theme,
    required AppLocalizations l10n,
    required VideoCard? card,
    required VideoDetail? profile,
    required AuthorVideos? data,
    required bool subscribed,
    required bool narrow,
    required double heroHeight,
    required double topInset,
    required ProfileHeroPalette palette,
    required bool canShuffleBanner,
  }) {
    final pageProfile = data?.profile;
    final avatar = _firstNonEmpty([
      pageProfile?.avatarUrl,
      card?.coverUrl,
      profile?.artistAvatarUrl,
    ]);
    final name =
        _firstNonEmpty([pageProfile?.name, card?.title, widget.artist]) ??
        widget.artist;
    final artistId =
        _firstNonEmpty([pageProfile?.artistId, profile?.artistId]) ?? '';
    final videoCount = pageProfile?.videoCount ?? data?.items.length ?? 0;
    final subscriberCount = pageProfile?.subscriberCount;
    final avatarRadius = narrow
        ? profileHeroCompactAvatarRadius
        : profileHeroAvatarRadius;
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    final blocked = ref.watch(
      settingsProvider.select(
        (s) =>
            s.valueOrNull?.blockedAuthors.any(
              (item) => item.toLowerCase() == name.toLowerCase(),
            ) ??
            false,
      ),
    );

    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: heroHeight),
      child: Padding(
        padding: EdgeInsets.fromLTRB(0, topInset + 12, 0, 8),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.topLeft,
              child: BackPillButton(onTap: () => Navigator.maybePop(context)),
            ),
            const SizedBox(height: 24),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                _avatar(theme, avatar, avatarRadius, palette),
                SizedBox(width: narrow ? 16 : 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // 第 1 行：大粗体作者名。
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: narrow ? 22 : 28,
                          fontWeight: FontWeight.w800,
                          height: 1.15,
                          color: palette.ink,
                          shadows: palette.textShadows,
                        ),
                      ),
                      const SizedBox(height: 6),
                      // 第 2 行：紧凑图标数据行（作品数 / 粉丝数 / 更新摘要）。
                      Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (artistId.isNotEmpty)
                            Text(
                              '@$artistId',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: palette.inkSubtle,
                                shadows: palette.textShadows,
                              ),
                            ),
                          _statInline(
                            icon: Symbols.movie_rounded,
                            number: '$videoCount',
                            label: l10n.auStatWorks,
                            palette: palette,
                          ),
                          if (subscriberCount != null)
                            _statInline(
                              icon: Symbols.group_rounded,
                              number: '$subscriberCount',
                              label: l10n.auStatFollowers,
                              palette: palette,
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      // 第 3 行：更新状态副标题。
                      Text(
                        l10n.auFrequentUpdates(videoCount),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: palette.inkSubtle,
                          shadows: palette.textShadows,
                        ),
                      ),
                      const SizedBox(height: 12),
                      // 第 4 行：胶囊操作按钮排（关注 / 分享 / 换一张背景 / 屏蔽）。
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          ProfileHeroPillButton(
                            buttonKey: const Key('author_subscribe_button'),
                            palette: palette,
                            primary: !subscribed,
                            icon: subscribed
                                ? Symbols.check_rounded
                                : Symbols.favorite_rounded,
                            label: subscribed ? l10n.subscribed : l10n.subscribe,
                            tooltip: subscribed
                                ? l10n.subscribed
                                : l10n.subscribe,
                            onPressed: _canSubscribe(profile, artistId)
                                ? () => _toggleSubscription(profile, artistId)
                                : null,
                          ),
                          ProfileHeroPillButton(
                            palette: palette,
                            icon: Symbols.share_rounded,
                            label: l10n.share,
                            tooltip: l10n.share,
                            onPressed: () => unawaited(_share(name, artistId)),
                          ),
                          if (canShuffleBanner)
                            PressScale(
                              child: IconButton(
                                key: const Key('author_shuffle_banner_button'),
                                tooltip: isEn ? 'Shuffle banner' : '换一张背景',
                                style: IconButton.styleFrom(
                                  overlayColor: Colors.transparent,
                                  backgroundColor: palette.pillFill,
                                  hoverColor: palette.pillHoverFill,
                                  foregroundColor: palette.ink,
                                  side: palette.isDark
                                      ? null
                                      : BorderSide(color: palette.pillBorder),
                                  minimumSize: const Size(36, 36),
                                  fixedSize: const Size(36, 36),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  padding: EdgeInsets.zero,
                                ),
                                icon: const Icon(
                                  Symbols.shuffle_rounded,
                                  size: 18,
                                ),
                                onPressed: () =>
                                    setState(() => _bannerStep++),
                              ),
                            ),
                          PressScale(
                            child: IconButton(
                              tooltip: blocked
                                  ? (isEn ? 'Unblock author' : '取消屏蔽作者')
                                  : (isEn ? 'Block author' : '屏蔽该作者'),
                              style: IconButton.styleFrom(
                                overlayColor: Colors.transparent,
                                backgroundColor: palette.pillFill,
                                hoverColor: palette.pillHoverFill,
                                foregroundColor: blocked
                                    ? theme.colorScheme.error
                                    : palette.ink,
                                side: palette.isDark
                                    ? null
                                    : BorderSide(color: palette.pillBorder),
                                minimumSize: const Size(36, 36),
                                fixedSize: const Size(36, 36),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                padding: EdgeInsets.zero,
                              ),
                              icon: const Icon(Symbols.block_rounded, size: 18),
                              onPressed: () =>
                                  unawaited(_toggleBlockAuthor(name)),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _statInline({
    required IconData icon,
    required String number,
    required String label,
    required ProfileHeroPalette palette,
  }) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 14, color: palette.inkSubtle),
      const SizedBox(width: 4),
      Text(
        number,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: palette.ink,
          shadows: palette.textShadows,
        ),
      ),
      const SizedBox(width: 4),
      Text(
        label,
        style: TextStyle(
          fontSize: 13,
          color: palette.inkSubtle,
          shadows: palette.textShadows,
        ),
      ),
    ],
  );

  Widget _avatar(
    ThemeData theme,
    String? url,
    double radius,
    ProfileHeroPalette palette,
  ) => DecoratedBox(
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(color: palette.avatarBorder, width: 2),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: palette.isDark ? .36 : .14),
          blurRadius: 16,
          offset: const Offset(0, 6),
        ),
      ],
    ),
    child: CircleAvatar(
      radius: radius,
      backgroundColor: palette.avatarFill,
      backgroundImage: url == null ? null : appNetworkImage(url),
      child: url != null
          ? null
          : Text(
              widget.artist.isEmpty ? '?' : widget.artist.characters.first,
              style: theme.textTheme.headlineMedium?.copyWith(
                color: palette.ink,
                fontWeight: FontWeight.w700,
              ),
            ),
    ),
  );

  /// 「简介」页签：作者资料里的描述文本（拿不到就给一句占位说明）。
  Widget _aboutTab(
    ThemeData theme,
    AppLocalizations l10n,
    VideoDetail? profile,
    AuthorVideos? data,
  ) {
    final bio = profile?.description;
    final paragraphs = bio == null ? const <String>[] : _bioParagraphs(bio);
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
      decoration: BoxDecoration(
        color: heroCardFillOf(context),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(
          color: AppDesignTokens.strokeOf(context).withValues(alpha: 0.45),
        ),
      ),
      child: paragraphs.isEmpty
          ? _emptyBio(l10n)
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Symbols.notes_rounded,
                  size: 24,
                  color: AppDesignTokens.accentOf(context),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var index = 0; index < paragraphs.length; index++) ...[
                        if (index > 0) const SizedBox(height: 16),
                        Text(
                          paragraphs[index],
                          style: TextStyle(
                            fontSize: 15,
                            height: 1.8,
                            color: AppDesignTokens.inkOf(context),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  Widget _emptyBio(AppLocalizations l10n) => Row(
    children: [
      Icon(
        Symbols.notes_rounded,
        size: 24,
        color: AppDesignTokens.inkMutedOf(context),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Text(
          l10n.auNoBio,
          style: TextStyle(
            fontSize: 14,
            color: AppDesignTokens.inkMutedOf(context),
          ),
        ),
      ),
    ],
  );

  /// 「作品」页签：自适应作品网格 + 底部续分页加载提示。
  Widget _videosTab(
    ThemeData theme,
    AppLocalizations l10n,
    AsyncValue<AuthorVideos> async,
    AuthorVideos? data,
    AuthorRequest request,
  ) {
    return async.when(
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (error, _) => _errorView(theme, l10n, error, request),
      data: (value) {
        if (value.items.isEmpty) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 48),
            child: Center(
              child: Text(
                l10n.noSearchResults,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          );
        }
        return LayoutBuilder(
          builder: (context, constraints) {
            final columns = AppResponsive.columnsFor(
              availableWidth: constraints.maxWidth,
              minCardWidth: 240,
              maxColumns: 8,
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                VideoCardGrid(
                  videos: value.items,
                  horizontal: true,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  usePageGutter: false,
                  cardsPerRow: columns,
                  bottomPadding: 16,
                ),
                if (value.loadingMore)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Center(
                      child: SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _sortChip(String label, String sort) => PressScale(
    child: ChoiceChip(
      label: Text(label),
      selected: _sort == sort,
      showCheckmark: false,
      onSelected: (_) => setState(() => _sort = sort),
    ),
  );

  Widget _errorView(
    ThemeData theme,
    AppLocalizations l10n,
    Object error,
    AuthorRequest request,
  ) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 48),
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            l10n.loadFailed('$error'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          PressScale(
            child: FilledButton.tonal(
              onPressed: () => ref.invalidate(authorVideosProvider(request)),
              child: Text(l10n.retry),
            ),
          ),
        ],
      ),
    ),
  );
}

/// 剥掉简介里混进来的「署名/元数据」行，只留能当正文读的段落。
///
/// 站点没有独立的作者简介接口，借来的是该作者第一部影片的 `description`，
/// 开头几行是 `Title / タイトル:`、`Brand / ブランド:`、`Release / 販売日:` 这类影片字段。
/// 后面才是剧情文字。与详情页的同名处理保持同一套过滤词。
List<String> _bioParagraphs(String raw) {
  const metaKeys = [
    'title',
    'タイトル',
    'brand',
    'ブランド',
    'release',
    '販売日',
    'file size',
    'ファイル容量',
    'size',
    'サイズ',
    'language',
    '言語',
    'info',
    '情報',
    '作品情報',
    'format',
    '形式',
    'duration',
    '長さ',
    'resolution',
    '解像度',
    'codec',
    '音声',
    '動画',
    '字幕',
    'url',
    'http',
    'download',
    'ダウンロード',
    'support the author',
    'circle',
    'サークル',
    'ジャンル',
  ];
  final keep = <String>[];
  for (final line
      in raw
          .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
          .replaceAll('\r\n', '\n')
          .replaceAll('\r', '\n')
          .split('\n')) {
    final t = line.trim();
    if (t.isEmpty) {
      if (keep.isNotEmpty && keep.last.isNotEmpty) keep.add('');
      continue;
    }
    final l = t.toLowerCase();
    final isMeta = metaKeys.any(
      (k) =>
          l.startsWith(k) ||
          l.contains('$k /') ||
          l.contains('$k:') ||
          l.contains('$k：'),
    );
    if (!isMeta) keep.add(t);
  }
  return keep
      .join('\n')
      .split(RegExp(r'\n\s*\n+'))
      .map((paragraph) => paragraph.replaceAll(RegExp(r'\s*\n\s*'), ' ').trim())
      .where((paragraph) => paragraph.isNotEmpty)
      .toList(growable: false);
}
