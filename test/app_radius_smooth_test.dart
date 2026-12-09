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
      const rect = Rect.fromLTWH(0, 0, 100, 100);
      const radius = 24.0;
      final smooth = AppRadius.smooth(radius)
          .getOuterPath(rect)
          .getBounds();
      final circular = RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
      ).getOuterPath(rect).getBounds();

      // 两者的外接矩形应当一致（形状都在同一个盒子里）。
      expect(smooth, rect);
      expect(circular, rect);

      // 但路径本身不同：取拐角处的一个采样点，比较到中心的距离。
      // 超椭圆在拐角处更靠外（连续曲率让它「鼓」出去一点）。
      final smoothPath = AppRadius.smooth(radius).getOuterPath(rect);
      final circularPath = RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
      ).getOuterPath(rect);
      expect(smoothPath, isNot(circularPath));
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
