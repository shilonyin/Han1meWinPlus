import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/window_chrome.dart';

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
  // 先解除最小尺寸再缩：正常态的下限会把 setSize 的结果夹回去。
  await WindowChrome.releaseMinimumSize();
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
  // 先还原尺寸、再收回下限：反过来窗口会先被下限顶到最小尺寸，再跳到原尺寸。
  await WindowChrome.applyMinimumSize();
  floatingMiniMode.value = false;
  final id = _videoId;
  final restore = _onRestore;
  _videoId = null;
  _onRestore = null;
  if (id != null) pendingAutoPlayId.value = id;
  restore?.call();
}
