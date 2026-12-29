import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'video_detail_immersive.dart' show videoPagePlaying;
import '../../core/loading_indicators.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player/video_player.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../../app/app_theme.dart';
import '../../core/configured_media_kit_video_player.dart';
import '../../core/developer_mode.dart';
import '../../core/local_media_proxy.dart';
import '../../core/platform_paths.dart';
import '../../core/platform_service.dart';
import '../../core/playback_hotkey_target.dart';
import '../../core/screen_awake.dart';
import '../../core/app_logger.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../core/route_observer.dart';
import '../../core/settings.dart';
import '../../core/video_quality.dart';
import '../../core/video_player_shutdown.dart';
import '../../core/window_chrome.dart';
import 'floating_player.dart';
import 'play_window.dart';
import '../../data/local/keyframe_repository.dart';
import '../../data/local/watch_repository.dart';
import '../../data/han1me_repository.dart';
import '../../data/remote/han1me_api.dart';
import '../../data/remote/han1me_http_client.dart';
import '../../data/remote/windows_connection_factory.dart';
import '../../domain/models/video.dart';
import '../settings/settings_controller.dart';
import '../shared/app_image_cache.dart';
import '../shared/app_toast.dart';
import '../shared/press_scale.dart';
import 'video_page.dart' show nextEpisode;
import 'video_player_controls.dart';
import 'video_player_surface.dart';
import 'video_controller.dart';
import '../../core/app_dialog.dart';

class VideoPlayerPanel extends ConsumerStatefulWidget {
  const VideoPlayerPanel({
    super.key,
    required this.video,
    required this.onBack,
    this.onHome,
    this.onPrevious,
    this.onNext,
    this.onEpisodeSelected,
    this.onPlayingChanged,
    this.hideTopBar = false,
  });
  final VideoDetail video;
  final VoidCallback onBack;
  final VoidCallback? onHome;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final ValueChanged<VideoCard>? onEpisodeSelected;
  final ValueChanged<bool>? onPlayingChanged;

  /// 隐藏播放器自带的顶部条（独立播放窗口用，见 [VideoPlayerSurface.hideTopBar]）。
  final bool hideTopBar;

  @override
  ConsumerState<VideoPlayerPanel> createState() => _VideoPlayerPanelState();
}

/// [_qualityOf] 转发到 core 的实现：选源与菜单排序必须用同一套数字解析，
/// 各写一份必然漂移。
int? _qualityOf(String? label) => qualityNumberOf(label);

/// 播放器读取会话 Cookie 时使用的候选地址。
///
/// 独立第三方媒体 CDN（如 `vdownload.hembed.com` / `*.rsc.cdn77.org`）只靠
/// 签名参数与 Referer 鉴权，不应查询 WebView2，更不能把主站登录 Cookie 跨站发给它。
/// 仅当片源与详情页同属主站域名族时才一并查询详情页 Cookie。
List<String> playerCookieUrls({
  required String sourceUrl,
  required String watchUrl,
  required bool getchuTrailer,
}) {
  if (!Han1meHttpClient.shouldQueryWebViewCookies(sourceUrl)) {
    return const [];
  }
  final sourceHost = Uri.tryParse(sourceUrl)?.host.toLowerCase() ?? '';
  final watchHost = Uri.tryParse(watchUrl)?.host.toLowerCase() ?? '';
  final isSameSite =
      sourceHost == watchHost ||
      (WindowsConnectionFactory.hanimeHosts.any(
            (mirror) => sourceHost == mirror || sourceHost.endsWith('.$mirror'),
          ) &&
          WindowsConnectionFactory.hanimeHosts.any(
            (mirror) => watchHost == mirror || watchHost.endsWith('.$mirror'),
          ));
  return [
    sourceUrl,
    if (!getchuTrailer && isSameSite && watchUrl.isNotEmpty && watchUrl != sourceUrl)
      watchUrl,
  ];
}

/// 挑选要加载的片源，抽成纯函数以便单测（见 test/source_sync_test.dart）。
///
/// 返回 null 表示「此刻不该加载」，调用方应当什么都不做、等设置就绪后重试。
///
/// 之所以要能返回 null：[settingsProvider] 的 `build()` 里要做一次网络地址探测，
/// 进播放页时它往往还是 `AsyncLoading`（`valueOrNull` 为 null）。如果这时拿
/// fallback（以前是 `?? 720`）先加载一遍，等设置就绪后 `ref.listen` 会再触发一次
/// 同步，解析出用户真正的偏好（比如 1080）——与已加载的画质不同，于是播放器整个
/// 重建。用户看到的就是「加载出来、过几秒画面又重来一遍」，只要偏好 ≠ 720 就每次
/// 必现。所以设置**未就绪且未出错**时必须什么都不做。
///
/// [preferredQuality] 为 null 且 [settingsHasError] 为 true 时用 720 兜底，
/// 避免设置读失败后播放器永远停在加载态。
VideoSource? pickSourceToLoad({
  required List<VideoSource> sources,
  required int? preferredQuality,
  required bool settingsHasError,
  String? selectedQuality,
  String? loadedQuality,
}) {
  if (sources.isEmpty) return null;
  if (preferredQuality == null && !settingsHasError) return null;
  final quality = _qualityOf(selectedQuality) ?? preferredQuality ?? 720;
  int distance(VideoSource source) =>
      ((_qualityOf(source.quality) ?? 720) - quality).abs();
  final source = sources.reduce(
    (best, item) => distance(item) < distance(best) ? item : best,
  );
  return source.quality == loadedQuality ? null : source;
}

