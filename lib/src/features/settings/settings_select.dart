import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import '../../core/app_motion.dart';
import '../shared/press_scale.dart';

/// 锚点限宽，菜单独立测量，长选项能在弹层内换行。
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

  @override
  Widget build(BuildContext context) {
    final accent = AppDesignTokens.accentOf(context);
    final radius = BorderRadius.circular(AppRadius.sm);
    final interactive = enabled && options.isNotEmpty;
    return MenuAnchor(
      crossAxisUnconstrained: true,
      alignmentOffset: const Offset(0, 4),
      style: MenuStyle(
        visualDensity: VisualDensity.standard,
        minimumSize: const WidgetStatePropertyAll(Size(_minWidth, 0)),
        backgroundColor: WidgetStatePropertyAll(
          AppDesignTokens.surfaceRaisedOf(context),
        ),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(4)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
            side: BorderSide(color: AppDesignTokens.strokeOf(context)),
          ),
        ),
      ),
      menuChildren: [
        for (final option in options)
          Semantics(
            selected: option == value,
            child: MenuItemButton(
              style: MenuItemButton.styleFrom(
                minimumSize: const Size(_minWidth - 8, 40),
                shape: RoundedRectangleBorder(borderRadius: radius),
                foregroundColor: option == value
                    ? accent
                    : AppDesignTokens.inkOf(context),
                backgroundColor: option == value
                    ? accent.withValues(alpha: .10)
                    : null,
              ),
              leadingIcon: option == value
                  ? const Icon(Symbols.check_rounded, size: 18)
                  : const SizedBox.square(dimension: 18),
              onPressed: interactive ? () => onSelected(option) : null,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: _maxWidth),
                child: Text(label(option)),
              ),
            ),
          ),
      ],
      builder: (context, controller, child) {
        final open = controller.isOpen;
        final duration = motionDuration(context, AppMotion.brief);
        return Semantics(
          expanded: open,
          button: true,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: _minWidth,
              maxWidth: _maxWidth,
              minHeight: 36,
            ),
            child: PressScale(
              scale: .98,
              enabled: interactive,
              child: Material(
                color: AppDesignTokens.fieldFillOf(context),
                borderRadius: radius,
                child: InkWell(
                  borderRadius: radius,
                  onTap: interactive
                      ? () => open ? controller.close() : controller.open()
                      : null,
                  child: AnimatedContainer(
                    duration: duration,
                    decoration: BoxDecoration(
                      borderRadius: radius,
                      border: Border.all(
                        color: open
                            ? accent
                            : AppDesignTokens.strokeOf(context),
                      ),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Text(
                            label(value),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: interactive
                                  ? AppDesignTokens.inkOf(context)
                                  : Theme.of(context).disabledColor,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        AnimatedRotation(
                          turns: open ? .5 : 0,
                          duration: duration,
                          curve: AppMotion.settle,
                          child: Icon(
                            Symbols.keyboard_arrow_down_rounded,
                            size: 18,
                            color: open
                                ? accent
                                : AppDesignTokens.inkSubtleOf(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
