import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:g1455/g1455.dart';
import 'package:go_router/go_router.dart';
import '../../core/floating_toolbar.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../../app/app_theme.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_responsive.dart';
import '../../core/loading_indicators.dart';
import '../../core/play_window_nav_history.dart';
import '../../core/play_window_title_target.dart';
import '../../core/settings.dart';
import '../../core/window_chrome.dart';
import '../../data/local/download_repository.dart';
import '../../data/local/library_repository.dart';
import '../../data/remote/han1me_api.dart';
import '../../domain/models/download.dart';
import '../../domain/models/video.dart';
import '../account/account_controller.dart';
import '../settings/settings_controller.dart';
import '../shared/app_image_cache.dart';
import '../shared/app_page_transition.dart';
import '../shared/press_scale.dart';
import 'video_comments.dart';
import 'video_controller.dart';
import '../../core/app_motion.dart';
import '../../core/video_player_shutdown.dart';
import 'floating_player.dart';
import 'back_pill_button.dart';
import 'video_detail_skeleton.dart';
import 'video_page_layout.dart';
import 'video_detail_immersive.dart' show videoPagePlaying;
import '../navigation/app_shell.dart';

/// 返回播放列表中当前集的下一集；已经是最后一集或不在列表中时返回 null。
VideoCard? nextEpisode(VideoDetail video) {
  final episodes = video.playlist;
  final index = episodes.indexWhere((episode) => episode.id == video.id);
  if (index >= 0 && index + 1 < episodes.length) return episodes[index + 1];
  return null;
}

/// 返回播放列表中当前集的上一集；已经是第一集或不在列表中时返回 null。
VideoCard? previousEpisode(VideoDetail video) {
  final episodes = video.playlist;
  final index = episodes.indexWhere((episode) => episode.id == video.id);
  if (index > 0) return episodes[index - 1];
  return null;
}

void _openEpisodeTarget(
  BuildContext context,
  WidgetRef ref,
  VideoDetail current,
  VideoCard target, {
  required bool isLocal,
}) {
  if (target.id.isEmpty) return;
  // 已在播放态或缓存直达模式下切集时自动进入播放，不再闪退回详情 Hero。
  if (videoPagePlaying.value || isLocal) {
    pendingAutoPlayId.value = target.id;
  }
  if (isLocal) {
    final tasks = ref.read(downloadProvider).valueOrNull?.tasks ?? const <DownloadTask>[];
    final localTask = tasks
        .where(
          (task) =>
              task.videoCode == target.id &&
              task.status == DownloadStatus.completed &&
              task.localVideoPath != null &&
              File(task.localVideoPath!).existsSync(),
        )
        .firstOrNull;
    if (localTask != null) {
      final nextLocal = VideoDetail(
        id: localTask.videoCode,
        title: localTask.title,
        coverUrl: localTask.coverUrl,
        sources: [
          VideoSource(
            quality: localTask.quality,
            url: localTask.localVideoPath!,
          ),
        ],
        tags: const [],
        playlist: current.playlist,
        related: const [],
      );
      Navigator.of(context, rootNavigator: true).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => VideoPage(id: localTask.videoCode, localVideo: nextLocal),
        ),
      );
      return;
    }
  }
  context.pushReplacement('/video/${target.id}');
}

class VideoPage extends ConsumerStatefulWidget {
  const VideoPage({
    super.key,
    required this.id,
    this.localVideo,
    this.onBack,
    this.onHome,
    this.inPlayWindow = false,
    this.initialTab,
    this.highlightCommentId,
    this.highlightReplyId,
  });

  final String id;
  final VideoDetail? localVideo;

  /// 覆盖默认的「返回上一页 / 回主页」；独立播放窗口传「关掉本窗口 / 唤起主窗口」。
  final VoidCallback? onBack;
  final VoidCallback? onHome;

