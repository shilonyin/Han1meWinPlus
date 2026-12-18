import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/data/local/comic_store.dart';
import 'package:han1me_win_plus/src/domain/models/comic.dart';
import 'package:han1me_win_plus/src/features/comics/comic_pages.dart';
import 'package:han1me_win_plus/src/features/comics/comic_horizontal_strip.dart';

class _Store extends ComicReaderStore {
  _Store(this.value);
  ComicReaderState value;
  @override
  Future<ComicReaderState> load() async => value;
  @override
  Future<void> save(ComicReaderState state) async => value = state;
}

void main() {
  for (final rtl in [false, true]) {
    testWidgets('横向连续按原图宽度拼接，滚轮和鼠标拖动可从中间双向阅读 rtl=$rtl', (tester) async {
      final pages = <int>[];
      var ends = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ComicHorizontalStrip(
              initialPage: 15,
              pageCount: 100,
              reverse: rtl,
              itemBuilder: (context, i) => SizedBox(
                width: i.isEven ? 200 : 300,
                child: ColoredBox(key: ValueKey(i), color: Colors.teal),
              ),
              onPageChanged: pages.add,
              onEnd: () => ends++,
            ),
          ),
        ),
      );
      final first = tester.getRect(find.byKey(const ValueKey(15)));
      final second = tester.getRect(find.byKey(const ValueKey(16)));
      expect(first.width, 300);
      expect(second.width, 200);
      expect(rtl ? first.left : first.right, rtl ? second.right : second.left);
      expect(rtl ? first.right : first.left, rtl ? 800 : 0);
      expect(find.byKey(const ValueKey(50)), findsNothing);

      await tester.sendEventToBinding(
        const PointerScrollEvent(
          position: Offset(410, 200),
          scrollDelta: Offset(0, 350),
        ),
      );
      await tester.pumpAndSettle();
      expect(pages.last, 16);
      await tester.dragFrom(
        const Offset(400, 250),
        Offset(rtl ? -260 : 260, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(pages.last, 15);
      expect(ends, 0);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('横向连续可切换方向、拖动进度和恢复，单本配置不改全局，取消放弃草稿', (tester) async {
    final store = _Store(
      const ComicReaderState(mode: 6, chapterProgress: {'horizontal': 2}),
    );
    final comic = ComicDetail(
      id: 'horizontal',
      title: '横向阅读',
      coverUrl: '',
      pageCount: 12,
      tags: const [],
      imageUrls: List.generate(12, (i) => 'page-$i'),
    );
    Future<void> open() async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ComicReaderPage(comic: comic, readerStore: store),
        ),
      );
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 200));
    }

    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    await open();
    expect(find.text('3 / 12'), findsOneWidget);
    expect(find.byType(ComicHorizontalStrip), findsOneWidget);
    await tap('设置');
    await tap('双页并排');
    await tap('取消');
    expect(find.byType(ComicHorizontalStrip), findsOneWidget);
    await tap('设置');
    await tap('从右到左');
    await tester.tap(find.byType(Switch).first);
    await tester.pump();
    await tap('确认');
    await tester.pump();
    expect(store.value.rightToLeft, isFalse);
    expect(store.value.overrides['horizontal']?['rightToLeft'], isTrue);
    final slider = tester.widget<Slider>(find.byType(Slider));
    slider.onChanged!(6);
    slider.onChangeEnd!(6);
    await tester.pump();
    await tester.pump();
    expect(find.text('7 / 12'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    await tester.pump();
    expect(find.text('8 / 12'), findsOneWidget);
    expect(store.value.chapterProgress['horizontal'], 7);
    await tester.pumpWidget(const SizedBox.shrink());
    await open();
    final strip = tester.widget<ComicHorizontalStrip>(
      find.byType(ComicHorizontalStrip),
    );
    expect(strip.reverse, isTrue);
    expect(strip.initialPage, 7);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  });
}
