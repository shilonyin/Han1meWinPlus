import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

import 'app_page_colors.dart';
import 'desktop_button_styles.dart';
import '../core/app_motion.dart';
import '../core/app_radius.dart';
import '../core/app_design_tokens.dart';
import '../core/settings.dart';
import '../features/shared/app_page_transition.dart';

/// 页面跳转过渡：先出后进。
///
/// 桌面端默认用的是 `ZoomPageTransitionsBuilder`（整页从 0.85 缩放进场），切换时
/// 大块内容“弹”一下，和这个以卡片/列表为主、配色平滑的界面不搭；这里改成以淡入为主、
/// 位移只做点缀，和主题切换（320ms easeInOut）的平滑感保持一致。
class _AppPageTransitionsBuilder extends PageTransitionsBuilder {
  const _AppPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // 先出后进：旧页面在动画前段淡出，新页面在后段淡入，两段不重叠。
    //
    // 原来的写法只让新页面淡入、`secondaryAnimation` 完全没用，于是过渡期间旧页面
    // 仍以**不透明**状态压在下面，新页面又是半透明的，两层内容就叠在同一块区域
    // （新番表横幅压着首页卡片那种）。旧页面要等过渡结束、Overlay 把它标成不绘制
    // 之后才消失，所以只在动画期间看得见，表现为「有概率重叠」。
    //
    // 不做交叉淡入淡出（两层同时可见）是因为页面 Scaffold 背景透明，两个页面同时
    // 半透明会出现双重影像。这里让中间空出一小段只露 `AppBackdrop` 的平底色 ——
    // 那块颜色本来就在 Navigator 外层，露出来很自然。
    //
    // `secondaryAnimation` 是「本路由被新路由覆盖」的进度：对旧页面从 0 走到 1，
    // 对新页面恒为 0。用 Animatable 而不是 CurvedAnimation —— 后者每次 build 都会
    // 给父动画挂状态监听，而 buildTransitions 会被反复调用。
    // 旧页面在 0~0.30 退干净并反向轻移，新页面紧贴 0.30~0.92 衔接淡入并顺向轻滑就位，
    // 严格保证两层可见区间永不重叠（零双重影像），同时与主导航壳及页内切换保持同一套
    // 水平方向微滑＋柔和淡入淡出语言。
    final entering = CurveTween(
      curve: const Interval(.30, .92, curve: AppPageTransition.enterCurve),
    ).animate(animation);
    final leavingProgress = CurveTween(
      curve: const Interval(0, .30, curve: AppPageTransition.exitCurve),
    ).animate(secondaryAnimation);
    final leaving = Tween<double>(begin: 1, end: 0).animate(leavingProgress);
    final dir = TopNavTransition.direction;
    final enterBegin = AppPageTransition.enterOffset(direction: dir);
    final leaveEnd = AppPageTransition.exitOffset(direction: dir);
    return FadeTransition(
      opacity: leaving,
      child: FadeTransition(
        opacity: entering,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: Offset.zero,
            end: leaveEnd,
          ).animate(leavingProgress),
          child: SlideTransition(
            position: Tween<Offset>(
              begin: enterBegin,
              end: Offset.zero,
            ).animate(entering),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// 只替换桌面平台的过渡：Android 保持 PredictiveBack、iOS/macOS 保持 Cupertino（含边缘返回手势），
/// 都跟 Flutter 自带默认值一致，避免影响移动端。
const _pageTransitionsTheme = PageTransitionsTheme(
  builders: {
    TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
    TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
    TargetPlatform.fuchsia: ZoomPageTransitionsBuilder(),
    TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
    TargetPlatform.linux: _AppPageTransitionsBuilder(),
    TargetPlatform.windows: _AppPageTransitionsBuilder(),
  },
);

/// 开启窗口材质后界面要"透"：系统材质画在窗口底下，表面不透明就全被盖住。
///
/// 透明度按 M3 的海拔层次递进——越靠前的容器越不透明，材质只在最底层明显，
/// 这样层级关系还能看出来，不至于整片糊成一团。
const double _surfaceAlpha = .70;
const double _surfaceContainerLowestAlpha = .55;
const double _surfaceContainerLowAlpha = .62;
const double _surfaceContainerAlpha = .70;
const double _surfaceContainerHighAlpha = .78;
const double _surfaceContainerHighestAlpha = .86;

/// 全局图标轴：把 Material Symbols 统一到「线性描边 + 常规字重」。
///
/// 这四条是 `material_symbols_icons` 暴露的可变字体轴，只有 Material Symbols 字体会读，
/// Material 内置图标（MD3 组件内部的下拉箭头、SnackBar 关闭钮等）会忽略——两者共存无冲突。
///
/// - `fill: 0` 线性描边（选中/激活态在调用处显式给 `fill: 1`）
/// - `weight: 400` 与正文的常规字重对齐
/// - `opticalSize: 48` 与界面里图标的主流字号一致
/// - 深色下细线条会发糊，把 `grade` 压到 -25 提清晰度（浅色保持 0）
IconThemeData _iconTheme(Brightness brightness, Color color) => IconThemeData(
  color: color,
  fill: 0,
  weight: 400,
  grade: brightness == Brightness.dark ? -25 : 0,
  opticalSize: 48,
);

ThemeData appTheme(
  ColorScheme? dynamicScheme,
  Color seedColor, {
  Brightness brightness = Brightness.light,
  bool amoled = false,
  DynamicSchemeVariant variant = DynamicSchemeVariant.tonalSpot,
  bool neutralSurfaces = false,
  WindowBackdrop backdrop = WindowBackdrop.none,
}) {
  final isMonochrome =
      dynamicScheme == null &&
      (variant == DynamicSchemeVariant.monochrome ||
          _isAchromaticWhite(seedColor));
  var scheme =
      dynamicScheme ??
      ColorScheme.fromSeed(
        seedColor: seedColor,
        brightness: brightness,
        dynamicSchemeVariant:
            isMonochrome ? DynamicSchemeVariant.monochrome : variant,
      );
  if (isMonochrome) {
    scheme = _monochromeAccents(scheme, brightness);
  }
  // white 主题是刻意的「纯白/墨黑极简单色 + 中性面」，保持中性面不被主色污染；
  // 其余主题走 morrow（明隙）式淡染，中性面带上主色倾向。
  if (neutralSurfaces) {
    scheme = _neutralSurfaces(scheme, brightness);
  } else {
    scheme = _tintedSurfaces(scheme, brightness);
  }
  // AMOLED 仅在深色模式下生效：浅色主题下即使设置项仍勾选 AMOLED，
  // 也绝不能把表面压成纯黑，否则浅色深黑文字在黑底上完全不可读。
  final isAmoled = amoled && brightness == Brightness.dark;
  // AMOLED 是纯黑，跟材质叠不出效果，以纯黑为准。
  final transparent = backdrop != WindowBackdrop.none && !isAmoled;
  if (transparent) {
    scheme = scheme.copyWith(
      surface: scheme.surface.withValues(alpha: _surfaceAlpha),
      surfaceContainerLowest: scheme.surfaceContainerLowest.withValues(
        alpha: _surfaceContainerLowestAlpha,
      ),
      surfaceContainerLow: scheme.surfaceContainerLow.withValues(
        alpha: _surfaceContainerLowAlpha,
      ),
      surfaceContainer: scheme.surfaceContainer.withValues(
        alpha: _surfaceContainerAlpha,
      ),
      surfaceContainerHigh: scheme.surfaceContainerHigh.withValues(
        alpha: _surfaceContainerHighAlpha,
      ),
      surfaceContainerHighest: scheme.surfaceContainerHighest.withValues(
        alpha: _surfaceContainerHighestAlpha,
      ),
    );
  }
  if (isAmoled) {
    // AMOLED 的语义是「大面积纯黑省电」，但**不能把六层 surface 全压成黑**：
    // 卡片和底色同色之后，设置页整片糊成一块，连分组边界都看不出来（morrow 的
    // 深色恰恰是底色 #181720、卡片 #292634 的明度差）。
    // 这里底色保持纯黑，靠上的容器给一档极暗的主色灰把层次留住——
    // 纯黑仍然占绝大多数面积，省电意图不受影响。
    scheme = scheme.copyWith(
      surface: Colors.black,
      surfaceContainerLowest: Colors.black,
      surfaceContainerLow: Color.lerp(Colors.black, scheme.primary, .05)!,
      surfaceContainer: Color.lerp(Colors.black, scheme.primary, .08)!,
      surfaceContainerHigh: Color.lerp(Colors.black, scheme.primary, .12)!,
      surfaceContainerHighest: Color.lerp(Colors.black, scheme.primary, .16)!,
    );
  }
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    // 桌面端用鼠标点击：Material 默认的涟漪是触屏隐喻，这里不需要。
    // 项目多处已手动把 splashColor 设成透明，这里统一成全局无水波纹。
    splashFactory: NoSplash.splashFactory,
    // 掠过一组工具时只反馈当前的动作，指针停稳后再以现代悬浮胶囊气泡解释功能。
    tooltipTheme: TooltipThemeData(
      waitDuration: AppMotion.tooltipDelay,
      exitDuration: AppMotion.instant,
      verticalOffset: 14,
      decoration: BoxDecoration(
        color: scheme.inverseSurface,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(
          color: scheme.onInverseSurface.withValues(
            alpha: brightness == Brightness.dark ? .12 : .08,
          ),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: brightness == Brightness.dark ? .40 : .16,
            ),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      textStyle: TextStyle(
        color: scheme.onInverseSurface,
        fontSize: 12,
        fontWeight: FontWeight.w500,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    ),
    textButtonTheme: const TextButtonThemeData(style: desktopTextButtonStyle),
    iconButtonTheme: const IconButtonThemeData(style: desktopIconButtonStyle),
    hoverColor: scheme.onSurface.withValues(alpha: brightness == Brightness.dark ? .06 : .035),
    highlightColor: scheme.onSurface.withValues(alpha: .08),
    tabBarTheme: TabBarThemeData(
      overlayColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused)
            ? scheme.primary.withValues(alpha: .12)
            : Colors.transparent,
      ),
    ),
    // 页面底色以主题扩展下发：AMOLED 深色 → 纯黑，普通深色 → #121215，浅色 → #F4F4F7。
    // AppDesignTokens.pageBackgroundOf 优先读它，所有页面因此统一跟随 AMOLED。
    extensions: <ThemeExtension<dynamic>>[
      AppPageBackground(
        isAmoled
            ? Colors.black
            : (brightness == Brightness.dark
                  ? const Color(0xFF121215)
                  : AppPageColors.light),
      ),
    ],
    iconTheme: _iconTheme(brightness, scheme.onSurface),
    // 默认使用内置开源可变字体 Han1me Sans（基于 Noto Sans SC，SIL OFL 1.1 合法裁剪，
    // 覆盖简/繁/日高频 10,722 字与 wght 400–800 连续字重，单文件仅约 5.6MB），
    // 彻底避免微软雅黑缺少中间字重与伪粗体糊字；生僻字与彩色 emoji 由系统字体无缝兜底。
    fontFamily: 'Han1me Sans',
    fontFamilyFallback: const [
      'Microsoft YaHei',
      'Microsoft JhengHei',
      'Segoe UI Emoji',
      'Segoe UI Symbol',
    ],
    // 背景画布（AppBackdrop）铺在应用最底层，Scaffold 必须让出底色才能露出渐变。
    // AMOLED 例外：它要的就是纯黑，画布也一并关掉。
    scaffoldBackgroundColor: isAmoled ? Colors.black : Colors.transparent,
    canvasColor: isAmoled ? Colors.black : null,
    // M3 tints the app bar with the primary colour once content scrolls under
    // it, which stands out badly against the flat/AMOLED surfaces this app uses.
    // Keep the bar the same colour as the page.
    // 页面背景已经统一交给 AppBackdrop（Scaffold 是透明的），所以 AppBar 也必须透明：
    // 只要它铺自己的底色，顶部就会横出一条和下面内容不同色的实色条。
    // 原来只有"开着窗口材质"时才透明，关掉材质就露馅（用户看到的「右侧顶部出问题」）。
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
    ),
    pageTransitionsTheme: _pageTransitionsTheme,
    // 贴底的通栏 SnackBar 在这个布局里显得很重，改成半透明浮动圆角。
    // 只留一丝中性阴影，和 dialog / popup 同一套轻量悬浮风格。
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: scheme.surfaceContainerHighest.withValues(alpha: 0.92),
      contentTextStyle: TextStyle(color: scheme.onSurface),
      actionTextColor: scheme.primary,
      elevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
    ),
    // 滑块外观**故意不在这里钉版本**。这里原本写的是 `year2023: false`（要 2024 版），
    // 该字段已被 Flutter 标成 deprecated，而两套外观的差别不只是形状 —— 2024 版的把手
    // 是一根 4×44 的竖条，在设置页那种一行一个滑块的排版里又细又高；本仓库要的是 2023 版。
    // 不写这行，取值链 `widget.year2023 ?? sliderTheme.year2023 ?? true` 正好落到 2023，
    // 与播放器里各处显式写的 `RoundSliderThumbShape` 一致。
    // 卡片保持零海拔：列表里的卡片不该浮起来（`morrow_palette_test` 钉着这条）。
    // M3 的 `material.dart:323` 写明「A shadow is only displayed if the elevation
    // is greater than zero」，所以零海拔下 `shadowColor` 不生效 —— 卡片要光影得靠
    // `GlassPanel` 那条路（它走 `boxShadow` + `AppShadow.flat`，不依赖 elevation）。
    // M3 的 elevation 副作用是铺一层 surfaceTint，这里设透明以防将来改海拔时出色带。
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surface,
      surfaceTintColor: Colors.transparent,
      // **不描边**：M3 的卡片本来就靠底色明度差分层，描边是后加的。
      //
      // 描边让每个卡片都带一圈线框，整屏看下来是「一堆框」而不是「一层层内容」。
      // FlClash / Kazumi 这类 Flutter 应用的观感差别主要就在这里 —— 它们用
      // M3 默认的无描边卡片，界面更干净。
      //
      // 浮窗（dialog / popup / bottomSheet）仍保留描边：它们浮在内容之上，
      // 底色可能与下面相同，那道边是唯一的边界。
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      margin: EdgeInsets.zero,
    ),
    // 浮窗靠投影托起来：原来 elevation 2 + 10% 的黑，浮窗和页面几乎分不开。
    // 阴影提到 16% / 深色 46% —— 浅色底上不会糊出脏边，深色底上才看得出它确实浮着。
    dialogTheme: DialogThemeData(
      elevation: 3,
      shadowColor: Colors.black.withValues(
        alpha: brightness == Brightness.dark ? .50 : .16,
      ),
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.xl),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      elevation: 3,
      shadowColor: Colors.black.withValues(
        alpha: brightness == Brightness.dark ? .50 : .16,
      ),
      color: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    // 桌面端悬停渐显 6px 极细圆角滚动条：常态隐身不抢视野，滚动或悬停边缘时显现并可拖拽。
    scrollbarTheme: ScrollbarThemeData(
      thumbVisibility: const WidgetStatePropertyAll(false),
      trackVisibility: const WidgetStatePropertyAll(false),
      interactive: true,
      thickness: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.hovered) ||
                states.contains(WidgetState.dragged)
            ? 8
            : 6,
      ),
      radius: const Radius.circular(AppRadius.pill),
      thumbColor: WidgetStateProperty.resolveWith((states) {
        final base = brightness == Brightness.dark ? Colors.white : Colors.black;
        if (states.contains(WidgetState.dragged)) {
          return base.withValues(alpha: .42);
        }
        if (states.contains(WidgetState.hovered)) {
          return base.withValues(alpha: .30);
        }
        return base.withValues(alpha: .18);
      }),
    ),
    // 底部弹层同理。
    bottomSheetTheme: BottomSheetThemeData(
      elevation: 3,
      shadowColor: Colors.black.withValues(
        alpha: brightness == Brightness.dark ? .50 : .16,
      ),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.xl),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
  );
}

