import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/app_design_tokens.dart';
import '../../../l10n/app_localizations.dart';
import 'app_logo_lockup.dart';

/// 品牌字标：标志图与字名连在一起的一张图，下面一句标语。压在深色面上用。
///
/// 字名用现成的锁标资源（`AppLogoLockup`）：设计稿的字标不是系统字体，
/// 必须整张图显示 —— 拿图标 + 文字拼出来的跟官方字形对不上。
/// 右栏是固定的深色品牌面（见 [BrandPanel]），所以取深色主题那一份。
class BrandLockup extends StatelessWidget {
  const BrandLockup({super.key, this.align = CrossAxisAlignment.center});

  /// 居中（品牌面板里的排法），或靠左（图片上压字时）。
  final CrossAxisAlignment align;

  @override
  Widget build(BuildContext context) {
    final centered = align == CrossAxisAlignment.center;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: align,
      children: [
        // 栏窄、字体偏宽时整组字标一起缩小，不撑破右缘。
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: SvgPicture.asset(
              // 不走 AppLogoLockup 组件：它按主题明暗二选一，而这块品牌面是固定深色的
              // —— 浅色主题下会取到深字标那份，压在深底上就看不见了。
              AppLogoLockup.darkAsset,
              // 40 高：字标宽约 202，比下面 13 号的标语（约 176）宽一截。
              // 28 高时字标只有约 142，比标语还窄，图标看着比文字小一号。
              height: 40,
              fit: BoxFit.contain,
              semanticsLabel: AppLocalizations.of(context)!.appTitle,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          AppLocalizations.of(context)!.loginHeroTagline,
          textAlign: centered ? TextAlign.center : TextAlign.start,
          style: TextStyle(fontSize: 13, letterSpacing: .4, color: Colors.white.withValues(alpha: .86)),
        ),
      ],
    );
  }
}

/// 品牌面板：主题色从右上沉到左下、一团光晕，可以带字标和标语。
///
/// 这是一块固定的深色品牌面，不随主题明暗变化。「我的」页的横幅用它；登录对话框的右栏在没有推荐图可放时也回落到它。
class BrandPanel extends StatelessWidget {
  const BrandPanel({super.key, this.showWordmark = true});

  /// 是否在底部放字标和标语；上面还要压别的东西（比如一张推荐图）时关掉。
  final bool showWordmark;

  @override
  Widget build(BuildContext context) {
    final accent = AppDesignTokens.accentOf(context);
    final isLightAccent =
        ThemeData.estimateBrightnessForColor(accent) == Brightness.light;
    // 品牌面板顶部固定叠加深色面字标与白色标语：当强调色本身偏亮（如白色单色主题）时，
    // 改以高雅石墨深渐变托底，避免亮底压白字标导致发糊。
    final top = isLightAccent
        ? Color.lerp(const Color(0xFF282B34), accent, .08)!
        : accent;
    final mid = isLightAccent
        ? const Color(0xFF1A1C24)
        : Color.lerp(accent, Colors.black, .28)!;
    final deep = isLightAccent
        ? const Color(0xFF0F1117)
        : Color.lerp(accent, Colors.black, .50)!;
    final glow = isLightAccent ? Colors.white : accent;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          // 三段：右上最亮，往下逐段压暗，到底部仍是认得出的主题色，不发黑。
          colors: [top, mid, deep],
          stops: const [0, .55, 1],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 一团主题色的光晕：让渐变有一点空间感，不抢旁边的表单。
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(.6, -.7),
                radius: 1.1,
                colors: [
                  glow.withValues(alpha: isLightAccent ? .10 : .30),
                  glow.withValues(alpha: 0),
                ],
              ),
            ),
          ),
          if (showWordmark)
            const Positioned(left: 24, right: 24, bottom: 32, child: BrandLockup()),
        ],
      ),
    );
  }
}
