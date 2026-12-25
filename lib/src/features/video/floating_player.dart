import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/window_chrome.dart';

final floatingMiniMode = ValueNotifier<bool>(false);
final pendingAutoPlayId = ValueNotifier<String?>(null);

/// 全屏切集时传递目标视频 ID，让新一集无缝恢复全屏而不闪回窗口态。
final pendingFullscreenId = ValueNotifier<String?>(null);

/// 刚点击的视频卡片轻量快照，用于在详情页拉取 HTML 的空档 0ms 承接高清封面。
({String id, String title, String? coverUrl})? pendingVideoPreview;

typedef _WindowState = ({Rect bounds, bool maximized, bool pinned});
_WindowState? _previous;
Future<void>? _transition;

Future<bool> _pinned() async {
  try {
    return await windowManager.isAlwaysOnTop();
  } catch (_) {
    return false;
  }
}

Future<void> _restoreWindow(_WindowState previous) async {
  try {
    if (!WindowChrome.pipMode.value) await windowManager.setAspectRatio(0);
    if (await WindowChrome.isMaximized()) await windowManager.unmaximize();
    await WindowChrome.setBounds(previous.bounds);
  } finally {
    await WindowChrome.applyMinimumSize();
    await WindowChrome.setAlwaysOnTop(previous.pinned);
    if (previous.maximized) await windowManager.maximize();
  }
}

// 两个入口共用原生窗口。尺寸还没恢复时不能再把小窗尺寸记为原始尺寸。
Future<void> enterMiniWindow({bool independent = false}) {
  if (_transition != null) return _transition!;
  if (_previous != null) return Future.value();
  return _transition = _enter(
    independent,
  ).whenComplete(() => _transition = null);
}

Future<void> _enter(bool independent) async {
  final maximized = await WindowChrome.isMaximized();
  final pinned = await _pinned();
  try {
    // 最大化时 getBounds 返回工作区。先还原，才能保留双击标题栏后的普通窗口位置。
    if (maximized) await windowManager.unmaximize();
    final bounds = await WindowChrome.getBounds();
    if (bounds == null) {
      if (maximized) await windowManager.maximize();
      return;
    }
    _previous = (bounds: bounds, maximized: maximized, pinned: pinned);
    final screen = await WindowChrome.workArea() ?? bounds;
    final size = independent ? const Size(380, 240) : const Size(480, 270);
    final target = Rect.fromLTWH(
      screen.right - size.width - 16,
      screen.bottom - size.height - 16,
      size.width,
      size.height,
    );
    await WindowChrome.releaseMinimumSize();
    await WindowChrome.setAlwaysOnTop(true);
    if (!independent) await windowManager.setAspectRatio(16 / 9);
    floatingMiniMode.value = true;
    WindowChrome.pipMode.value = independent;
    if (!await WindowChrome.setBounds(target)) await _exit();
  } catch (error) {
    debugPrint('[window] mini player failed: $error');
    if (_previous != null) await _exit();
  }
}

Future<void> exitMiniWindow() async {
  final active = _transition;
  if (active != null) await active;
  if (_previous == null) return;
  await (_transition ??= _exit().whenComplete(() => _transition = null));
}

Future<void> _exit() async {
  final previous = _previous;
  if (previous == null) return;
  try {
    await _restoreWindow(previous);
  } catch (error) {
    debugPrint('[window] restore player failed: $error');
  } finally {
    _previous = null;
    floatingMiniMode.value = false;
    WindowChrome.pipMode.value = false;
    WindowChrome.visible.value = true;
  }
}
