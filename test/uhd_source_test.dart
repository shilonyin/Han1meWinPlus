import 'package:flutter_test/flutter_test.dart';

import 'package:han1me_win_plus/src/core/configured_media_kit_video_player.dart';

/// 4K 片源判定。
///
/// 判定必须用**原始尺寸**（`videoParams.w/h`），不是 `state.width/height` ——，
/// 后者来自 `videoParams.dw/dh`，是宽高比校正后的显示尺寸，
/// （media_kit `real.dart:2030-2042`）。
///
/// 这条守的是「别再退回用显示尺寸」：像素宽高比非 1:1 的片源，`dw` 会被算小，
/// 2160p 的 `dw` 未必到 3840，用显示尺寸判就永远不成立 —— 2026-12-12 那几轮
/// 修复无效就是因为这个。
void main() {
  group('4K 横版', () {
    test('3840×2160 是 4K', () {
      expect(isUhdSize(3840, 2160), isTrue);
    });

    test('4096×2160（影院 4K）也是 4K', () {
      expect(isUhdSize(4096, 2160), isTrue);
    });
  });

  group('4K 竖版', () {
    test('2160×3840 是 4K（按长边判）', () {
      expect(isUhdSize(2160, 3840), isTrue);
      expect(isUhdSize(2160, 4096), isTrue);
    });
  });

  group('非 4K', () {
    test('1080p 不是', () {
      expect(isUhdSize(1920, 1080), isFalse);
      expect(isUhdSize(2560, 1440), isFalse);
    });

    test('长边刚好差 1 像素不是', () {
      expect(isUhdSize(3839, 2160), isFalse);
      expect(isUhdSize(2160, 3839), isFalse);
    });

    test('两个维度都拿不到时不是（宁可多跑一次超分，也不误关用户开的档位）', () {
      expect(isUhdSize(null, null), isFalse);
      expect(isUhdSize(0, 0), isFalse);
      expect(isUhdSize(null, 2160), isFalse);
    });

    test('只拿到一个维度时按拿到的那个判', () {
      // 宽 3840 已知、高度未知：长边已经够 4K，不必等另一个维度。
      expect(isUhdSize(3840, null), isTrue);
      expect(isUhdSize(null, 3840), isTrue);
      expect(isUhdSize(null, 2160), isFalse);
    });
  });

  group('为什么不能用显示尺寸（dw/dh）', () {
    test('原始 3840×2160、显示被宽高比校正压到 3200×1800 —— 原始尺寸判为 4K', () {
      // 这就是踩过的坑：用 dw=3200 判会得到 false，2160p 的超分关不掉。
      expect(isUhdSize(3840, 2160), isTrue);
      // 而显示尺寸同一份片源会判错：
      expect(isUhdSize(3200, 1800), isFalse);
    });

    test('原始尺寸非 4K、显示尺寸也非 4K 时一致', () {
      expect(isUhdSize(1920, 1080), isFalse);
      expect(isUhdSize(1600, 900), isFalse);
    });
  });
}
