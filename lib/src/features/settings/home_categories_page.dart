import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../data/assets/search_option_catalog.dart';
import '../../domain/models/video.dart';
import '../explore/explore_controller.dart';
import '../explore/home_categories.dart';
import '../shared/ink_action.dart';
import 'settings_controller.dart';

class HomeCategoriesEditor extends ConsumerStatefulWidget {
  const HomeCategoriesEditor({super.key});

  @override
  ConsumerState<HomeCategoriesEditor> createState() =>
      _HomeCategoriesEditorState();
}

class _HomeCategoriesEditorState extends ConsumerState<HomeCategoriesEditor> {
  bool _loadRequested = false;

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider).valueOrNull;
    if (settings == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context)!;
    final catalog = ref.watch(searchOptionCatalogProvider).valueOrNull;
    final locale = searchOptionLocaleKey(Localizations.localeOf(context));
    // 直接打开设置时只读本地顺序，不因展开排序控件就启动首页网络请求。
    final feed = _loadRequested || ref.exists(homeSectionsProvider)
        ? ref.watch(homeSectionsProvider)
        : null;
    final sections = {
      for (final section
          in feed?.valueOrNull?.sections ?? const <HomeSection>[])
        if (section.title.isNotEmpty) section.title: section,
    };
    String label(String name) => localizedHomeSectionTitle(
      sections[name] ?? HomeSection(title: name, videos: const []),
      catalog,
      locale,
      l10n: l10n,
    );

    final selected = homeCategoryOrder(settings)
        .where((name) => sections.isEmpty || sections.containsKey(name))
        .toSet()
        .toList();
    final available = sections.keys
        .where((name) => !selected.contains(name))
        .toList();
    final full = selected.length >= maxHomeQuickCategories;
    final replaceTargets = full
        ? selected.map(label).toList()
        : const <String>[];
    final controller = ref.read(settingsProvider.notifier);
    void save(List<String> order) => controller.saveChanges(
      (current) => current.copyWith(
        homeQuickCategories: order,
        homeQuickCategoriesCustomized: true,
      ),
    );
    void reset() => controller.saveChanges(
      (current) => current.copyWith(
        homeQuickCategories: const [],
        homeQuickCategoriesCustomized: false,
      ),
    );

    final orderHeader = _Heading(
      title: l10n.homeQuickCategories,
      hint: selected.isEmpty
          ? l10n.homeQuickCategoriesEmpty
          : l10n.homeQuickCategoriesDescription,
      action: InkAction(
        onTap: settings.homeQuickCategoriesCustomized ? reset : null,
        color: settings.homeQuickCategoriesCustomized
            ? AppDesignTokens.accentOf(context)
            : Theme.of(context).disabledColor,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Text(
            l10n.homeQuickCategoriesReset,
            style: const TextStyle(fontSize: 13),
          ),
        ),
      ),
    );
    final choiceHeader = _Heading(
      title: l10n.homeQuickCategoriesAvailable,
      action: sections.isEmpty && feed?.isLoading != true
          ? _RowAction(
              tooltip: l10n.refresh,
              icon: Symbols.refresh_rounded,
              onTap: () {
                if (feed == null) {
                  setState(() => _loadRequested = true);
                } else {
                  ref.invalidate(homeSectionsProvider);
                }
              },
            )
          : null,
      hint: sections.isEmpty
          ? l10n.homeQuickCategoriesNeedsNetwork
          : available.isEmpty
          ? l10n.homeQuickCategoriesAllAdded
          : full
          ? l10n.homeQuickCategoriesFull(maxHomeQuickCategories)
          : l10n.homeQuickCategoriesHint(maxHomeQuickCategories),
    );
    final order = selected.isEmpty
        ? const SizedBox.shrink()
        : _OrderList(names: selected, label: label, onChanged: save);
    final choices = [
      for (final name in available)
        _CategoryChoice(
          key: ValueKey(name),
          name: label(name),
          replaceTargets: replaceTargets,
          onPick: (index) {
            final next = [...selected];
            if (index == null) {
              next.add(name);
            } else {
              next[index] = name;
            }
            save(next);
          },
        ),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 候选项每行放一至两个，尽量和已选分类等高。数量悬殊时改为上下排布。
          final count = choices.length;
          final rows = selected.length;
          final paired =
              !AppResponsive.isCompact(constraints.maxWidth) &&
              rows > 0 &&
              count >= rows &&
              count <= rows * 2;
          if (paired) {
            return Column(
              children: [
                _Pair(orderHeader, choiceHeader),
                _Pair(order, _Choices(items: choices, rows: rows)),
              ],
            );
          }
          final columns =
              (constraints.maxWidth / AppResponsive.scaled(context, 168))
                  .floor()
                  .clamp(1, 4);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              orderHeader,
              order,
              if (selected.isNotEmpty) const SizedBox(height: 12),
              choiceHeader,
              if (choices.isNotEmpty)
                _Choices(items: choices, rows: (count / columns).ceil()),
            ],
          );
        },
      ),
    );
  }
}

