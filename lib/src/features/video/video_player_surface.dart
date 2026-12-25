import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import '../../core/window_chrome.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;
import '../../core/loading_indicators.dart';
import 'package:video_player/video_player.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../core/configured_media_kit_video_player.dart';
import '../../core/format_duration.dart';
import '../../core/playback_speed_policy.dart';
import '../../core/platform_service.dart';
import '../../core/player_hotkey_registry.dart';
import '../../core/settings.dart';
import '../../core/video_player_shutdown.dart';
import '../../domain/models/video.dart';
import '../settings/settings_controller.dart';
import '../shared/app_toast.dart';
import '../shared/press_scale.dart';
import 'android_cast_button.dart';
import 'floating_player.dart';
import 'player_overlay_surface.dart';
import 'player_wheel_guard.dart';
import 'video_player_controls.dart';

class VideoPlayerSurface extends ConsumerStatefulWidget {
  const VideoPlayerSurface({
    required this.controller,
    required this.quality,
    required this.video,
    required this.fullscreen,
    required this.onFullscreen,
    required this.onQualitySelected,
    required this.onSuperResolutionSelected,
    this.onBack,
    this.onHome,
    this.onPrevious,
    this.onNext,
    this.onEpisodeSelected,
    this.onFloat,
    this.onOpenSeparateWindow,
    this.hideTopBar = false,
    this.keyframes = const [],
    this.onKeyframes,
    this.onAddKeyframe,
    this.nextEpisodeTitle,
    this.autoNextCountdown,
    this.onCancelAutoNext,
    super.key,
  });
  final ValueListenable<VideoPlayerController?> controller;
  final ValueListenable<String?> quality;
  final VideoDetail video;
  final bool fullscreen;
  final Future<void> Function() onFullscreen;
  final ValueChanged<VideoSource> onQualitySelected;
  final ValueChanged<SuperResolutionMode> onSuperResolutionSelected;
  final VoidCallback? onBack;
  final VoidCallback? onHome;

  /// 应用内快捷键「上一集」（PgUp）要用；全局热键那条走 [PlaybackHotkeyTarget]。
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final ValueChanged<VideoCard>? onEpisodeSelected;

  /// 弹出系统级悬浮窗（独立窗口）。
  final VoidCallback? onFloat;
  final VoidCallback? onOpenSeparateWindow;

  /// 不画播放器自带的顶部条（返回 / 标题 / 更多）。独立播放窗口用它 —— 那边窗口
  /// 已经有一条浮在画面上的标题条，两条叠在一起会出现两个返回键和两行标题。
  final bool hideTopBar;
  final List<int> keyframes;
  final VoidCallback? onKeyframes;
  final VoidCallback? onAddKeyframe;

  /// 片尾连播倒计时提示：非空时在右下角浮出可取消/可立即跳转的下一集卡片。
  final String? nextEpisodeTitle;
  final int? autoNextCountdown;
  final VoidCallback? onCancelAutoNext;

  @override
  ConsumerState<VideoPlayerSurface> createState() => _VideoPlayerSurfaceState();
}

/// 滚轮调音量的单次步长：一个滚轮刻度 = 5%。
const double _volumeScrollStep = .05;

/// 把滚轮 delta 换算成「几个刻度」的参考量。
/// 一次事件最多按一个刻度计算，所以不管鼠标/引擎上报的每刻度 delta 是多少，
/// 一个刻度都稳定对应 5%；高精度滚轮的 delta 更小，按比例得到更细的步长。
const double _scrollUnitsPerNotch = 53;

class _VideoPlayerSurfaceState extends ConsumerState<VideoPlayerSurface> {
  /// 应用内快捷键的焦点节点：播放页 / 全屏播放器持有焦点时键位生效，
  /// 点进评论 / 搜索等文本框后事件不再路过这里，天然不误触。
  final FocusNode _focusNode = FocusNode(debugLabel: 'video-player-surface');
  bool _showControls = true;
  bool _controlsMounted = true;
  bool _controlsAnimateIn = false;

  void _setControlsVisible(bool v) {
    if (_showControls != v || (v && !_controlsMounted)) {
      setState(() {
        _showControls = v;
        if (v && !_locked) {
          _controlsAnimateIn = !_controlsMounted;
          _controlsMounted = true;
        }
      });
    }
    // 只有前台路由的播放器能控制标题栏：全屏是在旧播放页之上叠的新路由，
    // 底下那层的隐藏计时到点会把前台全屏的窗口按钮也一起藏掉，必须排除。
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    WindowChrome.visible.value = v;
  }

  bool _locked = false;

  /// 静音前的音量，取消静音时还原。
  double? _volumeBeforeMute;
  _DragDirection? _dragDirection;
  Duration? _seekStartPosition;
  Duration? _dragPreviewPosition;
  DateTime _lastDragSeekAt = DateTime.fromMillisecondsSinceEpoch(0);
  _Adjustment? _adjustment;
  Timer? _adjustmentTimer;
  Timer? _hideTimer;
  double? _speedBeforeLongPress;
  int _keySeekAccumulatedMs = 0;
  Timer? _rightHoldTimer;
  bool _rightHoldActive = false;
  bool _rightKeyDown = false;
  Duration? _abLoopA;
  Duration? _abLoopB;
  bool _showStatsOverlay = false;
  PlayerStatsSnapshot? _statsSnapshot;
  Timer? _statsTimer;

  // 停在按钮上时保留控制条，停在画面中间则按设置超时收起，给字幕让出空间。
  bool _pointerOnBar = false;

  /// 滚轮调音量后画面中央显示的白色音量提示（0~1，null 表示不显示）。
  double? _volumeHud;
  Timer? _volumeHudTimer;

  @override
  void initState() {
    super.initState();
    WindowChrome.visible.value = true;
    unawaited(PlaybackSpeedPolicy.initialize());
    PlayerWheelGuard.instance.addListener(_onGuardChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _restartTimer());
  }

  @override
  void dispose() {
    PlayerWheelGuard.instance.removeListener(_onGuardChanged);
    _focusNode.dispose();
    _hideTimer?.cancel();
    _volumeHudTimer?.cancel();
    _adjustmentTimer?.cancel();
    _rightHoldTimer?.cancel();
    _statsTimer?.cancel();
    super.dispose();
  }

