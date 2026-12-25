import 'dart:math' as math;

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
  /// Flutter 的默认值。单测或未调大主缓存时回退此值。
  static const defaultBytes = 100 << 20;

  /// 阅读器用：在主窗口 300MB 基础上进一步放大到 384MB，
  /// 单页 20.6MB × 默认预加载与翻页双页并存均有充裕余量。
  static const readerBytes = 384 << 20;

  /// 当前是不是放大状态。避免重复设置与重复写日志。
  static var _boosted = false;

  /// 进入阅读器前的真实缓存上限，退出时按原值还原，避免把主窗口 300MB 误砍回 100MB。
  static int? _previousBytes;

  /// 进阅读器时调用。
  static void boost() {
    if (_boosted) return;
    _boosted = true;
    final cache = PaintingBinding.instance.imageCache;
    _previousBytes = cache.maximumSizeBytes;
    final target = math.max(readerBytes, cache.maximumSizeBytes);
    cache.maximumSizeBytes = target;
    AppLogger.instance.info('图片缓存上限放大到 ${target >> 20}MB（阅读器）', tag: 'perf');
  }

  /// 退出阅读器时调用。
  static void restore() {
    if (!_boosted) return;
    _boosted = false;
    final cache = PaintingBinding.instance.imageCache;
    final target = _previousBytes ?? defaultBytes;
    _previousBytes = null;
    cache.maximumSizeBytes = target;
    // 主窗口本就是大缓存（≥256MB）时改回上限由 ImageCache 自动按 LRU 逐出超额漫画大图，
    // 不无差别 clear() 驱逐常驻首页已解码的视频封面；低预算环境仍立即清空释放内存。
    if (target < 256 << 20) {
      cache.clear();
      cache.clearLiveImages();
    }
    AppLogger.instance.info('图片缓存上限恢复为 ${target >> 20}MB', tag: 'perf');
  }
}
