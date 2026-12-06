// 回归测试：日志页的界面文字必须走翻译，不能写死中文。
//
// 背景：日志页两个文件里曾有 24 处写死的中文（「最近日志」「运行环境」「版本」…）。
// 切到英文或繁体后，别的页面都变了，这一页还是中文。
//
// 做法是渲染真实的日志页，分别用英文和繁体各渲染一次，断言：
//   A. 界面上不出现任何中文字符串（英文环境下）；
//   B. 已知的那几条文字以目标语言出现。
// 有人再往这两个文件里写 `'中文'` 时，A 会红。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/features/settings/log_settings_page.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';

class _StubSettings extends SettingsController {
  _StubSettings(this.initial);
  final AppSettings initial;
  @override
  Future<AppSettings> build() async => initial;
}

Future<void> _pumpLogs(WidgetTester tester, Locale locale) async {
  tester.view.physicalSize = const Size(1400, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsProvider.overrideWith(() => _StubSettings(const AppSettings())),
      ],
      child: MaterialApp(
        theme: appTheme(null, AppThemeColor.purple.seedColor('62539F')),
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const LogSettingsPage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 界面上出现的中文字符串。
///
/// 只看「全是中文或中文标点」的整段文字，避免把「内置 Hosts」「Flutter」这类
/// 中英混排的专有名词误判。
final _pureCjk = RegExp(r'^[\u4e00-\u9fff\u3000-\u303f\uff00-\uffef]+$');

Iterable<String> _cjkTexts(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((t) => t.data ?? '')
    .where((s) => s.trim().isNotEmpty && _pureCjk.hasMatch(s.trim()));

void main() {
  testWidgets('英文环境下日志页没有残留的中文', (tester) async {
    await _pumpLogs(tester, const Locale('en'));

    final leaked = _cjkTexts(tester).toSet();
    expect(leaked, isEmpty, reason: '这些文字写死了中文，切语言后不会变');

    // 已知的几条应以英文出现，证明页面确实按目标语言渲染了（而不是空页面）。
    expect(find.text('Recent logs'), findsOneWidget);
    expect(find.text('Environment'), findsOneWidget);
    expect(find.text('Local data'), findsOneWidget);
  });

  testWidgets('繁体环境下日志页用繁体文案', (tester) async {
    await _pumpLogs(tester, const Locale('zh', 'TW'));

    expect(find.text('最近日誌'), findsOneWidget);
    expect(find.text('執行環境'), findsOneWidget);
    expect(find.text('本機資料'), findsOneWidget);
    // 繁体类继承自简体类：漏写的 getter 会退回简体文案。这里确认几条关键文字不是简体。
    expect(find.text('最近日志'), findsNothing, reason: '这一条落回了简体');
    expect(find.text('运行环境'), findsNothing, reason: '这一条落回了简体');
  });
}
