// 回归：阅读器进出时 ImageCache 上限的放大与恢复必须成对。
//
// 单页解码后 20.6MB（1920 宽竖版），默认预加载 7 页 = 144MB，已超 Flutter 默认的
// 100MB 上限；超了会 LRU 逐出正在显示的那一页，翻页时重解码。进阅读器放大、
// 离开恢复 —— 只放大不恢复的话，用户看完漫画回到列表页，那 256MB 还占着。
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/image_cache_budget.dart';

void main() {
  // imageCache 挂在 PaintingBinding 上，纯 test() 不会自动初始化。
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(ImageCacheBudget.restore);

  test('默认是 Flutter 的 100MB', () {
    expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 100 << 20);
  });

  test('boost 放大到阅读器档', () {
    ImageCacheBudget.boost();
    expect(PaintingBinding.instance.imageCache.maximumSizeBytes, ImageCacheBudget.readerBytes);
    expect(ImageCacheBudget.readerBytes, greaterThan(100 << 20), reason: '必须比默认值大，否则放大没有意义');
  });

  test('restore 回到默认值', () {
    ImageCacheBudget.boost();
    ImageCacheBudget.restore();
    expect(PaintingBinding.instance.imageCache.maximumSizeBytes, ImageCacheBudget.defaultBytes);
  });

  test('重复 boost 幂等，重复 restore 不出错', () {
    ImageCacheBudget.boost();
    ImageCacheBudget.boost();
    expect(PaintingBinding.instance.imageCache.maximumSizeBytes, ImageCacheBudget.readerBytes);
    ImageCacheBudget.restore();
    ImageCacheBudget.restore();
    expect(PaintingBinding.instance.imageCache.maximumSizeBytes, ImageCacheBudget.defaultBytes);
  });

  test('restore 之后 boost 还能再放大（多轮进出阅读器）', () {
    for (var i = 0; i < 3; i++) {
      ImageCacheBudget.boost();
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, ImageCacheBudget.readerBytes);
      ImageCacheBudget.restore();
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, ImageCacheBudget.defaultBytes);
    }
  });

  test('没有 boost 时 restore 不动上限', () {
    final before = PaintingBinding.instance.imageCache.maximumSizeBytes;
    ImageCacheBudget.restore();
    expect(PaintingBinding.instance.imageCache.maximumSizeBytes, before);
  });

  test('阅读器档够放默认预加载的 7 页', () {
    // 单页 1920 宽 × 1.4 比例 × 4 字节 ≈ 20.6MB，默认预加载前后各 3 页加当前页。
    const perPage = 1920 * 2688 * 4;
    const sevenPages = perPage * 7;
    expect(sevenPages, lessThan(ImageCacheBudget.readerBytes), reason: '默认预加载不该撞上限');
  });

  test('主窗口 300MB 上限进出阅读器后不退化回 100MB', () {
    final cache = PaintingBinding.instance.imageCache;
    final original = cache.maximumSizeBytes;
    addTearDown(() => cache.maximumSizeBytes = original);
    cache.maximumSizeBytes = 300 << 20;
    ImageCacheBudget.boost();
    expect(cache.maximumSizeBytes, ImageCacheBudget.readerBytes);
    ImageCacheBudget.restore();
    expect(cache.maximumSizeBytes, 300 << 20);
  });
}
