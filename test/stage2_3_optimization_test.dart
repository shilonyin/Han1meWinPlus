import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/image_trim.dart';
import 'package:han1me_win_plus/src/core/settings.dart';
import 'package:han1me_win_plus/src/data/local/comic_store.dart';
import 'package:han1me_win_plus/src/data/local/download_repository.dart';
import 'package:han1me_win_plus/src/domain/models/download.dart';
import 'package:han1me_win_plus/src/domain/models/video.dart';
import 'package:han1me_win_plus/src/features/settings/settings_controller.dart';
import 'package:path/path.dart' as path;

class _TestSettings extends SettingsController {
  _TestSettings(this._downloadPath);
  final String _downloadPath;

  @override
  Future<AppSettings> build() async =>
      AppSettings(downloadPath: _downloadPath, baseUrl: 'https://hanime1.me');
}

class _RangeAdapter implements HttpClientAdapter {
  _RangeAdapter(this.payload);

  final Uint8List payload;
  final List<String?> receivedRanges = <String?>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    String? rangeHeader;
    for (final entry in options.headers.entries) {
      if (entry.key.toLowerCase() == 'range') {
        rangeHeader = entry.value?.toString();
        break;
      }
    }
    receivedRanges.add(rangeHeader);
    final total = payload.length;
    if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
      final spec = rangeHeader.substring('bytes='.length).split('-');
      final start = int.parse(spec[0]);
      final end = spec.length > 1 && spec[1].isNotEmpty
          ? int.parse(spec[1])
          : total - 1;
      final clampedEnd = end.clamp(start, total - 1);
      final slice = Uint8List.sublistView(payload, start, clampedEnd + 1);
      return ResponseBody.fromBytes(
        slice,
        206,
        headers: {
          Headers.contentLengthHeader: ['${slice.length}'],
          'accept-ranges': ['bytes'],
          'content-range': ['bytes $start-$clampedEnd/$total'],
        },
      );
    }
    return ResponseBody.fromBytes(
      payload,
      200,
      headers: {
        Headers.contentLengthHeader: ['$total'],
        'accept-ranges': ['bytes'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<ui.Image> _buildWhiteBorderImage({
  required int width,
  required int height,
  required int border,
}) {
  final rgba = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final idx = (y * width + x) * 4;
      final inside =
          x >= border &&
          x < width - border &&
          y >= border &&
          y < height - border;
      rgba[idx] = inside ? 200 : 255;
      rgba[idx + 1] = inside ? 30 : 255;
      rgba[idx + 2] = inside ? 30 : 255;
      rgba[idx + 3] = 255;
    }
  }
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    rgba,
    width,
    height,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  return completer.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('P2 多段 Range 并发下载', () {
    test('≥4MB 且支持 Accept-Ranges 时启用并发分段下载并产出完整一致文件', () async {
      final tempDir = await Directory.systemTemp.createTemp('han1me_range_dl_');
      await File(
        path.join(tempDir.path, 'download_store.json'),
      ).writeAsString('{"groups":[],"tasks":[]}');

      // 构造 4.5MB 含确定性校验字节模式的伪 MP4。
      const totalBytes = 4 * 1024 * 1024 + 512 * 1024;
      final payload = Uint8List(totalBytes);
      for (var i = 0; i < totalBytes; i++) {
        payload[i] = (i * 31 + (i >> 8)) & 0xFF;
      }

      final adapter = _RangeAdapter(payload);
      final dio = Dio()..httpClientAdapter = adapter;
      final container = ProviderContainer(
        overrides: [
          settingsProvider.overrideWith(() => _TestSettings(tempDir.path)),
          downloadDioProvider.overrideWithValue(dio),
        ],
      );
      addTearDown(() async {
        await container.read(downloadProvider.notifier).flushForTest();
        container.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      await container.read(downloadProvider.future);
      final controller = container.read(downloadProvider.notifier);
      const video = VideoDetail(
        id: 'range-v1',
        title: '分片测试视频',
        coverUrl: '',
        sources: [],
        tags: [],
        playlist: [],
        related: [],
      );
      await controller.create(
        video,
        const VideoSource(
          quality: '1080p',
          url: 'https://cdn.example/range-v1.mp4',
        ),
        'default',
      );

      // 等待异步下载任务落盘完成。
      DownloadTask? finished;
      for (var i = 0; i < 120; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        final tasks =
            container.read(downloadProvider).valueOrNull?.tasks ?? const [];
        final current = tasks.where((t) => t.id == 'range-v1').firstOrNull;
        if (current != null &&
            (current.status == DownloadStatus.completed ||
                current.status == DownloadStatus.failed)) {
          finished = current;
          break;
        }
      }

      expect(finished, isNotNull);
      expect(
        finished!.status,
        DownloadStatus.completed,
        reason: finished.errorMessage,
      );
      expect(finished.localVideoPath, isNotNull);

      final outFile = File(finished.localVideoPath!);
      expect(await outFile.exists(), isTrue);
      final actual = await outFile.readAsBytes();
      expect(actual.length, totalBytes);
      expect(actual, orderedEquals(payload));

      // 验证确实发出了多段 Range 请求，且完成后清理了 .ranges 与 .part 临时文件。
      expect(
        adapter.receivedRanges
            .where((r) => r != null && r.startsWith('bytes='))
            .length,
        greaterThanOrEqualTo(3),
      );
      expect(await File('${outFile.path}.part.ranges').exists(), isFalse);
      expect(await File('${outFile.path}.part').exists(), isFalse);
    });
  });

  group('P7-part1 阅读进度防抖与条漫宽度配置', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('han1me_comic_store_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('stripWidthPercent 序列化默认 65 并严格夹紧在 [40, 100]', () {
      expect(ComicReaderState.fromJson(const {}).stripWidthPercent, 65);
      expect(
        ComicReaderState.fromJson(
          const {'stripWidthPercent': 20},
        ).stripWidthPercent,
        40,
      );
      expect(
        ComicReaderState.fromJson(
          const {'stripWidthPercent': 140},
        ).stripWidthPercent,
        100,
      );
      final roundTrip = ComicReaderState.fromJson(
        const ComicReaderState(stripWidthPercent: 80).toJson(),
      );
      expect(roundTrip.stripWidthPercent, 80);
    });

    test('saveDeferred 内存即时可见且 flush 立即安全落盘', () async {
      final store = ComicReaderStore(directory: tempDir);
      store.saveDeferred(
        const ComicReaderState(
          progress: {'c1': 9},
          chapterProgress: {'c1:ch1': 9},
        ),
        delay: const Duration(seconds: 10),
      );
      // 尚未落盘前 load() 已立刻返回内存最新进度。
      final inMem = await store.load();
      expect(inMem.chapterProgress['c1:ch1'], 9);
      expect(
        await File(path.join(tempDir.path, 'comic_reader.json')).exists(),
        isFalse,
      );

      // 显式 flush 后立即落盘，新实例可直接读出。
      await store.flush();
      expect(
        await File(path.join(tempDir.path, 'comic_reader.json')).exists(),
        isTrue,
      );
      final reloaded = await ComicReaderStore(directory: tempDir).load();
      expect(reloaded.chapterProgress['c1:ch1'], 9);
    });
  });

  group('P7-part2 ImageTrim Isolate 降采样扫描与 LRU 缓存', () {
    test('准确识别四周白边并返回内容区域，重复检测命中缓存一致', () async {
      final image = await _buildWhiteBorderImage(
        width: 200,
        height: 200,
        border: 40,
      );
      addTearDown(image.dispose);

      final rect1 = await ImageTrim.detectContentRect(image, step: 4);
      expect(rect1, isNotNull);
      expect(rect1!.left, inInclusiveRange(36, 44));
      expect(rect1.top, inInclusiveRange(36, 44));
      expect(rect1.right, inInclusiveRange(156, 164));
      expect(rect1.bottom, inInclusiveRange(156, 164));

      final rect2 = await ImageTrim.detectContentRect(image, step: 4);
      expect(rect2, equals(rect1));
    });
  });

  group('U6 WebDAV 同步扩展设置兼容性', () {
    test('缺省老 JSON 与新字段往返序列化保持兼容', () {
      final legacy = AppSettings.fromJson(const {});
      expect(legacy.webDavComicSync, isTrue);
      expect(legacy.webDavAutoSync, isFalse);
      expect(legacy.lastWebDavSyncAt, isNull);

      const ts = 1798171200000;
      final updated = legacy.copyWith(
        webDavComicSync: false,
        webDavAutoSync: true,
        lastWebDavSyncAt: ts,
      );
      final restored = AppSettings.fromJson(updated.toJson());
      expect(restored.webDavComicSync, isFalse);
      expect(restored.webDavAutoSync, isTrue);
      expect(restored.lastWebDavSyncAt, ts);
    });
  });
}
