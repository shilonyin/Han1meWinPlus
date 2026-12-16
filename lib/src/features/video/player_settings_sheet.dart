import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import '../shared/press_scale.dart';
import '../../core/app_design_tokens.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_radius.dart';
import '../../../l10n/app_localizations.dart';
import '../../core/settings.dart';
import '../settings/settings_controller.dart';
import '../../core/configured_media_kit_video_player.dart';
import 'player_overlay_surface.dart';

String playerSpeedLabel(double speed) =>
    '${speed == speed.truncateToDouble() ? speed.toInt() : speed}×';

/// 播放器内的「设置」面板（仅针对当前播放器：速度 / 自动下一集 / 画面 / 声音）。
///
/// 循环播放不在这里：它由底栏的循环按钮控制（见 `_LoopButton`），全局默认在
/// 设置 → 播放设置里。
class PlayerSettingsSheet extends ConsumerStatefulWidget {
  const PlayerSettingsSheet({required this.controller, super.key});

  final dynamic controller;

  @override
  ConsumerState<PlayerSettingsSheet> createState() =>
      _PlayerSettingsSheetState();
}

class _PlayerSettingsSheetState extends ConsumerState<PlayerSettingsSheet> {
  late double _speed;
  late double _brightness;
  late double _contrast;
  late double _saturation;
  late double _gamma;
  late VideoColorPreset _preset;

  @override
  void initState() {
    super.initState();
    _speed = (widget.controller.value.playbackSpeed as num).toDouble();
    final settings =
        ref.read(settingsProvider).valueOrNull ?? const AppSettings();
    _brightness = settings.videoBrightness;
    _contrast = settings.videoContrast;
    _saturation = settings.videoSaturation;
    _gamma = settings.videoGamma;
    _preset = settings.videoColorPreset;
  }

  static const _speeds = <double>[0.5, 0.75, 1, 1.25, 1.5, 2, 3];

  static Map<VideoColorPreset, String> _presetNames(AppLocalizations l10n) => {
    VideoColorPreset.standard: l10n.psPresetStandard,
    VideoColorPreset.vivid: l10n.psPresetVivid,
    VideoColorPreset.soft: l10n.psPresetSoft,
    VideoColorPreset.bright: l10n.psPresetBright,
    VideoColorPreset.cinema: l10n.psPresetCinema,
  };

  /// 预设值：亮度 / 对比度 / 饱和度 / Gamma，范围 -100..100。
  static const _presets = <VideoColorPreset, (double, double, double, double)>{
    VideoColorPreset.standard: (0, 0, 0, 0),
    VideoColorPreset.vivid: (4, 10, 20, -4),
    VideoColorPreset.soft: (0, -4, -10, 4),
    VideoColorPreset.bright: (12, 4, 0, -8),
    VideoColorPreset.cinema: (-4, 12, -6, 6),
  };

