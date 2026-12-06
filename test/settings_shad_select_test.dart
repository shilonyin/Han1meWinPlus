// 回归测试：设置页的 shadcn/ui 下拉必须能正常渲染并展开。
//
// 背景：第一次接入时用 `ShadTheme.merge` 注入主题。
// merge 的实现第一步就是 `ShadTheme.of(context)`，本应用没有 ShadApp，上层没有那层主题。
// 打开设置页直接抛「ShadTheme.of() called with a context that does not contain a ShadTheme」。
// 整个页面只剩一片页面底色。
//
// 这条测试渲染真实的 SettingsMenuItem 并真的点开下拉。
// 它既确认主题注入没问题，也确认下拉的弹出层能拿到主题。
// 弹出层走应用 Overlay，不在设置页子树里。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/core/shad_tokens.dart';
import 'package:han1me_win_plus/src/features/settings/settings_card_list.dart';

void main() {
  testWidgets('设置页的下拉能渲染并展开选项', (tester) async {
    int? picked;
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(null, AppThemeColor.purple.seedColor('62539F')),
        home: ShadTokens.merge(
          child: Scaffold(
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
      ),
    );
    await tester.pumpAndSettle();

    // 页面渲染出来了（之前的故障是整页空白）。
    expect(find.text('默认倍速'), findsOneWidget);
    expect(find.text('默认倍速'), findsOneWidget);
    expect(find.text('1 秒'), findsOneWidget, reason: '框里显示当前值');

    // 真的点开下拉：弹出层走应用 Overlay，要能拿到主题。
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
}