class _VideoPlayerPanelState extends ConsumerState<VideoPlayerPanel>
    with RouteAware, WidgetsBindingObserver {
  static const _watchThresholdMs = 5000;

  /// 播放器初始化的硬上限：超过就当作播放失败（见 `_load` 里的说明）。
  /// 正常片源首帧只要 1~4 秒，即使算上代理与慢速站点也远没到这个量级，
  /// 所以不会误伤；它只用来兜住「内核彻底卡住」这种永远转圈的情况。
  static const _initializeTimeout = Duration(seconds: 20);
  final ValueNotifier<VideoPlayerController?> _controllerNotifier =
      ValueNotifier(null);
  final ValueNotifier<String?> _qualityNotifier = ValueNotifier(null);
  String? _selectedQuality;
  String? _loadedQuality;
  Object? _loadError;
  var _loadVersion = 0;
  bool _restored = false;
  bool _fullscreenOpen = false;
  bool _disposed = false;
  bool _notifiersDisposed = false;
  bool _routeSubscribed = false;

  /// 「视频输出卡死」的兜底重载次数（避免反复重载）。
  var _stallRecoveries = 0;
  VideoPlayerController? _pendingDispose;
  /// 正在销毁的 controller → 它的销毁 Future。
  ///
  /// 存 Future 而不只是 Set：同一个 controller 被重复要求销毁时（切清晰度时，
  /// `_changeQuality` 与 `videoParams` 变化会接连触发 `_load`），第二次必须
  /// **等第一次真正完成**再返回。
  ///
  /// 原来存 Set + 重复时立即返回，等于「上一个还在销毁就建新的」—— 而 `_load`，
  /// 的注释写明那会让两个渲染表面同时存在，旧的销毁时把共用的 EGL display 一起，
  /// 释放掉，把新实例的渲染上下文搞死：画面永久转圈、声音照旧。
  final _disposing = <VideoPlayerController, Future<void>>{};
  final _pendingInitialize = <VideoPlayerController, Future<void>>{};
  /// 播放中每 15 秒落一次进度；暂停和退出时强制写入，不等待间隔。
  static const _progressSaveInterval = Duration(seconds: 15);
  DateTime _lastSaved = DateTime.fromMillisecondsSinceEpoch(0);
  var _autoNextTriggered = false;
  var _autoNextCancelled = false;
  int? _autoNextCountdown;
  Timer? _autoNextTimer;
  String? _prefetchedNextId;
  bool? _wasPlaying;

  /// 正在监听播放状态的那个 controller（见 [_handleControllerChanged]）。
  VideoPlayerController? _playingStateOwner;
  Duration _watched = Duration.zero;
  DateTime? _lastWatchedAt;
  late final WatchController _watchController;

  /// 无痕播放是否开启。
  ///
  /// [_recordWatch] 会在 dispose 里跑，那时 `ref` 已经不可用。
  /// （`Bad state: Cannot use "ref" after the widget was disposed.`）
  /// 所以这个值必须在 build 里用 `ref.watch` 同步到字段上，
  /// 不能在 [_recordWatch] 里现读。
  bool _incognitoPlayback = false;

  bool _holdingScreenAwake = false;

  /// 音量持久化的防抖：连续调整（滚轮/拖动）时不要在每一步都写盘。
  double? _lastPersistedVolume;
  Timer? _volumeSaveTimer;
  bool _firstFrameReady = false;
  Timer? _firstFrameFallbackTimer;

  void _registerHotkeys() {
    PlaybackHotkeyTarget.register(
      owner: this,
      togglePlay: _togglePlay,
      previousEpisode: widget.onPrevious,
      nextEpisode: widget.onNext,
    );
  }

  void _setScreenAwake(bool active) {
    if (_holdingScreenAwake == active) return;
    _holdingScreenAwake = active;
    if (active) {
      ScreenAwake.instance.acquire();
    } else {
      ScreenAwake.instance.release();
    }
  }

  @override
  void initState() {
    super.initState();
    videoPagePlaying.value = true;
    _watchController = ref.read(watchProvider.notifier);
    WidgetsBinding.instance.addObserver(this);
    _controllerNotifier.addListener(_handleControllerChanged);
    // 全局热键作用在"当前播放页"上，所以由页面自己登记 / 注销回调。
    _registerHotkeys();
    ConfiguredMediaKitVideoPlayer.onVideoOutputStalled =
        _recoverFromStalledOutput;
    scheduleMicrotask(() {
      if (mounted) _syncSource();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _controllerNotifier.value;
    if (controller == null ||
        !controller.value.isInitialized ||
        !controller.value.isPlaying) {
      return;
    }
    final settings = ref.read(settingsProvider).valueOrNull;
    if (settings?.autoPictureInPicture == true) {
      if (state == AppLifecycleState.inactive) {
        unawaited(_tryEnterPictureInPicture(controller));
      } else if (state == AppLifecycleState.paused) {
        unawaited(_pauseIfNotPip(controller));
      } else if (state == AppLifecycleState.resumed) {
        if (identical(VideoPlayerShutdown.pipActive, controller)) {
          VideoPlayerShutdown.pipActive = null;
        }
      }
      return;
    }
    if (state == AppLifecycleState.paused) unawaited(controller.pause());
  }

  Future<void> _tryEnterPictureInPicture(
    VideoPlayerController controller,
  ) async {
    if (Platform.isWindows) {
      if (!floatingMiniMode.value) {
        await enterMiniWindow(independent: widget.hideTopBar);
      }
      return;
    }
    var entered = false;
    try {
      entered = await PlatformService.enterPictureInPicture();
    } catch (_) {}
    if (entered) VideoPlayerShutdown.pipActive = controller;
  }

  Future<void> _pauseIfNotPip(VideoPlayerController controller) async {
    if (identical(VideoPlayerShutdown.pipActive, controller)) return;
    try {
      await controller.pause();
    } catch (_) {}
  }

  /// 全局热键 Ctrl+Alt+Space：播放页未获得焦点时也要能暂停 / 继续。
  void _togglePlay() {
    final controller = _controllerNotifier.value;
    if (controller == null || !controller.value.isInitialized) return;
    if (controller.value.isPlaying) {
      unawaited(controller.pause());
    } else {
      unawaited(controller.play());
    }
  }

  void _handleControllerChanged() {
    // 播放 / 暂停发生在 controller 自己身上（它是个 ValueNotifier），
    // `_controllerNotifier` 只在「换了一个 controller 实例」时通知。
    // 所以这里跟住当前实例，把它的播放状态转给窗口级的画中画按钮。
    final controller = _controllerNotifier.value;
    if (!identical(_playingStateOwner, controller)) {
      _playingStateOwner?.removeListener(_syncPlayingState);
      _playingStateOwner = controller;
      controller?.addListener(_syncPlayingState);
    }
    _syncPlayingState();
    // 全屏切集后无缝恢复全屏（无需在窗口态闪回再手动按 F11）。
    if (controller != null &&
        controller.value.isInitialized &&
        !_fullscreenOpen &&
        pendingFullscreenId.value == widget.video.id) {
      pendingFullscreenId.value = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_fullscreenOpen) unawaited(_fullscreen());
      });
    }
    if (mounted && !_disposed) setState(() {});
  }

  void _syncPlayingState() {
    final controller = _controllerNotifier.value;
    final playing =
        controller != null &&
        controller.value.isInitialized &&
        controller.value.isPlaying;
    PlaybackHotkeyTarget.isPlaying.value = playing;
    _setScreenAwake(playing);
    // 原地切清晰度（switchSource）失败时内核通过 controller.value.hasError 上报，
    // 同步转入 _loadError 展示错误恢复与换画质入口，避免界面永久卡死转圈。
    if (controller != null &&
        controller.value.hasError &&
        _loadError == null &&
        mounted &&
        !_disposed) {
      setState(() {
        _loadError = StateError(
          controller.value.errorDescription ?? '视频流加载失败',
        );
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_routeSubscribed) return;
    final route = ModalRoute.of(context);
    if (route is PageRoute<dynamic>) {
      _routeSubscribed = true;
      routeObserver.subscribe(this, route);
    }
  }

  @override
  void didPushNext() {
    if (_fullscreenOpen) return;
    _recordWatch();
    unawaited(_pausePlayback());
  }

  Future<void> _pausePlayback() async {
    final controller = _controllerNotifier.value;
    if (controller == null ||
        !controller.value.isInitialized ||
        !controller.value.isPlaying) {
      return;
    }
    try {
      await controller.pause();
    } catch (_) {}
  }

  @override
  void didUpdateWidget(VideoPlayerPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onPrevious != widget.onPrevious ||
        oldWidget.onNext != widget.onNext) {
      _registerHotkeys();
    }
    if (oldWidget.video.id != widget.video.id ||
        !_sameSources(oldWidget.video.sources, widget.video.sources)) {
      _loadedQuality = null;
      if (oldWidget.video.id != widget.video.id) {
        _qualityResume = null;
        _saveLastPosition(oldWidget.video);
        _recordWatch(oldWidget.video);
        _lastSaved = DateTime.fromMillisecondsSinceEpoch(0);
        _restored = false;
        _autoNextTriggered = false;
        _autoNextCancelled = false;
        _prefetchedNextId = null;
        _cancelAutoNextTimer();
        _watched = Duration.zero;
        _lastWatchedAt = null;
      }
      _syncSource();
    }
  }

  void _syncSource() {
    if (_fullscreenOpen) return;
    if (widget.video.sources.isEmpty) {
      unawaited(_clearSource());
      return;
    }
    // 选源逻辑见 [pickSourceToLoad]（含「设置未就绪时不得先加载一遍」的原因）。
    final settingsState = ref.read(settingsProvider);
    final source = pickSourceToLoad(
      sources: widget.video.sources,
      preferredQuality: settingsState.valueOrNull?.preferredQuality,
      settingsHasError: settingsState.hasError,
      selectedQuality: _selectedQuality,
      loadedQuality: _loadedQuality,
    );
    if (source != null) _load(source);
  }

  bool _sameSources(List<VideoSource> left, List<VideoSource> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index].quality != right[index].quality ||
          left[index].url != right[index].url ||
          left[index].type != right[index].type) {
        return false;
      }
    }
    return true;
  }

  Future<void> _clearSource() async {
    _qualityResume = null;
    _loadVersion++;
    final controller = _controllerNotifier.value;
    _controllerNotifier.value = null;
    _qualityNotifier.value = null;
    _loadedQuality = null;
    if (mounted) setState(() => _loadError = const _NoVideoSource());
    if (controller != null) await _queueDisposal(controller);
  }

  ({String videoId, Duration position, bool playing})? _qualityResume;

  Future<void> _changeQuality(VideoSource source) async {
    final activeController = _controllerNotifier.value;
    final current = activeController?.value;
    final videoId = widget.video.id;
    final pending = _qualityResume;
    final resume = pending?.videoId == videoId
        ? pending
        : current?.isInitialized == true
            ? (videoId: videoId, position: current!.position, playing: current.isPlaying)
            : null;
    _qualityResume = resume;
    _selectedQuality = source.quality;
    // 优先在现有播放器实例上原地切换清晰度：复用渲染上下文与着色器链，不闪黑也不重编 Anime4K。
    if (activeController != null &&
        current?.isInitialized == true &&
        !developerMode.value &&
        !isLocalFilePath(source.url)) {
      final settings = await ref.read(settingsProvider.future);
      if (!mounted || widget.video.id != videoId) return;
      final headers = await _buildSourceHeaders(source, settings);
      if (!mounted || widget.video.id != videoId) return;
      final switched = await ConfiguredMediaKitVideoPlayer.switchSource(
        activeController,
        uri: source.url,
        headers: headers,
        startAt: resume?.position,
        play: resume?.playing ?? false,
      );
      if (switched && mounted && widget.video.id == videoId) {
        _loadedQuality = source.quality;
        _qualityNotifier.value = source.quality;
        _qualityResume = null;
        setState(() => _loadError = null);
        return;
      }
    }
    final load = _load(source, startAt: resume?.position, resumePlaying: resume?.playing ?? false);
    final version = _loadVersion;
    try {
      await load;
    } finally {
      if (version == _loadVersion) _qualityResume = null;
    }
  }

  /// 构造片源所需的 HTTP 请求头（含 Referer 与同站会话 Cookie）。
  Future<Map<String, String>> _buildSourceHeaders(
    VideoSource source,
    AppSettings settings,
  ) async {
    final getchuTrailer = widget.video.id.startsWith('getchu-');
    final httpHeaders = <String, String>{
      ...?source.headers,
      if (source.headers == null) 'User-Agent': Han1meApi.userAgent,
      if (source.headers == null)
        'Referer': getchuTrailer
            ? 'https://www.getchu.com/'
            : '${settings.resolvedBaseUrl}/watch?v=${widget.video.id}',
      if (getchuTrailer && source.headers == null)
        'Cookie': 'getchu_adalt_flag=getchu.com; gc=gc',
    };
    if (!isLocalFilePath(source.url) && !httpHeaders.containsKey('Cookie')) {
      final cookieUrls = playerCookieUrls(
        sourceUrl: source.url,
        watchUrl: '${settings.resolvedBaseUrl}/watch?v=${widget.video.id}',
        getchuTrailer: getchuTrailer,
      );
      if (cookieUrls.isNotEmpty) {
        final cookie = await ref
            .read(han1meHttpClientProvider)
            .webViewCookiesFor(cookieUrls);
        if (cookie.isNotEmpty) httpHeaders['Cookie'] = cookie;
      }
    }
    return httpHeaders;
  }

  Future<void> _changeSuperResolution(SuperResolutionMode mode) async {
    final settings = await ref.read(settingsProvider.future);
    if (!mounted) return;
    final active = _controllerNotifier.value;
    final saved = settings.superResolutionMode == mode;
    if (saved && (active == null ||
        ConfiguredMediaKitVideoPlayer.effectiveSuperResolutionMode(active).value == mode)) return;
    final source = widget.video.sources
        .where((source) => source.quality == _loadedQuality)
        .firstOrNull;
    // 上次下发失败时允许重试同一档，保留原有偏好。
    if (!saved) {
      await ref.read(settingsProvider.notifier).saveChanges(
        (current) => current.copyWith(superResolutionMode: mode),
      );
    }
    if (!mounted || ref.read(settingsProvider).valueOrNull?.superResolutionMode != mode) return;
    // 就地切换，不重建播放器。
    //
    // 之前是「改设置 + 重建播放器」，会让新实例的着色器链编译与渲染尺寸调整挤在同一瞬间，
    // 实测会把 mpv 的渲染上下文搞坏：画面永久转圈、声音照旧、界面看上去卡死；
    // 而且重建过程本身也必然先转一次圈。
    if (await ConfiguredMediaKitVideoPlayer.applySuperResolutionMode(mode)) {
      return;
    }
    if (!mounted || source == null || !widget.video.sources.contains(source)) return;
    final current = _controllerNotifier.value;
    final position = current?.value.isInitialized == true
        ? current!.value.position
        : null;
    final wasPlaying =
        current?.value.isInitialized == true && current!.value.isPlaying;
    await _load(source, startAt: position, resumePlaying: wasPlaying);
  }

  /// 视频输出卡死的兜底：重载当前片源（最多两次）。
  ///
  /// mpv 的渲染上下文一旦被搞坏就不会自己恢复，只能重建播放器；这里把它控制在
  /// 「转几秒圈就恢复」，而不是让用户去杀进程。只靠界面层重载，不碰平台层的状态。
  void _recoverFromStalledOutput() {
    if (!mounted || _disposed || _stallRecoveries >= 2) return;
    final controller = _controllerNotifier.value;
    final source = widget.video.sources
        .where((source) => source.quality == _loadedQuality)
        .firstOrNull;
    if (controller == null || source == null) return;
    _stallRecoveries++;
    final position = controller.value.isInitialized
        ? controller.value.position
        : null;
    unawaited(_load(source, startAt: position, resumePlaying: true));
  }

  Future<void> _load(
    VideoSource source, {
    Duration? startAt,
    bool resumePlaying = false,
  }) async {
    final version = ++_loadVersion;
    // 诊断：全屏下切清晰度时「有加载圈、底部控制条不显示」，说明
    // `_controllerNotifier.value` 那个 controller 的 `isInitialized` 一直是 false。
    // 这组日志用来定位它到底卡在哪一步（等销毁 / initialize / version 过期）。
    AppLogger.instance.info(
      '[load#$version] 开始 quality=${source.quality} fullscreen=$_fullscreenOpen '
      'previous=${_controllerNotifier.value == null ? 'null' : '有'}',
      tag: 'player',
    );
    final previous = _controllerNotifier.value;
    _controllerNotifier.value = null;
    _qualityNotifier.value = null;
    _loadedQuality = null;
    _firstFrameFallbackTimer?.cancel();
    _firstFrameFallbackTimer = null;
    _firstFrameReady = false;
    if (mounted) setState(() {});
    // 开发者模式：只把播放页/播放窗口搭起来，不创建播放器、不初始化、
    // 不打开片源（不触发网络请求与解码器）。界面由 `_buildPlayer` 画纯色占位。
    // 上面已经把 `_controllerNotifier` 清空，旧控制器必须照样排进销毁队列：
    // 播放中切到开发者模式时若直接 return，那个播放器会一直被 track 着，
    // 既不暂停也不释放。
    if (developerMode.value) {
      if (previous != null) {
        await _queueDisposal(
          previous,
        ).timeout(const Duration(seconds: 5), onTimeout: () {});
      }
      return;
    }
    if (previous != null) {
      if (previous.value.isInitialized && previous.value.isPlaying) {
        unawaited(previous.pause().catchError((_) {}));
      }
      // 必须等旧的播放器真的销毁完再建新的。
      //
      // 两个播放器同时存在时，底层会同时存在两个渲染表面（ANGLE 表面管理器），
      // 旧的那个销毁时可能把共用的 EGL display 一起释放掉，把新实例的渲染上下文搞死：
      // 表现就是画面永久转圈、声音照旧。串行之后这个重叠窗口就没了。
      // 每个释放步骤在 _disposeController 内单独限时。
      await _queueDisposal(previous);
      AppLogger.instance.info('[load#$version] 旧播放器已销毁', tag: 'player');
    } else if (_disposing.isNotEmpty) {
      // 连续换源时，前一次加载已摘下旧控制器，但其原生表面可能还在销毁。
      await Future.wait(_disposing.values.toList());
    }
    if (!mounted || version != _loadVersion) {
      AppLogger.instance.info(
        '[load#$version] 销毁后被丢弃 mounted=$mounted version过期=${version != _loadVersion}',
        tag: 'player',
      );
      return;
    }
    final settings = await ref.read(settingsProvider.future);
    if (!mounted || version != _loadVersion) return;
    final localSource = isLocalFilePath(source.url);
    final httpHeaders = localSource
        ? const <String, String>{}
        : await _buildSourceHeaders(source, settings);
    if (!mounted || version != _loadVersion) return;
    // 在初始化前提前计算续播起点，交给 mpv `start` 属性一步拉流直达，免去首帧后再二次 seek。
    // 冷启动或独立窗口下若 watchProvider 尚未完成读盘，短等 100ms 优先拿到续播位置。
    Duration? initialStart = startAt;
    if (initialStart == null && !_restored && settings.resumePlayback) {
      var watch = ref.read(watchProvider).valueOrNull;
      if (watch == null) {
        try {
          watch = await ref
              .read(watchProvider.future)
              .timeout(AppMotion.quick);
        } catch (_) {
          watch = ref.read(watchProvider).valueOrNull;
        }
        if (!mounted || version != _loadVersion) return;
      }
      final item = watch?.continueItems
          .where((item) => item.videoCode == widget.video.id)
          .firstOrNull;
      if (item != null &&
          item.positionMs > 0 &&
          item.positionMs < item.durationMs - 3000) {
        initialStart = Duration(milliseconds: item.positionMs);
      }
    }
    final resolvedUri = localSource ? localPathOf(source.url) : source.url;
    final pendingStartKey = localSource
        ? Uri.file(File(resolvedUri).absolute.path).toString()
        : resolvedUri;
    ConfiguredMediaKitVideoPlayer.setPendingStartPosition(
      pendingStartKey,
      initialStart,
    );
    final sourceHost = localSource ? 'local-file' : (Uri.tryParse(source.url)?.host ?? '');
    AppLogger.instance.info(
      '[load#$version] 播放请求 host=$sourceHost headers=${httpHeaders.keys.toList()..sort()} withAuth=${httpHeaders.containsKey('Cookie')}',
      tag: 'player',
    );
    final controller = localSource
        ? VideoPlayerController.file(File(resolvedUri))
        : VideoPlayerController.networkUrl(
            Uri.parse(source.url),
            httpHeaders: httpHeaders,
          );
    _loadedQuality = source.quality;
    _qualityNotifier.value = source.quality;
    _wasPlaying = null;
    VideoPlayerShutdown.track(controller, saveOnExit: () {
      if (_disposed || !identical(_controllerNotifier.value, controller)) return;
      _saveLastPosition(widget.video);
      _recordWatch();
    });
    setState(() {
      _controllerNotifier.value = controller;
      _loadError = null;
    });
    try {
      AppLogger.instance.info('[load#$version] 即将 initialize', tag: 'player');
      final initializing = controller.initialize();
      _pendingInitialize[controller] = initializing;
      // 初始化必须有上限：内核若卡在打开阶段（片源拉不动、mpv 渲染上下文起不来），
      // `initialize()` 既不返回也不抛错，`_load` 就会一直 await —— 界面永远停在转圈、
      // 连「播放失败 + 重试」都出不来（用户报的「一直转圈，最后也不报错」）。
      // 超时后按加载失败处理，交给已有的错误分支显示可重试的提示。
      await initializing.timeout(
        _initializeTimeout,
        onTimeout: () => throw TimeoutException(
          'player initialization timed out: ${source.url}',
          _initializeTimeout,
        ),
      );
      _pendingInitialize.remove(controller);
      AppLogger.instance.info(
        '[load#$version] initialize 完成 isInitialized=${controller.value.isInitialized}',
        tag: 'player',
      );
      if (!mounted ||
          version != _loadVersion ||
          !identical(controller, _controllerNotifier.value)) {
        AppLogger.instance.info(
          '[load#$version] initialize 后被丢弃：mounted=$mounted '
          'version过期=${version != _loadVersion} '
          '已不是当前controller=${!identical(controller, _controllerNotifier.value)}',
          tag: 'player',
        );
        unawaited(_queueDisposal(controller));
        return;
      }
      if (mounted && version == _loadVersion) {
        _watchFirstFrame(controller, version);
        setState(() {});
      }
      // `setState` 只重建主页面那一侧；全屏的 `_FullscreenPlayer` 是独立路由，
      // 碰不到它。而 surface 的外层 builder 只监听「controller 引用」——
      // `isInitialized` 是在 initialize() 完成后才变的，引用却早在 initialize
      // **之前**就塞进 notifier 了（见上面 `_controllerNotifier.value = controller`
      // 与 `controller.initialize()` 的先后）。于是全屏那次重建定在了「还没初始化」
      // 的状态，之后没人再通知它 —— 表现就是「一直转圈、底部控制条不显示、声音照旧」。
      //
      // 非全屏看不出来：主页面的 setState 连带把这个 surface 一起刷新了。
      // 这里补一次 notifier 通知，让全屏那一侧也重建。
      if (mounted &&
          version == _loadVersion &&
          identical(controller, _controllerNotifier.value)) {
        // ValueNotifier 只在「值变了」时通知，所以先置 null 再置回同一个实例，
        // 强制发一次通知（`notifyListeners` 是 protected，不能直接调）。
        _controllerNotifier.value = null;
        _controllerNotifier.value = controller;
      }
      await _applyPlaybackPreferences(
        controller,
        version,
        startAt,
        resumePlaying: resumePlaying,
      );
      if (!mounted ||
          version != _loadVersion ||
          !identical(controller, _controllerNotifier.value)) {
        return;
      }
      // 音量和倍速初始化也会通知监听器，恢复完位置再允许写入进度。
      controller.addListener(_saveProgress);
      _saveProgress(controller);
      _qualityResume = null;
      AppLogger.instance.info('[load#$version] 全部完成，交给界面', tag: 'player');
    } catch (error) {
      _pendingInitialize.remove(controller);
      AppLogger.instance.info('[load#$version] 抛错：$error', tag: 'player');
      unawaited(_queueDisposal(controller));
      if (identical(controller, _controllerNotifier.value)) {
        _controllerNotifier.value = null;
        _qualityNotifier.value = null;
      }
      if (mounted && version == _loadVersion) {
        // 播放器拿的是缓存的旧地址；真正的原因是详情刷新被 Cloudflare 拦了。
        // 把那个错误透出来，界面才能显示「完成验证」而不是只让反复重试。
        final detailError = ref.read(videoDetailProvider(widget.video.id)).error;
        setState(() {
          _loadedQuality = null;
          _loadError = detailError is CloudflareChallengeException
              ? detailError
              : error;
        });
      }
    }
  }

  Future<void> _disposeController(VideoPlayerController controller) async {
    try {
      controller.removeListener(_saveProgress);
    } catch (_) {}
    final pending = _pendingInitialize.remove(controller);
    if (pending != null) {
      // 等 initialize 结束再 dispose：直接 dispose 一个还在初始化的实例，
      // 底层的渲染表面会处于半建状态。
      try {
        await pending.timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
    try {
      if (controller.value.isInitialized && controller.value.isPlaying) {
        await controller.pause().timeout(const Duration(milliseconds: 500));
      }
    } catch (_) {}
    try {
      await controller.dispose().timeout(const Duration(seconds: 2));
    } catch (_) {}
    VideoPlayerShutdown.untrack(controller);
  }

  Future<void> _queueDisposal(VideoPlayerController controller) {
    // 已经在销毁：等那一次完成，而不是立刻返回（见 [_disposing] 的说明）。
    final inflight = _disposing[controller];
    if (inflight != null) return inflight;
    final future = _disposeController(controller).whenComplete(() {
      _disposing.remove(controller);
    });
    _disposing[controller] = future;
    return future;
  }

  Future<void> _applyPlaybackPreferences(
    VideoPlayerController controller,
    int version,
    Duration? startAt, {
    bool resumePlaying = false,
  }) async {
    try {
      final settings = await ref.read(settingsProvider.future);
      if (!mounted ||
          version != _loadVersion ||
          controller != _controllerNotifier.value) {
        return;
      }
      // 跳过默认值对应的冗余 IPC 下发，仅并行下发偏离默认态的偏好。
      await Future.wait([
        if ((settings.defaultPlaybackSpeed - 1.0).abs() > 0.001)
          controller.setPlaybackSpeed(settings.defaultPlaybackSpeed),
        if (settings.loopPlayback) controller.setLooping(true),
        if ((settings.playbackVolume - 1.0).abs() > 0.001)
          controller.setVolume(settings.playbackVolume),
      ]);
      if (startAt != null) {
        if ((controller.value.position - startAt).abs() >
            const Duration(seconds: 3)) {
          await controller.seekTo(startAt);
        }
      } else if (!_restored && settings.resumePlayback) {
        final watch = await ref.read(watchProvider.future);
        if (!mounted ||
            version != _loadVersion ||
            controller != _controllerNotifier.value) {
          return;
        }
        final item = watch.continueItems
            .where((item) => item.videoCode == widget.video.id)
            .firstOrNull;
        if (item != null &&
            item.positionMs > 0 &&
            item.positionMs < item.durationMs - 3000) {
          final target = Duration(milliseconds: item.positionMs);
          if ((controller.value.position - target).abs() >
              const Duration(seconds: 3)) {
            await controller.seekTo(target);
          }
        }
      }
      _restored = true;
      if (resumePlaying || (startAt == null && settings.autoPlayOnOpen)) {
        await controller.play();
      }
    } catch (_) {}
  }

  /// 把音量写进设置（带防抖）。
  ///
  /// 音量调整的入口有四个（滑块 / 滚轮 / 快捷键 / 静音），它们都走
  /// `controller.setVolume` → 触发 controller 通知 → 进 [_saveProgress]，
  /// 所以在这里统一持久化就能覆盖全部入口，不用逐个改。
  ///
  /// 连续调整（按住滚轮、拖动滑块）会在几十毫秒内触发几十次通知，
  /// 不能每次都写 setting.json —— 攒 500ms 再写一次。
  void _persistVolumeIfChanged(double volume) {
    final clamped = volume.clamp(0.0, 1.0);
    if (_lastPersistedVolume != null &&
        (_lastPersistedVolume! - clamped).abs() < 0.001)
      return;
    _lastPersistedVolume = clamped;
    _volumeSaveTimer?.cancel();
    _volumeSaveTimer = Timer(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      final current = ref.read(settingsProvider).valueOrNull;
      if (current == null || (current.playbackVolume - clamped).abs() < 0.001)
        return;
      ref
          .read(settingsProvider.notifier)
          .saveChanges((s) => s.copyWith(playbackVolume: clamped));
    });
  }

  void _saveProgress([VideoPlayerController? triggering]) {
    if (_disposed) return;
    final controller = triggering ?? _controllerNotifier.value;
    if (!identical(controller, _controllerNotifier.value)) return;
    final value = controller?.value;
    if (controller == null || value == null || !value.isInitialized) {
      _lastWatchedAt = null;
      return;
    }
    _persistVolumeIfChanged(value.volume);
    final now = DateTime.now();
    final lastWatchedAt = _lastWatchedAt;
    if (value.isPlaying && lastWatchedAt != null) {
      _watched += now.difference(lastWatchedAt);
    }
    _lastWatchedAt = value.isPlaying ? now : null;
    final wasPlaying = _wasPlaying;
    if (_wasPlaying != value.isPlaying) {
      _wasPlaying = value.isPlaying;
      if (value.isPlaying) {
        unawaited(VideoPlayerShutdown.pauseAllExcept(controller));
      }
      widget.onPlayingChanged?.call(value.isPlaying);
    }
    // 剩余不足 60 秒（或短片总长 <= 90 秒且进度达 70%）时再预取下一集，
    // 确保切集时详情缓存（5min）与本地代理预热（180s）均处于有效期内。
    if (value.isPlaying && value.duration > const Duration(seconds: 10)) {
      final remaining = value.duration - value.position;
      final ratio = value.position.inMilliseconds / value.duration.inMilliseconds;
      final shortClip = value.duration <= const Duration(seconds: 90);
      if (remaining <= const Duration(seconds: 60) ||
          (shortClip && ratio >= 0.7)) {
        _prefetchNextEpisodeIfNeeded();
      }
    }
    if (value.duration > Duration.zero && value.position >= value.duration) {
      if (ref.read(settingsProvider).valueOrNull?.loopPlayback == true) {
        unawaited(controller.seekTo(Duration.zero));
        if (!value.isPlaying) unawaited(controller.play());
        return;
      }
      if (!_autoNextTriggered &&
          !_autoNextCancelled &&
          ref.read(settingsProvider).valueOrNull?.autoPlayNext == true &&
          widget.onNext != null) {
        _startAutoNextCountdown();
        return;
      }
    }
    if (ref.read(settingsProvider).valueOrNull?.incognitoPlayback == true) {
      return;
    }
    final justStopped = wasPlaying == true && !value.isPlaying;
    if (!justStopped && now.difference(_lastSaved) < _progressSaveInterval) return;
    _lastSaved = now;
    _writeProgress(widget.video, value);
  }

  // 离页时 ref 已不可读，切集时 widget 已指向新一集。独立保存旧片的最后位置。
  void _saveLastPosition(VideoDetail video) {
    final value = _controllerNotifier.value?.value;
    if (_incognitoPlayback || value == null || !value.isInitialized) return;
    _writeProgress(video, value);
  }

  void _writeProgress(VideoDetail video, VideoPlayerValue value) {
    unawaited(_watchController.progress(
      id: video.id,
      title: video.title,
      coverUrl: video.coverUrl,
      positionMs: value.position.inMilliseconds,
      durationMs: value.duration.inMilliseconds,
    ).catchError((Object error) {
      AppLogger.instance.warning('保存播放进度失败: $error', tag: 'player');
    }));
  }

  void _recordWatch([VideoDetail? previous]) {
    final video = previous ?? widget.video;
    final watchedMs = _watched.inMilliseconds;
    if (watchedMs < _watchThresholdMs) return;
    _watched = Duration.zero;
    if (_incognitoPlayback) {
      return;
    }
    unawaited(
      _watchController
          .addTime(
            video.id,
            video.title,
            watchedMs,
            coverUrl: video.coverUrl,
          )
          .catchError((_) {}),
    );
  }

  void _cancelAutoNextTimer() {
    _autoNextTimer?.cancel();
    _autoNextTimer = null;
    if (_autoNextCountdown != null && mounted) {
      setState(() => _autoNextCountdown = null);
    } else {
      _autoNextCountdown = null;
    }
  }

  void _startAutoNextCountdown() {
    if (_autoNextTriggered || _autoNextCancelled || widget.onNext == null) {
      return;
    }
    _autoNextTriggered = true;
    _autoNextTimer?.cancel();
    setState(() => _autoNextCountdown = 5);
    _autoNextTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _autoNextCancelled) {
        timer.cancel();
        return;
      }
      final left = (_autoNextCountdown ?? 1) - 1;
      if (left <= 0) {
        timer.cancel();
        setState(() => _autoNextCountdown = null);
        widget.onNext?.call();
      } else {
        setState(() => _autoNextCountdown = left);
      }
    });
  }

  /// 静默预取下一集详情（写入 `videoDetailProvider` 5 分钟缓存）并预热首源，实现连播切集秒开。
  void _prefetchNextEpisodeIfNeeded() {
    if (developerMode.value || widget.onNext == null) return;
    final next = nextEpisode(widget.video);
    if (next == null || next.id.isEmpty || _prefetchedNextId == next.id) return;
    final settings = ref.read(settingsProvider).valueOrNull;
    if (settings == null) return;
    _prefetchedNextId = next.id;
    unawaited(
      ref
          .read(videoDetailProvider(next.id).future)
          .then((detail) {
            if (!mounted || detail.sources.isEmpty) return;
            final candidate = pickSourceToLoad(
              sources: detail.sources,
              preferredQuality: settings.preferredQuality,
              settingsHasError: true,
            );
            if (candidate == null ||
                !LocalMediaProxy.isProgressiveNetworkUrl(candidate.url)) {
              return;
            }
            final headers = <String, String>{
              ...?candidate.headers,
              if (candidate.headers == null) 'User-Agent': Han1meApi.userAgent,
              if (candidate.headers == null)
                'Referer': '${settings.resolvedBaseUrl}/watch?v=${detail.id}',
            };
            unawaited(
              LocalMediaProxy.instance.warmUp(candidate.url, headers: headers),
            );
          })
          .catchError((Object _) {}),
    );
  }

  void _cancelAutoNext() {
    _autoNextCancelled = true;
    _cancelAutoNextTimer();
  }

  Future<void> _quickAddKeyframe() async {
    final controller = _controllerNotifier.value;
    if (controller == null || !controller.value.isInitialized || !mounted) {
      return;
    }
    final l10n = AppLocalizations.of(context)!;
    final position = controller.value.position.inMilliseconds;
    final added = await ref
        .read(keyframesProvider(widget.video.id).notifier)
        .add(position, title: widget.video.title);
    if (!mounted) return;
    showAppToast(
      context,
      added ? l10n.keyframeAdded : l10n.keyframeTooClose,
      icon: added ? Symbols.bookmark_added_rounded : Symbols.info_rounded,
    );
  }

  Future<void> _openSeparateWindow() async {
    final controller = _controllerNotifier.value;
    _saveLastPosition(widget.video);
    if (controller != null &&
        controller.value.isInitialized &&
        controller.value.isPlaying) {
      unawaited(controller.pause().catchError((_) {}));
    }
    final ok = await launchPlayWindow(widget.video.id);
    if (!ok && mounted) {
      final isEn = Localizations.localeOf(context).languageCode == 'en';
      showAppToast(
        context,
        isEn ? 'Could not launch separate player window' : '无法启动独立播放窗口',
        icon: Symbols.error_rounded,
      );
    }
  }

  /// 播放失败恢复面板：说清具体原因，并给出重试 / 换画质 / Cloudflare 过验 / 网络设置等动作。
  Widget _buildErrorRecovery(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    final error = _loadError;
    final noSource = error is _NoVideoSource;
    final title = noSource
        ? l10n.videoSourceUnavailable
        : l10n.videoPlaybackFailed;
    final reason = noSource
        ? null
        : error is TimeoutException
        ? (isEn
              ? 'Timed out opening stream. Try another quality or check proxy.'
              : '片源连接超时，请尝试重试、切换清晰度或检查网络设置。')
        : error is CloudflareChallengeException
        ? (isEn
              ? 'Blocked by Cloudflare security check.'
              : '被 Cloudflare 安全验证拦截，请先完成验证。')
        : '$error';
    final alternateSources = widget.video.sources
        .where((s) => s.quality != _loadedQuality)
        .toList(growable: false);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Symbols.error_rounded,
              size: 36,
              color: Colors.white70,
            ),
            const SizedBox(height: 10),
            Text(
              title,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
              textAlign: TextAlign.center,
            ),
            if (reason != null && reason.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                reason,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white60, fontSize: 12),
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                if (!noSource)
                  PressScale(
                    child: FilledButton.icon(
                      onPressed: () {
                        ref.invalidate(videoDetailProvider(widget.video.id));
                        _syncSource();
                      },
                      icon: const Icon(Symbols.refresh_rounded, size: 18),
                      label: Text(l10n.retry),
                    ),
                  ),
                if (alternateSources.isNotEmpty)
                  PressScale(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: BorderSide(
                          color: Colors.white.withValues(alpha: .35),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: AppRadius.all(AppRadius.md),
                        ),
                      ),
                      onPressed: () => unawaited(
                        _changeQuality(alternateSources.first),
                      ),
                      icon: const Icon(Symbols.high_quality_rounded, size: 18),
                      label: Text(
                        isEn
                            ? 'Switch (${alternateSources.first.quality})'
                            : '切换 ${alternateSources.first.quality}',
                      ),
                    ),
                  ),
                if (error case CloudflareChallengeException(
                  blocked: false,
                  :final url,
                ))
                  PressScale(
                    child: FilledButton.tonalIcon(
                      onPressed: () async {
                        if (await context.push<bool>(
                              '/cloudflare',
                              extra: url,
                            ) ==
                            true) {
                          ref.invalidate(videoDetailProvider(widget.video.id));
                          _syncSource();
                        }
                      },
                      icon: const Icon(Symbols.verified_user_rounded, size: 18),
                      label: Text(l10n.completeCloudflareVerification),
                    ),
                  ),
                if (!isPlayWindowProcess)
                  PressScale(
                    child: TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white70,
                      ),
                      onPressed: () => context.go('/settings?pane=network'),
                      icon: const Icon(Symbols.settings_ethernet_rounded, size: 16),
                      label: Text(l10n.networkSettings),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showKeyframesSheet() async {
    if (!mounted) return;
    await showAppSheet<void>(
      context: context,
      builder: (sheetContext) {
        final sheetHeight = (MediaQuery.sizeOf(sheetContext).height * 0.52)
            .clamp(240.0, 420.0);
        return SizedBox(
          height: sheetHeight,
          child: VideoKeyframeDrawer(
            video: widget.video,
            controller: _controllerNotifier,
          ),
        );
      },
    );
  }

  Future<void> _fullscreen() async {
    final controller = _controllerNotifier.value;
    if (controller == null || _fullscreenOpen) return;
    // 必须 setState：`_buildPlayer` 靠这个标志决定要不要 build surface，
    // 改了不同步界面的话主页面的 surface 还在抢区域。
    setState(() => _fullscreenOpen = true);
    var switchingEpisodeInFullscreen = false;
    try {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      if (mounted) {
        await Navigator.of(context).push(
          PageRouteBuilder<void>(
            transitionDuration: motionDuration(context, AppMotion.page),
            reverseTransitionDuration: motionDuration(context, AppMotion.dialog),
            pageBuilder: (context, animation, secondary) => _FullscreenPlayer(
              independent: widget.hideTopBar,
              controller: _controllerNotifier,
              quality: _qualityNotifier,
              video: widget.video,
              onQualitySelected: _changeQuality,
              onSuperResolutionSelected: _changeSuperResolution,
              onEpisodeSelected: widget.onEpisodeSelected == null
                  ? null
                  : (episode) {
                      switchingEpisodeInFullscreen = true;
                      pendingFullscreenId.value = episode.id;
                      Navigator.of(context).pop();
                      widget.onEpisodeSelected!(episode);
                    },
              onPrevious: widget.onPrevious == null
                  ? null
                  : () {
                      final episodes = widget.video.playlist;
                      final idx = episodes.indexWhere(
                        (e) => e.id == widget.video.id,
                      );
                      if (idx > 0) {
                        switchingEpisodeInFullscreen = true;
                        pendingFullscreenId.value = episodes[idx - 1].id;
                      }
                      Navigator.of(context).pop();
                      widget.onPrevious!();
                    },
              onNext: widget.onNext == null
                  ? null
                  : () {
                      final next = nextEpisode(widget.video);
                      if (next != null) {
                        switchingEpisodeInFullscreen = true;
                        pendingFullscreenId.value = next.id;
                      }
                      Navigator.of(context).pop();
                      widget.onNext!();
                    },
              skipRestoreWindowOnDispose: () => switchingEpisodeInFullscreen,
            ),
            transitionsBuilder: (context, animation, secondary, child) {
              return FadeTransition(
                opacity: CurveTween(curve: AppMotion.settle).animate(animation),
                child: child,
              );
            },
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _fullscreenOpen = false);
      try {
        if (!switchingEpisodeInFullscreen) {
          await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
          await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
        }
      } finally {
        if (mounted) {
          _syncSource();
        } else if (_disposed) {
          final active = _pendingDispose ?? _controllerNotifier.value;
          _pendingDispose = null;
          try {
            if (active != null) await _queueDisposal(active);
          } finally {
            _disposeNotifiers();
          }
        }
      }
    }
  }

  void _disposeNotifiers() {
    if (_notifiersDisposed) return;
    _notifiersDisposed = true;
    _controllerNotifier.dispose();
    _qualityNotifier.dispose();
  }

  @override
  void dispose() {
    routeObserver.unsubscribe(this);
    WidgetsBinding.instance.removeObserver(this);
    PlaybackHotkeyTarget.clear(this);
    _setScreenAwake(false);
    if (identical(
      ConfiguredMediaKitVideoPlayer.onVideoOutputStalled,
      _recoverFromStalledOutput,
    )) {
      ConfiguredMediaKitVideoPlayer.onVideoOutputStalled = null;
    }
    _disposed = true;
    _loadVersion++;
    _volumeSaveTimer?.cancel();
    _autoNextTimer?.cancel();
    _firstFrameFallbackTimer?.cancel();
    _saveLastPosition(widget.video);
    _recordWatch();
    _wasPlaying = false;
    widget.onPlayingChanged?.call(false);
    final controller = _controllerNotifier.value;
    _controllerNotifier.value = null;
    if (identical(VideoPlayerShutdown.pipActive, controller)) {
      VideoPlayerShutdown.pipActive = null;
    }
    if (controller != null) {
      if (_fullscreenOpen) {
        // 全屏窗口还开着（换片 / 跳转发生在全屏里）：销毁必须等全屏关闭
        //（否则渲染表面会在全屏窗口仍持有它时被释放），但**暂停不能等**——
        // 挂起而不暂停就会让旧视频在全屏盖着新页面时继续出声。
        if (controller.value.isInitialized) {
          unawaited(controller.pause().catchError((_) {}));
        }
        _pendingDispose = controller;
      } else {
        if (controller.value.isInitialized) {
          unawaited(controller.pause().catchError((_) {}));
        }
        unawaited(_queueDisposal(controller));
      }
    }
    _controllerNotifier.removeListener(_handleControllerChanged);
    _playingStateOwner?.removeListener(_syncPlayingState);
    _playingStateOwner = null;
    if (!_fullscreenOpen) {
      _disposeNotifiers();
    }
    super.dispose();
  }

  void _handleRoutePop(bool didPop, Object? result) {
    if (!didPop) return;
    _recordWatch();
    unawaited(_pausePlayback());
  }

  @override
  Widget build(BuildContext context) {
    // 缓存给 dispose 里的 [_recordWatch] 用（那时 `ref` 已不可用）。
    _incognitoPlayback = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.incognitoPlayback ?? false),
    );
    ref.listen<(bool, int)>(
      // 同时监听「设置是否就绪」与「画质偏好」：只 select 画质的话，加载中与
      // 就绪值都是 720 时前者的 null 会被折叠成同一个数，用户偏好恰好是 720 就
      // 永远等不到那次同步（播放器一直不加载）。record 的结构相等比较能区分。
      settingsProvider.select((value) {
        final settings = value.valueOrNull;
        return (settings != null, settings?.preferredQuality ?? 720);
      }),
      (previous, next) {
        if (previous == next) return;
        _syncSource();
      },
    );
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: _handleRoutePop,
      child: _buildPlayer(context),
    );
  }

  /// 监听底层渲染表面真实首帧到达：首帧绘出后再淡出封面图，避免初始化瞬间闪黑。
  void _watchFirstFrame(VideoPlayerController controller, int version) {
    _firstFrameFallbackTimer?.cancel();
    final future = ConfiguredMediaKitVideoPlayer.firstFrameRendered(controller);
    if (future == null) {
      _firstFrameReady = true;
      return;
    }
    _firstFrameReady = false;
    void markReady() {
      if (!mounted || version != _loadVersion || _firstFrameReady) return;
      _firstFrameFallbackTimer?.cancel();
      _firstFrameFallbackTimer = null;
      setState(() => _firstFrameReady = true);
    }
    unawaited(future.then((_) => markReady(), onError: (_) => markReady()));
    // 兜底定时器：防止极少数显卡驱动未派发首帧回调时封面长期遮住画面。
    _firstFrameFallbackTimer = Timer(const Duration(milliseconds: 900), markReady);
  }

  /// 加载与首帧等待期铺设的视频封面底图：复用首页已缓存封面，彻底消除纯黑屏等待感。
  Widget _buildCoverBackdrop({bool showSpinner = false}) {
    final cover = widget.video.coverUrl?.trim() ?? '';
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Colors.black),
        if (cover.isNotEmpty)
          AppCachedNetworkImage(
            imageUrl: cover,
            fit: BoxFit.cover,
            fadeInDuration: Duration.zero,
            fadeOutDuration: Duration.zero,
            placeholder: (_, __) => const ColoredBox(color: Colors.black),
            errorWidget: (_, __, ___) => const ColoredBox(color: Colors.black),
          ),
        // 柔和暗角蒙版：压暗亮封面保证顶部返回胶囊与加载圈清晰易读，同时保留画面内容。
        ColoredBox(color: Colors.black.withValues(alpha: .46)),
        if (showSpinner)
          const Center(
            child: M3EContainedLoadingIndicator(
              indicatorColor: Colors.white,
              containerColor: Colors.black54,
            ),
          ),
      ],
    );
  }

  Widget _buildPlayer(BuildContext context) {
    // 全屏打开期间**不 build 播放器 surface**。
    //
    // `Navigator.push` 不会销毁下层路由 —— 主页面仍在 widget 树里，它的
    // `VideoPlayerSurface` 也还在，于是同一时刻有**两个** surface 都在
    // `buildView` 里调 `updateOutputArea`：主页面的区域是非全屏尺寸、全屏的是
    // 全屏尺寸，两边抢同一个 playerId，渲染尺寸在两者之间来回跳、反复重建
    // 渲染表面，渲染线程最终死掉 —— 表现就是「全屏下切清晰度黑屏、声音还在」。
    //
    // 非全屏切清晰度正常，正是因为那时只有一个 surface 在报区域。
    if (_fullscreenOpen) {
      return const SizedBox.expand();
    }
    // 开发者模式：纯色占位，明确标注「不会播放」，不显示转圈（否则会被误读成卡死）。
    if (developerMode.value) {
      return _PlayerFrame(
        aspectRatio: 16 / 9,
        child: Stack(
          children: [
            const Positioned.fill(
              child: ColoredBox(color: developerCoverColor),
            ),
            const Center(
              child: Text(
                '开发者模式 · 不播放',
                style: TextStyle(fontSize: 13, color: Colors.white70),
              ),
            ),
            Positioned(
              // 与加载完成后的 [_PlayerTopBar] 左侧那一组落在同一处，否则
              // 数据到达时返回 / 主页按钮会往下跳 20px。
              //
              // 加载完成态：Padding(left:16, top:40) + 左侧组上移 19，
              // 图标中心实测在 y=37 逻辑像素；胶囊自己的图标中心在 top+9，
              // 所以这里取 28。左边距同样对齐 16。
              top: 28,
              left: 16,
              child: PlayerNavCapsule(
                onBack: widget.onBack,
                onHome: widget.onHome,
              ),
            ),
          ],
        ),
      );
    }
    final controller = _controllerNotifier.value;
    if (controller == null || !controller.value.isInitialized) {
      return _PlayerFrame(
        aspectRatio: 16 / 9,
        child: Stack(
          children: [
            Positioned.fill(
              child: _buildCoverBackdrop(showSpinner: _loadError == null),
            ),
            if (_loadError != null) Center(child: _buildErrorRecovery(context)),
            Positioned(
              // 与加载完成后的 [_PlayerTopBar] 左侧那一组落在同一处，否则
              // 数据到达时返回 / 主页按钮会往下跳 20px。
              //
              // 加载完成态：Padding(left:16, top:40) + 左侧组上移 19，
              // 图标中心实测在 y=37 逻辑像素；胶囊自己的图标中心在 top+9，
              // 所以这里取 28。左边距同样对齐 16。
              top: 28,
              left: 16,
              child: PlayerNavCapsule(
                onBack: widget.onBack,
                onHome: widget.onHome,
              ),
            ),
          ],
        ),
      );
    }
    final keyframesEnabled = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.keyframesEnabled ?? true),
    );
    final keyframes = keyframesEnabled
        ? (ref.watch(keyframesProvider(widget.video.id)).valueOrNull ??
              const <int>[])
        : const <int>[];
    final nextEp = nextEpisode(widget.video);
    final hasCover = (widget.video.coverUrl?.trim() ?? '').isNotEmpty;
    return _PlayerFrame(
      aspectRatio: controller.value.aspectRatio == 0
          ? 16 / 9
          : controller.value.aspectRatio,
      child: Stack(
        fit: StackFit.expand,
        children: [
          VideoPlayerSurface(
            controller: _controllerNotifier,
            quality: _qualityNotifier,
            video: widget.video,
            onQualitySelected: _changeQuality,
            onSuperResolutionSelected: _changeSuperResolution,
            fullscreen: false,
            onFullscreen: _fullscreen,
            onBack: widget.onBack,
            onHome: widget.onHome,
            onPrevious: widget.onPrevious,
            onNext: widget.onNext,
            onEpisodeSelected: widget.onEpisodeSelected,
            onOpenSeparateWindow:
                !isPlayWindowProcess && !widget.video.id.startsWith('local:')
                ? () => unawaited(_openSeparateWindow())
                : null,
            hideTopBar: widget.hideTopBar,
            keyframes: keyframes,
            onKeyframes: keyframesEnabled ? _showKeyframesSheet : null,
            onAddKeyframe: keyframesEnabled ? _quickAddKeyframe : null,
            nextEpisodeTitle: _autoNextCountdown == null ? null : nextEp?.title,
            autoNextCountdown: _autoNextCountdown,
            onCancelAutoNext: _cancelAutoNext,
          ),
          // 首帧尚未绘出前用已缓存封面无缝承接，首帧就绪后 150ms 柔滑淡出不闪黑。
          if (hasCover)
            IgnorePointer(
              child: AnimatedOpacity(
                opacity: _firstFrameReady ? 0 : 1,
                duration: motionDuration(context, AppMotion.brief),
                curve: AppMotion.settle,
                child: _buildCoverBackdrop(),
              ),
            ),
        ],
      ),
    );
  }
}

