// 回归测试：阅读区卡片的列数与比例要跟视频卡片对齐。
//
// 背景：阅读区原来用固定阈值（宽 ≥1500 才 6 列），而内容区被 Hero 边距挤窄后
// 常常过不了阈值，1916 宽的窗口只排 5 列；比例用 .60，比视频竖版卡（.58）更高更窄。
// 现在列数照视频卡片那一套按宽度算，上限 6；比例与视频竖版卡一致。
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/reading_grid_metrics.dart';

void main() {
  test('更宽的内容区多排几张，最多 10 列', () {
    expect(ReadingGridMetrics.columnsFor(1800), 9);
    // 超宽屏也不会无限加列。
    expect(ReadingGridMetrics.columnsFor(4000), 10);
  });

  test('150% 缩放的 1932 宽窗口（约 1288 逻辑宽）也要 6 列', () {
    // 实测故障：最小卡宽取 300 时，1288 / 300 = 4 列，比改之前还少。
    expect(ReadingGridMetrics.columnsFor(1288), 6);
  });

  test('窄屏按宽度递减，最窄保底 3 列', () {
    expect(ReadingGridMetrics.columnsFor(1000), 5);
    expect(ReadingGridMetrics.columnsFor(800), 4);
    expect(ReadingGridMetrics.columnsFor(600), 3);
    // 再窄也不少于 3 列。
    expect(ReadingGridMetrics.columnsFor(300), 3);
  });

  test('全屏后列数跟着内容宽度增加，不是固定值', () {
    // 实测故障：窗口全屏后列数不变、卡片只是被拉大，一排还是 4–6 张。
    // 列数必须按**内容宽度**算，全屏时内容变宽就多排几张。
    final windowed = ReadingGridMetrics.columnsFor(1288);
    final fullscreen = ReadingGridMetrics.columnsFor(2560);

    expect(fullscreen, greaterThan(windowed));
  });

  test('比例与视频竖版卡一致', () {
    expect(ReadingGridMetrics.childAspectRatio, .58);
  });
}
