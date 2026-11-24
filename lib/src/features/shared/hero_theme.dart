import 'package:flutter/material.dart';

import '../../app/app_page_colors.dart';
import '../../core/app_design_tokens.dart';

/// hero 的主题感知配色：对齐参考实现把渐变绑定到 `--bg-deepest` 主题变量、
/// 文字绑定到 `--text-primary` 的做法。
///
/// 深色主题保持原有「dark cinema」配方（近黑蓝渐变 + 白字）；
/// 浅色主题整块 hero 洗成页面底色系（浅灰）+ 墨色文字/白色玻璃控件，
/// 与下方浅色内容区同源，像参考实现那样干净明亮。

/// 阅读分区固定深蓝底：Weebox 阅读页就是这个调子，不随应用明暗主题变。
/// 否则浅色主题下白字会落在浅底上读不清。
/// 阅读页与详情页 Hero 共用同一个数，避免各自写字面量后在渐隐区留下色差。
const Color readingHeroBackground = Color(0xFF111A38);

/// 主页与分类页共用同一套高度，避免分类入口缩小 Hero 后文案整体偏上。
double cinemaHeroHeight(Size size) {
  final compact = size.width <= 820;
  return (compact
          ? (size.height * .60).clamp(400.0, 620.0)
          : (size.height * .53).clamp(400.0, 650.0))
      .toDouble();
}

/// 渐隐延伸到后续内容的高度；指示点和文案仍按 Hero 本体定位。
const cinemaHeroBackdropOverflow = 170.0;

bool heroIsDark(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark;

/// hero 基色：深色近黑，浅色直接取页面底色令牌。
///
/// 遮罩终点会用它，所以不能换成近似色：差几个色阶就会在渐隐区留下灰边。
Color heroScrimOf(BuildContext context) => heroIsDark(context)
    // 与 AppBackdrop 画布完全同令牌（AppPageColors.dark = #070A12），
    // 差几个色阶就会在 hero 与内容区/顶栏透明区交界露出一条细边。
    ? AppPageColors.dark
    : AppPageColors.light;

Color heroInkOf(BuildContext context) =>
    heroIsDark(context) ? Colors.white : AppDesignTokens.inkOf(context);

Color heroInkSubtleOf(BuildContext context) =>
    heroIsDark(context) ? Colors.white70 : AppDesignTokens.inkSubtleOf(context);

/// hero 上的玻璃控件底：深色白玻璃，浅色不透白玻璃。
Color heroFieldFillOf(BuildContext context) =>
    heroIsDark(context) ? Colors.white.withValues(alpha: .10) : Colors.white;

/// hero 上的胶囊底（评分/年份/返回等）。
///
/// 深色用白玻璃 + 白字；浅色 **反色** 成深色玻璃 + 白字，
/// 这样原本的白字在任何封面上都有对比，不用每个组件自己写三元。
Color heroChipFillOf(BuildContext context) => heroIsDark(context)
    // 和视频详情页同一套：深色深灰胶囊 + 白字，浅色纯白胶囊 + 墨字。
    ? const Color(0xFF1B1B1F)
    : Colors.white;

/// hero 主按钮底：深色用主题强调色，浅色用页面墨色（Weebox 的黑色主按钮）。
Color heroPrimaryFillOf(BuildContext context) => heroIsDark(context)
    ? AppDesignTokens.accentOf(context)
    : AppDesignTokens.inkOf(context);

/// hero 主按钮字：两种主题都压白字，保证在墨色/强调色底上可读。
Color heroPrimaryInkOf(BuildContext context) => Colors.white;

/// hero 次按钮底：深色白玻璃，浅色用一档灰底，和主按钮拉开层次。
Color heroSecondaryFillOf(BuildContext context) => heroIsDark(context)
    ? Colors.white.withValues(alpha: .10)
    : AppDesignTokens.fieldFillOf(context);

/// 搜索框描边：深色无边框（白玻璃自带层次），浅色白底需要一条细边才立得住。
Color heroFieldBorderOf(BuildContext context) => heroIsDark(context)
    ? Colors.transparent
    : Colors.black.withValues(alpha: .12);

/// 详情页的水平压暗：深色用暗幕托住左侧文字，浅色封面本身够亮，不再压暗。
List<Color> heroHorizontalColorsOf(BuildContext context) {
  if (heroIsDark(context)) {
    return const [Color(0xB30A0A0D), Color(0x330A0A0D), Color(0x000A0A0D)];
  }
  // 浅色详情页的封面不铺暗幕；首页 hero 的左侧渐隐由 HeroBannerMask 负责。
  return const [Colors.transparent, Colors.transparent, Colors.transparent];
}

/// 垂直渐变：末端始终收到页面底色，hero 与下方内容区无缝衔接。
List<Color> heroVerticalColorsOf(BuildContext context) {
  if (heroIsDark(context)) {
    return const [Color(0x8C0A0A0D), Color(0xE00A0A0D), Color(0xFF0A0A0D)];
  }
  return const [Colors.transparent, Colors.transparent, Colors.transparent];
}

/// 暗色主题下 hero 背景图的压暗系数。
///
/// 白色或高光亮的海报直接铺到近黑底上会像一块发光的板，压到七成亮度才沉得
/// 下去。浅色主题保持 1：那里靠遮罩淡出到页面底色，再压暗只会让画面发灰。
double heroImageDimOf(BuildContext context) => heroIsDark(context) ? .72 : 1;

/// [dim] 对应的亮度矩阵，供 `ColorFiltered` 使用。
///
/// 只缩放 RGB 三通道、保留 alpha。改 alpha 会把图片整体变成半透明，透出底色，
/// 那是「变淡」不是「压暗」，两者在海报上的观感完全不同。
ColorFilter heroImageDimFilter(double dim) => ColorFilter.matrix(<double>[
  dim, 0, 0, 0, 0,
  0, dim, 0, 0, 0,
  0, 0, dim, 0, 0,
  0, 0, 0, 1, 0,
]);
