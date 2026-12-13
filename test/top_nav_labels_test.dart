// 回归测试：顶部导航的六个标签，英文下也不能被挤出视口。
//
// 顶栏导航是六个并排的纯文字项，窄窗口下后面的项会被挤出视口，不横向滚动就
// 看不到、点不到。中文只占 342px，英文单词长，所以窗口下限是按英文定的：
//
//  1. 文案：每个标签都是单个的词（「Hen anime」74px，「Hentai」45px）。
//  2. 窗口下限：缩到 [WindowChrome.minimumClientSize] 时英文六项也全部露出。
//
// 第 2 条必须用真实字体量。测试环境默认的字体是等宽方块，每个字符都 15px 宽，
// 会把英文量成真实宽度的近两倍，结论完全不对。这里从系统加载 Segoe UI
// （Windows 上应用没指定字体时英文走的就是它）；没有这些字体文件时跳过。
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/core/window_chrome.dart';
import 'package:han1me_win_plus/src/domain/models/account.dart';
import 'package:han1me_win_plus/src/features/account/account_controller.dart';
import 'package:han1me_win_plus/src/features/navigation/app_shell.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';

const _fontsDir = 'C:/Windows/Fonts';
const _fontFiles = ['segoeui.ttf', 'seguisb.ttf', 'segoeuib.ttf'];
const _family = 'TopNavTestSegoe';

final _hasSegoe = _fontFiles.every((file) => File('$_fontsDir/$file').existsSync());

/// 固定返回一份设置的替身：不读盘、不碰网络。
class _StubSettings extends SettingsController {
  @override
  Future<AppSettings> build() async => const AppSettings();
}

/// 账号数据一直不返回：导航栏右上角的头像走「未登录」的样子。
class _StubAccount extends AccountController {
  final _never = Completer<Account?>();

  @override
  Future<Account?> build() => _never.future;
}

/// 英文界面下的顶部导航栏，文字用 [_family]。
Widget _englishNav() => ProviderScope(
  overrides: [
    settingsProvider.overrideWith(_StubSettings.new),
    accountProvider.overrideWith(_StubAccount.new),
  ],
  child: MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    theme: ThemeData(fontFamily: _family),
    home: Scaffold(
      body: Stack(
        children: const [
          Positioned(top: 0, left: 0, right: 0, child: AppTopNavBar(overlay: true)),
        ],
      ),
    ),
  ),
);

void main() {
  test('英文下顶栏导航的每个标签都是单个的词', () async {
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    final labels = {
      'home': l10n.home,
      'railPreviews': l10n.railPreviews,
      'railHen': l10n.railHen,
      'railShort': l10n.railShort,
      'read': l10n.read,
      'checkIn': l10n.checkIn,
    };
    for (final entry in labels.entries) {
      expect(
        entry.value.contains(' '),
        isFalse,
        reason: '「${entry.key}」的英文是短语「${entry.value}」，顶栏的窄窗口放不下',
      );
    }
  });

  testWidgets('窗口缩到最小时，英文的六个导航项全部露出', (tester) async {
    // 读字体是真实的磁盘读写，要放进 runAsync：假时钟等不到它完成。
    await tester.runAsync(() async {
      final loader = FontLoader(_family);
      for (final file in _fontFiles) {
        final bytes = await File('$_fontsDir/$file').readAsBytes();
        loader.addFont(Future.value(ByteData.view(bytes.buffer)));
      }
      await loader.load();
    });

    tester.view.physicalSize = WindowChrome.minimumClientSize;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_englishNav());
    await tester.pump();

    // 先确认量的是真实字形：方块字体下每个字符 15px，一个单词远不止这么窄。
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    expect(
      tester.getSize(find.text(l10n.railHen)).width,
      lessThan(60),
      reason: '真实字体没加载上，量出来的宽度不作数',
    );

    final scroller = find.descendant(
      of: find.byType(AppTopNavBar),
      matching: find.byType(SingleChildScrollView),
    );
    final items = find.descendant(of: scroller, matching: find.byType(Row));
    final viewport = tester.getSize(scroller).width;
    final needed = tester.getSize(items).width;
    expect(
      needed,
      lessThanOrEqualTo(viewport),
      reason: '英文六项宽 ${needed.toStringAsFixed(0)}，窗口最小时导航段只有 '
          '${viewport.toStringAsFixed(0)}，后面的项要横向滚动才看得到。'
          '要么继续精简文案，要么把 WindowChrome.minimumClientSize 的宽度调大',
    );
  }, skip: !_hasSegoe);
}
