import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../data/han1me_repository.dart';
import '../../data/local/library_repository.dart';
import '../../domain/models/video.dart';
import '../../../l10n/app_localizations.dart';
import '../account/account_controller.dart';
import '../library/remote_library_controller.dart';
import '../settings/settings_controller.dart';
import '../shared/app_image_cache.dart';
import '../shared/app_page_transition.dart';
import '../shared/press_scale.dart';
import '../../core/app_design_tokens.dart';
import '../shared/underline_tab_strip.dart';
import '../shared/video_card.dart';
import 'author_controller.dart';
import '../video/back_pill_button.dart';
import '../navigation/app_shell.dart';

/// 作者页：头部是作者资料（模糊横幅 / 头像 / 名字 / 数字 / 订阅 + 分享），下面分
/// 「主页」（最新 + 热门各一排）与「影片」（全部影片 + 排序 + 页内筛选）两个页签。
///
/// 为什么要有这一页：以前点作者名是「拿作者名去搜索」——落在一个带分类、排序、
/// 标签的搜索页上，看不出这是谁的页面，而且模糊匹配会混进别人的片子。这里换成
/// 作者自己的页面（用户对着同类客户端的作者空间页提出的要求）。
class AuthorPage extends ConsumerStatefulWidget {
  const AuthorPage({super.key, required this.artist});

  final String artist;

  @override
  ConsumerState<AuthorPage> createState() => _AuthorPageState();
}

class _AuthorPageState extends ConsumerState<AuthorPage> {
  /// 每个分区最多摆几张：作者可能有好几百个片子，首页只做「一眼看个大概」。
  static const _sectionLimit = 10;

  /// 头像边长。
  static const _avatarSize = 76.0;

  /// 页签条自己的左右内边距；资料行的外边距跟它共用同一个值，两处才会在同一条竖线上。
  static const _tabStripInset = 10.0;

  /// 顶部浮层导航的高度，内容要下移这么多才不被它压住。
  ///
  /// 取值与 `AppTopNavBar` 内部的 `_navBarHeight` 一致（64）；那边是私有的，
  /// 改导航高度时这里要跟着改。
  static const _navBarHeight = 64.0;

  /// 订阅状态的本地乐观值：点下去立刻变，请求失败再翻回来。
  bool? _override;

