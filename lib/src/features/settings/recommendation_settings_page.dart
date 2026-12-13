import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/loading_indicators.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../shared/press_scale.dart';
import 'settings_card_list.dart';
import 'settings_controller.dart';
import 'settings_sub_page.dart';
import '../../core/app_dialog.dart';
import '../shared/app_top_bar.dart';

class RecommendationSettingsPage extends ConsumerStatefulWidget {
  const RecommendationSettingsPage({super.key});

  @override
  ConsumerState<RecommendationSettingsPage> createState() => _RecommendationSettingsPageState();
}

class _RecommendationSettingsPageState extends ConsumerState<RecommendationSettingsPage> {
  /// 二级页在右侧内容区里切换显示，而不是 push 一个全屏路由（见 [SettingsSubPageScope]）。
  String? _subPage;

  @override
  Widget build(BuildContext context) {
    if (_subPage == 'titles') return SettingsSubPageScope(onBack: () => setState(() => _subPage = null), child: const VideoTitleFilterPage());
    if (_subPage == 'authors') return SettingsSubPageScope(onBack: () => setState(() => _subPage = null), child: const AuthorFilterPage());
    if (_subPage == 'tags') return SettingsSubPageScope(onBack: () => setState(() => _subPage = null), child: const VideoTagFilterPage());
    final settings = ref.watch(settingsProvider).valueOrNull;
    if (settings == null) return const Scaffold(body: Center(child: M3EContainedLoadingIndicator()));
    final controller = ref.read(settingsProvider.notifier);
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppTopBar(leading: settingsSubPageBack(context), title: Text(l10n.recommendationFilters)),
      body: SettingsSubPageBody(child: ListView(
        children: [
          SettingsCardList(
            title: l10n.filters,
            children: [
              SettingsCardItem(title: l10n.videoTitleKeywordFilter, subtitle: l10n.videoTitleKeywordFilterDescription, leading: const Icon(Symbols.title_rounded), trailing: const Icon(Symbols.chevron_right_rounded), onTap: () => setState(() => _subPage = 'titles')),
              SettingsMenuItem(title: l10n.minimumVideoDuration, leading: const Icon(Symbols.timer_rounded), value: settings.minimumVideoDurationSeconds, options: const [0, 30, 60, 90, 120, -1], label: (value) => value == -1 ? l10n.custom : value == 0 ? l10n.noFilter : l10n.seconds(value), onSelected: (value) => _selectCustom(context, value, settings.minimumVideoDurationSeconds, (result) => controller.saveChanges((current) => current.copyWith(minimumVideoDurationSeconds: result)))),
              SettingsMenuItem(title: l10n.minimumVideoViews, leading: const Icon(Symbols.visibility_rounded), value: settings.minimumVideoViews, options: const [0, 50, 100, 500, 1000, -1], label: (value) => value == -1 ? l10n.custom : value == 0 ? l10n.noFilter : '$value', onSelected: (value) => _selectCustom(context, value, settings.minimumVideoViews, (result) => controller.saveChanges((current) => current.copyWith(minimumVideoViews: result)))),
              SettingsCardItem(title: l10n.authorFilter, subtitle: l10n.authorFilterDescription, leading: const Icon(Symbols.person_off_rounded), trailing: const Icon(Symbols.chevron_right_rounded), onTap: () => setState(() => _subPage = 'authors')),
              SettingsCardItem(title: l10n.videoTagFilter, subtitle: l10n.videoTagFilterDescription, leading: const Icon(Symbols.label_off_rounded), trailing: const Icon(Symbols.chevron_right_rounded), onTap: () => setState(() => _subPage = 'tags')),
              SettingsCardItem(title: l10n.exemptSubscribedAuthors, subtitle: l10n.exemptSubscribedAuthorsDescription, leading: const Icon(Symbols.person_add_rounded), trailing: Switch(value: settings.exemptSubscribedAuthors, onChanged: (value) => controller.saveChanges((current) => current.copyWith(exemptSubscribedAuthors: value)))),
              SettingsCardItem(title: l10n.applyFiltersToRelated, subtitle: l10n.applyFiltersToRelatedDescription, leading: const Icon(Symbols.video_library_rounded), trailing: Switch(value: settings.applyRecommendationFiltersToRelated, onChanged: (value) => controller.saveChanges((current) => current.copyWith(applyRecommendationFiltersToRelated: value)))),
              SettingsCardItem(title: l10n.applyFiltersToSearch, subtitle: l10n.applyFiltersToSearchDescription, leading: const Icon(Symbols.manage_search_rounded), trailing: Switch(value: settings.applyRecommendationFiltersToSearch, onChanged: (value) => controller.saveChanges((current) => current.copyWith(applyRecommendationFiltersToSearch: value)))),
            ],
          ),
        ],
      )),
    );
  }

  Future<void> _selectCustom(BuildContext context, int value, int current, ValueChanged<int> onSelected) async {
    if (value != -1) {
      onSelected(value);
      return;
    }
    final result = await showCustomValueDialog(context, initialValue: current == 0 ? '' : '$current');
    if (result != null && result >= 0) onSelected(result);
  }
}

