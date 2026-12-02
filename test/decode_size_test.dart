import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/decode_size.dart';

void main() {
  group('DecodeSize.forCard', () {
    test('DPR1.5 下 192 逻辑宽落到 384 档（192 × 1.5 × 1.15 = 331.2）', () {
      expect(DecodeSize.forCard(192, 1.5), 384);
    });

    test('DPR1.5 下 281 逻辑宽落到 512 档（281 × 1.5 × 1.15 = 484.7）', () {
      expect(DecodeSize.forCard(281, 1.5), 512);
    });

    test('DPR 越高档位越大：1.0 得 384，2.0 得 768', () {
      expect(DecodeSize.forCard(300, 1), 384);
      expect(DecodeSize.forCard(300, 2), 768);
      expect(
        DecodeSize.forCard(300, 2),
        greaterThan(DecodeSize.forCard(300, 1)),
      );
    });

    test('sourceWidth 更小时封顶在原图上', () {
      // 400 × 2 × 1.15 = 920，本来落 1024 档；原图只有 640 宽，封顶后落 640。
      expect(DecodeSize.forCard(400, 2), 1024);
      expect(DecodeSize.forCard(400, 2, sourceWidth: 640), 640);
    });

    test('超出最大档一律落 1920', () {
      expect(DecodeSize.forCard(2000, 2), DecodeSize.maxStep);
      expect(DecodeSize.maxStep, 1920);
      expect(DecodeSize.forCard(5000, 3), 1920);
    });

    test('拿不到宽度时退回最小档', () {
      expect(DecodeSize.forCard(0, 1.5), DecodeSize.steps.first);
      expect(DecodeSize.forCard(double.nan, 1.5), DecodeSize.steps.first);
      expect(DecodeSize.forCard(-10, 1.5), DecodeSize.steps.first);
    });

    test('同一输入必返回同一值', () {
      final values = <int>{for (var i = 0; i < 50; i++) DecodeSize.forCard(281, 1.5)};
      expect(values, hasLength(1));
    });
  });
}