extension AppThemeColorSeed on AppThemeColor {
  Color seedColor(String customColor) => switch (this) {
    AppThemeColor.rose => const Color(0xffb3265a),
    AppThemeColor.blue => const Color(0xff00639b),
    AppThemeColor.teal => const Color(0xff006b5f),
    AppThemeColor.amber => const Color(0xff875400),
    AppThemeColor.green => const Color(0xff386a20),
    AppThemeColor.orange => const Color(0xff9b4400),
    AppThemeColor.indigo => const Color(0xff4a5f9e),
    AppThemeColor.pink => const Color(0xff9c3c66),
    // morrow（明隙）的品牌紫。中性面会朝它插值 8%，整套界面因此带紫调。
    AppThemeColor.purple => const Color(0xff7662ba),
    // 「白色」= 极简纯白/墨黑单色主题（#FFFFFF）：
    // 深色模式下强调色为纯白（配深炭黑字），浅色模式下为高对比墨黑（配白字），
    // 通过 [DynamicSchemeVariant.monochrome] 与 [_monochromeAccents] 彻底消除零色度回退青色或粉色的问题。
    AppThemeColor.white => const Color(0xffffffff),
    AppThemeColor.custom => Color(int.parse('ff$customColor', radix: 16)),
  };

  /// 配色变体：白色主题使用 monochrome（极简单色），其余走默认 tonalSpot。
  DynamicSchemeVariant get schemeVariant => this == AppThemeColor.white
      ? DynamicSchemeVariant.monochrome
      : DynamicSchemeVariant.tonalSpot;