  /// 「作品」页签网格的滚动控制器：滚到底自动续下一分页。
  final ScrollController _gridScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _gridScroll.addListener(_onGridScroll);
  }

  @override
  void dispose() {
    _gridScroll.removeListener(_onGridScroll);
    _gridScroll.dispose();
    super.dispose();
  }

  /// 网格滚到接近底部时续下一分页。
  ///
  /// 站点是分页的，原来底部有个「查看更多」按钮；改成滚到底自动续，少一次点击。
  void _onGridScroll() {
    if (!_gridScroll.hasClients) return;
    final position = _gridScroll.position;
    // 留 400 的余量：滚到紧贴底部才触发的话，最后一排已经在屏幕外了。
    if (position.pixels < position.maxScrollExtent - 400) return;
    // 与 build 里同一个请求键：换页签或排序后要按新的键续，不能续到旧列表上。
    final request = (artist: widget.artist, sort: _sort);
    final state = ref.read(authorVideosProvider(request)).valueOrNull;
    if (state == null || !state.hasMore || state.loadingMore) return;
    ref.read(authorVideosProvider(request).notifier).loadMore();
  }

  /// 当前页签：0 = 作品，1 = 系列，2 = 简介。
  int _tab = 0;

  /// 最近一次页签切换方向：`+1` 向右、`-1` 向左。
  int _tabDirection = 0;

  /// 「影片」页签的排序：用户上传页自己的三档键 latest/popular/oldest
  /// （见 `author_controller.dart` 的常量）。
  String _sort = authorSortLatest;

  bool _persisted() {
    final account = ref.watch(accountProvider).valueOrNull;
    final remote = account == null
        ? null
        : ref.watch(remoteLibraryProvider).valueOrNull;
    final library = ref.watch(libraryProvider).value ?? const LibraryState();
    final expected = widget.artist.trim().toLowerCase();
    return (remote?.subscriptionArtists ?? library.artists).any(
      (item) => item.name.trim().toLowerCase() == expected,
    );
  }

  /// 已登录时要有 artistId / token / userId 才能调站点的订阅接口；缺一个就禁用
  /// 按钮。未登录时订阅只记在本地库，但本地库要的是一条影片详情，所以那时仍需
  /// [profile]；artistId 可以来自用户上传页（[pageProfile]）。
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
        // 未登录：只记在本地库里，和详情页作者卡一致。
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

  /// 「分享」：站点真实的关系页地址是 `/user/<id>/uploaded`。
  ///
  /// 解析出用户 id 之后分享这个地址（和同类客户端一样的作者页地址）；没有 id 时
  /// 只能退回「拿作者名去搜」的地址。
  // ignore: unused_element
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
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(url)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final request = (artist: widget.artist, sort: _sort);
    final async = ref.watch(authorVideosProvider(request));
    final data = async.valueOrNull;
    final firstId = data == null || data.items.isEmpty
        ? ''
        : data.items.first.id;
    final profile = ref.watch(authorProfileProvider(firstId)).valueOrNull;
    final card = ref.watch(authorCardProvider(widget.artist)).valueOrNull;
    final subscribed = _override ?? _persisted();
    return Scaffold(
      // 不给 appBar：顶部已经叠了主导航栏，再加一条「← 作者」会纵向堆成两条。
      body: Stack(
        children: [
          // 本页挂在根导航器上（从视频页这类全屏页 push 得到），拿不到 shell 的导航栏，
          // 所以按搜索页的做法自己叠一条；内容整体下移让出导航高度。
          //
          // 用实底而不是 overlay：overlay 画的是压在 hero 图上的透明渐变，
          // 本页背景是浅灰页面底，透明渐变会盖住下面的内容。
          Padding(
            padding: const EdgeInsets.only(top: _navBarHeight),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 返回胶囊放进内容流、独占一行：浮在内容之上会压住作者头像。
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: BackPillButton(
                      onTap: () => Navigator.maybePop(context),
                    ),
                  ),
                ),
                _header(theme, l10n, card, profile, data, subscribed),
                // 设计稿页签：作品 / 系列 / 简介（原来只有「主页 / 影片」两个）。
                //
                // 「最新 / 最热」两档排在页签这一行的右端，与左侧页签文字落在同一条
                // 水平线上。原来它们浮在下面网格区的右上角（`Positioned(top: 12)`），
                // 实测文字中心比页签低 44 逻辑像素 —— 两处不在同一行，光调 top
                // 只会让排序按钮压到页签文字上。
                //
                // 这一行本身不加底部内边距：左侧页签的下划线离分隔线实测 5.6，
                // 加了会让两侧间距不一致。胶囊自己垫 6（见下面 [_sortChip] 的外层）。
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: _tabStripInset,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: UnderlineTabStrip(
                            labels: [
                              l10n.auTabWorks,
                              l10n.auTabSeries,
                              l10n.auTabBio,
                            ],
                            index: _tab.clamp(0, 2),
                            selectedColor: AppDesignTokens.accent,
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
                      // 只在「作品」页签上显示：排序只对作品列表有意义。
                      if (_tab == 0) ...[
                        _sortChip(l10n.latest, authorSortLatest),
                        const SizedBox(width: 8),
                        _sortChip(l10n.popular, authorSortPopular),
                      ],
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: AppContentSwitcher(
                    direction: _tabDirection,
                    child: KeyedSubtree(
                      key: ValueKey<int>(_tab),
                      child: _tab == 1
                          ? _seriesTab(theme, l10n, data)
                          : _tab == 2
                          ? _aboutTab(theme, l10n, profile, data)
                          : _videosTab(theme, l10n, async, data, request),
                    ),
                  ),
                ),
              ],
            ),
          ),
          // 用浮层而不是实底：实底会在页面顶部留一条白边，和浅灰页面底分界明显。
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

  /// 头部资料区：头像 + 名字 + 「@id · N 位订阅者 · M 部影片」+ 订阅/分享。
  ///
  /// 这里**不铺横幅**：站点只给一张方形头像，拉成宽横幅只能靠模糊，出来是一片
  /// 没有信息的色块（用户看过之后要求去掉）。资料直接放在页面底色上，反而干净。
  /// 头部资料卡：白底圆角16 + 顶部一条 7% 品牌粉装饰带，内含 76 圆头像、
  /// 21 Bold 名字、副标题、三栏统计（作品/总播放/关注）与右侧「关注」按钮。
  Widget _header(
    ThemeData theme,
    AppLocalizations l10n,
    VideoCard? card,
    VideoDetail? profile,
    AuthorVideos? data,
    bool subscribed,
  ) {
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
    final videoCount = data?.items.length ?? pageProfile?.videoCount ?? 0;
    final subscriberCount = pageProfile?.subscriberCount;
    final pageGutter = AppResponsive.pageGutterFor(
      MediaQuery.sizeOf(context).width,
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(pageGutter, 12, pageGutter, 16),
      child: Container(
        clipBehavior: Clip.antiAlias,
        // 设计稿 `1051_author.png`：整条资料卡是**淡粉底**，不是白卡加一条
        // 顶部粉带。白卡压在近白页面底上本来就要靠描边立起来，这里直接用
        // 极淡的一层粉把整块托出来，和「我的」页资料卡同一套语言。
        decoration: BoxDecoration(
          color: AppDesignTokens.accent.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _avatar(theme, avatar),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w700,
                      color: AppDesignTokens.inkOf(context),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    l10n.auFrequentUpdates(videoCount),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: AppDesignTokens.inkSubtleOf(context),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      _statColumn('$videoCount', l10n.auStatWorks),
                      const SizedBox(width: 24),
                      // 总播放数站点没给，用作品数占位会显得像假数据；这里
                      // 显示 '—'，等有真实字段时再接。
                      _statColumn('—', l10n.auStatTotalPlays),
                      const SizedBox(width: 24),
                      _statColumn(
                        subscriberCount?.toString() ?? '—',
                        l10n.auStatFollowers,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            // 关注按钮：设计稿是粉底白字胶囊（♥ 关注 / ♥ 已关注）。
            PressScale(
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadius.pill),
                onTap: _canSubscribe(profile, artistId)
                    ? () => _toggleSubscription(profile, artistId)
                    : null,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 22,
                    vertical: 11,
                  ),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: subscribed
                        ? AppDesignTokens.fieldFillOf(context)
                        : AppDesignTokens.accentDeep,
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        subscribed
                            ? Symbols.check_rounded
                            : Symbols.favorite_border_rounded,
                        size: 15,
                        color: subscribed
                            ? AppDesignTokens.inkSubtleOf(context)
                            : Colors.white,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        subscribed ? l10n.subscribed : l10n.subscribe,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: subscribed
                              ? AppDesignTokens.inkSubtleOf(context)
                              : Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statColumn(String number, String label) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        number,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: AppDesignTokens.inkOf(context),
        ),
      ),
      const SizedBox(height: 2),
      Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          color: AppDesignTokens.inkMutedOf(context),
        ),
      ),
    ],
  );

  Widget _avatar(ThemeData theme, String? url) => Container(
    width: _avatarSize,
    height: _avatarSize,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: theme.colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(AppRadius.xl),
      border: Border.all(color: theme.colorScheme.surface, width: 3),
      image: url == null
          ? null
          : DecorationImage(image: appNetworkImage(url), fit: BoxFit.cover),
    ),
    child: url != null
        ? null
        : Text(
            widget.artist.isEmpty ? '?' : widget.artist.characters.first,
            style: theme.textTheme.headlineMedium,
          ),
  );

  /// 「主页」页签：最新一排 + 热门一排，各最多 [_sectionLimit] 张。
  Widget _homeTab(ThemeData theme, AppLocalizations l10n) {
    final latest = ref.watch(
      authorVideosProvider((artist: widget.artist, sort: authorSortLatest)),
    );
    final hot = ref.watch(
      authorVideosProvider((artist: widget.artist, sort: authorSortPopular)),
    );
    final latestItems = latest.valueOrNull?.items ?? const <VideoCard>[];
    final hotItems = hot.valueOrNull?.items ?? const <VideoCard>[];
    if (latestItems.isEmpty && hotItems.isEmpty) {
      return _stateView(theme, l10n, latest);
    }
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        _section(theme, l10n.latest, latest, latestItems),
        _section(theme, l10n.popular, hot, hotItems),
      ],
    );
  }

  Widget _section(
    ThemeData theme,
    String title,
    AsyncValue<AuthorVideos> async,
    List<VideoCard> items,
  ) {
    final shown = items.take(_sectionLimit).toList(growable: false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          child: Text(
            title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (shown.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 6),
            child: async.isLoading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(
                    '—',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
          )
        else
          _grid(theme, shown, scrollable: false),
      ],
    );
  }

  /// 「影片」页签：页内筛选 + 排序 + 全部影片。
  /// 「系列」页签：作者的作品按系列聚合时，这里展示系列卡片；暂无聚合数据时
  /// 复用「作品」网格（同一个作者卡片列表），避免空白页。
  Widget _seriesTab(
    ThemeData theme,
    AppLocalizations l10n,
    AuthorVideos? data,
  ) {
    return _homeTab(theme, l10n);
  }

  /// 「简介」页签：作者资料里的描述文本（拿不到就给一句占位说明）。
  Widget _aboutTab(
    ThemeData theme,
    AppLocalizations l10n,
    VideoDetail? profile,
    AuthorVideos? data,
  ) {
    final bio = profile?.description;
    // 站点没有独立的作者简介接口，这里借的是该作者第一部影片的 `description`，
    // 里面混着影片自己的元数据（Title / Brand / Release / File size / 链接），
    // 剥掉之后剩下的才是能当简介读的正文。
    final paragraphs = bio == null ? const <String>[] : _bioParagraphs(bio);
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        AppResponsive.pageGutterFor(MediaQuery.sizeOf(context).width),
        24,
        AppResponsive.pageGutterFor(MediaQuery.sizeOf(context).width),
        32,
      ),
      child: SizedBox(
        width: double.infinity,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
              decoration: BoxDecoration(
                color: AppDesignTokens.surfaceOf(context),
                borderRadius: BorderRadius.circular(AppRadius.lg),
                border: Border.all(
                  color: AppDesignTokens.strokeOf(
                    context,
                  ).withValues(alpha: 0.45),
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
                          color: AppDesignTokens.accent,
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (
                                var index = 0;
                                index < paragraphs.length;
                                index++
                              ) ...[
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
            ),
          ],
        ),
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

  /// 「作品」页签：右上「最新 / 最热」两档，下面是自适应作品网格。
  Widget _videosTab(
    ThemeData theme,
    AppLocalizations l10n,
    AsyncValue<AuthorVideos> async,
    AuthorVideos? data,
    AuthorRequest request,
  ) {
    // 排序 chips 已上移到页签那一行（与左侧页签同线），这里只留网格。
    return async.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => _errorView(theme, l10n, error, request),
      data: (value) {
        if (value.items.isEmpty) {
          return Center(
            child: Text(
              l10n.noSearchResults,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          );
        }
        return LayoutBuilder(
          builder: (context, constraints) {
            final gutter = AppResponsive.pageGutterFor(
              MediaQuery.sizeOf(context).width,
            );
            final usable = (constraints.maxWidth - gutter * 2).clamp(
              1.0,
              double.infinity,
            );
            final columns = (usable / 240).floor().clamp(5, 10).toInt();
            return VideoCardGrid(
              videos: value.items,
              horizontal: true,
              cardsPerRow: columns,
              bottomPadding: 16,
              // 滚到底自动续下一分页，底部不再放「查看更多」。
              controller: _gridScroll,
            );
          },
        );
      },
    );
  }

  /// 底部垫 6：胶囊自己贴底会与分隔线零间距（实测底边 317.3、分隔线 316.6），
  /// 而左侧页签靠下划线那截留白垫着、离分隔线 5.6 —— 垫同样量级两侧才一致。
  Widget _sortChip(String label, String sort) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: PressScale(
      child: ChoiceChip(
        label: Text(label),
        selected: _sort == sort,
        showCheckmark: false,
        onSelected: (_) => setState(() => _sort = sort),
      ),
    ),
  );

  /// [scrollable] 为 false 时网格按内容撑高、自己不滚动：主页页签要把两排塞进
  /// 一个 ListView 里（`VideoCardGrid` 是 GridView，不 shrinkWrap 就没法嵌）。
  Widget _grid(
    ThemeData theme,
    List<VideoCard> items, {
    required bool scrollable,
  }) => VideoCardGrid(
    videos: items,
    horizontal: true,
    bottomPadding: scrollable ? 16 : 0,
    shrinkWrap: !scrollable,
    physics: scrollable ? null : const NeverScrollableScrollPhysics(),
    // 作者页的卡片也要带上传日期：列表页不给日期，`autoFetchMeta` 会先读本地
    // 缓存（同步、零请求），缓存没有才去详情页补一次。
    itemBuilder: (context, index, video, horizontal) => VideoCardTile(
      video: video,
      horizontal: horizontal,
      autoFetchMeta: true,
    ),
  );

  Widget _stateView(
    ThemeData theme,
    AppLocalizations l10n,
    AsyncValue<AuthorVideos> async,
  ) => async.when(
    loading: () => const Center(child: CircularProgressIndicator()),
    error: (error, _) =>
        _errorView(theme, l10n, error, (artist: widget.artist, sort: _sort)),
    data: (_) => Center(
      child: Text(
        l10n.noSearchResults,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    ),
  );

  Widget _errorView(
    ThemeData theme,
    AppLocalizations l10n,
    Object error,
    AuthorRequest request,
  ) => Center(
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
  );
}

/// 剥掉简介里混进来的「署名/元数据」行，只留能当正文读的段落。
///
/// 站点没有独立的作者简介接口，借来的是该作者第一部影片的 `description`，
/// 开头几行是 `Title / タイトル:`、`Brand / ブランド:`、`Release / 販売日:` 这类影片字段。
/// 影片自己的字段，后面才是剧情文字。与详情页的同名处理保持同一套过滤词。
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
