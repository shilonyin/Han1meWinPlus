import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/app/app_page_colors.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/core/app_design_tokens.dart';
import 'package:han1me_win_plus/src/features/reading/reading_page.dart';
import 'package:han1me_win_plus/src/features/reading/reading_source_picker.dart';

Future<void> _pumpSourceBar(WidgetTester tester, Brightness brightness) async {
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: ThemeData(brightness: brightness),
        // 数据源栏的文字走本地化，裸 MaterialApp 没有 delegates 时会崩在取值处。
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: const ReadingSourceBar(gutter: 24)),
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

  testWidgets('浅色数据源卡使用全局表面与墨色文字', (tester) async {
    await _pumpSourceBar(tester, Brightness.light);
    final context = tester.element(find.text('数据源'));
    final title = tester.widget<Text>(find.text('数据源'));
    final card = tester.widget<Container>(
      find
          .descendant(
            of: find.byType(ReadingSourceBar),
            matching: find.byType(Container),
          )
          .first,
    );

    expect(title.style?.color, AppDesignTokens.inkOf(context));
    expect(
      (card.decoration! as BoxDecoration).color,
      AppDesignTokens.fieldFillOf(context),
    );
    expect(find.text('禁漫'), findsOneWidget);
    expect(find.text('Pica'), findsOneWidget);
  });

  testWidgets('深色数据源条使用全局深色主题墨色', (tester) async {
    await _pumpSourceBar(tester, Brightness.dark);
    final context = tester.element(find.text('数据源'));
    final title = tester.widget<Text>(find.text('数据源'));
    expect(title.style?.color, AppDesignTokens.inkOf(context));
  });
}
