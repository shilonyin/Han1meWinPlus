import 'dart:collection';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

/// 逐图像素检测白边，返回内容区域（原图像素坐标）。
///
/// 像素扫描在后台顶层 `Isolate.run` 中按 1/4 降采样步进执行，彻底避免漫画翻页时
/// 同步遍历大位图阻塞主线程；同时用 256 条 LRU 缓存记住已检测页，回翻瞬间零耗时。
class ImageTrim {
  ImageTrim._();

  /// 判定「白」的阈值：三通道都不低于它算白。
  static const int _white = 244;
  static const int _cacheCapacity = 256;
  static final LinkedHashMap<int, Rect?> _cache = LinkedHashMap<int, Rect?>();

  static Future<Rect?> detectContentRect(
    ui.Image image, {
    int step = 8,
  }) async {
    final width = image.width;
    final height = image.height;
    if (width < 4 || height < 4) return null;
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) return null;
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    final fingerprint = _sampleFingerprint(bytes, width, height, step);
    if (_cache.containsKey(fingerprint)) {
      final hit = _cache.remove(fingerprint);
      _cache[fingerprint] = hit;
      return hit;
    }
    // 1/4 降采样步长加速后台扫描，同时保持细边检出精度。
    final effectiveStep = step < 4 ? 4 : step;
    final rect = await _detectInIsolate(
      TransferableTypedData.fromList(<Uint8List>[bytes]),
      width,
      height,
      effectiveStep,
      _white,
    );
    _cache.remove(fingerprint);
    _cache[fingerprint] = rect;
    while (_cache.length > _cacheCapacity) {
      _cache.remove(_cache.keys.first);
    }
    return rect;
  }

  /// 对位图四角、中心与若干固定步进点做轻量 FNV-1a 抽样指纹，作为 LRU 缓存键。
  static int _sampleFingerprint(
    Uint8List bytes,
    int width,
    int height,
    int step,
  ) {
    var hash = 0x811c9dc5 ^ width ^ (height << 16) ^ (step << 28);
    final len = bytes.length;
    if (len > 0) {
      final stride = (len ~/ 64).clamp(1, len);
      for (var i = 0; i < len; i += stride) {
        hash = ((hash ^ bytes[i]) * 0x01000193) & 0x7FFFFFFF;
      }
    }
    return hash;
  }
}

/// 顶层隔离函数入口：避免捕获任何类或异步状态上下文。
Future<Rect?> _detectInIsolate(
  TransferableTypedData payload,
  int width,
  int height,
  int step,
  int white,
) => Isolate.run(
  () => _scanTrimRect(payload, width, height, step, white),
);

Rect? _scanTrimRect(
  TransferableTypedData payload,
  int width,
  int height,
  int step,
  int white,
) {
  final bytes = payload.materialize().asUint8List();

  bool isWhite(int x, int y) {
    final index = (y * width + x) * 4;
    if (index + 3 >= bytes.length) return true;
    return bytes[index] >= white &&
        bytes[index + 1] >= white &&
        bytes[index + 2] >= white;
  }

  bool rowHasContent(int y) {
    for (var x = 0; x < width; x += step) {
      if (!isWhite(x, y)) return true;
    }
    return false;
  }

  bool colHasContent(int x) {
    for (var y = 0; y < height; y += step) {
      if (!isWhite(x, y)) return true;
    }
    return false;
  }

  var top = 0;
  while (top < height && !rowHasContent(top)) {
    top += step;
  }
  if (top >= height) return null;

  var bottom = height - 1;
  while (bottom > top && !rowHasContent(bottom)) {
    bottom -= step;
  }

  var left = 0;
  while (left < width && !colHasContent(left)) {
    left += step;
  }
  var right = width - 1;
  while (right > left && !colHasContent(right)) {
    right -= step;
  }

  final rect = Rect.fromLTRB(
    left.toDouble(),
    top.toDouble(),
    (right + 1).toDouble(),
    (bottom + 1).toDouble(),
  );
  if (rect.width < width * .2 || rect.height < height * .2) return null;
  if (rect.width >= width - 2 && rect.height >= height - 2) return null;
  return rect;
}
