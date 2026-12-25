import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/app_design_tokens.dart';
import '../../../l10n/app_localizations.dart';
import '../../core/app_radius.dart';
import 'hero_theme.dart';
import 'press_scale.dart';

/// hero 上的玻璃搜索框：半透明白底 + 白字白图标，与首页 `_HomeSearchField` 同款质感。
/// 用于深色 hero 背景上；普通页面仍用 `_SearchInput`（不透明底 + 自适应墨色）。
class HeroGlassSearchField extends StatelessWidget {
  const HeroGlassSearchField({
    required this.controller,
    required this.focusNode,
    required this.hintText,
    required this.onSubmitted,
    required this.onClear,
    this.onChanged,
    super.key,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hintText;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: MediaQuery.textScalerOf(context).scale(20).clamp(20.0, 40.0) + 28,
    width: double.infinity,
    child: TextField(
      controller: controller,
      focusNode: focusNode,
      textInputAction: TextInputAction.search,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      style: TextStyle(fontSize: 14, color: heroInkOf(context)),
      decoration: InputDecoration(
        isDense: true,
        hintText: hintText,
        hintStyle: TextStyle(fontSize: 14, color: heroInkSubtleOf(context)),
        filled: true,
        fillColor: heroFieldFillOf(context),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 12,
        ),
        prefixIcon: Icon(
          Symbols.search_rounded,
          size: 18,
          color: heroInkSubtleOf(context),
        ),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 44,
          minHeight: 48,
        ),
        suffixIcon: ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (context, value, _) => value.text.isEmpty
              ? const SizedBox(width: 12)
              : PressScale(
                  child: IconButton(
                    iconSize: 18,
                    tooltip:
                        AppLocalizations.of(context)?.clear ??
                        MaterialLocalizations.of(context).closeButtonTooltip,
                    onPressed: () {
                      onClear();
                      focusNode.requestFocus();
                    },
                    icon: Icon(
                      Symbols.close_rounded,
                      color: heroInkSubtleOf(context),
                    ),
                  ),
                ),
        ),
        suffixIconConstraints: const BoxConstraints(minHeight: 48),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: heroFieldBorderOf(context)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: heroFieldBorderOf(context)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(
            color: AppDesignTokens.accentOf(context),
            width: 1.5,
          ),
        ),
      ),
    ),
  );
}
