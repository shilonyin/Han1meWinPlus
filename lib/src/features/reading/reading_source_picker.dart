import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import '../comics/comic_pages.dart';
import '../comics/comic_source_manager.dart';
import '../shared/press_scale.dart';

/// 换源计数：阅读页的分区/分类/自定义列表都监听它，切源后强制重取。
final readingSourceTickProvider = StateProvider<int>((_) => 0);

/// 阅读分区的数据源上下文条。
///
/// 33 个 参考实现 源需要一个首屏可见的「当前源是谁、能不能换、要不要登录」
/// 的落点；把源身份、能力、登录状态、切换入口收在一处，不再只留一个
/// 「管理漫画源」跳转链接。
///
/// 两种形态：独立成行时是一张带外边距的描边卡；[embedded] 时嵌在阅读页的
/// 面板里当第二行——不再自己画外框，只留一行字段底，省一整行。
class ReadingSourceBar extends ConsumerWidget {
  const ReadingSourceBar({super.key, this.gutter = 0, this.embedded = false});

  final double gutter;
  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final manager = ComicSourceManager.instance;
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, embedded ? 0 : 16, gutter, 0),
      child: ListenableBuilder(
        listenable: manager,
        builder: (context, _) {
          final active = manager.active;
          final total = manager.sources.length;
          final name = active?.name ?? '未选择源';
          final canLogin =
              active != null && manager.hasLogin(active.key) && active.isVenera;
          final capabilities = active == null
              ? const <String>[]
              : active.capabilityLabelWith(AppLocalizations.of(context)!)
                    .split(' / ')
                    .where((part) => part.isNotEmpty)
                    .toList();
          return Container(
            // 嵌进面板时占满整行：上一行搜索框与分类条是等宽的，这里短一截会很扎眼。
            width: embedded ? double.infinity : null,
            padding: embedded
                ? const EdgeInsets.symmetric(horizontal: 12, vertical: 8)
                : const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            decoration: BoxDecoration(
              color: embedded
                  ? AppDesignTokens.fieldFillOf(context)
                  : AppDesignTokens.surfaceOf(context),
              borderRadius: AppRadius.all(
                embedded ? AppRadius.md : AppRadius.lg,
              ),
              border: embedded
                  ? null
                  : Border.all(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
            ),
            child: Wrap(
              spacing: embedded ? 10 : 14,
              runSpacing: embedded ? 8 : 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                // 左：栏目标识。图标 + 标题 + 源数量，不带任何第三方软件名。
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppDesignTokens.accent.withValues(alpha: .18),
                        borderRadius: AppRadius.all(AppRadius.md),
                      ),
                      child: Icon(
                        Symbols.dns_rounded,
                        size: 20,
                        color: AppDesignTokens.accent,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          AppLocalizations.of(context)!.comicSourceLabel,
                          style: TextStyle(
                            color: AppDesignTokens.inkOf(context),
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          total == 0
                              ? AppLocalizations.of(context)!.comicSourceNotLoaded
                              : AppLocalizations.of(context)!.comicSourceCount(total),
                          style: TextStyle(
                            color: AppDesignTokens.inkSubtleOf(context),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                // 当前源选择器，整张卡的主操作。
                PressScale(
                  feedbackRadius: AppRadius.all(AppRadius.md),
                  child: InkWell(
                    borderRadius: AppRadius.all(AppRadius.md),
                    onTap: () => showReadingSourcePicker(context, ref),
                    child: Container(
                      height: 44,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(
                        color: AppDesignTokens.accent.withValues(alpha: .18),
                        borderRadius: AppRadius.all(AppRadius.md),
                        border: Border.all(
                          color: AppDesignTokens.accent.withValues(alpha: .5),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: active == null
                                  ? AppDesignTokens.inkMutedOf(context)
                                  : const Color(0xFF7BD88F),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 10),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 240),
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: AppDesignTokens.inkOf(context),
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            Symbols.expand_more_rounded,
                            size: 18,
                            color: AppDesignTokens.inkSubtleOf(context),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                // 能力与登录状态：小胶囊，不与主操作抢层级。
                for (final capability in capabilities) _MiniChip(capability),
                if (canLogin)
                  _MiniChip(AppLocalizations.of(context)!.sourceCapabilityLogin),
                PressScale(
                  feedbackRadius: AppRadius.all(AppRadius.md),
                  child: OutlinedButton.icon(
                    onPressed: () => context.push('/comics/sources'),
                    icon: const Icon(Symbols.tune_rounded, size: 18),
                    label: const Text('管理'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppDesignTokens.inkSubtleOf(context),
                      side: BorderSide(
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                      minimumSize: const Size(0, 40),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _MiniChip extends StatelessWidget {
  const _MiniChip(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: AppDesignTokens.fieldFillOf(context),
        borderRadius: AppRadius.all(AppRadius.md),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: AppDesignTokens.inkSubtleOf(context),
          fontSize: 12,
        ),
      ),
    );
  }
}

/// 可搜索的换源弹层：搜索 + 能力标签 + 登录状态 + 当前高亮 + 一键切换。
Future<void> showReadingSourcePicker(
  BuildContext context,
  WidgetRef ref,
) async {
  final manager = ComicSourceManager.instance;
  await manager.ensureInit();
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => _SourcePickerDialog(
      manager: manager,
      onChanged: () {
        ref.read(readingSourceTickProvider.notifier).state++;
        ref.invalidate(comicHomeProvider);
        ref.invalidate(readingFeedProvider);
      },
    ),
  );
}

class _SourcePickerDialog extends StatefulWidget {
  const _SourcePickerDialog({required this.manager, required this.onChanged});

  final ComicSourceManager manager;
  final VoidCallback onChanged;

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
    final sources = manager.sources.where((source) {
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
                hintText: '搜索 ${manager.sources.length} 个源',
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
                        widget.onChanged();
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
            ? AppDesignTokens.accent.withValues(alpha: .18)
            : AppDesignTokens.fieldFillOf(context),
        borderRadius: AppRadius.all(AppRadius.md),
        border: Border.all(
          color: active
              ? AppDesignTokens.accent.withValues(alpha: .5)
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
