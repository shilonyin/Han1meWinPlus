/// 封面解码宽度的统一推导。
///
/// 之前各调用点各自写死档位（阅读区 640、首页卡片夹在 240–480、横幅 1920），
/// 同一张封面在不同页面被解码成不同尺寸。而 `ResizeImage` 的缓存 key 含宽高，
/// 于是同一张图在 ImageCache 里占好几份，100MB 默认上限很快被撑爆，滚动时反复重新解码。
///
/// 这里按「显示宽度 × DPR × 余量」算一次，再量化到固定档位，全应用共用同一套。
abstract final class DecodeSize {
  /// 允许的解码宽度档位，单位是物理像素。
  ///
  /// 量化是必须的：窗口拖动时逻辑宽度是连续变化的小数，
  /// 不量化的话每变一像素就换一次解码尺寸，`ResizeImage` 的 key 跟着变，
  /// 同一张封面会被反复解码并重新上传纹理。
  static const steps = <int>[
    128,
    160,
    192,
    256,
    320,
    384,
    448,
    512,
    640,
    768,
    1024,
    1280,
    1920,
  ];

  /// 最大档位，估算值超过它时一律按它解码。
  static int get maxStep => steps.last;

  /// 按逻辑显示宽度推导解码宽度。
  ///
  /// 入参 [cardWidthLogical] 是控件实际占的逻辑像素宽，
  /// [devicePixelRatio] 取 `MediaQuery.devicePixelRatioOf`；
  /// [overscan] 是留给悬停推近和窗口缩放的余量，
  /// 铺满整宽、没有额外放大的位置传 1；[sourceWidth] 是原图宽度，给了就不越过它。
  static int forCard(
    double cardWidthLogical,
    double devicePixelRatio, {
    int? sourceWidth,
    double overscan = 1.15,
  }) {
    final pixels = cardWidthLogical * devicePixelRatio * overscan;
    // 还没布局（宽度为 0）或拿到 NaN / 无穷时不猜，直接退回最小档，
    // 保证「同一输入必返回同一值」这条性质在任何入参下都成立。
    if (!pixels.isFinite || pixels <= 0) return steps.first;
    final raw = pixels.ceil();
    final limit = sourceWidth != null && sourceWidth > 0 ? sourceWidth : null;
    final target = limit != null && raw > limit ? limit : raw;
    for (final step in steps) {
      if (step >= target) return step;
    }
    return maxStep;
  }
}
