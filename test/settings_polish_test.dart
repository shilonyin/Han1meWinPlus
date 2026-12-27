import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/features/settings/storage_settings_page.dart';
import 'package:han1me_win_plus/src/features/shared/staggered_entrance.dart';
import 'package:han1me_win_plus/src/features/settings/option_settings_dialog.dart';
import 'package:han1me_win_plus/src/features/settings/settings_card_list.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controls.dart';
import 'package:han1me_win_plus/src/features/settings/settings_landscape.dart';
import 'package:han1me_win_plus/src/features/settings/settings_page.dart';
import 'package:han1me_win_plus/src/features/settings/settings_pane_scope.dart';
import 'package:han1me_win_plus/src/features/settings/settings_select.dart';
import 'package:han1me_win_plus/src/features/settings/theme_settings_page.dart';
import 'package:han1me_win_plus/src/features/settings/layout_settings_page.dart';
import 'package:han1me_win_plus/src/features/shared/app_toast.dart';
import 'package:han1me_win_plus/src/features/shared/hero_glass_search_field.dart';
import 'package:han1me_win_plus/src/features/shared/fade_slide_in.dart';
import 'package:material_symbols_icons/symbols.dart';

class _TestController extends SettingsController {
  AppSettings settings = const AppSettings();

  @override
  Future<AppSettings> build() async => settings;

  @override
  Future<void> saveChanges(
    AppSettings Function(AppSettings current) transform,
  ) async {
    settings = transform(settings);
    state = AsyncData(settings);
  }
}

