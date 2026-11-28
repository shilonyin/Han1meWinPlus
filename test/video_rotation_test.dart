// 播放器旋转（issue #19）：竖屏片转 90° 才能铺满横向窗口。
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/settings.dart';

void main() {
  group('videoRotation 序列化', () {
    test('默认不旋转', () {
      expect(const AppSettings().videoRotation, 0);
    });

    test('四个档位都能存下来、读回来', () {
      for (final turn in const [0, 90, 180, 270]) {
        final restored = AppSettings.fromJson(
          const AppSettings().copyWith(videoRotation: turn).toJson(),
        );
        expect(restored.videoRotation, turn, reason: '$turn° 要能原样往返');
      }
    });

    test('非法角度回落到 0', () {
      // 手改配置、旧版本残留都可能写出别的值；渲染时按任意角度转会出歪画面。
      for (final bad in const [45, 91, -90, 360, 720]) {
        final json = const AppSettings().toJson()..['videoRotation'] = bad;
        expect(AppSettings.fromJson(json).videoRotation, 0, reason: '$bad 不是直角档位');
      }
    });

    test('缺字段时按 0 处理（旧版本配置）', () {
      final json = const AppSettings().toJson()..remove('videoRotation');
      expect(AppSettings.fromJson(json).videoRotation, 0);
    });
  });

  group('旋转后的画面比', () {
    // 与 _VideoViewport 里的算法一致：转 90/270 时宽高互换。
    double displayRatio(double sourceRatio, int rotation) {
      final quarter = rotation == 90 || rotation == 270;
      return quarter ? 1 / sourceRatio : sourceRatio;
    }

    test('竖屏片转 90° 变成横屏比', () {
      // 9:16 的竖屏片转过来是 16:9，才铺得满横向窗口。
      expect(displayRatio(9 / 16, 90), closeTo(16 / 9, 1e-9));
      expect(displayRatio(9 / 16, 270), closeTo(16 / 9, 1e-9));
    });

    test('转 180° 比例不变', () {
      expect(displayRatio(16 / 9, 180), closeTo(16 / 9, 1e-9));
      expect(displayRatio(9 / 16, 180), closeTo(9 / 16, 1e-9));
    });

    test('不旋转时保持原比', () {
      expect(displayRatio(16 / 9, 0), closeTo(16 / 9, 1e-9));
    });
  });
}
