import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;
import 'package:video_player/video_player.dart' show VideoPlayerController;
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'app_logger.dart';
import 'local_media_proxy.dart';
import '../data/remote/windows_http_overrides.dart';
import '../data/remote/windows_proxy.dart';
import 'settings.dart';
import 'shader_assets.dart';
import 'shader_service.dart';

/// 清空 mpv GLSL 着色器链的命令。
///
/// libmpv 的 `change-list <name> <operation> <value>` 清空操作名是 `clr`（而非 `clear`），
/// 且 `<value>` 必须传空串 `''`；传 `clear` 或缺第 4 个参数均会被 libmpv 拒收
/// （且 `media_kit` 不会抛 Dart 异常）。
@visibleForTesting
const List<String> clearGlslShadersCommand = <String>[
  'change-list',
  'glsl-shaders',
  'clr',
  '',
];

/// 播放区域信息：由界面层提供，供 mpv 侧决定「按显示尺寸渲染」。
///
/// media_kit 默认是按**视频原始分辨率**渲染、再由界面层缩放的，因此 mpv 侧的
/// 放大着色器（Anime4K 的 Upscale 模组）与 `scale` 缩放器都不会真正生效，
/// 必须由界面层把显示尺寸告诉它（见 [ConfiguredMediaKitVideoPlayer.updateOutputArea]）。
class VideoOutputArea extends InheritedWidget {
  const VideoOutputArea({required this.size, required this.fill, required super.child, super.key});

  /// 播放区域的物理像素尺寸。
  final Size size;

  /// 画面是否铺满区域（裁剪/拉伸模式），决定用区域宽高的较大值还是较小值换算。
  final bool fill;

  static VideoOutputArea? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<VideoOutputArea>();

  @override
  bool updateShouldNotify(VideoOutputArea oldWidget) => size != oldWidget.size || fill != oldWidget.fill;
}

/// 画面卡死看门狗的判定，抽成纯函数以便单测（见 test/stall_watchdog_test.dart）。
///
/// 判定「这一刻能否算作画面卡死」：
/// 1. 必须已经真的播稳过（[ready]）：否则会把**开播缓冲**误判成卡死——mpv 一进
///    playing 就上报 `playing = true`（画面还在等首个关键帧），而
///    `demuxer-readahead-secs=60` 让 `buffer - position` 一眼就领先几十秒，
///    于是开播缓冲只要超过 6 秒就会触发一次重载。用户看到的是「加载出来、过几秒
///    画面又重载一遍才正常」。
/// 2. 在播且在缓冲：画面不再更新。
/// 3. 缓冲领先播放位置 ≥3 秒：数据早就够了，卡的是画面输出。
///    只靠「在缓冲」判断不够——网络真卡时也缓冲，那种情况不能动手。
/// 片源原始尺寸是否达到 4K（长边 ≥ 3840）。
///
/// 必须用**原始尺寸**（`videoParams.w/h`），不是 `state.width/height` ——，
/// 后者来自 `videoParams.dw/dh`，是宽高比校正后的显示尺寸，
/// （media_kit `real.dart:2030-2042`），像素宽高比非 1:1 的片源会被算小，
/// 2160p 的 `dw` 未必到 3840。
///
/// 拿不到尺寸时返回 false：宁可多跑一次超分，也不要因为「还不知道多大」，
/// 就把用户明确开了的档位关掉。
bool isUhdSize(int? width, int? height) {
  final w = width ?? 0;
  final h = height ?? 0;
  return math.max(w, h) >= 3840;
}

bool shouldCountAsStalled({
  required bool ready,
  required bool playing,
  required bool buffering,
  required Duration bufferAhead,
}) =>
    ready &&
    playing &&
    buffering &&
    bufferAhead >= const Duration(seconds: 3);

/// 「在播但播放位置不动」也算卡死 —— 画面与声音都停住的那种。
///
/// [shouldCountAsStalled] 只抓「画面不更新」：在播、在缓冲、缓冲领先够多。
/// 但还有一种情况它抓不到 —— **mpv 报告 playing=true、buffering=false，
/// 而 position 一直不前进**：解码线程死了，音频线程可能还在空转。
///
/// 判据是「连续两次采样之间位置完全没动」([positionDelta] 为零) 且，
/// [playing] 为真。暂停时位置本来就不动，所以 [playing] 必须为真。
bool shouldCountAsFrozen({
  required bool playing,
  required Duration positionDelta,
  Duration threshold = Duration.zero,
}) =>
    playing && positionDelta <= threshold;

/// 超分切换会等待原生纹理重建。同一时间只执行一次，等待中的请求只保留最后一档。
class SuperResolutionUpdates {
  Future<void> _tail = Future.value();
  int _generation = 0;

  Future<void> schedule(Future<void> Function() apply) {
    final generation = ++_generation;
    final next = _tail.then((_) async {
      if (generation == _generation) await apply();
    });
    _tail = next.catchError((Object _) {});
    return next;
  }
}

/// 每个正片播放器独立串行下发，避免切源或调色时旧结果覆盖新档位。
class PlayerSuperResolution extends ValueNotifier<SuperResolutionMode> {
  PlayerSuperResolution([AppSettings initial = const AppSettings()])
      : renderSignature = renderConfigSignature(initial), super(SuperResolutionMode.off);

  // 必须在创建时快照，销毁时全局设置可能已变，删除的自定义属性无法靠再次下发覆盖。
  final String renderSignature;

  static String renderConfigSignature(AppSettings s) =>
      '${s.gpuApi.name}|${s.videoRenderer.name}|${s.hardwareAcceleration}|${s.hardwareDecoder}|${jsonEncode(s.customParameters)}';

  static String expectedScale(AppSettings config) {
    for (final parameter in config.customParameters.reversed) {
      if (ConfiguredMediaKitVideoPlayer._parameterName(parameter) == 'scale') {
        return parameter.substring(parameter.indexOf('=') + 1).trim();
      }
    }
    return 'ewa_lanczossharp';
  }

  static bool matchesScale(AppSettings config, String actual) =>
      actual.isNotEmpty && actual == expectedScale(config);

  // 只在主动换链前按目标档预调尺寸，其余重算都以实例的确认结果为准。
  bool enhanceOutput({AppSettings? switchingTo}) =>
      !_disposed && !_uhd && switchingTo?.videoRenderer != VideoRenderer.mediacodecEmbed &&
      (switchingTo?.superResolutionMode ?? value) != SuperResolutionMode.off;

  final _updates = SuperResolutionUpdates();
  bool _uhd = false;
  int _revision = 0;
  bool _disposed = false;
  String? _signature;

  bool updateSourceSize(int? width, int? height) {
    // 切源时 mpv 会短暂报告空尺寸，此时仍需保留 4K 保护。
    final uhd = isUhdSize(width, height);
    if (_disposed || uhd == _uhd || (!uhd && ((width ?? 0) <= 0 || (height ?? 0) <= 0))) return false;
    _uhd = uhd;
    return true;
  }