  /// 写入配置并立即刷新当前播放器；之后创建的播放器会在创建时读取同一份配置。
  /// 只在滑杆松手时调用：拖动中每次重编译整条着色器链会明显卡顿。
  void _push() {
    final current = ref.read(settingsProvider).valueOrNull;
    if (current == null) return;
    final updated = current.copyWith(
      videoColorPreset: _preset,
      videoBrightness: _brightness,
      videoContrast: _contrast,
      videoSaturation: _saturation,
      videoGamma: _gamma,
    );
    ConfiguredMediaKitVideoPlayer.applyVideoColorEqualizer(updated);
    ref
        .read(settingsProvider.notifier)
        .saveChanges(
          (value) => value.copyWith(
            videoColorPreset: updated.videoColorPreset,
            videoBrightness: updated.videoBrightness,
            videoContrast: updated.videoContrast,
            videoSaturation: updated.videoSaturation,
            videoGamma: updated.videoGamma,
          ),
        );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final settings = ref.watch(settingsProvider).valueOrNull;
    final aspect = settings?.videoAspectRatio ?? VideoAspectRatio.auto;
    final rotation = settings?.videoRotation ?? 0;
    final accent = Color.lerp(
      AppDesignTokens.accentOf(context),
      Colors.white,
      .54,
    )!;
    const fg = Colors.white;
    const sub = Colors.white70;

    Widget section(String title) => Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(height: 1, color: Colors.white12),
          const SizedBox(height: 16),
          Text(
            title,
            style: const TextStyle(
              color: fg,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );

    Widget slider(
      String name,
      double value,
      ValueChanged<double> onChanged,
      ValueChanged<double> onChangeEnd,
    ) {
      final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.5);
      return Row(
        children: [
          SizedBox(
            width: 80 * scale,
            child: Text(name, style: const TextStyle(color: sub, fontSize: 13)),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                activeTrackColor: accent,
                inactiveTrackColor: Colors.white24,
                thumbColor: accent,
                tickMarkShape: SliderTickMarkShape.noTickMark,
              ),
              child: Slider(
                value: value,
                min: -100,
                max: 100,
                divisions: 40,
                onChanged: onChanged,
                onChangeEnd: onChangeEnd,
              ),
            ),
          ),
          SizedBox(
            width: 44 * scale,
            child: Text(
              value.toStringAsFixed(0),
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: fg,
                fontSize: 13,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      );
    }

    Widget chip(String text, bool selected, VoidCallback onTap) {
      final radius = BorderRadius.circular(AppRadius.xs);
      return Semantics(
        selected: selected,
        button: true,
        child: PressScale(
          child: Material(
            color: selected
                ? accent.withValues(alpha: .18)
                : Colors.transparent,
            borderRadius: radius,
            child: InkWell(
              onTap: onTap,
              borderRadius: radius,
              hoverColor: Colors.white10,
              focusColor: Colors.white24,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                child: Text(
                  text,
                  style: TextStyle(
                    color: selected ? accent : fg,
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    Widget segmented(List<Widget> chips) =>
        Wrap(spacing: 4, runSpacing: 4, children: chips);
    Widget switchTile(
      String title,
      String subtitle,
      bool value,
      ValueChanged<bool> onChanged, {
      bool enabled = true,
    }) => SwitchListTile(
      contentPadding: EdgeInsets.zero,
      activeTrackColor: accent,
      activeThumbColor: Colors.black87,
      inactiveThumbColor: Colors.white,
      inactiveTrackColor: Colors.white24,
      title: Text(
        title,
        style: TextStyle(
          fontSize: 14,
          color: enabled ? fg : sub,
          fontWeight: FontWeight.w500,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: const TextStyle(color: sub, fontSize: 12, height: 1.5),
      ),
      value: value,
      onChanged: enabled ? onChanged : null,
    );
    return PlayerOverlaySurface(
      dense: true,
      radius: AppRadius.lg,
      child: Material(
        type: MaterialType.transparency,
        child: DefaultTextStyle(
          style: const TextStyle(
            color: fg,
            fontSize: 13,
            decoration: TextDecoration.none,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.psTitle,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    PressScale(
                      child: IconButton(
                        tooltip: l10n.close,
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(
                          Symbols.close_rounded,
                          color: sub,
                          size: 20,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  primary: false,
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.playbackSpeed,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      segmented([
                        for (final s in _speeds)
                          chip(playerSpeedLabel(s), _speed == s, () {
                            widget.controller.setPlaybackSpeed(s);
                            setState(() => _speed = s);
                          }),
                      ]),
                      switchTile(
                        l10n.psAutoNext,
                        l10n.psAutoNextHint,
                        settings?.autoPlayNext ?? false,
                        (v) => ref
                            .read(settingsProvider.notifier)
                            .saveChanges((x) => x.copyWith(autoPlayNext: v)),
                      ),
                      section(l10n.psGroupPicture),
                      segmented([
                        chip(
                          l10n.psFitContain,
                          aspect == VideoAspectRatio.auto,
                          () => ref
                              .read(settingsProvider.notifier)
                              .saveChanges(
                                (x) => x.copyWith(
                                  videoAspectRatio: VideoAspectRatio.auto,
                                ),
                              ),
                        ),
                        chip(
                          l10n.psFitCover,
                          aspect == VideoAspectRatio.crop,
                          () => ref
                              .read(settingsProvider.notifier)
                              .saveChanges(
                                (x) => x.copyWith(
                                  videoAspectRatio: VideoAspectRatio.crop,
                                ),
                              ),
                        ),
                        chip(
                          l10n.psFitFill,
                          aspect == VideoAspectRatio.stretch,
                          () => ref
                              .read(settingsProvider.notifier)
                              .saveChanges(
                                (x) => x.copyWith(
                                  videoAspectRatio: VideoAspectRatio.stretch,
                                ),
                              ),
                        ),
                        chip(
                          '4:3',
                          aspect == VideoAspectRatio.ratio4x3,
                          () => ref
                              .read(settingsProvider.notifier)
                              .saveChanges(
                                (x) => x.copyWith(
                                  videoAspectRatio: VideoAspectRatio.ratio4x3,
                                ),
                              ),
                        ),
                      ]),
                      if (aspect == VideoAspectRatio.auto) ...[
                        const SizedBox(height: 8),
                        Text(
                          l10n.psFitContainHint,
                          style: const TextStyle(color: sub, fontSize: 12),
                        ),
                      ],
                      const SizedBox(height: 16),
                      // 旋转与填充正交：竖屏拍的片子转 90° 才能铺满横向窗口。
                      Text(
                        l10n.psRotation,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      segmented([
                        for (final turn in const [0, 90, 180, 270])
                          chip(
                            turn == 0 ? l10n.psRotationNone : '$turn°',
                            rotation == turn,
                            () => ref
                                .read(settingsProvider.notifier)
                                .saveChanges(
                                  (x) => x.copyWith(videoRotation: turn),
                                ),
                          ),
                      ]),
                      section(l10n.psColorAdjust),
                      segmented([
                        for (final entry in _presetNames(l10n).entries)
                          chip(entry.value, _preset == entry.key, () {
                            final values = _presets[entry.key]!;
                            setState(() {
                              _preset = entry.key;
                              _brightness = values.$1;
                              _contrast = values.$2;
                              _saturation = values.$3;
                              _gamma = values.$4;
                            });
                            _push();
                          }),
                      ]),
                      const SizedBox(height: 10),
                      slider(l10n.psBrightness, _brightness, (v) {
                        setState(() {
                          _preset = VideoColorPreset.custom;
                          _brightness = v;
                        });
                      }, (_) => _push()),
                      slider(l10n.psContrast, _contrast, (v) {
                        setState(() {
                          _preset = VideoColorPreset.custom;
                          _contrast = v;
                        });
                      }, (_) => _push()),
                      slider(l10n.psSaturation, _saturation, (v) {
                        setState(() {
                          _preset = VideoColorPreset.custom;
                          _saturation = v;
                        });
                      }, (_) => _push()),
                      slider('Gamma', _gamma, (v) {
                        setState(() {
                          _preset = VideoColorPreset.custom;
                          _gamma = v;
                        });
                      }, (_) => _push()),
                      section(l10n.psGroupAudio),
                      // 精简版 libmpv 没有 speechnorm，滤镜会被 mpv 丢弃（开关看着开了却没
                      // 声音变化），此时置灰并说明原因，别让人以为已经生效。
                      switchTile(
                        l10n.psDialogueEnhance,
                        ConfiguredMediaKitVideoPlayer.audioFilterSupported
                            ? l10n.psDialogueEnhanceHint
                            : l10n.psDialogueEnhanceUnavailable,
                        settings?.dialogueEnhance ?? false,
                        (v) {
                          final current =
                              ref.read(settingsProvider).valueOrNull ??
                              const AppSettings();
                          final updated = current.copyWith(dialogueEnhance: v);
                          ConfiguredMediaKitVideoPlayer.applyAudioFilters(
                            updated,
                          );
                          ref
                              .read(settingsProvider.notifier)
                              .saveChanges(
                                (s) => s.copyWith(dialogueEnhance: v),
                              );
                        },
                        enabled:
                            ConfiguredMediaKitVideoPlayer.audioFilterSupported,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
