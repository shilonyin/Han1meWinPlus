// 回归测试：设置卡片列表的「被包一层就降级成裸行」问题。
//
// 背景（用户报的现象）：网络设置页里「投屏接收端」那一行没有卡片背景，
// 和上面「常规」分组里的条目明显不统一。
//
// 根因：SettingsCardList 原来按**运行时类型**分派 children ——
//     children.whereType<SettingsCardItem>()  → 进 SettingsSection（有玻璃卡片）
//     其余（包括被包装的）                     → 只套一层 Padding，没有卡片
// 投屏那一项为了监听 CastReceiver.instance.running，被 ValueListenableBuilder
// 包了一层，运行时类型不再等于 SettingsCardItem，于是整张卡片皮肤丢失。
// 热键页按键捕获态用 Focus 包 SettingsCardItem，是同一个坑。
//
// 现在 SettingsCardList 不再按类型分派，全部交给 SettingsSection.tiles。
// 下面这些断言就是钉住这一点：**被包装过的条目必须和裸条目一样留在分组作用域内**。
//
// 改平铺后分组不再有 GlassPanel 白卡，但 `GlassPanelScope` 还在 —— 次要文字的
// 对比度兜底靠它。所以检测手段从「在 GlassPanel 里」换成「在 GlassPanelScope 里」，
// 「包装不降级」这个语义不变。变异验证过：把生产代码改回 whereType 分派，本文件会红。
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/features/settings/settings_card_list.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controls.dart';
import 'package:han1me_win_plus/src/features/shared/glass/glass_panel.dart';

Widget _host(Widget child) => ProviderScope(
  child: MaterialApp(
    theme: appTheme(null, AppThemeColor.purple.seedColor('62539F')),
    home: Scaffold(body: child),
  ),
);

