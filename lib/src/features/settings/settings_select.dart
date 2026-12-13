import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import '../shared/press_scale.dart';

/// 设置行右侧的下拉：框里显示当前值，点开从下方展开选项列表。
///
/// ## 为什么自己写
///
/// 原来这里是 `shadcn_ui` 的 `ShadSelect`，只为这一个控件引入了整个库（连带
/// `lucide_icons_flutter`、`boxy`、`slang` 等一串间接依赖）和一层主题桥接
/// `shad_tokens.dart`。控件层统一到 Material 之后，Material 这边量过两个候选：
///
/// - `DropdownButton`：限宽后仍横向溢出 232 像素，把标题挤没了。
/// - `DropdownMenu`：锚点默认 56 高（尾随图标按钮占 48），设置行只有 42；
///   去掉尾随图标能降到 32，但那样就没有箭头，认不出是下拉。
///
/// 两个都画不出设计稿要的形态，所以按「Material 没有就自写」的规则写这一个：
/// 高度、宽度、配色全部走项目令牌，弹出层用 Material 的 [MenuAnchor]。
///
/// 外观对齐原来的 `ShadSelect`：框高 38、圆角、描边、16 像素的下箭头。
class SettingsSelect<T> extends StatelessWidget {
  const SettingsSelect({
    super.key,
    required this.value,
    required this.options,
    required this.label,
    required this.onSelected,
    this.enabled = true,
  });

  final T value;
  final List<T> options;
  final String Function(T value) label;
  final ValueChanged<T> onSelected;
  final bool enabled;

  /// 框的最小宽度：短选项（「1 秒」）也要有足够的点击区。
  static const double _minWidth = 120;

  /// 框的最大宽度。不限的话它按最宽选项的自然宽度撑开，把整行的标题挤出去
  /// （原来的 `ShadSelect` 也必须显式给 `maxWidth`，原因相同）。
  static const double _maxWidth = 240;

  /// 框高：设置行内容高 36、行高 42，38 是原来 `ShadSelect` 的实测高度。
  static const double _height = 38;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    // 菜单按内容的自然宽度展开，不被锚点的宽度约束。
    crossAxisUnconstrained: true,
    menuChildren: [
      for (final option in options)
        MenuItemButton(
          onPressed: enabled ? () => onSelected(option) : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _maxWidth),
            child: Text(label(option), overflow: TextOverflow.ellipsis),
          ),
        ),
    ],
    builder: (context, controller, child) => ConstrainedBox(
      constraints: const BoxConstraints(minWidth: _minWidth, maxWidth: _maxWidth),
      child: SizedBox(
        height: _height,
        child: Material(
          color: AppDesignTokens.fieldFillOf(context),
          borderRadius: BorderRadius.circular(AppRadius.md),
          // 框只有 38 高、按下的缩放锚点就在框中心，文字位移不到 1px。
          child: PressScale(
            enabled: enabled,
            feedbackRadius: BorderRadius.circular(AppRadius.md),
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.md),
              onTap: enabled
                  ? () => controller.isOpen ? controller.close() : controller.open()
                  : null,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  border: Border.all(color: AppDesignTokens.strokeOf(context)),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        label(value),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: AppDesignTokens.inkOf(context)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      Symbols.keyboard_arrow_down_rounded,
                      size: 16,
                      color: AppDesignTokens.inkSubtleOf(context),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
