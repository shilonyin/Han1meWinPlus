import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';

import 'app_logger.dart';

/// 帧耗时监控：把每帧拆成 build / raster 两段统计，输出分位数而不是只看最差值。
///
/// 只在「这一窗口确实卡了」时写一条，正常帧不刷日志。
/// 判断「卡」用两个条件：最慢帧超过 24ms，或 p95 超过 16.7ms。
/// 后者是 60Hz 的预算，17 到 24ms 的帧肉眼能看出轻微顿挫，
/// 但按「最慢超 24ms」的旧口径一条都不会记，等于把这类卡顿藏了起来。
abstract final class FrameMonitor {
  /// 60Hz 下每帧的预算，单位微秒。
  static const _frameBudgetUs = 16667;

  /// 明显掉帧的门槛，单位微秒。
  static const _severeUs = 24000;

  /// 汇总窗口：每两秒出一条。
  static const _window = Duration(seconds: 2);

  static final List<int> _totalUs = <int>[];
  static final List<int> _buildUs = <int>[];
  static final List<int> _rasterUs = <int>[];
  static Duration _windowStart = Duration.zero;

  /// 挂到调度器上。应用入口调一次。
  static void attach() {
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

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

  static void _onTimings(List<ui.FrameTiming> timings) {
    for (final timing in timings) {
      _totalUs.add(timing.totalSpan.inMicroseconds);
      _buildUs.add(timing.buildDuration.inMicroseconds);
      _rasterUs.add(timing.rasterDuration.inMicroseconds);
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
    final worst = _max(_totalUs);
    final p95 = _percentile(_totalUs, .95);
    // 这一窗口既不慢也不抖：丢掉样本，不写日志。
    if (worst <= _severeUs && p95 <= _frameBudgetUs) {
      _reset(now);
      return;
    }
    var slow = 0;
    var severe = 0;
    for (final value in _totalUs) {
      if (value > _frameBudgetUs) slow++;
      if (value > _severeUs) severe++;
    }
    AppLogger.instance.info(
      '帧统计 $count帧 | p50=${_percentile(_totalUs, .5) ~/ 1000}ms p95=${p95 ~/ 1000}ms p99=${_percentile(_totalUs, .99) ~/ 1000}ms 最慢=${worst ~/ 1000}ms | 超16.7ms $slow帧 超24ms $severe帧 | build最慢=${_max(_buildUs) ~/ 1000}ms raster最慢=${_max(_rasterUs) ~/ 1000}ms',
      tag: 'perf',
    );
    _reset(now);
  }

  static void _reset(Duration now) {
    _totalUs.clear();
    _buildUs.clear();
    _rasterUs.clear();
    _windowStart = now;
  }
}