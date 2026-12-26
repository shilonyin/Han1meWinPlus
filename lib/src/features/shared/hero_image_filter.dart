import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'app_image_cache.dart';

/// 全宽 Hero 横幅允许的最小宽高比（4:3 为 1.33，1:1 与竖屏封面全部剔除）。
const double heroMinAspectRatio = 1.25;

/// 全宽 Hero 横幅允许的最小物理像素宽度，过小缩略图拉满宽屏会严重发糊。
const int heroMinPixelWidth = 480;

/// Hero 横幅网络图的统一解码宽度上限：探针校验与页面渲染共用此值，
/// 校验通过的瞬间即命中同一条 Flutter `ImageCache` 内存缓存，首帧零闪回直出。
const int heroBannerDecodeWidth = 1600;

/// 判断原始解码分辨率是否满足全宽 Hero 横幅的横屏比例与清晰度要求。
bool isHeroAspectEligible(int width, int height) {
  if (width < heroMinPixelWidth || height <= 0) return false;
  return (width / height) >= heroMinAspectRatio;
}

/// 检测一张看似横屏的图片是否实际为「左右带纯色黑/白边或高斯模糊柱状边（pillarbox）」的
/// 竖屏封装图。
///
/// 这类图片标称 16:9，但有效画面只占中间 45%–65%，两侧是对称的纯色或强模糊柱子，
/// 交界处存在贯穿整张图高度的笔直竖线；铺在全宽 Hero 上会在画面左右露出两条难看的竖切边。
///
/// 算法仅采样 24 条水平扫描线，O(24 * width) 极低开销（单图 < 0.3ms）。
bool hasPillarboxBars(Uint8List rgba, int width, int height) {
  if (width < 64 || height < 32) return false;
  if (rgba.length < width * height * 4) return false;

  const rowSamples = 24;
  final rows = <int>[
    for (var i = 0; i < rowSamples; i++)
      ((i + 0.5) * height / rowSamples).floor().clamp(0, height - 1),
  ];

  // 计算像素亮度（0..255）。
  double luma(int x, int y) {
    final idx = (y * width + x) * 4;
    return 0.299 * rgba[idx] + 0.587 * rgba[idx + 1] + 0.114 * rgba[idx + 2];
  }

  // 计算某一水平区间的平均相邻水平梯度（高频纹理强度）：纯色接近 0，强模糊柱很低。
  double bandDetail(int xStart, int xEnd) {
    final start = xStart.clamp(0, width - 2);
    final end = xEnd.clamp(start + 1, width - 1);
    final step = ((end - start) / 28).ceil().clamp(1, 8);
    var sum = 0.0;
    var count = 0;
    for (final y in rows) {
      for (var x = start; x < end; x += step) {
        sum += (luma(x + 1, y) - luma(x, y)).abs();
        count++;
      }
    }
    return count == 0 ? 0.0 : sum / count;
  }

  // 1. 先检查左右外侧纯色黑边 / 白边 / 灰边（两侧各 10% 几乎无任何纹理）。
  final outerEdge = (width * 0.10).round().clamp(4, width ~/ 4);
  final centerStart = (width * 0.34).round();
  final centerEnd = (width * 0.66).round();
  final leftOuterDetail = bandDetail(1, outerEdge);
  final rightOuterDetail = bandDetail(width - outerEdge, width - 2);
  final centerDetail = bandDetail(centerStart, centerEnd);

  if (centerDetail >= 2.5 &&
      leftOuterDetail < 0.45 &&
      rightOuterDetail < 0.45) {
    return true;
  }

  // 2. 检测左右对称的高斯模糊/暗化柱状边：
  //    在 [0.12w .. 0.34w] 寻找贯通绝大部分高度的竖直强跳变列，并在镜像列同步验证，
  //    同时确认柱子外侧的局部高频细节明显低于中心区（避免误伤普通左右对称场景）。
  if (centerDetail < 1.8) return false;
  final minX = (width * 0.12).round().clamp(4, width ~/ 3);
  final maxX = (width * 0.34).round().clamp(minX + 1, width ~/ 2 - 4);

  // 预计算每列在各采样行上的跨列阶跃（相距 2px 兼顾轻微抗锯齿羽化）。
  double columnVerticalScore(int x) {
    final leftX = (x - 2).clamp(0, width - 1);
    final rightX = (x + 2).clamp(0, width - 1);
    var hitRows = 0;
    for (final y in rows) {
      final jump = (luma(rightX, y) - luma(leftX, y)).abs();
      // 同时排除整条水平线都剧烈震荡的纯噪点：比较跳变与左右紧邻步长。
      final localLeft = (luma(leftX, y) - luma((leftX - 2).clamp(0, width - 1), y)).abs();
      final localRight = (luma((rightX + 2).clamp(0, width - 1), y) - luma(rightX, y)).abs();
      if (jump >= 12.0 && jump >= (localLeft + localRight) * 0.9) {
        hitRows++;
      }
    }
    return hitRows / rowSamples;
  }

  var bestX = -1;
  var bestScore = 0.0;
  for (var x = minX; x <= maxX; x++) {
    final score = columnVerticalScore(x);
    if (score > bestScore) {
      bestScore = score;
      bestX = x;
    }
  }
  if (bestX < 0 || bestScore < 0.62) return false;

  // 在对称右侧 ±4px 窗口内找对应右切线（允许 1–2px 裁剪偏移）。
  final mirrorCenter = width - 1 - bestX;
  var bestRightScore = 0.0;
  for (var dx = -4; dx <= 4; dx++) {
    final rx = (mirrorCenter + dx).clamp(width ~/ 2, width - 4);
    final score = columnVerticalScore(rx);
    if (score > bestRightScore) bestRightScore = score;
  }
  if (bestRightScore < 0.58) return false;

  // 验证外侧柱子区域高频纹理明显低于中间有效画面（高斯模糊柱或纯色压暗柱）。
  final leftBarDetail = bandDetail(2, (bestX - 4).clamp(4, width - 2));
  final rightBarDetail = bandDetail(
    (mirrorCenter + 4).clamp(2, width - 4),
    width - 2,
  );
  final outerAvgDetail = (leftBarDetail + rightBarDetail) * 0.5;
  return outerAvgDetail < centerDetail * 0.48;
}

