import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:han1me_win_plus/src/core/app_radius.dart';
import 'package:han1me_win_plus/src/core/app_surface.dart';

/// 卡片质感装饰。
///
/// 两层：顶光渐变（一次 gradient fill）与受光描边（CustomPaint 1px stroke）。
/// 都不产生离屏层 —— `docs/performance.md` 第 5 条列的那些（ShaderMask /
/// BackdropFilter / ImageFilter.blur / Opacity）才有。
void main() {
  group('surfaceDecoration', () {
    test('顶光渐变存在，且是自上而下', () {
      final decoration = AppSurface.surfaceDecoration(
        color: const Color(0xFF232329),
        radius: AppRadius.lg,
        brightness: Brightness.dark,
      );
      final gradient = decoration.gradient! as LinearGradient;
      expect(gradient.begin, Alignment.topCenter);
      expect(gradient.end, Alignment.bottomCenter);
      expect(gradient.colors.first.a, greaterThan(0), reason: '上缘要有亮');
      expect(gradient.colors.last.a, 0, reason: '往下淡出到透明');
      expect(gradient.stops, const [0, .6]);
    });

    test('深色的顶光比浅色克制（底色本来就黑，再高就发灰）', () {
      double topAlpha(Brightness b) => (AppSurface.surfaceDecoration(
            color: const Color(0xFF232329),
            radius: AppRadius.lg,
            brightness: b,
          ).gradient! as LinearGradient)
          .colors
          .first
          .a;
      expect(topAlpha(Brightness.dark), lessThan(topAlpha(Brightness.light)));
    });

    test('不传 stroke 时不描边', () {
      final decoration = AppSurface.surfaceDecoration(
        color: Colors.grey,
        radius: AppRadius.md,
        brightness: Brightness.dark,
      );
      expect(decoration.border, isNull);
    });

    test('传了 stroke 就描边', () {
      final decoration = AppSurface.surfaceDecoration(
        color: Colors.grey,
        radius: AppRadius.md,
        brightness: Brightness.dark,
        stroke: Colors.red,
      );
      expect(decoration.border, isNotNull);
    });

    test('默认带投影；传了 shadow 用传的', () {
      final withDefault = AppSurface.surfaceDecoration(
        color: Colors.grey,
        radius: AppRadius.md,
        brightness: Brightness.dark,
      );
      expect(withDefault.boxShadow, isNotEmpty);

      final custom = AppSurface.surfaceDecoration(
        color: Colors.grey,
        radius: AppRadius.md,
        brightness: Brightness.dark,
        shadow: const [],
      );
      expect(custom.boxShadow, isEmpty);
    });

    test('圆角透传', () {
      for (final radius in [AppRadius.xs, AppRadius.md, AppRadius.xl, AppRadius.pill]) {
        final decoration = AppSurface.surfaceDecoration(
          color: Colors.grey,
          radius: radius,
          brightness: Brightness.dark,
        );
        expect(decoration.borderRadius, BorderRadius.circular(radius));
      }
    });
  });

  group('edgeHighlight', () {
    test('深色与浅色的峰值不同', () {
      final dark = AppSurface.edgeHighlight(AppRadius.lg, Brightness.dark);
      final light = AppSurface.edgeHighlight(AppRadius.lg, Brightness.light);
      expect(dark, isNot(equals(light)));
    });

    test('shouldRepaint 只看 radius 与 brightness', () {
      final a = AppSurface.edgeHighlight(AppRadius.lg, Brightness.dark);
      expect(
        a.shouldRepaint(AppSurface.edgeHighlight(AppRadius.lg, Brightness.dark)),
        isFalse,
        reason: '参数相同不该重画',
      );
      expect(
        a.shouldRepaint(AppSurface.edgeHighlight(AppRadius.md, Brightness.dark)),
        isTrue,
      );
      expect(
        a.shouldRepaint(AppSurface.edgeHighlight(AppRadius.lg, Brightness.light)),
        isTrue,
      );
    });
  });

  group('AppSurfaceCard', () {
    Widget host({
      required Brightness brightness,
      Color? stroke,
      Widget? child,
    }) => MaterialApp(
      theme: ThemeData(brightness: brightness),
      home: Scaffold(
        body: Center(
          child: AppSurfaceCard(
            stroke: stroke,
            child: child ?? const SizedBox(width: 200, height: 120),
          ),
        ),
      ),
    );

    testWidgets('默认叠受光描边', (tester) async {
      await tester.pumpWidget(host(brightness: Brightness.dark));
      expect(
        find.descendant(
          of: find.byType(AppSurfaceCard),
          matching: find.byType(CustomPaint),
        ),
        findsWidgets,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('传了 stroke 时不叠受光层（免得和选中态边框冲突）', (tester) async {
      await tester.pumpWidget(host(brightness: Brightness.dark, stroke: Colors.red));
      final paints = tester.widgetList<CustomPaint>(
        find.descendant(
          of: find.byType(AppSurfaceCard),
          matching: find.byType(CustomPaint),
        ),
      );
      expect(paints, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('子组件正常渲染', (tester) async {
      await tester.pumpWidget(
        host(
          brightness: Brightness.dark,
          child: const Text('内容', textDirection: TextDirection.ltr),
        ),
      );
      expect(find.text('内容'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('零尺寸不崩', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: Scaffold(
            body: Center(
              child: AppSurfaceCard(child: const SizedBox.shrink()),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('margin / padding 生效', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: Scaffold(
            body: Center(
              child: AppSurfaceCard(
                margin: const EdgeInsets.all(8),
                padding: const EdgeInsets.all(16),
                child: const SizedBox(width: 100, height: 50),
              ),
            ),
          ),
        ),
      );
      final container = tester.widget<Container>(
        find.descendant(
          of: find.byType(AppSurfaceCard),
          matching: find.byType(Container),
        ),
      );
      expect(container.margin, const EdgeInsets.all(8));
      expect(container.padding, const EdgeInsets.all(16));
      expect(tester.takeException(), isNull);
    });
  });
}
