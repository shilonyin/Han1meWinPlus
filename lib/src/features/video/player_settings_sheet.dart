import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import '../shared/ink_action.dart';
import '../shared/press_scale.dart';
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
  const PlayerSettingsSheet({
    required this.controller,
    this.twoColumns = false,
    super.key,
  });

  final bool twoColumns;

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
    final accent = playerSelectionColorOf(context);
    const fg = Colors.white;
    const sub = Colors.white70;

    final controller = ref.read(settingsProvider.notifier);
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.5);
    final compact =
        widget.twoColumns || MediaQuery.sizeOf(context).height < 580;

    Widget option(
      String text,
      bool selected,
      VoidCallback select, {
      String? hint,
    }) {
      final action = Semantics(
        selected: selected,
        button: true,
        child: InkAction(
          onTap: select,
          color: selected ? accent : fg,
          hoverColor: accent,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Text(
              text,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ),
        ),
      );
      return hint == null ? action : Tooltip(message: hint, child: action);
    }

    Widget choices(String name, List<Widget> options) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 76 * scale,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                name,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          Expanded(child: Wrap(spacing: 2, children: options)),
        ],
      ),
    );

    Widget toggle(
      String title,
      String hint,
      bool value,
      ValueChanged<bool>? onChanged,
    ) {
      final showHint = !compact || onChanged == null;
      final tile = SwitchListTile(
        hoverColor: Colors.transparent,
        contentPadding: EdgeInsets.zero,
        dense: true,
        visualDensity: VisualDensity.compact,
        activeTrackColor: accent,
        activeThumbColor: Colors.black87,
        inactiveThumbColor: Colors.white,
        inactiveTrackColor: Colors.white24,
        title: Text(
          title,
          style: TextStyle(
            color: onChanged == null ? sub : fg,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: showHint
            ? Text(
                hint,
                style: const TextStyle(color: sub, fontSize: 12, height: 1.3),
              )
            : null,
        value: value,
        onChanged: onChanged,
      );
      return showHint ? tile : Tooltip(message: hint, child: tile);
    }

    Widget slider(String name, double value, ValueChanged<double> update) =>
        Row(
          children: [
            SizedBox(
              width: 76 * scale,
              child: Text(
                name,
                style: const TextStyle(color: sub, fontSize: 13),
              ),
            ),
            Expanded(
              child: Slider(
                value: value,
                min: -100,
                max: 100,
                divisions: 40,
                onChanged: (v) => setState(() {
                  _preset = VideoColorPreset.custom;
                  update(v);
                }),
                onChangeEnd: (_) => _push(),
              ),
            ),
            SizedBox(
              width: 36 * scale,
              child: Text(
                value.toStringAsFixed(0),
                textAlign: TextAlign.right,
                style: const TextStyle(
                  fontSize: 13,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        );

    const divider = Divider(height: 16, color: Colors.white24);
    final playback = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        choices(l10n.playbackSpeed, [
          for (final speed in _speeds)
            option(playerSpeedLabel(speed), _speed == speed, () {
              widget.controller.setPlaybackSpeed(speed);
              setState(() => _speed = speed);
            }),
        ]),
        toggle(
          l10n.psAutoNext,
          l10n.psAutoNextHint,
          settings?.autoPlayNext ?? false,
          (v) => controller.saveChanges((x) => x.copyWith(autoPlayNext: v)),
        ),
        divider,
        choices(l10n.psGroupPicture, [
          for (final entry in {
            VideoAspectRatio.auto: l10n.psFitContain,
            VideoAspectRatio.crop: l10n.psFitCover,
            VideoAspectRatio.stretch: l10n.psFitFill,
            VideoAspectRatio.ratio4x3: '4:3',
          }.entries)
            option(
              entry.value,
              aspect == entry.key,
              () => controller.saveChanges(
                (x) => x.copyWith(videoAspectRatio: entry.key),
              ),
              hint: entry.key == VideoAspectRatio.auto
                  ? l10n.psFitContainHint
                  : null,
            ),
        ]),
        choices(l10n.psRotation, [
          for (final turn in const [0, 90, 180, 270])
            option(
              turn == 0 ? l10n.psRotationNone : '$turn°',
              rotation == turn,
              () => controller.saveChanges(
                (x) => x.copyWith(videoRotation: turn),
              ),
            ),
        ]),
      ],
    );
    final picture = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        choices(l10n.psColorAdjust, [
          for (final entry in _presetNames(l10n).entries)
            option(entry.value, _preset == entry.key, () {
              setState(() {
                _preset = entry.key;
                final values = _presets[entry.key]!;
                _brightness = values.$1;
                _contrast = values.$2;
                _saturation = values.$3;
                _gamma = values.$4;
              });
              _push();
            }),
        ]),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            activeTrackColor: accent,
            inactiveTrackColor: Colors.white24,
            thumbColor: accent,
            tickMarkShape: SliderTickMarkShape.noTickMark,
          ),
          child: Column(
            children: [
              slider(l10n.psBrightness, _brightness, (v) => _brightness = v),
              slider(l10n.psContrast, _contrast, (v) => _contrast = v),
              slider(l10n.psSaturation, _saturation, (v) => _saturation = v),
              slider('Gamma', _gamma, (v) => _gamma = v),
            ],
          ),
        ),
      ],
    );
    final supportsAudio = ConfiguredMediaKitVideoPlayer.audioFilterSupported;
    final audio = toggle(
      l10n.psDialogueEnhance,
      supportsAudio
          ? l10n.psDialogueEnhanceHint
          : l10n.psDialogueEnhanceUnavailable,
      settings?.dialogueEnhance ?? false,
      supportsAudio
          ? (v) {
              final current =
                  ref.read(settingsProvider).valueOrNull ?? const AppSettings();
              ConfiguredMediaKitVideoPlayer.applyAudioFilters(
                current.copyWith(dialogueEnhance: v),
              );
              controller.saveChanges((s) => s.copyWith(dialogueEnhance: v));
            }
          : null,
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
            shadows: [
              Shadow(
                color: Colors.black54,
                blurRadius: 3,
                offset: Offset(0, 1),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.psTitle,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    PressScale(
                      child: IconButton(
                        tooltip: l10n.close,
                        style: playerOverlayIconStyle,
                        visualDensity: VisualDensity.compact,
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Symbols.close_rounded, size: 20),
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  primary: false,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: widget.twoColumns
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                children: [playback, divider, audio],
                              ),
                            ),
                            const SizedBox(width: 24),
                            Expanded(child: picture),
                          ],
                        )
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            playback,
                            divider,
                            picture,
                            divider,
                            audio,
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
