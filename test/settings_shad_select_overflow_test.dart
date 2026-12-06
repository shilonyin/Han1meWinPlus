// 回归测试：设置行里的 shadcn/ui 下拉不能把整行撑爆。
//
// 背景：ShadSelect 的 maxWidth 默认是 double.infinity。
// 设置行是一个 Row，左侧「标题 + 副标题」用 Expanded，右侧是下拉。
// 下拉没有最大宽度时，它按内容的自然宽度无限撑开，整行横向溢出。
// 标题被挤出可视区域，右侧内容也看不见。
//
// 这条测试在窄视口里用生产页面同款的 SettingsCardList 渲染一行带超长选项的下拉。
// SettingsCardList 与 SettingsList 给行内控件的约束不同，所以要用前者。
// 断言：不产生任何布局溢出异常，标题仍在可视区域内。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/core/shad_tokens.dart';
import 'package:han1me_win_plus/src/features/settings/settings_card_list.dart';

const _longOptionLabel = '这是一个非常非常长的选项文字，用来确认下拉不会把整行撑爆';

/// [withTheme] 为 false 时不包设置页根节点的那层主题，
/// 模拟分类页被单独渲染的路径（窄窗口单栏、widget 测试）。
/// 下拉必须在这种路径上也不出问题。
Widget _host({required bool withTheme}) {
  final page = Scaffold(
    body: SettingsCardList(
      title: '推荐流筛选',
      children: [
        SettingsMenuItem<int>(
          title: '最短视频时长',
          subtitle: '低于这个时长的视频不出现在推荐流里',
          value: 30,
          // 故意放一个很长的选项，它的自然宽度远超行宽。
          options: const [0, 30, 999999],
          label: (v) => v == 999999 ? _longOptionLabel : '$v 秒',
          onSelected: (_) {},
        ),
      ],
    ),
  );
  return MaterialApp(
    theme: appTheme(null, AppThemeColor.purple.seedColor('62539F')),
    home: withTheme ? ShadTokens.merge(child: page) : page,
  );
}

void main() {
  Future<void> run(WidgetTester tester, Size size, {required bool withTheme}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_host(withTheme: withTheme));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull, reason: '设置行不应产生布局溢出');
    expect(find.text('最短视频时长'), findsOneWidget, reason: '标题应留在可视区域内');
  }

  testWidgets('窄窗口里下拉收在行内，不横向溢出', (tester) async {
    // 560 逻辑像素：比设置页分栏的最小宽度还窄，是行宽最紧的情况。
    await run(tester, const Size(560, 800), withTheme: true);
  });

  testWidgets('宽窗口里下拉同样不溢出', (tester) async {
    // 1304 逻辑像素：布局页的测试里溢出正是在这个行宽上出现的。
    await run(tester, const Size(1304, 800), withTheme: true);
  });

  testWidgets('分类页被单独渲染、外层没有 shadcn 主题时也不溢出', (tester) async {
    await run(tester, const Size(1304, 800), withTheme: false);
  });
}
