import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/frame_monitor.dart';

ui.FrameTiming _timing({
  required int wallUs,
  required int buildUs,
  required int rasterUs,
  int layerBytes = 0,
  int layerCount = 0,
  int pictureBytes = 0,
  int pictureCount = 0,
}) => ui.FrameTiming(
  vsyncStart: wallUs,
  buildStart: wallUs,
  buildFinish: wallUs + buildUs,
  rasterStart: wallUs + buildUs,
  rasterFinish: wallUs + buildUs + rasterUs,
  rasterFinishWallTime: wallUs + buildUs + rasterUs,
  layerCacheCount: layerCount,
  layerCacheBytes: layerBytes,
  pictureCacheCount: pictureCount,
  pictureCacheBytes: pictureBytes,
);

void main() {
  final logs = <String>[];

  setUp(() {
    logs.clear();
    FrameMonitor.debugReset();
    FrameMonitor.debugSink = logs.add;
    FrameMonitor.debugProbeOverride = false;
  });

  tearDown(() {
    FrameMonitor.debugSink = null;
    FrameMonitor.debugProbeOverride = null;
    FrameMonitor.debugReset();
  });

  test('默认模式下正常帧窗口不输出日志', () {
    FrameMonitor.debugRecord([
      _timing(wallUs: 1000000, buildUs: 1000, rasterUs: 2000),
      _timing(wallUs: 3500000, buildUs: 1200, rasterUs: 2100),
    ]);
    expect(logs, isEmpty);
  });

  test('默认模式下超预算窗口输出帧统计', () {
    FrameMonitor.debugRecord([
      _timing(wallUs: 1000000, buildUs: 2000, rasterUs: 3000),
      _timing(wallUs: 3500000, buildUs: 5000, rasterUs: 25000),
    ]);
    expect(logs, hasLength(1));
    expect(logs.single, contains('帧统计 2帧'));
    expect(logs.single, contains('超16.7ms 1帧 超24ms 1帧'));
  });

  test('探针模式下正常帧也输出 0.1ms 精度分位数与缓存体积', () {
    FrameMonitor.debugProbeOverride = true;
    FrameMonitor.debugRecord([
      _timing(
        wallUs: 1000000,
        buildUs: 800,
        rasterUs: 1500,
        layerBytes: 2 * 1024 * 1024,
        layerCount: 2,
        pictureBytes: 512 * 1024,
        pictureCount: 1,
      ),
      _timing(wallUs: 3500000, buildUs: 1200, rasterUs: 5500),
    ]);
    expect(logs, hasLength(1));
    expect(logs.single, contains('帧探针 2帧'));
    expect(logs.single, contains('超6.25ms 1帧 超16.7ms 0帧 超24ms 0帧'));
    expect(logs.single, contains('图层缓存=2.00MB(2) 画布缓存=0.50MB(1)'));
  });
}
