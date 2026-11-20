import 'package:image/image.dart' as img;

/// 去白边参数（对齐 Cmbok 的 `TrimParams`）。
class TrimParams {
  const TrimParams({
    this.threshold = 235,
    this.padding = 0,
    this.zoom = 100,
    this.deviceWidth = 0,
    this.deviceHeight = 0,
  });

  /// 白边阈值 0-255：灰度亮度高于它视为白边。
  final int threshold;

  /// 裁剪后四周额外保留的像素数（0-50）。
  final int padding;

  /// 放大百分比，100 = 不放大。
  final int zoom;

  final int deviceWidth;
  final int deviceHeight;
}

/// 去白边核心服务（移植自 Cmbok `lib/services/trim_service.dart`）。
///
/// 算法来自 Windows 版 cmbook 的 `trim_image_whitespace`：
/// 1. 四向扫描求内容包围盒；
/// 2. 加 padding 后 copyCrop；
/// 3. zoom > 100 时等比放大并夹在设备尺寸内。
class TrimService {
  TrimService._();

  /// 宽或高小于它的图视为图标，跳过处理。
  static const int _minContentSize = 100;

  /// 边界扫描步长（每 N 像素采样一次，加速）。
  static const int _scanStep = 2;

  /// 处理单张图；无需处理时返回 null。
  static img.Image? processImage(img.Image src, TrimParams params) {
    if (src.width < _minContentSize || src.height < _minContentSize) {
      return null;
    }

    final bbox = _findContentBbox(src, params.threshold);
    if (bbox == null) return null;

    var left = bbox[0];
    var top = bbox[1];
    var right = bbox[2];
    var bottom = bbox[3];

    final noCrop = left == 0 &&
        top == 0 &&
        right == src.width &&
        bottom == src.height;
    if (noCrop && params.zoom <= 100) return null;

    if (params.padding > 0) {
      left = (left - params.padding).clamp(0, src.width);
      top = (top - params.padding).clamp(0, src.height);
      right = (right + params.padding).clamp(0, src.width);
      bottom = (bottom + params.padding).clamp(0, src.height);
    }

    var result = img.copyCrop(
      src,
      x: left,
      y: top,
      width: right - left,
      height: bottom - top,
    );

    if (params.zoom > 100 &&
        params.deviceWidth > 0 &&
        params.deviceHeight > 0) {
      final factor = params.zoom / 100.0;
      final maxW = params.deviceWidth.toDouble();
      final maxH = params.deviceHeight.toDouble();
      final screenScale =
          (maxW / result.width).clamp(0.0, maxH / result.height);
      final scale = factor < screenScale ? factor : screenScale;
      if (scale > 1.0) {
        result = img.copyResize(
          result,
          width: (result.width * scale).round(),
          height: (result.height * scale).round(),
          interpolation: img.Interpolation.average,
        );
      }
    }

    return result;
  }

  /// 求内容包围盒 [left, top, right, bottom]；全白返回 null。
  static List<int>? _findContentBbox(img.Image image, int threshold) {
    final w = image.width;
    final h = image.height;

    if (!_isRowWhite(image, 0, threshold) &&
        !_isRowWhite(image, h - 1, threshold) &&
        !_isColWhite(image, 0, threshold) &&
        !_isColWhite(image, w - 1, threshold)) {
      return [0, 0, w, h];
    }

    var top = 0;
    for (var y = 0; y < h; y += _scanStep) {
      if (!_isRowWhite(image, y, threshold)) {
        top = y;
        break;
      }
    }
    for (var y = top; y > 0 && y > top - _scanStep; y--) {
      if (_isRowWhite(image, y - 1, threshold)) {
        top = y;
        break;
      }
    }

    var bottom = h - 1;
    for (var y = h - 1; y >= 0; y -= _scanStep) {
      if (!_isRowWhite(image, y, threshold)) {
        bottom = y;
        break;
      }
    }
    for (var y = bottom; y < h - 1 && y < bottom + _scanStep; y++) {
      if (_isRowWhite(image, y + 1, threshold)) {
        bottom = y;
        break;
      }
    }

    var left = 0;
    for (var x = 0; x < w; x += _scanStep) {
      if (!_isColWhite(image, x, threshold)) {
        left = x;
        break;
      }
    }
    for (var x = left; x > 0 && x > left - _scanStep; x--) {
      if (_isColWhite(image, x - 1, threshold)) {
        left = x;
        break;
      }
    }

    var right = w - 1;
    for (var x = w - 1; x >= 0; x -= _scanStep) {
      if (!_isColWhite(image, x, threshold)) {
        right = x;
        break;
      }
    }
    for (var x = right; x < w - 1 && x < right + _scanStep; x++) {
      if (_isColWhite(image, x + 1, threshold)) {
        right = x;
        break;
      }
    }

    if (right <= left || bottom <= top) return null;
    return [left, top, right + 1, bottom + 1];
  }

  static bool _isRowWhite(img.Image image, int y, int threshold) {
    for (var x = 0; x < image.width; x += _scanStep) {
      if (_luma(image.getPixel(x, y)) < threshold) return false;
    }
    return true;
  }

  static bool _isColWhite(img.Image image, int x, int threshold) {
    for (var y = 0; y < image.height; y += _scanStep) {
      if (_luma(image.getPixel(x, y)) < threshold) return false;
    }
    return true;
  }

  static int _luma(img.Pixel pixel) {
    // 亮度：Rec.601 权重，和 Cmbok 的灰度判定一致。
    return (0.299 * pixel.r + 0.587 * pixel.g + 0.114 * pixel.b).round();
  }
}
