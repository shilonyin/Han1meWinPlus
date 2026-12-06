import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import 'app_design_tokens.dart';

/// 把本项目的主题令牌接进 shadcn/ui。
///
/// shadcn_ui 的控件（开关、下拉、分隔线等）从 [ShadThemeData] 取色，而我们的配色在 [AppDesignTokens] 里。
/// 两者不通的话，shadcn 控件会用它自带的 zinc 灰。
/// 用户在「主题与色彩」里换了强调色，设置页里的下拉还是黑白的。
///
/// 这里只桥接**颜色**，不动字号与圆角，那些沿用 shadcn_ui 的默认值。
/// 设置页新控件的字号与圆角本来就要跟 shadcn 的规格走。
///
/// [primary] 取 [AppDesignTokens.accentOf]，跟随用户选的主题色。
/// 其余中性色取我们自己的页面底、墨色、描边，保证 shadcn 控件压在我们的界面上不突兀。
class ShadTokens {
  ShadTokens._();

  /// 在子树里注入 shadcn 主题。设置页的根用它包一层即可，不影响应用其余部分。
  ///
  /// 这里用 `ShadTheme(data:)` **新建**一层主题，不能用 `ShadTheme.merge`。
  /// merge 的实现第一步就是 `ShadTheme.of(context)`，要求上层已经有一层 ShadTheme。
  /// 本应用没用 `ShadApp`，上层没有这层，调用 merge 会直接抛异常。
  /// 异常内容是 `ShadTheme.of() called with a context that does not contain a ShadTheme`。
  /// 整个设置页因此渲染失败，只剩一片页面底色。
  ///
  /// 明暗必须跟着当前主题传，`ShadThemeData` 的 brightness 默认是浅色。
  /// 不传的话深色主题下控件会按浅色画，弹出层是白底、文字也是深色的。
  static Widget merge({required Widget child}) => Builder(
    builder: (context) => ShadTheme(
      data: ShadThemeData(
        colorScheme: colorSchemeOf(context),
        brightness: Theme.of(context).brightness,
      ),
      child: child,
    ),
  );

  /// 包住一个 shadcn/ui 控件，保证它一定拿得到主题。
  ///
  /// 设置页的根已经注入过一层主题，这里的控件直接用那一层。
  /// 但分类页也可能不经过设置页根单独渲染，例如窄窗口的单栏模式和 widget 测试。
  /// 那些路径上没有主题，shadcn 控件会抛「does not contain a ShadTheme」。
  /// 有的控件不抛，而是渲染出异常尺寸，把所在的设置行撑爆。
  ///
  /// 所以每个 shadcn 控件都自己过这一道：外层有主题就原样返回，没有就地建一层。
  static Widget ensure(BuildContext context, {required Widget child}) {
    if (ShadTheme.maybeOf(context) != null) return child;
    return ShadTheme(
      data: ShadThemeData(
        colorScheme: colorSchemeOf(context),
        brightness: Theme.of(context).brightness,
      ),
      child: child,
    );
  }

  /// 用当前主题的令牌拼出一份 shadcn 配色。
  static ShadColorScheme colorSchemeOf(BuildContext context) {
    final accent = AppDesignTokens.accentOf(context);
    final ink = AppDesignTokens.inkOf(context);
    final page = AppDesignTokens.pageBackgroundOf(context);
    final surface = AppDesignTokens.surfaceOf(context);
    final subtle = AppDesignTokens.inkSubtleOf(context);
    final muted = AppDesignTokens.inkMutedOf(context);
    final stroke = AppDesignTokens.strokeOf(context);
    final fill = AppDesignTokens.fieldFillOf(context);
    return ShadColorScheme(
      // 页面底与前景：页面底 + 主墨色。
      background: page,
      foreground: ink,
      // 卡片 / 弹层：抬一层的面。深色主题下 surface 比页面底略亮，正好当浮层。
      card: surface,
      cardForeground: ink,
      popover: surface,
      popoverForeground: ink,
      // 强调色跟随用户的主题色。
      // 压在强调色上的文字用主题自己的 onPrimary。
      // 否则用户选浅色强调色时，控件上的白字会看不清。
      primary: accent,
      primaryForeground: Theme.of(context).colorScheme.onPrimary,
      // 次级面：输入框那种再暗一档的填充。
      secondary: fill,
      secondaryForeground: subtle,
      muted: fill,
      mutedForeground: muted,
      // 悬停 / 选中的淡底：强调色压到 10%。
      accent: accent.withValues(alpha: .10),
      accentForeground: ink,
      destructive: Theme.of(context).colorScheme.error,
      destructiveForeground: Theme.of(context).colorScheme.onError,
      border: stroke,
      input: stroke,
      // 焦点环：强调色。
      ring: accent,
      selection: accent.withValues(alpha: .30),
    );
  }
}