  /// 是否把中性面换成中性灰（「白底 + 浅灰卡片」那套语言）。
  ///
  /// **白色主题取中性**（其余配色仍走 8% 淡染）：用户给的参考图就是这套语言 ——
  /// 页面底是中性浅灰 `#F2F2F7`（见 `AppPageColors`），卡片与侧栏是纯白，
  /// 没有一个面自带主色，主色只出现在按钮、选中态和链接上。
  /// 淡染版本下白色主题的侧栏会整片发紫（`_lightSurface` 朝品牌粉插值 8% 的结果），
  /// 那和参考图不是一回事。
  ///
  /// 另一条依据在 `_tintedSurfaces` 上方的文档里：那一段本来就写着
  /// 「两套都不带主色倾向」，8% 淡染和它自相矛盾；这里按文档与参考图取中性。
  bool get neutralSurfaces => this == AppThemeColor.white;

  /// 色板使用明亮色样，控件继续由种子派生，名称和色相与调色罗盘对应。
  Color get swatchFill => switch (this) {
    AppThemeColor.rose => const Color(0xFFB3265A),
    AppThemeColor.blue => const Color(0xFF2563B3),
    AppThemeColor.teal => const Color(0xFF0E9488),
    AppThemeColor.green => const Color(0xFF2FA36B),
    AppThemeColor.orange => const Color(0xFFEA792C),
    AppThemeColor.amber => const Color(0xFFE9A818),
    AppThemeColor.purple => const Color(0xFF7C3AED),
    AppThemeColor.indigo => const Color(0xFF5464CB),
    AppThemeColor.pink => const Color(0xFFEC4899),
    // 「白色」主题的粉只体现在高亮色上，色板上画白底（见 [swatchColor]）。
    AppThemeColor.white => const Color(0xFFFFFFFF),
    AppThemeColor.custom => const Color(0xFF9C3C66),
  };

