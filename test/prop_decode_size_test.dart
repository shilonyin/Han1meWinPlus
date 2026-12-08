// 属性测试：`DecodeSize.forCard` 的不变量。
//
// `decode_size.dart` 的文档写着「同一输入必返回同一值」这条性质在任何入参下都成立，
// 但没有测试钉住它。这个函数决定封面解码成多宽 —— 违反任何一条都会导致
// `ResizeImage` 的 key 变化，同一张封面被反复解码并重新上传纹理
// （这正是 `docs/performance.md` 里 raster 尖峰的来源）。
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/decode_size.dart';

void main() {
  group('返回值必须是档位之一', () {
    test('穷举常见输入', () {
      for (var logical = 0.0; logical <= 4000; logical += 7.5) {
        for (final dpr in [1.0, 1.25, 1.5, 2.0, 3.0]) {
          for (final overscan in [1.0, 1.15, 1.5, 2.0]) {
            final result = DecodeSize.forCard(logical, dpr, overscan: overscan);
            expect(
              DecodeSize.steps.contains(result),
              isTrue,
              reason: '非档位值 $result：logical=$logical dpr=$dpr overscan=$overscan',
            );
          }
        }
      }
    });
  });

  group('同一输入必返回同一值（确定性）', () {
    test('重复调用结果一致', () {
      final random = Random(42);
      for (var i = 0; i < 2000; i++) {
        final logical = random.nextDouble() * 4000;
        final dpr = 1.0 + random.nextDouble() * 2;
        final first = DecodeSize.forCard(logical, dpr);
        final second = DecodeSize.forCard(logical, dpr);
        expect(second, first, reason: '不确定：logical=$logical dpr=$dpr');
      }
    });
  });

  group('单调性：输入更大 → 结果不更小', () {
    test('宽度单调', () {
      for (final dpr in [1.0, 1.5, 2.0]) {
        var previous = 0;
        for (var logical = 0.0; logical <= 4000; logical += 3) {
          final current = DecodeSize.forCard(logical, dpr);
          expect(
            current,
            greaterThanOrEqualTo(previous),
            reason: '不单调：logical=$logical dpr=$dpr 给 $current，上一个是 $previous',
          );
          previous = current;
        }
      }
    });

    test('DPR 单调', () {
      for (var logical = 10.0; logical <= 2000; logical += 13) {
        var previous = 0;
        for (var dpr = 0.5; dpr <= 4; dpr += 0.25) {
          final current = DecodeSize.forCard(logical, dpr);
          expect(
            current,
            greaterThanOrEqualTo(previous),
            reason: '不单调：logical=$logical dpr=$dpr 给 $current，上一个是 $previous',
          );
          previous = current;
        }
      }
    });
  });

  group('边界不崩且有确定结果', () {
    const weird = <double>[
      0,
      -1,
      -0.0001,
      double.infinity,
      double.negativeInfinity,
      double.nan,
      double.minPositive,
      double.maxFinite,
    ];
    for (final value in weird) {
      test('logical=$value', () {
        late final int result;
        expect(() => result = DecodeSize.forCard(value, 2.0), returnsNormally);
        // 非法输入退回最小档 —— 不能返回 0 或负数，否则 ResizeImage 会崩。
        expect(result, greaterThan(0), reason: '返回了非正数 $result');
        expect(DecodeSize.steps.contains(result), isTrue);
      });
    }
  });

  group('sourceWidth 上限', () {
    test('不超过原图宽度', () {
      for (var logical = 0.0; logical <= 4000; logical += 11) {
        for (final sourceWidth in [100, 320, 500, 1000, 3000]) {
          final result = DecodeSize.forCard(logical, 2.0, sourceWidth: sourceWidth);
          expect(
            result,
            lessThanOrEqualTo(DecodeSize.maxStep),
            reason: '超过最大档：logical=$logical sourceWidth=$sourceWidth → $result',
          );
        }
      }
    });

    test('sourceWidth 为 0 或负数时按无上限处理（不崩）', () {
      for (final sourceWidth in [0, -1, -1000]) {
        expect(
          () => DecodeSize.forCard(1000, 2.0, sourceWidth: sourceWidth),
          returnsNormally,
          reason: 'sourceWidth=$sourceWidth 崩了',
        );
      }
    });
  });

  group('结果不超过最大档', () {
    test('超大输入被 clamp 到 maxStep', () {
      expect(DecodeSize.forCard(100000, 4.0), DecodeSize.maxStep);
      expect(DecodeSize.forCard(1e9, 1.0), DecodeSize.maxStep);
    });
  });
}
