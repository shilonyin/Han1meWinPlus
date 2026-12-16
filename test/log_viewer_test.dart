import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/app_logger.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/features/settings/log_settings_page.dart';
import 'package:han1me_win_plus/src/features/settings/log_local_data_card.dart';
import 'package:han1me_win_plus/src/features/settings/settings_page.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';

class _Settings extends SettingsController {
  @override
  Future<AppSettings> build() async => const AppSettings();
}

class _Logger extends Fake implements AppLogger {
  final _items = <RecentLogEntry>[];
  @override
  final ValueNotifier<int> recentRevision = ValueNotifier(0);
  @override
  List<RecentLogEntry> get recent => List.unmodifiable(_items);
  @override
  Future<void> flush() async {}
  @override
  Directory? get directory => null;
  @override
  Future<List<File>> files() async => [];
  @override
  Future<void> clear() async {
    _items.clear();
    recentRevision.value++;
  }

  void append(
    String text, {
    LogLevel level = LogLevel.info,
    String tag = 'perf',
  }) {
    _items.add(
      RecentLogEntry(
        time: DateTime(2026, 1, 1, 14, 25, recentRevision.value),
        level: level,
        tag: tag,
        text: text,
      ),
    );
    if (_items.length > 200) _items.removeAt(0);
    recentRevision.value++;
  }
}

