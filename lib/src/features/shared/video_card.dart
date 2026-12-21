import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_responsive.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/keep_alive_for.dart';
import 'package:go_router/go_router.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../core/decode_size.dart';
import '../../core/developer_mode.dart';
import '../../core/request_priority.dart';
import '../../data/han1me_repository.dart';
import '../../data/local/download_requests.dart';
import '../../data/local/video_meta_cache.dart';
import '../../data/remote/jav/jav_site.dart';
import '../../data/remote/webview_page_fetcher.dart';
import '../../domain/models/video.dart';
import '../settings/settings_controller.dart';
import '../video/play_window.dart';
import 'press_scale.dart';
import 'app_image_cache.dart';
import 'hover_preview.dart';

/// 视频卡封面的解码宽度，统一走 [DecodeSize.forCard] 的量化档位。
///
/// 原先是 `cardWidth × dpr` 后夹在 240–480：窗口拖动时宽度连续变化，解码尺寸跟着抖，
/// 而 `ResizeImage` 的 key 含宽高，同一张封面因此在缓存里堆成好几份。
int videoCardCacheWidth(double cardWidth, double devicePixelRatio) =>
    DecodeSize.forCard(cardWidth, devicePixelRatio);

/// 视频卡片统一圆角：卡片本体、封面切口与选中描边共用这一个值，
/// 避免几处各写一个数字后慢慢走样。取值来自 v6 设计稿（封面圆角 12）。
const videoCardRadius = 12.0;

/// 把抓下来的上传日期归一成设计稿的 `MM-DD`（例如 `2026-11-08` → `11-08`）。
///
/// 各站点的日期串格式不统一（`2026-11-08`、`2026/11/8`、`11-08`、`3 天前`），
/// 设计稿的卡片右侧只放得下 `10-24` 这种短格式：完整年份会把作者行挤到换行，
/// 卡片高度跟着变。识别不出年月日时**原样返回**（如「3 天前」），不做猜测。
String? formatUploadDate(String? raw) {
  if (raw == null) return null;
  final value = raw.trim();
  if (value.isEmpty) return null;
  // 完整年月日：2026-11-08 / 2026/11/8 / 2026.11.8
  final full = RegExp(
    r'^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})',
  ).firstMatch(value);
  if (full != null) {
    final month = full.group(2)!.padLeft(2, '0');
    final day = full.group(3)!.padLeft(2, '0');
    return '$month-$day';
  }
  // 已经是 MM-DD：补零后原样用
  final short = RegExp(r'^(\d{1,2})[-/.](\d{1,2})$').firstMatch(value);
  if (short != null) {
    return '${short.group(1)!.padLeft(2, '0')}-${short.group(2)!.padLeft(2, '0')}';
  }
  return value;
}

/// 封面下方详情区的预留高度：间隙(8) + 标题一行(约 20) + 间隙(8) + 元信息行(18) + 底距(2) ≈ 56。
///
/// 原值是 120，比实际内容高出 40 多像素 —— 卡片底部会空出一大块，
/// 加上投影之后看起来像"卡片下面还有一层"。这里收到贴近实际内容的高度。
///
/// 这个值必须**够用**：网格用 `cardWidth * 9 / 16 + 本值` 当卡高，封面是按 16:9 定高的 —— 卡高不够时多出来的那几像素只能从封面上裁，封面就被压扁了（曾经因为首页网格硬编码 `+42`，把 16:9 的封面裁成 1.88:1）。
///
/// 点赞率并进元信息行之后比原来少了一整行（间隙 4 + 行高 16 = 20），72 → 56。
/// 取 56 而不是 52：标题行高在「系统字体」与无障碍放大下会更高（实测 20~21），
/// 留 2px 余量，避免 `RenderFlex overflowed`。多出的 2px 落在封面下沿，
/// 不影响比例观感。
const _horizontalCardMetaHeight = 56.0;

/// 站点有些分类列表（如里番、泡麵番）只给封面和标题，卡片下方不需要留出作者/评分那些行。
const _horizontalCardCompactMetaHeight = 44.0;

/// 该卡片是否带作者 / 评分 / 上传时间。
bool hasVideoCardMeta(VideoCard video) =>
    video.artist != null || video.rating != null || video.uploadTime != null;

/// 一批卡片在封面下方需要的高度（整批都没有 meta 时用矮一点的值）。
/// [assumeMeta] 为真时按完整高度算（卡片会去详情页补全信息）。
double videoCardMetaHeight(
  Iterable<VideoCard> videos, {
  bool assumeMeta = false,
}) => assumeMeta || videos.any(hasVideoCardMeta)
    ? _horizontalCardMetaHeight
    : _horizontalCardCompactMetaHeight;

/// 简单并发闸门：补全卡片信息会同时发起不少详情页请求，限制同时在跑的个数。
class _RequestGate {
  _RequestGate(this.maxConcurrent);

  final int maxConcurrent;
  var _active = 0;
  final _waiting = <Completer<void>>[];

  Future<void> enter() async {
    if (_active < maxConcurrent) {
      _active++;
      return;
    }
    final completer = Completer<void>();
    _waiting.add(completer);
    await completer.future;
  }

  void leave() {
    if (_waiting.isEmpty) {
      _active--;
    } else {
      _waiting.removeAt(0).complete();
    }
  }
}

final _metaGate = _RequestGate(6);