  Future<void> apply(AppSettings config, Future<bool> Function(SuperResolutionMode) send) {
    final revision = ++_revision;
    _signature = null;
    return _updates.schedule(() async {
      if (_disposed) return;
      final embedded = config.videoRenderer == VideoRenderer.mediacodecEmbed;
      final mode = _uhd || embedded ? SuperResolutionMode.off : config.superResolutionMode;
      var ok = false;
      try {
        ok = !embedded && await send(mode);
      } catch (error) {
        AppLogger.instance.warning('超分下发失败：$error', tag: 'player');
      }
      if (_disposed || revision != _revision) return;
      if (ok && mode == config.superResolutionMode) {
        _signature = ConfiguredMediaKitVideoPlayer._shaderConfigSignature(config);
      }
      value = ok ? mode : SuperResolutionMode.off;
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// 暂停时没有下一帧触发 Windows 纹理重建。只刷新已就绪且可定位的暂停帧。
Future<void> refreshPausedVideoFrame({
  required bool Function() stillPaused,
  required Future<String> Function(String) read,
  required Future<void> Function(List<String>) command,
}) async {
  if (!stillPaused() || await read('seekable') != 'yes' || await read('seeking') == 'yes') return;
  if (stillPaused()) await command(['seek', '0', 'relative+exact']);
}

/// 每个原生控制器单独记录已生效的尺寸。原生调用失败时保留最后一次成功的值。
///
/// 窗口缩放或全屏切换（如 `2560x1440` → `1916x1078`）直接下发目标尺寸一次即可，
/// 不必先无参重置回原尺寸再放大 —— 那样会让原生层连续销毁并重建两次渲染纹理。
/// 只有在 [markNativeReset] 标记过 `videoParams` 变更、且目标恰好等于上次缓存尺寸时，
/// 才先无参调用一次打破 `NativeVideoController.setSize` 的同尺寸早退。
class VideoOutputSize {
  (int, int)? _size;
  bool _nativeResetPending = false;

  bool matches((int, int)? target) => !_nativeResetPending && _size == target;

  /// 原生侧因 `videoParams` 变更把渲染尺寸打回片源原尺寸时调用。
  void markNativeReset() {
    if (_size != null) _nativeResetPending = true;
  }

  Future<bool> apply(
    (int, int)? target, {
    required Future<void> Function({int? width, int? height}) setSize,
    required bool Function() isCurrent,
  }) async {
    if (matches(target) || !isCurrent()) return false;
    final needReset = target == null || (_nativeResetPending && _size == target);
    if (needReset) {
      await setSize();
      if (!isCurrent()) return false;
      _size = null;
      _nativeResetPending = false;
    }
    if (target != null) {
      await setSize(width: target.$1, height: target.$2);
      if (!isCurrent()) return false;
      _size = target;
      _nativeResetPending = false;
    }
    return true;
  }
}

/// 实时播放器解码与渲染状态快照，供播放器统计浮层展示。
class PlayerStatsSnapshot {
  const PlayerStatsSnapshot({
    this.width,
    this.height,
    this.fps,
    this.videoCodec = '',
    this.hwdec = '',
    this.vo = '',
    this.droppedFrames = 0,
    this.videoBitrateKbps = 0,
    this.cacheSeconds = 0,
  });

  final int? width;
  final int? height;
  final double? fps;
  final String videoCodec;
  final String hwdec;
  final String vo;
  final int droppedFrames;
  final int videoBitrateKbps;
  final double cacheSeconds;
}

class ConfiguredMediaKitVideoPlayer extends VideoPlayerPlatform {
  static AppSettings settings = const AppSettings();
  static final ConfiguredMediaKitVideoPlayer _instance = ConfiguredMediaKitVideoPlayer();
  static final Object _lightweightZoneKey = Object();

  /// 在轻量预览作用域内创建播放器：跳过超分着色器、桌面高画质缩放、色彩均衡与对白增强。
  ///
  /// 封面悬停预览只是 320px 宽的静音循环小窗，不需要编译近 300KB 的 Anime4K 着色器链
  /// 或挂接音频滤镜；用 Zone 传递标记，不会与并发的正式播放窗口互相干扰。
  static Future<T> runLightweight<T>(Future<T> Function() action) =>
      runZoned(action, zoneValues: {_lightweightZoneKey: true});

  /// 当前调用链是否处于轻量预览作用域内。
  static bool get isLightweightScope => Zone.current[_lightweightZoneKey] == true;

  final _players = HashMap<int, Player>();
  final _lightweightPlayers = <int>{};
  final _completers = HashMap<int, Completer<void>>();
  final _videoControllers = HashMap<int, VideoController>();
  final _streamControllers = HashMap<int, StreamController<VideoEvent>>();
  final _streamSubscriptions = HashMap<int, List<StreamSubscription>>();
  /// 界面只上报物理像素尺寸和铺满方式，增强状态由当前播放器确认。
  final _outputAreas = HashMap<int, (Size, bool)>();
  /// 最近一次真正下发给原生侧的输出尺寸；`null` 表示跟随视频原始分辨率。
  final _appliedSizes = HashMap<int, VideoOutputSize>();
  final _qualityUpdates = SuperResolutionUpdates();

  bool _matchesOutputSize(int id, (int, int)? target) =>
      _appliedSizes[id]?.matches(target) ?? target == null;

  /// 上一次真正下发渲染尺寸的时刻（见 [_canResizeNow] 里的间隔要求）。
  ///
  /// 全局一个而不是按 playerId：换片源会新建播放器，按 playerId 记拦不住它。
  DateTime _lastResizeAt = DateTime.fromMillisecondsSinceEpoch(0);
  final _outputSizeTimers = HashMap<int, Timer>();
  /// 播放或缓冲结束后等待纹理稳定。暂停时保留已出图的稳定起点。
  final _stableSince = HashMap<int, DateTime>();
  /// 改尺寸的暂缓截止时间：重着色器链编译期间绝不能重建渲染表面。
  final _resizeHoldUntil = HashMap<int, DateTime>();
  /// 「等播放稳下来再改尺寸」的重试计时器与次数。
  final _resizeRetryTimers = HashMap<int, Timer>();
  final _resizeRetryCounts = HashMap<int, int>();
  /// 视频输出「卡死」（在播但画面不再更新）的持续秒数与恢复标记。
  final _stallSeconds = HashMap<int, int>();

  /// 上一次采样到的播放位置（见 [_checkStall] 里的「位置不前进」判定）。
  final _lastSampledPosition = HashMap<int, Duration>();
  final _stallTimers = HashMap<int, Timer>();
  final _stallRecovered = HashMap<int, bool>();
  /// 该纹理「真的播稳过」的时间点：`buffering` 转为 false 时记下。
  ///
  /// 看门狗必须等到这一刻才允许动手，否则会把**开播缓冲**误判成画面卡死：
  /// mpv 一进 playing 就上报 `playing = true`（但画面还在等首个关键帧），
  /// 而 [_applyStreamTuning] 把预读拉到 60 秒，`buffer - position` 立刻就有几十秒，
  /// 于是开播缓冲只要超过 6 秒就触发一次重载。用户看到的是「加载出来、过几秒画面
  /// 又重载一遍才正常」——重载后缓存命中、缓冲变快，就不再触发（[_stallRecovered]
  /// 也保证每个播放器只重载一次）。要求先播稳过，开播阶段就不会再误伤。
  final _readyAt = HashMap<int, DateTime>();
  /// 正在改画质（重新编译着色器链）的纹理：这段时间内核上报的「缓冲」要压掉。
  final _switchingQuality = HashMap<int, bool>();
  final _switchingTimers = HashMap<int, Timer>();
  /// 每个纹理当前用的传输方式：playerId（纹理 id，与 video_player 的基类同名）→（主机名, 是否走代理），见 [_switchTransport]。
  final _transports = HashMap<int, (String, bool)>();
  /// 「迟迟开不出来就换另一条传输方式」的看门狗与已换次数。
  final _transportTimers = HashMap<int, Timer>();
  final _transportSwitches = HashMap<int, int>();
  /// 播放器注册到 [LocalMediaProxy] 的片源令牌，销毁时统一注销。
  final _proxyTokens = HashMap<int, String>();
  /// 网络片源打开参数，供初始化报错时立即触发换路。
  final _networkSources = HashMap<int, DataSource>();
  /// 发生过播放错误或卡死恢复的播放器：销毁时不回收进暖备热池。
  final _unhealthyPlayers = <int>{};
  /// 拖动预览期间关键帧快速 Seek 的「丢旧保新」状态。
  final _fastSeekInFlight = <int>{};
  final _fastSeekPending = HashMap<int, Duration>();
  int _nextPlayerId = 0;

  /// 1 容量暖备播放器热池：仅在旧主播放器销毁时回收，绝不与活跃主播放器并存，
  /// 规避 ANGLE 双 EGL 表面竞态的同时，把切集/重进冷建 180–320ms 降至近零。
  ({
    Player player,
    VideoController videoController,
    String configSignature,
    String? shaderSignature,
  })? _warmPool;
  Timer? _warmPoolTimer;
  final _superResolution = <int, PlayerSuperResolution>{};

  static const _warmPoolIdleTtl = Duration(seconds: 90);

  static String _shaderConfigSignature(AppSettings s) =>
      '${s.superResolutionMode.name}|${s.videoBrightness}|${s.videoContrast}|${s.videoSaturation}|${s.videoGamma}';

  Future<void> _drainWarmPool() async {
    _warmPoolTimer?.cancel();
    _warmPoolTimer = null;
    final pooled = _warmPool;
    _warmPool = null;
    if (pooled == null) return;
    try {
      await pooled.player.dispose().timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  /// 拖动进度条预览期间使用的快速关键帧定位（`absolute+keyframes` + 丢旧保新）。
  ///
  /// 规避 libmpv 精确逐帧解长 GOP 导致的 400–1500ms 卡顿；松手后由调用方再执行精确 `seekTo`。
  static void seekFast(VideoPlayerController controller, Duration position) {
    final playerId = _idOf(controller);
    final player = _instance._players[playerId];
    if (player == null) {
      unawaited(controller.seekTo(position));
      return;
    }
    final native = player.platform;
    if (native is! NativePlayer) {
      unawaited(controller.seekTo(position));
      return;
    }
    _instance._fastSeekPending[playerId] = position;
    if (_instance._fastSeekInFlight.contains(playerId)) return;
    unawaited(_instance._pumpFastSeek(playerId, native));
  }

  Future<void> _pumpFastSeek(int playerId, NativePlayer native) async {
    _fastSeekInFlight.add(playerId);
    try {
      while (_fastSeekPending.containsKey(playerId)) {
        final target = _fastSeekPending.remove(playerId)!;
        if (!_players.containsKey(playerId)) break;
        try {
          await native.command([
            'seek',
            (target.inMilliseconds / 1000.0).toStringAsFixed(3),
            'absolute+keyframes',
          ]);
        } catch (_) {
          break;
        }
      }
    } finally {
      _fastSeekInFlight.remove(playerId);
    }
  }

  /// 正在切换画质（重编译着色器链），界面据此显示提示条。
  ///
  /// 重档位（Anime4K 质量档）要编译一大串着色器，要几秒；期间渲染线程被占住，
  /// 内核会短暂进入缓冲状态——但线程没死，音频一直在放。直接把它当成「加载中」
  /// 上报，界面就会弹一个转圈，看起来像卡住。
  static final ValueNotifier<bool> switchingSuperResolution = ValueNotifier<bool>(false);

  static ValueListenable<SuperResolutionMode> effectiveSuperResolutionMode(VideoPlayerController controller) =>
      _instance._superResolution[_idOf(controller)] ?? const AlwaysStoppedAnimation(SuperResolutionMode.off);

  /// 视频输出卡死时的兜底回调（由播放页接管：重新加载当前片源）。
  ///
  /// mpv 的渲染上下文一旦被搞坏就再也不会自己恢复（画面永久转圈、声音照旧），
  /// 此时唯一的解法是重建播放器，所以留一个钩子给界面层。
  static void Function()? onVideoOutputStalled;

  /// mpv 使用的 HTTP 代理（取自系统代理）。
  ///
  /// mpv/libmpv **不会**读取系统代理，必须显式通过 `http-proxy` 传入；否则在
  /// 直连被阻断的网络里，界面、评论都正常（它们走 Dart 的 HttpClient），
  /// 但视频会一直停留在缓冲状态。null 表示不使用代理。
  static String? httpProxy;

  /// 设置里没给出代理（`direct` 模式）时，播放器可退而使用的系统代理。
  ///
  /// `direct` 只对**站点请求**有意义：那边有内置地址兜底，直连还更快、也不吃
  /// Cloudflare 对代理出口 IP 的风控。但**片源 CDN 不一样** —— 国内直连
  /// `vdownload.hembed.com` 这类主机在 TLS 握手阶段就被阻断
  /// （`mbedtls_ssl_handshake returned -0x4e`），于是详情页一切正常、视频却永远转圈。
  /// 所以只要机器上确实有系统代理，播放器仍然用它。
  static String? fallbackHttpProxy;
  static Future<void>? _httpProxyLookup;

  /// 片源主机实测可用的传输方式（true = 走代理）。
  ///
  /// 两个方向都会用到：有些 CDN（javchu 在用的 cdn2020）对代理出口 IP 直接回 `451`，
  /// 同一个地址直连却是 200；反过来 CDN77 这类只认代理。试出结果就记下来，
  /// 同一主机后续片源不必再经历一次失败。
  static final Map<String, bool> _hostUsesProxy = <String, bool>{};

  /// 即将打开的片源续播偏移：在 `player.open()` 之前直接下发 mpv `start=+秒数`，
  /// 实现一步直达续播点，避免先从 0 秒起播缓冲再二次 Range seek。
  static final Map<String, Duration> _pendingStartPositions = <String, Duration>{};

  /// 为即将初始化的片源登记起始播放位置（传 null 或 ≤0 表示清除）。
  static void setPendingStartPosition(String? uri, Duration? position) {
    if (uri == null || uri.isEmpty) return;
    if (position == null || position <= Duration.zero) {
      _pendingStartPositions.remove(uri);
    } else {
      _pendingStartPositions[uri] = position;
      if (_pendingStartPositions.length > 8) {
        _pendingStartPositions.remove(_pendingStartPositions.keys.first);
      }
    }
  }

  /// 在现有播放器实例上原地切换片源（切清晰度复用渲染上下文、EGL 表面与着色器链）。
  ///
  /// 仅当当前底层实例为本类托管的活跃 `Player` 时返回 `true`，否则返回 `false` 供调用方回退重建。
  static Future<bool> switchSource(
    VideoPlayerController controller, {
    required String uri,
    Map<String, String> headers = const {},
    Duration? startAt,
    required bool play,
  }) async {
    final playerId = _idOf(controller);
    final player = _instance._players[playerId];
    if (player == null || _instance._lightweightPlayers.contains(playerId)) {
      return false;
    }
    final native = player.platform;
    if (native is! NativePlayer) return false;
    final isLocal = !uri.startsWith('http://') && !uri.startsWith('https://');
    final useLocalBridge =
        !isLocal && LocalMediaProxy.isProgressiveNetworkUrl(uri);
    String? newProxyToken;
    String resource = uri;
    try {
      if (useLocalBridge) {
        final registered = await LocalMediaProxy.instance.register(
          uri,
          headers: headers,
        );
        newProxyToken = registered.token;
        resource = registered.proxyUrl;
        // 切回 127.0.0.1 本地桥接时必须清空旧 http-proxy，防止 mpv 把本地环回发往外部代理。
        await _instance._applyHttpProxy(native, useProxy: false);
      } else if (!isLocal) {
        final host = _mediaHost(uri);
        final prefersProxy = _prefersProxy(host);
        await _instance._applyHttpProxy(native, useProxy: prefersProxy);
        try {
          await native.setProperty('tls-verify', 'no');
        } catch (_) {}
      } else {
        await _instance._applyHttpProxy(native, useProxy: false);
      }
      // 重置卡死看门狗。等新流报告实际尺寸后再决定是否恢复超分。
      _instance._readyAt.remove(playerId);
      _instance._stableSince.remove(playerId);
      _instance._stallSeconds[playerId] = 0;
      _instance._stallRecovered.remove(playerId);
      _instance._lastSampledPosition.remove(playerId);
      _instance._openingSwitchIds.add(playerId);
      _instance._beginSwitchingQuality(playerId);

      // 一步直达目标秒数，不先从 0 秒起播再跳。
      await native.setProperty(
        'start',
        startAt != null && startAt > Duration.zero
            ? '+${(startAt.inMilliseconds / 1000).toStringAsFixed(3)}'
            : 'none',
      );
      final oldToken = _instance._proxyTokens.remove(playerId);
      if (newProxyToken != null) {
        _instance._proxyTokens[playerId] = newProxyToken;
      }
      try {
        await player.open(
          Media(resource, httpHeaders: useLocalBridge ? null : headers),
          play: play,
        );
      } finally {
        _instance._openingSwitchIds.remove(playerId);
      }
      // 新流已接管目标起点，立即复位 `start=none` 以免开启单集循环时回跳到切换秒数而非 00:00。
      unawaited(native.setProperty('start', 'none').catchError((_) {}));
      // 新流已经接管后再注销旧代理令牌，防止旧流收尾报 404 噪声。
      LocalMediaProxy.instance.unregister(oldToken);
      return true;
    } catch (error) {
      _instance._openingSwitchIds.remove(playerId);
      LocalMediaProxy.instance.unregister(newProxyToken);
      _instance._endSwitchingQuality(playerId);
      AppLogger.instance.warning(
        '[switchSource] 同实例切源失败，回退重建：$error',
        tag: 'player',
      );
      return false;
    }
  }

  /// 重新读取系统代理。启动时调用一次即可，系统代理变化后可再次调用。
  static Future<void> refreshHttpProxy() => _httpProxyLookup = _resolveHttpProxy();

  /// 保证系统代理只解析一次。
  static Future<void> ensureHttpProxy() => _httpProxyLookup ?? refreshHttpProxy();

  static Future<void> _resolveHttpProxy() async {
    try {
      final current = settings;
      final rule = await WindowsHttpOverrides.resolveRule(mode: current.proxyMode, custom: current.customProxy);
      httpProxy = WindowsProxy.mpvUrl(rule);
      // system 模式下 rule 本身就是系统代理，不再重复查询；其他模式下再读一次作兜底。
      final systemRule = current.proxyMode == 'system' ? rule : await WindowsHttpOverrides.systemProxy();
      final system = WindowsProxy.mpvUrl(systemRule);
      fallbackHttpProxy = system == null || system == httpProxy ? null : system;
    } catch (_) {
      httpProxy = null;
      fallbackHttpProxy = null;
    }
  }

  /// 这台机器上是否有代理可用（首选或系统代理）。
  static String? get _availableProxy => httpProxy ?? fallbackHttpProxy;

  /// 该主机这次该用的传输方式。默认走代理（只要机器上有），实测过的按记录来。
  static bool _prefersProxy(String host) => _hostUsesProxy[host] ?? (_availableProxy != null);

  /// 从 [VideoPlayerController] 安全读取内部播放器编号，避免 UI 层直接访问可见性受限字段。
  // ignore: invalid_use_of_visible_for_testing_member
  static int _idOf(VideoPlayerController controller) => controller.playerId;

  /// 返回底层渲染表面首帧实际绘出时完成的 Future（测试或未托管实例返回 null）。
  static Future<void>? firstFrameRendered(VideoPlayerController controller) {
    final vc = _instance._videoControllers[_idOf(controller)];
    return vc?.waitUntilFirstFrameRendered;
  }

  /// 抓取当前视频画面 PNG 截图（直接调用 libmpv 原生 screenshot）。
  static Future<Uint8List?> screenshot(VideoPlayerController controller) async {
    final player = _instance._players[_idOf(controller)];
    if (player == null) return null;
    try {
      return await player.screenshot(format: 'image/png');
    } catch (_) {
      return null;
    }
  }

  /// 逐帧步进（[backward] 为 true 时后退一帧，依赖 libmpv `frame-step` / `frame-back-step`）。
  static Future<void> stepFrame(
    VideoPlayerController controller, {
    bool backward = false,
  }) async {
    final player = _instance._players[_idOf(controller)];
    if (player == null) return;
    try {
      await (player.platform as NativePlayer).command([
        backward ? 'frame-back-step' : 'frame-step',
      ]);
    } catch (_) {}
  }

  /// 配置或清除 libmpv 的 A-B 片段循环点（传 null 表示清除对应端点）。
  static Future<void> setAbLoop(
    VideoPlayerController controller, {
    Duration? start,
    Duration? end,
  }) async {
    final player = _instance._players[_idOf(controller)];
    if (player == null) return;
    final native = player.platform as NativePlayer;
    try {
      await native.setProperty(
        'ab-loop-a',
        start == null ? 'no' : (start.inMilliseconds / 1000).toStringAsFixed(3),
      );
      await native.setProperty(
        'ab-loop-b',
        end == null ? 'no' : (end.inMilliseconds / 1000).toStringAsFixed(3),
      );
    } catch (_) {}
  }

  /// 为当前播放实例加载本地外挂字幕文件（`.srt` / `.ass` / `.vtt` 等）。
  static Future<bool> loadExternalSubtitle(
    VideoPlayerController controller,
    String filePath,
  ) async {
    final player = _instance._players[_idOf(controller)];
    if (player == null || filePath.trim().isEmpty) return false;
    try {
      await player.setSubtitleTrack(SubtitleTrack.uri(filePath));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 读取 libmpv 实时解码/渲染统计信息（分辨率、编码、硬解、FPS、丢帧、码率、缓存时长）。
  static Future<PlayerStatsSnapshot?> readPlaybackStats(
    VideoPlayerController controller,
  ) async {
    final player = _instance._players[_idOf(controller)];
    if (player == null) return null;
    final native = player.platform as NativePlayer;
    Future<String> prop(String name) async {
      try {
        return (await native.getProperty(name)).trim();
      } catch (_) {
        return '';
      }
    }

    final values = await Future.wait([
      prop('video-params/w'),
      prop('video-params/h'),
      prop('estimated-vf-fps'),
      prop('video-codec'),
      prop('hwdec-current'),
      prop('current-vo'),
      prop('frame-drop-count'),
      prop('video-bitrate'),
      prop('demuxer-cache-duration'),
    ]);
    final bitrateBits = double.tryParse(values[7]) ?? 0;
    return PlayerStatsSnapshot(
      width: int.tryParse(values[0]),
      height: int.tryParse(values[1]),
      fps: double.tryParse(values[2]),
      videoCodec: values[3],
      hwdec: values[4],
      vo: values[5],
      droppedFrames: int.tryParse(values[6]) ?? 0,
      videoBitrateKbps: (bitrateBits / 1000).round(),
      cacheSeconds: double.tryParse(values[8]) ?? 0,
    );
  }

  static void registerWith() {
    VideoPlayerPlatform.instance = _instance;
  }

  /// 新建播放器时用的配置：在 media_kit 的默认协议白名单上补一个 `httpproxy`。
  ///
  /// media_kit 会把白名单原样下发给 mpv（`--demuxer-lavf-o=protocol_whitelist=...`），
  /// 默认值是 `udp,rtp,tcp,tls,data,file,http,https,crypto`。而 ffmpeg 的 http 协议在
  /// **配了代理**时会用 `httpproxy` 协议去连代理：白名单里没有它，取分片与解密密钥时就会
  /// 直接 `avformat_open_input() failed`。此时 mpv 会退而用「播放列表」解复用器把 m3u8
  /// 里的每一行当成独立文件播——于是 HLS 片源的表现变成「只播几秒就卡」
  /// （每个分片被当成一个几百 KB 的小文件），或者干脆一直加载。
  ///
  /// 本应用的场景里代理是常态（番剧站与 AV 源都不能直连），所以这一项必须有。
  static final PlayerConfiguration _playerConfiguration = PlayerConfiguration(
    // 128MB 内存解复用缓冲，容纳高码率 60s 前向预读与 64MiB 后向回退，避免回拖回源。
    bufferSize: 128 * 1024 * 1024,
    protocolWhitelist: [...const PlayerConfiguration().protocolWhitelist, 'httpproxy'],
  );

  @override
  Future<void> init() async {
    await _drainWarmPool();
    final playerIds = _players.keys.toList(growable: false);
    for (final playerId in playerIds) {
      await dispose(playerId);
    }
    _players.clear();
    _completers.clear();
    _videoControllers.clear();
    _streamControllers.clear();
    _streamSubscriptions.clear();
    for (final timer in _outputSizeTimers.values) {
      timer.cancel();
    }
    _outputSizeTimers.clear();
    _outputAreas.clear();
    _appliedSizes.clear();
    for (final timer in _resizeRetryTimers.values) {
      timer.cancel();
    }
    _resizeRetryTimers.clear();
    for (final timer in _stallTimers.values) {
      timer.cancel();
    }
    _stallTimers.clear();
    for (final timer in _switchingTimers.values) {
      timer.cancel();
    }
    _switchingTimers.clear();
    _switchingQuality.clear();
    for (final timer in _transportTimers.values) {
      timer.cancel();
    }
    _transportTimers.clear();
    _transports.clear();
    _transportSwitches.clear();
    for (final token in _proxyTokens.values) {
      LocalMediaProxy.instance.unregister(token);
    }
    _proxyTokens.clear();
    _networkSources.clear();
    switchingSuperResolution.value = false;
    _stableSince.clear();
    _resizeHoldUntil.clear();
    _resizeRetryCounts.clear();
    _stallSeconds.clear();
    _stallRecovered.clear();
    _readyAt.clear();
    _unhealthyPlayers.clear();
    _fastSeekInFlight.clear();
    _fastSeekPending.clear();
    _lastSampledPosition.clear();
    _openingSwitchIds.clear();
  }

  @override
  Future<void> dispose(int playerId) async {
    final player = _players.remove(playerId);
    final wasLightweight = _lightweightPlayers.remove(playerId);
    final streamController = _streamControllers.remove(playerId);
    final subscriptions = _streamSubscriptions.remove(playerId);
    final videoController = _videoControllers.remove(playerId);
    _outputAreas.remove(playerId);
    final appliedSize = _appliedSizes.remove(playerId);
    _outputSizeTimers.remove(playerId)?.cancel();
    _stableSince.remove(playerId);
    _resizeHoldUntil.remove(playerId);
    _resizeRetryTimers.remove(playerId)?.cancel();
    _transportTimers.remove(playerId)?.cancel();
    _transports.remove(playerId);
    _transportSwitches.remove(playerId);
    LocalMediaProxy.instance.unregister(_proxyTokens.remove(playerId));
    _networkSources.remove(playerId);
    _resizeRetryCounts.remove(playerId);
    _stallTimers.remove(playerId)?.cancel();
    _stallSeconds.remove(playerId);
    _lastSampledPosition.remove(playerId);
    final hadStallRecovery = _stallRecovered.remove(playerId) == true;
    final hadError = _unhealthyPlayers.remove(playerId);
    final resolution = _superResolution.remove(playerId);
    final appliedShaderSig = resolution?._signature;
    resolution?.dispose();
    _openingSwitchIds.remove(playerId);
    _fastSeekPending.remove(playerId);
    _readyAt.remove(playerId);
    _switchingTimers.remove(playerId)?.cancel();
    if (_switchingQuality.remove(playerId) != null) {
      switchingSuperResolution.value = _switchingQuality.isNotEmpty;
    }
    final completer = _completers.remove(playerId);
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
    for (final subscription in subscriptions ?? const <StreamSubscription>[]) {
      try {
        await subscription.cancel();
      } catch (_) {}
    }
    if (streamController != null) {
      try {
        await streamController.close();
      } catch (_) {}
    }
    if (player != null) {
      final hasOtherMainPlayer = _players.keys.any(
        (id) => !_lightweightPlayers.contains(id),
      );
      final canPool =
          !wasLightweight &&
          videoController != null &&
          !hadStallRecovery &&
          !hadError &&
          appliedShaderSig != null &&
          !hasOtherMainPlayer &&
          _warmPool == null &&
          player.platform is NativePlayer;
      if (canPool) {
        final native = player.platform as NativePlayer;
        try {
          await Future.wait([
            native.setProperty('pause', 'yes').catchError((_) {}),
            native.setProperty('start', 'none').catchError((_) {}),
            native.setProperty('speed', '1.0').catchError((_) {}),
            native.setProperty('loop-file', 'no').catchError((_) {}),
            native.setProperty('loop-playlist', 'no').catchError((_) {}),
            native.setProperty('ab-loop-a', 'no').catchError((_) {}),
            native.setProperty('ab-loop-b', 'no').catchError((_) {}),
            native.setProperty('http-proxy', '').catchError((_) {}),
            native.setProperty('volume', '100').catchError((_) {}),
            native.setProperty('af', '').catchError((_) {}),
            if (appliedSize != null && !appliedSize.matches(null))
              videoController.setSize().catchError((_) {}),
            player.stop().catchError((_) {}),
          ]).timeout(const Duration(milliseconds: 800));
          // `await` 期间若有新主播放器已创建或热池已被占用，放弃入池并立即销毁，
          // 杜绝双主播放器（双 EGL 表面）并存或覆写泄漏旧热池。
          final stillCanPool =
              _warmPool == null &&
              !_players.keys.any((id) => !_lightweightPlayers.contains(id));
          if (stillCanPool) {
            _warmPool = (
              player: player,
              videoController: videoController,
              configSignature: resolution!.renderSignature,
              shaderSignature: appliedShaderSig,
            );
            _warmPoolTimer?.cancel();
            _warmPoolTimer = Timer(
              _warmPoolIdleTtl,
              () => unawaited(_drainWarmPool()),
            );
            return;
          }
        } catch (_) {
          // 停播复位异常时回退到彻底销毁。
        }
      }
      try {
        await player.dispose().timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
  }

  /// 颜色 shader 只用两个固定文件名轮换：既避免按参数无限生成文件，
  /// 又保证每次路径变化能让 mpv 重新编译着色器。
  static var _colorShaderSlot = 0;

  static bool _hasColorAdjustment(AppSettings settings) =>
      settings.videoBrightness != 0 ||
      settings.videoContrast != 0 ||
      settings.videoSaturation != 0 ||
      settings.videoGamma != 0;

  /// 统一合成并下发 mpv GLSL 着色器链（超分 + 画面调色）。
  ///
  /// 合并为一个出口避免超分与调色并发互相覆盖，且允许 4K 退让时只撤超分、保留用户调色。
  static Future<bool> _syncShaders(
    NativePlayer native,
    AppSettings settings, {
    required bool allowSuperResolution,
    bool checkFiles = false,
    bool forceClearIfEmpty = true,
  }) async {
    try {
      final wantSuperRes =
          allowSuperResolution &&
          (settings.superResolutionMode == SuperResolutionMode.efficiency ||
              settings.superResolutionMode == SuperResolutionMode.quality);
      final wantColor = _hasColorAdjustment(settings);
      if (!wantSuperRes && !wantColor) {
        if (forceClearIfEmpty) {
          await native.command(clearGlslShadersCommand);
          return (await native.getProperty('glsl-shaders')).isEmpty;
        }
        return true;
      }
      if (ShaderService.directory == null) await ShaderService.copyToStorage();
      final directory = ShaderService.directory;
      if (directory == null) return false;
      final shaders = <String>[];
      if (wantSuperRes) {
        shaders.addAll(
          settings.superResolutionMode == SuperResolutionMode.efficiency
              ? mpvAnime4KShadersLite
              : mpvAnime4KShaders,
        );
        // mpv 可以接受不存在的路径。仅切档时检查，调色滑块拖动时不重复访问磁盘。
        if (checkFiles) {
          final available = await Future.wait(shaders.map((name) => File(p.join(directory.path, name)).exists()));
          if (available.contains(false)) return false;
        }
      }
      if (wantColor) {
        final source = [
          '//!HOOK MAIN',
          '//!BIND HOOKED',
          '//!DESC Han1me color adjustment',
          '#define BRIGHTNESS ${(settings.videoBrightness / 100).toStringAsFixed(4)}',
          '#define CONTRAST ${(1 + settings.videoContrast / 100).toStringAsFixed(4)}',
          '#define SATURATION ${(1 + settings.videoSaturation / 100).toStringAsFixed(4)}',
          '#define GAMMA ${(1 + settings.videoGamma / 100).clamp(0.1, 10.0).toStringAsFixed(4)}',
          'vec4 hook() {',
          '  vec4 color = HOOKED_tex(HOOKED_pos);',
          '  color.rgb = pow(max(color.rgb, vec3(0.0)), vec3(1.0 / GAMMA));',
          '  float luma = dot(color.rgb, vec3(0.2126, 0.7152, 0.0722));',
          '  color.rgb = mix(vec3(luma), color.rgb, SATURATION);',
          '  color.rgb = (color.rgb - vec3(0.5)) * CONTRAST + vec3(0.5);',
          '  color.rgb += BRIGHTNESS;',
          '  return color;',
          '}',
        ].join('\n');
        _colorShaderSlot = 1 - _colorShaderSlot;
        final file = File(p.join(directory.path, 'han1me_color_adjust_$_colorShaderSlot.glsl'));
        await file.writeAsString(source, flush: true);
        shaders.add(p.basename(file.path));
      }
      await native.waitForVideoControllerInitializationIfAttached;
      final paths = buildShadersAbsolutePath(directory.path, shaders);
      await native.command(['change-list', 'glsl-shaders', 'set', paths]);
      // media_kit 可能只记录 mpv 的错误码，需读回实际列表再通知界面。
      return await native.getProperty('glsl-shaders') == paths;
    } catch (error) {
      AppLogger.instance.warning('shader sync failed: $error', tag: 'player');
      return false;
    }
  }

  /// 设置变化时立即刷新所有已打开播放器的画面。
  static Future<void> applyVideoColorEqualizer(AppSettings settings) async {
    // 先拷贝 id 快照，防止 await 期间播放器增删引发 ConcurrentModificationError。
    final playerIds = _instance._players.keys.toList(growable: false);
    for (final playerId in playerIds) {
      if (_instance._lightweightPlayers.contains(playerId)) continue;
      final player = _instance._players[playerId];
      if (player == null) continue;
      final native = player.platform;
      if (native is NativePlayer) {
        await _instance._applySuperResolution(playerId, native, settings, colorOnly: true);
        if (!identical(_instance._players[playerId], player)) continue;
        await _instance._refreshPausedFrame(playerId, native);
      }
    }
  }

  Future<void> _refreshPausedFrame(int playerId, NativePlayer native) async {
    if (native.state.playing) return;
    try {
      await refreshPausedVideoFrame(
        stillPaused: () => identical(_players[playerId]?.platform, native) &&
            (_videoControllers[playerId]?.rect.value?.width ?? 0) > 1 &&
            !_openingSwitchIds.contains(playerId) && !native.state.playing &&
            !native.state.buffering && !native.state.completed,
        read: native.getProperty,
        command: native.command,
      );
    } catch (error) {
      AppLogger.instance.warning('暂停画面重绘失败: $error', tag: 'player');
    }
  }

  /// 对白增强：与 参考实现 一致用 FFmpeg speechnorm 做语音归一化，压低响亮
  /// 音效、抬高低声对白。运行时必须加载完整版 libmpv-2.dll（随 参考实现 分发
  /// 的那份）：精简构建裁掉了 aresample / speechnorm，lavfi 链会被 mpv 直接
  /// 丢弃，开关看起来开了却没有任何声音变化。完整 DLL 由
  /// tools/patch-libmpv.ps1 在每次构建后替换，不进版本库。
  static const _dialogueFilter =
      'lavfi=[speechnorm=e=6:r=0.0001:l=1,dynaudnorm=f=250:g=15]';

  /// mpv 在滤镜初始化失败时发出的 event 文本片段。
  static const _audioFilterFailureMarker = 'Audio filter initialized failed';

  /// 对白增强滤镜是否已被 mpv 拒绝过。
  ///
  /// 缺少 speechnorm 是进程加载的那份 libmpv-2.dll 的属性，与具体播放器无关，
  /// 所以这里用进程级锁存而不按 playerId 记：一次失败就足以判定整场运行都用不了，
  /// 不必等每个播放器各报一次。
  static bool _audioFilterRejected = false;

  /// 对白增强滤镜是否可用。libmpv 精简版没有 speechnorm，滤镜链会被 mpv 丢弃，
  /// 此时开关必须置灰而不是让人以为已经生效。
  static bool get audioFilterSupported => !_audioFilterRejected;

  /// mpv 报「Audio filter initialized failed!」时调用。
  ///
  /// 真正的失败信号只在 mpv event 里。
  /// `setProperty` 与随后的 `getProperty` 读回都不会抛异常，
  /// 所以不能靠它们判定成败。
  static void markAudioFilterRejected() {
    _audioFilterRejected = true;
  }

  static Future<void> _applyAudioFilters(
    NativePlayer native,
    AppSettings settings,
  ) async {
    // 用户在自定义参数里显式写过 af 时以用户为准，不覆盖他的滤镜链。
    final overridden = settings.customParameters
        .map((entry) => entry.split('=').first.trim())
        .toSet();
    if (overridden.contains('af')) return;
    try {
      final value = settings.dialogueEnhance ? _dialogueFilter : '';
      await native.setProperty('af', value);
      if (value.isEmpty) {
        AppLogger.instance.info('audio filter cleared', tag: 'player');
        return;
      }
      // 真正的失败走 mpv event（见 [markAudioFilterRejected]），这里不必再同步 getProperty 阻塞开播。
      AppLogger.instance.info('audio filter requested: $value', tag: 'player');
    } catch (error) {
      AppLogger.instance.warning('audio filter failed: $error', tag: 'player');
    }
  }

  /// 设置变化时立即刷新所有已打开播放器的音频滤镜。
  static Future<void> applyAudioFilters(AppSettings settings) async {
    final playerIds = _instance._players.keys.toList(growable: false);
    for (final playerId in playerIds) {
      if (_instance._lightweightPlayers.contains(playerId)) continue;
      final player = _instance._players[playerId];
      if (player == null) continue;
      final native = player.platform;
      if (native is NativePlayer) await _applyAudioFilters(native, settings);
    }
  }

  @override
  Future<int?> create(DataSource dataSource) async {
    final lightweight = isLightweightScope;
    final initial = settings;
    final desiredRenderSig = PlayerSuperResolution.renderConfigSignature(initial);
    Player? pooledPlayer;
    VideoController? pooledVideoController;
    String? pooledShaderSig;
    if (!lightweight && _warmPool != null) {
      final candidate = _warmPool!;
      _warmPool = null;
      _warmPoolTimer?.cancel();
      _warmPoolTimer = null;
      if (candidate.configSignature == desiredRenderSig) {
        pooledPlayer = candidate.player;
        pooledVideoController = candidate.videoController;
        pooledShaderSig = candidate.shaderSignature;
      } else {
        // 渲染配置已变更：先释放旧暖备实例，避免双 EGL 表面并存。
        try {
          await candidate.player.dispose().timeout(const Duration(seconds: 2));
        } catch (_) {}
      }
    }
    final reusedFromPool = pooledPlayer != null && pooledVideoController != null;
    final player = pooledPlayer ?? Player(configuration: _playerConfiguration);
    int? playerId;
    String? proxyToken;
    try {
      final native = player.platform as NativePlayer;
      // 分段计时：切清晰度的 1.3–2.1 秒里，到底有多少花在设置下发上，
      // 多少花在 mpv 打开流上（后者压缩不了）。
      // 逐段计时：定位设置下发这 142–324ms 到底花在哪一步，
      // 才知道并行化能省多少（不逐段量就只能凭感觉改）。
      final marks = <String>[];
      final setupWatch = Stopwatch()..start();
      var lastMark = 0;
      void lap(String name) {
        final ms = setupWatch.elapsedMilliseconds;
        marks.add('$name ${ms - lastMark}ms');
        lastMark = ms;
      }

      if (!reusedFromPool) {
        await native.waitForPlayerInitialization;
      }
      lap(reusedFromPool ? '热池命中' : '等播放器初始化');
      await ensureHttpProxy();
      lap('ensureHttpProxy');
      final host = _mediaHost(dataSource.uri);
      final useLocalBridge =
          dataSource.sourceType == DataSourceType.network &&
          LocalMediaProxy.isProgressiveNetworkUrl(dataSource.uri);
      String? bridgedUrl;
      if (useLocalBridge) {
        final registered = await LocalMediaProxy.instance.register(
          dataSource.uri!,
          headers: dataSource.httpHeaders,
        );
        proxyToken = registered.token;
        bridgedUrl = registered.proxyUrl;
      }
      final prefersProxy = !useLocalBridge && _prefersProxy(host);
      // 本地桥接与直连路径也必须显式清空 http-proxy，防止热池残留代理把 127.0.0.1 发往外部代理。
      await _applyHttpProxy(native, useProxy: prefersProxy);
      if (!useLocalBridge && dataSource.sourceType == DataSourceType.network) {
        // mpv v0.42 默认 `tls-verify=yes` 走 Schannel，会拒绝本地自签 CA 代理
        // （如 hakimi Local CA，报 `0x80090325`）；HLS 等直走 mpv 栈的流需关闭校验。
        try {
          await native.setProperty('tls-verify', 'no');
        } catch (_) {}
      }
      lap('http-proxy');
      // 渲染后端、着色器磁盘缓存、流式缓冲与自定义参数互不依赖，并行下发缩短冷启动设置耗时。
      // 热池命中时跳过已固化好的 gpu-api 与 shader-cache 重复下发。
      await Future.wait([
        if (!reusedFromPool) _applyGpuApi(native, initial),
        if (!lightweight && !reusedFromPool) _applyShaderCache(native, initial),
        // 本地视频也会继承 media_kit 的磁盘缓冲，切到网络源时同一个 mpv 实例仍会沿用它。
        if (lightweight || !initial.customParameters.any((p) => _parameterName(p) == 'cache-on-disk'))
          native.setProperty('cache-on-disk', 'no').catchError((_) {}),
        if (dataSource.sourceType == DataSourceType.network)
          _applyStreamTuning(native, appendLavfOptions: !reusedFromPool),
        if (!lightweight) _applyCustomParameters(native, initial),
      ]);
      lap('parallel-pre-vo');
      final videoController =
          pooledVideoController ??
          VideoController(
            player,
            configuration: _videoConfiguration(initial),
          );
      final completer = Completer<void>();
      final streamController = StreamController<VideoEvent>();
      final streamSubscriptions = <StreamSubscription>[];
      playerId = ++_nextPlayerId;

      _players[playerId] = player;
      if (proxyToken != null) _proxyTokens[playerId] = proxyToken;
      if (lightweight) {
        _lightweightPlayers.add(playerId);
      } else {
        _superResolution[playerId] = PlayerSuperResolution(initial);
      }
      _completers[playerId] = completer;
      _videoControllers[playerId] = videoController;
      _streamControllers[playerId] = streamController;
      _streamSubscriptions[playerId] = streamSubscriptions;

      // 先建立初始化监听（它会发出 `initialized` 事件），再挂平台层自己的监听，
      // 避免两者争用同一个订阅列表的顺序。
      _initialize(playerId);

      // media_kit 自己会在 videoParams 变化时把输出尺寸改回视频原始尺寸，
      // 而视频就绪（尺寸已知）本身也不会引发 Widget 重建，所以这里一并重算。
      if (!lightweight) {
        streamSubscriptions.add(videoController.player.stream.videoParams.listen((params) {
          final id = playerId;
          if (id != null) {
            _appliedSizes[id]?.markNativeReset();
            final resolution = _superResolution[id];
            if (resolution != null && resolution.updateSourceSize(params.w, params.h) &&
                settings.superResolutionMode != SuperResolutionMode.off) {
              AppLogger.instance.info(
                '片源尺寸 w=${params.w} h=${params.h}，${resolution._uhd ? '跳过超分辨率' : '恢复超分辨率'}',
                tag: 'player',
              );
              unawaited(_applySuperResolution(id, native, settings));
            }
            _refreshOutputSize(id);
          }
        }));
      }

      // 播放稳定计时：只有「正在播放、没在缓冲、并且已经这样持续了一会儿」
      // 才允许改渲染尺寸（原因见 [_canResizeNow]）。
      streamSubscriptions.add(videoController.player.stream.playing.listen((playing) {
        final id = playerId;
        if (id == null) return;
        if (playing) {
          _stableSince[id] = DateTime.now();
          _resizeRetryCounts.remove(id);
        }
        _refreshOutputSize(id);
      }));
      streamSubscriptions.add(videoController.player.stream.buffering.listen((buffering) {
        final id = playerId;
        if (id == null) return;
        if (buffering) {
          _stableSince.remove(id);
        } else {
          _stableSince[id] = DateTime.now();
          _resizeRetryCounts.remove(id);
          // 脱离缓冲 = 这一轮真的播起来了，看门狗从此刻起才有资格判定卡死。
          _readyAt[id] = DateTime.now();
          // 切画质造成的短暂缓冲到此结束，提示条可以收了。
          // `switchSource` 调 `player.open` 内部会先 stop 吐一次 `buffering=false`，此期间忽略。
          if (!_openingSwitchIds.contains(id)) {
            _endSwitchingQuality(id);
          }
        }
        _refreshOutputSize(id);
      }));

      // 兜底看门狗：只挂在正片播放器上，轻量封面预览不挂看门狗避免卡顿误重载正片。
      if (!lightweight) {
        _stallTimers[playerId] = Timer.periodic(
          const Duration(seconds: 2),
          (_) => _checkStall(playerId!),
        );
      }

      final resource = bridgedUrl ?? switch (dataSource.sourceType) {
        DataSourceType.asset => dataSource.package == null
            ? 'asset:///${dataSource.asset}'
            : 'asset:///packages/${dataSource.package}/${dataSource.asset}',
        DataSourceType.network || DataSourceType.file || DataSourceType.contentUri => dataSource.uri!,
      };

      if (dataSource.sourceType == DataSourceType.network && !useLocalBridge && host.isNotEmpty) {
        _transports[playerId] = (host, prefersProxy);
        _networkSources[playerId] = dataSource;
      }

      // 若已登记续播位置，在 open 前一次性写入 mpv `start` 属性，直接从目标秒数拉流起播。
      // 本地文件 `VideoPlayerController.file` 会把裸路径转成 `file:///` URI，双向兜底匹配。
      Duration? pendingStart;
      if (!lightweight && dataSource.uri != null) {
        pendingStart = _pendingStartPositions.remove(dataSource.uri);
        if (pendingStart == null && dataSource.sourceType == DataSourceType.file) {
          final parsed = Uri.tryParse(dataSource.uri!);
          if (parsed != null && parsed.scheme == 'file') {
            pendingStart = _pendingStartPositions.remove(parsed.toFilePath());
          }
        }
      }
      await native.setProperty(
        'start',
        pendingStart != null && pendingStart > Duration.zero
            ? '+${(pendingStart.inMilliseconds / 1000).toStringAsFixed(3)}'
            : 'none',
      ).catchError((_) {});

      // 先发起开流，再与超分/调色着色器统一合成下发并行重叠；
      // 热池命中也统一走 player.open 保证 media_kit 播放态与首帧等待器干净复位。
      final openWatch = Stopwatch()..start();
      final openFuture = player.open(
        Media(resource, httpHeaders: useLocalBridge ? null : dataSource.httpHeaders),
        play: false,
      );
      final resolution = _superResolution[playerId];
      if (resolution == null) {
        await openFuture;
      } else {
        if (reusedFromPool && pooledShaderSig == _shaderConfigSignature(settings) && !resolution._uhd &&
            settings.superResolutionMode != SuperResolutionMode.natural &&
            !initial.customParameters.any((p) => (_parameterName(p) ?? '').startsWith('glsl-shader'))) {
          resolution._signature = pooledShaderSig;
          resolution.value = settings.superResolutionMode;
          await openFuture;
        } else {
          await Future.wait([
            openFuture,
            _applySuperResolution(playerId, native, settings, created: !reusedFromPool),
          ]);
        }
      }
      lap('open+shaders');
      final transportLabel = useLocalBridge
          ? 'local-bridge'
          : (prefersProxy && _availableProxy != null ? 'mpv-proxy' : 'mpv-direct');
      AppLogger.instance.info(
        '[create${lightweight ? ':preview' : (reusedFromPool ? ':warm' : '')}] 通道=$transportLabel host=$host 设置下发 ${setupWatch.elapsedMilliseconds}ms（open ${openWatch.elapsedMilliseconds}ms）：${marks.join(' / ')}',
        tag: 'player',
      );
      // `af` 在 open 之前设置时 mpv 还没有音频流，滤镜链不会真正初始化；open 之后
      // 异步挂接即可，不必额外阻塞 create 返回。
      if (!lightweight) {
        final targetId = playerId;
        unawaited(() async {
          if (!identical(_players[targetId], player)) return;
          await _applyAudioFilters(native, settings);
        }());
      }
      if (!useLocalBridge) _watchTransport(playerId, player, dataSource);
      return playerId;
    } catch (_) {
      LocalMediaProxy.instance.unregister(proxyToken);
      if (playerId != null && identical(_players[playerId], player)) {
        _unhealthyPlayers.add(playerId);
        await dispose(playerId);
      } else {
        try {
          await player.dispose().timeout(const Duration(seconds: 2));
        } catch (_) {}
      }
      rethrow;
    }
  }

  /// 把当前传输方式交给 mpv（[useProxy] 为 false 表示这一轮走直连或本地桥接）。
  ///
  /// 故意放在 [_applyCustomParameters] 之前：用户在「自定义参数」里显式写了
  /// `http-proxy=...` 时，以自己的设置为准。直连与本地桥接显式置空，避免热池残留代理。
  Future<void> _applyHttpProxy(NativePlayer native, {required bool useProxy}) async {
    final proxy = useProxy ? (_availableProxy ?? '') : '';
    try {
      await native.setProperty('http-proxy', proxy);
    } catch (_) {}
  }

  static String _mediaHost(String? uri) => Uri.tryParse(uri ?? '')?.host ?? '';

  /// 「开不出来就换另一条传输方式」的看门狗（仅限网络源）。
  ///
  /// 之前只在 `player.stream.error` 上挂监听做这件事，实测**这条路根本不会响**：
  /// mpv 打开片源失败时只写一条日志（`stream: Failed to open ...`）走 `stream.log`，
  /// 不发 native error 事件。于是片源打不开时既没有换路重试、也没有任何错误上报，
  /// 界面上就只剩一个永远转的圈（用户报的「点进去一直在加载」就是这个）。
  /// 改成看门狗：规定时间内没有等到 `initialized` 就先换路重试，
  /// 两条路都试过还是不行就明确报错，让界面能显示「播放失败 + 重试」。
  void _watchTransport(int playerId, Player player, DataSource dataSource) {
    if (dataSource.sourceType != DataSourceType.network) return;
    if (_transports[playerId] == null) return;
    _transportTimers.remove(playerId)?.cancel();
    _transportTimers[playerId] = Timer(_transportSwitchDelay, () => unawaited(_switchTransport(playerId, player, dataSource)));
  }

  /// 首帧前最多等多久就认为这条传输方式不行。正常片源初始化只要 1~4 秒。
  static const _transportSwitchDelay = Duration(seconds: 15);

  Future<void> _switchTransport(int playerId, Player player, DataSource dataSource) async {
    if (_completers[playerId]?.isCompleted ?? true) return;
    if (!identical(_players[playerId], player)) return;
    final transport = _transports[playerId];
    if (transport == null) return;
    final (host, useProxy) = transport;
    final alternateUsesProxy = !useProxy;
    final alternateProxy = alternateUsesProxy ? _availableProxy : null;
    // 换过两条路还是开不出来，或压根没有另一条路：明确报错，
    // 让界面能显示「播放失败 + 重试」，而不是一直转圈。
    if ((_transportSwitches[playerId] ?? 0) >= 2 || (alternateUsesProxy && alternateProxy == null)) {
      _transportTimers.remove(playerId)?.cancel();
      _hostUsesProxy.remove(host);
      _streamControllers[playerId]?.addError(
        PlatformException(code: '', message: 'stream open timed out: ${dataSource.uri}'),
      );
      return;
    }
    _transportSwitches[playerId] = (_transportSwitches[playerId] ?? 0) + 1;
    _transports[playerId] = (host, alternateUsesProxy);
    try {
      await (player.platform as NativePlayer).setProperty('http-proxy', alternateProxy ?? '');
      if ((_completers[playerId]?.isCompleted ?? true) || !identical(_players[playerId], player)) return;
      await player.open(Media(dataSource.uri!, httpHeaders: dataSource.httpHeaders), play: false);
    } catch (_) {}
    _watchTransport(playerId, player, dataSource);
  }

  /// 取「自定义参数」里的属性名，非 `key=value` 形式一律视为无效。
  static String? _parameterName(String parameter) {
    final separator = parameter.indexOf('=');
    if (separator <= 0) return null;
    return parameter.substring(0, separator).trim();
  }

  /// 网络源使用纯内存缓冲并优化解复用、精准 Seek 丢帧与断流快连参数。
  ///
  /// 1. 严格保留 `demuxer-readahead-secs=60`（卡死看门狗依赖它），并配 `64MiB` 后向缓冲；
  /// 2. 开启 `hr-seek-framedrop=yes` 加速精确 Seek，追加 FFmpeg `multiple_requests` 与断流快连，
  ///    且用 `change-list append` 绝不覆盖 `protocol_whitelist`。
  Future<void> _applyStreamTuning(
    NativePlayer native, {
    bool appendLavfOptions = true,
  }) async {
    await Future.wait([
      native.setProperty('demuxer-readahead-secs', '60').catchError((_) {}),
      native.setProperty('demuxer-max-back-bytes', '67108864').catchError((_) {}),
      native.setProperty('hr-seek-framedrop', 'yes').catchError((_) {}),
      native.setProperty('network-timeout', '15').catchError((_) {}),
      native.setProperty('demuxer-lavf-probesize', '1048576').catchError((_) {}),
      native.setProperty('demuxer-lavf-analyzeduration', '1.5').catchError((_) {}),
      if (appendLavfOptions)
        for (final opt in const [
          'fflags=+fastseek',
          'multiple_requests=1',
          'reconnect=1',
          'reconnect_streamed=1',
          'reconnect_delay_max=2',
        ])
          native
              .command(['change-list', 'demuxer-lavf-o', 'append', opt])
              .catchError((_) {}),
    ]);
  }

  /// libmpv 的 `gpu-api`：默认的 ANGLE（OpenGL ES 3.0）不支持 compute shader，
  /// 切到 Vulkan / D3D11 才有（这是收录 ArtCNN 的前置条件）。
  ///
  /// mpv 把它当成视频输出的初始化参数，晚于首帧再设不会生效，所以只在建播放器时写一次。
  Future<void> _applyGpuApi(NativePlayer native, AppSettings settings) async {
    final value = switch (settings.gpuApi) {
      MpvGpuApi.auto => null,
      MpvGpuApi.vulkan => 'vulkan',
      MpvGpuApi.d3d11 => 'd3d11',
    };
    if (value == null) return;
    try {
      await native.setProperty('gpu-api', value);
    } catch (error) {
      debugPrint('[player] gpu-api=$value failed: $error');
    }
  }

  /// 持久化 mpv 的 GLSL 着色器编译缓存，避免每次新建播放器或切清晰度重编 Anime4K 阻塞 GPU 半秒。
  ///
  /// media_kit 创建 libmpv 时关闭了配置文件加载，默认不落盘着色器缓存；开启后
  /// 增强档两个 145KB/148KB 的 CNN 模型只需首次编译一次，后续直接命中二进制缓存。
  Future<void> _applyShaderCache(NativePlayer native, AppSettings settings) async {
    final overridden = settings.customParameters.map(_parameterName).whereType<String>().toSet();
    final cacheDir = await ShaderService.ensureCacheDirectory();
    if (cacheDir == null) return;
    try {
      if (!overridden.contains('gpu-shader-cache')) {
        await native.setProperty('gpu-shader-cache', 'yes');
      }
      if (!overridden.contains('gpu-shader-cache-dir')) {
        await native.setProperty('gpu-shader-cache-dir', cacheDir.path);
      }
    } catch (error) {
      debugPrint('[player] gpu-shader-cache failed: $error');
    }
  }

  Future<void> _applyCustomParameters(NativePlayer native, AppSettings settings) async {
    for (final parameter in settings.customParameters) {
      final name = _parameterName(parameter);
      if (name == null) continue;
      try {
        await native.setProperty(name, parameter.substring(parameter.indexOf('=') + 1).trim());
      } catch (_) {}
    }
  }

  /// 把 media_kit 无条件下发的「移动端省电」画质选项改回 mpv 的 high-quality 取向。
  ///
  /// media_kit 创建播放器时会写 `scale` / `dscale` = bilinear、`dither` = no、
  /// `correct-downscaling` / `linear-downscaling` / `sigmoid-upscaling` = no、
  /// `hdr-compute-peak` = no（见其 `real.dart` 的 `_create`）。这些在桌面端纯属降质：
  /// `dscale=bilinear` 降采样会糊且闪；`dither=no` 让渐变与 10bit 转 8bit 出色带；
  /// `sigmoid-upscaling=no` 会让 EWA 缩放器完全失去抗振铃（
  /// `scale-antiring` 对 vo_gpu 的极坐标 EWA 缩放器本来就不起作用）。
  ///
  /// 只在开启「超分辨率」时改，「关闭」档不碰，默认播放的开销与观感保持不变；
  /// 用户在「自定义参数」里显式写过的项一律以用户为准。
  ///
  /// 注意这些全程依赖「mpv 真的需要缩放」：`scaler-resizes-only` 默认开启，
  /// 不变形时并不会额外耗时，所以界面层必须把显示尺寸交给它（见 [setVideoOutputSize]），
  /// 否则这一组选项等于没开。
  Future<void> _applyDesktopQuality(NativePlayer native, AppSettings settings) async {
    final overridden = settings.customParameters.map(_parameterName).whereType<String>().toSet();
    final options = {
      // 播放期间也能修改自定义参数，切档时以最新的缩放器为准。
      'scale': PlayerSuperResolution.expectedScale(settings),
      'scale-antiring': '0.6',
      'dscale': 'mitchell',
      'dither': 'fruit',
      'correct-downscaling': 'yes',
      'linear-downscaling': 'yes',
      'sigmoid-upscaling': 'yes',
      // mpv 默认关闭，而番剧的平坦渐变最容易出色带，值得为它付这点开销。
      'deband': 'yes',
      // 恢复 mpv 默认值：本应用的上下文是 GLES 3.0，mpv 会自行判定不可用而跳过。
      'hdr-compute-peak': 'auto',
    };
    await Future.wait([
      for (final entry in options.entries)
        if (entry.key == 'scale' || !overridden.contains(entry.key))
          native.setProperty(entry.key, entry.value).catchError((_) {}),
    ]);
  }

  final _openingSwitchIds = <int>{};

  Future<void> _applySuperResolution(
    int playerId,
    NativePlayer native,
    AppSettings config, {
    bool created = false,
    bool colorOnly = false,
  }) async {
    final resolution = _superResolution[playerId];
    if (resolution == null) return;
    final previous = resolution.value;
    await resolution.apply(config, (mode) async {
      final changeScale = !colorOnly || resolution.value != mode;
      if (changeScale && mode != SuperResolutionMode.off) {
        await _applyDesktopQuality(native, config);
      }
      if (!identical(_superResolution[playerId], resolution)) return false;
      final synced = await _syncShaders(
        native,
        config,
        allowSuperResolution: mode != SuperResolutionMode.off,
        checkFiles: changeScale,
        forceClearIfEmpty: !created,
      );
      if (!identical(_superResolution[playerId], resolution)) return false;
      final confirmed = synced && (mode != SuperResolutionMode.natural ||
          PlayerSuperResolution.matchesScale(config, await native.getProperty('scale').catchError((_) => '')));
      if (!identical(_superResolution[playerId], resolution)) return false;
      if (!confirmed && mode != SuperResolutionMode.off) {
        // 切档失败时撤掉上一个档位，调色仍走原来的合成路径。
        await _syncShaders(native, config, allowSuperResolution: false);
        if (!identical(_superResolution[playerId], resolution)) return false;
        await _resetDesktopQuality(native, config);
        return false;
      }
      if (changeScale && !created && mode == SuperResolutionMode.off) {
        await _resetDesktopQuality(native, config);
      }
      return confirmed;
    });
    // 切源恢复和调色也可能改变生效档位，冷却后按确认结果补调尺寸。
    if (identical(_superResolution[playerId], resolution) && resolution.value != previous) {
      _holdResizes(playerId);
    }
  }

  /// 把 [_applyDesktopQuality] 改过的选项恢复成 media_kit 的默认值。
  ///
  /// 就地切回「关闭」档时必须做这一步，否则上一个档位留下的缩放器/抖动设置会一直生效。
  Future<void> _resetDesktopQuality(NativePlayer native, AppSettings settings) async {
    final overridden = settings.customParameters.map(_parameterName).whereType<String>().toSet();
    const options = {
      'scale': 'bilinear',
      'scale-antiring': '0',
      'dscale': 'bilinear',
      'dither': 'no',
      'correct-downscaling': 'no',
      'linear-downscaling': 'no',
      'sigmoid-upscaling': 'no',
      'deband': 'no',
      'hdr-compute-peak': 'no',
    };
    await Future.wait([
      for (final entry in options.entries)
        if (!overridden.contains(entry.key))
          native.setProperty(entry.key, entry.value).catchError((_) {}),
    ]);
  }

  VideoControllerConfiguration _videoConfiguration(AppSettings settings) {
    final acceleration = settings.hardwareAcceleration;
    // Windows 桌面端 `media_kit_video` 必须使用默认 `vo=libmpv` 将画面渲染进 Flutter 纹理；
    // 若下发 `vo=gpu` / `vo=gpu-next` 会脱离 render API 导致黑屏或弹出独立原生窗口。
    return VideoControllerConfiguration(
      vo: null,
      // 这个开关在 media_kit 里同时控制 GPU 渲染；不能只跟着硬解开关走。
      // 硬解仍按用户设置，GPU 渲染始终启用，失败时 media_kit 自动回退软件渲染。
      enableHardwareAcceleration: true,
      hwdec: acceleration ? settings.hardwareDecoder : 'no',
    );
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    if (_streamControllers[playerId] == null) {
      throw StateError('VideoPlayer for playerId $playerId is not found, Check if its disposed.');
    }
    return _streamControllers[playerId]!.stream;
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {
    final playlistMode = looping ? PlaylistMode.single : PlaylistMode.none;
    return _players[playerId]?.setPlaylistMode(playlistMode);
  }

  @override
  Future<void> play(int playerId) async {
    return _players[playerId]?.play();
  }

  @override
  Future<void> pause(int playerId) async {
    return _players[playerId]?.pause();
  }

  @override
  Future<void> setVolume(int playerId, double volume) async {
    return _players[playerId]?.setVolume(volume * 100);
  }

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    return _players[playerId]?.seek(position);
  }

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {
    final player = _players[playerId];
    if (player == null) return;
    try {
      await player.setRate(speed);
    } catch (_) {}
  }

  @override
  Future<Duration> getPosition(int playerId) async {
    return _players[playerId]?.platform?.state.position ?? Duration.zero;
  }

  @override
  Widget buildView(int playerId) {
    if (_videoControllers[playerId] == null) {
      throw StateError('VideoPlayer for playerId $playerId is not found, Check if its disposed.');
    }
    final controller = _videoControllers[playerId]!;
    return LayoutBuilder(builder: (context, constraints) {
      final area = VideoOutputArea.maybeOf(context);
      updateOutputArea(playerId, area?.size ?? Size.zero, area?.fill ?? false);
      return Video(
        key: ValueKey(controller),
        controller: controller,
        wakelock: false,
        controls: NoVideoControls,
        fill: const Color(0x00000000),
        pauseUponEnteringBackgroundMode: false,
        resumeUponEnteringForegroundMode: false,
      );
    });
  }

  /// 由界面层在每次布局变化时调用：记录播放区域信息并按需调整 mpv 的输出尺寸。
  void updateOutputArea(int playerId, Size size, bool fill) {
    final area = (size, fill);
    if (_outputAreas[playerId] == area) return;
    _outputAreas[playerId] = area;
    // 拖窗口时尺寸会连续变化，稍缓一下，避免每帧重建渲染表面（会卡）。
    _outputSizeTimers.remove(playerId)?.cancel();
    _outputSizeTimers[playerId] = Timer(const Duration(milliseconds: 150), () {
      _outputSizeTimers.remove(playerId);
      _refreshOutputSize(playerId);
    });
  }

  /// 根据播放区域与当前视频尺寸算出目标输出尺寸，与上次不同时才真正下发。
  ///
  /// 未开启增强档（或视频尺寸还没就绪）时目标为 `null`，即恢复「跟随视频原始分辨率」——
  /// 那是默认行为，也是开销最低的路径。
  void _refreshOutputSize(int playerId) {
    if (_players[playerId] == null || _videoControllers[playerId] == null) return;
    final target = _targetSizeFor(playerId);
    if (_matchesOutputSize(playerId, target)) {
      _resizeRetryTimers.remove(playerId)?.cancel();
      _resizeRetryCounts.remove(playerId);
      return;
    }
    if (!_canResizeNow(playerId)) {
      // 现在改尺寸不安全（刚起播 / 在缓冲 / 着色器链刚换），过会儿再补。
      _scheduleResizeRetry(playerId);
      return;
    }
    unawaited(_applyOutputSize(playerId, target));
  }

  /// 目标输出尺寸，切回原始分辨率时用无参数调用重置。
  (int, int)? _targetSizeFor(int playerId, {AppSettings? switchingTo}) {
    if (_lightweightPlayers.contains(playerId)) return null;
    final controller = _videoControllers[playerId];
    if (controller == null) return null;
    final state = controller.player.state;
    final videoWidth = state.width ?? 0;
    final videoHeight = state.height ?? 0;
    if (videoWidth < 1 || videoHeight < 1) return null;
    if (_superResolution[playerId]?.enhanceOutput(switchingTo: switchingTo) != true) return null;
    // 4K 及以上片源不做任何放大：它本身就是最清晰的输入，超分放大只是把 8.2M
    // 像素的纹理再交给着色器链 —— 收益几乎为零，却是显存与纹理尺寸最重的组合。
    // 2026-12-12 的崩溃转储就落在这里（见 [_outputSizeFor] 的说明）。
    // 同样用片源原始尺寸判（见 [isUhdSize] 说明）：state.width 来自
    // videoParams.dw（宽高比校正后），2160p 未必到 3840。
    if (math.max(state.videoParams.w ?? 0, state.videoParams.h ?? 0) >= 3840) {
      return null;
    }
    final target = _outputSizeFor(playerId, videoWidth, videoHeight);
    // 目标等于视频原始尺寸时不需要下发：那本来就是播放内核的默认状态。
    // 多下发一次只会白白重建一次渲染表面，而实测「先按放大倍数、再改回原尺寸」
    // 这种往返在增强档的着色器链路下会把播放直接搞崩。
    return target.$1 == videoWidth && target.$2 == videoHeight ? null : target;
  }

  /// 现在能不能改渲染尺寸？
  ///
  /// 实测（mpv 0.36 + media_kit_video 2.0.1 + ANGLE）：**改渲染尺寸必须避开重着色器链的编译**。
  /// 两件事撞在一起时 ANGLE 表面会被重建、mpv 的渲染上下文随即坏掉，日志里留下
  /// `mpv_render_context_render() not being called or stuck.`，之后画面永久停在转圈、
  /// 声音却照旧（渲染线程死了，音频线程不受影响）——用户看到的就是「卡死、没法操作」。
  /// 播放和暂停都要等画面稳定 1.5 秒，避开缓冲、切源和着色器冷却期。
  bool _canResizeNow(int playerId) {
    final player = _players[playerId];
    if (player == null) return false;
    final holdUntil = _resizeHoldUntil[playerId];
    if (holdUntil != null) {
      if (DateTime.now().isBefore(holdUntil)) return false;
      _resizeHoldUntil.remove(playerId);
    }
    final state = player.state;
    if (state.buffering || state.completed || _openingSwitchIds.contains(playerId)) return false;
    if (!state.playing && (_videoControllers[playerId]?.rect.value?.width ?? 0) <= 1) return false;
    final since = _stableSince[playerId];
    if (since == null) return false;
    if (DateTime.now().difference(since) < const Duration(milliseconds: 1500)) {
      return false;
    }
    // 两次改尺寸之间至少隔 3 秒。
    //
    // 2026-12-12 的日志：全屏下换片源时 `videoParams` 变化、`updateOutputArea`
    // 与全屏切换三个触发源挤在一起，1.7 秒内连续三次重建渲染表面
    // （`Resize 0×0` → `1440×2596` → `1430×2578`），之后画面不再更新、声音照旧 ——
    // 用户看到的就是「界面消失、只剩声音」。渲染表面重建是重操作，连续做几次
    // 就会把上下文搞坏。
    // 间隔按**全局**算而不是按 playerId：换片源会新建播放器，新 playerId 没有
    // 历史，按 playerId 记就拦不住它 —— 2026-12-12 的日志里 handle B 正是
    // 1.9 秒内连续三次重建表面、然后画面不再更新。
    if (DateTime.now().difference(_lastResizeAt) < const Duration(seconds: 3)) {
      return false;
    }
    return true;
  }

  /// 改尺寸现在不安全，过 500ms 再看一次（最多 30s）。
  void _scheduleResizeRetry(int playerId) {
    if (_resizeRetryTimers.containsKey(playerId)) return;
    final attempt = (_resizeRetryCounts[playerId] ?? 0) + 1;
    _resizeRetryCounts[playerId] = attempt;
    if (attempt > 60) return;
    _resizeRetryTimers[playerId] = Timer(const Duration(milliseconds: 500), () {
      _resizeRetryTimers.remove(playerId);
      _refreshOutputSize(playerId);
    });
  }

  /// 在接下来的这段时间内不要改渲染尺寸（用于着色器链刚换上的编译期）。
  void _holdResizes(int playerId, [Duration duration = const Duration(seconds: 3)]) {
    _resizeHoldUntil[playerId] = DateTime.now().add(duration);
    _resizeRetryTimers.remove(playerId)?.cancel();
    _resizeRetryCounts.remove(playerId);
    // 冷却结束后主动重算一次，不依赖外部事件来触发。
    _resizeRetryTimers[playerId] = Timer(duration, () {
      _resizeRetryTimers.remove(playerId);
      _refreshOutputSize(playerId);
    });
  }

  /// 目标输出尺寸：按界面层给出的播放区域换算。
  ///
  /// 界面层还没报上区域时返回视频原始尺寸（即不下发任何尺寸），不做凭空的倍数猜测——
  /// 那样会让每次加载都多走一次「放大→改回」的往返，既白重建渲染表面又很危险。
  (int, int) _outputSizeFor(int playerId, int videoWidth, int videoHeight) {
    final area = _outputAreas[playerId];
    if (area == null || area.$1.width < 1 || area.$1.height < 1) return (videoWidth, videoHeight);
    // 渲染尺寸要与视频宽高比一致，否则会把黑边烘进纹理；裁剪/拉伸模式按「铺满」算。
    final box = area.$1;
    final factor = (area.$2 ? math.max(box.width / videoWidth, box.height / videoHeight) : math.min(box.width / videoWidth, box.height / videoHeight)).clamp(1.0, 3.0);
    var width = (videoWidth * factor).round();
    var height = (videoHeight * factor).round();
    // 渲染纹理的上限。
    //
    // 超分开着时收到 1440p，不开时保持 4K：2026-12-12 的崩溃转储显示
    // `flutter_windows!InternalFlutterGpu_Texture_InitializeFromImage`
    // 在 `FAST_FAIL_FATAL_APP_EXIT`（0xc0000409）上终止 —— 退出全屏时渲染尺寸
    // 从 4K 改回窗口尺寸，media_kit 重建渲染表面，Flutter 引擎初始化新纹理时
    // 主动 fastfail。日志里崩溃前最后一条正是 `VideoOutput.Resize 2130×3840`。
    //
    // 超分的着色器链（增强档两个 VL 模型各 145KB / 148KB）在 8.2M 像素上跑，
    // 显存与纹理尺寸都是最重组合 —— 降到 1440p 直接减掉一半压力。
    // 关闭时上层直接恢复原始尺寸，不进入增强预算计算。
    const budget = 2560 * 1440;
    if (width * height > budget) {
      final shrink = math.sqrt(budget / (width * height));
      width = (width * shrink).round();
      height = (height * shrink).round();
    }
    return (width, height);
  }

  /// 真正把尺寸下发给 media_kit。
  ///
  /// `NativeVideoController.setSize` 在「与上次请求相同」时会直接跳过，而 media_kit
  /// 自己会在 videoParams 变化时把原生尺寸改回视频原始尺寸（并不更新它自己的记录），
  /// 所以这里先下发一次不带参数的调用重置记录（原生侧本来就是视频尺寸，属空操作），
  /// 再下发目标尺寸，保证每次都能真正生效。
  Future<bool> _applyOutputSize(int playerId, (int, int)? target) async {
    final controller = _videoControllers[playerId];
    if (controller == null) return false;
    _resizeRetryTimers.remove(playerId)?.cancel();
    final size = _appliedSizes.putIfAbsent(playerId, VideoOutputSize.new);
    if (size.matches(target)) return false;
    _lastResizeAt = DateTime.now();
    AppLogger.instance.info(
      'setSize player=$playerId target=${target == null ? 'null(跟随原始)' : '${target.$1}x${target.$2}'}',
      tag: 'player',
    );
    try {
      final applied = await size.apply(
        target,
        setSize: controller.setSize,
        isCurrent: () => identical(_videoControllers[playerId], controller),
      );
      if (applied) {
        _resizeRetryCounts.remove(playerId);
        final native = controller.player.platform;
        if (native is NativePlayer) await _refreshPausedFrame(playerId, native);
      }
      return applied;
    } catch (error) {
      AppLogger.instance.warning('调整输出尺寸失败: $error', tag: 'player');
      if (_videoControllers[playerId] == controller) _scheduleResizeRetry(playerId);
      return false;
    }
  }

  /// 等原生侧真的重建完渲染表面。
  ///
  /// media_kit 重建表面后会下发新的纹理 id，用它当「表面已就绪」的信号，
  /// 这样才能保证「改尺寸」和「换着色器链」在时间上真正错开。
  Future<void> _waitForTextureChange(VideoController controller, int? previous, Duration timeout) async {
    if (controller.id.value != previous) return;
    final completer = Completer<void>();
    void listener() {
      if (controller.id.value != previous && !completer.isCompleted) completer.complete();
    }

    controller.id.addListener(listener);
    try {
      await completer.future.timeout(timeout);
    } catch (_) {
      // 超时就不等了：宁可不改尺寸，也不能把链的切换无限推迟。
    } finally {
      controller.id.removeListener(listener);
    }
  }

  /// 兜底看门狗：渲染上下文万一还是坏了，通报界面层重载。
  ///
  /// 判据见 [shouldCountAsStalled]（纯函数，单测在 test/stall_watchdog_test.dart）。
  /// 要点是必须**真的播稳过**（[_readyAt]）才允许动手，否则刚加载出来就会自己
  /// 重载一遍——那是用户报的「过几秒画面重新加载」。
  void _checkStall(int playerId) {
    if (_lightweightPlayers.contains(playerId)) return;
    final player = _players[playerId];
    if (player == null) return;
    final state = player.state;
    // 两类卡死分别判定（见 [shouldCountAsStalled] / [shouldCountAsFrozen]）。
    final stalled = shouldCountAsStalled(
      // 从没播稳过（还在开播缓冲）= 不是画面卡死。
      ready: _readyAt[playerId] != null,
      playing: state.playing,
      buffering: state.buffering,
      bufferAhead: state.buffer - state.position,
    );
    // 「在播但位置不动」：与上次采样比。暂停时位置不动是正常的，
    // 所以只在 playing 时才判。
    final lastPosition = _lastSampledPosition[playerId];
    final frozen = lastPosition != null &&
        shouldCountAsFrozen(
          playing: state.playing,
          positionDelta: state.position - lastPosition,
        );
    _lastSampledPosition[playerId] = state.position;

    if (!stalled && !frozen) {
      _stallSeconds[playerId] = 0;
      return;
    }
    final seconds = (_stallSeconds[playerId] ?? 0) + 2;
    _stallSeconds[playerId] = seconds;
    if (seconds < 6 || _stallRecovered[playerId] == true) return;
    _stallRecovered[playerId] = true;
    AppLogger.instance.warning(
      '检测到播放卡死（${stalled ? '画面不更新' : '位置不前进'}），通知界面层重载',
      tag: 'player',
    );
    onVideoOutputStalled?.call();
  }

  /// 在活着的播放器上就地切换「超分辨率」档位（不重建播放器）。
  ///
  /// 以前的做法是「改设置 + 重建播放器」，那会让新实例的**重着色器链编译**与
  /// **渲染表面重建**挤在同一瞬间，实测会把 mpv 的渲染上下文搞坏；而且重建过程本身
  /// 必然出现一次转圈。就地切换后两件事都被拆开：先让尺寸落地（此时链还是旧的、
  /// 管线是热的、不涉及编译），确认表面真的重建完（纹理 id 变化）再换链，
  /// 换完链再压住尺寸几秒不让它被打扰。
  Future<void> _switchSuperResolution() async {
    for (final playerId in _players.keys.toList(growable: false)) {
      if (_lightweightPlayers.contains(playerId)) continue;
      final controller = _videoControllers[playerId];
      final native = _players[playerId]?.platform;
      if (controller == null || native is! NativePlayer) continue;
      _beginSwitchingQuality(playerId);
      try {
        final target = _targetSizeFor(playerId, switchingTo: settings);
        if (!_matchesOutputSize(playerId, target) && _canResizeNow(playerId)) {
          _holdResizes(playerId);
          final previous = controller.id.value;
          if (await _applyOutputSize(playerId, target)) {
            await _waitForTextureChange(controller, previous, const Duration(seconds: 2));
          }
        }
        // 尺寸没变（或现在不适合改尺寸）：直接换链，尺寸留给 _refreshOutputSize
        // 在播放稳下来之后自己补上。
        if (!identical(_videoControllers[playerId], controller)) continue;
        await _applySuperResolution(playerId, native, settings);
        if (identical(_videoControllers[playerId], controller)) {
          _holdResizes(playerId);
        }
      } finally {
        // 没进缓冲就说明没有重编译（或已瞬间完成），提示条可以立刻收。
        if (!(_players[playerId]?.state.buffering ?? false)) _endSwitchingQuality(playerId);
      }
    }
  }

  /// 标记「正在改画质」：这段时间压掉内核上报的缓冲事件，并让界面显示提示条。
  ///
  /// [timeout] 是兜底：万一内核没有上报缓冲结束，也不会让提示条一直挂着。
  void _beginSwitchingQuality(int playerId, [Duration timeout = const Duration(seconds: 20)]) {
    _switchingQuality[playerId] = true;
    switchingSuperResolution.value = true;
    _switchingTimers.remove(playerId)?.cancel();
    _switchingTimers[playerId] = Timer(timeout, () => _endSwitchingQuality(playerId));
  }

  void _endSwitchingQuality(int playerId) {
    _switchingTimers.remove(playerId)?.cancel();
    if (_switchingQuality.remove(playerId) != null) {
      switchingSuperResolution.value = _switchingQuality.isNotEmpty;
    }
  }

  /// 就地切换「超分辨率」档位（供播放页调用）。
  ///
  /// 返回 false 表示播放器未使用这套实现，
  /// 调用方应当退回「重建播放器」的老做法。
  static Future<bool> applySuperResolutionMode(SuperResolutionMode mode) async {
    final platform = VideoPlayerPlatform.instance;
    if (platform is! ConfiguredMediaKitVideoPlayer) return false;
    // 先让本类的设定与调用方一致，避免依赖设置流的更新时机。
    settings = settings.copyWith(superResolutionMode: mode);
    if (platform._players.isEmpty) return true;
    await platform._qualityUpdates.schedule(platform._switchSuperResolution);
    return true;
  }

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) => Future.value();

  @override
  Future<void> setWebOptions(int playerId, VideoPlayerWebOptions options) => Future.value();

  void _initialize(int playerId) {
    // 不能用「订阅列表非空」当作「已初始化」的标志：平台层自己也会往同一个列表里挂
    // 监听（见 `create()` 里用于重算输出尺寸的 `videoParams` 监听）。一旦那样，本方法
    // 会直接返回，`initialized` 事件永远发不出去 —— 表现为播放页一直转圈、不自动播放。
    // 改用「初始化完成时才 complete 的 Completer」判断。
    if (_completers[playerId]?.isCompleted ?? true) return;

    final player = _players[playerId];
    final completer = _completers[playerId];
    final streamController = _streamControllers[playerId];
    final streamSubscriptions = _streamSubscriptions[playerId];

    if (player == null ||
        completer == null ||
        streamController == null ||
        streamSubscriptions == null) {
      return;
    }

    int? width;
    int? height;
    Duration? duration;

    bool isActive() => identical(_streamControllers[playerId], streamController) &&
        !streamController.isClosed;

    void notify() {
      if (isActive() && !completer.isCompleted) {
        if (width != null && height != null && duration != null) {
          streamController.add(
            VideoEvent(
              eventType: VideoEventType.initialized,
              size: Size((width ?? 0) * 1.0, (height ?? 0) * 1.0),
              duration: player.state.duration,
            ),
          );
          completer.complete();
          _stableSince.putIfAbsent(playerId, DateTime.now);
          // 首播初始化完成后立即复位 `start=none`，防止单集循环回到续播秒数而非 00:00。
          if (player.platform case final NativePlayer native) {
            unawaited(native.setProperty('start', 'none').catchError((_) {}));
          }
          // 开了张：这次用的传输方式确实可行，记下来供同主机的后续片源直接用。
          _transportTimers.remove(playerId)?.cancel();
          final transport = _transports[playerId];
          if (transport != null) _hostUsesProxy[transport.$1] = transport.$2;
        }
      }
    }

    streamSubscriptions.add(
      player.stream.duration.listen((event) {
        if (event > Duration.zero) {
          duration = event;
          notify();
        }
      }),
    );
    streamSubscriptions.add(
      player.stream.videoParams.listen((event) {
        // 优先使用宽高比校正后的 dw/dh；当 mpv 已解出原始轨道宽高 w/h 时不再干等
        // 首帧着色器编译完成后的 dw/dh，避免初始化平白多等数秒黑屏。
        final w = (event.dw ?? 0) > 0 ? event.dw : event.w;
        final h = (event.dh ?? 0) > 0 ? event.dh : event.h;
        if ((w ?? 0) > 0 && (h ?? 0) > 0) {
          width = w;
          height = h;
          notify();
        }
      }),
    );
    streamSubscriptions.add(
      player.stream.tracks.listen((event) {
        if (event.video.length == 2 && event.audio.length > 2) {
          width = 0;
          height = 0;
          notify();
        }
      }),
    );
    streamSubscriptions.add(
      player.stream.playing.listen((event) async {
        await completer.future;
        if (isActive()) {
          streamController.add(VideoEvent(eventType: VideoEventType.isPlayingStateUpdate, isPlaying: event));
        }
      }),
    );
    streamSubscriptions.add(
      player.stream.completed.listen((event) async {
        await completer.future;
        if (event && isActive()) {
          streamController.add(VideoEvent(eventType: VideoEventType.completed));
        }
      }),
    );
    streamSubscriptions.add(
      player.stream.buffering.listen((event) async {
        await completer.future;
        if (!isActive()) return;
        // 改画质要重新编译着色器链（重档位好几秒），内核会短暂进入缓冲状态：
        // 那不是网络加载，也不是卡死（音频一直在放），上报出去界面就会弹个转圈。
        if (event && (_switchingQuality[playerId] ?? false)) return;
        streamController.add(
          VideoEvent(eventType: event ? VideoEventType.bufferingStart : VideoEventType.bufferingEnd),
        );
      }),
    );
    streamSubscriptions.add(
      player.stream.buffer.listen((event) async {
        await completer.future;
        if (isActive()) {
          streamController.add(
            VideoEvent(
              eventType: VideoEventType.bufferingUpdate,
              buffered: [DurationRange(Duration.zero, event)],
            ),
          );
        }
      }),
    );
    streamSubscriptions.add(
      player.stream.log.listen((entry) {
        if (entry.level == 'error' || entry.level == 'fatal') {
          AppLogger.instance.warning(
            'mpv[${entry.prefix}] ${entry.text.trim()}',
            tag: 'player',
          );
        }
      }),
    );
    streamSubscriptions.add(
      player.stream.error.listen((event) {
        // 绝不能在这里 `await completer.future`：初始化期间 mpv 报出的 `Failed to open`
        // 会被整整憋到 20 秒超时 dispose 时才释放，既掩盖真实原因，又让用户白等。
        AppLogger.instance.warning('mpv error: $event', tag: 'player');
        // 缺 speechnorm 的 libmpv：setProperty 不报错、getProperty 读回也正常，
        // 只有这条 event 才知道滤镜被丢弃。登记后 UI 会把开关置灰并说明原因。
        //
        // 日志里不写死体积：随包的 libmpv 换过几次（101MB 的完整版 → 42MB 的
        // mpv-build-lite 构建），写死数字的提示会跟着过时、误导排查的人。
        if (event.toString().contains(_audioFilterFailureMarker)) {
          markAudioFilterRejected();
          AppLogger.instance.warning(
            '对白增强不可用：当前加载的 libmpv-2.dll 缺少 speechnorm 音频滤镜。'
            '构建时由 tools/patch-libmpv.ps1 替换该 DLL，'
            '核对它下载的那份是否含该滤镜（见 docs/libmpv-slim-build.md）。',
            tag: 'player',
          );
        }
        if (!completer.isCompleted) {
          final source = _networkSources[playerId];
          if (source != null && _transports.containsKey(playerId)) {
            _transportTimers.remove(playerId)?.cancel();
            unawaited(_switchTransport(playerId, player, source));
            return;
          }
        }
        if (isActive()) {
          _unhealthyPlayers.add(playerId);
          streamController.addError(PlatformException(code: '', message: event));
        }
      }),
    );
  }
}
