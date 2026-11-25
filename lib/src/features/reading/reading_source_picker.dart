import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import '../comics/comic_pages.dart';
import '../comics/comic_source_manager.dart';
import '../shared/press_scale.dart';

/// 换源计数：阅读页的分区/分类/自定义列表都监听它，切源后强制重取。
final readingSourceTickProvider = StateProvider<int>((_) => 0);

/// 阅读分区的数据源上下文条。
///
/// 33 个 VeneraX 源需要一个首屏可见的「当前源是谁、能不能换、要不要登录」
/// 的落点；这张卡放在 Hero 与内容列表之间，把源身份、能力、登录状态、
/// 切换入口收在一处，不再只留一个「管理漫画源」跳转链接。
class ReadingSourceBar extends ConsumerWidget {
  const ReadingSourceBar({
    super.key,
    required this.gutter,
    required this.searchController,
    required this.onSearchChanged,
  });

  final double gutter;

  /// 搜索并入数据源卡：搜索是内容工具，不该单独悬浮在 Hero 上。
  final TextEditingController searchController;
  final ValueChanged<String> onSearchChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final manager = ComicSourceManager.instance;
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 20, gutter, 0),
      child: ListenableBuilder(
        listenable: manager,
        builder: (context, _) {
          final active = manager.active;
          final total = manager.sources.length;
          final name = active?.name ?? '内置源';
          final canLogin =
              active != null && manager.hasLogin(active.key) && active.isVenera;
          final capabilities = active == null
              ? const <String>[]
              : active.capabilityLabel
                  .split(' / ')
                  .where((part) => part.isNotEmpty)
                  .toList();
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            decoration: BoxDecoration(
              color: AppDesignTokens.surfaceOf(context),
              borderRadius: AppRadius.all(AppRadius.lg),
              border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final search = _searchField(context);
                final wide = constraints.maxWidth >= 980;
                final content = Wrap(
              spacing: 18,
              runSpacing: 14,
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
                          '数据源',
                          style: TextStyle(
                            color: AppDesignTokens.inkOf(context),
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          total == 0 ? '尚未加载源' : '共 $total 个漫画源',
                          style: TextStyle(
                            color: AppDesignTokens.inkSubtleOf(context),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                // 中：当前源选择器，整张卡的主操作。
                PressScale(
                  feedbackRadius: AppRadius.all(AppRadius.pill),
                  child: InkWell(
                    borderRadius: AppRadius.all(AppRadius.pill),
                    onTap: () => showReadingSourcePicker(context, ref),
                    child: Container(
                      height: 46,
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      decoration: BoxDecoration(
                        color: AppDesignTokens.accent.withValues(alpha: .18),
                        borderRadius: AppRadius.all(AppRadius.pill),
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
                if (canLogin) const _MiniChip('支持登录'),
                PressScale(
                  feedbackRadius: AppRadius.all(AppRadius.pill),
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
                if (!wide)
                  SizedBox(width: double.infinity, child: search),
              ],
            );
                if (!wide) return content;
                return Row(
                  children: [
                    Expanded(child: content),
                    const SizedBox(width: 16),
                    SizedBox(
                      width: (MediaQuery.sizeOf(context).width * .28).clamp(220.0, 300.0),
                      child: search,
                    ),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }

  Widget _searchField(BuildContext context) {
    return SizedBox(
      height: 44,
      child: TextField(
        controller: searchController,
        onChanged: onSearchChanged,
        style: TextStyle(fontSize: 14, color: AppDesignTokens.inkOf(context)),
        decoration: InputDecoration(
          isDense: true,
          hintText: '搜索标题',
          hintStyle: TextStyle(color: AppDesignTokens.inkSubtleOf(context)),
          prefixIcon: Icon(
            Symbols.search_rounded,
            size: 18,
            color: AppDesignTokens.inkSubtleOf(context),
          ),
          filled: true,
          fillColor: AppDesignTokens.fieldFillOf(context),
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          border: OutlineInputBorder(
            borderRadius: AppRadius.all(AppRadius.pill),
            borderSide: BorderSide.none,
          ),
        ),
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
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: AppDesignTokens.fieldFillOf(context),
        borderRadius: AppRadius.all(AppRadius.pill),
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
      title: const Text('选择数据源'),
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
                  borderRadius: AppRadius.all(AppRadius.pill),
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
        PressScale(child: TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        )),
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
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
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
                        style: TextStyle(fontSize: 11, color: AppDesignTokens.inkSubtleOf(context)),
                      ),
                    ],
                    if (!enabled) ...[
                      const SizedBox(width: 8),
                      Text(
                        '已停用',
                        style: TextStyle(fontSize: 11, color: AppDesignTokens.inkMutedOf(context)),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  source.capabilityLabel + (canLogin ? ' · 支持登录' : ''),
                  style: TextStyle(
                    color: AppDesignTokens.inkSubtleOf(context),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          PressScale(child: TextButton(
            onPressed: enabled ? onUse : null,
            child: Text(active ? '使用中' : '使用'),
          )),
        ],
      ),
    );
  }
}
