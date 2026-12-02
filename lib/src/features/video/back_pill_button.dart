import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/app_radius.dart';
import '../shared/hero_theme.dart';
import '../shared/press_scale.dart';

/// 详情页左上角的「← 返回」胶囊（圆角 pill + 箭头 + 文字），与参考实现一致。
class BackPillButton extends StatelessWidget {
  const BackPillButton({required this.onTap, super.key});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => PressScale(
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.pill),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              // 胶囊压在 hero 上，底色必须不透明，文字的对比度才不跟着封面走：
              // 深色是深灰胶囊 + 白字，浅色是白胶囊 + 墨字（与 hero 信息胶囊同一套）。
              color: heroChipFillOf(context),
              borderRadius: BorderRadius.circular(AppRadius.pill),
              // 浅色 hero 偏白，白胶囊要靠一圈细边立住轮廓；深色下不需要。
              border: heroIsDark(context)
                  ? null
                  : Border.all(color: heroFieldBorderOf(context)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Symbols.arrow_back_rounded, size: 18, color: heroInkOf(context)),
                const SizedBox(width: 8),
                Text(
                  '返回',
                  style: TextStyle(
                    color: heroInkOf(context),
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}