  /// 页头、配色行与调色罗盘共用同一色样。明暗模式只影响控件的派生色。
  Color swatchColor(String customColor) => this == AppThemeColor.custom
      ? Color(int.tryParse('ff$customColor', radix: 16) ?? 0xff6750a4)
      : swatchFill;
}

/// morrow（明隙）式淡染中性面。
///
/// `ColorScheme.fromSeed` 给出的中性色是**纯灰**——背景、卡片、文字都不带一点主色，
/// 再配上 M3 默认的 outline 对比度，卡片之间的分隔线显得很硬，整体偏"标准 Material"。
///
/// 这里照 morrow 的做法重组中性面：
/// - 每个中性色朝**强调色插值 8%**，得到带主色倾向的柔和底色（紫主题下就是"紫白"）；
/// - 分隔线压到 7.5%（暗色 13%）不透明度，几乎看不见，改用明度层次分区；
/// - 卡片面比背景亮一档，靠明度差而不是描边区分层级。
///
/// 插值比例与 morrow `Palette.themeTint` 的默认值一致（.08）。
const _tintAmount = .08;

/// 中性面色阶：**照 g1455 演示站的两个主题来**（页面底色见 `AppPageColors`）。
///
/// 取值的依据是官方产物而不是手感：
/// - 亮色是「白卡片 + 中性浅灰容器」，页面底色 `#F2F2F7`（Apple 的
///   light `systemGroupedBackground`），卡片比页面亮一档 —— 白底灰面；
/// - 暗色是「蓝黑容器阶」，页面底色 `#070A12`，卡片抬到 `#141a26` 才浮得起来；
/// - 两套**都不带主色倾向**。演示站的彩度来自内容（封面图、彩色卡片）和
///   强调色，不来自中性面 —— 中性面一染色，玻璃抽出来的每一块都跟着偏色。
///
/// [_tintedSurfaces] 与 [_neutralSurfaces] 共用这一套：前者朝 `primary`
/// 插值 [_tintAmount]，后者原样用，两者只差这一点。
const Color _lightSurface = Color(0xffffffff);
const Color _lightContainerLowest = Color(0xffffffff);
const Color _lightContainerLow = Color(0xfff7f7fa);
const Color _lightContainer = Color(0xffededf2);
const Color _lightContainerHigh = Color(0xffe7e7ed);
const Color _lightContainerHighest = Color(0xffe1e1e8);
const Color _lightInk = Color(0xff1b1b1f);
const Color _lightInkVariant = Color(0xff5f5f6b);
const Color _lightOutline = Color(0xffc3c3cc);

