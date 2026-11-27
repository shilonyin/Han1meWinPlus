import 'package:flutter/material.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import '../../../l10n/app_localizations.dart';

/// 品牌字标：标志图、白色的字名和一句标语。压在深色面上用。
///
/// 字名在这里排成白色：现成字标资源里的浅钢蓝是给深色主题的页面底色用的，压在主题色上会发闷；
/// 整张字标染白又会把标志的镂空填成实心块。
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
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  child: Image.asset('assets/logo.png', width: 28, height: 28, excludeFromSemantics: true),
                ),
                const SizedBox(width: 8),
                Text(
                  AppLocalizations.of(context)!.appTitle,
                  maxLines: 1,
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: Colors.white),
                ),
              ],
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
    final deep = Color.lerp(AppDesignTokens.accentDeep, Colors.black, .50)!;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          // 三段：右上最亮，往下逐段压暗，到底部仍是认得出的主题色，不发黑。
          colors: [AppDesignTokens.accentDeep, Color.lerp(AppDesignTokens.accentDeep, Colors.black, .28)!, deep],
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
                colors: [AppDesignTokens.accent.withValues(alpha: .30), AppDesignTokens.accent.withValues(alpha: 0)],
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
