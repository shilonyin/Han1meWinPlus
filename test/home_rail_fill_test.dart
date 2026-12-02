// 回归测试：首页每个分区要凑够「铺满一屏」的张数，而不是固定 24 张。
//
// 背景：`_railExtra` 按 `minRailItems` 补齐，原来固定 24。窗口模式 4 列够用，
// 全屏 7 列排 6 行要 42 张，24 张排三行半就没了，右边和底下大片空着。
import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/home_rail_fill.dart';

void main() {
  test('窗口模式（4 列）仍要 24 张，原行为不变', () {
    expect(HomeRailFill.itemsFor(columns: 4), 24);
  });

  test('全屏（7 列）要够排满 6 行', () {
    expect(HomeRailFill.itemsFor(columns: 7), 42);
  });

  test('列数再多也有上限，不会为了铺满去拉几十页', () {
    expect(HomeRailFill.itemsFor(columns: 12), HomeRailFill.maxItems);
  });
}
