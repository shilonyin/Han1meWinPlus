import 'package:flutter_test/flutter_test.dart';

import 'package:han1me_win_plus/src/core/video_quality.dart';
import 'package:han1me_win_plus/src/domain/models/video.dart';
import 'package:han1me_win_plus/src/features/video/video_player_panel.dart'
    show pickSourceToLoad;

/// 画质标签与排序。
///
/// 站点给的是 `<source size="2160">` 这样的裸数字，且顺序不保证
/// （实测有 720 排在 1080 前面的）。直接照原样显示会得到「2160」而不是「4K」，
/// 最高画质也常常不在菜单第一个。
void main() {
  VideoSource s(String quality) =>
      VideoSource(quality: quality, url: 'https://x/$quality.mp4');

  group('qualityNumberOf', () {
    test('取标签里的数字并原生识别 4K / 2K / 8K / UHD 别名', () {
      expect(qualityNumberOf('1080p'), 1080);
      expect(qualityNumberOf('720'), 720);
      expect(qualityNumberOf('2160'), 2160);
      expect(qualityNumberOf('4K'), 2160);
      expect(qualityNumberOf('4Kp'), 2160);
      expect(qualityNumberOf('4K60'), 2160);
      expect(qualityNumberOf('4K60fps'), 2160);
      expect(qualityNumberOf('4K_HDR'), 2160);
      expect(qualityNumberOf('4K · HDR'), 2160);
      expect(qualityNumberOf('UHD'), 2160);
      expect(qualityNumberOf('2K'), 1440);
      expect(qualityNumberOf('2K60fps'), 1440);
      expect(qualityNumberOf('8K'), 4320);
      expect(qualityNumberOf('8K60fps'), 4320);
    });

    test('取不到数字时返回 null', () {
      expect(qualityNumberOf('Default'), isNull);
      expect(qualityNumberOf(''), isNull);
      expect(qualityNumberOf(null), isNull);
    });
  });

  group('qualityLabelOf', () {
    test('4K / 8K / 2K 用约定俗成的叫法', () {
      expect(qualityLabelOf('2160'), '4K');
      expect(qualityLabelOf('4320'), '8K');
      expect(qualityLabelOf('1440'), '2K');
    });

    test('其余加 P 后缀', () {
      expect(qualityLabelOf('1080'), '1080P');
      expect(qualityLabelOf('720p'), '720P');
      expect(qualityLabelOf('480'), '480P');
    });

    test('非数字标签原样返回，不编造', () {
      expect(qualityLabelOf('Default'), 'Default');
      expect(qualityLabelOf(''), '');
    });
  });

  group('sortSourcesByQuality', () {
    test('从高到低排', () {
      final sorted = sortSourcesByQuality([s('720'), s('1080'), s('480')]);
      expect(sorted.map((x) => x.quality).toList(), ['1080', '720', '480']);
    });

    test('4K 排最前', () {
      final sorted = sortSourcesByQuality([s('720'), s('2160'), s('1080')]);
      expect(sorted.first.quality, '2160');
    });

    test('非数字标签排最后', () {
      final sorted = sortSourcesByQuality([s('Default'), s('1080'), s('720')]);
      expect(sorted.map((x) => x.quality).toList(), ['1080', '720', 'Default']);
    });

    test('同画质保持原顺序（稳定排序，菜单项不来回跳）', () {
      final a = VideoSource(quality: '1080', url: 'https://x/a.mp4');
      final b = VideoSource(quality: '1080', url: 'https://x/b.mp4');
      final sorted = sortSourcesByQuality([a, b, s('720')]);
      expect(sorted[0].url, 'https://x/a.mp4');
      expect(sorted[1].url, 'https://x/b.mp4');
    });

    test('多个非数字标签彼此保持原顺序', () {
      final sorted = sortSourcesByQuality([s('Auto'), s('1080'), s('Default')]);
      expect(sorted.map((x) => x.quality).toList(), ['1080', 'Auto', 'Default']);
    });

    test('不改动原列表', () {
      final original = [s('720'), s('1080')];
      sortSourcesByQuality(original);
      expect(original.map((x) => x.quality).toList(), ['720', '1080']);
    });

    test('空列表不崩', () {
      expect(sortSourcesByQuality(const []), isEmpty);
    });

    test('全部非数字时保持原顺序', () {
      final sorted = sortSourcesByQuality([s('Auto'), s('Default'), s('Source')]);
      expect(sortSourcesByQuality(sorted).map((x) => x.quality).toList(), [
        'Auto',
        'Default',
        'Source',
      ]);
    });
  });

  group('4K 优先清晰度自动选源与平滑回退', () {
    test('偏好 4K（2160）时优先选中 4K / 2160p 片源', () {
      final picked = pickSourceToLoad(
        sources: [s('720p'), s('1080p'), s('4K')],
        preferredQuality: 2160,
        settingsHasError: false,
      );
      expect(picked?.quality, '4K');
    });

    test('偏好 4K 但影片仅提供 1080p / 720p 时平滑回退到最高 1080p', () {
      final picked = pickSourceToLoad(
        sources: [s('480p'), s('720p'), s('1080p')],
        preferredQuality: 2160,
        settingsHasError: false,
      );
      expect(picked?.quality, '1080p');
    });
  });
}
