import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../core/configured_media_kit_video_player.dart';
import '../../core/platform_paths.dart';
import '../../core/scroll_activity.dart';
import '../../core/video_player_shutdown.dart';
import '../../data/remote/han1me_api.dart';
import '../../data/remote/jav/jav_site.dart';
import '../../data/remote/webview_page_fetcher.dart';
import '../../domain/models/video.dart';
import '../settings/settings_controller.dart';
import '../video/video_controller.dart';

/// 鼠标在封面上停稳多久才开始抓详情、拉起播放器。
///
/// 1.5 秒是「确定用户真的想看这个视频」的下限：更短的话，扫过一整屏卡片会连发
/// 一串详情页请求 —— 而仓库里已经踩过这个坑（见 `video_card.dart` 里 `_resolved`
/// 的注释：一屏十几张卡片各抓一次详情页会触发站点 Cloudflare 限流，实测 jable
/// 返回 Error 1015）。
const Duration hoverPreviewDelay = Duration(milliseconds: 1500);

/// 一次预览最多播多久。
///
/// 正常的收尾路径是「鼠标移开」和「卡片被销毁」；这条只是兜底，避免某个边界
/// 情况下留一个静音播放器一直在后台解码。
const Duration hoverPreviewMaxDuration = Duration(seconds: 30);

/// 连续失败多少次就整个会话关掉预览。
///
/// 失败基本都来自站点侧（限流 / 403 / 页面结构变了）。悬停预览是锦上添花的功能，
/// 不能让它把首页拖成「一直转圈」或「图片全加载不出来」这种用户看不出原因的坏体验，
/// 所以连续失败到阈值就直接停掉，并打一条日志说明原因。
const int hoverPreviewMaxFailures = 3;

/// 鼠标移开之后，播放器再多留这么久才释放。
///
/// 起播放器最贵的一步是 `initialize()`（真机实测 2.6~11 秒，取决于 CDN 缓冲），
/// 刚看过的卡片立刻再悬停一次不该重新等一遍。留 6 秒是"还在附近看"的量级；
/// 超时就释放，免得留一路解码器在后台。
///
/// 可变是为了测试能把它压成 0（测试里等 6 秒没意义）。
@visibleForTesting
Duration hoverPreviewGrace = const Duration(seconds: 6);

/// 预览播放器的最小抽象。
///
/// 真实实现下面是 `video_player`（桌面端即 media_kit / libmpv）。测试进程里没有
/// 播放器插件，起不了真播放器，所以把「起播放器」收成一个可替换的工厂
/// （[hoverPreviewPlayerFactory]），让节流、单飞、熔断这些**编排逻辑**能被测试覆盖。
abstract class HoverPreviewPlayer {
  /// 静音、循环开播。抛错表示这一路源播不了。
  Future<void> start();

  /// 释放底层解码器。必须能重复调用：移开鼠标与卡片销毁可能都会走到。
  Future<void> dispose();

  /// 铺满封面的那一层画面。
  Widget buildSurface();
}

/// 建预览播放器的方式。测试里替换成假实现。
@visibleForTesting
HoverPreviewPlayer Function(VideoSource source, Map<String, String> headers)
hoverPreviewPlayerFactory = _videoPlayerPreview;

HoverPreviewPlayer _videoPlayerPreview(
  VideoSource source,
  Map<String, String> headers,
) => _VideoPlayerPreview(source, headers);

class _VideoPlayerPreview implements HoverPreviewPlayer {
  _VideoPlayerPreview(this.source, this.headers);

  final VideoSource source;
  final Map<String, String> headers;
  VideoPlayerController? _controller;

