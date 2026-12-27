import 'package:flutter/material.dart';
import '../../domain/models/video_title.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../core/app_design_tokens.dart';
import '../../core/video_quality.dart';
import '../../domain/models/video.dart';
import '../../domain/series_name.dart';
import '../../core/app_dialog.dart';
import '../shared/press_scale.dart';

/// 用户在下载弹窗里确认后的选择。
class DownloadPickerResult {
  const DownloadPickerResult({
    required this.source,
    required this.episodeIds,
    required this.groupName,
    this.openDownloads = false,
  });

  /// 「我的下载」按钮的返回值：不带片源/勾选，只表达"去缓存页"这个意图。
  const DownloadPickerResult.openDownloads()
    : source = const VideoSource(quality: '', url: ''),
      episodeIds = const {},
      groupName = '',
      openDownloads = true;

  /// 选中的画质（下载时按同名清晰度取源，取不到再退回第一个可下载源）。
  final VideoSource source;

  /// 选中的剧集 id。
  final Set<String> episodeIds;

  /// 目标分组名；为空表示不分组。
  final String groupName;

  /// 用户点的是「我的下载」而不是「下载(N)」：调用方据此跳去缓存页。
  final bool openDownloads;
}

/// 打开下载弹窗，返回用户的选择（`null` = 关掉了弹窗）。
///
/// 必须是 `showDialog` + **透明遮罩**（不是 `showModalBottomSheet`）：
/// 用 bottom sheet 承载时，路由会额外铺两层东西 —— 半透明遮罩（`Colors.black54`）
/// 和一层 640 宽、整屏高的 sheet 底板（`surfaceContainerLow`），
/// 用户看到的就是「弹窗后面有一大块黑底铺满画面中间」。
/// 这里遮罩透明（仍可点外部关闭，只是不可见），屏幕上只剩中间那张卡片。
Future<DownloadPickerResult?> showDownloadPickerSheet(
  BuildContext context, {
  required List<VideoSource> sources,
  required List<VideoCard> episodes,
  required String currentId,
  required String suggestedGroupName,
  required bool initialAutoGroup,
  required bool initialNameFromSeries,
  required bool initialTraditional,
  required Set<String> groupNames,
  Set<String> cachedIds = const {},
  Future<Set<String>> Function()? readCachedIds,
}) => showAppDialog<DownloadPickerResult>(
  context: context,
  builder: (_) => DownloadPickerSheet(
    sources: sources,
    episodes: episodes,
    currentId: currentId,
    suggestedGroupName: suggestedGroupName,
    initialAutoGroup: initialAutoGroup,
    initialNameFromSeries: initialNameFromSeries,
    initialTraditional: initialTraditional,
    groupNames: groupNames,
    cachedIds: cachedIds,
    readCachedIds: readCachedIds,
  ),
);

/// 下载弹窗（参考「离线缓存」版式）。
///
/// 与同类客户端一致的几处形态，都是刻意为之：
/// - **悬浮居中卡片**：四周留白 + 圆角，不是贴着屏幕底边的 bottom sheet；
/// - **紧凑画质下拉**：宽度贴合文字，不撑满整行；
/// - **「正片」分段小标题**：把集数列表和顶部设置区分开；
/// - **分组配置在「正片」标题上方**：默认收起、只占一行，集数再多也不会被滚出视野；
/// - **圆角卡片式分集行**：选中项用主题色描边，而不是加一个复选框
///   （复选框会把标题挤短，离线缓存这里就是整行可点）。
///
/// 拆成独立 widget 是因为它有一整套本地状态（画质、勾选集、自动分组、组名编辑），
/// 塞在 `video_actions.dart` 里既长又没法单独测试。
class DownloadPickerSheet extends StatefulWidget {
  const DownloadPickerSheet({
    super.key,
    required this.sources,
    required this.episodes,
    required this.currentId,
    required this.suggestedGroupName,
    required this.initialAutoGroup,
    required this.initialNameFromSeries,
    required this.initialTraditional,
    required this.groupNames,
    this.cachedIds = const {},
    this.readCachedIds,
  });

  /// 可下载的片源（已剔除 HLS 清单）。
  final List<VideoSource> sources;

  /// 剧集列表（当前集在第一位）。
  final List<VideoCard> episodes;

  /// 当前播放集的 id（保证任何时候都至少勾着它）。
  final String currentId;

  /// 自动分组时的预填组名（已按设置里的来源 / 繁简规则算好）。
  final String suggestedGroupName;

