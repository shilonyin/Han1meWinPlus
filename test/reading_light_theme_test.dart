import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/app/app_page_colors.dart';
import 'package:han1me_win_plus/src/core/app_design_tokens.dart';
import 'package:han1me_win_plus/src/features/reading/reading_page.dart';
import 'package:han1me_win_plus/src/features/reading/reading_source_picker.dart';

Future<void> _pumpSourceBar(WidgetTester tester, Brightness brightness) async {
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: ThemeData(brightness: brightness),
        home: Scaffold(
          body: ReadingSourceBar(
            gutter: 24,
            searchController: TextEditingController(),
            onSearchChanged: (_) {},
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('阅读页浅色与深色背景都使用全局页面底色', (tester) async {
    Future<Color> backgroundFor(Brightness brightness) async {
      late Color color;
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          theme: ThemeData(brightness: brightness),
          home: Builder(
            builder: (context) {
              color = readingPageBackgroundOf(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      return color;
    }

    expect(await backgroundFor(Brightness.light), AppPageColors.light);
    expect(await backgroundFor(Brightness.dark), AppPageColors.dark);
  });

  testWidgets('浅色数据源卡使用全局表面、墨色文字与字段底色', (tester) async {
    await _pumpSourceBar(tester, Brightness.light);
    final context = tester.element(find.text('数据源'));
    final title = tester.widget<Text>(find.text('数据源'));
    final field = tester.widget<TextField>(find.byType(TextField));
    final card = tester
        .widgetList<Container>(find.byType(Container))
        .firstWhere((container) => container.child is LayoutBuilder);

    expect(title.style?.color, AppDesignTokens.inkOf(context));
    expect(field.style?.color, AppDesignTokens.inkOf(context));
    expect(
      (card.decoration! as BoxDecoration).color,
      AppDesignTokens.surfaceOf(context),
    );
  });

  testWidgets('深色数据源条使用全局深色主题墨色', (tester) async {
    await _pumpSourceBar(tester, Brightness.dark);
    final context = tester.element(find.text('数据源'));
    final title = tester.widget<Text>(find.text('数据源'));
    expect(title.style?.color, AppDesignTokens.inkOf(context));
  });
}
