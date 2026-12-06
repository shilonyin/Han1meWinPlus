import 'package:flutter/material.dart';

import '../../app/app_page_colors.dart';
import '../../core/app_design_tokens.dart';

/// hero 的主题感知配色：对齐参考实现把渐变绑定到 `--bg-deepest` 主题变量、
/// 文字绑定到 `--text-primary` 的做法。
///
/// 深色主题保持原有「dark cinema」配方（近黑蓝渐变 + 白字）；
/// 浅色主题整块 hero 洗成页面底色系（浅灰）+ 墨色文字/白色玻璃控件，
/// 与下方浅色内容区同源，像参考实现那样干净明亮。

/// 阅读分区固定深蓝底：参考实现 阅读页就是这个调子，不随应用明暗主题变。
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

/// Hero 标题字号与行高：主页和阅读页共用同一套，换分区时标题不会一大一小。
///
/// 窄窗口固定 32，否则随窗口宽度走 36–52：1280 宽约 41，1625 以上到 52 封顶。
double cinemaHeroTitleSize(Size size) {
  final compact = size.width <= 820;
  return compact
      ? 32.0
      : (size.width * .032).clamp(36.0, 52.0).toDouble();
}

/// 标题行高。中文标题不需要拉丁字形的额外行距，1.06 两行之间不留空档。
const cinemaHeroTitleLineHeight = 1.06;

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

/// 浅色 hero 的次级文字：比页面里的次级正文（#5F5F6B）再深一档。
///
/// 浅色 hero 不压暗封面，文字只隔一层页面底色的薄纱压在插图上。元信息行、
/// 顶栏未选中项都是 12–15px 的小字：用页面里的次级正文色时白底上约 6.5:1，
/// 下方一旦是偏暗的插图就掉到 3:1 上下。这一档在白底上 ≥ 8:1、偏暗插图上仍 ≥ 4.5:1，
/// 同时比标题（#1B1B1F）明显浅，主次层次还在。
const Color _heroInkSubtleLight = Color(0xFF4A4A56);

Color heroInkSubtleOf(BuildContext context) =>
    heroIsDark(context) ? Colors.white70 : _heroInkSubtleLight;

/// hero 上的分类字（标题上方那一行小字）。
///
/// 深色是设计稿的亮红；亮红压在浅底上只有约 3.5:1，浅色沿同一色相压深到正文标准。
Color heroGenreInkOf(BuildContext context) => heroIsDark(context)
    ? const Color(0xFFFF3B47)
    : const Color(0xFFC01024);

/// hero 上的信息胶囊（标签）：深色是不透明的深灰底，浅色是不透明的浅灰字段底。
///
/// 浅色封面偏白，白玻璃会直接融进底图；换成不透明底之后，
/// 胶囊里文字的对比度不再取决于它下面是哪张封面。
Color heroTagFillOf(BuildContext context) => heroIsDark(context)
    ? AppDesignTokens.surfaceOf(context)
    : AppDesignTokens.fieldFillOf(context);

/// 信息胶囊的描边：浅色下靠它立住边界，深色下深玻璃与插图本来就分得开、不加边。
Color? heroTagBorderOf(BuildContext context) => heroIsDark(context)
    ? null
    : AppDesignTokens.inkOf(context).withValues(alpha: .26);

/// 浮层导航的顶部遮罩（自上而下由实到透明）。
///
/// 两种主题都用**压暗**：浅色下那层浅灰白的薄纱会把插图洗成一片发白的雾，
/// 顶栏像被切掉一截。压暗不改变画面观感，插图从导航栏后面照常透出来。
/// 因此顶栏上的文字与控件一律走 [navInkOf] / [navFieldFillOf] 这组白色系，
/// 不跟页面里的墨色正文混用。
///
/// 浅色比深色厚一档：深色主题的 hero 图本身先被 [heroImageDimOf] 压到七成亮度，
/// `.28` 的遮罩就够；浅色主题图不压暗，偏亮的封面在 `.28` 下白字只有 3.7:1，
/// 加到 `.50` 才和深色实际效果对齐（最坏情况约 5.2:1）。
List<Color> heroNavScrimColorsOf(BuildContext context) {
  final scrim = AppPageColors.dark;
  final top = heroIsDark(context) ? .28 : .50;
  return [
    scrim.withValues(alpha: top),
    scrim.withValues(alpha: top / 2),
    scrim.withValues(alpha: 0),
  ];
}

