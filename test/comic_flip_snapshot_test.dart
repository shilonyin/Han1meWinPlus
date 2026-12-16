import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/l10n/app_localizations.dart';
import 'package:han1me_win_plus/src/core/developer_mode.dart';
import 'package:han1me_win_plus/src/core/platform_paths.dart';
import 'package:han1me_win_plus/src/data/local/comic_store.dart';
import 'package:han1me_win_plus/src/domain/models/comic.dart';
import 'package:han1me_win_plus/src/features/comics/comic_pages.dart';
import 'package:han1me_win_plus/src/features/shared/app_image_cache.dart';
import 'package:real_page_flip/real_page_flip.dart';

class _TestReaderStore extends ComicReaderStore {
  _TestReaderStore(this.spread);
  final bool spread;

  @override
  Future<ComicReaderState> load() async => ComicReaderState(doubleSpread: spread, showStatusBar: false);

  @override
  Future<void> save(ComicReaderState state) async {}
}

ui.Image _page(Color color) {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(color, BlendMode.src);
  final picture = recorder.endRecording();
  final result = picture.toImageSync(180, 540);
  picture.dispose();
  return result;
}

Future<int> _sample(WidgetTester tester, GlobalKey key, int x) async {
  final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final color = await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = (await image.toByteData())!;
    final offset = (image.height ~/ 2 * image.width + x) * 4;
    final pixel = bytes.getUint32(offset);
    image.dispose();
    return pixel;
  });
  return color!;
}

void main() {
  for (final spread in [true, false]) {
    testWidgets('${spread ? "双页" : "单页"}慢图翻页时黑边不能显示前一页', (tester) async {
      final folder = Directory.systemTemp.createTempSync('comic-flip-');
      final original = debugAppStorageRoot;
      final dev = developerMode.value;
      developerMode.value = false;
      debugAppStorageRoot = folder.path;
      tester.view.physicalSize = const Size(1000, 600);
      tester.view.devicePixelRatio = 1;
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      messenger.setMockMethodCallHandler(channel, (call) async => folder.path);
      addTearDown(() {
        tester.view.reset();
        messenger.setMockMethodCallHandler(channel, null);
        developerMode.value = dev;
        debugAppStorageRoot = original;
        if (folder.existsSync()) folder.deleteSync(recursive: true);
      });
      final key = GlobalKey();
      final urls = List.generate(5, (i) => 'https://example.invalid/flip-$spread-$i.png');
      final delayStart = spread ? 2 : 1;
      final delayed = [Completer<ImageInfo>(), Completer<ImageInfo>()];
      await tester.runAsync(() async {
        for (final (i, url) in urls.indexed) {
          final provider = ResizeImage(appCachedImage(url), width: spread ? 500 : 1000);
          final imageKey = await provider.obtainKey(ImageConfiguration.empty);
          imageCache.putIfAbsent(imageKey, () => OneFrameImageStreamCompleter(
            i >= delayStart && i < delayStart * 2
                ? delayed[i - delayStart].future
                : SynchronousFuture(ImageInfo(image: _page(const Color(0xffff0000)))),
          ));
        }
      });
      final comic = ComicDetail(id: 'test-flip', title: '色块', coverUrl: '', pageCount: urls.length,
          tags: const [], imageUrls: urls);
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: RepaintBoundary(key: key, child: ComicReaderPage(comic: comic, readerStore: _TestReaderStore(spread))),
      ));
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 50));
      final flip = tester.widget<PageFlipWidget>(find.byType(PageFlipWidget));
      expect(flip.spreadMode, spread ? PageFlipSpreadMode.doubleSpread : PageFlipSpreadMode.single);
      final inner = spread ? 400 : 500;
      await tester.pump();
      expect(await _sample(tester, key, inner), 0xff0000ff);
      expect(await _sample(tester, key, 80), 0x000000ff);
      flip.controller!.nextPage();
      final margins = <int>[];
      for (var i = 0; i < 14; i++) {
        await tester.pump(const Duration(milliseconds: 60));
        margins.add(await _sample(tester, key, 80));
      }
      final pending = [
        await _sample(tester, key, 80),
        await _sample(tester, key, 500),
        await _sample(tester, key, 920),
      ];
      for (final load in delayed.take(delayStart)) {
        load.complete(ImageInfo(image: _page(const Color(0xff00ff00))));
      }
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      final loaded = await _sample(tester, key, inner);
      final sides = [await _sample(tester, key, 80), await _sample(tester, key, 920)];
      flip.controller!.previousPage();
      for (var i = 0; i < 14; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      final previous = await _sample(tester, key, inner);
      flip.controller!.nextPage();
      for (var i = 0; i < 14; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      final revisited = await _sample(tester, key, inner);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 25));
      expect(pending, everyElement(0x000000ff), reason: '翻页结束后仍在等待解码');
      expect(loaded, 0x00ff00ff);
      expect(sides, everyElement(0x000000ff));
      expect(margins, everyElement(predicate<int>((c) =>
          ((c >> 24) & 255) - ((c >> 16) & 255) < 8)), reason: '翻动过程中留白不出现旧页的红色');
      expect(previous, 0xff0000ff);
      expect(revisited, 0x00ff00ff);
    });
  }
}
