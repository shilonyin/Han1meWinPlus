import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

final ValueNotifier<bool> floatingMiniMode = ValueNotifier<bool>(false);
/// 退出小窗后自动播放的视频 id（播放页 initState 读取并清除）。
final ValueNotifier<String?> pendingAutoPlayId = ValueNotifier<String?>(null);

String? _videoId;
VoidCallback? _onRestore;

Future<void> enterMiniWindow(String videoId,
    {VoidCallback? onRestore}) async {
  _videoId = videoId;
  _onRestore = onRestore;
  floatingMiniMode.value = true;
  await windowManager.setAlwaysOnTop(true);
  await windowManager.setAspectRatio(16 / 9);
  await windowManager.setSize(const Size(480, 270));
  await windowManager.center();
}

Future<void> exitMiniWindow() async {
  await windowManager.setAlwaysOnTop(false);
  await windowManager.setAspectRatio(0);
  await windowManager.setSize(const Size(1280, 860));
  await windowManager.center();
  floatingMiniMode.value = false;
  final id = _videoId;
  final restore = _onRestore;
  _videoId = null;
  _onRestore = null;
  if (id != null) pendingAutoPlayId.value = id;
  restore?.call();
}
