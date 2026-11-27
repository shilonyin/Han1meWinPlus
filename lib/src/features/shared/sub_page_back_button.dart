import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'app_top_bar.dart';
import 'press_scale.dart';

/// 二级页面统一顶栏：左上角固定是 [SubPageBackButton]。
///
/// 位置由 [AppTopBar] 的 leading 槽定，外观与行为由 [SubPageBackButton] 定，
/// 所有二级页因此位置一致、外观一致、行为一致。
PreferredSizeWidget subPageAppBar(BuildContext context, {required Widget title, List<Widget>? actions}) =>
    AppTopBar(leading: const SubPageBackButton(), title: title, actions: actions);

/// 二级页面左上角统一的返回键：外观与行为只在这里定义。
///
/// 行为：能返回就回上一页；栈里没有上一页（深链直达）时回首页，不把用户留在无路可退的页面里。
class SubPageBackButton extends StatelessWidget {
  const SubPageBackButton({super.key});

  @override
  Widget build(BuildContext context) => PressScale(
        child: IconButton(
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          icon: const Icon(Symbols.arrow_back_rounded),
          onPressed: () {
            if (Navigator.of(context).canPop()) {
              Navigator.of(context).maybePop();
              return;
            }
            GoRouter.maybeOf(context)?.go('/');
          },
        ),
      );
}