class _Pair extends StatelessWidget {
  const _Pair(this.left, this.right);
  final Widget left;
  final Widget right;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(child: left),
      const SizedBox(width: 24),
      Expanded(child: right),
    ],
  );
}

class _Choices extends StatelessWidget {
  const _Choices({required this.items, required this.rows});

  final List<Widget> items;
  final int rows;

  @override
  Widget build(BuildContext context) {
    final perRow = items.length ~/ rows;
    final extra = items.length % rows;
    var cursor = 0;
    return Column(
      children: [
        for (var i = 0; i < rows; i++) ...[
          if (i > 0) const SizedBox(height: 4),
          Row(
            children: [
              for (
                var j = 0;
                j < perRow + (i >= rows - extra ? 1 : 0);
                j++
              ) ...[
                if (j > 0) const SizedBox(width: 8),
                Expanded(child: items[cursor++]),
              ],
            ],
          ),
        ],
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading({required this.title, required this.hint, this.action});

  final String title;
  final String hint;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 32),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: AppDesignTokens.inkOf(context),
                ),
              ),
            ),
            if (action != null) action!,
          ],
        ),
      ),
      Text(
        hint,
        style: TextStyle(
          fontSize: 13,
          color: AppDesignTokens.inkSubtleOf(context),
        ),
      ),
      const SizedBox(height: 12),
    ],
  );
}

double _rowHeight(BuildContext context) =>
    AppResponsive.scaled(context, 40).clamp(36.0, double.infinity);

class _OrderList extends StatelessWidget {
  const _OrderList({
    required this.names,
    required this.label,
    required this.onChanged,
  });

  final List<String> names;
  final String Function(String) label;
  final ValueChanged<List<String>> onChanged;

