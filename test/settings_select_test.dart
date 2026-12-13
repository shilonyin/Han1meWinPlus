// 回归测试：设置页的下拉必须能正常渲染、展开并选中。
//
// 背景：这里原来是 `shadcn_ui` 的 `ShadSelect`，第一次接入时用 `ShadTheme.merge`
// 注入主题，而 merge 要求上层已有 ShadTheme —— 本应用没有 `ShadApp`，打开设置页
// 直接抛「ShadTheme.of() called with a context that does not contain a ShadTheme」，
// 整个页面只剩一片页面底色。
//
// 换成自写的 [SettingsSelect] 之后没有那层主题依赖了，但两件事还得成立：
// 页面能渲染出来、弹出层能正常展开并回调。这条测试渲染真实的 `SettingsMenuItem`
// 并真的点开下拉。弹出层走应用 Overlay，不在设置行子树里。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/features/settings/settings_card_list.dart';

void main() {
  testWidgets('设置页的下拉能渲染并展开选项', (tester) async {
    int? picked;
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(null, AppThemeColor.purple.seedColor('62539F')),
        home: Scaffold(
          body: SettingsMenuItem<int>(
            title: '默认倍速',
            subtitle: '打开视频时的播放速度',
            value: 1,
            options: const [1, 2, 4],
            label: (v) => '$v 秒',
            onSelected: (v) => picked = v,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 页面渲染出来了（之前的故障是整页空白）。
    expect(find.text('默认倍速'), findsOneWidget);
    expect(find.text('1 秒'), findsOneWidget, reason: '框里显示当前值');

    // 真的点开下拉：弹出层走应用 Overlay。
    await tester.tap(find.text('1 秒'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '展开下拉时不应抛异常');
    expect(find.text('2 秒'), findsOneWidget, reason: '选项应展开');
    expect(find.text('4 秒'), findsOneWidget);

    // 选一项，回调收到值。
    await tester.tap(find.text('4 秒'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(picked, 4);
  });

  testWidgets('下拉的框高度装得进设置行（行高 42、内容高 36）', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(null, AppThemeColor.purple.seedColor('62539F')),
        home: Scaffold(
          body: SettingsMenuItem<int>(
            title: '默认倍速',
            value: 1,
            options: const [1, 2, 4],
            label: (v) => '$v 秒',
            onSelected: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final row = tester.getRect(find.byType(SettingsMenuItem<int>));
    final box = tester.getRect(find.text('1 秒'));
    expect(
      box.height,
      lessThanOrEqualTo(42),
      reason: '框比行高还高会把每一行撑起来；之前 Material 的 DropdownMenu '
          '实测 56 高，装不进 42 的行',
    );
    expect(
      box.top,
      greaterThanOrEqualTo(row.top),
      reason: '框不能顶出行外',
    );
    expect(
      box.bottom,
      lessThanOrEqualTo(row.bottom + .5),
      reason: '框不能溢出行的下沿',
    );
  });
}
