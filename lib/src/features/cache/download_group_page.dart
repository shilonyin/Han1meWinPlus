import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../../data/local/download_repository.dart';
import '../../domain/models/download.dart';
import '../settings/settings_card_list.dart';
import '../shared/press_scale.dart';
import 'cache_format.dart';
import '../../core/app_dialog.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';

/// 打开分组设置弹窗。
///
/// [groupId] 为 null 表示新建分组，否则编辑该分组。
/// 原来是一个整页路由（`/cache/groups/...`），但内容只有「名称 + 排序 + 删除」三项，
/// 整页铺开大片留白、跳转还打断上下文，改成弹窗后就地编辑。
Future<String?> showGroupEditor(
  BuildContext context,
  WidgetRef ref, {
  String? groupId,
}) async {
  final state = ref.read(downloadProvider).valueOrNull;
  final group = groupId == null
      ? null
      : state?.groups.where((item) => item.id == groupId).firstOrNull;
  // 分组已经被删掉时不再弹空壳。
  if (groupId != null && group == null) return null;
  if (!context.mounted) return null;
  return showAppDialog<String>(
    context: context,
    builder: (context) => _GroupEditorDialog(group: group),
  );
}

Future<bool> moveCachedVideos(
  BuildContext context,
  WidgetRef ref,
  Set<String> ids, {
  String? fromGroup,
}) async {
  final groups = ref.read(downloadProvider).requireValue.groups;
  final l10n = AppLocalizations.of(context)!;
  final choice = await showAppDialog<String>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(l10n.cacheMoveToGroup),
      children: [
        for (final group in groups)
          if (group.id != 'default' && group.id != fromGroup)
            PressScale(
              child: SimpleDialogOption(
                onPressed: () => Navigator.pop(context, group.id),
                child: Row(
                  children: [
                    Icon(
                      Symbols.folder_rounded,
                      size: 20,
                      color: AppDesignTokens.accentOf(context),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        group.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        PressScale(
          child: SimpleDialogOption(
            onPressed: () => Navigator.pop(context, ''),
            child: Row(
              children: [
                const Icon(Symbols.create_new_folder_rounded),
                const SizedBox(width: 12),
                Flexible(child: Text(l10n.createGroup)),
              ],
            ),
          ),
        ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return false;
  final target = choice.isEmpty ? await showGroupEditor(context, ref) : choice;
  if (target == null || !context.mounted) return false;
  await ref
      .read(downloadProvider.notifier)
      .moveTasks(ids, target, fromGroup: fromGroup);
  return true;
}

class _GroupEditorDialog extends ConsumerStatefulWidget {
  const _GroupEditorDialog({this.group});

  final DownloadGroup? group;

  @override
  ConsumerState<_GroupEditorDialog> createState() => _GroupEditorDialogState();
}

class _GroupEditorDialogState extends ConsumerState<_GroupEditorDialog> {
  late final TextEditingController nameController;
  late DownloadGroupSort sort;
  var saving = false;
  var duplicate = false;
  var initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (initialized) return;
    initialized = true;
    final group = widget.group;
    nameController = TextEditingController(
      text: group == null
          ? ''
          : localizedGroupName(group, AppLocalizations.of(context)!),
    );
    sort = group?.sort ?? DownloadGroupSort.defaultOrder;
  }

  @override
  void dispose() {
    nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final group = widget.group;
    // 默认分组是内置的「已缓存」，只允许改排序，不许改名或删除。
    final locked = group?.id == 'default';
    final canMerge =
        group != null &&
        !locked &&
        ref.watch(
          downloadProvider.select(
            (s) =>
                s.valueOrNull?.groups.any(
                  (g) => g.id != 'default' && g.id != group.id,
                ) ??
                false,
          ),
        );
    return Dialog(
      child: SizedBox(
        width: AppResponsive.scaled(context, 428).clamp(
          0.0,
          AppResponsive.contentWidthFor(MediaQuery.sizeOf(context).width),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                group == null ? l10n.createGroup : l10n.groupSettings,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 16),
              TextField(
                controller: nameController,
                autofocus: group == null,
                onSubmitted: (_) {
                  if (!saving) _save();
                },
                enabled: !locked && !saving,
                onChanged: (_) {
                  if (duplicate || group == null)
                    setState(() => duplicate = false);
                },
                decoration: InputDecoration(
                  labelText: l10n.groupName,
                  errorText: duplicate ? l10n.cacheGroupExists : null,
                  filled: true,
                  fillColor: AppDesignTokens.fieldFillOf(context),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    borderSide: BorderSide(
                      color: AppDesignTokens.strokeOf(context),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              SettingsCardList(
                children: [
                  SettingsMenuItem<DownloadGroupSort>(
                    title: l10n.sortOrder,
                    leading: const Icon(Symbols.sort_rounded),
                    value: sort,
                    options: DownloadGroupSort.values,
                    label: (value) => _sortLabel(value, l10n),
                    onSelected: (value) => setState(() => sort = value),
                  ),
                  if (canMerge)
                    SettingsCardItem(
                      title: l10n.cacheMergeGroups,
                      subtitle: l10n.cacheMergeHint,
                      leading: const Icon(Symbols.merge_rounded),
                      onTap: () => _merge(group, l10n),
                    ),
                  if (group != null && !locked)
                    SettingsCardItem(
                      title: l10n.deleteGroup,
                      subtitle: l10n.deleteGroupDescription,
                      leading: const Icon(Symbols.delete_rounded),
                      onTap: () => _delete(group, l10n),
                    ),
                ],
              ),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: 8,
                children: [
                  PressScale(
                    child: TextButton(
                      onPressed: saving ? null : () => Navigator.pop(context),
                      child: Text(l10n.cancel),
                    ),
                  ),
                  PressScale(
                    child: FilledButton(
                      onPressed:
                          saving ||
                              duplicate ||
                              (group == null &&
                                  nameController.text.trim().isEmpty)
                          ? null
                          : _save,
                      child: Text(l10n.save),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _sortLabel(DownloadGroupSort value, AppLocalizations l10n) =>
      switch (value) {
        DownloadGroupSort.defaultOrder => l10n.defaultValue,
        DownloadGroupSort.recentlyUpdated => l10n.recentlyUpdated,
        DownloadGroupSort.name => l10n.name,
      };

  Future<void> _merge(DownloadGroup group, AppLocalizations l10n) async {
    final others = ref
        .read(downloadProvider)
        .requireValue
        .groups
        .where((item) => item.id != group.id && item.id != 'default')
        .toList(growable: false);
    if (others.isEmpty) return;
    var target = others.first.id;
    final sources = {group.id};
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          scrollable: true,
          title: Text(l10n.cacheMergeGroups),
          content: SizedBox(
            width: AppResponsive.scaled(context, 380),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.cacheMergeHint),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  initialValue: target,
                  isExpanded: true,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  icon: const Icon(Symbols.keyboard_arrow_down_rounded),
                  decoration: InputDecoration(
                    labelText: l10n.cacheMergeTarget,
                    filled: true,
                    fillColor: AppDesignTokens.fieldFillOf(context),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      borderSide: BorderSide(
                        color: AppDesignTokens.strokeOf(context),
                      ),
                    ),
                  ),
                  items: [
                    for (final item in others)
                      DropdownMenuItem(
                        value: item.id,
                        child: Text(
                          item.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (id) {
                    if (id == null) return;
                    update(() {
                      target = id;
                      sources.remove(id);
                    });
                  },
                ),
                const SizedBox(height: 12),
                for (final item in [group, ...others])
                  if (item.id != target)
                    Theme(
                      data: Theme.of(context).copyWith(hoverColor: Colors.transparent),
                      child: CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          item.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        value: sources.contains(item.id),
                        onChanged: item.id == group.id
                            ? null
                            : (value) => update(() {
                                if (value == true) {
                                  sources.add(item.id);
                                } else {
                                  sources.remove(item.id);
                                }
                              }),
                      ),
                    ),
              ],
            ),
          ),
          actions: [
            PressScale(
              child: TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(l10n.cancel),
              ),
            ),
            PressScale(
              child: FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(l10n.cacheMergeGroups),
              ),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(downloadProvider.notifier).mergeGroups(sources, target);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context)!;
    final name = nameController.text.trim();
    final group = widget.group;
    // 默认分组的名字是内置文案，直接以原名保存，避免把「已缓存」写死进数据。
    if (group == null && name.isEmpty) return;
    if (ref
        .read(downloadProvider)
        .requireValue
        .groups
        .any((g) => g.id != group?.id && g.name == name)) {
      setState(() => duplicate = true);
      return;
    }
    setState(() => saving = true);
    String? id = group?.id;
    if (group == null) {
      id = await ref.read(downloadProvider.notifier).addGroup(name, sort);
    } else {
      await ref
          .read(downloadProvider.notifier)
          .updateGroup(group.id, name.isEmpty ? group.name : name, sort);
    }
    if (mounted) Navigator.pop(context, id);
    // 名字没变、只是改了排序时不会有可见反馈，这里补一句提示。
    if (mounted)
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.save))).closed.ignore();
  }

  Future<void> _delete(DownloadGroup group, AppLocalizations l10n) async {
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.deleteGroup),
        content: Text(l10n.deleteGroupConfirmation),
        actions: [
          PressScale(
            child: TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l10n.cancel),
            ),
          ),
          PressScale(
            child: FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.delete),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(downloadProvider.notifier).deleteGroup(group.id);
    if (mounted) Navigator.pop(context);
  }
}
