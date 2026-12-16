import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/app/app_theme.dart';
import 'package:han1me_win_plus/src/data/local/comic_download_repository.dart';
import 'package:han1me_win_plus/src/data/local/download_repository.dart';
import 'package:han1me_win_plus/src/domain/models/download.dart';
import 'package:han1me_win_plus/src/features/cache/cache_cards.dart';
import 'package:han1me_win_plus/src/features/cache/cache_page.dart';
import 'package:han1me_win_plus/src/features/shared/coast_landscape.dart';

class _Queue extends DownloadController {
  final calls = <String>[];
  @override
  Future<DownloadState> build() async => DownloadState(
    groups: const [DownloadGroup(id: 'g', name: 'Delta', createdAt: 1)],
    tasks: [
      for (final (i, title) in [
        'Alpha',
        'Lima',
        'Echo',
        'Zulu',
        'Train',
        'Bay',
        'Forest',
      ].indexed)
        DownloadTask(
          id: title,
          videoCode: title,
          title: title,
          quality: '1080p',
          groupIds: i == 1 ? {'g'} : {},
          status: switch (i) {
            3 => DownloadStatus.downloading,
            4 => DownloadStatus.queued,
            5 => DownloadStatus.paused,
            6 => DownloadStatus.failed,
            _ => DownloadStatus.completed,
          },
          totalBytes: 1000,
          downloadedBytes: 400,
          speedBytesPerSecond: 1024,
          errorMessage: i == 6 ? 'Timeout' : null,
          progress: .4,
          updatedAt: i == 1 ? 9 : i,
          createdAt: i,
        ),
    ],
  );
  @override
  Future<void> pauseTasks(Set<String> ids) async =>
      calls.add('pause ${ids.join(",")}');
  @override
  Future<void> resumeTasks(Set<String> ids) async =>
      calls.add('resume ${ids.join(",")}');
  @override
  Future<void> retry(String id) async => calls.add('retry $id');
  @override
  Future<void> deleteTasks(Set<String> ids) async =>
      calls.add('delete ${ids.join(",")}');
}

