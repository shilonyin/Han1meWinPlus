import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_radius.dart';
import '../../core/settings.dart';
import '../settings/settings_controller.dart';
import 'player_overlay_surface.dart';

/// 播放器内的「设置」面板（仅针对当前播放器：速度 / 自动下一集 / 画面 / 循环）。
class PlayerSettingsSheet extends ConsumerStatefulWidget {
  const PlayerSettingsSheet({required this.controller, super.key});

  final dynamic controller;

  @override
  ConsumerState<PlayerSettingsSheet> createState() => _PlayerSettingsSheetState();
}

class _PlayerSettingsSheetState extends ConsumerState<PlayerSettingsSheet> {
  late double _speed;

  @override
  void initState() {
    super.initState();
    _speed = (widget.controller.value.playbackSpeed as num).toDouble();
  }

  static const _speeds = <double>[0.5, 0.75, 1, 1.25, 1.5, 2, 3];

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider).valueOrNull;
    final aspect = settings?.videoAspectRatio ?? VideoAspectRatio.auto;
    const fg = Colors.white;
    const sub = Colors.white60;

    Widget section(String t) => Padding(
          padding: const EdgeInsets.only(top: 18, bottom: 8),
          child: Text(t,
              style: const TextStyle(
                  color: fg, fontSize: 14, fontWeight: FontWeight.w700)),
        );
    Widget label(String t) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(t, style: const TextStyle(color: sub, fontSize: 13)),
        );
    Widget chip(String text, bool selected, VoidCallback onTap) => GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
              color: selected ? const Color(0xFFFF2D2D) : Colors.white.withValues(alpha: .10),
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Text(text,
                style: TextStyle(
                    color: selected ? Colors.white : fg,
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400)),
          ),
        );
    Widget switchTile(String title, String subtitle, bool value,
            ValueChanged<bool> onChanged) =>
        Container(
          margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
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
                              color: fg, fontSize: 14, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(subtitle, style: const TextStyle(color: sub, fontSize: 12)),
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
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('设置',
                style: TextStyle(color: fg, fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 2),
            const Text('仅对此播放器', style: TextStyle(color: sub, fontSize: 12)),
            section('播放'),
            label('速度（${_speed}x）'),
            Wrap(spacing: 8, runSpacing: 8, children: [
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
            Wrap(spacing: 8, runSpacing: 8, children: [
              chip('适应', aspect == VideoAspectRatio.auto, () => ref.read(settingsProvider.notifier).saveChanges((x) => x.copyWith(videoAspectRatio: VideoAspectRatio.auto))),
              chip('裁剪', aspect == VideoAspectRatio.crop, () => ref.read(settingsProvider.notifier).saveChanges((x) => x.copyWith(videoAspectRatio: VideoAspectRatio.crop))),
              chip('拉伸', aspect == VideoAspectRatio.stretch, () => ref.read(settingsProvider.notifier).saveChanges((x) => x.copyWith(videoAspectRatio: VideoAspectRatio.stretch))),
            ]),
            const SizedBox(height: 8),
            const Text('显示完整画面，比例不同时会留黑边。',
                style: TextStyle(color: sub, fontSize: 12)),
            section('循环'),
            switchTile('循环播放', '播放结束后从头循环。', settings?.loopPlayback ?? false,
                (v) => ref.read(settingsProvider.notifier).saveChanges((x) => x.copyWith(loopPlayback: v))),
          ],
        ),
      ),
    );
  }
}