class _PlayerFrame extends StatelessWidget {
  const _PlayerFrame({required this.aspectRatio, required this.child});

  // ignore: unused_field
  final double aspectRatio;
  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox.expand(child: child);
}

class _NoVideoSource {
  const _NoVideoSource();
}

class _FullscreenPlayer extends ConsumerStatefulWidget {
  const _FullscreenPlayer({
    required this.independent,
    required this.controller,
    required this.quality,
    required this.video,
    required this.onQualitySelected,
    required this.onSuperResolutionSelected,
    this.onEpisodeSelected,
    this.onPrevious,
    this.onNext,
    this.skipRestoreWindowOnDispose,
  });
  final bool independent;
  final ValueListenable<VideoPlayerController?> controller;
  final ValueListenable<String?> quality;
  final VideoDetail video;
  final ValueChanged<VideoSource> onQualitySelected;
  final ValueChanged<SuperResolutionMode> onSuperResolutionSelected;
  final ValueChanged<VideoCard>? onEpisodeSelected;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final bool Function()? skipRestoreWindowOnDispose;

  @override
  ConsumerState<_FullscreenPlayer> createState() => _FullscreenPlayerState();
}

class _FullscreenPlayerState extends ConsumerState<_FullscreenPlayer> {
  bool _toggleMiniOnExit = false;

