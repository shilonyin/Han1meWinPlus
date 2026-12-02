// 回归测试：横向区块的卡宽要让当前卡片数正好铺满。
//
// 背景：卡宽固定 260 时，内容区 2464 逻辑宽放 12 张（6 列 × 2 行）只占 74%，
// 右侧空 26%，看着像「内容没加载完」。
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/home_rail_fill.dart';

double _filled(double w, int cols) => w * cols + HomeRailFill.railGap * (cols - 1);

void main() {
  test('12 张两行排 6 列并铺满可用宽度', () {
    final w = HomeRailFill.railCardWidthFor(2464, count: 12, rows: 2);
    expect((_filled(w, 6) - 2464).abs() < 0.01, isTrue);
  });

  test('24 张两行也只排到一屏上限，仍铺满', () {
    final w = HomeRailFill.railCardWidthFor(2464, count: 24, rows: 2);
    final cols = (2464 / (w + HomeRailFill.railGap)).round();
    expect(cols, greaterThanOrEqualTo(6));
    expect((_filled(w, cols) - 2464).abs() < 0.01 || cols == HomeRailFill.railMaxColumns, isTrue);
  });

  test('只有一两张时不拉伸，保持设计卡宽', () {
    expect(HomeRailFill.railCardWidthFor(2464, count: 1, rows: 1),
        HomeRailFill.railTargetCardWidth);
    expect(HomeRailFill.railCardWidthFor(2464, count: 3, rows: 2),
        HomeRailFill.railTargetCardWidth);
  });

  test('窄窗口至少 1 列，不会除零', () {
    expect(HomeRailFill.railCardWidthFor(100, count: 30, rows: 2), greaterThan(0));
  });
}