/// 该 widget 是否落在分组作用域（GlassPanelScope）里 —— 分组皮肤的唯一可靠标志。
bool _inCard(WidgetTester tester, Finder finder) => find
    .ancestor(of: finder, matching: find.byType(GlassPanelScope))
    .evaluate()
    .isNotEmpty;

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('开关行悬停和按压不染底，导航行保留反馈（${brightness.name}）', (tester) async {
      final key = GlobalKey();
      await tester.pumpWidget(MaterialApp(
        theme: appTheme(null, AppThemeColor.rose.seedColor(''), brightness: brightness),
        home: Scaffold(
          body: RepaintBoundary(
            key: key,
            child: SettingsCardList(children: [
              SettingsCardItem(title: 'AMOLED', trailing: Switch(value: true, onChanged: (_) {})),
              SettingsCardItem(title: 'DoH', trailing: Switch(value: false, onChanged: (_) {}), onTap: () {}),
              SettingsCardItem(title: '窗口背景材质', onTap: () {}),
            ]),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      addTearDown(mouse.removePointer);
      final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      Future<int?> pixelAt(Offset position) async {
        final point = boundary.globalToLocal(position);
        return tester.runAsync(() async {
          final image = await boundary.toImage();
          final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          final pixel = bytes.getUint32((point.dy.round() * image.width + point.dx.round()) * 4);
          image.dispose();
          return pixel;
        });
      }

      Offset middleOf(String label) => Offset(tester.getCenter(find.byKey(key)).dx, tester.getCenter(find.text(label)).dy);
      Future<int?> background(String label) => pixelAt(middleOf(label));

      final idle = await background('AMOLED');
      final edge = tester.getRect(find.byType(SettingsSwitch).first).centerLeft - const Offset(1, 0);
      final beforeFocus = await pixelAt(edge);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(await background('AMOLED'), idle);
      expect(await pixelAt(edge), isNot(beforeFocus), reason: '键盘焦点应在开关旁可见');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(await pixelAt(edge), beforeFocus);

      for (final (index, label) in ['AMOLED', 'DoH'].indexed) {
        final base = await background(label);
        final center = tester.getCenter(find.text(label));
        final middle = middleOf(label);
        for (final point in [center, middle, tester.getCenter(find.byType(SettingsSwitch).at(index))]) {
          await mouse.moveTo(point);
          await tester.pumpAndSettle();
          expect(await background(label), base, reason: '悬停在 $label 的 $point');
        }
        await mouse.down(middle);
        await tester.pumpAndSettle();
        expect(await background(label), base, reason: '按下 $label');
        await mouse.up();
        await tester.pumpAndSettle();
      }
      const navigation = '窗口背景材质';
      final base = await background(navigation);
      await mouse.moveTo(tester.getCenter(find.text(navigation)));
      await tester.pumpAndSettle();
      expect(await background(navigation), isNot(base));
    });
  }

  testWidgets('裸条目与包装条目都渲染成卡片', (tester) async {
    final running = ValueNotifier(false);
    await tester.pumpWidget(
      _host(
        SettingsCardList(
          title: '网络',
          children: [
            const SettingsCardItem(title: '裸条目'),
            ValueListenableBuilder<bool>(
              valueListenable: running,
              builder: (context, value, _) => SettingsCardItem(title: '包装条目 $value'),
            ),
            Focus(child: const SettingsCardItem(title: 'Focus 包装条目')),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 基线：这条在修复前也是绿的，用来证明检测手段本身有效。
    expect(_inCard(tester, find.text('裸条目')), isTrue, reason: '裸条目本来就该在卡片里');
    // 下面两条修复前为假 —— 它们才是本次回归的靶子。
    expect(_inCard(tester, find.text('包装条目 false')), isTrue, reason: 'ValueListenableBuilder 包住后不能丢卡片');
    expect(_inCard(tester, find.text('Focus 包装条目')), isTrue, reason: 'Focus 包住后不能丢卡片');
  });

  testWidgets('包装条目的监听值变化后，卡片仍在且文案跟着更新', (tester) async {
    final running = ValueNotifier(false);
    await tester.pumpWidget(
      _host(
        SettingsCardList(
          children: [
            ValueListenableBuilder<bool>(
              valueListenable: running,
              builder: (context, value, _) => SettingsCardItem(
                title: '投屏接收端',
                subtitle: value ? '已在局域网广播' : '未广播',
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('未广播'), findsOneWidget);
    expect(_inCard(tester, find.text('投屏接收端')), isTrue);

    running.value = true;
    await tester.pumpAndSettle();

    expect(find.text('已在局域网广播'), findsOneWidget);
    expect(find.text('未广播'), findsNothing);
    expect(_inCard(tester, find.text('投屏接收端')), isTrue, reason: '重建后不能掉出卡片');
  });

  testWidgets('整组共用一张卡片，条目顺序与传入一致', (tester) async {
    await tester.pumpWidget(
      _host(
        SettingsCardList(
          children: const [
            SettingsCardItem(title: '第一'),
            SettingsCardItem(title: '第二'),
            SettingsCardItem(title: '第三'),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 平铺后整组共用一个 GlassPanelScope（不再逐条拆作用域）。
    expect(
      find.byType(GlassPanelScope),
      findsOneWidget,
      reason: '整组共用一个分组作用域，不再逐条拆开',
    );
    final tops = ['第一', '第二', '第三'].map((t) => tester.getTopLeft(find.text(t)).dy).toList();
    expect(tops[0] < tops[1] && tops[1] < tops[2], isTrue, reason: '顺序不能被重排');
    for (final label in ['第一', '第二', '第三']) {
      expect(_inCard(tester, find.text(label)), isTrue, reason: '$label 必须留在分组作用域内');
    }
  });

  testWidgets('分组标题与空列表', (tester) async {
    await tester.pumpWidget(
      _host(
        SettingsCardList(
          title: '网络',
          children: const [SettingsCardItem(title: '站点')],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('网络'), findsOneWidget, reason: '分组标题要渲染');

    // 空列表不该崩，也不该留下一个空的卡片。
    await tester.pumpWidget(_host(const SettingsCardList(children: [])));
    await tester.pumpAndSettle();
    expect(find.byType(GlassPanel), findsNothing);
  });
}