const Color _darkSurface = Color(0xff141a26);
const Color _darkContainerLowest = Color(0xff0a0e15);
const Color _darkContainerLow = Color(0xff0f141d);
const Color _darkContainer = Color(0xff161c28);
const Color _darkContainerHigh = Color(0xff1c2330);
const Color _darkContainerHighest = Color(0xff232a38);
const Color _darkInk = Color(0xffe4e7f0);
const Color _darkInkVariant = Color(0xffa6acbb);
const Color _darkOutline = Color(0xff4e5464);

ColorScheme _tintedSurfaces(ColorScheme scheme, Brightness brightness) {
  Color tint(Color base) => Color.lerp(base, scheme.primary, _tintAmount)!;

  if (brightness == Brightness.light) {
    final ink = tint(_lightInk);
    return scheme.copyWith(
      // 中性面：从最亮的白卡片到最沉的容器灰。
      surface: tint(_lightSurface),
      surfaceContainerLowest: tint(_lightContainerLowest),
      surfaceContainerLow: tint(_lightContainerLow),
      surfaceContainer: tint(_lightContainer),
      surfaceContainerHigh: tint(_lightContainerHigh),
      surfaceContainerHighest: tint(_lightContainerHighest),
      onSurface: ink,
      onSurfaceVariant: tint(_lightInkVariant),
      // 描边整体降一档，真正的分区交给明度差。
      outline: tint(_lightOutline),
      outlineVariant: ink.withValues(alpha: .075),
      // 次要容器跟中性面同调，避免 M3 默认的灰蓝容器跳出来。
      secondaryContainer: tint(_lightContainer),
      onSecondaryContainer: ink,
      surfaceTint: Colors.transparent,
    );
  }
  final ink = tint(_darkInk);
  return scheme.copyWith(
    surface: tint(_darkSurface),
    surfaceContainerLowest: tint(_darkContainerLowest),
    surfaceContainerLow: tint(_darkContainerLow),
    surfaceContainer: tint(_darkContainer),
    surfaceContainerHigh: tint(_darkContainerHigh),
    surfaceContainerHighest: tint(_darkContainerHighest),
    onSurface: ink,
    onSurfaceVariant: tint(_darkInkVariant),
    outline: tint(_darkOutline),
    outlineVariant: ink.withValues(alpha: .13),
    secondaryContainer: tint(_darkContainerHigh),
    onSecondaryContainer: ink,
    surfaceTint: Colors.transparent,
  );
}

