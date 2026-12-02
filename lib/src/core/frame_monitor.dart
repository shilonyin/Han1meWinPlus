import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';

import 'app_logger.dart';

/// 帧耗时监控：掉帧时把一帧到底花在哪写进日志。
///
/// 用来定位「全屏滚动卡顿」这类凭观感说不清的问题。`FrameTiming` 把一帧拆成
/// build / raster 两段：build 是 Dart 侧布局与绘制，raster 是 GPU 合成。
/// 哪一段长就说明瓶颈在哪一侧；图层缓存大小则直接说明是不是图片/图层太多。
///
/// 只在掉帧时记（超过 [_budget] 的帧），正常帧一条都不写，不会刷日志。
abstract final class FrameMonitor {
  /// 一帧的预算。60Hz 是 16.7ms；这里放到 24ms，给正常抖动留余量。
  static const _budget = Duration(milliseconds: 24);

  /// 两次汇总之间的最小间隔，避免连续掉帧时每帧都写一条。
  static const _window = Duration(milliseconds: 1000);

  static Duration _windowStart = Duration.zero;
  static var _dropped = 0;
  static var _worstBuild = Duration.zero;
  static var _worstRaster = Duration.zero;
  static var _peakLayersMb = 0.0;

  /// 挂到调度器上。应用入口调一次。
  static void attach() {
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  static void _onTimings(List<ui.FrameTiming> timings) {
    for (final timing in timings) {
      final total = timing.totalSpan;
      if (total < _budget) continue;
      _dropped += 1;
      if (timing.buildDuration > _worstBuild) {
        _worstBuild = timing.buildDuration;
      }
      if (timing.rasterDuration > _worstRaster) {
        _worstRaster = timing.rasterDuration;
      }
      if (timing.layerCacheMegabytes > _peakLayersMb) {
        _peakLayersMb = timing.layerCacheMegabytes;
      }
      final now = Duration(
        microseconds: timing.timestampInMicroseconds(ui.FramePhase.rasterFinishWallTime),
      );
      if (now - _windowStart < _window) continue;
      final build = _worstBuild.inMilliseconds;
      final raster = _worstRaster.inMilliseconds;
      final side = build > raster ? 'build(主线程)' : 'raster(GPU)';
      final layers = _peakLayersMb.toStringAsFixed(1);
      AppLogger.instance.info(
        '掉帧 $_dropped 帧 | 最慢 build=${build}ms raster=${raster}ms | 瓶颈在 $side | 图层缓存=${layers}MB',
        tag: 'perf',
      );
      _windowStart = now;
      _dropped = 0;
      _worstBuild = Duration.zero;
      _worstRaster = Duration.zero;
      _peakLayersMb = 0;
    }
  }
}
