// 回归：首页首屏骨架在加载期间出现，数据到了之后换成真实内容。
//
// 首屏实测 2.5 秒（`[home] first paint: 2507ms`），其中网络占 2475ms。
// 原来这期间是一片空白加居中转圈；骨架把即将出现的布局先画出来。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/features/explore/home_skeleton.dart';

Widget _app(Widget child, {Size size = const Size(1600, 900)}) => MediaQuery(
  data: MediaQueryData(size: size, devicePixelRatio: 1),
  child: MaterialApp(
    theme: appTheme(null, const Color(0xffb3265a), brightness: Brightness.dark),
    home: Scaffold(body: SingleChildScrollView(child: child)),
  ),
);

void main() {
  testWidgets('骨架在四种窗口宽度下都不溢出', (tester) async {
    for (final size in const [
      Size(520, 900),
      Size(900, 900),
      Size(1440, 900),
      Size(2560, 1440),
    ]) {
      await tester.pumpWidget(_app(const HomeSkeleton(), size: size));
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.takeException(), isNull, reason: '${size.width} 宽下不该有布局异常');
    }
  });

  testWidgets('骨架是淡入终态而不是循环呼吸（pumpAndSettle 能静止）', (tester) async {
    // 循环动画会让 pumpAndSettle 永远等不到静止 —— 这正是不能做呼吸的原因。
    await tester.pumpWidget(_app(const HomeSkeleton()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('画的是 Hero + 两个 rail：占位块数量对得上', (tester) async {
    await tester.pumpWidget(_app(const HomeSkeleton()));
    await tester.pumpAndSettle();
    // 1600 宽下每行 4 张：Hero 1 块 + 两个 rail 各（标题 1 + 卡片 4）= 11。
    final blocks = find.descendant(
      of: find.byType(HomeSkeleton),
      matching: find.byType(Container),
    );
    expect(blocks, findsNWidgets(11));
  });

  testWidgets('窄窗口每行只画 2 张，不硬塞 4 张（固定 4 张会溢出 308px）', (tester) async {
    await tester.pumpWidget(_app(const HomeSkeleton(), size: const Size(520, 900)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // Hero 1 + 两个 rail 各（标题 1 + 卡片 2）= 7。
    final blocks = find.descendant(
      of: find.byType(HomeSkeleton),
      matching: find.byType(Container),
    );
    expect(blocks, findsNWidgets(7));
  });

}
