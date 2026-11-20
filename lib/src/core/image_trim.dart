import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

/// 逐图像素检测白边，返回内容区域（原图像素坐标）。
///
/// Cmbok 的「自动去白边」是逐张图扫四边、裁掉纯白部分再铺满，这里用同一思路：
/// 1. 把图片解码成 RGBA 字节；
/// 2. 从四条边往里扫，找第一条含「非白像素」的行/列；
/// 3. 返回裁剪矩形，交给 `drawImageRect` 精确绘制。
///
/// 扫描步长默认 8：2000×3000 的漫画约 75 万次采样，耗时可接受；
/// 步长太大可能漏掉细线，8 是清晰度和速度的折中。
class ImageTrim {
  ImageTrim._();

  /// 判定「白」的阈值：三通道都不低于它算白。
  static const int _white = 244;

  static Future<Rect?> detectContentRect(
    ui.Image image, {
    int step = 8,
  }) async {
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) return null;
    final bytes = data.buffer.asUint8List();
    final width = image.width;
    final height = image.height;
    if (width < 4 || height < 4) return null;

    bool isWhite(int x, int y) {
      final index = (y * width + x) * 4;
      if (index + 3 >= bytes.length) return true;
      return bytes[index] >= _white &&
          bytes[index + 1] >= _white &&
          bytes[index + 2] >= _white;
    }

    /// 某一行（y 固定）从左往右扫，只要有一个非白像素就算有内容。
    bool rowHasContent(int y) {
      for (var x = 0; x < width; x += step) {
        if (!isWhite(x, y)) return true;
      }
      return false;
    }

    /// 某一列（x 固定）从上往下扫。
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
    if (top >= height) return null; // 整张全白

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
    // 裁得太狠（剩不到 20%）说明判断有误，放弃裁剪，保留整张。
    if (rect.width < width * .2 || rect.height < height * .2) return null;
    if (rect.width >= width - 2 && rect.height >= height - 2) return null;
    return rect;
  }
}
