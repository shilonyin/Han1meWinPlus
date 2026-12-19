import 'dart:io' show Platform;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/scheduler.dart';

import 'app_logger.dart';

/// 帧耗时监控：把每帧拆成 build / raster 两段统计，输出分位数而不是只看最差值。
///
/// 默认只在「这一窗口确实卡了」时写一条，正常帧不刷日志。
/// 判断「卡」用两个条件：最慢帧超过 24ms，或 p95 超过 16.7ms。
/// 后者是 60Hz 的预算，17 到 24ms 的帧肉眼能看出轻微顿挫，
/// 但按「最慢超 24ms」的旧口径一条都不会记，等于把这类卡顿藏了起来。
///
/// 环境变量 `HAN1ME_FRAME_PROBE=1` 开启全量探针模式：每个窗口无论是否超预算都输出
/// 0.1ms 精度的 build/raster 分位数与图层缓存体积，供 Skia / Impeller 或升级前后对照。
abstract final class FrameMonitor {
  /// 160Hz 高刷屏下单帧预算，单位微秒。
  static const _highRefreshBudgetUs = 6250;

  /// 60Hz 下每帧的预算，单位微秒。
  static const _frameBudgetUs = 16667;

  /// 明显掉帧的门槛，单位微秒。
  static const _severeUs = 24000;

  /// 汇总窗口：每两秒出一条。
  static const _window = Duration(seconds: 2);

  /// 全量探针开关：默认关闭，避免正常使用时持续写盘。
  static final bool probeEnabled =
      Platform.environment['HAN1ME_FRAME_PROBE'] == '1';

  /// 测试覆写开关：为 null 时沿用环境变量 [probeEnabled]。
  @visibleForTesting
  static bool? debugProbeOverride;

  /// 测试日志接收器：为 null 时写入 [AppLogger.instance]。
  @visibleForTesting
  static void Function(String message)? debugSink;

  static bool get _probe => debugProbeOverride ?? probeEnabled;

  static final List<int> _totalUs = <int>[];
  static final List<int> _buildUs = <int>[];
  static final List<int> _rasterUs = <int>[];
  static int _maxLayerBytes = 0;
  static int _maxLayerCount = 0;
  static int _maxPictureBytes = 0;
  static int _maxPictureCount = 0;
  static Duration _windowStart = Duration.zero;

  /// 挂到调度器上。应用入口调一次。
  static void attach() {
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  /// 测试入口：直接喂入帧耗时样本。
  @visibleForTesting
  static void debugRecord(List<ui.FrameTiming> timings) => _onTimings(timings);

  /// 测试入口：清空累计窗口状态。
  @visibleForTesting
  static void debugReset() => _reset(Duration.zero);

  static int _percentile(List<int> values, double p) {
    if (values.isEmpty) return 0;
    final sorted = <int>[...values]..sort();
    final index = ((sorted.length - 1) * p).round().clamp(0, sorted.length - 1);
    return sorted[index];
  }

  static int _max(List<int> values) {
    var worst = 0;
    for (final value in values) {
      if (value > worst) worst = value;
    }
    return worst;
  }

  static String _ms(int us) => '${(us / 1000).toStringAsFixed(1)}ms';

  static String _mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(2);

  static void _write(String message) {
    final sink = debugSink;
    if (sink != null) {
      sink(message);
      return;
    }
    AppLogger.instance.info(message, tag: 'perf');
  }

  static void _onTimings(List<ui.FrameTiming> timings) {
    final probe = _probe;
    for (final timing in timings) {
      _totalUs.add(timing.totalSpan.inMicroseconds);
      _buildUs.add(timing.buildDuration.inMicroseconds);
      _rasterUs.add(timing.rasterDuration.inMicroseconds);
      if (probe) {
        if (timing.layerCacheBytes > _maxLayerBytes) {
          _maxLayerBytes = timing.layerCacheBytes;
        }
        if (timing.layerCacheCount > _maxLayerCount) {
          _maxLayerCount = timing.layerCacheCount;
        }
        if (timing.pictureCacheBytes > _maxPictureBytes) {
          _maxPictureBytes = timing.pictureCacheBytes;
        }
        if (timing.pictureCacheCount > _maxPictureCount) {
          _maxPictureCount = timing.pictureCacheCount;
        }
      }
      final now = Duration(
        microseconds: timing.timestampInMicroseconds(ui.FramePhase.rasterFinishWallTime),
      );
      if (_windowStart == Duration.zero) {
        _windowStart = now;
        continue;
      }
      if (now - _windowStart < _window) continue;
      _emit(now);
    }
  }

  static void _emit(Duration now) {
    final count = _totalUs.length;
    if (count == 0) {
      _windowStart = now;
      return;
    }
    final probe = _probe;
    final worst = _max(_totalUs);
    final p95 = _percentile(_totalUs, .95);
    // 默认模式：这一窗口既不慢也不抖，丢掉样本不写日志。
    if (!probe && worst <= _severeUs && p95 <= _frameBudgetUs) {
      _reset(now);
      return;
    }
    var over160 = 0;
    var slow = 0;
    var severe = 0;
    for (final value in _totalUs) {
      if (value > _highRefreshBudgetUs) over160++;
      if (value > _frameBudgetUs) slow++;
      if (value > _severeUs) severe++;
    }
    if (probe) {
      _write(
        '帧探针 $count帧 | total(p50=${_ms(_percentile(_totalUs, .5))} p95=${_ms(p95)} p99=${_ms(_percentile(_totalUs, .99))} 最慢=${_ms(worst)}) | build(p50=${_ms(_percentile(_buildUs, .5))} p95=${_ms(_percentile(_buildUs, .95))} 最慢=${_ms(_max(_buildUs))}) | raster(p50=${_ms(_percentile(_rasterUs, .5))} p95=${_ms(_percentile(_rasterUs, .95))} 最慢=${_ms(_max(_rasterUs))}) | 超6.25ms $over160帧 超16.7ms $slow帧 超24ms $severe帧 | 图层缓存=${_mb(_maxLayerBytes)}MB($_maxLayerCount) 画布缓存=${_mb(_maxPictureBytes)}MB($_maxPictureCount)',
      );
      _reset(now);
      return;
    }
    _write(
      '帧统计 $count帧 | p50=${_percentile(_totalUs, .5) ~/ 1000}ms p95=${p95 ~/ 1000}ms p99=${_percentile(_totalUs, .99) ~/ 1000}ms 最慢=${worst ~/ 1000}ms | 超16.7ms $slow帧 超24ms $severe帧 | build最慢=${_max(_buildUs) ~/ 1000}ms raster最慢=${_max(_rasterUs) ~/ 1000}ms',
    );
    _reset(now);
  }

  static void _reset(Duration now) {
    _totalUs.clear();
    _buildUs.clear();
    _rasterUs.clear();
    _maxLayerBytes = 0;
    _maxLayerCount = 0;
    _maxPictureBytes = 0;
    _maxPictureCount = 0;
    _windowStart = now;
  }
}