Future<VideoCard> _fetchAndCacheVideoCardMeta(Ref ref, String id) async {
  var active = true;
  StreamSubscription<void>? deferred;
  ref.onDispose(() {
    active = false;
    deferred?.cancel();
  });
  final cache = ref.watch(videoMetaCacheProvider);
  final repository = ref.watch(han1meRepositoryProvider);
  final baseUrl = await ref.watch(
    settingsProvider.selectAsync((settings) => settings.resolvedBaseUrl),
  );
  await _metaGate.enter();
  try {
    final detail = await repository.video(
      baseUrl,
      id,
      priority: RequestPriority.prefetch,
    );
    final meta = VideoCard(
      id: id,
      title: detail.title,
      coverUrl: detail.coverUrl ?? '',
      // 同一份详情页数据里顺带把横版图记下来，Hero 之后直接用它，
      // 不必为了换背景再请求一次详情页。
      heroCoverUrl: detail.coverUrl ?? '',
      duration: detail.duration,
      views: detail.views,
      rating: detail.rating,
      artist: detail.artist,
      uploadTime: detail.uploadDate,
      tags: detail.tags
          .map((tag) => tag.name)
          .where((tag) => tag.isNotEmpty)
          .toList(growable: false),
    );
    // 内存缓存已同步更新；磁盘持久化不应挡住卡片显示补全后的元数据。
    unawaited(cache.put(meta));
    return meta;
  } on WebViewPrefetchDeferred catch (error) {
    if (active) {
      deferred = error.whenReady?.listen((_) {
        if (active) ref.invalidateSelf();
      });
    }
    rethrow;
  } finally {
    _metaGate.leave();
  }
}

/// 站点有些分类列表（里番、泡麵番）只给封面和标题，
/// 这些卡片用详情页把时长/播放量/作者/评分/视频截图补回来，结果写进 [VideoMetaCache]。
/// 缓存命中时不会再发请求，所以刷新、滚动来回、重启都直接有值。
final videoCardMetaProvider = FutureProvider.autoDispose
    .family<VideoCard, String>((ref, id) async {
      // 预热时不一定有卡片在监听，靠缓存（内存 + 磁盘）就足够，不需要重复进入并发闸门。
      // 卡片元数据：悬停预览的复用窗口，滑出视口后不必久留（磁盘缓存已能兜住重进）。
      keepAliveFor(ref, const Duration(minutes: 5));
      final cache = ref.watch(videoMetaCacheProvider);
      final cached = cache.read(id);
      if (cached != null) return cached;
      return _fetchAndCacheVideoCardMeta(ref, id);
    });

/// 分类浏览顶部 Hero 轮播专用的横版背景地址提供者。
///
/// [VideoMetaCache] 跨天持久化后，缓存里的 CDN77 `?secure=` 签名可能已过期，直接请求会持续返回 HTTP 410。
/// 此处仅对顶部轮播的少量条目检测过期并静默刷新一次详情，避免整屏列表卡片一起重拉。
final videoHeroCoverProvider = FutureProvider.autoDispose
    .family<String, String>((ref, id) async {
      keepAliveFor(ref, const Duration(minutes: 5));
      final cache = ref.watch(videoMetaCacheProvider);
      final cached = cache.read(id);
      if (cached != null &&
          cached.heroCoverUrl.isNotEmpty &&
          !isSignedImageUrlExpired(cached.heroCoverUrl)) {
        return cached.heroCoverUrl;
      }
      if (cached == null) {
        final meta = await ref.watch(videoCardMetaProvider(id).future);
        return meta.heroCoverUrl;
      }
      final refreshed = await _fetchAndCacheVideoCardMeta(ref, id);
      return refreshed.heroCoverUrl;
    });

class VideoCardMetrics {
  const VideoCardMetrics({
    required this.horizontal,
    required this.cardsPerRow,
    required this.cardWidth,
    required this.cardHeight,
  });

  final bool horizontal;
  final int cardsPerRow;
  final double cardWidth;
  final double cardHeight;
}

VideoCardMetrics videoCardMetrics({
  required double viewportWidth,
  required bool horizontal,
  required int cardsPerRow,
  required bool expanded,
}) {
  const spacing = 10.0;
  const padding = 32.0;
  if (expanded) {
    final effective = viewportWidth >= 1200
        ? (viewportWidth / 300).floor().clamp(cardsPerRow, 6).toInt()
        : cardsPerRow;
    final cardWidth =
        (viewportWidth - padding - spacing * (effective - 1)) / effective;
    final cardHeight = horizontal
        ? cardWidth * 9 / 16 + _horizontalCardMetaHeight
        : cardWidth / .58;
    return VideoCardMetrics(
      horizontal: horizontal,
      cardsPerRow: effective,
      cardWidth: cardWidth,
      cardHeight: cardHeight,
    );
  }
  final desktop = viewportWidth >= 700;
  final cardWidth = horizontal
      ? (desktop ? 220.0 : 154.0)
      : (desktop ? 170.0 : 132.0);
  final cardHeight = horizontal
      ? cardWidth * 9 / 16 + _horizontalCardMetaHeight
      : cardWidth / .58;
  return VideoCardMetrics(
    horizontal: horizontal,
    cardsPerRow: 1,
    cardWidth: cardWidth,
    cardHeight: cardHeight,
  );
}

/// 本次会话里点开过的视频 id：卡片标题会染成主题色，一眼能看出哪几张看过了。
///
/// 只放内存、不落盘 —— 真正的观看记录由 `WatchRepository` 负责（/library/history 那页）。
/// 这里要的是即时、可理解的反馈，刷新或重启就回到干净状态。
final openedVideoIdsProvider =
    NotifierProvider<OpenedVideoIdsNotifier, Set<String>>(
      OpenedVideoIdsNotifier.new,
    );

class OpenedVideoIdsNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() => const <String>{};

  void mark(String id) {
    if (id.isEmpty || state.contains(id)) return;
    state = <String>{...state, id};
  }
}

/// 悬停时封面推近的幅度。
///
/// 只作用在图片上（外层 `ClipRRect` 不动），所以角标、描边和卡片占位都留在原位，
/// 观感是"图在框里推近"，而不是整张卡片被撑大 —— 后者会把邻居挤走。
const coverHoverScale = 1.06;

