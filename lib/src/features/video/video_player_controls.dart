import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../../core/app_responsive.dart';
import 'package:flutter/material.dart';
import 'player_settings_sheet.dart';
import 'floating_player.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../core/app_surface_tokens.dart';
import '../../core/format_duration.dart';
import '../../core/local_media_proxy.dart';
import '../../core/settings.dart';
import '../../core/configured_media_kit_video_player.dart';
import '../../core/video_quality.dart';
import '../../data/local/keyframe_repository.dart';
import '../../data/remote/han1me_api.dart';
import '../../domain/models/video.dart';
import '../../domain/models/video_title.dart';
import '../settings/settings_controller.dart';
import '../shared/press_scale.dart';
import '../../core/app_dialog.dart';
import '../shared/motion_icon.dart';
import 'player_overlay_surface.dart';
import 'player_menu_style.dart';

/// 进度条（带内边距的 Slider）在控制条里的占位高度，音量面板据此把弹层放到进度条上方。
///
/// 这里的两个滑块在深色控制条上要自己盖一套白轨道（见
/// [AppSurfaceTokens.darkTrackTheme]）。
const double _progressBarHeight = 24;

/// 按钮行里每个按钮的**实际**边长，以及整行的底部内边距。
///
/// 这一行的高度不是画出来的，是每个 IconButton 把它撑开的：默认 `minimumSize`
/// 是 40×40、点击区 48，整行就顶到 48 高，光改常量压不下去。真正生效的是 build
/// 收口处那个 `IconButtonTheme`，这里只声明「我们要多高」。
const double _buttonRowHeight = 30;
const double _buttonRowPadding = 2;

/// `VisualDensity.compact` 从 `minimumSize` 每边收掉的像素。
///
/// 行内按钮都带 compact，实测 `minimumSize: 38` 出来的是 30 —— 想要
/// [_buttonRowHeight] 这个真实尺寸，主题里得写成 `_buttonRowHeight + 8`。
const double _compactDensityInset = 8;

/// 选集面板一次显示四行，更多内容在面板内滚动。
const double _episodeMenuMaxHeight = 4 * playerMenuRowHeight;

const double _volumePanelWidth = 40;
const double _volumePanelHeight = 100;

// 上拉菜单给进度条留出间隙。
const double _menuGap = _progressBarHeight + 8;
const Offset _controlMenuOffset = Offset(-32, _menuGap);
const Offset _qualityMenuOffset = Offset(-14, _menuGap + 8);

/// 竖排滑杆的长度与宽度（旋转 270° 后长度就是面板里的竖向轨道）。
const double _volumeSliderLength = 70;
const double _volumeSliderThickness = 30;

class VideoPlayerControls extends StatefulWidget {
  const VideoPlayerControls({
    required this.controller,
    required this.fullscreen,
    required this.onFullscreen,
    required this.onInteraction,
    required this.video,
    required this.quality,
    required this.onQualitySelected,
    required this.onSuperResolutionSelected,
    this.superResolution,
    this.visible = true,
    this.animateIn = false,
    this.onHidden,
    this.onNext,
    this.onPrevious,
    this.onToggleMute,
    this.onBarHover,
    this.onEpisodeSelected,
    this.onFloat,
    this.keyframes = const [],
    super.key,
  });
  final VideoPlayerController controller;
  final ValueListenable<SuperResolutionMode>? superResolution;
  final bool fullscreen;
  final Future<void> Function() onFullscreen;
  final VoidCallback onInteraction;
  final VideoDetail video;
  final ValueListenable<String?> quality;
  final ValueChanged<VideoSource> onQualitySelected;
  final ValueChanged<SuperResolutionMode> onSuperResolutionSelected;

  /// 控制条是否可见：通过位移与淡入淡出过渡，隐藏时禁用指针交互。
  final bool visible;

  /// 重新挂载唤出时是否执行入场滑入淡入动画（首次首帧默认直接就绪）。
  final bool animateIn;

  /// 隐藏退出动画结束后回调，用于通知父级卸载控制条子树，避免隐藏态持续监听重绘。
  final VoidCallback? onHidden;
  final VoidCallback? onNext;
  final VoidCallback? onPrevious;
  final VoidCallback? onToggleMute;
  final ValueChanged<bool>? onBarHover;
  final ValueChanged<VideoCard>? onEpisodeSelected;

  /// 弹出系统级悬浮窗（独立窗口）。非桌面端不传。
  final VoidCallback? onFloat;

  /// 当前影片已保存的关键 H 帧时间点（毫秒），用于在进度条轨道绘制书签刻度。
  final List<int> keyframes;

  @override
  State<VideoPlayerControls> createState() => _VideoPlayerControlsState();
}