  void _move(int from, int to) {
    if (from == to) return;
    final next = [...names];
    next.insert(to, next.removeAt(from));
    onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final words = WidgetsLocalizations.of(context);
    final l10n = AppLocalizations.of(context)!;
    final muted = AppDesignTokens.inkSubtleOf(context);
    final height = _rowHeight(context);
    return ReorderableListView.builder(
      shrinkWrap: true,
      primary: false,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      padding: EdgeInsets.zero,
      itemExtent: height + 4,
      itemCount: names.length,
      onReorderItem: _move,
      proxyDecorator: (child, index, animation) =>
          Material(type: MaterialType.transparency, child: child),
      itemBuilder: (context, index) {
        final title = label(names[index]);
        return Padding(
          key: ValueKey(names[index]),
          padding: const EdgeInsets.only(bottom: 4),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: AppDesignTokens.fieldFillOf(context),
              borderRadius: AppRadius.all(AppRadius.sm),
            ),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox.expand(
                    child: ReorderableDragStartListener(
                      enabled: names.length > 1,
                      index: index,
                      child: MouseRegion(
                        cursor: names.length > 1
                            ? SystemMouseCursors.grab
                            : MouseCursor.defer,
                        child: Row(
                          children: [
                            const SizedBox(width: 12),
                            Text(
                              '${index + 1}',
                              style: TextStyle(
                                fontSize: 13,
                                color: muted,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  color: AppDesignTokens.inkOf(context),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                _RowAction(
                  tooltip: words.reorderItemUp,
                  icon: Symbols.keyboard_arrow_up_rounded,
                  onTap: index == 0 ? null : () => _move(index, index - 1),
                ),
                _RowAction(
                  tooltip: words.reorderItemDown,
                  icon: Symbols.keyboard_arrow_down_rounded,
                  onTap: index == names.length - 1
                      ? null
                      : () => _move(index, index + 1),
                ),
                SizedBox(
                  height: 16,
                  child: VerticalDivider(
                    width: 12,
                    color: AppDesignTokens.dividerOf(context),
                  ),
                ),
                _RowAction(
                  tooltip: l10n.homeQuickCategoriesRemove,
                  icon: Symbols.close_rounded,
                  onTap: () => onChanged([...names]..removeAt(index)),
                  remove: true,
                ),
                const SizedBox(width: 4),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _RowAction extends StatelessWidget {
  const _RowAction({
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.remove = false,
  });
  final String tooltip;
  final IconData icon;
  final VoidCallback? onTap;
  final bool remove;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    waitDuration: AppMotion.tooltipDelay,
    child: InkAction(
      onTap: onTap,
      color: onTap == null
          ? AppDesignTokens.inkSubtleOf(context).withValues(alpha: .32)
          : AppDesignTokens.inkSubtleOf(context),
      hoverColor: remove ? Theme.of(context).colorScheme.error : null,
      child: SizedBox.square(
        dimension: 36,
        child: Icon(icon, size: remove ? 16 : 20),
      ),
    ),
  );
}

class _CategoryChoice extends StatelessWidget {
  const _CategoryChoice({
    super.key,
    required this.name,
    required this.replaceTargets,
    required this.onPick,
  });
  final String name;
  final List<String> replaceTargets;
  final ValueChanged<int?> onPick;

  @override
  Widget build(BuildContext context) {
    final replace = replaceTargets.isNotEmpty;
    Widget action(VoidCallback onTap) => InkAction(
      onTap: onTap,
      radius: AppRadius.sm,
      color: AppDesignTokens.inkOf(context),
      child: Container(
        height: _rowHeight(context),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: AppDesignTokens.fieldFillOf(context).withValues(alpha: .48),
          borderRadius: AppRadius.all(AppRadius.sm),
          border: Border.all(color: AppDesignTokens.dividerOf(context)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14),
              ),
            ),
            const SizedBox(width: 6),
            Icon(
              replace ? Symbols.swap_horiz_rounded : Symbols.add_rounded,
              size: 18,
              color: AppDesignTokens.inkSubtleOf(context),
            ),
          ],
        ),
      ),
    );
    if (!replace) return action(() => onPick(null));
    return MenuAnchor(
      alignmentOffset: const Offset(0, 4),
      style: MenuStyle(
        alignment: Alignment.bottomLeft,
        backgroundColor: WidgetStatePropertyAll(
          AppDesignTokens.surfaceRaisedOf(context),
        ),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(4)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            side: BorderSide(color: AppDesignTokens.strokeOf(context)),
            borderRadius: AppRadius.all(AppRadius.md),
          ),
        ),
      ),
      menuChildren: [
        for (final (index, target) in replaceTargets.indexed)
          MenuItemButton(
            style: MenuItemButton.styleFrom(
              minimumSize: const Size(160, 40),
              shape: RoundedRectangleBorder(
                borderRadius: AppRadius.all(AppRadius.sm),
              ),
            ),
            leadingIcon: Text(
              '${index + 1}',
              style: TextStyle(color: AppDesignTokens.inkSubtleOf(context)),
            ),
            onPressed: () => onPick(index),
            child: Text(target),
          ),
      ],
      builder: (context, controller, child) => action(
        controller.isOpen ? controller.close : () => controller.open(),
      ),
    );
  }
}
