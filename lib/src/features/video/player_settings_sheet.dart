import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_radius.dart';
import '../../core/settings.dart';
import '../settings/settings_controller.dart';
import '../../core/configured_media_kit_video_player.dart';
import 'player_overlay_surface.dart';

/// 播放器内的「设置」面板（仅针对当前播放器：速度 / 自动下一集 / 画面 / 声音）。
///
/// 循环播放不在这里：它由底栏的循环按钮控制（见 `_LoopButton`），全局默认在
/// 设置 → 播放设置里。
class PlayerSettingsSheet extends ConsumerStatefulWidget {
  const PlayerSettingsSheet({required this.controller, super.key});

  final dynamic controller;

  @override
  ConsumerState<PlayerSettingsSheet> createState() => _PlayerSettingsSheetState();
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
    final settings = ref.read(settingsProvider).valueOrNull ?? const AppSettings();
    _brightness = settings.videoBrightness;
    _contrast = settings.videoContrast;
    _saturation = settings.videoSaturation;
    _gamma = settings.videoGamma;
    _preset = settings.videoColorPreset;
  }

  static const _speeds = <double>[0.5, 0.75, 1, 1.25, 1.5, 2, 3];

  static const _presetNames = <VideoColorPreset, String>{
    VideoColorPreset.standard: '标准',
    VideoColorPreset.vivid: '鲜艳',
    VideoColorPreset.soft: '柔和',
    VideoColorPreset.bright: '明亮',
    VideoColorPreset.cinema: '影院',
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
    ref.read(settingsProvider.notifier).saveChanges((_) => updated);
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider).valueOrNull;
    final aspect = settings?.videoAspectRatio ?? VideoAspectRatio.auto;
    final rotation = settings?.videoRotation ?? 0;
    const fg = Colors.white;
    const sub = Colors.white60;

    Widget section(String t) => Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 6),
          child: Text(t,
              style: const TextStyle(
                  color: fg, fontSize: 12, fontWeight: FontWeight.w700)),
        );
    Widget label(String t) => Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(t, style: const TextStyle(color: sub, fontSize: 11)),
        );
    Widget slider(String name, double value, ValueChanged<double> onChanged, ValueChanged<double> onChangeEnd) => Row(
          children: [
            SizedBox(width: 48, child: Text(name, style: const TextStyle(color: sub, fontSize: 11))),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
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
              width: 32,
              child: Text(value.toStringAsFixed(0),
                  textAlign: TextAlign.right, style: const TextStyle(color: sub, fontSize: 11)),
            ),
          ],
        );
    Widget chip(String text, bool selected, VoidCallback onTap) => GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: selected ? const Color(0xFFFF2D2D) : Colors.transparent,
              borderRadius: BorderRadius.circular(AppRadius.pill),
            ),
            child: Text(text,
                style: TextStyle(
                    color: selected ? Colors.white : fg,
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400)),
          ),
        );
    // 参考实现：同一组选项收进一个圆角胶囊，而不是散成一排独立 chip。
    Widget segmented(List<Widget> chips) => Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: .08),
            borderRadius: BorderRadius.circular(AppRadius.pill),
          ),
          child: Wrap(spacing: 2, runSpacing: 2, children: chips),
        );
    Widget switchTile(String title, String subtitle, bool value,
            ValueChanged<bool> onChanged) =>
        Container(
          margin: const EdgeInsets.only(top: 6),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: .08),
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: const TextStyle(
                              color: fg, fontSize: 13, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(subtitle, style: const TextStyle(color: sub, fontSize: 11)),
                    ]),
              ),
              Switch(value: value, onChanged: onChanged),
            ],
          ),
        );

    return DefaultTextStyle(
      style: const TextStyle(
          decoration: TextDecoration.none, color: Colors.white),
      child: PlayerOverlaySurface(
      radius: AppRadius.lg,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      // 面板被外层 ConstrainedBox 限了高（屏高 - 80），内容比它高时必须能滚：
      // 否则底部的「旋转」「画面调节」会被直接裁掉，用户根本看不到。
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('设置',
                style: TextStyle(color: fg, fontSize: 15, fontWeight: FontWeight.w800)),
            const SizedBox(height: 2),
            const Text('仅对此播放器', style: TextStyle(color: sub, fontSize: 11)),
            section('播放'),
            label('速度（${_speed}x）'),
            segmented([
              for (final s in _speeds)
                chip('${s}x', _speed == s, () {
                  widget.controller.setPlaybackSpeed(s);
                  setState(() => _speed = s);
                }),
            ]),
            switchTile('自动播放下一集', '本集结束后自动开始下一集。',
                settings?.autoPlayNext ?? false,
                (v) => ref.read(settingsProvider.notifier).saveChanges((x) => x.copyWith(autoPlayNext: v))),
            section('画面'),
            segmented([
              chip('适应', aspect == VideoAspectRatio.auto, () => ref.read(settingsProvider.notifier).saveChanges((x) => x.copyWith(videoAspectRatio: VideoAspectRatio.auto))),
              chip('裁剪', aspect == VideoAspectRatio.crop, () => ref.read(settingsProvider.notifier).saveChanges((x) => x.copyWith(videoAspectRatio: VideoAspectRatio.crop))),
              chip('拉伸', aspect == VideoAspectRatio.stretch, () => ref.read(settingsProvider.notifier).saveChanges((x) => x.copyWith(videoAspectRatio: VideoAspectRatio.stretch))),
            ]),
            const SizedBox(height: 8),
            const Text('显示完整画面，比例不同时会留黑边。',
                style: TextStyle(color: sub, fontSize: 12)),
            const SizedBox(height: 10),
            // 旋转与填充正交：竖屏拍的片子转 90° 才能铺满横向窗口。
            const Text('旋转', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            segmented([
              for (final turn in const [0, 90, 180, 270])
                chip(
                  turn == 0 ? '不旋转' : '$turn°',
                  rotation == turn,
                  () => ref.read(settingsProvider.notifier).saveChanges(
                        (x) => x.copyWith(videoRotation: turn),
                      ),
                ),
            ]),
            section('画面调节'),
            segmented([
              for (final entry in _presetNames.entries)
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
            slider('亮度', _brightness, (v) {
              setState(() {
                _preset = VideoColorPreset.custom;
                _brightness = v;
              });
            }, (_) => _push()),
            slider('对比度', _contrast, (v) {
              setState(() {
                _preset = VideoColorPreset.custom;
                _contrast = v;
              });
            }, (_) => _push()),
            slider('饱和度', _saturation, (v) {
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
            section('声音'),
            switchTile('对白增强', '平衡响亮的音效和轻声的对白（夜间模式）。',
                settings?.dialogueEnhance ?? false, (v) {
              final current =
                  ref.read(settingsProvider).valueOrNull ?? const AppSettings();
              final updated = current.copyWith(dialogueEnhance: v);
              ConfiguredMediaKitVideoPlayer.applyAudioFilters(updated);
              ref.read(settingsProvider.notifier).saveChanges((_) => updated);
            }),
          ],
        ),
        ),
      ),
    );
  }
}

