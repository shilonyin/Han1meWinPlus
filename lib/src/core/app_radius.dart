import 'package:flutter/material.dart';

/// 全应用统一的圆角规范层。
///
/// 收拢之前散在 34 个文件里的 15 种圆角值（2/4/6/8/10/12/14/15/16/18/22/24/28/40/999）。
/// 那些值大多不是设计选择，而是各页面各自随手写的：设置卡片用 8、库页用 12、
/// 作者页用 22/28、账号页用 40 —— 同一个「卡片」在三处是三个数。
///
/// ## 分档依据
///
/// 按**元素尺寸**分档，而不是按页面分：圆形半径在视觉上不是绝对值，是相对元素高度的
/// 比例。8 的圆角放在 40px 高的 chip 上是「药丸」，放在 300px 宽的卡片上几乎看不出。
/// 所以这里按元素从大到小给五档，同尺寸的元素在应用任何地方都该用同一档。
///
/// 不做「把所有圆角都改成同一个值」——那会让大卡片显得方正、小控件显得臃肿，
/// 反而更乱。这里只保证**同尺寸即同值**。
abstract final class AppRadius {
  /// 微元素（2~6px 级）：进度条、色块、小角标、封面内的细节描边。
  static const double xs = 6;

  /// 小元素（8~10px 级）：封面切口、缩略图、紧凑卡片、菜单项。
  static const double sm = 10;

  /// 中元素（12~14px 级）：列表行、设置卡片、下拉、浮层提示。
  static const double md = 12;

  /// 大元素（16~18px 级）：内容卡片、对话框里的分组、面板。
  static const double lg = 16;

  /// 特大元素（20~24px 级）：对话框、底部弹层、整块面板。
  static const double xl = 24;

  /// 全圆（药丸）：chip、标签、开关滑块。
  static const double pill = 999;

  /// 给 [BorderRadius] 用的便捷形式，省得每处都写 `BorderRadius.circular(...)`。
  static BorderRadius all(double value) => BorderRadius.circular(value);

  // ---- 超椭圆（连续曲率）圆角 ----

  /// 超椭圆圆角的 [ShapeBorder]：圆角与直线的过渡是**连续曲率**，
  /// 而不是 [BorderRadius.circular] 那种「圆弧切线突变」。
  ///
  /// 视觉上更柔和 —— iOS 的「平滑圆角」就是这个。大圆角（[lg] / [xl] / [pill]）
  /// 上差异明显，小圆角（[xs] / [sm]）几乎看不出，所以**只在大圆角上用**。
  ///
  /// ## 用法与限制
  ///
  /// 它是 [ShapeBorder]，只能配 [ShapeDecoration] / [DecoratedBox]，或当
  /// [Material] 的 `shape`：
  ///
  /// ```dart
  /// DecoratedBox(
  ///   decoration: ShapeDecoration(
  ///     shape: AppRadius.smooth(AppRadius.xl),
  ///     color: surface,
  ///   ),
  ///   child: child,
  /// )
  /// ```
  ///
  /// **`ClipRRect` 不认超椭圆** —— 裁剪要用 [smoothClip] 或
  /// `ClipPath(clipper: ShapeBorderClipper(shape: AppRadius.smooth(...)))`。
  /// 这一点是它不能无脑替换 `BorderRadius.circular` 的主要原因。
  ///
  /// 纯几何，不依赖 Impeller，Skia 下同样生效。
  static RoundedSuperellipseBorder smooth(double value) =>
      RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(value));

  /// 用超椭圆裁剪的便捷形式（[ClipRRect] 的超椭圆等价物）。
  static Widget smoothClip(double value, Widget child) => ClipPath(
        clipper: ShapeBorderClipper(shape: smooth(value)),
        child: child,
      );

  /// [smooth] 配好底色的 [Decoration]，省得每处都写 `ShapeDecoration`。
  static ShapeDecoration smoothDecoration({
    required double value,
    Color? color,
    BorderSide side = BorderSide.none,
  }) =>
      ShapeDecoration(
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(value),
          side: side,
        ),
        color: color,
      );
}
