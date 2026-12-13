// 回归测试：主窗口右上角的三个窗口按钮，与顶部导航栏等高、贴着窗口最上沿。
//
// 这一排按钮前后改过四轮，这里守住最终的定稿：
//   · 第一轮：按钮在 64 高的带子里垂直居中，顶边离窗口顶部有 12px，用户要求贴顶。
//   · 第二轮：为了贴顶把 40 高的按钮撑到了 64，悬停高亮块被拉成竖长方形。
//   · 第三轮：按钮回到 46×40 贴顶，导航内容贴顶与它对齐，结果整行挤在窗口顶边。
//   · 第四轮（上一版定稿）：导航栏 48 高，窗口按钮 46×48，高亮铺满整块按钮。
//   · 定稿：导航栏加高到 64（与参考实现一致）；悬停高亮从铺满整块的矩形改成
//     图标后面的 32px 圆 —— 按钮本身仍是 46×64 的点击区域，只是高亮不再铺满。
//
// 这里守住：按钮 46×64 贴顶；图标在各自按钮里居中、大小不变；悬停高亮是居中的
// 32px 圆、不随按钮变大；不同窗口宽度与窄屏形态下都不变形。
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/core/window_chrome.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';
import 'package:han1me_win_plus/src/features/window/app_title_bar.dart';

/// 固定返回一份设置的替身：不读盘、不碰网络；关闭系统标题栏，走应用自己的窗口按钮。
class _StubSettings extends SettingsController {
  @override
  Future<AppSettings> build() async => const AppSettings(useSystemTitleBar: false);
}

/// 复刻主窗口的结构：窗口框架挂在 MaterialApp.builder 里（Navigator 之外）。
Widget _host() => ProviderScope(
  overrides: [settingsProvider.overrideWith(_StubSettings.new)],
  child: MaterialApp(
    locale: const Locale('zh'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    builder: (context, child) =>
        AppWindowFrame(child: child ?? const SizedBox()),
    home: const Scaffold(body: SizedBox.expand()),
  ),
);

/// 单个窗口按钮的尺寸：宽 46（与系统窗口按钮一致），高 64（与顶部导航栏等高）。
const _buttonSize = Size(46, 64);

/// 悬停/焦点高亮圆的直径：比图标大一圈，不随按钮高度变。
const _highlightSize = 32.0;

/// 三个按钮从左到右的图标与图标尺寸。
const _icons = <(IconData, double)>[
  (Symbols.remove_rounded, 18),
  (Symbols.crop_square_rounded, 15),
  (Symbols.close_rounded, 18),
];

Future<void> _useViewport(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<Rect> _pumpButtons(WidgetTester tester, Size size) async {
  await _useViewport(tester, size);
  await tester.pumpWidget(_host());
  await tester.pump();
  return tester.getRect(find.byType(WindowTitleControls));
}

/// 图标实际绘制出来的那一块（外层布局盒会填满按钮，量不出拉伸）。
Finder _glyphOf(IconData icon) =>
    find.descendant(of: find.byIcon(icon), matching: find.byType(RichText));

void main() {
  setUp(() {
    WindowChrome.visible.value = true;
    WindowChrome.windowButtonsVisible.value = true;
    WindowChrome.pipMode.value = false;
  });

  testWidgets('窗口按钮与顶部导航栏等高：46×64，顶边贴齐窗口最上沿', (tester) async {
    final rect = await _pumpButtons(tester, const Size(1200, 800));
    expect(
      rect.top,
      0,
      reason: '「页面顶部」指窗口客户区的最上沿（y = 0），按钮顶边要与它精确对齐',
    );
    expect(
      rect.size,
      Size(_buttonSize.width * 3, _buttonSize.height),
      reason: '宽 46、高 48：与导航栏等高，形状和系统窗口按钮一致',
    );
    expect(rect.right, 1200, reason: '贴右不变');
    expect(tester.takeException(), isNull);
  });

  testWidgets('图标在各自按钮里居中，绘制尺寸与单独摆放时一致（没有被拉伸）', (
    tester,
  ) async {
    for (var i = 0; i < _icons.length; i++) {
      final (icon, iconSize) = _icons[i];
      // 参照：同一个图标单独放在不受约束的地方。
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(child: Icon(icon, size: iconSize)),
        ),
      );
      await tester.pump();
      final standalone = tester.getSize(_glyphOf(icon));

      final rect = await _pumpButtons(tester, const Size(1200, 800));
      final button = Rect.fromLTWH(
        rect.left + _buttonSize.width * i,
        rect.top,
        _buttonSize.width,
        _buttonSize.height,
      );
      expect(
        tester.getCenter(find.byIcon(icon)),
        button.center,
        reason: '第 $i 个按钮（$icon）的图标要落在按钮正中',
      );
      expect(
        tester.getSize(_glyphOf(icon)),
        standalone,
        reason: '第 $i 个按钮（$icon）的图标绘制尺寸不该变',
      );
    }
  });

  testWidgets('悬停高亮是居中的 32px 圆，不随按钮变大', (tester) async {
    await _pumpButtons(tester, const Size(1200, 800));
    final closeIcon = find.byIcon(Symbols.close_rounded);
    // 高亮块就是包着图标的那个圆（AnimatedContainer）。
    final highlight = find.ancestor(
      of: closeIcon,
      matching: find.byType(AnimatedContainer),
    ).first;
    final before = tester.getRect(highlight);

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await tester.pump();
    await gesture.moveTo(tester.getCenter(closeIcon));
    await tester.pump(const Duration(milliseconds: 100));

    final after = tester.getRect(highlight);
    expect(
      after,
      before,
      reason: '悬停只换颜色：高亮圆的尺寸和位置都不该变',
    );
    expect(
      after.size,
      const Size.square(_highlightSize),
      reason: '高亮圆固定 32px，不跟着按钮高度长',
    );
    expect(
      after.center,
      tester.getCenter(closeIcon),
      reason: '高亮圆以图标为中心',
    );
    expect(tester.takeException(), isNull);
  });

  for (final width in [1000.0, 1600.0, 2560.0]) {
    testWidgets('窗口宽 ${width.toStringAsFixed(0)}：按钮不变形，贴右贴顶', (
      tester,
    ) async {
      final rect = await _pumpButtons(tester, Size(width, 900));
      expect(
        rect,
        Rect.fromLTWH(
          width - _buttonSize.width * 3,
          0,
          _buttonSize.width * 3,
          _buttonSize.height,
        ),
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final size in [const Size(520, 800), const Size(360, 240)]) {
    testWidgets('窄屏 $size：同样贴顶，尺寸不变', (tester) async {
      final rect = await _pumpButtons(tester, size);
      expect(
        rect,
        Rect.fromLTWH(
          size.width - _buttonSize.width * 3,
          0,
          _buttonSize.width * 3,
          _buttonSize.height,
        ),
        reason: '窄屏下搜索页、视频页仍会自己叠一条顶部导航栏，按钮要同样贴顶才和它对齐',
      );
      expect(tester.takeException(), isNull);
    });
  }
}
