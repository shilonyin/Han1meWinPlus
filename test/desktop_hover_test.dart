import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/app_motion.dart';
import 'package:han1me_win_plus/src/features/shared/ink_action.dart';
import 'package:han1me_win_plus/src/features/shared/press_scale.dart';
import 'package:material_symbols_icons/symbols.dart';

Widget _host(
  Widget child, {
  Brightness brightness = Brightness.light,
  bool reduce = false,
}) => MaterialApp(
  theme: appTheme(null, Colors.teal, brightness: brightness),
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: reduce),
    child: Center(child: Material(child: child)),
  ),
);

Future<TestGesture> _mouse(WidgetTester tester) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer();
  addTearDown(mouse.removePointer);
  return mouse;
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('文字操作悬停只在内容下方划线，移出恢复原样 ${brightness.name}', (tester) async {
      final key = GlobalKey();
      await tester.pumpWidget(
        _host(
          RepaintBoundary(
            key: key,
            child: TextButton(onPressed: () {}, child: const Text('More')),
          ),
          brightness: brightness,
        ),
      );
      await tester.pumpAndSettle();
      final label = tester.getRect(find.text('More'));
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      Future<int> sample(Offset point) async {
        final local = boundary.globalToLocal(point);
        return (await tester.runAsync(() async {
          final image = await boundary.toImage();
          final bytes = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          final pixel = bytes.getUint32(
            (local.dy.floor() * image.width + local.dx.floor()) * 4,
          );
          image.dispose();
          return pixel;
        }))!;
      }

      final line = label.bottomCenter + const Offset(0, 1);
      final inset = label.centerLeft - const Offset(4, 0);
      final base = await sample(inset);
      final idle = await sample(line);
      final mouse = await _mouse(tester);
      await mouse.moveTo(label.center);
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text('More')), label);
      expect(await sample(inset), base);
      expect(await sample(line), isNot(idle));
      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      expect(await sample(line), idle);
    });
  }

  testWidgets('快速扫过导航时前景从当前颜色回退，点击区域稳定，键盘可激活', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      _host(
        InkAction(
          color: Colors.black,
          hoverColor: Colors.teal,
          onTap: () => taps++,
          child: const Padding(
            padding: EdgeInsets.all(8),
            child: Text('Browse'),
          ),
        ),
      ),
    );
    final mouse = await _mouse(tester);
    final label = find.text('Browse');
    Color ink() =>
        tester.renderObject<RenderParagraph>(label).text.style!.color!;
    final initial = tester.getRect(label);
    await mouse.moveTo(initial.center);
    await tester.pump();
    await tester.pump(AppMotion.instant);
    final middle = ink();
    expect(middle, isNot(Colors.black));
    expect(middle, isNot(Colors.teal));
    await mouse.moveTo(Offset.zero);
    await tester.pump();
    expect(ink(), middle);
    await tester.pumpAndSettle();
    expect(ink(), Colors.black);
    expect(tester.getRect(label), initial);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(taps, 1);
  });

  testWidgets('图标悬停放大，禁用、右键与按住时禁用都不会留下缩放', (tester) async {
    Widget button(bool enabled) => _host(
      PressScale(
        child: IconButton(
          onPressed: enabled ? () {} : null,
          icon: const Icon(Symbols.download_rounded),
        ),
      ),
    );
    await tester.pumpWidget(button(true));
    final mouse = await _mouse(tester);
    final center = tester.getCenter(find.byType(IconButton));
    final scale = find.descendant(
      of: find.byType(IconButton),
      matching: find.byType(AnimatedScale),
    );
    double press() => tester
        .widget<Transform>(
          find
              .descendant(
                of: find.byType(PressScale),
                matching: find.byType(Transform),
              )
              .first,
        )
        .transform
        .entry(0, 0);
    await mouse.moveTo(center);
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedScale>(scale).scale, greaterThan(1));
    final right = await tester.startGesture(
      center,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    expect(press(), 1);
    await right.up();
    await mouse.down(center);
    await tester.pumpAndSettle();
    expect(press(), lessThan(1));
    await tester.pumpWidget(button(false));
    await tester.pumpAndSettle();
    expect(press(), 1);
    expect(tester.widget<AnimatedScale>(scale).scale, 1);
    await mouse.up();
    await mouse.down(center);
    await tester.pumpAndSettle();
    expect(press(), 1);
    await mouse.up();
  });

  testWidgets('掠过工具按钮不弹提示，停稳后只显示当前按钮的说明', (tester) async {
    await tester.pumpWidget(
      _host(
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Previous',
              onPressed: () {},
              icon: const Icon(Symbols.chevron_left_rounded),
            ),
            IconButton(
              tooltip: 'Next',
              onPressed: () {},
              icon: const Icon(Symbols.chevron_right_rounded),
            ),
          ],
        ),
      ),
    );
    final mouse = await _mouse(tester);
    await mouse.moveTo(tester.getCenter(find.byType(IconButton).first));
    await tester.pump(AppMotion.brief);
    expect(find.text('Previous'), findsNothing);
    await mouse.moveTo(tester.getCenter(find.byType(IconButton).last));
    await tester.pump(AppMotion.tooltipDelay);
    await tester.pumpAndSettle();
    expect(find.text('Previous'), findsNothing);
    expect(find.text('Next'), findsOneWidget);
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(find.text('Next'), findsNothing);
  });

  testWidgets('悬停只改变页签前景，点击后再切换选中项', (tester) async {
    await tester.pumpWidget(
      _host(
        const DefaultTabController(
          length: 2,
          child: TabBar(
            labelColor: Colors.black,
            unselectedLabelColor: Colors.grey,
            tabs: [
              InkTab(text: 'A'),
              InkTab(text: 'B'),
            ],
          ),
        ),
      ),
    );
    final label = find.text('B');
    final context = tester.element(label);
    final controller = DefaultTabController.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    final mouse = await _mouse(tester);
    await mouse.moveTo(tester.getCenter(label));
    await tester.pumpAndSettle();
    expect(controller.index, 0);
    expect(
      tester.renderObject<RenderParagraph>(label).text.style!.color,
      accent,
    );
    await tester.tap(label);
    await tester.pumpAndSettle();
    expect(controller.index, 1);
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(
      tester.renderObject<RenderParagraph>(label).text.style!.color,
      Colors.black,
    );
  });

  testWidgets('减少动画时直接显示悬停色，Hero 操作不位移', (tester) async {
    await tester.pumpWidget(
      _host(
        InkAction(
          color: Colors.black,
          hoverColor: Colors.teal,
          lift: true,
          onTap: () {},
          child: const Text('Play'),
        ),
        reduce: true,
      ),
    );
    final label = find.text('Play');
    final center = tester.getCenter(label);
    final mouse = await _mouse(tester);
    await mouse.moveTo(center);
    await tester.pump();
    expect(
      tester.renderObject<RenderParagraph>(label).text.style!.color,
      Colors.teal,
    );
    expect(tester.getCenter(label), center);
  });
}