/// 「自定义数值」弹窗：选了「自定义」之后让用户填一个具体的非负整数。
///
/// 公开给界面布局页用 —— 推荐流的几项设置现在也平铺在那里，
/// 两处选「自定义」时走同一个弹窗，不各写一份。
Future<int?> showCustomValueDialog(BuildContext context, {required String initialValue}) =>
    showAppDialog<int>(context: context, builder: (_) => _CustomValueDialog(initialValue: initialValue));

class _CustomValueDialog extends StatefulWidget {
  const _CustomValueDialog({required this.initialValue});
  final String initialValue;

  @override
  State<_CustomValueDialog> createState() => _CustomValueDialogState();
}

class _CustomValueDialogState extends State<_CustomValueDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initialValue);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AlertDialog(
      title: Text(l10n.custom),
      content: TextField(controller: _controller, autofocus: true, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: l10n.value)),
      actions: [
        PressScale(child: TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel))),
        PressScale(child: FilledButton(onPressed: () => Navigator.pop(context, int.tryParse(_controller.text.trim())), child: Text(l10n.save))),
      ],
    );
  }
}

class VideoTitleFilterPage extends ConsumerWidget {
  const VideoTitleFilterPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => _StringFilterPage(title: AppLocalizations.of(context)!.videoTitleKeywordFilter, label: AppLocalizations.of(context)!.keyword, values: ref.watch(settingsProvider).valueOrNull?.blockedVideoTitleKeywords ?? const [], onChanged: (values) => ref.read(settingsProvider.notifier).saveChanges((current) => current.copyWith(blockedVideoTitleKeywords: values)));
}

class AuthorFilterPage extends ConsumerWidget {
  const AuthorFilterPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => _StringFilterPage(title: AppLocalizations.of(context)!.authorFilter, label: AppLocalizations.of(context)!.author, values: ref.watch(settingsProvider).valueOrNull?.blockedAuthors ?? const [], onChanged: (values) => ref.read(settingsProvider.notifier).saveChanges((current) => current.copyWith(blockedAuthors: values)));
}

class VideoTagFilterPage extends ConsumerWidget {
  const VideoTagFilterPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => _StringFilterPage(title: AppLocalizations.of(context)!.videoTagFilter, label: AppLocalizations.of(context)!.tag, values: ref.watch(settingsProvider).valueOrNull?.blockedVideoTags ?? const [], onChanged: (values) => ref.read(settingsProvider.notifier).saveChanges((current) => current.copyWith(blockedVideoTags: values)));
}

class _StringFilterPage extends StatefulWidget {
  const _StringFilterPage({required this.title, required this.label, required this.values, required this.onChanged});
  final String title;
  final String label;
  final List<String> values;
  final ValueChanged<List<String>> onChanged;

  @override
  State<_StringFilterPage> createState() => _StringFilterPageState();
}

class _StringFilterPageState extends State<_StringFilterPage> {
  final _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppTopBar(leading: settingsSubPageBack(context), title: Text(widget.title)),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(controller: _input, textInputAction: TextInputAction.done, onSubmitted: (_) => _add(), decoration: InputDecoration(labelText: widget.label)),
              const SizedBox(height: 12),
              PressScale(child: FilledButton(onPressed: _add, child: Text(AppLocalizations.of(context)!.add))),
              const SizedBox(height: 16),
              Wrap(spacing: 8, runSpacing: 8, children: widget.values.map((value) => InputChip(label: Text(value), onDeleted: () => widget.onChanged(widget.values.where((item) => item != value).toList()))).toList()),
            ],
          ),
        ),
      );

  void _add() {
    final value = _input.text.trim();
    if (value.isEmpty || widget.values.contains(value)) return;
    widget.onChanged([...widget.values, value]);
    _input.clear();
  }
}
