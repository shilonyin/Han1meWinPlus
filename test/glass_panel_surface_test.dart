import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:han1me_win_plus/src/core/app_radius.dart';
import 'package:han1me_win_plus/src/features/shared/glass/glass_panel.dart';

/// 卡片质感的两个新增层：顶光渐变与渐变描边。
///
/// 两者都必须在 Skia 后端下成立（项目显式关掉 Impeller）：
/// 顶光是一次 linear gradient fill，渐变描边是一次 stroke —— 都没有离屏层。
void main() {
  Widget host({
    required Brightness brightness,
    Widget? child,
    BorderSide? border,
  }) => MaterialApp(
    theme: ThemeData(brightness: brightness),
    home: Scaffold(
      body: Center(
        child: GlassPanel(
          borderRadius: AppRadius.all(AppRadius.lg),
          border: border,
          child: child ?? const SizedBox(width: 200, height: 120),
        ),
      ),
    ),
  );

  /// 读卡片 decoration 里顶光渐变的起始 alpha。
  double topLightAlpha(WidgetTester tester) {
    final decoration = tester
        .widget<Container>(
          find.descendant(
            of: find.byType(GlassPanel),
            matching: find.byType(Container),
          ),
        )
        .decoration! as BoxDecoration;
    return (decoration.gradient! as LinearGradient).colors.first.a;
  }

  group('顶光渐变', () {
    testWidgets('深色主题下有 LinearGradient', (tester) async {
      await tester.pumpWidget(host(brightness: Brightness.dark));
      final decoration = tester
          .widget<Container>(
            find.descendant(
              of: find.byType(GlassPanel),
              matching: find.byType(Container),
            ),
          )
          .decoration! as BoxDecoration;
      expect(decoration.gradient, isA<LinearGradient>());
    });

    testWidgets('浅色主题下也有 LinearGradient', (tester) async {
      await tester.pumpWidget(host(brightness: Brightness.light));
      final decoration = tester
          .widget<Container>(
            find.descendant(
              of: find.byType(GlassPanel),
              matching: find.byType(Container),
            ),
          )
          .decoration! as BoxDecoration;
      expect(decoration.gradient, isA<LinearGradient>());
    });

    testWidgets('深色的顶光比浅色淡（底色本来就黑，再高就发灰）', (tester) async {
      // 两次测量分开放：同一棵树里连续 pumpWidget 时 widget 树可能还没换完，
      // 读到的还是上一个主题的那份 decoration。
      await tester.pumpWidget(host(brightness: Brightness.dark));
      await tester.pumpAndSettle();
      final dark = topLightAlpha(tester);

      await tester.pumpWidget(host(brightness: Brightness.light));
      await tester.pumpAndSettle();
      final light = topLightAlpha(tester);

      expect(dark, lessThan(light), reason: '深色底上顶光要更克制');
    });
  });

  group('渐变描边', () {
    testWidgets('默认叠一层 CustomPaint', (tester) async {
      await tester.pumpWidget(host(brightness: Brightness.dark));
      expect(
        find.descendant(
          of: find.byType(GlassPanel),
          matching: find.byType(CustomPaint),
        ),
        findsWidgets,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('传了自定义 border 时不叠（免得和选中态主色边框冲突）', (tester) async {
      await tester.pumpWidget(
        host(
          brightness: Brightness.dark,
          border: const BorderSide(color: Colors.red, width: 2),
        ),
      );
      // 只有 Container 自己的 CustomPaint 之外不该有额外的受光层。
      final paints = tester.widgetList<CustomPaint>(
        find.descendant(
          of: find.byType(GlassPanel),
          matching: find.byType(CustomPaint),
        ),
      );
      expect(paints, isEmpty, reason: '自定义边框时不叠受光描边');
      expect(tester.takeException(), isNull);
    });

    testWidgets('子组件正常渲染在描边之下', (tester) async {
      await tester.pumpWidget(
        host(
          brightness: Brightness.dark,
          child: const Text('内容', textDirection: TextDirection.ltr),
        ),
      );
      expect(find.text('内容'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('不破坏既有行为', () {
    testWidgets('仍然有阴影与圆角', (tester) async {
      await tester.pumpWidget(host(brightness: Brightness.dark));
      final decoration = tester
          .widget<Container>(
            find.descendant(
              of: find.byType(GlassPanel),
              matching: find.byType(Container),
            ),
          )
          .decoration! as BoxDecoration;
      expect(decoration.boxShadow, isNotNull);
      expect(decoration.boxShadow, isNotEmpty);
      expect(decoration.borderRadius, AppRadius.all(AppRadius.lg));
    });

    testWidgets('各种圆角都不崩（含 pill）', (tester) async {
      for (final radius in [AppRadius.xs, AppRadius.md, AppRadius.xl, AppRadius.pill]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: Brightness.dark),
            home: Scaffold(
              body: Center(
                child: GlassPanel(
                  borderRadius: AppRadius.all(radius),
                  child: const SizedBox(width: 120, height: 60),
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull, reason: 'radius=$radius');
      }
    });

    testWidgets('零尺寸不崩', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: Scaffold(
            body: Center(
              child: GlassPanel(
                borderRadius: AppRadius.all(AppRadius.md),
                child: const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });
  });
}
