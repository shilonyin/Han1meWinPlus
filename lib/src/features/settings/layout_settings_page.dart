import 'package:flutter/material.dart';
import '../../core/loading_indicators.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import 'home_categories_page.dart';
import 'recommendation_settings_page.dart';
import 'settings_controller.dart';
import 'settings_card_list.dart';
import 'settings_sub_page.dart';
import 'settings_pane_scope.dart';

class LayoutSettingsPage extends ConsumerStatefulWidget {
  const LayoutSettingsPage({super.key});

  @override
  ConsumerState<LayoutSettingsPage> createState() => _LayoutSettingsPageState();
}

class _LayoutSettingsPageState extends ConsumerState<LayoutSettingsPage> {
  /// 二级页在右侧内容区里切换显示，而不是 push 一个全屏路由（见 [SettingsSubPageScope]）。
  String? _subPage;

  @override
  Widget build(BuildContext context) {
    if (_subPage == 'home-categories') {
      return SettingsSubPageScope(
        onBack: () => setState(() => _subPage = null),
        child: const HomeCategoriesPage(),
      );
    }
    // 三个过滤编辑页：平铺后它们从这一页直接进入，不再经过推荐流设置页。
    if (_subPage == 'titles') {
      return SettingsSubPageScope(
        onBack: () => setState(() => _subPage = null),
        child: const VideoTitleFilterPage(),
      );
    }
    if (_subPage == 'authors') {
      return SettingsSubPageScope(
        onBack: () => setState(() => _subPage = null),
        child: const AuthorFilterPage(),
      );
    }
    if (_subPage == 'tags') {
      return SettingsSubPageScope(
        onBack: () => setState(() => _subPage = null),
        child: const VideoTagFilterPage(),
      );
    }
    final settings = ref.watch(settingsProvider).valueOrNull;
    if (settings == null) {
      return const Scaffold(
        body: Center(child: M3EContainedLoadingIndicator()),
      );
    }
    final l10n = AppLocalizations.of(context)!;
    final controller = ref.read(settingsProvider.notifier);
    return Scaffold(
      appBar: embeddedInSettingsPanes(context)
          ? null
          : AppBar(title: Text(l10n.interfaceLayout)),
      body: SettingsSubPageBody(child: ListView(
        children: [
          SettingsCardList(
            title: l10n.general,
            children: [
              SettingsCardItem(
                title: l10n.homeQuickCategories,
                subtitle: l10n.homeQuickCategoriesDescription,
                trailing: const Icon(Symbols.chevron_right_rounded),
                onTap: () => setState(() => _subPage = 'home-categories'),
              ),
            ],
          ),
          // 推荐流筛选原来是一个跳转行，点进去才是设置 —— 这一页只有两行内容，
          // 下半屏全空着，用户还要多点一次才看得到这些开关。
          // 现在把能直接调的四项平铺在这里，整页填满、少点一次。
          // 三个关键词 / 作者 / 标签的过滤页各是一个独立的编辑页（内容是一串可增删的词条），
          // 平铺进来会把这一页撑得很长，仍保留为跳转行。
          SettingsCardList(
            title: l10n.recommendationFilters,
            children: [
              SettingsMenuItem(
                title: l10n.minimumVideoDuration,
                value: settings.minimumVideoDurationSeconds,
                options: const [0, 30, 60, 90, 120, -1],
                label: (value) => value == -1
                    ? l10n.custom
                    : value == 0
                    ? l10n.noFilter
                    : l10n.seconds(value),
                onSelected: (value) => _selectCustomInt(
                  context,
                  value,
                  settings.minimumVideoDurationSeconds,
                  (result) => controller.saveChanges(
                    (current) =>
                        current.copyWith(minimumVideoDurationSeconds: result),
                  ),
                ),
              ),
              SettingsMenuItem(
                title: l10n.minimumVideoViews,
                value: settings.minimumVideoViews,
                options: const [0, 50, 100, 500, 1000, -1],
                label: (value) => value == -1
                    ? l10n.custom
                    : value == 0
                    ? l10n.noFilter
                    : '$value',
                onSelected: (value) => _selectCustomInt(
                  context,
                  value,
                  settings.minimumVideoViews,
                  (result) => controller.saveChanges(
                    (current) => current.copyWith(minimumVideoViews: result),
                  ),
                ),
              ),
              SettingsCardItem(
                title: l10n.videoTitleKeywordFilter,
                subtitle: l10n.videoTitleKeywordFilterDescription,
                trailing: const Icon(Symbols.chevron_right_rounded),
                onTap: () => setState(() => _subPage = 'titles'),
              ),
              SettingsCardItem(
                title: l10n.authorFilter,
                subtitle: l10n.authorFilterDescription,
                trailing: const Icon(Symbols.chevron_right_rounded),
                onTap: () => setState(() => _subPage = 'authors'),
              ),
              SettingsCardItem(
                title: l10n.videoTagFilter,
                subtitle: l10n.videoTagFilterDescription,
                trailing: const Icon(Symbols.chevron_right_rounded),
                onTap: () => setState(() => _subPage = 'tags'),
              ),
              SettingsCardItem(
                title: l10n.exemptSubscribedAuthors,
                subtitle: l10n.exemptSubscribedAuthorsDescription,
                trailing: Switch(
                  value: settings.exemptSubscribedAuthors,
                  onChanged: (value) => controller.saveChanges(
                    (current) =>
                        current.copyWith(exemptSubscribedAuthors: value),
                  ),
                ),
              ),
              SettingsCardItem(
                title: l10n.applyFiltersToRelated,
                subtitle: l10n.applyFiltersToRelatedDescription,
                trailing: Switch(
                  value: settings.applyRecommendationFiltersToRelated,
                  onChanged: (value) => controller.saveChanges(
                    (current) => current.copyWith(
                      applyRecommendationFiltersToRelated: value,
                    ),
                  ),
                ),
              ),
              SettingsCardItem(
                title: l10n.applyFiltersToSearch,
                subtitle: l10n.applyFiltersToSearchDescription,
                trailing: Switch(
                  value: settings.applyRecommendationFiltersToSearch,
                  onChanged: (value) => controller.saveChanges(
                    (current) => current.copyWith(
                      applyRecommendationFiltersToSearch: value,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      )),
    );
  }

  /// 选「自定义」时弹一个输入框，让用户填具体的数值。
  ///
  /// 与推荐流设置页里的同一个弹窗共用：那里的 `_CustomValueDialog` 是私有的，
  /// 所以这里通过公开的 [showCustomValueDialog] 调用，不复制一份弹窗实现。
  Future<void> _selectCustomInt(
    BuildContext context,
    int value,
    int current,
    ValueChanged<int> onSelected,
  ) async {
    if (value != -1) {
      onSelected(value);
      return;
    }
    final result = await showCustomValueDialog(
      context,
      initialValue: current == 0 ? '' : '$current',
    );
    if (result != null && result >= 0) onSelected(result);
  }
}