Future<_TestController> _show(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
  double scale = 1,
  String pane = 'theme',
  Brightness brightness = Brightness.dark,
  bool standalone = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final controller = _TestController();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [settingsProvider.overrideWith(() => controller)],
      child: MaterialApp(
        theme: appTheme(null, const Color(0xFFFB7299), brightness: brightness),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: standalone
            ? const ThemeSettingsPage()
            : SettingsPage(initialPane: pane),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  test('超宽窗口的设置内容使用表格型宽度上限', () {
    expect(settingsContentWidth(2560), 2200);
  });

  test('下载空间只统计下载器目录内的文件，忽略同级目录和嵌套资料', () async {
    final root = await Directory.systemTemp.createTemp('settings-usage-');
    addTearDown(() => root.delete(recursive: true));
    final video = await Directory('${root.path}/123').create();
    final docs = await Directory('${root.path}/docs').create();
    await File('${docs.path}/note.txt').writeAsString('ignored');
    expect(await settingsDownloadBytes(root), 0);
    await File('${video.path}/detail.json').writeAsString('{}');
    await File('${video.path}/video_720.mp4.part').writeAsBytes([1, 2, 3]);
    await File(
      '${video.path}/nested/file',
    ).create(recursive: true).then((f) => f.writeAsString('ignored'));
    expect(await settingsDownloadBytes(root), 5);
  });

  testWidgets('侧栏上下键切换分类，首项边界不越界', (tester) async {
    await _show(tester);
    await tester.tap(find.byIcon(Symbols.palette_rounded).first);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(find.byType(ThemeSettingsPage), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.byType(LayoutSettingsPage), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(find.byType(ThemeSettingsPage), findsOneWidget);
  });

  testWidgets('较矮的窗口能用方向键滚到侧栏末项并返回', (tester) async {
    await _show(tester, size: const Size(880, 540));
    await tester.tap(find.byIcon(Symbols.palette_rounded).first);
    await tester.pumpAndSettle();
    for (var i = 0; i < 11; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(FocusManager.instance.primaryFocus?.debugLabel, '/settings/about');
    expect(
      tester.getBottomLeft(find.byIcon(Symbols.info_rounded).first).dy,
      lessThanOrEqualTo(540),
    );
    for (var i = 0; i < 11; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
    }
    expect(find.byType(ThemeSettingsPage), findsOneWidget);
    expect(
      tester.getTopLeft(find.byIcon(Symbols.palette_rounded).first).dy,
      greaterThanOrEqualTo(0),
    );
  });

  testWidgets('连续提示替换旧提示，减少动画下自动消失', (tester) async {
    await _show(tester);
    final context = tester.element(find.byType(ThemeSettingsPage));
    showAppToast(context, 'A1');
    await tester.pump();
    showAppToast(context, 'A2');
    showAppToast(context, 'A3');
    await tester.pumpAndSettle();
    expect(find.text('A1'), findsNothing);
    expect(find.text('A2'), findsNothing);
    expect(find.text('A3'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('A3'), findsNothing);
  });

  testWidgets('清空搜索后保留键盘焦点并可直接继续输入', (tester) async {
    final controller = TextEditingController(text: 'rain');
    final focus = FocusNode();
    addTearDown(focus.dispose);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HeroGlassSearchField(
            controller: controller,
            focusNode: focus,
            hintText: 'Search',
            onSubmitted: (_) {},
            onClear: controller.clear,
          ),
        ),
      ),
    );
    await tester.tap(find.byIcon(Symbols.close_rounded));
    await tester.pumpAndSettle();
    expect(controller.text, isEmpty);
    expect(focus.hasFocus, isTrue);
    await tester.enterText(find.byType(TextField), 'summer');
    expect(controller.text, 'summer');
  });

  testWidgets('切换减少动画后已等待的内容立刻可见', (tester) async {
    Widget show(bool disabled) => MediaQuery(
      data: MediaQueryData(disableAnimations: disabled),
      child: const FadeSlideIn(order: 4, child: SizedBox.square(dimension: 20)),
    );
    await tester.pumpWidget(show(false));
    await tester.pumpWidget(show(true));
    expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 1);
    await tester.pumpWidget(show(false));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 1);
  });

  testWidgets('减少动画会跳过分组入场等待，切换后也不重复播放', (tester) async {
    Widget item(bool off) => MediaQuery(
      data: MediaQueryData(disableAnimations: off),
      child: const StaggeredEntrance(
        index: 4,
        child: SizedBox.square(dimension: 20),
      ),
    );
    await tester.pumpWidget(item(false));
    expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 0);
    await tester.pumpWidget(item(true));
    expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 1);
    await tester.pumpWidget(item(false));
    await tester.pump(const Duration(milliseconds: 420));
    expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 1);
  });

  testWidgets('从网络设置打开 DoH 表单，取消时丢弃开关改动', (tester) async {
    final controller = await _show(
      tester,
      pane: 'network',
      size: const Size(1280, 900),
    );
    final initial = controller.settings.useDoh;
    final entry = find.text('DNS over HTTPS');
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.text('DNS over HTTPS Settings'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Use DNS over HTTPS'));
    await tester.pumpAndSettle();
    final toggle = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(SettingsSwitch),
    );
    expect(tester.widget<SettingsSwitch>(toggle).value, !initial);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(controller.settings.useDoh, initial);
    expect(tester.takeException(), isNull);
  });

  testWidgets('代理模式下 TLS ECH 行显示真实的未生效原因', (tester) async {
    final controller = await _show(
      tester,
      pane: 'network',
      size: const Size(1280, 900),
    );
    await controller.saveChanges(
      (current) => current.copyWith(proxyMode: 'system', useEch: true),
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining('A proxy is active, so TLS ECH and the fallback image CDN are inactive'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('桌面紧凑模式下短选项的弹出菜单与入口等宽', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(visualDensity: VisualDensity.compact),
        home: Scaffold(
          body: Center(
            child: SettingsSelect<int>(
              value: 1,
              options: const [1, 2, 3],
              label: (value) => value.toString(),
              onSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    final anchor = tester.getRect(find.byType(SettingsSelect<int>));
    await tester.tap(find.text('1'));
    await tester.pumpAndSettle();
    final option = tester.getRect(find.byType(MenuItemButton).first);
    expect(option.left - anchor.left, closeTo(4, .5));
    expect(anchor.right - option.right, closeTo(4, .5));
  });

  testWidgets('弹层点选后保存才回传新值', (tester) async {
    await _show(tester);
    final result = showOptionSettingsDialog<int>(
      context: tester.element(find.byType(ThemeSettingsPage)),
      title: 'Options',
      current: 1,
      options: [1, 2],
      label: (v) => 'Choice $v',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choice 2'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(await result, 2);
  });

  for (final brightness in Brightness.values) {
    testWidgets('配色示意在 ${brightness.name} 下与选中色样和色值一致', (tester) async {
      final controller = await _show(
        tester,
        brightness: brightness,
        size: brightness == Brightness.dark ? const Size(600, 920) : const Size(1280, 800),
        standalone: brightness == Brightness.dark,
      );
      final summary = find.byType(ThemeSelectionSummary);
      void expectPreview(String label, Color color) {
        final hex = color.toARGB32().toRadixString(16).substring(2).toUpperCase();
        expect(find.descendant(of: summary, matching: find.text(label)), findsOneWidget);
        expect(find.descendant(of: summary, matching: find.text('#$hex')), findsOneWidget);
        final dot = tester.widget<DecoratedBox>(
          find.descendant(of: summary, matching: find.byType(DecoratedBox)),
        );
        final decoration = dot.decoration as BoxDecoration;
        expect(decoration.color, color);
        expect(decoration.shape, BoxShape.circle);
        if (color == Colors.white) expect(decoration.border, isNotNull);
      }

      expectPreview('White', Colors.white);
      await tester.tap(find.byTooltip('Blue'));
      await tester.pumpAndSettle();
      expectPreview('Blue', const Color(0xff2563b3));
      await controller.saveChanges((value) => value.copyWith(
        themeColor: AppThemeColor.custom,
        customThemeColor: '001A2B',
      ));
      await tester.pumpAndSettle();
      expectPreview('Custom', const Color(0xff001a2b));
      await controller.saveChanges((value) => value.copyWith(useMonetColors: true));
      await tester.pumpAndSettle();
      expectPreview('Dynamic colour', Theme.of(tester.element(summary)).colorScheme.primary);
    });
  }

  testWidgets('点选配色和显示模式直接生效，能重新选回默认白色', (tester) async {
    final controller = await _show(tester);
    expect(find.byType(SettingsLandscape), findsOneWidget);
    expect(find.text('White'), findsOneWidget);
    await tester.tap(find.byTooltip('Blue'));
    await tester.pumpAndSettle();
    expect(controller.settings.themeColor, AppThemeColor.blue);
    expect(find.text('Blue'), findsOneWidget);
    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();
    expect(controller.settings.themeMode, AppThemeMode.light);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tap(find.byTooltip('White'));
    await tester.pumpAndSettle();
    expect(controller.settings.themeColor, AppThemeColor.white);
    expect(find.text('White'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final pane in [
    'theme',
    'layout',
    'playback',
    'language',
    'previews',
    'hotkeys',
    'network',
    'webdav',
    'comments',
    'storage',
    'about',
    'logs',
  ]) {
    testWidgets('窄分栏与两倍字号下 $pane 不溢出', (tester) async {
      await _show(
        tester,
        pane: pane,
        scale: 2,
        size: const Size(780, 1200),
        brightness: Brightness.light,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('独立主题页的色板随可用空间换行，末项仍能点选', (tester) async {
    final controller = await _show(
      tester,
      size: const Size(420, 1000),
      scale: 1.4,
      standalone: true,
    );
    final first = tester.getRect(find.byTooltip('White'));
    final last = tester.getRect(find.byTooltip('Purple'));
    expect(last.top, greaterThan(first.top));
    expect(last.right, lessThanOrEqualTo(420));
    await tester.tap(find.byTooltip('Purple'));
    await tester.pumpAndSettle();
    expect(controller.settings.themeColor, AppThemeColor.purple);
    expect(tester.takeException(), isNull);
  });

  testWidgets('独立详情和开关分别响应，普通开关仍支持点整行和键盘操作', (tester) async {
    var opened = 0;
    var changes = 0;
    var normal = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsCardList(
            children: [
              SettingsCardItem(
                title: '普通开关',
                leading: const Icon(Symbols.history_rounded),
                trailing: Switch(value: false, onChanged: (_) => normal++),
              ),
              SettingsCardItem(
                title: 'DoH',
                onTap: () => opened++,
                trailing: Switch(value: true, onChanged: (_) => changes++),
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.byIcon(Symbols.history_rounded), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(normal, 1);
    await tester.tap(find.text('普通开关'));
    await tester.pumpAndSettle();
    expect(normal, 2);
    await tester.tap(find.text('DoH'));
    await tester.pumpAndSettle();
    expect(opened, 1);
    expect(changes, 0);
    await tester.tap(find.byType(SettingsSwitch).last);
    await tester.pumpAndSettle();
    expect(changes, 1);
    expect(opened, 1);
  });

  testWidgets('设置侧栏将存储归入「其他」分组，不再在评论设置与存储之间出现无标题宽间隙', (tester) async {
    await _show(tester, size: const Size(1280, 900));
    final l10n = AppLocalizations.of(
      tester.element(find.byType(SettingsPage)),
    )!;
    final commentsRect = tester.getRect(find.text(l10n.commentSettings).first);
    final otherHeaderRect = tester.getRect(find.text(l10n.other).first);
    final storageRect = tester.getRect(find.text(l10n.storage).first);
    final logsRect = tester.getRect(find.text(l10n.logs).first);
    expect(otherHeaderRect.top, greaterThan(commentsRect.bottom));
    expect(storageRect.top, greaterThan(otherHeaderRect.bottom));
    expect(logsRect.top, greaterThan(storageRect.bottom));
  });
}