/// 整块封面的悬停状态：把 [builder] 需要的那一份状态集中在这里。
///
/// 为什么不给"推近的图片"和"角标"各挂一个 `MouseRegion`：角标是压在封面**上面**的，鼠标停在角标上时命中路径里没有下面那层，图片那层会以为鼠标走了 ——推近动画就会抖一下。
/// 这里整块封面只算一次悬停，角标只是它的消费者。
class _HoverZone extends StatefulWidget {
  const _HoverZone({required this.builder, this.onHoverChanged});

  final Widget Function(BuildContext context, bool hovered) builder;

  /// 鼠标进入 / 离开封面。悬停预览靠它排定与收尾。
  final ValueChanged<bool>? onHoverChanged;

  @override
  State<_HoverZone> createState() => _HoverZoneState();
}

class _HoverZoneState extends State<_HoverZone> {
  bool _hovered = false;

  void _setHovered(bool value) {
    if (_hovered == value) return;
    setState(() => _hovered = value);
    widget.onHoverChanged?.call(value);
  }

  @override
  void dispose() {
    // 悬停中途卡片被移出树（滚走了 / 换页了）不会再有 onExit，
    // 不补这一下就会留一个静音播放器在后台一直解码。
    if (_hovered) widget.onHoverChanged?.call(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => _setHovered(true),
    onExit: (_) => _setHovered(false),
    child: widget.builder(context, _hovered),
  );
}

/// 封面角标（时长 / 播放量）在悬停时淡出。
///
/// 悬停会同时把封面推近、并在停稳 1.5 秒后在里面放预览画面；
/// 角标压在最上面会正好挡在那块画面上。
/// 同类客户端的首页卡片也是悬停即淡出，源码里写的理由是「放大的是封面，角标压在上面会挡住画面 —— 这也是同行的通行做法」。
///
/// 淡出比淡入快一档：移开鼠标时希望角标干脆地回来，而不是慢慢浮上来。
/// 外面套 [IgnorePointer]：角标本来就不该可点（点它等于点卡片），
/// 顺带保证鼠标停在角标上时整块封面的悬停状态不会断。
class _CoverBadgeFade extends StatelessWidget {
  const _CoverBadgeFade({required this.hovered, required this.child});

  final bool hovered;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: AnimatedOpacity(
      opacity: hovered ? 0 : 1,
      duration: motionDuration(
        context,
        hovered ? AppMotion.quick : AppMotion.standard,
      ),
      curve: AppMotion.standardCurve,
      child: child,
    ),
  );
}

/// 单张卡片关心的悬停预览三态，用于 `ref.watch(hoverPreviewProvider.select(...))` 隔离重建。
enum _CardHoverStage { idle, preparing, playing }

/// 封面上的悬停预览：要额外铺的一层画面 + 鼠标进出的回调。
///
/// 画面和回调必须成对传：只给画面不给回调，那个画面永远不会出现。
class _CoverHover {
  const _CoverHover({
    this.surface,
    this.onHoverChanged,
    this.preparing = false,
  });

  final Widget? surface;
  final ValueChanged<bool>? onHoverChanged;

  /// 已在为这张卡抓详情 / 起播放器，但画面还没出来。
  ///
  /// 这一步在真机上实测要 3～11 秒（详情页 ~2.6s + `initialize()` 缓冲 2.6~11s），
  /// 不给提示的话用户会以为"悬停播放这个功能没了"，所以封面中央放一个小转圈。
  final bool preparing;
}

class VideoCardTile extends ConsumerWidget {
  const VideoCardTile({
    super.key,
    required this.video,
    this.horizontal = false,
    this.selected = false,
    this.dense = false,
    this.fillCover = false,
    this.coverAspectRatio,
    this.autoFetchMeta = false,
    this.onTap,
    this.onLongPress,
    this.coverImage,
  });

  final VideoCard video;
  final bool horizontal;
  final bool selected;

  /// 小卡片（侧栏「系列影片」）用：字号、间距、角标都缩小一号。
  final bool dense;

  /// 固定高度的网格里让封面吃掉剩余高度（高度不够时裁切图片，而不是撑破卡片）。
  final bool fillCover;

  /// 封面比例（宽 / 高）。"新番预告"这类结果给的是竖版海报（实测 268x394），
  /// 不指定时会按 16:9 排版 → 海报被缩放到铺满宽度再上下裁掉，只剩中间一条。
  /// 传了比例就让封面按这个比例占位（网格用 [VideoCardGrid.coverAspectRatio] 同步算卡高）。
  final double? coverAspectRatio;

  /// 卡片没有作者/评分时去详情页补（站点部分分类列表只给封面和标题）。
  /// 搜索结果页不用它，保持只显示站点列表给出的内容。
  final bool autoFetchMeta;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final ImageProvider? coverImage;

  /// 需要补全时用详情页的数据填掉缺的字段。
  /// 命中本地缓存时是同步的，所以刷新后卡片会直接显示补全后的内容。
  VideoCard _resolved(WidgetRef ref) {
    if (!autoFetchMeta || video.id.isEmpty) return video;
    // AV 源的列表页自己就带标题/封面/时长/播放量/作者，不需要补 —— 而且**不能**补：
    // 一屏十几张卡片各抓一次详情页会把站点打到 Cloudflare 限流（实测 jable 直接
    // 返回 Error 1015），限流期间站点给的是「Page not Found」错误页，那张页面的
    // logo 又会被当成封面写进缓存 —— 表现就是整屏卡片用同一张占位图。
    if (ref.watch(
      settingsProvider.select(
        (async) => javSiteFor(async.valueOrNull?.homeBaseUrl ?? '') != null,
      ),
    )) {
      return video;
    }
    // 缓存优先，而且**要在 `hasVideoCardMeta` 之前**：上传日期只有详情页才有
    // （列表页解析只给作者与评分），原来"信息够了就直接返回"的写法让日期永远补不上。
    // 本地缓存里已有 1200+ 条带日期的记录，同步命中即可，不发请求。
    final cached = ref.watch(videoMetaCacheProvider).read(video.id);
    if (cached != null) return _mergeMeta(cached);
    // 卡片已经有日期就不再抓详情；没有则补一次（并发由 `_metaGate` 限到 6，结果落盘）。
    if (video.uploadTime != null) return video;
    final fetched = ref.watch(videoCardMetaProvider(video.id)).valueOrNull;
    return fetched == null ? video : _mergeMeta(fetched);
  }