  final bool initialAutoGroup;
  final bool initialNameFromSeries;
  final bool initialTraditional;

  /// 已经在缓存里的 videoCode。列表里标成「已缓存」，避免重复下载同一集。
  final Set<String> cachedIds;
  final Future<Set<String>> Function()? readCachedIds;

  /// 已存在的分组名，用来提示「会复用已有分组」还是「会新建」。
  final Set<String> groupNames;

  @override
  State<DownloadPickerSheet> createState() => _DownloadPickerSheetState();
}

class _DownloadPickerSheetState extends State<DownloadPickerSheet> {
  late final List<VideoSource> _sortedSources = sortSourcesByQuality(
    widget.sources,
  );
  late VideoSource _source;
  late bool _autoGroup;
  late bool _nameFromSeries;
  late bool _traditional;
  late final TextEditingController _nameController;
  late Set<String> _selected;
  var _nameEdited = false;
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    _source = _sortedSources.first;
    _autoGroup = widget.initialAutoGroup;
    _nameFromSeries = widget.initialNameFromSeries;
    _traditional = widget.initialTraditional;
    // 默认只勾当前集：多数时候用户只要这一集，想批量再自己全选。
    _selected = {widget.currentId};
    _nameController = TextEditingController(
      text: _renderName(widget.suggestedGroupName),
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  String _renderName(String raw) =>
      _traditional ? toTraditionalForGroupName(raw) : raw;

  /// 当前生效的组名：输入框为空时退回建议名。
  String get _currentName {
    final raw = _nameController.text.trim();
    if (raw.isEmpty) return _renderName(widget.suggestedGroupName);
    return _traditional ? toTraditionalForGroupName(raw) : raw;
  }

  bool get _allSelected =>
      widget.episodes.every((episode) => _selected.contains(episode.id));

  void _selectAll() {
    if (_submitting) return;
    setState(() {
      _selected = _allSelected
          ? {widget.currentId}
          : {for (final episode in widget.episodes) episode.id};
    });
  }

  void _suggest() {
    if (_nameEdited || widget.episodes.isEmpty) return;
    final title = widget.episodes.first.title;
    _nameController.text = _renderName(
      suggestGroupName(
        title: title,
        seriesName: inferSeriesName(title),
        useSeriesName: _nameFromSeries,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final name = _currentName;
    final groupHint = widget.groupNames.contains(name)
        ? l.willUseExistingGroup(name)
        : l.willCreateNewGroup(name);
    final size = MediaQuery.sizeOf(context);
    final scheme = Theme.of(context).colorScheme;
    final secondary = AppDesignTokens.inkSubtleOf(context);
    final width = size.width < 820
        ? (size.width - 40).clamp(0.0, 460.0)
        : (size.width * .47).clamp(0.0, 552.0);
    final compact = width < 410;
    final inset = compact ? 16.0 : 24.0;

    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadius.sm),
      borderSide: BorderSide(color: AppDesignTokens.strokeOf(context)),
    );
    final quality = Row(
      children: [
        Expanded(
          child: _QualityDropdown(
            sources: _sortedSources,
            value: _source,
            onChanged: (value) => setState(() => _source = value),
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Align(
            alignment: Alignment.centerRight,
            child: MergeSemantics(
              child: PressScale(
                child: InkWell(
                  onTap: _selectAll,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Checkbox(
                        tristate: true,
                        value: _allSelected
                            ? true
                            : _selected.isEmpty
                            ? false
                            : null,
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        onChanged: (_) => _selectAll(),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          l.downloadSelectAllEpisodes,
                          style: TextStyle(
                            fontSize: 14,
                            color: scheme.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
    final group = Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        onExpansionChanged: (expanded) => setState(() => _expanded = expanded),
        trailing: AnimatedRotation(
          turns: _expanded ? 0.5 : 0,
          duration: motionDuration(context, AppMotion.brief),
          curve: AppMotion.settle,
          child: Icon(
            Symbols.expand_more_rounded,
            color: secondary,
            size: 20,
          ),
        ),
        tilePadding: EdgeInsets.symmetric(horizontal: inset),
        childrenPadding: EdgeInsets.symmetric(horizontal: inset),
        dense: true,
        visualDensity: VisualDensity.compact,
        title: Text(
          l.downloadGroupSection,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: scheme.onSurface,
          ),
        ),
        subtitle: Text(
          _autoGroup ? groupHint : l.noGrouping,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, color: secondary),
        ),
        children: [
          SwitchListTile(
            hoverColor: Colors.transparent,
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: _autoGroup,
            onChanged: (v) => setState(() => _autoGroup = v),
            title: Text(l.autoGroupDownloads),
            subtitle: Text(l.autoGroupDownloadsDescription),
          ),
          if (_autoGroup) ...[
            SwitchListTile(
              hoverColor: Colors.transparent,
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _nameFromSeries,
              onChanged: (v) => setState(() {
                _nameFromSeries = v;
                _suggest();
              }),
              title: Text(l.groupNameFromSeries),
            ),
            SwitchListTile(
              hoverColor: Colors.transparent,
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _traditional,
              onChanged: (v) => setState(() {
                _traditional = v;
                _suggest();
              }),
              title: Text(l.groupNameTraditional),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _nameController,
              decoration: InputDecoration(
                labelText: l.groupName,
                filled: true,
                fillColor: AppDesignTokens.fieldFillOf(context),
                enabledBorder: border,
                border: border,
              ),
              onChanged: (value) =>
                  setState(() => _nameEdited = value.trim().isNotEmpty),
            ),
            const SizedBox(height: 12),
          ],
        ],
      ),
    );
    return Dialog(
      backgroundColor: AppDesignTokens.surfaceRaisedOf(context),
      insetPadding: const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(color: AppDesignTokens.strokeOf(context)),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: size.height * (size.height < 540 ? .88 : .76),
        ),
        child: SizedBox(
          key: const ValueKey('download-picker-card'),
          width: width,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(inset, 12, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        l.download,
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                    PressScale(
                      child: IconButton(
                        tooltip: l.cancel,
                        onPressed: () => Navigator.pop(context),
                        icon: Icon(
                          Symbols.close_rounded,
                          size: 20,
                          color: secondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: AbsorbPointer(
                  absorbing: _submitting,
                  child: CustomScrollView(
                    shrinkWrap: true,
                    primary: false,
                    slivers: [
                      SliverToBoxAdapter(
                        child: Column(
                          children: [
                            Padding(
                              padding: EdgeInsets.symmetric(horizontal: inset),
                              child: quality,
                            ),
                            const SizedBox(height: 8),
                            group,
                            Divider(
                              height: 1,
                              indent: inset,
                              endIndent: inset,
                              color: AppDesignTokens.dividerOf(context),
                            ),
                            Padding(
                              padding: EdgeInsets.fromLTRB(inset, 12, inset, 8),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      l.mainEpisodes,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: scheme.onSurface,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    '${_selected.length} / ${widget.episodes.length}',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: secondary,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          inset - 8,
                          0,
                          inset - 8,
                          8,
                        ),
                        sliver: SliverList.builder(
                          itemCount: widget.episodes.length,
                          itemBuilder: (context, index) {
                            final item = widget.episodes[index];
                            return _EpisodeRow(
                              title: cleanDisplayTitle(item.title),
                              selected: _selected.contains(item.id),
                              current:
                                  item.id == widget.currentId &&
                                  _selected.length == 1 &&
                                  _selected.contains(item.id),
                              cached: widget.cachedIds.contains(item.id),
                              onTap: () => setState(() {
                                if (!_selected.add(item.id) &&
                                    _selected.length > 1)
                                  _selected.remove(item.id);
                              }),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Divider(height: 1, color: AppDesignTokens.dividerOf(context)),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: inset, vertical: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: PressScale(
                          child: TextButton(
                            onPressed: () => Navigator.pop(
                              context,
                              const DownloadPickerResult.openDownloads(),
                            ),
                            style: TextButton.styleFrom(
                              overlayColor: Colors.transparent,
                              foregroundColor: secondary,
                            ),
                            child: Text(
                              l.myDownloads,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(width: 12),
                    Expanded(
                      child: PressScale(
                        child: FilledButton(
                          onPressed: _selected.isEmpty || _submitting
                              ? null
                              : _submit,
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              vertical: 12,
                              horizontal: 8,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(AppRadius.sm),
                            ),
                          ),
                          child: Text(
                            l.downloadCountButton(_selected.length),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  bool _submitting = false;

  Future<void> _submit() async {
    if (_submitting) return;
    final selected = {..._selected};
    final route = ModalRoute.of(context);
    setState(() => _submitting = true);
    try {
      final latest = await widget.readCachedIds?.call() ?? widget.cachedIds;
      if (!mounted || route?.isCurrent != true) return;
      await _confirmSelection(selected, selected.intersection(latest));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _confirmSelection(
    Set<String> selected,
    Set<String> cached,
  ) async {
    if (cached.isNotEmpty) {
      final l10n = AppLocalizations.of(context)!;
      final canSkip = cached.length < selected.length;
      final repeat = await showAppDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.cachedDownloads),
          content: Text(l10n.downloadCachedCount(cached.length)),
          actions: [
            PressScale(
              child: TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(l10n.cancel),
              ),
            ),
            if (canSkip) ...[
              PressScale(
                child: TextButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(l10n.downloadAgain),
                ),
              ),
              PressScale(
                child: FilledButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: Text(l10n.skipCached),
                ),
              ),
            ] else
              PressScale(
                child: FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(l10n.downloadAgain),
                ),
              ),
          ],
        ),
      );
      if (!mounted || repeat == null) return;
      if (!repeat) selected.removeAll(cached);
    }
    Navigator.pop(
      context,
      DownloadPickerResult(
        source: _source,
        episodeIds: selected,
        groupName: _autoGroup ? _currentName : '',
      ),
    );
  }
}

/// 紧凑画质下拉：宽度贴合当前选项文字（加一点内边距），不撑满整行。
///
/// 用自绘而不是 `DropdownButtonFormField` —— 后者的 `isExpanded` 一开就吃掉整行宽，
/// 关掉又会在长画质名（「4K · HDR 10」「1080P 高码率」）时溢出。
/// 这里用 [IntrinsicWidth] 让宽度跟着最长选项走，再夹一个上限。
class _QualityDropdown extends StatelessWidget {
  const _QualityDropdown({
    required this.sources,
    required this.value,
    required this.onChanged,
  });

  final List<VideoSource> sources;
  final VideoSource value;
  final ValueChanged<VideoSource> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 240),
      // 给下拉一个浅色圆角底：只留文字 + 箭头会看不出"这里能点"，
      // 参考里也是一个淡淡的圆角容器（不是描边输入框）。
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AppDesignTokens.fieldFillOf(context),
          border: Border.all(color: AppDesignTokens.strokeOf(context)),
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          // 用 isExpanded 让下拉在窄卡片里收缩（配 Flexible 使用），
          // 否则长画质名（「4K · HDR 10」）会把这一行顶破。
          child: DropdownButtonHideUnderline(
            child: DropdownButton<VideoSource>(
              value: value,
              isDense: true,
              isExpanded: true,
              borderRadius: BorderRadius.circular(AppRadius.md),
              padding: const EdgeInsets.symmetric(vertical: 10),
              icon: const Padding(
                padding: EdgeInsets.only(left: 8),
                child: Icon(Symbols.keyboard_arrow_down_rounded, size: 22),
              ),
              dropdownColor: AppDesignTokens.surfaceRaisedOf(context),
              style: theme.textTheme.bodyMedium,
              items: [
                for (final item in sources)
                  DropdownMenuItem(
                    value: item,
                    child: Text(
                      qualityLabelOf(item.quality),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (next) => next == null ? null : onChanged(next),
            ),
          ),
        ),
      ),
    );
  }
}

/// 弹窗标题条：居中标题 + 右上角关闭（同款处理）。
class _EpisodeRow extends StatelessWidget {
  const _EpisodeRow({
    required this.title,
    required this.selected,
    required this.current,
    required this.cached,
    required this.onTap,
  });

  final String title;
  final bool selected;
  final bool current;

  /// 这一集已经在缓存里了。标出来，免得用户重复下载同一集。
  final bool cached;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final radius = BorderRadius.circular(AppRadius.sm);
    final status = cached
        ? l10n.cachedDownloads
        : current
        ? l10n.downloadCurrentOnly
        : null;
    return Semantics(
      checked: selected,
      child: Material(
        color: selected
            ? scheme.primary.withValues(alpha: .08)
            : Colors.transparent,
        borderRadius: radius,
        child: PressScale(
          scale: .99,
          child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
              child: Row(
                children: [
                  Icon(
                    selected ? Symbols.check_rounded : Symbols.remove_rounded,
                    size: 18,
                    color: selected ? scheme.primary : Colors.transparent,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 3,
                    child: Tooltip(
                      message: title,
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: selected ? scheme.primary : scheme.onSurface,
                        ),
                      ),
                    ),
                  ),
                  if (status != null) ...[
                    const SizedBox(width: 8),
                    Flexible(
                      flex: 2,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: Text(
                          status,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: AppDesignTokens.inkSubtleOf(context),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