/// 顶栏导航项的文字色：选中/悬停用纯白，其余用七成白。
///
/// 顶栏底下是压暗的插图，两种主题都是白字才读得清 —— 浅色主题的墨色字
/// 压在压暗后的画面上会掉到 3:1 上下。
Color navInkOf(BuildContext context) => Colors.white;

/// 顶栏导航项的次级文字色。
Color navInkSubtleOf(BuildContext context) => Colors.white70;

/// 顶栏上的玻璃控件底（搜索框、下载、头像）：白玻璃，压在压暗的插图上。
Color navFieldFillOf(BuildContext context) => Colors.white.withValues(alpha: .10);

/// Hero 左侧薄纱（从页面底色一路褪到画面）各档的不透明度，与 [heroVeilStops] 对应。
///
/// 浅色主题比深色厚一档。深色下文字是白的、封面本身压暗过，薄一点也压得住；
/// 浅色下文字是墨色的，薄了就等于把字直接放在插图上：
/// 标题还行，元信息行这类小字一遇到偏暗的画面就掉到 3:1 上下。
/// 厚一档之后，文字所在的左侧三成宽度至少隔着八成页面底色，
/// 右侧仍留出四成多给画面。
List<double> heroVeilAlphasOf(Brightness brightness) =>
    brightness == Brightness.dark
    ? const [1, .94, .68, .28, 0, 0]
    : const [1, .96, .84, .5, .12, 0];

/// [heroVeilAlphasOf] 各档所在的位置（0 = 左边缘，1 = 右边缘）。
const List<double> heroVeilStops = [0, .16, .32, .45, .56, 1];

/// 压在页面或 hero 上的小卡（日期胶囊、来源面板、章节胶囊）的底与描边。
///
/// 深色沿用白玻璃、不加边；浅色换成不透明的白卡 + 一圈分隔线。
/// 浅色的页面底是浅灰，白玻璃铺在上面等于没有底，卡里的字看着像悬空。
BoxDecoration heroCardDecorationOf(
  BuildContext context, {
  required BorderRadius borderRadius,
}) => BoxDecoration(
  color: heroCardFillOf(context),
  borderRadius: borderRadius,
  border: Border.fromBorderSide(heroCardBorderOf(context)),
);

/// [heroCardDecorationOf] 的底色；给用 Material 的 color 参数画底的调用方。
Color heroCardFillOf(BuildContext context) => heroIsDark(context)
    ? Colors.white.withValues(alpha: .06)
    : AppDesignTokens.surfaceOf(context);

/// [heroCardDecorationOf] 的描边。
BorderSide heroCardBorderOf(BuildContext context) => heroIsDark(context)
    ? BorderSide.none
    : BorderSide(color: AppDesignTokens.dividerOf(context));

/// hero 大标题的投影：只有深色主题需要 —— 白字压在深色插图上要靠投影才不糊；
/// 浅色主题是墨色字，再叠一层黑投影只会把笔画弄脏。
List<Shadow>? heroTitleShadowsOf(BuildContext context) => heroIsDark(context)
    ? const [Shadow(color: Colors.black54, blurRadius: 12)]
    : null;

/// [heroNavScrimColorsOf] 各色对应的渐变位置。
List<double> get heroNavScrimStops => const [0, .55, 1];

/// hero 上的玻璃控件底：深色白玻璃，浅色不透白玻璃。
Color heroFieldFillOf(BuildContext context) =>
    heroIsDark(context) ? Colors.white.withValues(alpha: .10) : Colors.white;

/// hero 上的胶囊底（评分/年份/返回/圆形图标按钮等）。
///
/// 两种主题都是**不透明**底：半透明底的对比度会跟着底下是哪张封面走。
/// 深色是深灰胶囊 + 白字，浅色是纯白胶囊 + 墨字，前景统一取 [heroInkOf]，
/// 不用每个组件自己写三元。
Color heroChipFillOf(BuildContext context) => heroIsDark(context)
    // 和视频详情页同一套：深色深灰胶囊 + 白字，浅色纯白胶囊 + 墨字。
    ? const Color(0xFF1B1B1F)
    : Colors.white;

/// hero 主按钮底：深色用主题强调色，浅色用页面墨色（参考实现 的黑色主按钮）。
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
