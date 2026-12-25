import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_dialog.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../comics/comic_source_manager.dart';
import '../shared/ink_action.dart';
import '../shared/press_scale.dart';

/// 阅读分区的数据源上下文条。
///
/// 33 个 参考实现 源需要一个首屏可见的「当前源是谁、能不能换、要不要登录」
/// 的落点；把源身份、能力、登录状态、切换入口收在一处，不再只留一个
/// 「管理漫画源」跳转链接。
///
/// 两种形态：独立成行时是一张带外边距的描边卡；[embedded] 时嵌在阅读页的
/// 面板里当第二行——不再自己画外框，只留一行字段底，省一整行。
/// 阅读页外层的固定数据源切换栏。
///
/// 阅读区只保留禁漫和 Pica 两个入口。源管理器仍可保留用户安装的其它源，
/// 但它们不会混进阅读页的主导航，也不会影响当前源的二级分区。
class ReadingSourceBar extends StatefulWidget {
  const ReadingSourceBar({super.key, this.gutter = 0, this.embedded = false});
  final double gutter;
  final bool embedded;
  @override
  State<ReadingSourceBar> createState() => _ReadingSourceBarState();
}

class _ReadingSourceBarState extends State<ReadingSourceBar> {
  final _manager = ComicSourceManager.instance;
  @override
  void initState() {
    super.initState();
    unawaited(_manager.ensureReadingSource());
  }
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(widget.gutter, widget.embedded ? 0 : 16, widget.gutter, 0),
      child: ListenableBuilder(
        listenable: _manager,
        builder: (context, _) {
          final tabs = <Widget>[
            for (final key in ComicSourceManager.readingSourceKeys)
              Expanded(
                child: _ReadingSourceTab(
                  label: ComicSourceManager.readingSourceLabel(key),
                  selected: _manager.isActive(key),
                  enabled: _manager.find(key) != null && _manager.isEnabled(key),
                  onTap: () => unawaited(_manager.setActive(key)),
                ),
              ),
          ];
          return Container(
            width: widget.embedded ? double.infinity : null,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: AppDesignTokens.fieldFillOf(context),
              borderRadius: AppRadius.all(widget.embedded ? AppRadius.md : AppRadius.lg),
              border: widget.embedded ? null : Border.all(color: Theme.of(context).colorScheme.outlineVariant),
            ),
            child: Row(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    AppLocalizations.of(context)!.comicSourceLabel,
                    style: TextStyle(color: AppDesignTokens.inkOf(context), fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(child: Row(children: [tabs.first, const SizedBox(width: 4), tabs.last])),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _ReadingSourceTab extends StatelessWidget {
  const _ReadingSourceTab({required this.label, required this.selected, required this.enabled, required this.onTap});
  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final ink = selected ? AppDesignTokens.pageBackgroundOf(context) : AppDesignTokens.inkSubtleOf(context);
    return Semantics(
      selected: selected,
      button: true,
      label: label,
      child: InkAction(
        radius: AppRadius.sm,
        color: enabled ? ink : AppDesignTokens.inkMutedOf(context),
        onTap: enabled ? onTap : null,
        child: AnimatedContainer(
          duration: motionDuration(context, AppMotion.quick),
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? AppDesignTokens.inkOf(context) : Colors.transparent,
            borderRadius: AppRadius.all(AppRadius.sm),
          ),
          child: Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: ink)),
        ),
      ),
    );
  }
}

/// 可搜索的换源弹层：搜索 + 能力标签 + 登录状态 + 当前高亮 + 一键切换。
Future<void> showReadingSourcePicker(
  BuildContext context,
) async {
  final manager = ComicSourceManager.instance;
  await manager.ensureInit();
  if (!context.mounted) return;
  await showAppDialog<void>(
    context: context,
    builder: (dialogContext) => _SourcePickerDialog(manager: manager),
  );
}

class _SourcePickerDialog extends StatefulWidget {
  const _SourcePickerDialog({required this.manager});

  final ComicSourceManager manager;

  @override
  State<_SourcePickerDialog> createState() => _SourcePickerDialogState();
}

class _SourcePickerDialogState extends State<_SourcePickerDialog> {
  final _controller = TextEditingController();
  String _filter = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final manager = widget.manager;
    final sources = manager.readingSources.where((source) {
      if (_filter.isEmpty) return true;
      final query = _filter.toLowerCase();
      return source.name.toLowerCase().contains(query) ||
          source.key.toLowerCase().contains(query);
    }).toList();
    return AlertDialog(
      backgroundColor: AppDesignTokens.surfaceOf(context),
      title: Text(AppLocalizations.of(context)!.comicSourceSelect),
      content: SizedBox(
        width: (MediaQuery.sizeOf(context).width * .65).clamp(320.0, 560.0),
        height: (MediaQuery.sizeOf(context).height * .65).clamp(320.0, 520.0),
        child: Column(
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              onChanged: (value) => setState(() => _filter = value.trim()),
              decoration: InputDecoration(
                isDense: true,
                hintText: '搜索 ${manager.readingSources.length} 个源',
                prefixIcon: const Icon(Symbols.search_rounded, size: 20),
                filled: true,
                fillColor: AppDesignTokens.fieldFillOf(context),
                border: OutlineInputBorder(
                  borderRadius: AppRadius.all(AppRadius.md),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListenableBuilder(
                listenable: manager,
                builder: (context, _) => ListView.separated(
                  itemCount: sources.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (context, index) {
                    final source = sources[index];
                    final active = manager.isActive(source.key);
                    final enabled = manager.isEnabled(source.key);
                    return _SourceTile(
                      source: source,
                      active: active,
                      enabled: enabled,
                      canLogin: manager.hasLogin(source.key),
                      onUse: () async {
                        await manager.setActive(source.key);
                        if (context.mounted) Navigator.pop(context);
                      },
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        PressScale(
          child: TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ),
      ],
    );
  }
}

class _SourceTile extends StatelessWidget {
  const _SourceTile({
    required this.source,
    required this.active,
    required this.enabled,
    required this.canLogin,
    required this.onUse,
  });

  final ManagedComicSource source;
  final bool active;
  final bool enabled;
  final bool canLogin;
  final VoidCallback onUse;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: active
            ? AppDesignTokens.accentOf(context).withValues(alpha: .18)
            : AppDesignTokens.fieldFillOf(context),
        borderRadius: AppRadius.all(AppRadius.md),
        border: Border.all(
          color: active
              ? AppDesignTokens.accentOf(context).withValues(alpha: .5)
              : Theme.of(context).colorScheme.outlineVariant,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        source.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppDesignTokens.inkOf(context),
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (active) ...[
                      const SizedBox(width: 8),
                      Text(
                        '当前',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppDesignTokens.inkSubtleOf(context),
                        ),
                      ),
                    ],
                    if (!enabled) ...[
                      const SizedBox(width: 8),
                      Text(
                        '已停用',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppDesignTokens.inkMutedOf(context),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  source.capabilityLabelWith(AppLocalizations.of(context)!) + (canLogin ? ' · ${AppLocalizations.of(context)!.sourceCapabilityLogin}' : ''),
                  style: TextStyle(
                    color: AppDesignTokens.inkSubtleOf(context),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          PressScale(
            child: TextButton(
              onPressed: enabled ? onUse : null,
              child: Text(active ? '使用中' : '使用'),
            ),
          ),
        ],
      ),
    );
  }
}