  /// 有弹层挂着时把控制条钉住，没有弹层了才恢复隐藏计时。
  ///
  /// 弹层是从控制条上的按钮开出来的（`MenuAnchor` 就挂在控制条里）。鼠标一
  /// 离开画面挪到弹层上，`MouseRegion.onExit` 就把 `_pointerOnBar` 置回 false，
  /// 4 秒倒计时照常跑，时间到 `_showControls` 一变 false，控制条整棵子树从树里
  /// 消失，`MenuAnchor` 跟着卸载，弹层被顺手关掉 —— 用户看到的就是「选集自己
  /// 收回去」。所以只要有面板在，就不许开始倒计时。
  void _onGuardChanged() {
    if (!mounted) return;
    // 通知可能由别的 widget 的 build / dispose 阶段发出（面板被卸载时就是），
    // 那时直接 setState 会撞「setState() called during build」，推到帧末再改。
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _applyGuardState();
      });
      WidgetsBinding.instance.scheduleFrame();
      return;
    }
    _applyGuardState();
  }

  void _applyGuardState() {
    if (PlayerWheelGuard.instance.hasRegions) {
      _hideTimer?.cancel();
      if (!_showControls && !_locked) _setControlsVisible(true);
      return;
    }
    _restartTimer();
  }

  void _restartTimer() {
    _hideTimer?.cancel();
    // 指针停在控制条上时不安排隐藏，避免刚要去点按钮就消失。
    // 弹层开着的期间同样不安排 —— 控制条一消失，挂在它上面的菜单就跟着没了。
    if (!mounted || !_showControls || _locked || _pointerOnBar) return;
    if (PlayerWheelGuard.instance.hasRegions) return;
    final seconds =
        ref.read(settingsProvider).valueOrNull?.playerControlsTimeoutSeconds ??
        4;
    _hideTimer = Timer(Duration(seconds: seconds), () {
      if (mounted) _setControlsVisible(false);
    });
  }

  void _onBarHover(bool inside) {
    _pointerOnBar = inside;
    _restartTimer();
  }

  void _revealControls() {
    if (_locked) return;
    if (!_showControls) _setControlsVisible(true);
    _restartTimer();
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
    if (_locked) return;
    // 指针落在弹层（选集、清晰度……）上时整只让开：弹层是 Overlay 里的独立
    // 子树，不走这里的 hit test，但滚轮事件仍会顺着画面这张 Listener 过来。
    // 按区域判比抢 pointerSignalResolver 稳 —— 弹层内的列表滚到底后自己就
    // 不再注册了，那时抢的赢家会变成这里。
    if (PlayerWheelGuard.instance.blocks(event.position)) return;
    final controller = widget.controller.value;
    if (controller == null || !controller.value.isInitialized) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (resolved) {
      final scroll = resolved as PointerScrollEvent;
      // 上滚加、下滚减
      final step =
          (-scroll.scrollDelta.dy / _scrollUnitsPerNotch * _volumeScrollStep)
              .clamp(-_volumeScrollStep, _volumeScrollStep);
      if (step == 0) return;
      final next = (controller.value.volume + step).clamp(0.0, 1.0);
      if (next != controller.value.volume) {
        unawaited(controller.setVolume(next));
      }
      // 已经到顶 / 到底也要显示提示，让用户看到当前音量就是 100% 或 0%
      _showVolumeHud(next);
    });
  }

  void _showVolumeHud(double volume) {
    _volumeHudTimer?.cancel();
    setState(() => _volumeHud = volume);
    _volumeHudTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _volumeHud = null);
    });
  }

  void _tapVideo() {
    if (_locked) return;
    if (!_focusNode.hasPrimaryFocus) _focusNode.requestFocus();
    _togglePlayback();
    _revealControls();
  }

  // ---- 应用内快捷键（键位表见设置 → 快捷键，编解码在 PlayerHotkeyRegistry） ----
  //
  // 只在焦点落在播放器上时生效；与全局热键（GlobalHotkeys，窗口未激活也生效）
  // 是两套独立分发。Esc 退出全屏是所有播放器的铁律，不查键位表直接写死。

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    final controller = widget.controller.value;
    final bindings =
        ref.read(settingsProvider).valueOrNull?.hotkeyBindings ??
        const <String, String>{};
    final seekForwardBinding = PlayerHotkeyRegistry.bindingFor(
      bindings,
      PlayerHotkeyRegistry.seekForward,
    );
    final keyName = PlayerHotkeyRegistry.keyName(event.physicalKey);

    // 松开「快进」键：若已进入长按倍速则恢复原速；若短按未满阈值则立刻执行单次 +10s 快进。
    if (event is KeyUpEvent) {
      if (_rightKeyDown && keyName != null && seekForwardBinding.endsWith(keyName)) {
        _rightKeyDown = false;
        _rightHoldTimer?.cancel();
        _rightHoldTimer = null;
        if (_rightHoldActive) {
          _rightHoldActive = false;
          _longPress(false);
        } else if (controller != null && controller.value.isInitialized) {
          _seekBy(controller, const Duration(seconds: 10));
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    // 长按自动重复（KeyRepeatEvent）只对快退 / 音量有意义；播放暂停等
    // 单发动作忽略重复，避免按住空格疯狂开关。
    final repeat = event is KeyRepeatEvent;
    if (event is! KeyDownEvent && !repeat) return KeyEventResult.ignored;
    if (_locked) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape ||
        event.physicalKey == PhysicalKeyboardKey.escape) {
      if (!widget.fullscreen && floatingMiniMode.value) {
        if (!repeat) unawaited(exitMiniWindow());
        return KeyEventResult.handled;
      }
      if (!widget.fullscreen) return KeyEventResult.ignored;
      if (!repeat) widget.onFullscreen();
      return KeyEventResult.handled;
    }
    if (controller == null || !controller.value.isInitialized) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.mediaPlayPause) {
      if (!repeat) _togglePlayback();
      return KeyEventResult.handled;
    }

    // 桌面高频快捷控制：逐帧（./,）、倍速微调（[/]/\）、快速截屏（S）。
    final hardware = HardwareKeyboard.instance;
    final noMod = !hardware.isControlPressed &&
        !hardware.isAltPressed &&
        !hardware.isMetaPressed;
    if (noMod && !hardware.isShiftPressed) {
      if (event.physicalKey == PhysicalKeyboardKey.period) {
        unawaited(_stepFrame(controller, backward: false));
        return KeyEventResult.handled;
      }
      if (event.physicalKey == PhysicalKeyboardKey.comma) {
        unawaited(_stepFrame(controller, backward: true));
        return KeyEventResult.handled;
      }
      if (event.physicalKey == PhysicalKeyboardKey.bracketRight) {
        _nudgeSpeed(controller, 0.25);
        return KeyEventResult.handled;
      }
      if (event.physicalKey == PhysicalKeyboardKey.bracketLeft) {
        _nudgeSpeed(controller, -0.25);
        return KeyEventResult.handled;
      }
      if (event.physicalKey == PhysicalKeyboardKey.backslash) {
        if (!repeat) _setSpeedWithHud(controller, 1.0);
        return KeyEventResult.handled;
      }
      if (event.physicalKey == PhysicalKeyboardKey.keyS) {
        if (!repeat) unawaited(_captureScreenshot(controller));
        return KeyEventResult.handled;
      }
    }

    if (keyName == null) return KeyEventResult.ignored;
    final combo = PlayerHotkeyRegistry.formatCombo({
      if (hardware.isControlPressed) 'ctrl',
      if (hardware.isAltPressed) 'alt',
      if (hardware.isShiftPressed) 'shift',
      if (hardware.isMetaPressed) 'meta',
    }, keyName);

    if (combo ==
        PlayerHotkeyRegistry.bindingFor(
          bindings,
          PlayerHotkeyRegistry.playPause,
        )) {
      if (!repeat) _togglePlayback();
      return KeyEventResult.handled;
    }
    if (combo ==
        PlayerHotkeyRegistry.bindingFor(
          bindings,
          PlayerHotkeyRegistry.seekBackward,
        )) {
      _seekBy(controller, -const Duration(seconds: 10));
      return KeyEventResult.handled;
    }
    if (combo == seekForwardBinding) {
      // 长按快进键 300ms 进入临时高倍速（松手自动恢复），短按松开则执行 +10s 跳转。
      if (!repeat && !_rightKeyDown) {
        _rightKeyDown = true;
        _rightHoldActive = false;
        _rightHoldTimer?.cancel();
        _rightHoldTimer = Timer(AppMotion.dialog, () {
          if (!mounted || !_rightKeyDown) return;
          _rightHoldActive = true;
          _longPress(true);
        });
      }
      return KeyEventResult.handled;
    }
    if (combo ==
        PlayerHotkeyRegistry.bindingFor(
          bindings,
          PlayerHotkeyRegistry.volumeUp,
        )) {
      _nudgeVolume(controller, _volumeScrollStep);
      return KeyEventResult.handled;
    }
    if (combo ==
        PlayerHotkeyRegistry.bindingFor(
          bindings,
          PlayerHotkeyRegistry.volumeDown,
        )) {
      _nudgeVolume(controller, -_volumeScrollStep);
      return KeyEventResult.handled;
    }
    if (combo ==
        PlayerHotkeyRegistry.bindingFor(bindings, PlayerHotkeyRegistry.mute)) {
      if (!repeat) _toggleMute(controller);
      return KeyEventResult.handled;
    }
    if (combo ==
        PlayerHotkeyRegistry.bindingFor(
          bindings,
          PlayerHotkeyRegistry.fullscreen,
        )) {
      if (!repeat) widget.onFullscreen();
      return KeyEventResult.handled;
    }
    if (combo ==
        PlayerHotkeyRegistry.bindingFor(
          bindings,
          PlayerHotkeyRegistry.previousEpisode,
        )) {
      if (!repeat) widget.onPrevious?.call();
      return KeyEventResult.handled;
    }
    if (combo ==
        PlayerHotkeyRegistry.bindingFor(
          bindings,
          PlayerHotkeyRegistry.nextEpisode,
        )) {
      if (!repeat) widget.onNext?.call();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _seekBy(VideoPlayerController controller, Duration delta) {
    final duration = controller.value.duration;
    final position = controller.value.position;
    if (duration == Duration.zero) return;
    final rawTarget = position + delta;
    final target = rawTarget < Duration.zero
        ? Duration.zero
        : rawTarget > duration
        ? duration
        : rawTarget;
    controller.seekTo(target);
    // 连续按方向键时累加 delta 显示（如连按三次显示 +00:30），给出清晰的桌面快进反馈。
    final sameSign =
        _adjustment?.kind == _AdjustmentKind.seek &&
        (_keySeekAccumulatedMs == 0 ||
            (_keySeekAccumulatedMs > 0) == (delta.inMilliseconds > 0));
    _keySeekAccumulatedMs = sameSign
        ? _keySeekAccumulatedMs + delta.inMilliseconds
        : delta.inMilliseconds;
    _adjustmentTimer?.cancel();
    setState(
      () => _adjustment = _Adjustment.seek(
        _keySeekAccumulatedMs,
        target,
        duration,
      ),
    );
    _adjustmentTimer = Timer(const Duration(seconds: 1), () {
      _keySeekAccumulatedMs = 0;
      if (mounted) setState(() => _adjustment = null);
    });
  }

  void _nudgeSpeed(VideoPlayerController controller, double delta) {
    final next = ((controller.value.playbackSpeed + delta) * 4).round() / 4;
    final clamped = next.clamp(0.25, 4.0).toDouble();
    _setSpeedWithHud(controller, clamped);
  }

  void _setSpeedWithHud(VideoPlayerController controller, double speed) {
    unawaited(_applySpeed(controller, speed));
    _adjustmentTimer?.cancel();
    setState(() => _adjustment = _Adjustment.speed(speed));
    _adjustmentTimer = Timer(const Duration(seconds: 1), () {
      if (mounted) setState(() => _adjustment = null);
    });
  }

  Future<void> _stepFrame(
    VideoPlayerController controller, {
    required bool backward,
  }) async {
    if (controller.value.isPlaying) await controller.pause();
    await ConfiguredMediaKitVideoPlayer.stepFrame(
      controller,
      backward: backward,
    );
    if (!mounted) return;
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    showAppToast(
      context,
      backward
          ? (isEn ? 'Previous frame' : '上一帧')
          : (isEn ? 'Next frame' : '下一帧'),
      icon: backward ? Symbols.skip_previous_rounded : Symbols.skip_next_rounded,
    );
  }

  Future<void> _captureScreenshot(VideoPlayerController controller) async {
    final bytes = await ConfiguredMediaKitVideoPlayer.screenshot(controller);
    if (!mounted) return;
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    if (bytes == null || bytes.isEmpty) {
      showAppToast(
        context,
        isEn ? 'Screenshot failed' : '截图失败',
        icon: Symbols.error_rounded,
      );
      return;
    }
    try {
      final home =
          Platform.environment['USERPROFILE'] ?? Directory.systemTemp.path;
      final dir = Directory(path.join(home, 'Pictures', 'Han1meWinPlus'));
      await dir.create(recursive: true);
      final stamp = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '-')
          .split('.')
          .first;
      final safeId = widget.video.id.replaceAll(RegExp(r'[^\w-]'), '_');
      final file = File(path.join(dir.path, 'han1me_${safeId}_$stamp.png'));
      await file.writeAsBytes(bytes, flush: true);
      if (!mounted) return;
      showAppToast(
        context,
        isEn
            ? 'Screenshot saved: ${path.basename(file.path)}'
            : '截图已保存至图片目录：${path.basename(file.path)}',
        icon: Symbols.photo_camera_rounded,
      );
    } catch (_) {
      if (!mounted) return;
      showAppToast(
        context,
        isEn ? 'Could not save screenshot' : '保存截图失败',
        icon: Symbols.error_rounded,
      );
    }
  }

  Future<void> _cycleAbLoop(VideoPlayerController controller) async {
    final pos = controller.value.position;
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    if (_abLoopA == null) {
      _abLoopA = pos;
      await ConfiguredMediaKitVideoPlayer.setAbLoop(
        controller,
        start: _abLoopA,
      );
      if (!mounted) return;
      showAppToast(
        context,
        isEn
            ? 'A-B loop start set: ${formatDuration(pos)}'
            : '已设 A 点：${formatDuration(pos)}（再次点击设 B 点）',
        icon: Symbols.repeat_rounded,
      );
    } else if (_abLoopB == null) {
      final start = pos < _abLoopA! ? pos : _abLoopA!;
      final end = pos < _abLoopA! ? _abLoopA! : pos;
      _abLoopA = start;
      _abLoopB = end;
      await ConfiguredMediaKitVideoPlayer.setAbLoop(
        controller,
        start: start,
        end: end,
      );
      if (!mounted) return;
      showAppToast(
        context,
        isEn
            ? 'A-B loop active: ${formatDuration(start)} - ${formatDuration(end)}'
            : 'A-B 循环已开启：${formatDuration(start)} - ${formatDuration(end)}',
        icon: Symbols.repeat_on_rounded,
      );
    } else {
      _abLoopA = null;
      _abLoopB = null;
      await ConfiguredMediaKitVideoPlayer.setAbLoop(controller);
      if (!mounted) return;
      showAppToast(
        context,
        isEn ? 'A-B loop cleared' : '已清除 A-B 循环',
        icon: Symbols.repeat_rounded,
      );
    }
  }

  Future<void> _pickExternalSubtitle(VideoPlayerController controller) async {
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['srt', 'ass', 'ssa', 'vtt', 'sub'],
    );
    final filePath = picked?.files.singleOrNull?.path;
    if (filePath == null || !mounted) return;
    final ok = await ConfiguredMediaKitVideoPlayer.loadExternalSubtitle(
      controller,
      filePath,
    );
    if (!mounted) return;
    showAppToast(
      context,
      ok
          ? (isEn
                ? 'Subtitle loaded: ${path.basename(filePath)}'
                : '已加载字幕：${path.basename(filePath)}')
          : (isEn ? 'Failed to load subtitle' : '加载外挂字幕失败'),
      icon: ok ? Symbols.subtitles_rounded : Symbols.error_rounded,
    );
  }

  void _toggleStatsOverlay(VideoPlayerController controller) {
    final next = !_showStatsOverlay;
    _statsTimer?.cancel();
    _statsTimer = null;
    setState(() {
      _showStatsOverlay = next;
      if (!next) _statsSnapshot = null;
    });
    if (!next) return;
    Future<void> refresh() async {
      final active = widget.controller.value;
      if (!mounted || !_showStatsOverlay || active == null) return;
      final snap = await ConfiguredMediaKitVideoPlayer.readPlaybackStats(active);
      if (mounted && _showStatsOverlay) {
        setState(() => _statsSnapshot = snap);
      }
    }

    unawaited(refresh());
    _statsTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => unawaited(refresh()),
    );
  }

  /// 键盘调音量与滚轮共用一套 HUD 提示；不写 HUD 的最小音量闪烁。
  void _nudgeVolume(VideoPlayerController controller, double delta) {
    final next = (controller.value.volume + delta).clamp(0.0, 1.0);
    if (next == controller.value.volume) return;
    unawaited(controller.setVolume(next));
    _showVolumeHud(next);
  }

  void _toggleMute(VideoPlayerController controller) {
    final volume = controller.value.volume;
    if (volume > 0) {
      _volumeBeforeMute = volume;
      unawaited(controller.setVolume(0));
      _showVolumeHud(0);
    } else {
      final restore = _volumeBeforeMute ?? 1.0;
      _volumeBeforeMute = null;
      unawaited(controller.setVolume(restore));
      _showVolumeHud(restore);
    }
  }

  void _togglePlayback() {
    final controller = widget.controller.value;
    if (controller == null || !controller.value.isInitialized) return;
    controller.value.isPlaying ? controller.pause() : controller.play();
    _restartTimer();
  }

  void _longPress(bool active) {
    final controller = widget.controller.value;
    if (active) {
      if (_locked ||
          controller == null ||
          !controller.value.isInitialized ||
          _speedBeforeLongPress != null) {
        return;
      }
      final settings =
          ref.read(settingsProvider).valueOrNull ?? const AppSettings();
      _speedBeforeLongPress = controller.value.playbackSpeed;
      final speed = PlaybackSpeedPolicy.longPressSpeed(
        settings,
        isThreeDimensional: PlaybackSpeedPolicy.isThreeDimensional(
          widget.video.genre,
          widget.video.title,
        ),
      );
      unawaited(_applySpeed(controller, speed));
      setState(() => _adjustment = _Adjustment.speed(speed));
      return;
    }
    if (controller == null) {
      _speedBeforeLongPress = null;
      return;
    }
    final speed = _speedBeforeLongPress ?? controller.value.playbackSpeed;
    _speedBeforeLongPress = null;
    if (!controller.value.isInitialized) return;
    unawaited(_applySpeed(controller, speed));
    setState(() => _adjustment = null);
  }

  Future<void> _applySpeed(
    VideoPlayerController controller,
    double speed,
  ) async {
    try {
      if ((controller.value.playbackSpeed - speed).abs() > .001) {
        await controller.setPlaybackSpeed(speed);
      }
    } catch (_) {}
  }

  void _dragStart(DragStartDetails details) {
    _adjustmentTimer?.cancel();
    _dragDirection = null;
    _seekStartPosition = widget.controller.value?.value.position;
    _dragPreviewPosition = _seekStartPosition;
    _lastDragSeekAt = DateTime.fromMillisecondsSinceEpoch(0);
  }

  /// 只处理横向拖动（快进 / 快退）。拖动过程中仅更新本地预览并节流触发 seek，
  /// 避免每帧直打 libmpv / LocalMediaProxy 造成卡顿。
  void _dragUpdate(DragUpdateDetails details) {
    if (_locked) return;
    final controller = widget.controller.value;
    if (controller == null) return;
    final size = context.size ?? MediaQuery.sizeOf(context);
    final direction = _dragDirection ??=
        details.delta.dx.abs() > details.delta.dy.abs()
        ? _DragDirection.horizontal
        : _DragDirection.vertical;
    if (direction != _DragDirection.horizontal) return;
    final duration = controller.value.duration;
    if (duration == Duration.zero) return;
    final sensitivity =
        ref.read(settingsProvider).valueOrNull?.seekSensitivity ?? .35;
    final baseMs =
        (_dragPreviewPosition ?? controller.value.position).inMilliseconds;
    final position =
        (baseMs +
                details.delta.dx /
                    size.width *
                    duration.inMilliseconds *
                    sensitivity)
            .round()
            .clamp(0, duration.inMilliseconds)
            .toInt();
    final target = Duration(milliseconds: position);
    _dragPreviewPosition = target;
    final now = DateTime.now();
    if (now.difference(_lastDragSeekAt) >= AppMotion.standard) {
      _lastDragSeekAt = now;
      unawaited(controller.seekTo(target));
    }
    final startMs = _seekStartPosition?.inMilliseconds ?? position;
    setState(
      () => _adjustment = _Adjustment.seek(
        position - startMs,
        target,
        duration,
      ),
    );
  }

  void _dragEnd(DragEndDetails details) {
    final target = _dragPreviewPosition;
    final controller = widget.controller.value;
    if (_dragDirection == _DragDirection.horizontal &&
        target != null &&
        controller != null &&
        controller.value.isInitialized) {
      unawaited(controller.seekTo(target));
    }
    _dragDirection = null;
    _seekStartPosition = null;
    _dragPreviewPosition = null;
    _adjustmentTimer?.cancel();
    _adjustmentTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _adjustment = null);
    });
  }

  Future<void> _enterPictureInPicture(VideoPlayerController controller) async {
    if (Platform.isWindows) {
      final onFloat = widget.onFloat;
      if (onFloat != null) {
        onFloat();
      } else {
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

  Future<void> _showContextMenu(
    BuildContext context,
    VideoPlayerController controller,
    Offset globalPosition,
  ) async {
    if (_locked) return;
    final overlay = Overlay.maybeOf(context)?.context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final l10n = AppLocalizations.of(context)!;
    final playing = controller.value.isPlaying;
    final muted = controller.value.volume <= 0;
    // 播放器舞台始终是深色视频画面：右键菜单固定使用高对比度深色浮层配色，
    // 避免浅色主题或 AMOLED 组合下出现黑底黑字。
    const menuBg = Color(0xF0181C24);
    const menuFg = Colors.white;
    const menuTextStyle = TextStyle(color: menuFg, fontSize: 13);
    final action = await showMenu<String>(
      context: context,
      color: menuBg,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        side: BorderSide(color: Colors.white.withValues(alpha: .16)),
      ),
      position: RelativeRect.fromRect(
        Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 0, 0),
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(
          value: 'toggle',
          child: Row(
            children: [
              Icon(
                playing ? Symbols.pause_rounded : Symbols.play_arrow_rounded,
                size: 18,
                color: menuFg,
              ),
              const SizedBox(width: 8),
              Text(playing ? l10n.pause : l10n.play, style: menuTextStyle),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'mute',
          child: Row(
            children: [
              Icon(
                muted ? Symbols.volume_up_rounded : Symbols.volume_off_rounded,
                size: 18,
                color: menuFg,
              ),
              const SizedBox(width: 8),
              Text(
                muted ? l10n.vpUnmute : l10n.hotkeyActionMute,
                style: menuTextStyle,
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'fullscreen',
          child: Row(
            children: [
              Icon(
                widget.fullscreen
                    ? Symbols.fullscreen_exit_rounded
                    : Symbols.fullscreen_rounded,
                size: 18,
                color: menuFg,
              ),
              const SizedBox(width: 8),
              Text(
                widget.fullscreen
                    ? l10n.exitFullscreen
                    : l10n.fullscreenPlayback,
                style: menuTextStyle,
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'pip',
          child: Row(
            children: [
              const Icon(
                Symbols.picture_in_picture_alt_rounded,
                size: 18,
                color: menuFg,
              ),
              const SizedBox(width: 8),
              Text(l10n.pictureInPicture, style: menuTextStyle),
            ],
          ),
        ),
        if (widget.onOpenSeparateWindow != null)
          PopupMenuItem(
            value: 'float_window',
            child: Row(
              children: [
                const Icon(
                  Symbols.open_in_new_rounded,
                  size: 18,
                  color: menuFg,
                ),
                const SizedBox(width: 8),
                Text(
                  Localizations.localeOf(context).languageCode == 'en'
                      ? 'Continue in separate window'
                      : '在独立窗口继续播放',
                  style: menuTextStyle,
                ),
              ],
            ),
          ),
        const PopupMenuDivider(height: 8),
        PopupMenuItem(
          value: 'screenshot',
          child: Row(
            children: [
              const Icon(Symbols.photo_camera_rounded, size: 18, color: menuFg),
              const SizedBox(width: 8),
              Text(
                Localizations.localeOf(context).languageCode == 'en'
                    ? 'Save screenshot (S)'
                    : '截取当前画面 (S)',
                style: menuTextStyle,
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'ab_loop',
          child: Row(
            children: [
              Icon(
                _abLoopB != null
                    ? Symbols.repeat_on_rounded
                    : Symbols.repeat_rounded,
                size: 18,
                color: menuFg,
              ),
              const SizedBox(width: 8),
              Text(
                _abLoopA == null
                    ? (Localizations.localeOf(context).languageCode == 'en'
                          ? 'Set A-B loop start'
                          : '设置 A-B 循环起点')
                    : _abLoopB == null
                    ? (Localizations.localeOf(context).languageCode == 'en'
                          ? 'Set A-B loop end'
                          : '设置 A-B 循环终点')
                    : (Localizations.localeOf(context).languageCode == 'en'
                          ? 'Clear A-B loop'
                          : '清除 A-B 循环'),
                style: menuTextStyle,
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'step_next',
          child: Row(
            children: [
              const Icon(Symbols.skip_next_rounded, size: 18, color: menuFg),
              const SizedBox(width: 8),
              Text(
                Localizations.localeOf(context).languageCode == 'en'
                    ? 'Step frame forward (.)'
                    : '逐帧前进 (.)',
                style: menuTextStyle,
              ),
            ],
          ),
        ),
        if (widget.onAddKeyframe != null)
          PopupMenuItem(
            value: 'add_keyframe',
            child: Row(
              children: [
                const Icon(Symbols.bookmark_add_rounded, size: 18, color: menuFg),
                const SizedBox(width: 8),
                Text(l10n.addKeyframe, style: menuTextStyle),
              ],
            ),
          ),
        PopupMenuItem(
          value: 'subtitle',
          child: Row(
            children: [
              const Icon(Symbols.subtitles_rounded, size: 18, color: menuFg),
              const SizedBox(width: 8),
              Text(
                Localizations.localeOf(context).languageCode == 'en'
                    ? 'Load external subtitle...'
                    : '加载外挂字幕...',
                style: menuTextStyle,
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'copy_time',
          child: Row(
            children: [
              const Icon(Symbols.schedule_rounded, size: 18, color: menuFg),
              const SizedBox(width: 8),
              Text(
                Localizations.localeOf(context).languageCode == 'en'
                    ? 'Copy current timestamp'
                    : '复制当前时间点',
                style: menuTextStyle,
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'stats',
          child: Row(
            children: [
              Icon(
                _showStatsOverlay
                    ? Symbols.monitoring_rounded
                    : Symbols.info_rounded,
                size: 18,
                color: menuFg,
              ),
              const SizedBox(width: 8),
              Text(
                Localizations.localeOf(context).languageCode == 'en'
                    ? (_showStatsOverlay
                          ? 'Hide playback stats'
                          : 'Show playback stats')
                    : (_showStatsOverlay ? '隐藏解码统计信息' : '显示解码统计信息'),
                style: menuTextStyle,
              ),
            ],
          ),
        ),
      ],
    );
    if (!context.mounted || action == null) return;
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    switch (action) {
      case 'toggle':
        _togglePlayback();
      case 'mute':
        _toggleMute(controller);
      case 'fullscreen':
        unawaited(widget.onFullscreen());
      case 'pip':
        unawaited(_enterPictureInPicture(controller));
      case 'float_window':
        widget.onOpenSeparateWindow?.call();
      case 'screenshot':
        unawaited(_captureScreenshot(controller));
      case 'ab_loop':
        unawaited(_cycleAbLoop(controller));
      case 'step_next':
        unawaited(_stepFrame(controller, backward: false));
      case 'add_keyframe':
        widget.onAddKeyframe?.call();
      case 'subtitle':
        unawaited(_pickExternalSubtitle(controller));
      case 'copy_time':
        final text = formatDuration(controller.value.position);
        final copiedMessage = isEn
            ? 'Copied timestamp: $text'
            : '已复制时间点：$text';
        await Clipboard.setData(ClipboardData(text: text));
        if (context.mounted) {
          showAppToast(
            context,
            copiedMessage,
            icon: Symbols.content_copy_rounded,
          );
        }
      case 'stats':
        _toggleStatsOverlay(controller);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    // 用 Focus 而不是 KeyboardListener：这版 KeyboardListener 的回调不能
    // 返回 handled，方向键会穿透去滚动列表；Focus.onKeyEvent 可以吞掉。
    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: ValueListenableBuilder<VideoPlayerController?>(
        valueListenable: widget.controller,
        builder: (context, activeController, _) {
          final controller = activeController;
          if (controller == null || !controller.value.isInitialized) {
            return const Center(
              child: M3ELoadingIndicator(color: Colors.white),
            );
          }
          return Listener(
            // 滚轮调音量：挂在最外层，画面、控制条、顶部操作条上的滚轮都生效
            onPointerSignal: _onPointerSignal,
            child: MouseRegion(
              onEnter: (_) => _revealControls(),
              onHover: (_) => _revealControls(),
              onExit: (_) => _onBarHover(false),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const ColoredBox(color: Colors.black),
                  // 画面与控件并列，拖动进度条、点击按钮和长按跳过键都不会触发画面手势。
                  // 不绑定 onDoubleTap：保持桌面单击 0ms 立即播放/暂停（无 300ms 双击等待延迟），
                  // 全屏可通过底栏按钮、F11 快捷键或右键菜单切换。
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _tapVideo,
                    onSecondaryTapUp: (details) => unawaited(
                      _showContextMenu(
                        context,
                        controller,
                        details.globalPosition,
                      ),
                    ),
                    onLongPressStart: (_) => _longPress(true),
                    onLongPressEnd: (_) => _longPress(false),
                    onPanStart: _dragStart,
                    onPanUpdate: _dragUpdate,
                    onPanEnd: _dragEnd,
                    child: _VideoViewport(controller: controller),
                  ),
                  ValueListenableBuilder<VideoPlayerValue>(
                    valueListenable: controller,
                    builder: (context, value, _) => value.isBuffering
                        ? const Center(
                            child: M3ELoadingIndicator(color: Colors.white),
                          )
                        : const SizedBox.shrink(),
                  ),
                  // 切超分辨率要重编译着色器链（重档位几秒）：这段时间画面会停住、声音照常，
                  // 播放内核也会短暂报告「缓冲」。给一个明确的提示，而不是弹成「加载中」。
                  Positioned(
                    top: 72,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: ValueListenableBuilder<bool>(
                        valueListenable: ConfiguredMediaKitVideoPlayer
                            .switchingSuperResolution,
                        builder: (context, switching, _) => !switching
                            ? const SizedBox.shrink()
                            : Center(
                                child: PlayerOverlaySurface(
                                  radius: AppRadius.pill,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 20,
                                    vertical: 12,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2.2,
                                          color: Colors.white,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Text(
                                        l10n.switchingQuality,
                                        style: const TextStyle(
                                          color: Colors.white,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                      ),
                    ),
                  ),
                  if (_controlsMounted)
                    VideoPlayerControls(
                      visible: _showControls && !_locked,
                      animateIn: _controlsAnimateIn,
                      onHidden: () {
                        if (mounted && !(_showControls && !_locked)) {
                          setState(() => _controlsMounted = false);
                        }
                      },
                      controller: controller,
                    fullscreen: widget.fullscreen,
                    onFullscreen: widget.onFullscreen,
                    onInteraction: _restartTimer,
                    onBarHover: _onBarHover,
                    onToggleMute: () => _toggleMute(controller),
                    video: widget.video,
                    quality: widget.quality,
                    onQualitySelected: widget.onQualitySelected,
                    onSuperResolutionSelected: widget.onSuperResolutionSelected,
                    onNext: widget.onNext,
                    onPrevious: widget.onPrevious,
                    onEpisodeSelected: widget.onEpisodeSelected,
                    keyframes: widget.keyframes,
                    onFloat:
                        widget.onFloat ??
                        () => enterMiniWindow(independent: widget.hideTopBar),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: IgnorePointer(
                      ignoring: !_locked,
                      child: AnimatedOpacity(
                        duration: motionDuration(context, AppMotion.brief),
                        curve: AppMotion.settle,
                        opacity: _locked ? 1 : 0,
                        child: PressScale(
                          child: IconButton(
                            style: playerOverlayIconStyle,
                            tooltip: l10n.unlockControls,
                            onPressed: () {
                              setState(() {
                                _locked = false;
                                if (_showControls) {
                                  _controlsAnimateIn = !_controlsMounted;
                                  _controlsMounted = true;
                                }
                              });
                              _restartTimer();
                            },
                            icon: const Icon(Symbols.lock_rounded),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // 顶部：返回 / 标题 / 次要操作；底部：进度 + 播放控制，和参考实现一致
                  //
                  // 独立播放窗口里不画这一条：那边窗口自己有一条浮在画面上的标题条
                  // （含「回到主界面」与窗口按钮），再叠一条就会变成两个返回键 + 两行标题。
                  if (!widget.hideTopBar && !floatingMiniMode.value)
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: IgnorePointer(
                        ignoring: !(_showControls && !_locked),
                        child: AnimatedSlide(
                          duration: motionDuration(context, AppMotion.standard),
                          curve: AppMotion.settle,
                          offset: _showControls && !_locked
                              ? Offset.zero
                              : const Offset(0, -0.25),
                          child: AnimatedOpacity(
                            duration: motionDuration(context, AppMotion.standard),
                            curve: AppMotion.settle,
                            opacity: _showControls && !_locked ? 1 : 0,
                            child: _PlayerTopBar(
                              controller: controller,
                              video: widget.video,
                              quality: widget.quality,
                              fullscreen: widget.fullscreen,
                              onInteraction: _restartTimer,
                              onBack: widget.onBack,
                              onHome: widget.fullscreen ? null : widget.onHome,
                              onQualitySelected: widget.onQualitySelected,
                              onSuperResolutionSelected:
                                  widget.onSuperResolutionSelected,
                              onPictureInPicture: () =>
                                  _enterPictureInPicture(controller),
                              onKeyframes: widget.onKeyframes,
                              onAddKeyframe: widget.onAddKeyframe,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (floatingMiniMode.value &&
                      !widget.hideTopBar &&
                      !widget.fullscreen)
                    Positioned(
                      left: 8,
                      top: 8,
                      child: IgnorePointer(
                        ignoring: !_showControls,
                        child: AnimatedOpacity(
                          duration: motionDuration(context, AppMotion.brief),
                          curve: AppMotion.settle,
                          opacity: _showControls ? 1 : 0,
                          child: PressScale(
                            child: IconButton(
                              style: playerOverlayIconStyle,
                              tooltip: l10n.restoreWindow,
                              onPressed: exitMiniWindow,
                              icon: const Icon(Symbols.open_in_full_rounded),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (widget.fullscreen)
                    Align(
                      alignment: Alignment.centerRight,
                      child: IgnorePointer(
                        ignoring: !(_showControls && !_locked),
                        child: AnimatedOpacity(
                          duration: motionDuration(context, AppMotion.brief),
                          curve: AppMotion.settle,
                          opacity: _showControls && !_locked ? 1 : 0,
                          child: PressScale(
                            child: IconButton(
                              style: playerOverlayIconStyle,
                              tooltip: l10n.lockControls,
                              onPressed: () {
                                _hideTimer?.cancel();
                                _pointerOnBar = false;
                                setState(() => _locked = true);
                              },
                              icon: const Icon(Symbols.lock_open_rounded),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (widget.fullscreen && widget.keyframes.isNotEmpty)
                    _KeyframeCountdown(
                      controller: controller,
                      keyframes: widget.keyframes,
                    ),
                  Positioned(
                    top: 72,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: _HudFadeOverlay<_Adjustment>(
                        value: _adjustment,
                        builder: (adjustment) =>
                            _AdjustmentHud(adjustment: adjustment),
                      ),
                    ),
                  ),
                  // 滚轮/键盘调音量 HUD：柔和淡入淡出，独立于控制条显隐。
                  Center(
                    child: _HudFadeOverlay<double>(
                      value: _volumeHud,
                      builder: (volume) => _VolumeHud(volume: volume),
                    ),
                  ),
                  // 暂停时画面正中浮出一个播放标记，位置不受控制条影响。
                  ValueListenableBuilder<VideoPlayerValue>(
                    valueListenable: controller,
                    builder: (context, value, _) {
                      final paused =
                          !value.isPlaying &&
                          !value.isCompleted &&
                          value.duration > Duration.zero &&
                          _volumeHud == null &&
                          _adjustment == null;
                      final subtitle = _playerTopSubtitle(widget.video);
                      return Positioned(
                        top: 0,
                        bottom: 0,
                        left: 48,
                        right: 48,
                        child: IgnorePointer(
                          child: AnimatedOpacity(
                            duration: motionDuration(context, AppMotion.brief),
                            opacity: paused ? 1 : 0,
                            child: Stack(
                              children: [
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        l10n.paused,
                                        style: const TextStyle(
                                          color: Colors.white70,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                          shadows: [
                                            Shadow(
                                              color: Colors.black87,
                                              blurRadius: 4,
                                              offset: Offset(0, 1),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          maxWidth: 760,
                                        ),
                                        child: Text(
                                          widget.video.displayTitle,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 20,
                                            fontWeight: FontWeight.w700,
                                            height: 1.15,
                                            shadows: [
                                              Shadow(
                                                color: Colors.black87,
                                                blurRadius: 6,
                                                offset: Offset(0, 1),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      if (subtitle.isNotEmpty) ...[
                                        const SizedBox(height: 6),
                                        Text(
                                          subtitle,
                                          style: const TextStyle(
                                            color: Colors.white70,
                                            fontSize: 11.5,
                                            shadows: [
                                              Shadow(
                                                color: Colors.black87,
                                                blurRadius: 4,
                                                offset: Offset(0, 1),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                const Center(child: _PausedBadge()),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  if (_showStatsOverlay)
                    Positioned(
                      left: 16,
                      top: widget.hideTopBar ? 48 : 64,
                      child: _PlayerStatsOverlay(
                        snapshot: _statsSnapshot,
                        onClose: () => _toggleStatsOverlay(controller),
                      ),
                    ),
                  if (widget.nextEpisodeTitle != null &&
                      widget.autoNextCountdown != null)
                    Positioned(
                      right: 20,
                      bottom: _showControls ? 80 : 24,
                      child: _AutoNextOverlay(
                        title: widget.nextEpisodeTitle!,
                        secondsLeft: widget.autoNextCountdown!,
                        onPlayNow: widget.onNext,
                        onCancel: widget.onCancelAutoNext,
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

String _playerTopSubtitle(VideoDetail v) {
  final parts = <String>{
    if ((v.genre ?? '').isNotEmpty) v.genre!.trim(),
    if ((v.artist ?? '').isNotEmpty) v.artist!.trim(),
  }.toList();
  return parts.join(' · ');
}

/// 播放器顶部操作条：返回 / 回主页、标题跑马灯，以及跳转、画中画、更多等次要入口。
class _PlayerTopBar extends StatelessWidget {
  const _PlayerTopBar({
    required this.controller,
    required this.video,
    required this.quality,
    required this.fullscreen,
    required this.onInteraction,
    required this.onQualitySelected,
    required this.onSuperResolutionSelected,
    required this.onPictureInPicture,
    this.onBack,
    this.onHome,
    this.onKeyframes,
    this.onAddKeyframe,
  });

  final VideoPlayerController controller;
  final VideoDetail video;
  final ValueListenable<String?> quality;
  final bool fullscreen;
  final VoidCallback onInteraction;
  final ValueChanged<VideoSource> onQualitySelected;
  final ValueChanged<SuperResolutionMode> onSuperResolutionSelected;
  final VoidCallback onPictureInPicture;
  final VoidCallback? onBack;
  final VoidCallback? onHome;
  final VoidCallback? onKeyframes;
  final VoidCallback? onAddKeyframe;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.black54, Colors.transparent],
        ),
      ),
      child: Padding(
        // 按钮本身占据可点击的区域，右侧状态行再单独给窗口按钮留出空间。
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
        child: SizedBox(
          height: 92,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (onBack != null)
                    PressScale(
                      child: IconButton(
                        style: playerOverlayIconStyle,
                        visualDensity: VisualDensity.compact,
                        tooltip: MaterialLocalizations.of(
                          context,
                        ).backButtonTooltip,
                        onPressed: onBack,
                        icon: const Icon(Symbols.arrow_back_rounded),
                      ),
                    ),
                  if (onHome != null)
                    PressScale(
                      child: IconButton(
                        style: playerOverlayIconStyle,
                        visualDensity: VisualDensity.compact,
                        tooltip: l10n.home,
                        onPressed: onHome,
                        icon: const Icon(Symbols.home_rounded),
                      ),
                    ),
                  const SizedBox(width: 6),
                ],
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _MarqueeTitle(title: video.displayTitle),
                    if (_playerTopSubtitle(video).isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          _playerTopSubtitle(video),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 11.5,
                            shadows: [
                              Shadow(
                                color: Colors.black87,
                                blurRadius: 4,
                                offset: Offset(0, 1),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 20),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (Platform.isAndroid)
                      PressScale(
                        child: IconButton(
                          style: playerOverlayIconStyle,
                          visualDensity: VisualDensity.compact,
                          tooltip: l10n.pictureInPicture,
                          onPressed: onPictureInPicture,
                          icon: const Icon(Symbols.picture_in_picture_rounded),
                        ),
                      ),
                    // 时间戳与投屏按钮是顶栏右端的一组：交给 [_EndStatus] 内部用
                    // `crossAxisAlignment: center` 对齐 —— 文字 12 号字、图标 18 高，
                    // 高度不同却共用一条中心线，不用各自算 padding。
                    _EndStatus(
                      controller: controller,
                      sources: video.sources,
                      quality: quality,
                    ),
                    if (onKeyframes != null)
                      Tooltip(
                        message: l10n.longPressAddKeyframe,
                        child: GestureDetector(
                          onTap: onKeyframes,
                          onLongPress: onAddKeyframe,
                          // 原来用 🥵 当图标：控制条上其它按钮都是白色线性图标，
                          // 一个彩色 emoji 夹在中间既不成套也没法跟随按钮色。
                          // 换成「加书签」语义的线性图标，与相邻按钮同一套语言。
                          child: const Padding(
                            padding: EdgeInsets.all(12),
                            child: Icon(
                              Symbols.bookmark_add_rounded,
                              size: 22,
                              color: Colors.white,
                            ),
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
    );
  }
}

/// 窗口模式（非全屏）下常驻在播放器左上角的导航按钮：返回上一级 + 回到主页。
///
/// 播放中控制栏会自动隐藏，若导航按钮跟着一起隐藏，用户就没法中途退出播放页，
/// 所以窗口模式下始终显示；全屏模式仍沿用「跟随控制栏」的原有行为。
class PlayerNavCapsule extends StatelessWidget {
  const PlayerNavCapsule({required this.onBack, this.onHome, super.key});

  final VoidCallback onBack;
  final VoidCallback? onHome;

  @override
  Widget build(BuildContext context) => Material(
    // 透明 Material 只为给 IconButton 提供 ink 宿主，材质本身由
    // PlayerOverlaySurface 画（与其余浮层统一）。
    color: Colors.transparent,
    child: PlayerOverlaySurface(
      radius: AppRadius.pill,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PressScale(
            child: IconButton(
              style: playerOverlayIconStyle,
              visualDensity: VisualDensity.compact,
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              onPressed: onBack,
              icon: const Icon(Symbols.arrow_back_rounded),
            ),
          ),
          if (onHome != null) ...[
            SizedBox(
              height: 18,
              child: VerticalDivider(
                width: 1,
                thickness: 1,
                color: Colors.white.withValues(alpha: 0.24),
              ),
            ),
            PressScale(
              child: IconButton(
                style: playerOverlayIconStyle,
                visualDensity: VisualDensity.compact,
                tooltip: AppLocalizations.of(context)!.home,
                onPressed: onHome,
                icon: const Icon(Symbols.home_rounded),
              ),
            ),
          ],
        ],
      ),
    ),
  );
}

class _VideoViewport extends ConsumerWidget {
  const _VideoViewport({required this.controller});
  final VideoPlayerController controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (aspect, enhance, rotation) = ref.watch(
      settingsProvider.select((async) {
        final s = async.valueOrNull;
        return (
          s?.videoAspectRatio ?? VideoAspectRatio.auto,
          (s?.superResolutionMode ?? SuperResolutionMode.off) !=
              SuperResolutionMode.off,
          s?.videoRotation ?? 0,
        );
      }),
    );
    // 转 90° / 270° 后画面的宽高互换：一个 9:16 的竖屏片转过来就是 16:9，
    // 适配计算必须用转完之后的比，否则「适应」模式会留出对称的两条大黑边。
    final quarter = rotation == 90 || rotation == 270;
    // 源比例：交给 VideoPlayer 所在的 SizedBox，转完正好铺满显示框。
    final sourceRatio = controller.value.aspectRatio == 0
        ? 16 / 9
        : controller.value.aspectRatio;
    // 显示比例：转 90° / 270° 后宽高互换（9:16 的竖屏片转过来就是 16:9）。
    final displayRatio = quarter ? 1 / sourceRatio : sourceRatio;
    return LayoutBuilder(
      builder: (context, constraints) {
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final fill =
            aspect == VideoAspectRatio.crop ||
            aspect == VideoAspectRatio.stretch;
        return VideoOutputArea(
          enabled: enhance,
          fill: fill,
          size: Size(
            constraints.maxWidth.isFinite ? constraints.maxWidth * dpr : 0,
            constraints.maxHeight.isFinite ? constraints.maxHeight * dpr : 0,
          ),
          // 注意：这里**不能**给分支套 `Positioned.fill`：VideoOutputArea 是 InheritedWidget，
          // 而 `Positioned`（ParentDataWidget）到 `Stack` 之间的路径上不允许出现 InheritedWidget
          // 这类 ProxyWidget，定位数据不会生效 —— FittedBox 会拿到不受约束的布局，把
          // 1778x1000 的画面按原尺寸画出来再被 Stack 裁掉，于是「裁剪填充 / 拉伸填充」
          // 只剩下一块糊掉的色块（实测：颜色数从 1.4 万降到 90）。
          // 不用 Positioned 也照样铺满：Stack 用了 StackFit.expand，非定位子节点拿到的是紧约束。
          // 旋转的层级很关键：**先把画面转好，再交给布局**。
          //
          // 反过来（RotatedBox 包住整个 switch）会让布局按未旋转的约束算一遍、
          // 再由 RotatedBox 交换宽高，AspectRatio 与它叠加后算出错误尺寸 ——
          // 实测就是「画面转了，但只占中间一小块，四周全黑」。
          child: switch (aspect) {
            // 适应：显示框用**转完之后**的比例（9:16 竖屏片转 90° 就是 16:9），
            // 这样才不会留出对称的两条大黑边。
            VideoAspectRatio.auto => Center(
              child: AspectRatio(
                aspectRatio: displayRatio,
                child: _rotated(
                  quarterTurns: rotation ~/ 90,
                  child: VideoPlayer(controller),
                ),
              ),
            ),
            VideoAspectRatio.ratio4x3 => Center(
              child: AspectRatio(
                aspectRatio: 4 / 3,
                child: FittedBox(
                  fit: BoxFit.contain,
                  child: SizedBox(
                    // 这里的尺寸描述的是**转完之后**的画面，所以用 displayRatio。
                    width: displayRatio * 1000,
                    height: 1000,
                    child: _rotated(
                      quarterTurns: rotation ~/ 90,
                      child: VideoPlayer(controller),
                    ),
                  ),
                ),
              ),
            ),
            VideoAspectRatio.crop => FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: displayRatio * 1000,
                height: 1000,
                child: _rotated(
                  quarterTurns: rotation ~/ 90,
                  child: VideoPlayer(controller),
                ),
              ),
            ),
            VideoAspectRatio.stretch => FittedBox(
              fit: BoxFit.fill,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: displayRatio * 1000,
                height: 1000,
                child: _rotated(
                  quarterTurns: rotation ~/ 90,
                  child: VideoPlayer(controller),
                ),
              ),
            ),
          },
        );
      },
    );
  }

  /// 把画面转 [quarterTurns] 个直角。
  ///
  /// 旋转必须作用在**画面本身**这一层：由它自己把宽高交换掉，上层的
  /// AspectRatio / FittedBox 就能按 [displayRatio]（转完之后的比）正常适配。
  /// 若把 RotatedBox 套在整棵布局外面，布局会先按未旋转的约束算一遍，
  /// 再被交换宽高，最终画面只占中间一小块。
  Widget _rotated({required int quarterTurns, required Widget child}) {
    if (quarterTurns % 4 == 0) return child;
    // 只转画面本身，不在这里再套 AspectRatio：旋转后的显示比例由调用方
    // （switch 的 displayRatio）决定，两处都算会把比例叠加错。
    return RotatedBox(quarterTurns: quarterTurns, child: child);
  }
}

class _MarqueeTitle extends StatefulWidget {
  const _MarqueeTitle({required this.title});
  final String title;

  @override
  State<_MarqueeTitle> createState() => _MarqueeTitleState();
}

class _MarqueeTitleState extends State<_MarqueeTitle>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  var _needsScroll = false;

  Duration _durationForTitle(String title) => Duration(
    milliseconds: (title.length * 100).clamp(5000, 18000).toInt(),
  );

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: _durationForTitle(widget.title),
    );
  }

  @override
  void didUpdateWidget(_MarqueeTitle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.title == widget.title) return;
    _controller.duration = _durationForTitle(widget.title);
    if (_needsScroll) {
      _controller
        ..reset()
        ..repeat(reverse: true);
    }
  }

  void _syncAnimation(bool shouldScroll) {
    if (_needsScroll == shouldScroll) return;
    _needsScroll = shouldScroll;
    if (shouldScroll) {
      _controller.repeat(reverse: true);
    } else {
      _controller
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // 量宽度时必须用环境里的文本样式（字体族/字重）和当前的文字缩放，
      // 否则量出来的宽度和实际渲染不一致，跑马灯的位移会算错（标题被截断或滚过头）。
      final style = DefaultTextStyle.of(context).style.merge(
        const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w600,
          shadows: [
            Shadow(color: Colors.black87, blurRadius: 4, offset: Offset(0, 1)),
          ],
        ),
      );
      final painter = TextPainter(
        text: TextSpan(text: widget.title, style: style),
        maxLines: 1,
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final width = painter.width;
      painter.dispose();
      final overflow = width > constraints.maxWidth && motionEnabledOf(context);
      _syncAnimation(overflow);
      if (!overflow) {
        return Text(
          widget.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        );
      }
      final distance = width - constraints.maxWidth + 24;
      // 两端各留约 15% 停顿时间并往返滚动，消除硬跳回起点。
      return ClipRect(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, child) {
            final t = ((_controller.value - 0.15) / 0.70).clamp(0.0, 1.0);
            final eased = AppMotion.standardCurve.transform(t);
            return Transform.translate(
              offset: Offset(-distance * eased, 0),
              child: child,
            );
          },
          child: Text(widget.title, maxLines: 1, style: style),
        ),
      );
    },
  );
}

/// 播放器临时 HUD 淡入淡出外壳：缓存最后一次非空内容，消失时柔和淡出而不闪灭。
class _HudFadeOverlay<T> extends StatefulWidget {
  const _HudFadeOverlay({required this.value, required this.builder});

  final T? value;
  final Widget Function(T value) builder;

  @override
  State<_HudFadeOverlay<T>> createState() => _HudFadeOverlayState<T>();
}

class _HudFadeOverlayState<T> extends State<_HudFadeOverlay<T>> {
  T? _last;

  @override
  void initState() {
    super.initState();
    _last = widget.value;
  }

  @override
  void didUpdateWidget(covariant _HudFadeOverlay<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != null) _last = widget.value;
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.value ?? _last;
    if (active == null) return const SizedBox.shrink();
    return IgnorePointer(
      child: AnimatedOpacity(
        duration: motionDuration(context, AppMotion.brief),
        curve: AppMotion.settle,
        opacity: widget.value != null ? 1 : 0,
        child: widget.builder(active),
      ),
    );
  }
}

enum _DragDirection { horizontal, vertical }

enum _AdjustmentKind { speed, seek }

class _Adjustment {
  const _Adjustment(
    this.kind,
    this.value, {
    this.delta,
    this.position,
    this.duration,
  });
  factory _Adjustment.speed(double value) =>
      _Adjustment(_AdjustmentKind.speed, value);
  factory _Adjustment.seek(int delta, Duration position, Duration duration) =>
      _Adjustment(
        _AdjustmentKind.seek,
        0,
        delta: delta,
        position: position,
        duration: duration,
      );
  final _AdjustmentKind kind;
  final double value;
  final int? delta;
  final Duration? position;
  final Duration? duration;
}

class _AdjustmentHud extends StatelessWidget {
  const _AdjustmentHud({required this.adjustment});
  final _Adjustment adjustment;

  @override
  Widget build(BuildContext context) => switch (adjustment.kind) {
    _AdjustmentKind.seek => _seekCard(),
    _AdjustmentKind.speed => _pill(
      Text(
        '${adjustment.value}x',
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  };

  Widget _pill(Widget child) => PlayerOverlaySurface(
    radius: AppRadius.pill,
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
    child: child,
  );

  Widget _seekCard() {
    final delta = adjustment.delta ?? 0;
    final position = adjustment.position ?? Duration.zero;
    final duration = adjustment.duration ?? Duration.zero;
    return _pill(
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            delta >= 0
                ? Symbols.fast_forward_rounded
                : Symbols.fast_rewind_rounded,
            color: Colors.white,
            size: 28,
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${delta >= 0 ? '+' : '-'}${formatDuration(Duration(milliseconds: delta.abs()))}',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${formatDuration(position)}/${formatDuration(duration)}',
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 滚轮调音量的提示：半透明圆角卡片 + 喇叭图标 + 百分比。
///
/// 材质与其他浮层统一走 [PlayerOverlaySurface]（原来是白底黑字，和控制条那种
/// 深色半透明不是一套，混在画面上显得像拼过来的）。
class _VolumeHud extends StatelessWidget {
  const _VolumeHud({required this.volume});
  final double volume;

  @override
  Widget build(BuildContext context) {
    final percent = (volume.clamp(0.0, 1.0) * 100).round();
    return IgnorePointer(
      child: PlayerOverlaySurface(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              percent <= 0
                  ? Symbols.volume_off_rounded
                  : (percent < 50
                        ? Symbols.volume_down_rounded
                        : Symbols.volume_up_rounded),
              color: Colors.white,
              size: 26,
            ),
            const SizedBox(width: 10),
            Text(
              '$percent%',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 22,
                height: 1,
                fontWeight: FontWeight.w500,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 暂停时画面正中的标记：半透明圆角卡片 + 白色三角播放图标。
///
/// 它只是「已暂停」的提示，不是按钮 —— 点击穿透由外层的 [IgnorePointer] 负责，
/// 真正的播放/暂停仍然交给控制条与单击画面。
class _PausedBadge extends StatelessWidget {
  const _PausedBadge();

  @override
  Widget build(BuildContext context) => const PlayerOverlaySurface(
    radius: AppRadius.xl,
    blurSigma: 6,
    padding: EdgeInsets.all(16),
    child: Icon(Symbols.play_arrow_rounded, color: Colors.white, size: 44),
  );
}

/// 播放器实时解码/渲染统计浮层（右键开启）。
class _PlayerStatsOverlay extends StatelessWidget {
  const _PlayerStatsOverlay({required this.snapshot, required this.onClose});

  final PlayerStatsSnapshot? snapshot;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    final s = snapshot;
    final lines = s == null
        ? [isEn ? 'Reading libmpv stats...' : '正在读取解码统计...']
        : [
            '${isEn ? 'Resolution' : '分辨率'}: ${s.width ?? '-'}×${s.height ?? '-'} @ ${s.fps == null ? '-' : s.fps!.toStringAsFixed(1)} fps',
            '${isEn ? 'Codec / HWDec' : '编码 / 硬解'}: ${s.videoCodec.isEmpty ? '-' : s.videoCodec} / ${s.hwdec.isEmpty ? 'software' : s.hwdec}',
            '${isEn ? 'Renderer' : '渲染器'}: ${s.vo.isEmpty ? '-' : s.vo} · ${isEn ? 'Dropped' : '丢帧'}: ${s.droppedFrames}',
            '${isEn ? 'Bitrate / Buffer' : '码率 / 缓冲'}: ${s.videoBitrateKbps > 0 ? '${s.videoBitrateKbps} kbps' : '-'} · ${s.cacheSeconds.toStringAsFixed(1)}s',
          ];
    return PlayerOverlaySurface(
      dense: true,
      radius: AppRadius.md,
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final line in lines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    line,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 8),
          PressScale(
            child: IconButton(
              style: playerOverlayIconStyle,
              visualDensity: VisualDensity.compact,
              onPressed: onClose,
              icon: const Icon(Symbols.close_rounded, size: 16),
            ),
          ),
        ],
      ),
    );
  }
}

/// 片尾 5 秒连播倒计时浮层：展示下一集片名，支持一键立即播放或取消。
class _AutoNextOverlay extends StatelessWidget {
  const _AutoNextOverlay({
    required this.title,
    required this.secondsLeft,
    this.onPlayNow,
    this.onCancel,
  });

  final String title;
  final int secondsLeft;
  final VoidCallback? onPlayNow;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    final accent = playerSelectionColorOf(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320),
      child: PlayerOverlaySurface(
        dense: true,
        radius: AppRadius.lg,
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isEn
                  ? 'Up next in ${secondsLeft}s'
                  : '$secondsLeft 秒后自动播放下一集',
              style: TextStyle(
                color: accent,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.pill),
              child: LinearProgressIndicator(
                value: ((5 - secondsLeft) / 5).clamp(0.0, 1.0),
                minHeight: 3,
                backgroundColor: Colors.white24,
                color: accent,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                PressScale(
                  child: TextButton(
                    onPressed: onCancel,
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white70,
                      overlayColor: Colors.transparent,
                    ),
                    child: Text(AppLocalizations.of(context)!.cancel),
                  ),
                ),
                const SizedBox(width: 8),
                PressScale(
                  child: FilledButton(
                    onPressed: onPlayNow,
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: Colors.white,
                    ),
                    child: Text(isEn ? 'Play now' : '立即播放'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _KeyframeCountdown extends StatelessWidget {
  const _KeyframeCountdown({required this.controller, required this.keyframes});
  final VideoPlayerController controller;
  final List<int> keyframes;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<VideoPlayerValue>(
        valueListenable: controller,
        builder: (context, value, _) {
          final next = keyframes
              .where((item) => item >= value.position.inMilliseconds)
              .firstOrNull;
          final remaining = next == null
              ? null
              : next - value.position.inMilliseconds;
          if (remaining == null || remaining > 10000) {
            return const SizedBox.shrink();
          }
          return Positioned(
            left: 16,
            top: 60,
            child: PlayerOverlaySurface(
              radius: AppRadius.xs,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Text(
                AppLocalizations.of(
                  context,
                )!.keyframeCountdown((remaining / 1000).toStringAsFixed(1)),
                style: const TextStyle(color: Colors.white),
              ),
            ),
          );
        },
      );
}

/// 顶栏右端的一组：时间戳 + 投屏按钮。
///
/// 两者高度不同：文字 12 号字、图标 18 高、点击区 32。
/// 放在同一个 `Row` 里 `crossAxisAlignment: center`，共用一条中心线，
/// 谁也不用去算对方的 padding。
/// 之前两个各自包 Padding 顶对齐，图标中心与文字中心天然差一截。
/// 反复调上边距只会来回偏（实测 24 时高 7px、32 时低 5px，零点落在 28.7，守卫取不到）。
class _EndStatus extends StatelessWidget {
  const _EndStatus({
    required this.controller,
    required this.sources,
    required this.quality,
  });

  final VideoPlayerController controller;
  final List<VideoSource> sources;
  final ValueListenable<String?> quality;

  @override
  Widget build(BuildContext context) {
    return Padding(
      // 上边距 8：让这一组在 32 高的顶栏行里垂直居中（与左侧返回 / 首页按钮同一行）。
      //
      // 右边不留：投屏按钮自己就是 `minWidth: 32`、图标居中，右侧已有约 7 的空白，
      // 外层 [_PlayerTopBar] 还会再留 16 —— 三层加起来曾有 31 的空隙，
      // 右侧组看着离窗口按钮很远。这里去掉自己这层。
      padding: const EdgeInsets.fromLTRB(8, 8, 0, 0),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: controller,
            builder: (context, v, _) {
              String hhmm(DateTime d) =>
                  '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
              final now = DateTime.now();
              final end = now.add(v.duration - v.position);
              final locale = Localizations.localeOf(context);
              final endSuffix = locale.languageCode == 'en'
                  ? 'ends'
                  : (locale.scriptCode == 'Hant' || locale.countryCode == 'TW' || locale.countryCode == 'HK'
                        ? '結束'
                        : '结束');
              return Text(
                '${hhmm(now)}  ${hhmm(end)} $endSuffix',
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 12,
                  shadows: [
                    Shadow(
                      color: Colors.black87,
                      blurRadius: 4,
                      offset: Offset(0, 1),
                    ),
                  ],
                ),
              );
            },
          ),
          // 文字与图标之间留 8：两者紧贴着时「结束」两个字像是被图标咬住。
          // 图标自己的点击区是 32 宽、图标居中，左右各有 7 的空白，
          // 所以这里再给 8 之后，视觉间隙约 15 —— 与左边两段时间戳之间的间距同一量级。
          const SizedBox(width: 8),
          // 投屏（DLNA 控制点）搜索的是「同一网络下的投影设备」，属于环境级操作，
          // 与底栏那排播放控制放一起会挤掉进度信息，所以放在顶栏右端。
          // 没有开关控制 —— 按钮始终在，点了就搜设备。
          AndroidCastButton(sources: sources, quality: quality),
        ],
      ),
    );
  }
}