/// 判断种子色是否为无彩度白/灰白（用于兜底自定义输入 `#FFFFFF` 时自动走极简单色，不回退青色）。
bool _isAchromaticWhite(Color color) {
  final hsl = HSLColor.fromColor(color);
  return hsl.saturation <= 0.02 && hsl.lightness >= 0.85;
}

/// 极简「白色」单色方案的强调色覆写：
/// 深色下采用纯白强调 + 深炭黑前景，浅色下采用高对比墨黑强调 + 纯白前景，零色偏、零粉色残留。
ColorScheme _monochromeAccents(ColorScheme scheme, Brightness brightness) =>
    brightness == Brightness.dark
    ? scheme.copyWith(
        primary: const Color(0xFFFFFFFF),
        onPrimary: const Color(0xFF111114),
        primaryContainer: const Color(0xFF2B2D36),
        onPrimaryContainer: const Color(0xFFFFFFFF),
        secondary: const Color(0xFFD6D8E0),
        onSecondary: const Color(0xFF14151A),
        tertiary: const Color(0xFFB4B7C2),
        onTertiary: const Color(0xFF14151A),
      )
    : scheme.copyWith(
        primary: const Color(0xFF18181B),
        onPrimary: const Color(0xFFFFFFFF),
        primaryContainer: const Color(0xFFE6E6EC),
        onPrimaryContainer: const Color(0xFF18181B),
        secondary: const Color(0xFF4A4A56),
        onSecondary: const Color(0xFFFFFFFF),
        tertiary: const Color(0xFF6B6B78),
        onTertiary: const Color(0xFFFFFFFF),
      );

