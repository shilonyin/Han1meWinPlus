import 'package:flutter/painting.dart';

import 'app_logger.dart';

/// 内存里解码后的图片缓存上限（[ImageCache]）。
///
/// Flutter 默认 100MB / 1000 张，视频卡片按 `DecodeSize.forCard` 解码，一张几十 KB，
/// 默认值绰绰有余。
/// 但漫画阅读器是另一回事：单页按窗口宽度解码，上限 1920 宽（`_decodeWidth`），
/// 竖版漫画约 1920×2688，解码后 **20.6MB 一页**。
/// 默认预加载前后各 3 页加当前页共 7 页 = **144MB**，已经超上限。
/// 用户把预加载调到 20 时 41 页 = 846MB。
///
/// 超上限的后果不是报错而是 LRU 驱逐。
/// 正在显示的那一页可能被挤出去，翻页时重新解码。
/// 表现为翻页白一下 / 顿一下，看不出是缓存太小。
///
/// ## 为什么按场景切换而不是全局调大
///
/// 全局调大到 300MB 意味着视频列表页也跟着吃满：用户看完漫画回到首页，
/// 那 300MB 还占着（ImageCache 只在超上限时才逐出），白白挤压可用内存。
/// 所以这里做成「进阅读器放大、退出恢复」——两边各取所需。
///
/// 视频页与阅读器**不同时**常驻：阅读器是 push 出来的独立路由，返回即销毁，
/// 所以恢复一定发生，不会漏。
abstract final class ImageCacheBudget {
  /// Flutter 的默认值。视频列表页用它就够。
  static const defaultBytes = 100 << 20;

  /// 阅读器用：单页 20.6MB × 默认预加载 7 页 ≈ 144MB。
  /// 再留出翻页动画期间新旧两页并存的余量，取 256MB。
  ///
  /// 预加载调到 20（41 页 ≈ 846MB）仍会超，那时靠 LRU 逐出兜底。
  /// 比默认 100MB 少很多重解码。要不要给更高值取决于用户机器内存，暂不设上限。
  static const readerBytes = 256 << 20;

  /// 当前是不是放大状态。避免重复设置与重复写日志。
  static var _boosted = false;

  /// 进阅读器时调用。
  static void boost() {
    if (_boosted) return;
    _boosted = true;
    PaintingBinding.instance.imageCache.maximumSizeBytes = readerBytes;
    AppLogger.instance.info('图片缓存上限放大到 ${readerBytes >> 20}MB（阅读器）', tag: 'perf');
  }

  /// 退出阅读器时调用。
  static void restore() {
    if (!_boosted) return;
    _boosted = false;
    PaintingBinding.instance.imageCache.maximumSizeBytes = defaultBytes;
    // 恢复上限后多出来的部分要立刻逐出：只是改上限的话，那些大图会一直留到
    // 下一次自然超限才走，用户回到列表页时内存还占着。
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    AppLogger.instance.info('图片缓存上限恢复为 ${defaultBytes >> 20}MB', tag: 'perf');
  }
}
