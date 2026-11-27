// 回归测试：二级页的返回键位置、外观、行为统一。
import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/features/shared/press_scale.dart';
import 'package:han1me_win_plus/src/features/shared/sub_page_back_button.dart';

void main() {
  GoRouter router({String initial = '/'}) => GoRouter(
        initialLocation: initial,
        routes: [
          GoRoute(path: '/', builder: (context, state) => const Scaffold(body: Center(child: Text('首页')))),
          GoRoute(
            path: '/sub',
            builder: (context, state) => Scaffold(
              appBar: subPageAppBar(context, title: const Text('二级页')),
              body: const Center(child: Text('二级内容')),
            ),
          ),
        ],
      );

  Future<void> useApp(WidgetTester tester, GoRouter router) async {
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('统一顶栏的左上角是同一个返回键，图标与按压反馈都一致', (tester) async {
    final goRouter = router();
    await useApp(tester, goRouter);
    unawaited(goRouter.push<void>('/sub'));
    await tester.pumpAndSettle();
    expect(find.text('二级内容'), findsOneWidget);
    expect(find.byType(SubPageBackButton), findsOneWidget, reason: '所有二级页都用同一个组件');
    expect(find.descendant(of: find.byType(SubPageBackButton), matching: find.byIcon(Symbols.arrow_back_rounded)), findsOneWidget);
    expect(find.descendant(of: find.byType(SubPageBackButton), matching: find.byType(PressScale)), findsOneWidget, reason: '按下也有统一的缩放反馈');
    final back = tester.getRect(find.byType(SubPageBackButton));
    expect(back.left, lessThan(80), reason: '返回键固定在左上角');
  });

  testWidgets('有上一级时点返回键回到上一页', (tester) async {
    final goRouter = router();
    await useApp(tester, goRouter);
    unawaited(goRouter.push<void>('/sub'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(SubPageBackButton));
    await tester.pumpAndSettle();
    expect(find.text('首页'), findsOneWidget);
    expect(find.text('二级内容'), findsNothing);
  });

  testWidgets('深链直达没有上一级时，返回键回首页而不是把用户卡住', (tester) async {
    final goRouter = router(initial: '/sub');
    await useApp(tester, goRouter);
    expect(find.text('二级内容'), findsOneWidget);
    await tester.tap(find.byType(SubPageBackButton));
    await tester.pumpAndSettle();
    expect(find.text('首页'), findsOneWidget);
  });
}