class _VideoPlayerControlsState extends State<VideoPlayerControls>
    with SingleTickerProviderStateMixin {
  double? _dragProgress;
  double? _hoverProgress;
  bool _barHovering = false;
  late final AnimationController _visibility;
  late final Animation<Offset> _slide;
  var _didStartInitialEnter = false;

  @override
  void initState() {
    super.initState();
    _visibility = AnimationController(
      vsync: this,
      duration: AppMotion.standard,
      value: widget.visible ? (widget.animateIn ? 0 : 1) : 0,
    );
    _slide = Tween<Offset>(
      begin: const Offset(0, 0.25),
      end: Offset.zero,
    ).animate(CurveTween(curve: AppMotion.settle).animate(_visibility));
    _visibility.addStatusListener(_onVisibilityStatus);
  }

  void _onVisibilityStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && !widget.visible) {
      widget.onHidden?.call();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final duration = motionDuration(context, AppMotion.standard);
    _visibility.duration = duration;
    if (!_didStartInitialEnter) {
      _didStartInitialEnter = true;
      if (widget.visible && widget.animateIn) {
        if (duration == Duration.zero) {
          _visibility.value = 1;
        } else {
          _visibility.forward();
        }
      }
    }
  }

  @override
  void didUpdateWidget(covariant VideoPlayerControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible == oldWidget.visible) return;
    final duration = motionDuration(context, AppMotion.standard);
    _visibility.duration = duration;
    if (widget.visible) {
      if (duration == Duration.zero) {
        _visibility.value = 1;
      } else {
        _visibility.forward();
      }
    } else {
      if (duration == Duration.zero) {
        _visibility.value = 0;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !widget.visible) widget.onHidden?.call();
        });
      } else {
        _visibility.reverse();
      }
    }
  }

  @override
  void dispose() {
    _visibility.removeStatusListener(_onVisibilityStatus);
    _visibility.dispose();
    super.dispose();
  }

  VideoPlayerController get controller => widget.controller;
  ValueListenable<SuperResolutionMode> get superResolution =>
      widget.superResolution ?? ConfiguredMediaKitVideoPlayer.effectiveSuperResolutionMode(controller);
  bool get fullscreen => widget.fullscreen;
  Future<void> Function() get onFullscreen => widget.onFullscreen;
  VoidCallback get onInteraction => widget.onInteraction;
  VideoDetail get video => widget.video;
  ValueListenable<String?> get quality => widget.quality;
  ValueChanged<VideoSource> get onQualitySelected => widget.onQualitySelected;
  ValueChanged<SuperResolutionMode> get onSuperResolutionSelected =>
      widget.onSuperResolutionSelected;
  VoidCallback? get onNext => widget.onNext;
  VoidCallback? get onPrevious => widget.onPrevious;
  VoidCallback? get onToggleMute => widget.onToggleMute;
  ValueChanged<bool>? get onBarHover => widget.onBarHover;
  ValueChanged<VideoCard>? get onEpisodeSelected => widget.onEpisodeSelected;
  VoidCallback? get onFloat => widget.onFloat;

  Future<void> _showSettings(BuildContext context) {
    final bar = context.findRenderObject() as RenderBox;
    final bottomInset = bar.size.height + 8;
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: AppLocalizations.of(context)!.psTitle,
      barrierColor: Colors.transparent,
      transitionDuration: motionDuration(context, AppMotion.dialog),
      pageBuilder: (context, animation, secondary) {
        final size = MediaQuery.sizeOf(context);
        final roomy = size.height - bottomInset >= 360;
        final top = roomy && size.height > 560 ? 52.0 : 8.0;
        final bottom = roomy ? bottomInset : 8.0;
        final wide =
            size.height - top - bottom < AppResponsive.scaled(context, 480) &&
            size.width >= AppResponsive.scaled(context, 760);
        final slide = animation.drive(CurveTween(curve: AppMotion.settle));
        return Padding(
          padding: EdgeInsets.fromLTRB(12, top, 12, bottom),
          child: Align(
            alignment: Alignment.bottomRight,
            child: SlideTransition(
              position: Tween(
                begin: const Offset(1.05, 0),
                end: Offset.zero,
              ).animate(slide),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: AppResponsive.scaled(context, wide ? 780 : 456),
                ),
                child: PlayerWheelGuardRegion(
                  child: PlayerSettingsSheet(
                    controller: controller,
                    twoColumns: wide,
                  ),
                ),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, secondary, child) =>
          FadeTransition(
            opacity: animation.drive(CurveTween(curve: AppMotion.settle)),
            child: child,
          ),
    );
  }

  @override
  Widget build(BuildContext controlsContext) => Positioned(
    left: 0,
    right: 0,
    bottom: 0,
    child: IgnorePointer(
      ignoring: !widget.visible,
      child: SlideTransition(
        position: _slide,
        child: FadeTransition(
          opacity: _visibility,
          child: MouseRegion(
            onEnter: (_) => onBarHover?.call(true),
            onExit: (_) => onBarHover?.call(false),
            child: Listener(
              behavior: HitTestBehavior.opaque,
              child: PlayerOverlaySurface.bottomBar(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
                  child: ValueListenableBuilder<VideoPlayerValue>(
                    valueListenable: controller,
                    builder: (context, value, _) {
                      final progress = value.duration == Duration.zero
                          ? 0.0
                          : value.position.inMilliseconds /
                                value.duration.inMilliseconds;
                      final displayProgress = (_dragProgress ?? progress)
                          .clamp(0.0, 1.0)
                          .toDouble();
                      final displayPosition = _dragProgress == null
                          ? value.position
                          : Duration(
                              milliseconds:
                                  (displayProgress *
                                          value.duration.inMilliseconds)
                                      .round(),
                            );
                // 已缓冲到的位置：直接画在进度条轨道上，卡住时一眼能看出
                // 是「缓冲没跟上」还是别的问题（比如解码/渲染卡住时缓冲条是跑在前面的）。
                final buffered = value.buffered.isEmpty
                    ? Duration.zero
                    : value.buffered.last.end;
                final totalMs = value.duration.inMilliseconds;
                final bufferedFraction = totalMs == 0
                    ? 0.0
                    : (buffered.inMilliseconds / totalMs).clamp(0.0, 1.0);
                final keyframeFractions = totalMs == 0 || widget.keyframes.isEmpty
                    ? const <double>[]
                    : [
                        for (final ms in widget.keyframes)
                          if (ms >= 0 && ms <= totalMs) ms / totalMs,
                      ];
                final previewFraction = _dragProgress ?? _hoverProgress;
                final previewDuration =
                    previewFraction == null || totalMs == 0
                    ? null
                    : Duration(milliseconds: (previewFraction * totalMs).round());
                final nearKeyframe =
                    previewDuration != null &&
                    widget.keyframes.any(
                      (ms) => (ms - previewDuration.inMilliseconds).abs() <= 3000,
                    );
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    LayoutBuilder(
                      builder: (context, trackBox) {
                        final trackWidth = trackBox.maxWidth;
                        const horizontalPad = 14.0;
                        final usable = (trackWidth - horizontalPad * 2).clamp(1.0, double.infinity);
                        final bubbleCenter = previewFraction == null
                            ? 0.0
                            : (horizontalPad + usable * previewFraction.clamp(0.0, 1.0))
                                .clamp(44.0, (trackWidth - 44.0).clamp(44.0, double.infinity));
                        return Stack(
                          clipBehavior: Clip.none,
                          children: [
                            if (previewDuration != null)
                              Positioned(
                                left: bubbleCenter - 44,
                                bottom: _progressBarHeight + 6,
                                child: IgnorePointer(
                                  child: PlayerOverlaySurface(
                                    radius: AppRadius.sm,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 4,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (nearKeyframe) ...[
                                          Icon(
                                            Symbols.bookmark_rounded,
                                            size: 14,
                                            fill: 1,
                                            color: playerSelectionColorOf(context),
                                          ),
                                          const SizedBox(width: 4),
                                        ],
                                        Text(
                                          formatDuration(previewDuration),
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            fontFeatures: [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            MouseRegion(
                              cursor: SystemMouseCursors.click,
                              onEnter: (_) => setState(() => _barHovering = true),
                              onHover: (event) {
                                final ratio =
                                    ((event.localPosition.dx - horizontalPad) / usable)
                                        .clamp(0.0, 1.0);
                                if (_hoverProgress == null ||
                                    (ratio - _hoverProgress!).abs() > 0.002) {
                                  setState(() => _hoverProgress = ratio);
                                }
                              },
                              onExit: (_) => setState(() {
                                _barHovering = false;
                                _hoverProgress = null;
                              }),
                              child: SizedBox(
                                height: _progressBarHeight,
                                child: SliderTheme(
                                  data: AppSurfaceTokens.darkTrackTheme.copyWith(
                                    trackHeight:
                                        (_barHovering || _dragProgress != null)
                                        ? 5
                                        : 3,
                                    trackShape: _BufferedTrackShape(
                                      fraction: bufferedFraction,
                                      keyframeFractions: keyframeFractions,
                                      keyframeColor: playerSelectionColorOf(
                                        context,
                                      ),
                                    ),
                                    thumbShape: RoundSliderThumbShape(
                                      enabledThumbRadius:
                                          (_barHovering || _dragProgress != null)
                                          ? 7
                                          : 6,
                                    ),
                                    overlayShape: const RoundSliderOverlayShape(
                                      overlayRadius: 14,
                                    ),
                                    valueIndicatorShape:
                                        const DropSliderValueIndicatorShape(),
                                    valueIndicatorColor: Colors.white,
                                    valueIndicatorTextStyle: TextStyle(
                                      color: Colors.black.withValues(alpha: 0.87),
                                    ),
                                    year2023: true,
                                  ),
                                  child: Slider(
                                    value: displayProgress,
                                    onChangeStart: (next) {
                                      setState(() => _dragProgress = next);
                                      onInteraction();
                                    },
                                    onChanged: (next) {
                                      setState(() => _dragProgress = next);
                                      onInteraction();
                                    },
                                    onChangeEnd: (next) {
                                      setState(() => _dragProgress = null);
                                      if (value.duration > Duration.zero) {
                                        controller.seekTo(
                                          Duration(
                                            milliseconds:
                                                (next *
                                                        value
                                                            .duration
                                                            .inMilliseconds)
                                                    .round(),
                                          ),
                                        );
                                      }
                                      onInteraction();
                                    },
                                  ),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        8,
                        0,
                        8,
                        _buttonRowPadding,
                      ),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final l10n = AppLocalizations.of(context)!;
                          // 窄窗口下把冷门操作收进「更多」，避免图标行溢出
                          final roomy = constraints.maxWidth >= 620;
                          // 画中画小窗（380 逻辑像素）里，7 个 48px 按钮加时间文本要 440px，
                          // 必然溢出、右侧的全屏/画中画被裁掉。用 IconButtonTheme 把这一行的
                          // 按钮统一收到 32px —— Skip 与音量是各自独立的组件，只有主题能一次
                          // 改到它们内部的 IconButton。
                          final tight = constraints.maxWidth < 420;
                          final row = Row(
                            children: [
                              if (onPrevious != null)
                                PressScale(
                                  child: IconButton(
                                    style: playerOverlayIconStyle,
                                    tooltip: AppLocalizations.of(
                                      context,
                                    )!.vpPrevEpisode,
                                    visualDensity: VisualDensity.compact,
                                    onPressed: onPrevious,
                                    icon: const Icon(
                                      Symbols.skip_previous_rounded,
                                    ),
                                  ),
                                ),
                              PressScale(
                                child: IconButton(
                                  style: playerOverlayIconStyle,
                                  tooltip: value.isPlaying
                                      ? l10n.pause
                                      : l10n.play,
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () {
                                    value.isPlaying
                                        ? controller.pause()
                                        : controller.play();
                                    onInteraction();
                                  },
                                  icon: MotionStateIcon(
                                    icon: value.isPlaying
                                        ? Symbols.pause_rounded
                                        : Symbols.play_arrow_rounded,
                                  ),
                                ),
                              ),
                              // 快进按钮：从顶部条移到左下角控制行
                              VideoPlayerSkipButton(
                                controller: controller,
                                onInteraction: onInteraction,
                              ),
                              _InlineVolumeSlider(
                                onToggleMute: onToggleMute,
                                compact: !roomy,
                                controller: controller,
                                onInteraction: onInteraction,
                              ),
                              // 时间文本：固定宽度，不参与 flex。
                              //
                              // 实测（test/player_controls_alignment_test.dart）：把它包进
                              // Flexible(flex:1) 会与后面的 Spacer(flex:1) 平分剩余空间，
                              // 窄窗口下确实能自动收缩防溢出，但**宽窗口下会让整行铺不满、
                              // 右侧按钮离开右缘上百像素**（1000 逻辑像素时实测偏 130.8px）。
                              // 实测时间文本自身宽度 197.3px 在任何宽度下都够用，真正会溢出
                              // 的是右侧那一组菜单，所以防溢出交给下面的 Expanded，而不是这里。
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth:
                                      constraints.maxWidth *
                                      (tight ? .27 : .32),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                  child: Text(
                                    tight
                                        ? formatDuration(displayPosition)
                                        : '${formatDuration(displayPosition)} / ${formatDuration(value.duration)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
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
                              ),
                              // 右侧按钮组：吃掉剩余空间并右对齐。
                              //
                              // 用 Expanded + Align 而不是「Spacer + 固定子节点」：Expanded 会把
                              // 剩余宽度全部拿走后交给 Align 右对齐，右侧按钮因此始终贴右缘；
                              // 而里面加一层 SingleChildScrollView(horizontal) 让**极窄窗口**下
                              // 按钮组自己可横向滚动，而不是把这一行撑破（原 Flexible 写法的用意）。
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerRight,
                                  child: SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    reverse: true,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      spacing: tight ? 2 : 8,
                                      children: [
                                        if (roomy) ...[
                                          if (onNext != null)
                                            _NextEpisodeButton(onTap: onNext!),
                                          _LoopButton(),
                                          _AspectMenu(),
                                          if (onEpisodeSelected != null &&
                                              video.playlist.isNotEmpty)
                                            _EpisodeMenu(
                                              video: video,
                                              onSelected: onEpisodeSelected!,
                                            ),
                                          _Anime4KMenu(
                                            mode: superResolution,
                                            onSelected:
                                                onSuperResolutionSelected,
                                          ),
                                          if (video.sources.isNotEmpty)
                                            _QualityMenu(
                                              videoId: video.id,
                                              sources: video.sources,
                                              quality: quality,
                                              onSelected: onQualitySelected,
                                            ),
                                          _SpeedMenu(
                                            controller: controller,
                                            onInteraction: onInteraction,
                                          ),
                                        ] else
                                          VideoPlayerPortraitMoreMenu(
                                            superResolution: superResolution,
                                            controller: controller,
                                            video: video,
                                            quality: quality,
                                            onQualitySelected:
                                                onQualitySelected,
                                            onSuperResolutionSelected:
                                                onSuperResolutionSelected,
                                          ),
                                        PressScale(
                                          child: IconButton(
                                            style: playerOverlayIconStyle,
                                            tooltip: AppLocalizations.of(
                                              context,
                                            )!.psTitle,
                                            visualDensity:
                                                VisualDensity.compact,
                                            onPressed: () =>
                                                _showSettings(controlsContext),
                                            icon: const Icon(
                                              Symbols.settings_rounded,
                                            ),
                                          ),
                                        ),
                                        ValueListenableBuilder<bool>(
                                          valueListenable: floatingMiniMode,
                                          builder: (context, mini, _) => PressScale(
                                            child: IconButton(
                                              style: playerOverlayIconStyle,
                                              tooltip: mini
                                                  ? l10n.restoreWindow
                                                  : l10n.floatWindow,
                                              visualDensity:
                                                  VisualDensity.compact,
                                              onPressed: mini && !fullscreen
                                                  ? exitMiniWindow
                                                  : onFloat ??
                                                        () => enterMiniWindow(),
                                              icon: Icon(
                                                mini
                                                    ? Symbols
                                                          .open_in_full_rounded
                                                    : Symbols
                                                          .picture_in_picture_rounded,
                                              ),
                                            ),
                                          ),
                                        ),
                                        PressScale(
                                          child: IconButton(
                                            style: playerOverlayIconStyle,
                                            tooltip: fullscreen
                                                ? l10n.exitFullscreen
                                                : l10n.fullscreenPlayback,
                                            visualDensity:
                                                VisualDensity.compact,
                                            onPressed: onFullscreen,
                                            icon: Icon(
                                              fullscreen
                                                  ? Symbols
                                                        .fullscreen_exit_rounded
                                                  : Symbols.fullscreen_rounded,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          );
                          // 整行统一套一遍尺寸：IconButton 默认 40 的框 + 48 的点击区，
                          // 这一行就被撑到 48 高，压不下去。compact 还会每边再收 8，
                          // 所以 minimumSize 要写 edge + 8，出来的实际边长才等于 edge。
                          // `tight`（画中画 380px）再紧一档，否则 7 个按钮加时间文本必然溢出。
                          final edge = tight ? 24.0 : _buttonRowHeight;
                          final box = edge + _compactDensityInset;
                          return IconButtonTheme(
                            data: IconButtonThemeData(
                              style: ButtonStyle(
                                minimumSize: WidgetStatePropertyAll(
                                  Size(box, box),
                                ),
                                padding: const WidgetStatePropertyAll(
                                  EdgeInsets.zero,
                                ),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ).merge(IconButtonTheme.of(context).style),
                            ),
                            child: row,
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    ),
          ),
        ),
      ),
  );
}

class _NextEpisodeButton extends StatelessWidget {
  const _NextEpisodeButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: PressScale(
        child: FilledButton.icon(
          onPressed: onTap,
          style: FilledButton.styleFrom(
            backgroundColor: Colors.white10,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: AppRadius.all(AppRadius.sm),
            ),
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            textStyle: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          iconAlignment: IconAlignment.end,
          icon: const Icon(Symbols.skip_next_rounded, size: 18),
          label: Text(AppLocalizations.of(context)!.vpNextEpisode),
        ),
      ),
    );
  }
}

/// 在原本的进度条轨道下面先画一段「已缓冲」的亮色。
///
/// 画在原本的轨道之前，所以未播放的半透明轨道会盖在上面（变成稍亮的一段），
/// 已播放的白色段照旧盖在最上层：视觉上就是常见在线视频的
/// 「已播放 / 已缓冲 / 未加载」三段。
class _BufferedTrackShape extends RoundedRectSliderTrackShape {
  const _BufferedTrackShape({
    required this.fraction,
    this.keyframeFractions = const [],
    this.keyframeColor = Colors.amber,
  });

  /// 已缓冲比例（0-1）。
  final double fraction;

  /// 已保存的关键 H 帧在轨道上的归一化位置集合（0-1）。
  final List<double> keyframeFractions;

  /// 关键帧书签刻度点的填充颜色。
  final Color keyframeColor;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    final rect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    final width = rect.width * fraction.clamp(0.0, 1.0);
    if (width > 0 && rect.height > 0) {
      context.canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(rect.left, rect.top, width, rect.height),
          Radius.circular(rect.height / 2),
        ),
        Paint()..color = Colors.white54,
      );
    }
    super.paint(
      context,
      offset,
      parentBox: parentBox,
      sliderTheme: sliderTheme,
      enableAnimation: enableAnimation,
      textDirection: textDirection,
      thumbCenter: thumbCenter,
      secondaryOffset: secondaryOffset,
      isDiscrete: isDiscrete,
      isEnabled: isEnabled,
      additionalActiveTrackHeight: additionalActiveTrackHeight,
    );
    if (keyframeFractions.isNotEmpty && rect.height > 0) {
      final dotPaint = Paint()..color = keyframeColor;
      final cy = rect.center.dy;
      final r = (rect.height * 0.72).clamp(2.5, 4.0);
      for (final kf in keyframeFractions) {
        final cx = rect.left + rect.width * kf.clamp(0.0, 1.0);
        context.canvas.drawCircle(Offset(cx, cy), r, dotPaint);
      }
    }
  }
}

/// 左下角的音量入口：点开后用竖排滑杆调音量（桌面端调的是播放器音量）。
class VideoPlayerVolumeButton extends StatelessWidget {
  const VideoPlayerVolumeButton({
    required this.controller,
    required this.onInteraction,
    super.key,
  });
  final VideoPlayerController controller;
  final VoidCallback onInteraction;

  @override
  Widget build(
    BuildContext context,
  ) => ValueListenableBuilder<VideoPlayerValue>(
    valueListenable: controller,
    builder: (context, value, _) => MenuAnchor(
      // 控制条贴在播放器底部，音量面板固定弹在按钮正上方（对齐按钮左上角）
      // 半透明圆角面板，压在进度条上方而不是盖住它
      style: playerMenuPanelStyle(alignment: Alignment.topLeft),
      menuChildren: playerMenuPanel(
        [
          SizedBox(
            width: _volumePanelWidth,
            height: _volumePanelHeight,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  SizedBox(
                    height: _volumeSliderLength,
                    // 旋转 270° 让滑杆变成下小上大的竖条
                    child: RotatedBox(
                      quarterTurns: 3,
                      child: SizedBox(
                        width: _volumeSliderLength,
                        height: _volumeSliderThickness,
                        child: ValueListenableBuilder<VideoPlayerValue>(
                          valueListenable: controller,
                          builder: (context, current, _) => SliderTheme(
                            data: AppSurfaceTokens.darkTrackTheme.copyWith(
                              trackHeight: 3,
                              thumbShape: const RoundSliderThumbShape(
                                enabledThumbRadius: 5,
                              ),
                              overlayShape: const RoundSliderOverlayShape(
                                overlayRadius: 10,
                              ),
                              inactiveTrackColor: Colors.white30,
                              year2023: true,
                            ),
                            child: Slider(
                              value: current.volume.clamp(0.0, 1.0).toDouble(),
                              onChanged: (next) {
                                controller.setVolume(next);
                                onInteraction();
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  ValueListenableBuilder<VideoPlayerValue>(
                    valueListenable: controller,
                    builder: (context, current, _) => Text(
                      '${(current.volume.clamp(0.0, 1.0) * 100).round()}%',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        radius: AppRadius.md,
        padding: EdgeInsets.zero,
      ),
      builder: (context, menu, child) => PressScale(
        child: IconButton(
          style: playerOverlayIconStyle,
          visualDensity: VisualDensity.compact,
          tooltip: AppLocalizations.of(context)!.volume,
          // 用 position 直接指定弹层位置：面板顶边 = 按钮顶边 - (面板高度 + 进度条高度 + 间距)，也就是让它停在进度条上方
          onPressed: () => menu.isOpen
              ? menu.close()
              : menu.open(
                  position: const Offset(
                    (_buttonRowHeight - _volumePanelWidth) / 2,
                    -(_volumePanelHeight + _menuGap),
                  ),
                ),
          icon: Icon(
            value.volume <= 0
                ? Symbols.volume_off_rounded
                : (value.volume < .5
                      ? Symbols.volume_down_rounded
                      : Symbols.volume_up_rounded),
          ),
        ),
      ),
    ),
  );
}

class VideoPlayerSkipButton extends ConsumerWidget {
  const VideoPlayerSkipButton({
    required this.controller,
    required this.onInteraction,
    super.key,
  });
  final VideoPlayerController controller;
  final VoidCallback onInteraction;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final seconds = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.skipSeconds ?? 80),
    );
    return GestureDetector(
      onLongPress: () => _configure(context, ref, seconds),
      child: PressScale(
        child: IconButton(
          style: playerOverlayIconStyle,
          tooltip: AppLocalizations.of(context)!.seconds(seconds),
          visualDensity: VisualDensity.compact,
          onPressed: () {
            final value = controller.value;
            final target = (value.position.inSeconds + seconds).clamp(
              0,
              value.duration.inSeconds,
            );
            controller.seekTo(Duration(seconds: target));
            onInteraction();
          },
          icon: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              const Icon(Symbols.fast_forward_rounded),
              Positioned(
                right: -4,
                bottom: -4,
                child: Text(
                  '${seconds}s',
                  style: const TextStyle(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                    height: 1,
                    shadows: [Shadow(color: Colors.black87, blurRadius: 2)],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _configure(
    BuildContext context,
    WidgetRef ref,
    int current,
  ) async {
    final result = await showAppDialog<int>(
      context: context,
      builder: (_) => _SkipSecondsDialog(initialValue: '$current'),
    );
    if (context.mounted && result != null && result > 0) {
      await ref
          .read(settingsProvider.notifier)
          .saveChanges((settings) => settings.copyWith(skipSeconds: result));
    }
  }
}

class _SkipSecondsDialog extends StatefulWidget {
  const _SkipSecondsDialog({required this.initialValue});
  final String initialValue;

  @override
  State<_SkipSecondsDialog> createState() => _SkipSecondsDialogState();
}

class _SkipSecondsDialogState extends State<_SkipSecondsDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );

  int? get _validSeconds {
    final value = int.tryParse(_controller.text);
    return value != null && value > 0 && value <= 3600 ? value : null;
  }

  void _save() {
    final value = _validSeconds;
    if (value != null) Navigator.pop(context, value);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AlertDialog(
      title: Text(l10n.seconds(int.tryParse(widget.initialValue) ?? 0)),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(
          filled: true,
          helperText: '${l10n.seconds(1)} – ${l10n.seconds(3600)}',
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
        ),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _save(),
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
            onPressed: _validSeconds == null ? null : _save,
            child: Text(l10n.save),
          ),
        ),
      ],
    );
  }
}

class _AspectMenu extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final aspect = ref.watch(
      settingsProvider.select(
        (s) => s.valueOrNull?.videoAspectRatio ?? VideoAspectRatio.auto,
      ),
    );
    return MenuAnchor(
      style: playerMenuPanelStyle(),
      alignmentOffset: _controlMenuOffset,
      builder: (context, controller, child) => PressScale(
        child: IconButton(
          style: playerOverlayIconStyle,
          tooltip: AppLocalizations.of(context)!.videoAspectRatio,
          onPressed: () =>
              controller.isOpen ? controller.close() : controller.open(),
          icon: const Icon(Symbols.aspect_ratio_rounded),
        ),
      ),
      menuChildren: playerMenuPanel(
        VideoAspectRatio.values
            .map(
              (item) => playerMenuItem(
                onPressed: () => ref
                    .read(settingsProvider.notifier)
                    .saveChanges(
                      (settings) => settings.copyWith(videoAspectRatio: item),
                    ),
                selected: item == aspect,
                child: Text(_aspectLabel(AppLocalizations.of(context)!, item)),
              ),
            )
            .toList(),
      ),
    );
  }
}

class _LoopButton extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.loopPlayback ?? false),
    );
    return PressScale(
      child: IconButton(
        style: IconButton.styleFrom(overlayColor: Colors.transparent),
        color: on ? playerSelectionColorOf(context) : Colors.white,
        tooltip: AppLocalizations.of(context)!.vpLoopPlayback,
        visualDensity: VisualDensity.compact,
        onPressed: () => ref
            .read(settingsProvider.notifier)
            .saveChanges((s) => s.copyWith(loopPlayback: !on)),
        icon: const Icon(Symbols.repeat_rounded),
      ),
    );
  }
}

class _InlineVolumeSlider extends StatefulWidget {
  const _InlineVolumeSlider({
    required this.controller,
    required this.onToggleMute,
    required this.compact,
    required this.onInteraction,
  });
  final VideoPlayerController controller;
  final VoidCallback onInteraction;
  final VoidCallback? onToggleMute;
  final bool compact;

  @override
  State<_InlineVolumeSlider> createState() => _InlineVolumeSliderState();
}

class _InlineVolumeSliderState extends State<_InlineVolumeSlider> {
  bool _dragging = false;
  double? _local;

  double _beforeMute = 1;

  void _mute() {
    final volume = widget.controller.value.volume;
    if (widget.onToggleMute != null) {
      widget.onToggleMute!();
    } else if (volume == 0) {
      widget.controller.setVolume(_beforeMute);
    } else {
      _beforeMute = volume;
      widget.controller.setVolume(0);
    }
    widget.onInteraction();
  }

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      PressScale(
        child: IconButton(
          style: playerOverlayIconStyle,
          visualDensity: VisualDensity.compact,
          onPressed: _mute,
          tooltip: widget.controller.value.volume == 0
              ? AppLocalizations.of(context)!.vpUnmute
              : AppLocalizations.of(context)!.hotkeyActionMute,
          icon: Icon(
            widget.controller.value.volume == 0
                ? Symbols.volume_off_rounded
                : Symbols.volume_up_rounded,
            size: 20,
          ),
        ),
      ),
      if (!widget.compact)
        SizedBox(
          width: 96,
          child: ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: widget.controller,
            builder: (context, v, _) {
              final vol = (_dragging ? (_local ?? v.volume) : v.volume).clamp(
                0.0,
                1.0,
              );
              return SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 6,
                  ),
                  overlayShape: SliderComponentShape.noOverlay,
                  activeTrackColor: playerSelectionColorOf(context),
                  inactiveTrackColor: Colors.white30,
                  thumbColor: Colors.white,
                ),
                child: Slider(
                  value: vol,
                  min: 0,
                  max: 1,
                  onChangeStart: (_) {
                    setState(() => _dragging = true);
                    widget.onInteraction();
                  },
                  onChanged: (x) {
                    setState(() => _local = x);
                    widget.controller.setVolume(x);
                  },
                  onChangeEnd: (_) {
                    setState(() => _dragging = false);
                    widget.onInteraction();
                  },
                ),
              );
            },
          ),
        ),
    ],
  );
}

class _EpisodeMenu extends StatelessWidget {
  const _EpisodeMenu({required this.video, required this.onSelected});
  final VideoDetail video;
  final ValueChanged<VideoCard> onSelected;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    style: playerMenuPanelStyle(),
    alignmentOffset: _controlMenuOffset,
    builder: (context, controller, child) => PressScale(
      child: IconButton(
        style: playerOverlayIconStyle,
        tooltip: AppLocalizations.of(context)!.episodeList,
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
        icon: const Icon(Symbols.view_list_rounded),
      ),
    ),
    menuChildren: playerMenuPanel(
      // 一集 40 高（TextButton 的 minimumSize），露出四集就够翻页了；
      // 集数多的番有几十集，不限高会一路长到屏幕外。
      maxHeight: _episodeMenuMaxHeight,
      video.playlist
          .asMap()
          .entries
          .map(
            (entry) => playerMenuItem(
              onPressed: entry.value.id == video.id
                  ? null
                  : () => onSelected(entry.value),
              selected: entry.value.id == video.id,
              center: false,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: (MediaQuery.sizeOf(context).width * .36).clamp(
                    120.0,
                    280.0,
                  ),
                ),
                child: Text(
                  '${(entry.key + 1).toString().padLeft(2, '0')}    ${episodeTitleAfterNumber(entry.value.title, entry.key + 1)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          )
          .toList(),
    ),
  );
}

class VideoPlayerPortraitMoreMenu extends ConsumerWidget {
  const VideoPlayerPortraitMoreMenu({
    required this.superResolution,
    required this.controller,
    required this.video,
    required this.quality,
    required this.onQualitySelected,
    required this.onSuperResolutionSelected,
    super.key,
  });
  final VideoPlayerController controller;
  final VideoDetail video;
  final ValueListenable<String?> quality;
  final ValueChanged<VideoSource> onQualitySelected;
  final ValueChanged<SuperResolutionMode> onSuperResolutionSelected;

  final ValueListenable<SuperResolutionMode> superResolution;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final aspect = ref.watch(settingsProvider.select(
      (s) => s.valueOrNull?.videoAspectRatio ?? VideoAspectRatio.auto,
    ));
    return ListenableBuilder(
      listenable: Listenable.merge([controller, quality]),
      builder: (context, _) => MenuAnchor(
        style: playerMenuPanelStyle(),
        alignmentOffset: _controlMenuOffset,
        builder: (context, menu, child) => PressScale(
          child: IconButton(
            style: playerOverlayIconStyle,
            tooltip: AppLocalizations.of(context)!.more,
            onPressed: () => menu.isOpen ? menu.close() : menu.open(),
            icon: const Icon(Symbols.more_vert_rounded),
          ),
        ),
        menuChildren: playerMenuPanel([
          playerSubmenu(
            rowIndex: 0,
            menuChildren: VideoAspectRatio.values
                .map(
                  (item) => playerMenuItem(
                    onPressed: () => ref
                        .read(settingsProvider.notifier)
                        .saveChanges(
                          (settings) =>
                              settings.copyWith(videoAspectRatio: item),
                        ),
                    selected: item == aspect,
                    child: Text(
                      _aspectLabel(AppLocalizations.of(context)!, item),
                    ),
                  ),
                )
                .toList(),
            child: Text(AppLocalizations.of(context)!.videoAspectRatio),
          ),
          playerSubmenu(
            rowIndex: 1,
            menuChildren: <double>[.5, .75, 1, 1.25, 1.5, 2, 3]
                .map(
                  (speed) => playerMenuItem(
                    onPressed: () => controller.setPlaybackSpeed(speed),
                    selected: controller.value.playbackSpeed == speed,
                    child: Text(playerSpeedLabel(speed)),
                  ),
                )
                .toList(),
            child: Text(AppLocalizations.of(context)!.playbackSpeed),
          ),
          playerSubmenu(
            rowIndex: 2,
            menuChildren: _superResolutionItems(context, superResolution, onSuperResolutionSelected),
            child: Text(AppLocalizations.of(context)!.superResolution),
          ),
          if (video.sources.isNotEmpty)
            playerSubmenu(
              rowIndex: 3,
              // 从高到低排，标签把 2160 显示成「4K」——站点给的是裸数字且
              // 顺序不保证，直接照原样显示时最高画质常常不在第一个。
              menuChildren: sortSourcesByQuality(video.sources)
                  .map(
                    (source) => playerMenuItem(
                      onPressed: () => onQualitySelected(source),
                      selected: source.quality == quality.value,
                      child: Text(qualityLabelOf(source.quality)),
                    ),
                  )
                  .toList(),
              child: Text(AppLocalizations.of(context)!.quality),
            ),
          if (video.sources.isNotEmpty)
            playerMenuItem(
              onPressed: () => _openExternal(video.sources, quality.value),
              leadingIcon: const Icon(Symbols.open_in_new_rounded),
              child: Text(AppLocalizations.of(context)!.externalPlayback),
            ),
        ]),
      ),
    );
  }

  Future<void> _openExternal(List<VideoSource> sources, String? current) async {
    final source =
        sources.where((source) => source.quality == current).firstOrNull ??
        sources.first;
    await launchUrl(
      Uri.parse(source.url),
      mode: LaunchMode.externalApplication,
    );
  }
}

class VideoPlayerFullscreenMoreMenu extends StatelessWidget {
  const VideoPlayerFullscreenMoreMenu({
    required this.sources,
    required this.quality,
    super.key,
  });
  final List<VideoSource> sources;
  final ValueListenable<String?> quality;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    style: playerMenuPanelStyle(),
    alignmentOffset: _controlMenuOffset,
    builder: (context, menu, child) => PressScale(
      child: IconButton(
        style: playerOverlayIconStyle,
        tooltip: AppLocalizations.of(context)!.more,
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: const Icon(Symbols.more_vert_rounded),
      ),
    ),
    menuChildren: playerMenuPanel([
      if (sources.isNotEmpty)
        playerMenuItem(
          onPressed: () => _openExternal(),
          leadingIcon: const Icon(Symbols.open_in_new_rounded),
          child: Text(AppLocalizations.of(context)!.externalPlayback),
        ),
    ]),
  );

  Future<void> _openExternal() async {
    final source =
        sources
            .where((source) => source.quality == quality.value)
            .firstOrNull ??
        sources.first;
    await launchUrl(
      Uri.parse(source.url),
      mode: LaunchMode.externalApplication,
    );
  }
}

String _superResolutionLabel(AppLocalizations l10n, SuperResolutionMode mode) =>
    switch (mode) {
      SuperResolutionMode.off => l10n.vpOff,
      SuperResolutionMode.efficiency => l10n.vpSrEfficiency,
      SuperResolutionMode.quality => l10n.vpSrQuality,
      SuperResolutionMode.natural => l10n.vpSrSmooth,
    };

String _aspectLabel(AppLocalizations l10n, VideoAspectRatio aspect) =>
    switch (aspect) {
      VideoAspectRatio.auto => l10n.vpAuto,
      VideoAspectRatio.crop => l10n.vpCrop,
      VideoAspectRatio.stretch => l10n.vpStretch,
      VideoAspectRatio.ratio4x3 => '4:3',
    };

// 菜单项位于独立浮层，打开期间也要响应片源尺寸回报和异步切档。
List<Widget> _superResolutionItems(
  BuildContext context,
  ValueListenable<SuperResolutionMode> mode,
  ValueChanged<SuperResolutionMode> onSelected,
) => [
  for (final option in const [
    SuperResolutionMode.off,
    SuperResolutionMode.natural,
    SuperResolutionMode.efficiency,
    SuperResolutionMode.quality,
  ])
    ValueListenableBuilder<SuperResolutionMode>(
      valueListenable: mode,
      builder: (context, active, child) => playerMenuItem(
        onPressed: () => onSelected(option),
        selected: option == active,
        child: child!,
      ),
      child: Text(_superResolutionLabel(AppLocalizations.of(context)!, option)),
    ),
];

class _Anime4KMenu extends StatelessWidget {
  const _Anime4KMenu({required this.mode, required this.onSelected});

  final ValueListenable<SuperResolutionMode> mode;
  final ValueChanged<SuperResolutionMode> onSelected;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    style: playerMenuPanelStyle(),
    alignmentOffset: _controlMenuOffset,
    builder: (context, menu, child) => ValueListenableBuilder<SuperResolutionMode>(
      valueListenable: mode,
      builder: (context, active, _) {
        final on = active != SuperResolutionMode.off;
        return PressScale(
          child: IconButton(
            style: playerOverlayIconStyle,
            isSelected: on,
            tooltip: AppLocalizations.of(context)!.superResolution,
            onPressed: () => menu.isOpen ? menu.close() : menu.open(),
            icon: Icon(
              Symbols.auto_awesome_rounded,
              fill: on ? 1 : 0,
              color: on ? playerSelectionColorOf(context) : Colors.white,
            ),
          ),
        );
      },
    ),
    menuChildren: playerMenuPanel(_superResolutionItems(context, mode, onSelected)),
  );
}

class _QualityMenu extends ConsumerWidget {
  const _QualityMenu({
    required this.videoId,
    required this.sources,
    required this.quality,
    required this.onSelected,
  });
  final String videoId;
  final List<VideoSource> sources;
  final ValueListenable<String?> quality;
  final ValueChanged<VideoSource> onSelected;

  void _warmUpAlternatives(WidgetRef ref, String? current) {
    final baseUrl =
        ref.read(settingsProvider).valueOrNull?.resolvedBaseUrl ??
        'https://hanime1.me';
    final candidates = sortSourcesByQuality(sources)
        .where(
          (source) =>
              source.quality != current &&
              LocalMediaProxy.isProgressiveNetworkUrl(source.url),
        )
        .take(2);
    for (final source in candidates) {
      final headers = <String, String>{
        ...?source.headers,
        if (source.headers == null) 'User-Agent': Han1meApi.userAgent,
        if (source.headers == null) 'Referer': '$baseUrl/watch?v=$videoId',
      };
      unawaited(LocalMediaProxy.instance.warmUp(source.url, headers: headers));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => ValueListenableBuilder<String?>(
    valueListenable: quality,
    builder: (context, current, _) => MenuAnchor(
      style: playerMenuPanelStyle(),
      alignmentOffset: _qualityMenuOffset,
      builder: (context, menu, child) => PressScale(
        child: InkWell(
          onTap: () {
            if (menu.isOpen) {
              menu.close();
            } else {
              _warmUpAlternatives(ref, current);
              menu.open();
            }
          },
          borderRadius: BorderRadius.circular(AppRadius.sm),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Symbols.high_quality_rounded,
                  color: Colors.white,
                  size: 18,
                ),
                const SizedBox(width: 4),
                Text(
                  current == null
                      ? AppLocalizations.of(context)!.vpAuto
                      : qualityLabelOf(current),
                  style: TextStyle(
                    color: menu.isOpen
                        ? playerSelectionColorOf(context)
                        : Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    shadows: const [
                      Shadow(
                        color: Colors.black87,
                        blurRadius: 4,
                        offset: Offset(0, 1),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      menuChildren: playerMenuPanel(
        // 与竖屏菜单同一套：从高到低排 + 2160 显示成「4K」。
        // 站点给的顺序不保证（实测有 720 排在 1080 前面的），原样显示时
        // 「最高画质」不在第一个，用户每次都要扫一遍。
        sortSourcesByQuality(sources).map((source) {
          final selected = source.quality == current;
          return playerMenuItem(
            onPressed: () => onSelected(source),
            selected: selected,
            child: Text(qualityLabelOf(source.quality)),
          );
        }).toList(),
      ),
    ),
  );
}

class _SpeedMenu extends StatelessWidget {
  const _SpeedMenu({required this.controller, required this.onInteraction});
  final VideoPlayerController controller;
  final VoidCallback onInteraction;
  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<VideoPlayerValue>(
        valueListenable: controller,
        builder: (context, value, _) => MenuAnchor(
          style: playerMenuPanelStyle(),
          alignmentOffset: _controlMenuOffset,
          builder: (context, menu, child) => PressScale(
            child: IconButton(
              style: playerOverlayIconStyle,
              tooltip: AppLocalizations.of(context)!.playbackSpeed,
              onPressed: () => menu.isOpen ? menu.close() : menu.open(),
              icon: const Icon(Symbols.speed_rounded),
            ),
          ),
          menuChildren: playerMenuPanel(
            <double>[.5, .75, 1, 1.25, 1.5, 2, 3].map((speed) {
              final selected = value.playbackSpeed == speed;
              return playerMenuItem(
                onPressed: () {
                  controller.setPlaybackSpeed(speed);
                  onInteraction();
                },
                selected: selected,
                child: Text(playerSpeedLabel(speed)),
              );
            }).toList(),
          ),
        ),
      );
}

class VideoKeyframeDrawer extends ConsumerWidget {
  const VideoKeyframeDrawer({
    required this.video,
    required this.controller,
    super.key,
  });
  final VideoDetail video;
  final ValueListenable<VideoPlayerController?> controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final keyframes =
        ref.watch(keyframesProvider(video.id)).valueOrNull ?? const <int>[];
    return Drawer(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      child: PlayerOverlaySurface(
        dense: true,
        radius: 0,
        child: SafeArea(
          child: Column(
            children: [
              ListTile(
                title: Text(AppLocalizations.of(context)!.keyframes),
                subtitle: Text(
                  video.displayTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: keyframes.isEmpty
                    ? Center(
                        child: Text(AppLocalizations.of(context)!.noKeyframes),
                      )
                    : ListView.separated(
                        itemCount: keyframes.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final position = keyframes[index];
                          return ListTile(
                            title: Text(_formatKeyframe(position)),
                            subtitle: Text('$position ms'),
                            onTap: () {
                              controller.value?.seekTo(
                                Duration(milliseconds: position),
                              );
                              Navigator.of(context).pop();
                            },
                            trailing: PressScale(
                              child: IconButton(
                                icon: const Icon(Symbols.delete_rounded),
                                onPressed: () => ref
                                    .read(keyframesProvider(video.id).notifier)
                                    .remove(position),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatKeyframe(int positionMs) {
    final position = Duration(milliseconds: positionMs);
    final minutes = position.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = position.inSeconds.remainder(60).toString().padLeft(2, '0');
    return position.inHours > 0
        ? '${position.inHours}:$minutes:$seconds'
        : '$minutes:$seconds';
  }
}
