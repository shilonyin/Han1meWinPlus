import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/features/shared/cinema_hero_backdrop.dart';

Future<void> _pumpBackdrop(
  WidgetTester tester,
  List<String> urls, {
  bool showIndicators = true,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: CinemaHeroBackdrop(
          coverUrls: urls,
          showIndicators: showIndicators,
        ),
      ),
    ),
  );
  await tester.pump();
}

void _expectActive(WidgetTester tester, int activeIndex) {
  for (var i = 0; i < 10; i++) {
    final finder = find.byKey(ValueKey('hero-indicator-$i'));
    if (finder.evaluate().isEmpty) continue;
    expect(
      tester.getSize(finder).width,
      i == activeIndex ? 28 : 12,
      reason: '第 $i 个指示点应与当前页 $activeIndex 对应',
    );
  }
}

void main() {
  testWidgets('自动翻页后指示点跟随当前页', (tester) async {
    await _pumpBackdrop(tester, const ['a', 'b']);
    _expectActive(tester, 0);

    await tester.pump(const Duration(seconds: 7));
    await tester.pump(const Duration(milliseconds: 1000));
    await tester.pump(const Duration(milliseconds: 300));

    final pageView = tester.widget<PageView>(find.byType(PageView));
    expect(pageView.controller!.page, 1);
    _expectActive(tester, 1);
  });

  testWidgets('封面数量变短时当前页与指示点一起落到合法页', (tester) async {
    await _pumpBackdrop(tester, const ['a', 'b', 'c']);
    final pageView = tester.widget<PageView>(find.byType(PageView));
    pageView.controller!.jumpToPage(2);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    _expectActive(tester, 2);

    await _pumpBackdrop(tester, const ['a', 'b']);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(pageView.controller!.page, 1);
    _expectActive(tester, 1);
  });

  testWidgets('隐藏指示点时不再渲染圆点', (tester) async {
    await _pumpBackdrop(
      tester,
      const ['a', 'b'],
      showIndicators: false,
    );

    expect(find.byType(PageView), findsOneWidget);
    expect(
      find.byKey(const ValueKey('hero-indicator-0')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('hero-indicator-1')),
      findsNothing,
    );
  });
}