  Future<void> _restoreWindow() async {
    if (widget.skipRestoreWindowOnDispose?.call() == true) return;
    final independent = widget.independent;
    await WindowChrome.setFullscreen(false);
    if (!_toggleMiniOnExit) return;
    if (floatingMiniMode.value) {
      await exitMiniWindow();
    } else {
      await enterMiniWindow(independent: independent);
    }
  }

  @override
  void initState() {
    super.initState();
    // The player wants the whole screen: hide the in-app title bar and switch the
    // window itself to full screen (hiding the title bar alone only fills the window).
    WidgetsBinding.instance.addPostFrameCallback(
      (_) async {
        await WindowChrome.setFullscreen(true);
        if (mounted) WindowChrome.visible.value = true;
      },
    );
  }

  @override
  void dispose() {
    unawaited(_restoreWindow());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final keyframes =
        ref.watch(keyframesProvider(widget.video.id)).valueOrNull ??
        const <int>[];
    final (enabled, seedColor, schemeVariant) = ref.watch(
      settingsProvider.select((async) {
        final s = async.valueOrNull;
        return (
          s?.keyframesEnabled ?? true,
          s?.themeColor.seedColor(s.customThemeColor) ??
              AppThemeColor.white.seedColor(''),
          s?.themeColor.schemeVariant ?? AppThemeColor.white.schemeVariant,
        );
      }),
    );
    // 全屏播放器固定走深色主题，而且要用跟 App 层同一份字体/配色设置：
    // 之前只是把环境主题的颜色 copyWith 成黑色，浅色（白）主题下文字仍是深色、
    // 在黑底上几乎看不见；弹层与抽屉的颜色也没跟着变。这里直接按 App 深色主题的
    // 配方重建一份，只把舞台相关的面压成纯黑。
    final dark = appTheme(
      null,
      seedColor,
      brightness: Brightness.dark,
      variant: schemeVariant,
      neutralSurfaces: true,
    );
    final fullscreenTheme = dark.copyWith(
      scaffoldBackgroundColor: Colors.black,
      canvasColor: Colors.black,
      colorScheme: dark.colorScheme.copyWith(
        surface: Colors.black,
        surfaceContainerLowest: Colors.black,
      ),
    );
    return Theme(
      data: fullscreenTheme,
      child: Scaffold(
        backgroundColor: Colors.black,
        endDrawer: VideoKeyframeDrawer(
          video: widget.video,
          controller: widget.controller,
        ),
        body: SafeArea(
          child: Builder(
            builder: (scaffoldContext) => VideoPlayerSurface(
              controller: widget.controller,
              quality: widget.quality,
              video: widget.video,
              onQualitySelected: widget.onQualitySelected,
              onSuperResolutionSelected: widget.onSuperResolutionSelected,
              fullscreen: true,
              onFloat: () {
                _toggleMiniOnExit = true;
                Navigator.of(context).pop();
              },
              onFullscreen: () async => Navigator.of(context).pop(),
              onBack: () => Navigator.of(context).pop(),
              onEpisodeSelected: widget.onEpisodeSelected,
              onPrevious: widget.onPrevious,
              onNext: widget.onNext,
              keyframes: enabled ? keyframes : const [],
              onKeyframes: enabled
                  ? () => Scaffold.of(scaffoldContext).openEndDrawer()
                  : null,
              onAddKeyframe: enabled ? () => _addKeyframe(context, ref) : null,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _addKeyframe(BuildContext context, WidgetRef ref) async {
    final controller = widget.controller.value;
    if (controller == null || !controller.value.isInitialized) return;
    final l10n = AppLocalizations.of(context)!;
    final position = controller.value.position.inMilliseconds;
    final added = await ref
        .read(keyframesProvider(widget.video.id).notifier)
        .add(position, title: widget.video.title);
    if (!context.mounted) return;
    showAppToast(
      context,
      added ? l10n.keyframeAdded : l10n.keyframeTooClose,
      icon: added ? Symbols.bookmark_added_rounded : Symbols.info_rounded,
    );
  }
}
