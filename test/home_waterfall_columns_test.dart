// 回归测试：主页「影片」区的列数要按内容宽度递增。
//
// 背景：`homeWaterfallColumns` 原先只有两档（<720 → 2 列，其余 4 列）。
// 全屏后内容区约 1700 逻辑宽，还是 4 列，每张卡拉到 400 多，右边看着像空的。
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/features/explore/explore_page.dart'
    show homeWaterfallColumns;

void main() {
  test('窄窗口 2 列，窗口模式 4 列（原行为不变）', () {
    expect(homeWaterfallColumns(600), 2);
    expect(homeWaterfallColumns(1000), 4);
  });

  test('全屏后按宽度多排几张，最多 8 列', () {
    // 150% 缩放下 1932 物理宽的窗口约 1288 逻辑宽，扣掉侧栏约 1100：仍是 4 列。
    expect(homeWaterfallColumns(1100), 4);
    // 再宽一点就多排一张。
    expect(homeWaterfallColumns(1250), 5);
    // 全屏约 1700 逻辑宽。
    expect(homeWaterfallColumns(1700), 7);
    // 超宽屏不无限加列。
    expect(homeWaterfallColumns(4000), 8);
  });
}
