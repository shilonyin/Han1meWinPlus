import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:han1me_win_plus/src/core/app_radius.dart';

/// 超椭圆圆角的几何契约。
///
/// 它的价值全在「连续曲率」上 —— 圆角与直线交接处没有切线突变。
/// 怎么证明它真的生效、而不是悄悄退化成普通圆弧？比两条路径在拐角附近的
/// 采样点：超椭圆的边界在圆弧外侧（更靠外），两者不相等。
void main() {
  group('AppRadius.smooth', () {
    test('产出 RoundedSuperellipseBorder 而不是 RoundedRectangleBorder', () {
      final shape = AppRadius.smooth(AppRadius.xl);
      expect(shape, isA<RoundedSuperellipseBorder>());
      expect(shape, isNot(isA<RoundedRectangleBorder>()));
    });

    test('半径透传', () {
      final shape = AppRadius.smooth(AppRadius.lg);
      expect(shape.borderRadius, BorderRadius.circular(AppRadius.lg));
    });

    test('几何上确实不同于圆弧（不是退化实现）', () {
      const rect = Rect.fromLTWH(0, 0, 260, 90);
      final circularPath = RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.xl),
      ).getOuterPath(rect);
      final smoothPath = AppRadius.smooth(AppRadius.xl).getOuterPath(rect);

      // 两条路径的起点方向不同（圆弧从左边中点起、超椭圆从上边中点起），
      // 所以不能按长度比例逐点比对 —— 比轮廓总长。
      //
      // 实测 260x90 + 24 圆角：圆弧 657.825、超椭圆 657.104，差 0.721px。
      // 超椭圆略短，符合连续曲率的特征（曲率平滑过渡比圆弧切线更「省」路径）。
      final circularLength = circularPath.computeMetrics().first.length;
      final smoothLength = smoothPath.computeMetrics().first.length;
      expect(smoothLength, isNot(closeTo(circularLength, 0.01)),
          reason: '超椭圆应当产生不同的轮廓长度');
      expect(smoothLength, lessThan(circularLength),
          reason: '连续曲率的轮廓应当比圆弧略短');

      // 外接矩形一致：形状都装在同一个盒子里，没有溢出。
      expect(smoothPath.getBounds(), rect);
      expect(circularPath.getBounds(), rect);
    });

    test('支持 scale（OutlinedBorder 的契约，动画里会用到）', () {
      final scaled = AppRadius.smooth(AppRadius.xl).scale(0.5);
      expect(scaled, isA<RoundedSuperellipseBorder>());
      expect((scaled as RoundedSuperellipseBorder).borderRadius,
          BorderRadius.circular(AppRadius.xl * 0.5));
    });

    test('lerpFrom 同类之间插值', () {
      final a = AppRadius.smooth(AppRadius.md);
      final b = AppRadius.smooth(AppRadius.xl);
      final mid = b.lerpFrom(a, 0.5);
      expect(mid, isA<RoundedSuperellipseBorder>());
    });

    test('side 透传（描边时用）', () {
      const side = BorderSide(color: Colors.red, width: 2);
      final shape = AppRadius.smooth(AppRadius.md).copyWith(side: side);
      expect(shape.side, side);
    });
  });

  group('AppRadius.smoothClip', () {
    testWidgets('裁剪出一个可渲染的子树', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppRadius.smoothClip(
              AppRadius.xl,
              const SizedBox(width: 50, height: 50, child: ColoredBox(color: Colors.blue)),
            ),
          ),
        ),
      );
      expect(find.byType(ClipPath), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('AppRadius.smoothDecoration', () {
    test('底色与描边都装进去', () {
      const side = BorderSide(color: Colors.green, width: 1);
      final decoration = AppRadius.smoothDecoration(
        value: AppRadius.lg,
        color: Colors.white,
        side: side,
      );
      expect(decoration.shape, isA<RoundedSuperellipseBorder>());
      expect(decoration.color, Colors.white);
      expect((decoration.shape as RoundedSuperellipseBorder).side, side);
    });

    test('默认不描边', () {
      final decoration = AppRadius.smoothDecoration(value: AppRadius.md);
      expect((decoration.shape as RoundedSuperellipseBorder).side, BorderSide.none);
    });
  });

  group('与既有圆角令牌并存', () {
    test('smooth 不改变 all() 的行为', () {
      // all() 仍是普通圆弧 —— 小圆角上超椭圆看不出差异，不值得换。
      expect(AppRadius.all(AppRadius.md), BorderRadius.circular(AppRadius.md));
    });

    test('分档值没被动过', () {
      expect(AppRadius.xs, 6);
      expect(AppRadius.sm, 10);
      expect(AppRadius.md, 12);
      expect(AppRadius.lg, 16);
      expect(AppRadius.xl, 24);
      expect(AppRadius.pill, 999);
    });
  });
}