/// 「白底 + 灰卡片 + 极简单色点缀」的中性面。
///
/// fidelity 变体虽然让主色忠于种子，但会把 surface 系列一并染上种子的淡粉；
/// 这里把中性角色换成固定灰阶，只留 primary / secondary 等强调色是品牌色。
///
/// 与 [_tintedSurfaces] 的唯一区别就是**不朝主色插值**，色阶本身同一套。
ColorScheme _neutralSurfaces(ColorScheme scheme, Brightness brightness) =>
    brightness == Brightness.light
    ? scheme.copyWith(
        surface: _lightSurface,
        surfaceContainerLowest: _lightContainerLowest,
        surfaceContainerLow: _lightContainerLow,
        surfaceContainer: _lightContainer,
        surfaceContainerHigh: _lightContainerHigh,
        surfaceContainerHighest: _lightContainerHighest,
        onSurface: _lightInk,
        onSurfaceVariant: _lightInkVariant,
        outline: _lightOutline,
        outlineVariant: _lightInk.withValues(alpha: .075),
        secondaryContainer: _lightContainer,
        onSecondaryContainer: _lightInk,
      )
    : scheme.copyWith(
        surface: _darkSurface,
        surfaceContainerLowest: _darkContainerLowest,
        surfaceContainerLow: _darkContainerLow,
        surfaceContainer: _darkContainer,
        surfaceContainerHigh: _darkContainerHigh,
        surfaceContainerHighest: _darkContainerHighest,
        onSurface: _darkInk,
        onSurfaceVariant: _darkInkVariant,
        outline: _darkOutline,
        outlineVariant: _darkInk.withValues(alpha: .13),
        secondaryContainer: _darkContainerHigh,
        onSecondaryContainer: _darkInk,
      );
