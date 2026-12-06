// 回归测试：详情页加载中 / 出错时的返回按钮。
//
// 背景：这两个状态原本用 Material 默认的 `BackButton()` —— 灰黑箭头贴在窗口左上角，
// 压住导航栏的 logo，浅色背景上还很淡。改为与详情页正常态同一个 `BackPillButton`。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/domain/models/account.dart';
import 'package:han1me_win_plus/src/domain/models/video.dart';
import 'package:han1me_win_plus/src/features/account/account_controller.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';
import 'package:han1me_win_plus/src/features/video/back_pill_button.dart';
import 'package:han1me_win_plus/src/features/video/video_controller.dart';
import 'package:han1me_win_plus/src/features/video/video_page.dart';
import 'package:material_symbols_icons/symbols.dart';

class _StubSettings extends SettingsController {
  @override
  Future<AppSettings> build() async => AppSettings();
}

/// 账号替身：build 永不完成，页面按「未登录」渲染。
class _AccountStub extends AccountController {
  final _never = Completer<Account?>();

  @override
  Future<Account?> build() => _never.future;
}

Future<void> _pump(WidgetTester tester) async {
  final container = ProviderContainer(
    overrides: [
      settingsProvider.overrideWith(_StubSettings.new),
      accountProvider.overrideWith(_AccountStub.new),
      // 详情永不返回，页面停在 loading 分支；不覆盖的话请求会立刻失败进 error 分支。
      videoDetailProvider.overrideWith((ref, id) => Completer<VideoDetail>().future),
    ],
  );
  addTearDown(container.dispose);
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: appTheme(null, const Color(0xffb3265a), brightness: Brightness.light),
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(child: VideoPage(id: 'v1')),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('加载中：返回是胶囊，不是 Material 默认的 BackButton', (tester) async {
    // 详情 provider 不覆盖 —— 走真实的 loading 分支（请求发不出去，一直 loading）。
    await _pump(tester);

    expect(find.byType(BackButton), findsNothing, reason: '默认 BackButton 会压在导航栏 logo 上');
    expect(find.byType(BackPillButton), findsOneWidget, reason: '与详情页正常态同一个返回胶囊');
    expect(
      find.descendant(of: find.byType(BackPillButton), matching: find.byIcon(Symbols.arrow_back_rounded)),
      findsOneWidget,
    );
  });

  testWidgets('加载中：胶囊在左上角而不是窗口最边缘', (tester) async {
    await _pump(tester);

    final pill = tester.getRect(find.byType(BackPillButton));
    // 留出内边距：不贴着窗口边。
    expect(pill.left, greaterThanOrEqualTo(16), reason: '不贴窗口左边缘');
    // 顶部让出主导航栏：导航栏叠在页面最上面，胶囊压在 logo 上就点不到了。
    expect(pill.top, greaterThanOrEqualTo(60), reason: '不让位会压在导航栏 logo 上');
  });

  testWidgets('加载中：胶囊的返回回调已接上', (tester) async {
    await _pump(tester);

    // 点击能否真的 pop 取决于宿主的路由栈（这里的根路由 pop 不掉），
    // 所以只断言回调已经接上：换成 BackButton 时它没有任何 onTap。
    final pill = tester.widget<BackPillButton>(find.byType(BackPillButton));
    expect(pill.onTap, isNotNull);
  });
}
