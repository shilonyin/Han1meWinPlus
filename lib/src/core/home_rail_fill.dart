/// 首页每个分区要凑够多少张卡片才算「铺满」。
///
/// 原来固定 24：窗口模式 4 列够用，全屏 7 列排 6 行要 42 张，
/// 24 张排三行半就没了，右边和底下大片空着。
/// 抽成纯函数是为了能直接测，列数从 [homeWaterfallColumns] 来。
abstract final class HomeRailFill {
  /// 每个分区至少排这么多行。
  static const rows = 6;

  /// 窗口模式的基准值，与原来的固定 24 一致（4 列 × 6 行）。
  static const minItems = 24;

  /// 上限。再宽的屏也不为了铺满去拉几十页：每页约 24 张，60 张已经要 3 页。
  static const maxItems = 60;

  static int itemsFor({required int columns}) =>
      (columns * rows).clamp(minItems, maxItems).toInt();

  /// 横向区块的目标卡宽：设计稿里横版卡是 260。
  static const railTargetCardWidth = 260.0;

  /// 横向区块的列间距。
  static const railGap = 12.0;

  /// 横向区块一排最多几张，防止超宽屏把卡压成薄片。
  static const railMaxColumns = 8;

  /// 横向区块的卡宽：按可用宽度均分，让整数张卡正好铺满。
  ///
  /// 原来卡宽固定 260：内容区 1700 逻辑宽只放得下 6 张，右侧空出三百多像素，
  /// 看着就是「内容没加载完」。改成均分后 6 张各 281，正好铺满。
  /// [count] 是实际卡片数，[rows] 是每个横向区块排几行。
  ///
  /// 列数取「卡片能排出几列」和「一屏最多放几列」的较小值，再按它均分卡宽：
  /// 卡片多时排满一屏（右侧不留空），卡片少时列数也少、卡片相应变宽。
  /// 只有一两列时不拉伸——一张观看记录拉满整屏会很难看。
  /// 主页「影片」区的列数，按内容区宽度算。
  ///
  /// 两档改多档：原来 <720 是 2 列、其余 4 列，全屏后内容区更宽仍是 4 列，
  /// 每张卡拉到 400 多，右侧看着像空的。现在按每列至少 [minWaterfallCardWidth] 算，夹在 2–8。
  static int waterfallColumnsFor(double width) =>
      (width / minWaterfallCardWidth).floor().clamp(2, 8).toInt();

  /// 每列至少这么宽；取 240 让 1000 逻辑宽的内容区刚好排 4 列（原行为）。
  static const minWaterfallCardWidth = 240.0;

  static double railCardWidthFor(
    double availableWidth, {
    int count = 999,
    int rows = 1,
  }) {
    final maxColumns = ((availableWidth + railGap) /
            (railTargetCardWidth + railGap))
        .floor()
        .clamp(1, railMaxColumns)
        .toInt();
    final safeRows = rows <= 0 ? 1 : rows;
    final needColumns = ((count <= 0 ? 1 : count) / safeRows).ceil();
    final columns = needColumns < maxColumns ? needColumns : maxColumns;
    if (columns <= 2) return railTargetCardWidth;
    return (availableWidth - railGap * (columns - 1)) / columns;
  }
}