  @override
  Future<void> start() async {
    // 与播放页同一套建法（见 `video_player_panel.dart`）：本地路径走 file，
    // 网络源带上 Referer / UA —— 有的 CDN 少一个 Referer 直接 403。
    final controller = isLocalFilePath(source.url)
        ? VideoPlayerController.file(File(localPathOf(source.url)))
        : VideoPlayerController.networkUrl(
            Uri.parse(source.url),
            httpHeaders: headers,
          );
    _controller = controller;
    VideoPlayerShutdown.track(controller);
    // 封面悬停预览只是 320px 宽的静音小窗，走轻量模式跳过 Anime4K 着色器编译与音频滤镜。
    await ConfiguredMediaKitVideoPlayer.runLightweight(() => controller.initialize());
    await controller.setVolume(0);
    await controller.setLooping(true);
    await controller.play();
  }

  @override
  Future<void> dispose() async {
    final controller = _controller;
    _controller = null;
    if (controller == null) return;
    try {
      if (controller.value.isInitialized && controller.value.isPlaying) {
        await controller.pause().timeout(const Duration(milliseconds: 500));
      }
    } catch (_) {}
    try {
      await controller.dispose().timeout(const Duration(seconds: 3));
    } catch (_) {}
    VideoPlayerShutdown.untrack(controller);
  }

  @override
  Widget buildSurface() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return const SizedBox.shrink();
    }
    final ratio = controller.value.aspectRatio == 0
        ? 16 / 9
        : controller.value.aspectRatio;
    // 铺满封面用「裁剪填充」：整块画布按比例放大到框外再裁掉多余部分。
    // 与播放页 `_VideoSurface` 的 crop 分支同一套写法。
    return FittedBox(
      fit: BoxFit.cover,
      clipBehavior: Clip.hardEdge,
      child: SizedBox(
        width: ratio * 1000,
        height: 1000,
        child: VideoPlayer(controller),
      ),
    );
  }
}

@immutable
class HoverPreviewState {
  const HoverPreviewState({
    this.hoveredId,
    this.loadingId,
    this.playingId,
    this.disabled = false,
  });

  /// 鼠标当前停在这张封面上（含尚未到达 [hoverPreviewDelay] 的等待期）。
  final String? hoveredId;

  /// 已越过 [hoverPreviewDelay] 并正在抓详情或初始化预览播放器的视频 id。
  final String? loadingId;

  /// 正在这张封面里播预览。
  final String? playingId;

  /// 熔断已触发：本次会话不再做任何悬停预览。
  final bool disabled;

  HoverPreviewState copyWith({
    String? hoveredId,
    bool clearHovered = false,
    String? loadingId,
    bool clearLoading = false,
    String? playingId,
    bool clearPlaying = false,
    bool? disabled,
  }) => HoverPreviewState(
    hoveredId: clearHovered ? null : (hoveredId ?? this.hoveredId),
    loadingId: clearLoading ? null : (loadingId ?? this.loadingId),
    playingId: clearPlaying ? null : (playingId ?? this.playingId),
    disabled: disabled ?? this.disabled,
  );
}

/// 悬停预览：鼠标在封面上停住 [hoverPreviewDelay] 之后，去详情页取可播地址，
/// 在封面里静音循环播放；鼠标移开就停掉并释放播放器。
///
/// 三条刻意的约束：
/// 1. **同一时刻只抓一次、只播一个**（单飞）。一屏卡片各抓一次详情页会触发站点
///    限流，所以这里连并发都不给。
/// 2. **结果靠 `hoverPreviewDetailProvider` 的 keepAlive 复用**：同一张卡片第二次
///    悬停不会再发请求。它走独立的并发通道，不会堵住用户真正点进去的详情请求。
/// 3. **连续失败 [hoverPreviewMaxFailures] 次就熔断**，本会话不再预览。
final hoverPreviewProvider =
    NotifierProvider<HoverPreviewController, HoverPreviewState>(
      HoverPreviewController.new,
    );

class HoverPreviewController extends Notifier<HoverPreviewState> {
  /// 诊断开关：HAN1ME_NO_HOVER=1 时整段悬停预览不启用，用来量它的开销。
  static final bool _disabledByEnv =
      Platform.environment['HAN1ME_NO_HOVER'] == '1';

  Timer? _timer;
  Timer? _stopTimer;
  Timer? _graceTimer;
  HoverPreviewPlayer? _player;

