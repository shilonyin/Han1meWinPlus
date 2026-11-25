import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// 品牌锁标：粉色标 + 字标，按主题选资源。
///
/// 字标的颜色是 SVG 里写死的。深色主题那份是浅钢蓝（压深底才清楚），
/// 原样放到浅色主题的白色顶栏上只有约 3:1；浅色主题改用字标同色相压深后的那份。
class AppLogoLockup extends StatelessWidget {
  const AppLogoLockup({super.key, this.width, this.height, this.semanticsLabel});

  final double? width;
  final double? height;
  final String? semanticsLabel;

  /// 深色主题用的锁标（浅色字标）。
  static const darkAsset = 'assets/logo_lockup.svg';

  /// 浅色主题用的锁标（深色字标）。
  static const lightAsset = 'assets/logo_lockup_light.svg';

  static String assetFor(Brightness brightness) =>
      brightness == Brightness.dark ? darkAsset : lightAsset;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    assetFor(Theme.of(context).brightness),
    width: width,
    height: height,
    fit: BoxFit.contain,
    semanticsLabel: semanticsLabel,
  );
}
