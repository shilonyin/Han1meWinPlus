import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/app_design_tokens.dart';
import 'package:han1me_win_plus/src/features/shared/hero_banner_backdrop.dart';
import 'package:han1me_win_plus/src/features/shared/hero_theme.dart';

void main() {
  Future<Color> scrimFor(WidgetTester tester, Brightness brightness) async {
    late Color color;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: brightness),
        home: Builder(
          builder: (context) {
            color = heroScrimOf(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    return color;
  }

  testWidgets('浅色 hero 底色就是页面底色', (tester) async {
    // 差几个色阶就会在渐隐区留下一条灰边，所以这里比的是同一个令牌。
    expect(
      await scrimFor(tester, Brightness.light),
      AppDesignTokens.pageBackground,
    );
  });

  testWidgets('深色 hero 底色就是首页影院底', (tester) async {
    expect(await scrimFor(tester, Brightness.dark), const Color(0xFF0A0A0D));
  });

  testWidgets('空图时仍铺调用方给的底色', (tester) async {
    const background = Color(0xFFF4F4F7);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(1200, 500)),
          child: const Center(
            child: SizedBox(
              width: 1200,
              height: 500,
              child: HeroBannerBackdrop(imageUrl: '', background: background),
            ),
          ),
        ),
      ),
    );
    final box = tester.widget<ColoredBox>(
      find
          .descendant(
            of: find.byType(HeroBannerBackdrop),
            matching: find.byType(ColoredBox),
          )
          .first,
    );
    expect(box.color, background);
    expect(tester.takeException(), isNull);
  });
}