Future<_Queue> _show(
  WidgetTester tester, {
  double scale = 1,
  Size size = const Size(1280, 900),
  String locale = 'zh',
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final queue = _Queue();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [downloadProvider.overrideWith(() => queue)],
      child: MaterialApp(
        theme: appTheme(null, const Color(0xff11776f)),
        locale: Locale(locale),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: const CachePage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return queue;
}

Future<void> _tap(WidgetTester tester, Finder item) async {
  await tester.tap(item);
  await tester.pumpAndSettle();
}

void main() {
  setUp(ComicDownloadStore.resetForTesting);
  testWidgets('全无封面默认使用列表，手动切到网格后切页和进入分组不丢选择的视图', (tester) async {
    await _show(tester);
    await _tap(tester, find.text('已缓存'));
    final l = AppLocalizations.of(tester.element(find.byType(CachePage)))!;
    List<CacheGridCard> cards() =>
        tester.widgetList<CacheGridCard>(find.byType(CacheGridCard)).toList();
    expect(cards().length, 3);
    expect(cards().every((c) => c.asRow), isTrue);
    await _tap(tester, find.byTooltip(l.switchToGrid));
    expect(cards().every((c) => !c.asRow), isTrue);
    await _tap(tester, find.text('下载中 4'));
    await _tap(tester, find.text('已缓存'));
    expect(find.byTooltip(l.switchToList), findsOneWidget);
    await _tap(tester, find.text('Delta'));
    expect(find.text('Lima'), findsOneWidget);
    expect(cards().single.asRow, isFalse);
    await _tap(tester, find.byTooltip(l.switchToList));
    expect(cards().single.asRow, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('队列显示真实速度和进度，批量开始只包含暂停项，重试单独触发', (tester) async {
    final q = await _show(tester);
    expect(
      find.descendant(
        of: find.byType(DownloadQueueRow),
        matching: find.textContaining('1.0 KB/s'),
      ),
      findsOneWidget,
    );
    expect(find.text('40%'), findsNWidgets(3));
    await _tap(tester, find.byTooltip('全部开始'));
    await _tap(tester, find.byTooltip('全部暂停'));
    await _tap(tester, find.byTooltip('1 个失败'));
    expect(find.text('Timeout'), findsOneWidget);
    expect(find.byType(DownloadQueueRow), findsOneWidget);
    await _tap(tester, find.byTooltip('重试'));
    expect(q.calls, ['resume Bay', 'pause Zulu,Train', 'retry Forest']);
  });
  testWidgets('筛选约束批量暂停，离开队列后清除条件', (tester) async {
    final q = await _show(tester);
    await _tap(tester, find.byTooltip('过滤'));
    await _tap(
      tester,
      find.descendant(
        of: find.byType(MenuItemButton),
        matching: find.text('下载中'),
      ),
    );
    expect(find.byType(DownloadQueueRow), findsOneWidget);
    await _tap(tester, find.byTooltip('全部暂停'));
    expect(q.calls, ['pause Zulu']);
    await _tap(tester, find.text('已缓存'));
    expect(find.text('Alpha'), findsOneWidget);
    await _tap(tester, find.text('下载中 4'));
    expect(find.byType(DownloadQueueRow), findsNWidgets(4));
  });
  testWidgets('分组按最新成员排序，名称排序真实改变网格和队列顺序', (tester) async {
    await _show(tester);
    await _tap(tester, find.text('已缓存'));
    Future<void> sort(String text) async {
      await _tap(tester, find.byTooltip('任务排序'));
      await _tap(
        tester,
        find.descendant(
          of: find.byType(MenuItemButton),
          matching: find.text(text),
        ),
      );
    }

    Iterable<String> titles() => tester
        .widgetList<CacheGridCard>(find.byType(CacheGridCard))
        .map((card) => card.title);
    await sort('按名称');
    expect(titles(), ['Alpha', 'Delta', 'Echo']);
    await _tap(tester, find.text('下载中 4'));
    expect(
      tester
          .widget<DownloadQueueRow>(find.byType(DownloadQueueRow).first)
          .title,
      'Bay',
    );
    await _tap(tester, find.text('已缓存'));
    await sort('最近更新');
    expect(titles(), ['Delta', 'Echo', 'Alpha']);
  });
  testWidgets('右键菜单能按 Esc 退出，Ctrl+A 仅选散集，取消删除保留选择', (tester) async {
    final q = await _show(tester);
    await _tap(tester, find.text('已缓存'));
    await tester.tap(find.text('Alpha'), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    expect(find.text('在线详情页'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('在线详情页'), findsNothing);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.text('已选 2 项'), findsOneWidget);
    final l = AppLocalizations.of(tester.element(find.byType(CachePage)))!;
    await _tap(tester, find.byTooltip(l.deleteSelectedCache));
    await _tap(tester, find.text(l.cancel));
    expect(q.calls, isEmpty);
    expect(find.text('已选 2 项'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('已选 2 项'), findsNothing);
  });
  testWidgets('清理需要确认且只作用于已完成的缓存，包括组内分集', (tester) async {
    final q = await _show(tester);
    await _tap(tester, find.text('已缓存'));
    await _tap(tester, find.byTooltip('清理'));
    expect(q.calls, isEmpty);
    await _tap(
      tester,
      find.descendant(of: find.byType(AlertDialog), matching: find.text('删除')),
    );
    expect(q.calls, ['delete Alpha,Lima,Echo']);
  });

  testWidgets('分组名字为空不可提交，重名时保留输入以便修改', (tester) async {
    await _show(tester);
    await _tap(tester, find.text('已缓存'));
    await _tap(tester, find.byTooltip('分组设置'));
    final save = find.widgetWithText(FilledButton, '保存');
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await tester.enterText(find.byType(TextField), 'Delta');
    await tester.pumpAndSettle();
    await _tap(tester, save);
    final l = AppLocalizations.of(tester.element(find.byType(CachePage)))!;
    expect(find.text(l.cacheGroupExists), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Delta 2');
    await tester.pumpAndSettle();
    expect(find.text(l.cacheGroupExists), findsNothing);
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
  });

  for (final size in const [
    Size(420, 700),
    Size(1080, 600),
    Size(1600, 1000),
  ]) {
    testWidgets('下载页英文大字号不溢出，Hero 覆盖可用宽度 $size', (tester) async {
      await _show(
        tester,
        scale: size.width == 1080 ? 1.4 : 2,
        locale: 'en',
        size: size,
      );
      final l = AppLocalizations.of(tester.element(find.byType(CachePage)))!;
      expect(
        tester.getSize(find.byType(CoastLandscape)).width,
        closeTo(size.width, .5),
      );
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text(l.cachedDownloads));
      await tester.pumpAndSettle();
      await _tap(tester, find.text(l.cachedDownloads));
      expect(find.byType(CacheGridCard), findsWidgets);
      expect(tester.takeException(), isNull);
      await _tap(tester, find.text(l.read));
      expect(tester.takeException(), isNull);
    });
  }
}