  /// 补全信息只补文字字段，**封面继续用列表页给的那张**。
  ///
  /// 详情页的 `poster` 不一定是同一张图：可能是另一帧（视频截帧），也可能是同画面的高分辨率版本。
  /// 不管哪种，URL 一变这张封面就得重新走一遍下载和解码，表现出来就是「先加载封面，然后又跳到视频帧画面」。
  /// 列表页那张本来就是这张卡片该显示的图，补全元数据没有理由把它换掉。
  VideoCard _mergeMeta(VideoCard meta) => VideoCard(
    id: video.id,
    title: video.title,
    coverUrl: video.coverUrl.isEmpty && !isSignedImageUrlExpired(meta.coverUrl)
        ? meta.coverUrl
        : video.coverUrl,
    duration: meta.duration ?? video.duration,
    views: meta.views ?? video.views,
    rating: meta.rating ?? video.rating,
    artist: meta.artist ?? video.artist,
    uploadTime: meta.uploadTime ?? video.uploadTime,
    tags: meta.tags.isEmpty ? video.tags : meta.tags,
  );

  /// 悬停预览在卡片这一侧的全部接线。
  _CoverHover _coverHover(WidgetRef ref, _CardHoverStage stage) {
    // 开发者模式不接悬停预览：它既会抓详情页，也会起一路静音解码器，
    // 与「只加载窗口、不播放」的调试语义冲突。
    if (developerMode.value) return const _CoverHover();
    // 回调捕获的是 notifier 本身（不是 WidgetRef）：卡片被移出树时
    // `_HoverZoomState.dispose` 还会调一次，那时不该再碰 ref。
    final notifier = ref.read(hoverPreviewProvider.notifier);
    return _CoverHover(
      // 只有「这一张正在播」时才铺画面：playingId 变成它的那一刻播放器已经初始化好了。
      surface: stage == _CardHoverStage.playing
          ? notifier.player?.buildSurface()
          : null,
      // 鼠标停在这张上、但画面还没出来 —— 卡片据此在封面里显示"正在准备"。
      preparing: stage == _CardHoverStage.preparing,
      onHoverChanged: (hovered) {
        if (hovered) {
          notifier.hover(video.id);
        } else {
          notifier.unhover(video.id);
        }
      },
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final resolved = _resolved(ref);
    // 点开过的卡片标题染主题色（会话级，见 openedVideoIdsProvider）。
    // 用 select 按当前卡片 id 订阅，避免点开任意视频时整屏卡片一起重建。
    final marked =
        video.id.isNotEmpty &&
        ref.watch(
          openedVideoIdsProvider.select((ids) => ids.contains(video.id)),
        );
    // 悬停预览按当前卡片 id 投影成三态枚举：鼠标滑过或起播预览时只重建涉事的 1~2 张卡片，
    // 避免整屏 80~150 张卡片同步重建（原全量 watch 实测引发连续 62~65ms build 卡顿）。
    final hoverStage = video.id.isEmpty || dense
        ? _CardHoverStage.idle
        : ref.watch(
            hoverPreviewProvider.select((preview) {
              if (preview.playingId == video.id) return _CardHoverStage.playing;
              if (preview.hoveredId == video.id)
                return _CardHoverStage.preparing;
              return _CardHoverStage.idle;
            }),
          );
    // 没有 id、或者详情页里的小卡片（dense）都不接预览：小卡片里既看不清，
    // 又要多起一路解码。
    final coverHover = video.id.isEmpty || dense
        ? const _CoverHover()
        : _coverHover(ref, hoverStage);
    return LayoutBuilder(
      builder: (context, constraints) {
        final theme = Theme.of(context);
        final cacheWidth = videoCardCacheWidth(
          constraints.maxWidth,
          MediaQuery.devicePixelRatioOf(context),
        );
        // 卡片本体不再铺底色：封面是独立的一块，文字直接落在页面底上（对齐同类客户端首页卡片）。
        // 仍套一层**透明** Material —— InkWell 需要一个 Material 祖先才能画水波纹，
        // 但没有底色，就不会再出现"封面和文字同属一块白板"的两层感。
        return _HoverZone(
          // 整张卡片一个悬停状态，用来给标题换强调色（同类客户端的卡片都是
          // 悬停即标题变色）。封面推近 / 角标淡出 / 悬停预览另有一个**更小**的悬停区
          // （`_cover` 里那个 `_HoverZone`）：只有鼠标真的压到封面上才开始抓详情，
          // 停在标题或空白处不该发请求。
          builder: (context, hovered) => MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Material(
              type: MaterialType.transparency,
              // 按压缩放只作用在**封面**上（见 _cover）：标题与作者行是文字，
              // 跟着 .96 的比例缩会整行位移、字重发虚。
              child: InkWell(
                borderRadius: BorderRadius.circular(videoCardRadius),
                // InkWell 的悬停/按下灰罩在"无底卡片"上只能从文字区透出来，看起来
                // 就是「选中时下面变暗」（用户反馈的原话）。这里全部关掉：悬停反馈
                // 交给标题变色 + 封面推近，按下反馈交给 PressScale 的缩放。
                hoverColor: Colors.transparent,
                highlightColor: Colors.transparent,
                splashColor: Colors.transparent,
                // 焦点态**必须**单独给：上面三个都关了，InkWell 的默认焦点高亮也跟着
                // 没了 —— 用键盘 Tab 到卡片上时整张卡毫无反应（用户看不出焦点在哪）。
                // 悬停不能铺灰罩是刻意的（见上），但焦点是另一回事：它需要一块**持续**
                // 可见的标记。用主题色压到很淡，既不破坏"无底卡片"的观感，又能在浅色
                // 与深色主题下都看出来。
                focusColor: theme.colorScheme.primary.withValues(alpha: .16),
                // 统一入口：Windows 上按设置弹出独立播放窗口（同类客户端行为），其余平台窗口内跳转。
                // 只在"点开视频"这条路径上记标记：库页多选模式下 onTap 被换成了选择，不算看过了。
                onTap:
                    onTap ??
                    (video.id.isEmpty
                        ? null
                        : () {
                            ref
                                .read(openedVideoIdsProvider.notifier)
                                .mark(video.id);
                            openVideo(context, ref, video.id);
                          }),
                onLongPress: onLongPress,
                child: horizontal
                    ? _horizontalContent(
                        theme,
                        cacheWidth,
                        resolved,
                        marked,
                        coverHover,
                        hovered,
                      )
                    : _verticalContent(
                        theme,
                        cacheWidth,
                        resolved,
                        marked,
                        coverHover,
                        hovered,
                      ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _verticalContent(
    ThemeData theme,
    int cacheWidth,
    VideoCard video,
    bool marked,
    _CoverHover hover,
    bool hovered,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(child: _cover(theme, cacheWidth, video, hover)),
      const SizedBox(height: 8),
      _details(theme, video, marked, hovered),
    ],
  );

  Widget _horizontalContent(
    ThemeData theme,
    int cacheWidth,
    VideoCard video,
    bool marked,
    _CoverHover hover,
    bool hovered,
  ) {
    // 竖版海报结果（「新番预告」这类）：网格已按海报比例算好卡高，封面必须吃掉
    // 「除标题区以外的全部高度」。**详情区不能放在 Flexible 里** —— Flexible 默认 flex 1，
    // 会和封面的 Expanded 平分剩余高度：封面只剩一半（图被压扁、海报仍被裁），
    // 详情区用不完的那一半就变成卡片下方的一大块空白。
    if (coverAspectRatio != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: _cover(theme, cacheWidth, video, hover)),
          const SizedBox(height: 8),
          // 标题区是固定高度（详见 _details），不参与 flex 分配。
          ClipRect(child: _details(theme, video, marked, hovered)),
        ],
      );
    }
    // 封面吃掉剩余高度，详情区**不参与 flex 分配**：详情区按自然高度收在卡片底部，
    // 同一行里各卡片的作者行/评分行才会落在同一条水平线上（用户要求"取个平均值
    // 固定水平"）；一行标题省下的空间落进封面，而不是夹在标题与作者之间。
    // 原来这里是 AspectRatio(16/9) + Flexible：Flexible 默认 flex 1 会和封面平分
    // 高度，详情区在它那一半里顶部对齐 —— 标题一行还是两行，直接把作者行推到不同高度。
    // 站点有些分类只给封面和标题（例如里番的后续分页），这时封面同样撑满剩余高度，
    // 否则卡片下方会空出一段没有内容的区域。
    //
    // 封面比例**显式锁成 16:9**（v6 设计稿的卡片封面就是 16:9）：交给 Expanded 分配
    // 剩余高度的话，封面高度=卡高−详情高，详情区增删一行就会把封面压扁或拉高，
    // 同一列卡片之间封面比例也会不一致。网格那边按 `cardWidth*9/16 + 详情高` 给卡高，
    // 这里用同一个比例，两者相加正好等于卡高，多余的高度由 ClipRect 裁掉。
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AspectRatio(
          aspectRatio: 16 / 9,
          child: _cover(theme, cacheWidth, video, hover),
        ),
        SizedBox(height: dense ? 4 : 8),
        // 网格给的是固定卡高，详情区超出时**先收缩再裁剪**，而不是溢出报错。
        //
        // 卡高由网格按「封面 16:9 + 文字区」算好，但文字区的实际高度受字体影响
        // （用系统字体、或无障碍放大字号时行高更大），可能比预留值多出 1~2px。
        // 裸 ClipRect 只裁**绘制**，布局阶段仍会 `RenderFlex overflowed`
        // （测试里实测溢出 2px）；套一层 Flexible 让它在布局阶段就收缩到剩余高度，
        // 既不出警告，也不会把封面的 16:9 挤变形。
        Flexible(
          child: ClipRect(child: _details(theme, video, marked, hovered)),
        ),
      ],
    );
  }

  Widget _cover(
    ThemeData theme,
    int cacheWidth,
    VideoCard video,
    _CoverHover hover,
  ) {
    // 选中态（详情页的"当前这一集"）改成给**封面**描一圈主题色：卡片底板已经去掉，
    // 再给整块（封面 + 文字）描边会连页面底色一起框住，看起来像一张没铺满的空卡。
    final highlight = selected ? theme.colorScheme.primary : null;
    // 按压缩放只作用在封面上：标题与作者行是文字，跟着 .96 缩会整行位移、字重发虚。
    // 缩放放在 RepaintBoundary **里面**，封面的位图在缩放期间不用重算。
    return RepaintBoundary(
      child: PressScale(
        child: ClipRRect(
          // 封面是独立的一块，四角都切圆角 —— 卡片底板没了，也就不存在"封面下缘从底上
          // 翘起一条缝"的问题（那正是当初"两层感"的来源，现在整张卡片本来就只有封面一层）。
          borderRadius: BorderRadius.circular(videoCardRadius),
          child: _HoverZone(
            onHoverChanged: hover.onHoverChanged,
            builder: (context, hovered) => Stack(
              fit: StackFit.expand,
              children: [
                // 图片本身在悬停时推近，裁切框（这一层 ClipRRect）不动。
                AnimatedScale(
                  scale: hovered ? coverHoverScale : 1,
                  duration: motionDuration(context, AppMotion.brief),
                  curve: AppMotion.standardCurve,
                  // 预览层排在缩放**里面**：它跟着封面一起被推近，观感是
                  // 「这张封面动起来了」，而不是又叠了一块东西上去。
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (coverImage != null)
                        Image(image: coverImage!, fit: BoxFit.cover)
                      else
                        AppCachedNetworkImage(
                          imageUrl: video.coverUrl,
                          fit: BoxFit.cover,
                          memCacheWidth: cacheWidth,
                          // 主封面按检出的人脸决定取景：竖版海报塞进宽卡片时，
                          // 默认居中裁切常常把人头切掉。
                          faceFocus: true,
                          fadeInDuration: Duration.zero,
                          fadeOutDuration: Duration.zero,
                          placeholder: (context, url) => ColoredBox(
                            color: theme.colorScheme.surfaceContainerHighest,
                          ),
                          // 封面挂了：给片名，而不是一块只有破图图标的灰底。
                          // 封面加载失败的卡片如果什么都不显示，用户在网格里看到的就是
                          // 一排空洞，分不清是「这格没内容」还是「图片没加载出来」。
                          // 片名让这张卡仍然可读、也仍然点得进去。
                          errorWidget: (context, url, error) => ColoredBox(
                            color: theme.colorScheme.surfaceContainerHighest,
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Center(
                                child: Text(
                                  video.title,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 13,
                                    height: 1.35,
                                    color: AppDesignTokens.inkSubtleOf(context),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (hover.surface != null) hover.surface!,
                    ],
                  ),
                ),
                // 正在为这张卡抓详情 / 起播放器 —— 真机实测这一步要 3～11 秒
                // （详情页约 2.6s，`initialize()` 缓冲 2.6~11s），不给提示的话用户会
                // 以为"悬停播放这个功能没了"（用户反馈原话）。用一小块深色底保证在
                // 任何封面上都看得见，且不整块压暗封面。
                if (hover.preparing)
                  Center(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: .45),
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: SizedBox(
                          width: dense ? 12 : 16,
                          height: dense ? 12 : 16,
                          child: const CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (video.duration != null)
                  Positioned(
                    right: dense ? 3 : 6,
                    bottom: dense ? 3 : 6,
                    child: _CoverBadgeFade(
                      hovered: hovered,
                      child: _OverlayText(text: video.duration!, dense: dense),
                    ),
                  ),
                if (video.views != null)
                  Positioned(
                    left: dense ? 3 : 6,
                    bottom: dense ? 3 : 6,
                    child: _CoverBadgeFade(
                      hovered: hovered,
                      child: _OverlayText(
                        icon: Symbols.visibility_rounded,
                        text: video.views!,
                        dense: dense,
                      ),
                    ),
                  ),
                // 封面贴边时给一圈内描边：深色封面直接压在页面底上会糊在一起，
                // 分不出「图到哪结束」。平时是 1px 极浅（浅色 black/10、深色 white/10，依据见
                // `docs/ui-polish.md` 的缩略图描边条目），选中时换成主题色 2px。
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(
                          color:
                              highlight ??
                              (theme.brightness == Brightness.dark
                                      ? Colors.white
                                      : Colors.black)
                                  .withValues(alpha: .10),
                          width: highlight == null ? 1 : 2,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 标题区的高度：**固定一行**，标题超出就省略。
  ///
  /// 为什么不能按标题实际行数留高：标题一行还是两行会改变卡片内容区的高度，于是同一行里封面下沿、作者行、评分行全都跟着错位（用户截图反馈"视频封面怎么也是没对齐的"）。
  /// 所以高度是固定值，只是这个值取一行 —— 标题再长也只用一行加省略号。
  ///
  /// 为什么不拿标题本身去量行高：标题里带 emoji 时行高比纯文字更高，量出来会比别的卡多一截，封面又对不齐 —— 这里固定用代表字符「国A」按同一套样式（含文字缩放）量一行高，每张卡拿到完全相同的高度。
  double _titleBoxHeight(BuildContext context, TextStyle? style) {
    final painter = TextPainter(
      text: TextSpan(text: '国A', style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    return painter.height;
  }

  /// 作者名做成可点的链接：点进作者页（`/search?query=<作者>`，与详情页作者卡同一条路径）。
  ///
  /// 为什么把条件同时写进 URL：`extra` 在路由重建后可能丢掉（go_router 不保证），那时页面会退化成"没有作者名"的空页，看起来就是点了作者没内容 —— 详情页作者卡踩过这个坑，这里照抄同样的写法。
  /// 悬停只用文字变主题色提示，不铺灰罩。
  ///
  /// [onHoverChanged] 上报给卡片：鼠标停在作者名上时标题不该跟着变色，
  /// 否则「只有作者名高亮」这条反馈被标题的变色盖掉。
  Widget _artistLink(
    BuildContext context,
    ThemeData theme,
    String artist,
    Color ink,
    ValueChanged<bool> onHoverChanged,
  ) => _HoverZone(
    onHoverChanged: onHoverChanged,
    // 作者名是纯文字，不参与按压缩放（缩放只作用在**封面**上）；反馈靠悬停变色。
    builder: (context, hovered) => InkWell(
      borderRadius: BorderRadius.circular(AppRadius.xs),
      hoverColor: Colors.transparent,
      highlightColor: Colors.transparent,
      splashColor: Colors.transparent,
      // 进作者自己的页面，而不是"拿作者名去搜索"：搜索结果里会混进别人的片子，
      // 也看不出这是谁的页面（用户对比作者空间页提出的要求）。
      //
      // 播放窗口里改走信箱投递：就地 push 会把作者页盖在正在播的画面上，
      // 视频被挡住。由主窗口打开作者页，播放窗口继续放着。
      onTap: () {
        if (isPlayWindowProcess) {
          unawaited(postOpenAuthorRequest(artist));
          return;
        }
        context.push(
          Uri(path: '/author', queryParameters: {'name': artist}).toString(),
        );
      },
      child: Text(
        artist,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall?.copyWith(
          fontSize: dense ? 10 : null,
          color: hovered ? theme.colorScheme.primary : ink,
        ),
      ),
    ),
  );

  Widget _details(ThemeData theme, VideoCard video, bool marked, bool hovered) {
    final hasMeta = hasVideoCardMeta(video);
    // 鼠标停在作者名上时为 true：此时标题不跟着变色，只有作者名高亮。
    final onArtist = ValueNotifier<bool>(false);
    // 作者名 / 评分 / 上传时间原来是 `colorScheme.outline` —— 那是**描边**色，
    // 压在页面底上对比度只有 1.6:1 上下（用户反馈"下面的用户和时间对比度有些弱"）。
    // 现在取设计稿的 #5F5F6B：比 onSurfaceVariant 再深一点，压在 #F4F4F7 上够清楚，
    // 又比标题浅一档，不会和标题抢。这一层不跟主题色走（设计稿的基准面）。
    // 深色主题下用同级的浅一档灰，浅色主题下仍是设计稿的 #5F5F6B。
    // 这里用 theme.brightness 而非 Of(context)：_details 是纯函数式方法，没有 context。
    final metaInk = AppDesignTokens.inkSubtleFor(theme.brightness);
    // 作者名缺失时（AV 源通常只给上传时间、没有作者）日期要左对齐，见下面 `Row` 的说明。
    final hasArtist = video.artist != null && video.artist!.isNotEmpty;
    final dateLabel = formatUploadDate(video.uploadTime);
    final dateText = dateLabel == null
        ? null
        : Text(
            dateLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: dense ? 10 : null,
              color: metaInk,
            ),
          );
    // 左右各让 2px、底部留 2px：文字原来是紧贴卡片边的（用户反馈"太贴边"）。
    return Padding(
      padding: const EdgeInsets.only(left: 2, right: 2, bottom: 2),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 标题区固定一行高（见 `_titleBoxHeight`）：封面下沿、作者行、评分行才会对齐。
          // 高度只跟字号有关，颜色在下面的 builder 里按悬停状态重算。
          final titleStyle = theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
          );
          final titleHeight = _titleBoxHeight(context, titleStyle);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // 标题在三种情况下染主题色：看过（会话级标记）、详情页里正在看的那一张、
              // 以及鼠标停在这张卡片上 —— 同类客户端的卡片都是「悬停即标题变强调色」。
              // 卡片本身不再铺底色、也不再用 InkWell 的灰色高亮提示悬停：那层灰只能从
              // 没有背景的文字区透出来，看起来就是"选中时下面变暗"（用户反馈的原话）。
              //
              // 标题跟着「作者名是否悬停」重算颜色：停在作者名上时标题不变色。
              ValueListenableBuilder<bool>(
                valueListenable: onArtist,
                builder: (context, artistHovered, _) {
                  // 鼠标在作者名上时压掉卡片级的悬停变色，只让作者名高亮。
                  final titleColor =
                      (marked || selected || (hovered && !artistHovered))
                      ? theme.colorScheme.primary
                      : null;
                  if (dense) {
                    // 小卡片只留一行标题：短标题时不会在标题和作者名之间空一大截
                    return Text(
                      video.displayTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        // 点开过的卡片标题染主题色：一眼能看出哪几张看过了。
                        color: titleColor,
                      ),
                    );
                  }
                  return SizedBox(
                    height: titleHeight,
                    child: Text(
                      video.displayTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: titleStyle?.copyWith(color: titleColor),
                    ),
                  );
                },
              ),
              if (hasMeta) ...[
                const SizedBox(height: 8),
                // 作者 · 上传时间 · 点赞率**挤在同一行**（v6 设计稿的卡片是两行：
                // 标题一行、元信息一行）。原来是「作者+日期」一行、评分另起一行右对齐，
                // 每张卡因此比设计稿高 20px，四行卡片累积下来整页错位两百多像素。
                //
                // 整行给**固定高度**：作者缺失时行高会塌成 0，卡片就会比同排的矮一截。
                SizedBox(
                  height: dense ? 16 : 18,
                  child: Row(
                    children: [
                      // 有作者：作者与日期居左成组。没作者时（AV 源常见）只显示日期，
                      // 不能塞进 Expanded —— 否则空位会把它推到卡片最右边，像少了半行。
                      if (hasArtist) ...[
                        Flexible(
                          child: _artistLink(
                            context,
                            theme,
                            video.artist!,
                            metaInk,
                            (value) => onArtist.value = value,
                          ),
                        ),
                        if (dateText != null) ...[
                          const SizedBox(width: 6),
                          dateText,
                        ],
                      ] else if (dateText != null)
                        dateText,
                      const Spacer(),
                      // 点赞率贴右下、染强调粉（设计稿 `rating0` #B3265A）：一排卡片往上
                      // 量过去，右下那一小撮粉是最稳的对齐锚点。
                      if (video.rating != null) ...[
                        const SizedBox(width: 6),
                        Icon(
                          Symbols.thumb_up_rounded,
                          size: dense ? 11 : 12,
                          color: AppDesignTokens.accentDeep,
                        ),
                        SizedBox(width: dense ? 2 : 3),
                        Text(
                          video.rating!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: dense ? 10 : 11,
                            color: AppDesignTokens.accentDeep,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class VideoCardGrid extends ConsumerWidget {
  const VideoCardGrid({
    super.key,
    required this.videos,
    this.itemBuilder,
    this.cardsPerRow,
    this.rowsPerScreen,
    this.horizontal,
    this.controller,
    this.coverAspectRatio,
    this.bottomPadding = 24,
    this.shrinkWrap = false,
    this.physics,
    this.usePageGutter = true,
  });

  final List<VideoCard> videos;
  final Widget Function(
    BuildContext context,
    int index,
    VideoCard video,
    bool horizontal,
  )?
  itemBuilder;

  /// 指定每行几个（为空时用设置里的值，宽屏会自动加宽）。
  final int? cardsPerRow;

  /// 指定一屏显示几行（固定高度网格，卡片高度按可用高度反推）。
  final int? rowsPerScreen;

  /// 指定卡片方向（为空时用设置里的值）。
  final bool? horizontal;

  /// 外部控制器（用于「回到顶部」这类滚动控制）。
  final ScrollController? controller;

  /// 封面比例（宽 / 高），给竖版海报结果用（见 [VideoCardTile.coverAspectRatio]）。
  /// 传了之后卡片高度按海报比例算，而不是按 16:9。
  final double? coverAspectRatio;

  /// 网格底部内边距（不含系统安全区）。
  ///
  /// 页面上浮着右下角操作（刷新 / 回到顶部）时要传 `floatingActionsClearance`，
  /// 否则滚到底时最后一行右侧那张卡会被那两个按钮压住、点不到。
  final double bottomPadding;

  /// 网格按内容撑高、不要自己吃掉剩余高度。
  ///
  /// 嵌在别的滚动视图里（作者页「主页」页签：一个 ListView 里塞两排网格）时必须开：`GridView` 默认会向父级要一个确定的高度，没有就报「Vertical viewport was given unbounded height」。
  final bool shrinkWrap;

  /// 滚动行为。嵌在别的滚动视图里时传 [NeverScrollableScrollPhysics]，
  /// 只留外层那一个滚动条。
  final ScrollPhysics? physics;

  /// 是否在网格内部追加页面级水平留白。
  ///
  /// 独立占满页面的网格保留默认值。已经由外层建立内容轨道的页面关闭它，
  /// 避免外层和网格各扣一次 gutter，导致全屏时两侧出现重复空白。
  final bool usePageGutter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 卡片方向与每行数量不再走设置：原「横向影片卡片」「影片卡片每行数量」两个
    // 开关已删除（宽窗下会被下面的 autoWiden 覆盖，设了也不生效）。
    // 调用方要别的形态就显式传 `horizontal` / `cardsPerRow`。
    final horizontal = this.horizontal ?? true;
    final cardsPerRow = this.cardsPerRow ?? 2;
    return LayoutBuilder(
      builder: (context, constraints) {
        // 内容区限宽 1600 居中（对齐参考实现）：左右留白按窗口推导，
        // 列数与卡片宽度都按限宽后的内容宽度算，宽屏不会把一行拉得过长。
        final gutter = usePageGutter
            ? AppResponsive.pageGutterFor(MediaQuery.sizeOf(context).width)
            : 0.0;
        final contentWidth = (constraints.maxWidth - gutter * 2).clamp(
          0.0,
          double.infinity,
        );
        const crossAxisSpacing = 20.0;
        const mainAxisSpacing = 20.0;
        final autoWiden = this.cardsPerRow == null && contentWidth >= 1200;
        final effectiveCardsPerRow = autoWiden
            ? (contentWidth / 240).floor().clamp(cardsPerRow, 8).toInt()
            : cardsPerRow;
        final cardWidth =
            (contentWidth - crossAxisSpacing * (effectiveCardsPerRow - 1)) /
            effectiveCardsPerRow;
        final rows = rowsPerScreen;
        final double cardHeight;
        if (rows != null && constraints.hasBoundedHeight) {
          cardHeight =
              ((constraints.maxHeight -
                          36 -
                          MediaQuery.paddingOf(context).bottom -
                          mainAxisSpacing * (rows - 1)) /
                      rows)
                  .clamp(96.0, 420.0);
        } else if (coverAspectRatio != null) {
          // 竖版海报：封面按传入比例留高；没有作者/评分时详细区只剩标题（40 高 + 8 间距）。
          cardHeight =
              cardWidth / coverAspectRatio! +
              (videos.any(hasVideoCardMeta) ? _horizontalCardMetaHeight : 48);
        } else {
          cardHeight = horizontal
              ? cardWidth * 9 / 16 + videoCardMetaHeight(videos)
              : cardWidth / .58;
        }
        return GridView.builder(
          controller: controller,
          shrinkWrap: shrinkWrap,
          physics: physics,
          padding: EdgeInsets.fromLTRB(
            gutter,
            12,
            gutter,
            bottomPadding + MediaQuery.paddingOf(context).bottom,
          ),
          scrollCacheExtent: const ScrollCacheExtent.pixels(1400),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: effectiveCardsPerRow,
            mainAxisSpacing: mainAxisSpacing,
            crossAxisSpacing: crossAxisSpacing,
            mainAxisExtent: cardHeight,
          ),
          itemCount: videos.length,
          itemBuilder: (context, index) =>
              itemBuilder?.call(context, index, videos[index], horizontal) ??
              VideoCardTile(
                video: videos[index],
                horizontal: horizontal,
                coverAspectRatio: coverAspectRatio,
              ),
        );
      },
    );
  }
}

class _OverlayText extends StatelessWidget {
  const _OverlayText({this.icon, required this.text, this.dense = false});
  final IconData? icon;
  final String text;
  final bool dense;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    // 设计稿把播放数 / 时长做成压在封面上的小胶囊（#1B1B1F、圆角 8、11 号白字），
    // 而不是一行裸白字：封面亮起来（浅色番宣图）时裸白字会整段消失，
    // 胶囊底把它兜住，同一条列表里的两张卡也能对齐。
    decoration: BoxDecoration(
      color: AppDesignTokens.chipScrim,
      borderRadius: BorderRadius.circular(dense ? 6 : 8),
    ),
    child: Padding(
      padding: EdgeInsets.symmetric(
        horizontal: dense ? 4 : 6,
        vertical: dense ? 1.5 : 2,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: dense ? 10 : 11, color: Colors.white),
            SizedBox(width: dense ? 2 : 3),
          ],
          Text(
            text,
            style: TextStyle(
              color: Colors.white,
              fontSize: dense ? 9 : 11,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    ),
  );
}