/// 异步检测网络或本地图片是否适合作为全宽 Hero 横幅背景，并按缓存键记忆结果。
abstract final class HeroImageEligibility {
  static const int _maxCacheEntries = 256;
  static final Map<String, bool> _cache = <String, bool>{};
  static final Map<String, Future<bool>> _inFlight = <String, Future<bool>>{};

  /// 测试注入口：覆盖网络/本地图片的横幅合格判定，生产环境恒为 null。
  @visibleForTesting
  static Future<bool> Function(String url)? debugEvaluator;

  /// 测试清理缓存用。
  @visibleForTesting
  static void debugClearCache() {
    _cache.clear();
    _inFlight.clear();
  }

  /// 同步读取缓存结果：未测过返回 null。
  static bool? cachedFor(String url) => _cache[imageCacheKey(url)];

  static void _store(String key, bool value) {
    _cache.remove(key);
    _cache[key] = value;
    if (_cache.length > _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  /// 拉取并评估一张网络图片是否满足全宽 Hero 的横屏尺寸与无柱边条件。
  static Future<bool> checkNetworkUrl(String url) {
    final trimmed = url.trim();
    if (!isValidNetworkImageUrl(trimmed)) return Future<bool>.value(false);
    final key = imageCacheKey(trimmed);
    final cached = _cache[key];
    if (cached != null) return Future<bool>.value(cached);
    final pending = _inFlight[key];
    if (pending != null) return pending;

    final evaluator = debugEvaluator;
    final future = evaluator != null
        ? evaluator(trimmed)
        : _evaluateProvider(
            ResizeImage.resizeIfNeeded(
              heroBannerDecodeWidth,
              null,
              appNetworkImage(trimmed),
            ),
          );
    _inFlight[key] = future;
    future.then(
      (ok) {
        _inFlight.remove(key);
        _store(key, ok);
      },
      onError: (_) {
        _inFlight.remove(key);
        _store(key, false);
      },
    );
    return future;
  }

  /// 评估一张已解码的 [ui.Image] 是否满足全宽 Hero 的尺寸与无柱边要求。
  static Future<bool> evaluateImage(ui.Image image) async {
    if (!isHeroAspectEligible(image.width, image.height)) return false;
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (bytes == null) return true;
      final data = bytes.buffer.asUint8List(
        bytes.offsetInBytes,
        bytes.lengthInBytes,
      );
      return !hasPillarboxBars(data, image.width, image.height);
    } catch (_) {
      // 像素读取偶发失败时按已通过宽高比处理，不阻断合法横图显示。
      return true;
    }
  }

  static Future<bool> _evaluateProvider(ImageProvider provider) {
    final completer = Completer<bool>();
    final stream = provider.resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (ImageInfo info, bool _) {
        stream.removeListener(listener);
        unawaited(() async {
          try {
            final ok = await evaluateImage(info.image);
            if (!completer.isCompleted) completer.complete(ok);
          } catch (_) {
            if (!completer.isCompleted) completer.complete(false);
          } finally {
            info.dispose();
          }
        }());
      },
      onError: (Object error, StackTrace? stackTrace) {
        stream.removeListener(listener);
        if (!completer.isCompleted) completer.complete(false);
      },
    );
    stream.addListener(listener);
    return completer.future.timeout(
      const Duration(seconds: 12),
      onTimeout: () {
        stream.removeListener(listener);
        return false;
      },
    );
  }
}
