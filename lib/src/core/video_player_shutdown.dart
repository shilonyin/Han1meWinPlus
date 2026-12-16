import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../data/local/video_meta_cache.dart';
import '../data/local/watch_repository.dart';
import 'app_logger.dart';

class VideoPlayerShutdown {
  VideoPlayerShutdown._();

  static final _controllers = <VideoPlayerController, void Function()?>{};
  static VideoPlayerController? pipActive;

  static void track(VideoPlayerController controller, {void Function()? saveOnExit}) {
    _controllers[controller] = saveOnExit;
  }

  static void untrack(VideoPlayerController controller) => _controllers.remove(controller);

  /// 窗口退出可能直接结束进程，不能等组件销毁后才开始写盘。
  static Future<void> prepareForExit(WidgetRef ref) async {
    final watch = ref.exists(watchProvider) ? ref.read(watchProvider.notifier) : null;
    final meta = ref.exists(videoMetaCacheProvider) ? ref.read(videoMetaCacheProvider) : null;
    await pauseAll();
    for (final save in _controllers.values.toList(growable: false)) {
      save?.call();
    }
    try {
      await Future.wait([
        if (watch != null) watch.flush(),
        if (meta != null) meta.flush(),
        AppLogger.instance.flush(),
      ]).timeout(const Duration(seconds: 2), onTimeout: () => []);
    } catch (error) {
      AppLogger.instance.warning('退出时写盘失败: $error', tag: 'player');
    }
  }

  static Future<void> pauseAllExcept(VideoPlayerController keep) => pauseAll(except: keep);

  static Future<void> pauseAllExceptPip() => pauseAll(skipPip: true);

  static Future<void> pauseAll({VideoPlayerController? except, bool skipPip = false}) async {
    final controllers = _controllers.keys.toList(growable: false);
    for (final controller in controllers) {
      if (identical(controller, except)) continue;
      if (skipPip && identical(controller, pipActive)) continue;
      try {
        if (controller.value.isInitialized && controller.value.isPlaying) {
          await controller.pause().timeout(const Duration(milliseconds: 800));
        }
      } catch (_) {}
    }
  }
}