  /// [_player] 正在为哪一张卡服务 —— 移开后的宽限期内再悬停同一张就直接复用。
  String? _playerId;
  var _failures = 0;
  var _loading = false;
  var _disposed = false;

  @override
  HoverPreviewState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      unawaited(_release());
    });
    // 滚动一开始就释放解码器：宽限期是给「鼠标短暂移开又回来」用的，
    // 不是给拖拽时继续占着 GPU 解码用的。
    final remove = ScrollActivityTracker.addListener(_onScroll);
    ref.onDispose(remove);
    return const HoverPreviewState();
  }

  void _onScroll() {
    if (_disposed || _player == null) return;
    _graceTimer?.cancel();
    _graceTimer = null;
    if (state.playingId != null) state = state.copyWith(clearPlaying: true);
    unawaited(_releasePlayer());
  }

  /// 正在播的预览播放器（封面层用它画画面）。
  HoverPreviewPlayer? get player => _player;

  /// 鼠标进入某张封面。只是**排定**一次预览，真正的抓取在
  /// [hoverPreviewDelay] 之后 —— 扫过去不算。
  void hover(String id) {
    if (id.isEmpty || state.disabled || _disabledByEnv) return;
    // 滚动或拖拽期间不排新预览：起一路解码器正好会撞在最敏感的那几百毫秒里。
    if (ScrollActivityTracker.isScrolling) return;
    // 宽限期内回到同一张：播放器还热着，直接把画面接回来，不用重新抓详情 / 起解码。
    if (_player != null && _playerId == id) {
      _graceTimer?.cancel();
      _graceTimer = null;
      _timer?.cancel();
      _timer = null;
      state = state.copyWith(hoveredId: id, playingId: id, clearLoading: true);
      return;
    }
    if (state.hoveredId == id || state.playingId == id) return;
    _timer?.cancel();
    state = state.copyWith(hoveredId: id, clearLoading: state.loadingId != id);
    _timer = Timer(hoverPreviewDelay, () => unawaited(_start(id)));
  }

  /// 鼠标离开某张封面。
  ///
  /// 只处理「离开的正是当前这张」：鼠标从 A 滑到 B 会先 exit A 再 enter B
  /// （顺序也可能反过来），不能让后到的 exit A 把 B 刚排定的预览取消掉。
  void unhover(String id) {
    if (state.hoveredId == id || state.loadingId == id) {
      if (state.hoveredId == id) {
        _timer?.cancel();
        _timer = null;
      }
      state = state.copyWith(
        clearHovered: state.hoveredId == id,
        clearLoading: state.loadingId == id,
      );
    }
    if (state.playingId == id) {
      // 画面立刻收掉，但播放器先留 [_graceTimer] 那么久：马上又悬停回来不用重新缓冲。
      state = state.copyWith(clearPlaying: true);
      _stopTimer?.cancel();
      _stopTimer = null;
      _graceTimer?.cancel();
      _graceTimer = Timer(hoverPreviewGrace, () => unawaited(_releasePlayer()));
    }
  }

  Future<void> _start(String id) async {
    if (_disposed || state.disabled || _loading || _disabledByEnv) return;
    if (ScrollActivityTracker.isScrolling) {
      // 还在滚：推迟到停手之后再试，避免解码器初始化与拖拽抢 GPU。
      _timer?.cancel();
      _timer = Timer(const Duration(milliseconds: 400), () => unawaited(_start(id)));
      return;
    }
    if (state.hoveredId != id) return;
    if (!_previewAllowed()) {
      return;
    }
    _loading = true;
    state = state.copyWith(loadingId: id);
    try {
      // 上一张的播放器可能还在宽限期里：单飞，先让它让位再给这一张抓。
      if (_player != null) await _releasePlayer();
      if (_disposed) return;
      final detail = await ref.read(hoverPreviewDetailProvider(id).future);
      if (_disposed || state.hoveredId != id || _player != null) return;
      if (detail.sources.isEmpty) throw StateError('详情页没有给可播地址');
      final source = detail.sources.first;
      final player = hoverPreviewPlayerFactory(source, _headersFor(id, source));
      try {
        await player.start();
      } catch (_) {
        await player.dispose();
        rethrow;
      }
      if (_disposed || state.hoveredId != id || _player != null) {
        await player.dispose();
        return;
      }
      _player = player;
      _playerId = id;
      _failures = 0;
      state = state.copyWith(playingId: id, clearLoading: true);
      _stopTimer = Timer(hoverPreviewMaxDuration, () => unawaited(_stop()));
    } on WebViewPrefetchDeferred {
      if (_disposed) return;
      ref.invalidate(hoverPreviewDetailProvider(id));
      if (state.hoveredId == id || state.loadingId == id) {
        state = state.copyWith(
          clearHovered: state.hoveredId == id,
          clearLoading: state.loadingId == id,
        );
      }
    } catch (error) {
      if (_disposed) return;
      _registerFailure(id, error);
    } finally {
      _loading = false;
      if (!_disposed) {
        if (state.loadingId == id) {
          state = state.copyWith(clearLoading: true);
        }
        // 单飞被占用的那一次（鼠标已经移到另一张上了）在这里补一次排定，
        // 否则「A 还在抓的时候移到 B」会让 B 一直停在封面上却永远不预览。
        final hovered = state.hoveredId;
        if (hovered != null && hovered != id && state.playingId == null) {
          _timer?.cancel();
          _timer = Timer(hoverPreviewDelay, () => unawaited(_start(hovered)));
        }
      }
    }
  }

  Future<void> _stop() async {
    _stopTimer?.cancel();
    _stopTimer = null;
    _graceTimer?.cancel();
    _graceTimer = null;
    if (state.playingId != null) state = state.copyWith(clearPlaying: true);
    await _releasePlayer();
  }

  /// 释放播放器（含宽限期里已经收掉画面的那一只）。可重复调用。
  Future<void> _releasePlayer() async {
    _graceTimer?.cancel();
    _graceTimer = null;
    final player = _player;
    _player = null;
    _playerId = null;
    await player?.dispose();
  }

  /// Provider 销毁（关页面 / 应用退出）时的收尾。
  Future<void> _release() async {
    _timer?.cancel();
    _stopTimer?.cancel();
    _graceTimer?.cancel();
    _timer = null;
    _stopTimer = null;
    _graceTimer = null;
    await _releasePlayer();
  }

  void _registerFailure(String id, Object error) {
    _failures++;
    debugPrint('[hover-preview] 预览 $id 失败（连续第 $_failures 次）：$error');
    if (state.hoveredId == id || state.loadingId == id) {
      state = state.copyWith(
        clearHovered: state.hoveredId == id,
        clearLoading: state.loadingId == id,
      );
    }
    if (_failures >= hoverPreviewMaxFailures) {
      state = state.copyWith(clearHovered: true, clearLoading: true, disabled: true);
      debugPrint(
        '[hover-preview] 连续失败 $hoverPreviewMaxFailures 次，本次会话不再做悬停预览',
      );
    }
  }

  bool _previewAllowed() {
    final settings = ref.read(settingsProvider).valueOrNull;
    // AV 源的列表页自己就带全部信息，而且对它的详情页请求最容易触发
    // Cloudflare 限流（见 video_card.dart 里 _resolved 的注释）—— 那条源不做预览。
    return javSiteFor(settings?.homeBaseUrl ?? '') == null;
  }

  Map<String, String> _headersFor(String id, VideoSource source) {
    final settings = ref.read(settingsProvider).valueOrNull;
    // 解析层给了请求头就用它（AV 源必须带自己的 Referer），否则按 hanime1 的惯例拼 ——
    // 与播放页 `video_player_panel.dart` 里那段保持同一套判断。
    return source.headers ??
        {
          'User-Agent': Han1meApi.userAgent,
          'Referer': '${settings?.resolvedBaseUrl ?? ''}/watch?v=$id',
        };
  }
}