Future<_Logger> _show(
  WidgetTester tester, {
  double scale = 1,
  Size size = const Size(1280, 800),
  bool embedded = false,
  Locale locale = const Locale('en'),
}) async {
  final logger = _Logger()
    ..append('Frame statistics')
    ..append('Timed out [403]', level: LogLevel.warning, tag: 'startup')
    ..append(
      'A long message\nsecond line of trace',
      tag: 'player',
      level: LogLevel.error,
    );
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        logViewerProvider.overrideWithValue(logger),
        settingsProvider.overrideWith(_Settings.new),
      ],
      child: MaterialApp(
        theme: appTheme(
          null,
          const Color(0xffb3265a),
          brightness: Brightness.dark,
        ),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: locale,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: embedded
            ? const SettingsPage(initialPane: 'logs')
            : const LogSettingsPage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return logger;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _search(WidgetTester tester, String query) async {
  await tester.enterText(find.byType(TextField), query);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('时间排序、级别、模块与隐藏性能日志可组合并重置', (tester) async {
    await _show(tester);
    expect(
      tester.getTopLeft(find.text('ERROR')).dy,
      lessThan(tester.getTopLeft(find.text('INFO')).dy),
    );
    await _tap(tester, find.byTooltip('Oldest first'));
    expect(
      tester.getTopLeft(find.text('ERROR')).dy,
      greaterThan(tester.getTopLeft(find.text('INFO')).dy),
    );
    await _tap(tester, find.byTooltip('Hide performance logs'));
    expect(find.text('Frame statistics'), findsNothing);
    await _tap(tester, find.byTooltip('Module'));
    await _tap(
      tester,
      find.widgetWithText(CheckedPopupMenuItem<String>, 'startup'),
    );
    expect(find.text('WARN'), findsOneWidget);
    expect(find.text('ERROR'), findsNothing);
    await _tap(tester, find.text('Errors'));
    expect(find.text('No matching logs'), findsOneWidget);
    await _tap(tester, find.text('Clear filters'));
    expect(find.text('Frame statistics'), findsOneWidget);
    expect(find.text('ERROR'), findsOneWidget);
  });
  testWidgets('从侧栏打开后 Ctrl+F 可以搜索文字、时间和模块，Esc 清空', (tester) async {
    await _show(tester, embedded: true);
    await _tap(tester, find.text('Logs').first);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
      isTrue,
    );
    await _search(tester, '[403]');
    expect(find.text('WARN'), findsOneWidget);
    expect(find.text('INFO'), findsNothing);
    await _search(tester, '14:25:00');
    expect(find.text('INFO'), findsOneWidget);
    await _search(tester, 'PLAYER');
    expect(find.text('ERROR'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('WARN'), findsOneWidget);
  });
  testWidgets('暂停时不移动已有消息，恢复后看到新增内容', (tester) async {
    final log = await _show(tester);
    await _tap(tester, find.byTooltip('Pause live updates'));
    log.append('Just arrived');
    await tester.pumpAndSettle();
    expect(find.text('Just arrived'), findsNothing);
    expect(find.textContaining('(+1)'), findsOneWidget);
    await _tap(tester, find.byTooltip('Resume updates'));
    expect(find.text('Just arrived'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    log.append('No listener');
    expect(tester.takeException(), isNull);
  });
  testWidgets('历史滚动位置不受环形缓冲轮转影响，回到顶部后恢复实时显示', (tester) async {
    final log = await _show(tester);
    for (var i = 0; i < 200; i++) {
      log.append('item $i');
    }
    await tester.pumpAndSettle();
    final list = tester.widget<ListView>(find.byType(ListView)).controller!;
    list.jumpTo(620);
    await tester.pumpAndSettle();
    final before = tester.getTopLeft(find.text('item 180')).dy;
    for (var i = 0; i < 220; i++) {
      log.append('new $i');
    }
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('item 180')).dy, before);
    list.jumpTo(0);
    await tester.pumpAndSettle();
    expect(find.text('new 219'), findsOneWidget);
  });
  testWidgets('详情显示多行消息，单条和筛选复制范围分离', (tester) async {
    await _show(tester);
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData')
        copied = call.arguments['text'] as String;
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await _tap(tester, find.textContaining('A long message'));
    expect(find.byType(SelectionArea), findsOneWidget);
    await _tap(tester, find.text('Copy entry'));
    expect(copied, contains('second line of trace'));
    expect(copied, contains('ERROR[player]'));
    await _tap(tester, find.text('Close'));
    await _tap(tester, find.text('Warnings'));
    await _tap(tester, find.byTooltip('More'));
    await _tap(tester, find.text('Copy filtered logs'));
    expect(copied, contains('WARN[startup]'));
    expect(copied, isNot(contains('trace')));
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });
  testWidgets('运行环境按需展开，清空必须确认并退出暂停', (tester) async {
    await _show(tester);
    expect(find.byType(LogLocalDataSection), findsNothing);
    await _tap(tester, find.text('Environment'));
    expect(find.textContaining('Dart '), findsOneWidget);
    await _tap(tester, find.text('Close'));
    await _tap(tester, find.byTooltip('Pause live updates'));
    final l = AppLocalizations.of(
      tester.element(find.byType(LogSettingsPage)),
    )!;
    for (final accept in [false, true]) {
      await _tap(tester, find.byTooltip(l.logsMore));
      await _tap(tester, find.text(l.clearLogs));
      await _tap(tester, find.text(accept ? l.clear : l.cancel));
      expect(find.text('WARN'), accept ? findsNothing : findsOneWidget);
    }
    expect(find.byTooltip(l.logsPause), findsOneWidget);
    expect(find.text(l.logsEmptyHint), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });
  for (final locale in const [Locale('en'), Locale('zh'), Locale('zh', 'TW')]) {
    testWidgets('窄窗两倍字号仍能查找、暂停并查看消息 $locale', (tester) async {
      final log = await _show(
        tester,
        size: const Size(420, 670),
        scale: 2,
        locale: locale,
      );
      final l = AppLocalizations.of(
        tester.element(find.byType(LogSettingsPage)),
      )!;
      await _tap(tester, find.byTooltip(l.logsPause));
      log.append('New item');
      await tester.pumpAndSettle();
      await _tap(tester, find.byTooltip(l.logsResume));
      await _search(tester, 'player');
      await _tap(tester, find.textContaining('A long message'));
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