  /// 是否运行在独立播放窗口里。
  ///
  /// 为真时做两件事：把标题 / 上下集可用性登记给窗口那条顶部栏
  /// （[PlayWindowTitleTarget]，见 play_window_title_bar.dart），并隐去播放器自带的
  /// 顶部条——窗口那条已经含「回到主界面 / 上下集 / 标题」，再叠一条会出现两个
  /// 返回键和两行标题。
  final bool inPlayWindow;

  /// 可选初始打开页签（如通知跳转携带 `'comments'`）。
  final String? initialTab;
  final String? highlightCommentId;
  final String? highlightReplyId;

  @override
  ConsumerState<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends ConsumerState<VideoPage> {
  var _holdingImmersive = false;

  void _syncImmersive() {
    // 只有独立播放窗口（固定深色舞台）或主窗口真正进入黑屏播放态时才把窗口按钮切亮白；
    // 浅色主窗口详情未播态下保持跟随页面浅色，避免按钮白底白字隐身。
    final active = widget.inPlayWindow || videoPagePlaying.value;
    if (active == _holdingImmersive) return;
    _holdingImmersive = active;
    if (active) {
      WindowChrome.enterImmersivePage();
    } else {
      WindowChrome.leaveImmersivePage();
    }
  }

  @override
  void initState() {
    super.initState();
    // 全局播放态只在本页进入时重置；dispose 不再写 false，
    // 避免路由重建时旧页 dispose 覆盖新页刚设下的 true（顶部导航因此冒出来）。
    videoPagePlaying.value = false;
    videoPagePlaying.addListener(_syncImmersive);
    _syncImmersive();
  }

  @override
  void dispose() {
    videoPagePlaying.removeListener(_syncImmersive);
    VideoPlayerShutdown.pauseAll();
    WindowChrome.visible.value = true;
    if (widget.inPlayWindow) PlayWindowTitleTarget.clear(this);
    if (_holdingImmersive) {
      _holdingImmersive = false;
      WindowChrome.leaveImmersivePage();
    }
    super.dispose();
  }

  /// 把当前视频的标题与前后条可用性同步给窗口顶部栏。
  ///
  /// 放在 build 之后（数据到了才有 VideoDetail）：videoDetailProvider 冷启动时是
  /// loading，标题要等详情回来才能填；每次详情变化都重报一次，换片时标题跟着更新。
  ///
  /// 必须走 addPostFrameCallback：这些是 ValueNotifier，而顶部栏正用
  /// ValueListenableBuilder 监听它们。在 build 期间改值会同步标脏那个 builder，
  /// Flutter 会抛「setState() or markNeedsBuild() called during build」。
  ///
  /// **翻的是本窗口里「我点开过哪些视频」的顺序**（[PlayWindowNavHistory]），不是
  /// 全局观看历史。用户点开 B 看完想回 A，左箭头就该回 A —— 观看历史做不到这件事：
  /// 它只在播满时长后才写，同一部片子的多条记录还会按「看过的时间」重排。
  String? _publishedTitleKey;

  /// 本页是否已经往导航栈里记过。
  ///
  /// 只记一次：`_publishTitleInfo` 每次 build 都会被调用，而换片走
  /// `pushReplacement` 时旧页面会晚一步销毁——旧页若在这期间重建又记一遍，
  /// 会把刚回退到的位置截断、在栈尾重新追加自己，等于「退不回去」。
  bool _recordedInNav = false;

  void _publishTitleInfo(VideoDetail video) {
    final nav = PlayWindowNavHistory.instance;
    if (!_recordedInNav) {
      _recordedInNav = true;
      // 详情到达才算一次「打开」：这里标题已经可用，栈里存得下完整条目。
      nav.record(PlayWindowNavEntry(videoCode: video.id, title: video.displayTitle));
    }

    final previous = nav.previous;
    final next = nav.next;
    final key = '${video.id}|${previous?.videoCode}|${next?.videoCode}';
    if (_publishedTitleKey == key) return;
    _publishedTitleKey = key;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      PlayWindowTitleTarget.register(
        owner: this,
        title: video.displayTitle,
        hasPrevious: previous != null,
        hasNext: next != null,
        // 先把游标移到目标再跳，新页面 record 时认领这一步，不会在栈尾追加。
        onPrevious: previous != null ? () => _goToNavEntry(previous) : null,
        onNext: next != null ? () => _goToNavEntry(next) : null,
      );
    });
  }

  void _goToNavEntry(PlayWindowNavEntry target) {
    if (!PlayWindowNavHistory.instance.goTo(target)) return;
    context.pushReplacement('/video/${target.videoCode}');
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.id;
    final localVideo = widget.localVideo;
    // 从缓存合集/缓存列表直达播放（合成 localVideo）时没有在线详情可退：
    // 播放器返回应弹出整页回到进入前的缓存页，而不是退到详情 Hero。
    final exitOnBack = localVideo != null && !widget.inPlayWindow;
    // 加载中与出错时页面没有 Hero 可压，返回胶囊用与正常态同一个组件。
    //
    // 位置必须与 [VideoDetailImmersiveView] 的 Hero 里那个**同一套算法**：
    // 左右走 `gutterFor(宽度)`、上边距走 `scaled(20) + 64`。
    // 原来这里写死 `fromLTRB(16, 64, …)` —— 加载态固定 16/64，数据到达后变成
    // gutter/84，胶囊在垂直方向跳 `scaled(20)`、水平方向跳 `gutter - 16`
    // （窗口 1280 宽时 gutter=32，右移 16）。
    Widget withBackButton(Widget child) {
      final gutter = AppResponsive.gutterFor(MediaQuery.sizeOf(context).width);
      final topPad = AppResponsive.scaled(context, 20) + 64;
      return Stack(
        children: [
          child,
          SafeArea(
            child: Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: EdgeInsets.fromLTRB(gutter, topPad, gutter, 16),
                child: BackPillButton(onTap: widget.onBack ?? () => Navigator.maybePop(context)),
              ),
            ),
          ),
        ],
      );
    }
    final content = localVideo == null
        ? AnimatedSwitcher(
            duration: motionDuration(context, AppPageTransition.duration),
            switchInCurve: AppPageTransition.enterCurve,
            switchOutCurve: AppPageTransition.exitCurve,
            layoutBuilder: (currentChild, previousChildren) => Stack(
              fit: StackFit.expand,
              children: [
                ...previousChildren,
                if (currentChild != null) currentChild,
              ],
            ),
            child: ref
                .watch(videoDetailProvider(id))
                .when(
                  // 加载中：直达播放且持有刚点击卡片的封面快照时直接铺封面承接，避免先闪灰骨架再闪黑屏；
                  // 普通进入详情页仍画同构骨架。
                  loading: () {
                    final preview = pendingVideoPreview;
                    final cover =
                        preview != null &&
                            preview.id == id &&
                            (pendingAutoPlayId.value == id || widget.inPlayWindow)
                        ? (preview.coverUrl?.trim() ?? '')
                        : '';
                    if (cover.isNotEmpty) {
                      return KeyedSubtree(
                        key: const ValueKey('video-loading'),
                        child: withBackButton(
                          Stack(
                            fit: StackFit.expand,
                            children: [
                              const ColoredBox(color: Colors.black),
                              AppCachedNetworkImage(
                                imageUrl: cover,
                                fit: BoxFit.cover,
                                fadeInDuration: Duration.zero,
                                fadeOutDuration: Duration.zero,
                                placeholder: (_, __) =>
                                    const ColoredBox(color: Colors.black),
                                errorWidget: (_, __, ___) =>
                                    const ColoredBox(color: Colors.black),
                              ),
                              ColoredBox(
                                color: Colors.black.withValues(alpha: .46),
                              ),
                              const Center(
                                child: M3EContainedLoadingIndicator(
                                  indicatorColor: Colors.white,
                                  containerColor: Colors.black54,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }
                    return KeyedSubtree(
                      key: const ValueKey('video-loading'),
                      child: withBackButton(
                        const SingleChildScrollView(
                          child: VideoDetailSkeleton(),
                        ),
                      ),
                    );
                  },
                  error: (error, stackTrace) => KeyedSubtree(
                    key: const ValueKey('video-error'),
                    child: withBackButton(_VideoError(id: id, error: error)),
                  ),
                  data: (video) {
                    ref
                        .read(libraryProvider.notifier)
                        .addSubscriptionVideo(video);
                    if (widget.inPlayWindow) _publishTitleInfo(video);
                    return KeyedSubtree(
                      key: ValueKey('video-data-${video.id}'),
                      child: _DetailBody(
                        video: video,
                        onBack: widget.onBack,
                        exitOnBack: exitOnBack,
                        isLocal: false,
                        onHome: widget.onHome,
                        hidePlayerTopBar: widget.inPlayWindow,
                        initialTab: widget.initialTab,
                        highlightCommentId: widget.highlightCommentId,
                        highlightReplyId: widget.highlightReplyId,
                      ),
                    );
                  },
                ),
          )
        : (() {
            if (widget.inPlayWindow) _publishTitleInfo(localVideo);
            return _DetailBody(
              video: localVideo,
              onBack: widget.onBack,
              exitOnBack: exitOnBack,
              isLocal: true,
              onHome: widget.onHome,
              hidePlayerTopBar: widget.inPlayWindow,
            );
          })();
    // 播放页固定走「沉浸模式」（参考同类客户端）：不管应用当前是浅色还是深色主题，
    // 整页都用深色 —— 播放器舞台纯黑、右侧简介/评论用深色中性面。
    //
    // 字体、配色变体、AMOLED 这些开关必须跟 App 层用同一份设置：这些也是全屏播放器
    // 继承到的主题，漏掉任何一个都会让播放页/全屏的文字跟其它页面不一样
    // （例如开了「使用系统字体」而这里还写死内置字体，看上去就是「字体异常」）。
    final settings = ref.watch(settingsProvider).valueOrNull;
    // 跟随应用当前的主题，而不是一律钉成深色。
    //
    // 原来这里写死 `Brightness.dark`，整个详情页（左侧播放器 + 底部简介/评论 +
    // 右侧作者/标签/选集/相关推荐）全是深色面，而设计稿 `base_videodetail.png`
    // 是**白底**：页面底浅、信息栏白、只有播放器舞台本身是黑的。
    // 独立播放窗口固定深色：设计稿 page/playerAbout-v6 的播放页就是深色
    // （页面底 #0B0C10、面板 #101219）。之前跟随应用主题，浅色应用下右栏整片发白，
    // 顶部「简介/评论」Tab 也是白底白字看不见。主窗口详情页仍跟随应用主题。
    final brightness = widget.inPlayWindow
        ? Brightness.dark
        : (settings?.effectiveBrightness(
              MediaQuery.platformBrightnessOf(context),
            ) ??
            Brightness.light);
    final detailTheme = appTheme(
      null,
      settings?.themeColor.seedColor(settings.customThemeColor) ??
          AppThemeColor.white.seedColor(''),
      brightness: brightness,
      amoled: settings?.amoledMode ?? false,
      variant:
          settings?.themeColor.schemeVariant ?? AppThemeColor.white.schemeVariant,
      neutralSurfaces: true,
    );
    // 主窗口详情页底色统一与 VideoDetailImmersiveView 一致（surface），避免加载骨架切到真实详情时底色闪变。
    final page = Theme(
      data: detailTheme,
      child: Builder(
        builder: (themedContext) => Scaffold(
          // 播放窗口：设计稿页面底 #0B0C10（深色）；主窗口详情页与详情主体同用 surface。
          backgroundColor: widget.inPlayWindow
              ? const Color(0xFF0B0C10)
              : AppDesignTokens.surfaceOf(themedContext),
          body: widget.inPlayWindow
              ? content
              // content 固定在原位；播放时只把顶部导航淡出并禁用点击，避免重建/移动。
              : Stack(
                  children: [
                    Positioned.fill(child: content),
                    ListenableBuilder(
                      listenable: Listenable.merge([
                        videoPagePlaying,
                        floatingMiniMode,
                      ]),
                      builder: (context, _) {
                        final playing =
                            videoPagePlaying.value || floatingMiniMode.value;
                        return Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          child: IgnorePointer(
                            ignoring: playing,
                            child: AnimatedOpacity(
                              duration: motionDuration(context, AppMotion.brief),
                              opacity: playing ? 0 : 1,
                              // 使用柔边滚动玻璃承接下滑经过顶栏的封面与正文：
                              // 内容在顶栏下方自然模糊渐隐，避免生硬纯色横带把封面一刀切平。
                              child: GlassScrollEdge(
                                side: GlassScrollEdgeSide.top,
                                extent: 64,
                                appearance:
                                    detailTheme.brightness == Brightness.dark
                                    ? GlassScrollEdgeAppearance.dark
                                    : GlassScrollEdgeAppearance.light,
                                child: AppTopNavBar(
                                  overlay:
                                      detailTheme.brightness == Brightness.dark,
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
      ),
    );
    // 主窗口里的详情页**要带左侧常驻导航栏**（设计稿 `base_videodetail.png`
    // 左侧就是 logo + 主页/新番/里番/泡面番/… + 账号卡那一整条）。
    // 之前详情页是根导航器上的全屏路由，整条侧栏都没有。
    // 独立播放窗口（inPlayWindow）本来就是纯播放器，不加。
    // 顶部导航框架下，详情页是 push 的全屏页，不再自绘左侧栏（全宽沉浸）。
    return page;
  }
}

class _VideoError extends ConsumerWidget {
  const _VideoError({required this.id, required this.error});

  final String id;
  final Object error;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$error', textAlign: TextAlign.center),
          const SizedBox(height: 12),
          PressScale(
            child: FilledButton(
              onPressed: () => ref.invalidate(videoDetailProvider(id)),
              child: Text(AppLocalizations.of(context)!.retry),
            ),
          ),
          // 硬封锁时不给「完成验证」入口：那种 403 没有可点的挑战页，进去也是白跑。
          if (error case CloudflareChallengeException(
            blocked: false,
            :final url,
          ))
            PressScale(
              child: TextButton(
                onPressed: () async {
                  if (await context.push<bool>('/cloudflare', extra: url) ==
                      true) {
                    ref.invalidate(videoDetailProvider(id));
                  }
                },
                child: Text(
                  AppLocalizations.of(context)!.completeCloudflareVerification,
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class _DetailBody extends ConsumerStatefulWidget {
  const _DetailBody({
    required this.video,
    this.onBack,
    this.onHome,
    this.hidePlayerTopBar = false,
    this.exitOnBack = false,
    this.isLocal = false,
    this.initialTab,
    this.highlightCommentId,
    this.highlightReplyId,
  });

  final VideoDetail video;
  final VoidCallback? onBack;
  final VoidCallback? onHome;

  /// 缓存直达播放：播放器返回弹出整页（回缓存页），不退详情 Hero。
  final bool exitOnBack;

  /// 当前视频是否来自本地缓存列表（决定切集时优先继续离线连播）。
  final bool isLocal;

  /// 独立播放窗口里隐去播放器自带的顶部条（窗口那条已经有回到主界面 / 标题）。
  final bool hidePlayerTopBar;
  final String? initialTab;
  final String? highlightCommentId;
  final String? highlightReplyId;

  @override
  ConsumerState<_DetailBody> createState() => _DetailBodyState();
}

class _DetailBodyState extends ConsumerState<_DetailBody> {
  late final M3EFloatingToolbarScrollBehavior _scrollBehavior =
      M3EFloatingToolbarScrollBehavior.exitAlways(
        exitDirection: M3EFloatingToolbarExitDirection.bottom,
      );

  @override
  void initState() {
    super.initState();
    _scrollBehavior.state.offsetLimit = -144;
  }

  @override
  void dispose() {
    _scrollBehavior.state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final video = widget.video;
    final isTablet = MediaQuery.sizeOf(context).shortestSide >= 600;
    final previous = previousEpisode(video);
    final next = nextEpisode(video);
    return SafeArea(
      bottom: false,
      child: Stack(
        children: [
          // 播放页的内容布局与「独立播放窗口」共用一份（video_page_layout.dart）。
          VideoPageBody(
            video: video,
            onBack: widget.onBack ?? () => Navigator.maybePop(context),
            exitOnBack: widget.exitOnBack,
            onHome: widget.onHome ?? () => context.go('/'),
            onPrevious: previous == null
                ? null
                : () => _openEpisodeTarget(
                    context,
                    ref,
                    video,
                    previous,
                    isLocal: widget.isLocal,
                  ),
            onNext: next == null
                ? null
                : () => _openEpisodeTarget(
                    context,
                    ref,
                    video,
                    next,
                    isLocal: widget.isLocal,
                  ),
            onEpisodeSelected: (episode) => _openEpisodeTarget(
              context,
              ref,
              video,
              episode,
              isLocal: widget.isLocal,
            ),
            hidePlayerTopBar: widget.hidePlayerTopBar,
            initialTab: widget.initialTab,
            highlightCommentId: widget.highlightCommentId,
            highlightReplyId: widget.highlightReplyId,
          ),
          Positioned(
            left: isTablet ? null : 0,
            right: isTablet ? 16 : 0,
            bottom: 16,
            child: ValueListenableBuilder<bool>(
              valueListenable: floatingMiniMode,
              builder: (context, mini, child) => mini ? const SizedBox.shrink() : child!,
              child: _FloatingControls(
                video: video,
                scrollBehavior: _scrollBehavior,
                vertical: isTablet,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FloatingControls extends ConsumerWidget {
  const _FloatingControls({
    required this.video,
    required this.scrollBehavior,
    this.vertical = false,
  });

  final VideoDetail video;
  final M3EFloatingToolbarScrollBehavior scrollBehavior;
  final bool vertical;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 评论页签 + 侧栏展开时才给写评论入口：侧栏一收，评论列表就整个看不见了，
    // 按钮还留在右下角的话就是一个指向虚无的按钮。（收起状态见
    // [videoSidebarCollapsedProvider]，布局层读到的是同一个值。）
    final sidebarCollapsed = vertical
        ? ref.watch(videoSidebarCollapsedProvider(video.id))
        : false;
    final showComment =
        !sidebarCollapsed &&
        ref.watch(videoTabProvider(video.id)) == 1 &&
        ref.watch(
          settingsProvider.select((s) => s.valueOrNull?.commentsEnabled == true),
        ) &&
        ref.watch(accountProvider.select((a) => a.valueOrNull != null));
    final actionColumn = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showComment) ...[
          FloatingActionButton(
            onPressed: () => writeSelectedVideoComment(context, ref, video.id),
            child: const Icon(Symbols.add_comment_rounded),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
    return ListenableBuilder(
      listenable: scrollBehavior.state,
      builder: (context, child) {
        final state = scrollBehavior.state;
        return Transform.translate(
          offset: vertical
              ? Offset(-state.offset, 0)
              : Offset(0, -state.offset),
          child: ExcludeFocus(
            excluding: state.collapsedFraction >= 1,
            child: IgnorePointer(
              ignoring: state.collapsedFraction >= 1,
              child: child,
            ),
          ),
        );
      },
      child: vertical
          ? Align(alignment: Alignment.bottomRight, child: actionColumn)
          : Center(child: actionColumn),
    );
  }
}
