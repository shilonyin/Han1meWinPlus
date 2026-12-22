// 回归测试：第 2 批动效与桌面交互升级（ScreenAwake 引用计数、热键 owner 隔离、
// showAppSheet 阴影描边、CinemaHeroBackdrop 指示点点击跳转、浅色+AMOLED 对比度、
// 顶部导航方向过渡与 SearchMoreResults autoDispose 竞态防崩）。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/core/app_dialog.dart';
import 'package:han1me_win_plus/src/core/app_motion.dart';
import 'package:han1me_win_plus/src/core/playback_hotkey_target.dart';
import 'package:han1me_win_plus/src/core/screen_awake.dart';
import 'package:han1me_win_plus/src/data/remote/han1me_api.dart'
    show SearchResult;
import 'package:han1me_win_plus/src/domain/models/search_query.dart';
import 'package:han1me_win_plus/src/features/search/search_controller.dart';
import 'package:han1me_win_plus/src/features/shared/cinema_hero_backdrop.dart';
import 'package:han1me_win_plus/src/features/shared/hero_banner_backdrop.dart';

void main() {
  group('ScreenAwake 引用计数与旧单开关共存', () {
    test('多层 acquire/release 与 setEnabled 互不误关', () {
      final awake = ScreenAwake.instance;
      awake.setEnabled(false);
      expect(awake.isHeld, isFalse);

      awake.acquire();
      expect(awake.isHeld, isTrue);

      awake.acquire();
      awake.release();
      expect(awake.isHeld, isTrue);

      awake.setEnabled(true);
      awake.release();
      expect(awake.isHeld, isTrue);

      awake.setEnabled(false);
      expect(awake.isHeld, isFalse);
    });
  });

  group('PlaybackHotkeyTarget owner 隔离', () {
    tearDown(PlaybackHotkeyTarget.clear);

    test('切集时旧页 dispose 不会清空新页刚登记的全局热键', () {
      final oldOwner = Object();
      final newOwner = Object();
      var called = 0;

      PlaybackHotkeyTarget.register(
        owner: oldOwner,
        togglePlay: () => called = 1,
      );
      PlaybackHotkeyTarget.register(
        owner: newOwner,
        togglePlay: () => called = 2,
      );

      // 旧页延迟 dispose 传入 oldOwner，不得影响新页回调。
      PlaybackHotkeyTarget.clear(oldOwner);
      expect(PlaybackHotkeyTarget.togglePlay, isNotNull);
      PlaybackHotkeyTarget.togglePlay!();
      expect(called, 2);

      // 新页退出传入 newOwner 时正常清理。
      PlaybackHotkeyTarget.clear(newOwner);
      expect(PlaybackHotkeyTarget.togglePlay, isNull);
    });
  });

  group('showAppSheet 视觉层级与 CinemaHeroBackdrop 点击指示点', () {
    testWidgets('showAppSheet 具备 elevation 阴影与 outlineVariant 描边', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showAppSheet<void>(
                  context: context,
                  builder: (_) => const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('sheet-body'),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('sheet-body'), findsOneWidget);
      final material = tester.widget<Material>(
        find
            .ancestor(
              of: find.text('sheet-body'),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(material.elevation, greaterThan(0));
      expect(material.shape, isA<RoundedRectangleBorder>());
      final shape = material.shape! as RoundedRectangleBorder;
      expect(shape.side.style, BorderStyle.solid);
    });

    testWidgets('CinemaHeroBackdrop 点击指示点立即切换当前背景图', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CinemaHeroBackdrop(coverUrls: ['a', 'b', 'c']),
          ),
        ),
      );
      await tester.pump();
      expect(
        tester.widget<HeroBannerBackdrop>(find.byType(HeroBannerBackdrop)).imageUrl,
        'a',
      );

      await tester.tap(find.byKey(const ValueKey('hero-indicator-2')));
      await tester.pumpAndSettle();

      expect(
        tester.widget<HeroBannerBackdrop>(find.byType(HeroBannerBackdrop)).imageUrl,
        'c',
      );
    });
  });

  group('浅色+AMOLED、顶栏导航方向与搜索翻页竞态', () {
    tearDown(TopNavTransition.reset);

    test('浅色主题即使启用 amoled 也不把菜单与表面压成纯黑', () {
      final light = appTheme(
        null,
        const Color(0xfffb7299),
        brightness: Brightness.light,
        amoled: true,
        neutralSurfaces: true,
      );
      expect(light.colorScheme.surface.computeLuminance(), greaterThan(0.8));
      expect(
        light.popupMenuTheme.color!.computeLuminance(),
        greaterThan(0.8),
      );
      expect(light.colorScheme.onSurface.computeLuminance(), lessThan(0.2));
    });

    test('TopNavTransition 准确识别 6 个顶部导航项的视觉顺序与切换方向', () {
      TopNavTransition.noteNavigation(
        from: Uri.parse('/'),
        to: Uri.parse('/search?genre=里番'),
      );
      expect(TopNavTransition.direction, 1);

      TopNavTransition.noteNavigation(
        from: Uri.parse('/reading'),
        to: Uri.parse('/search?genre=新番預告'),
      );
      expect(TopNavTransition.direction, -1);

      TopNavTransition.noteNavigation(
        from: Uri.parse('/search?genre=泡面番'),
        to: Uri.parse('/check-in'),
      );
      expect(TopNavTransition.direction, 1);
    });

    test('SearchMoreResults 翻页期间被 autoDispose 销毁后回包不抛 Bad state', () async {
      final completer = Completer<SearchResult>();
      final request = SearchRouteRequest(
        initialQuery: const SearchQuery(genre: '泡麵番'),
      );
      final container = ProviderContainer(
        overrides: [
          searchPageLoaderProvider(request).overrideWithValue(
            (query, page) => completer.future,
          ),
        ],
      );
      final sub = container.listen(
        searchMoreResultsProvider(request),
        (_, __) {},
      );
      final notifier = container.read(searchMoreResultsProvider(request).notifier);
      notifier.adopt(const SearchResult(items: [], page: 1, totalPages: 3));

      final pending = notifier.next(const SearchQuery(genre: '泡麵番'), totalPages: 3);
      // 模拟用户在 page=2 返回前切去其它分类，autoDispose 销毁当前 notifier。
      sub.close();
      container.dispose();

      completer.completeError(StateError('network closed'));
      await pending;
    });
  });
}
