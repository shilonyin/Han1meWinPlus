/// 阅读区三个区块（热门漫画 / 我的书库 / 阅读历史）共用的网格规格。
///
/// 抽成纯函数是为了能直接测：列数错了在界面上只是「少一列」，不报错，
/// 只有测试能守住。三个区块共用一份，各写一份很容易对不上、换分区时列数会跳。
abstract final class ReadingGridMetrics {
  /// 卡高 = 卡宽 / .58，与视频竖版卡（`videoCardMetrics` 的 `cardWidth / .58`）一致。
  /// 三个区块因此封面比例一致，也不会比视频卡更高更窄。
  static const childAspectRatio = .58;

  static const crossAxisSpacing = 14.0;
  static const mainAxisSpacing = 16.0;

  /// 每张卡至少占这么多宽（**逻辑像素**）；不够就减列。
  ///
  /// 取 200：屏幕 150% 缩放时，1932 物理宽的窗口只有约 1288 逻辑宽，
  /// 1288 / 200 ≈ 6 列。曾照搬视频那边的 300，但那是按「每 300 放一张」算的，
  /// 漫画卡不需要那么宽，用它在高缩放屏上会掉到 4 列。
  static const minCardWidth = 200.0;

  /// 上限取 10：窗口模式约 1288 逻辑宽排 6 列，全屏（2560 物理宽 ≈ 1700 逻辑宽）能排 8 列。
  /// 原来夹在 6，全屏后只是把卡拉大、一排还是那几张。
  static const maxColumns = 10;

  static const minColumns = 3;

  /// 列数照视频卡片那一套：按内容宽度除以最小卡宽取整，夹在 [minColumns, maxColumns]。
  ///
  /// 原来是固定阈值（≥1500 才 6 列），内容区被 Hero 边距挤窄后常常过不了阈值，
  /// 1916 宽的窗口只排 5 列。按宽度算就不会在阈值附近突然掉一列。
  static int columnsFor(double width) =>
      (width / minCardWidth).floor().clamp(minColumns, maxColumns).toInt();
}
