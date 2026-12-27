import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_dialog.dart';
import '../../core/app_logger.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../core/format_bytes.dart';
import '../shared/app_toast.dart';
import '../shared/hero_theme.dart';
import '../shared/hover_zoom.dart';
import '../shared/press_scale.dart';
import 'log_local_data_card.dart';
import 'settings_controller.dart';
import 'settings_sub_page.dart';

final logViewerProvider = Provider<AppLogger>((ref) => AppLogger.instance);

class LogSettingsPage extends ConsumerStatefulWidget {
  const LogSettingsPage({super.key, this.embedded = false, this.searchFocus});
  final FocusNode? searchFocus;
  final bool embedded;

  @override
  ConsumerState<LogSettingsPage> createState() => _LogSettingsPageState();
}

enum _Action { copyAll, copyResults, export, folder, clear }

class _LogSettingsPageState extends ConsumerState<LogSettingsPage> {
  late final AppLogger _logger;
  final _search = TextEditingController();
  late final _focus = widget.searchFocus ?? FocusNode();
  final _scroll = ScrollController(keepScrollOffset: false);
  late List<RecentLogEntry> _entries;
  late int _revision;
  bool _paused = false;
  bool _reading = false;
  bool _busy = false;
  bool _newestFirst = true;
  bool _hidePerf = false;
  bool _queued = false;
  String? _module;
  LogLevel? _level;
  String _query = '';
  RegExp? _highlight;
  int _pending = 0;
  AppLocalizations get l => AppLocalizations.of(context)!;
  bool get _filtered =>
      _level != null || _module != null || _hidePerf || _query.isNotEmpty;
  bool get _frozen => _paused || _reading;

  @override
  void initState() {
    super.initState();
    _logger = ref.read(logViewerProvider);
    _refresh();
    _logger.recentRevision.addListener(_changed);
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _logger.recentRevision.removeListener(_changed);
    _scroll.dispose();
    _search.dispose();
    if (widget.searchFocus == null) _focus.dispose();
    super.dispose();
  }

  void _refresh() {
    _entries = _logger.recent;
    _revision = _logger.recentRevision.value;
    _pending = 0;
  }

  void _changed() {
    if (_queued) return;
    _queued = true;
    // 同步写入的多条记录只更新一次，避免在构建过程中触发新一轮布局。
    scheduleMicrotask(() {
      _queued = false;
      if (!mounted) return;
      setState(() {
        if (_frozen) {
          _pending = _logger.recentRevision.value - _revision;
        } else {
          _refresh();
        }
      });
    });
  }

  // 查看较早的日志时冻结可见快照，缓冲区轮转也不会顶走正在读的行。
  void _onScroll() {
    if (!_newestFirst || _paused || !_scroll.hasClients) return;
    final away = _scroll.offset > 1;
    if (_reading == away) return;
    setState(() {
      _reading = away;
      if (!away) _refresh();
    });
  }

  void _top() {
    if (_scroll.hasClients && _scroll.offset != 0) _scroll.jumpTo(0);
    if (_reading) {
      _reading = false;
      if (!_paused) _refresh();
    }
  }

  void _change(VoidCallback change) {
    _top();
    setState(change);
  }

  void _toggleLive() {
    if (_frozen) {
      _top();
      setState(() {
        _paused = false;
        _refresh();
      });
    } else {
      setState(() => _paused = true);
    }
  }

  void _reset() {
    _search.clear();
    _change(() {
      _level = null;
      _module = null;
      _query = '';
      _highlight = null;
      _hidePerf = false;
    });
  }

  void _find() {
    _focus.requestFocus();
    _search.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _search.text.length,
    );
  }

  void _clearSearch() {
    _search.clear();
    _change(() => _setSearch(''));
    _focus.requestFocus();
  }

  void _setSearch(String value) {
    _query = value.trim().toLowerCase();
    _highlight = _query.isEmpty
        ? null
        : RegExp(RegExp.escape(_query), caseSensitive: false, unicode: true);
  }

  bool _matches(RecentLogEntry entry) {
    if (_hidePerf && entry.tag == 'perf') return false;
    if (_module != null && entry.tag != _module) return false;
    return _query.isEmpty ||
        entry.tag.toLowerCase().contains(_query) ||
        _highlight!.hasMatch(entry.text) ||
        entry.timeLabel.contains(_query) ||
        entry.level.label.toLowerCase().contains(_query);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppDesignTokens.pageBackgroundOf(context),
      appBar: widget.embedded ? null : AppBar(title: Text(l.logs)),
      body: SettingsSubPageBody(
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.keyF, control: true):
                _find,
            const SingleActivator(LogicalKeyboardKey.escape): _escape,
          },
          child: Focus(
            autofocus: true,
            skipTraversal: true,
            child: LayoutBuilder(builder: (context, box) => _viewer(box)),
          ),
        ),
      ),
    );
  }

  void _escape() {
    if (_search.text.isNotEmpty) {
      _clearSearch();
    } else if (_focus.hasFocus) {
      _focus.unfocus();
    } else if (_filtered) {
      _reset();
    }
  }

  Widget _viewer(BoxConstraints box) {
    final matching = _entries.where(_matches).toList(growable: false);
    final ordered = _newestFirst ? matching.reversed : matching;
    final visible = ordered
        .where((e) => _level == null || e.level == _level)
        .toList(growable: false);
    final modules = {
      for (final e in _entries)
        if (e.tag.isNotEmpty) e.tag,
      if (_module != null) _module!,
    }.toList()..sort();
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final compact = box.maxWidth < 800 * scale;
    final stacked = box.maxWidth < 610 * scale;
    final short = box.maxHeight < 440 * scale;
    final menu = _ModuleMenu(
      modules: modules,
      value: _module,
      onChanged: _selectModule,
      compact: stacked,
    );
    final order = _TimeOrder(
      newest: _newestFirst,
      onTap: _sort,
      compact: stacked,
    );
    return Padding(
      padding: EdgeInsets.only(bottom: short ? 8 : 16),
      child: Column(
        children: [
          Expanded(
            child: Material(
              color: Color.alphaBlend(
                heroCardFillOf(context),
                AppDesignTokens.pageBackgroundOf(context),
              ),
              borderRadius: BorderRadius.circular(AppRadius.md),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  _toolbar(visible, compact: compact, short: short),
                  _filters(
                    matching,
                    compact: compact,
                    actions: stacked ? [menu, order] : [],
                  ),
                  if (!stacked)
                    _Columns(
                      time: order,
                      level: Text(l.logsSeverity),
                      module: menu,
                      message: Text(l.logsMessage),
                      header: true,
                    )
                  else
                    Divider(
                      height: 1,
                      color: AppDesignTokens.dividerOf(context),
                    ),
                  Expanded(child: _rows(visible, stacked)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          _footer(compact),
        ],
      ),
    );
  }

  Widget _toolbar(
    List<RecentLogEntry> visible, {
    required bool compact,
    required bool short,
  }) {
    final caption = _frozen
        ? (_pending == 0 ? l.logsResume : '${l.logsResume} (+$_pending)')
        : l.logsLive;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        compact ? 12 : 20,
        short ? 8 : 12,
        compact ? 8 : 12,
        4,
      ),
      child: Row(
        children: [
          if (!compact) ...[
            Text(
              l.logsRecent,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 16,
                color: AppDesignTokens.inkOf(context),
              ),
            ),
            const SizedBox(width: 20),
          ],
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: AppResponsive.scaled(context, 352),
                ),
                child: _SearchBox(
                  controller: _search,
                  focus: _focus,
                  onClear: _clearSearch,
                  onChanged: (value) => _change(() => _setSearch(value)),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (compact && _frozen && _pending > 0)
            Text(
              '+$_pending',
              style: TextStyle(
                fontSize: 12,
                color: AppDesignTokens.accentOf(context),
              ),
            ),
          _LogButton(
            label: _frozen ? l.logsResume : l.logsPause,
            text: caption,
            icon: _frozen ? Symbols.play_arrow_rounded : Symbols.pause_rounded,
            iconOnly: compact,
            accent: _frozen,
            onPressed: _toggleLive,
          ),
          if (!compact) ...[
            const SizedBox(width: 4),
            _LogButton(
              label: l.copyAllLogs,
              icon: Symbols.content_copy_rounded,
              onPressed: _busy
                  ? null
                  : () => _perform(_Action.copyAll, visible),
            ),
          ],
          PopupMenuButton<_Action>(
            tooltip: l.logsMore,
            enabled: !_busy,
            icon: Icon(
              Symbols.more_horiz_rounded,
              color: AppDesignTokens.inkSubtleOf(context),
            ),
            onSelected: (action) => _perform(action, visible),
            itemBuilder: (context) => [
              if (compact)
                PopupMenuItem(
                  value: _Action.copyAll,
                  child: Text(l.copyAllLogs),
                ),
              PopupMenuItem(
                value: _Action.copyResults,
                enabled: visible.isNotEmpty,
                child: Text(l.logsOnlyMatches),
              ),
              PopupMenuItem(value: _Action.export, child: Text(l.exportLogs)),
              const PopupMenuDivider(),
              PopupMenuItem(
                value: _Action.clear,
                child: Text(
                  l.clearLogs,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _filters(
    List<RecentLogEntry> entries, {
    required bool compact,
    required List<Widget> actions,
  }) {
    final levels = <(LogLevel?, String)>[
      (null, l.all),
      (LogLevel.info, l.info),
      (LogLevel.warning, l.logsWarning),
      (LogLevel.error, l.logsError),
    ];
    return Padding(
      padding: EdgeInsets.fromLTRB(compact ? 12 : 20, 0, compact ? 8 : 12, 0),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              primary: false,
              child: Row(
                children: [
                  for (final (level, label) in levels)
                    _LevelTab(
                      label: label,
                      level: level,
                      selected: _level == level,
                      count: level == null
                          ? entries.length
                          : entries.where((e) => e.level == level).length,
                      onTap: () => _change(() => _level = level),
                    ),
                ],
              ),
            ),
          ),
          ...actions,
          _LogButton(
            label: _hidePerf ? l.logsShowPerf : l.logsHidePerf,
            icon: _hidePerf
                ? Symbols.visibility_off_rounded
                : Symbols.monitoring_rounded,
            iconOnly: compact,
            accent: _hidePerf,
            onPressed: () => _change(() {
              _hidePerf = !_hidePerf;
              if (_hidePerf && _module == 'perf') _module = null;
            }),
          ),
        ],
      ),
    );
  }

  Widget _footer(bool compact) {
    return Row(
      children: [
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: _LogButton(
                  label: l.logsEnvironment,
                  icon: Symbols.computer_rounded,
                  onPressed: _environment,
                ),
              ),
              const SizedBox(width: 4),
              Flexible(
                child: _LogButton(
                  label: l.logsLocalData,
                  icon: Symbols.storage_rounded,
                  onPressed: () => _showInfo(
                    context,
                    l.logsLocalData,
                    const LogLocalDataSection(),
                  ),
                ),
              ),
            ],
          ),
        ),
        _LogButton(
          label: l.openLogsFolder,
          text: l.logFiles,
          icon: Symbols.folder_open_rounded,
          iconOnly: compact,
          onPressed: _busy ? null : () => _perform(_Action.folder, const []),
        ),
      ],
    );
  }

  Widget _rows(List<RecentLogEntry> visible, bool stacked) {
    if (visible.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          primary: false,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _filtered ? l.logsNoMatch : l.logsEmptyHint,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppDesignTokens.inkSubtleOf(context)),
                ),
                if (_filtered)
                  PressScale(
                    child: TextButton(
                      onPressed: _reset,
                      child: Text(l.logsReset),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }
    return Scrollbar(
      controller: _scroll,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: ListView.builder(
          controller: _scroll,
          primary: false,
          itemCount: visible.length,
          padding: const EdgeInsets.only(bottom: 8),
          itemBuilder: (context, index) {
            final entry = visible[index];
            return _LogRow(
              key: ObjectKey(entry),
              entry: entry,
              stacked: stacked,
              query: _highlight,
              onTap: () => _showEntry(context, entry),
            );
          },
        ),
      ),
    );
  }

  void _selectModule(String? module) => _change(() {
    _module = module;
    if (module == 'perf') _hidePerf = false;
  });
  void _sort() => _change(() => _newestFirst = !_newestFirst);

  Future<void> _perform(_Action action, List<RecentLogEntry> visible) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      switch (action) {
        case _Action.copyAll:
          await _logger.flush();
          final buffer = StringBuffer();
          for (final file in await _logger.files()) {
            final content = await file.readAsString();
            if (content.trim().isEmpty) continue;
            buffer.writeln('=== ${file.uri.pathSegments.last} ===');
            buffer.writeln(content);
          }
          if (mounted)
            await _copy(context, buffer.toString().trim(), l.copiedAllLogs);
        case _Action.copyResults:
          await _copy(context, visible.map(_line).join('\n'), l.logsCopied);
        case _Action.export:
          final bytes = await _logger.exportZip();
          if (!mounted) return;
          if (bytes.isEmpty) {
            showAppToast(context, l.noLogsToExport);
            return;
          }
          final date = DateTime.now()
              .toIso8601String()
              .substring(0, 19)
              .replaceAll(RegExp(r'[^0-9]'), '');
          final target = await FilePicker.platform.saveFile(
            dialogTitle: l.exportLogs,
            fileName: 'han1me-logs-$date.zip',
            type: FileType.custom,
            allowedExtensions: const ['zip'],
          );
          if (target == null) return;
          // Windows 的文件选择器只返回保存位置，写入完成后才显示成功提示。
          await saveLogArchive(target, bytes);
          if (mounted) showAppToast(context, l.logsExported);
        case _Action.folder:
          final dir = _logger.directory;
          if (dir != null &&
              await dir.exists() &&
              await launchUrl(dir.uri, mode: LaunchMode.externalApplication))
            return;
          if (mounted) showAppToast(context, l.logsFolderUnavailable);
        case _Action.clear:
          final confirmed = await showAppDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(l.clearLogs),
              content: Text(l.clearLogsDescription),
              actions: [
                PressScale(
                  child: TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: Text(l.cancel),
                  ),
                ),
                PressScale(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: Theme.of(ctx).colorScheme.error,
                      foregroundColor: Theme.of(ctx).colorScheme.onError,
                    ),
                    onPressed: () => Navigator.pop(ctx, true),
                    child: Text(l.clear),
                  ),
                ),
              ],
            ),
          );
          if (!mounted || confirmed != true) return;
          await _logger.clear();
          if (!mounted) return;
          _reset();
          setState(() {
            _paused = false;
            _refresh();
          });
          showAppToast(context, l.logsCleared);
      }
    } catch (_) {
      if (mounted)
        showAppToast(
          context,
          action == _Action.folder
              ? l.logsFolderUnavailable
              : l.logsActionFailed,
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _environment() async {
    final settings = ref.read(settingsProvider).valueOrNull;
    final logger = _logger;
    final proxy = switch (settings?.proxyMode) {
      'custom' => l.proxyCustom,
      'system' => l.proxySystem,
      _ => l.proxyDirect,
    };
    final network = settings == null
        ? '—'
        : '$proxy · ${settings.useBuiltInHosts ? l.logsBuiltInHostsOn : l.logsBuiltInHostsOff}';
    const flutter = String.fromEnvironment('FLUTTER_VERSION');
    final engine = [
      if (flutter.isNotEmpty) 'Flutter $flutter',
      'Dart ${Platform.version.split(' ').first}',
    ].join(' · ');
    await _showInfo(
      context,
      l.logsEnvironment,
      _Environment(
        version: appLoggerVersionLabel,
        system: windowsVersionLabel(Platform.operatingSystemVersion, true),
        network: network,
        engine: engine,
        logger: logger,
      ),
    );
  }
}

@visibleForTesting
Future<void> saveLogArchive(String path, List<int> bytes) async {
  await File(path).writeAsBytes(bytes, flush: true);
}

String _line(RecentLogEntry entry) =>
    '${entry.time.toIso8601String()} ${entry.level.label}${entry.tag.isEmpty ? '' : '[${entry.tag}]'} ${entry.text}';

Future<void> _copy(BuildContext context, String text, String message) async {
  final l = AppLocalizations.of(context)!;
  if (text.isEmpty) {
    showAppToast(context, l.noLogsToExport);
    return;
  }
  try {
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) showAppToast(context, message);
  } on PlatformException {
    if (context.mounted) showAppToast(context, l.logsActionFailed);
  }
}

Color _tone(BuildContext context, LogLevel? level) => switch (level) {
  LogLevel.error => Theme.of(context).colorScheme.error,
  LogLevel.warning =>
    heroIsDark(context) ? const Color(0xffedbc78) : const Color(0xff90540b),
  _ => AppDesignTokens.inkSubtleOf(context),
};

class _LogButton extends StatelessWidget {
  const _LogButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.text,
    this.iconOnly = false,
    this.accent = false,
  });
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final String? text;
  final bool iconOnly, accent;

  @override
  Widget build(BuildContext context) {
    final color = onPressed == null
        ? Theme.of(context).disabledColor
        : accent
        ? AppDesignTokens.accentOf(context)
        : AppDesignTokens.inkSubtleOf(context);
    return Tooltip(
      message: label,
      child: PressScale(
        enabled: onPressed != null,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            onTap: onPressed,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 17, color: color),
                  if (!iconOnly) ...[
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        text ?? label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: color,
                          fontWeight: FontWeight.w500,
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

class _SearchBox extends StatelessWidget {
  const _SearchBox({
    required this.controller,
    required this.focus,
    required this.onChanged,
    required this.onClear,
  });
  final TextEditingController controller;
  final FocusNode focus;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final muted = AppDesignTokens.inkSubtleOf(context);
    final radius = BorderRadius.circular(AppRadius.sm);
    return TextField(
      controller: controller,
      focusNode: focus,
      onChanged: onChanged,
      style: TextStyle(fontSize: 13, color: AppDesignTokens.inkOf(context)),
      decoration: InputDecoration(
        hintText: l.logsSearch,
        hintStyle: TextStyle(fontSize: 13, color: muted),
        prefixIcon: Icon(Symbols.search_rounded, size: 18, color: muted),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 40,
          minHeight: 36,
        ),
        suffixIconConstraints: const BoxConstraints.tightFor(height: 36),
        suffixIcon: controller.text.isEmpty
            ? MediaQuery.sizeOf(context).width > 1050 &&
                      MediaQuery.textScalerOf(context).scale(1) <= 1.2
                  ? Align(
                      widthFactor: 1,
                      alignment: Alignment.centerRight,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: Text(
                          'Ctrl+F',
                          style: TextStyle(fontSize: 11, color: muted),
                        ),
                      ),
                    )
                  : null
            : PressScale(
                child: IconButton(
                  tooltip: l.clear,
                  onPressed: onClear,
                  icon: Icon(Symbols.close_rounded, color: muted, size: 16),
                ),
              ),
        filled: true,
        fillColor: AppDesignTokens.fieldFillOf(context),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          vertical: 10,
          horizontal: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(
            color: AppDesignTokens.accentOf(context),
            width: 1.5,
          ),
        ),
      ),
    );
  }
}

class _LevelTab extends StatelessWidget {
  const _LevelTab({
    required this.level,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });
  final LogLevel? level;
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected
        ? AppDesignTokens.inkOf(context)
        : AppDesignTokens.inkSubtleOf(context);
    return Padding(
      padding: const EdgeInsets.only(right: 20),
      child: Semantics(
        button: true,
        selected: selected,
        child: PressScale(
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(AppRadius.xs),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 2),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    width: 2,
                    color: selected
                        ? AppDesignTokens.accentOf(context)
                        : Colors.transparent,
                  ),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 14,
                      color: color,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 13,
                      color: _tone(context, count == 0 ? null : level),
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ModuleMenu extends StatelessWidget {
  const _ModuleMenu({
    required this.modules,
    required this.value,
    required this.onChanged,
    this.compact = false,
  });
  final List<String> modules;
  final String? value;
  final ValueChanged<String?> onChanged;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final active = AppDesignTokens.accentOf(context);
    final color = value == null ? AppDesignTokens.inkSubtleOf(context) : active;
    return PopupMenuButton<String>(
      tooltip: value == null ? l.logsModule : '${l.logsModule} · $value',
      onSelected: (module) => onChanged(module.isEmpty ? null : module),
      itemBuilder: (context) => [
        for (final module in ['', ...modules])
          CheckedPopupMenuItem(
            value: module,
            checked: module == (value ?? ''),
            child: Text(module.isEmpty ? l.all : module),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: compact
            ? SizedBox(
                width: 36,
                child: Icon(
                  Symbols.filter_list_rounded,
                  size: 18,
                  color: color,
                ),
              )
            : Row(
                children: [
                  Flexible(
                    child: Text(
                      value ?? l.logsModule,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: color),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Symbols.keyboard_arrow_down_rounded,
                    color: color,
                    size: 16,
                  ),
                ],
              ),
      ),
    );
  }
}

class _TimeOrder extends StatelessWidget {
  const _TimeOrder({
    required this.newest,
    required this.onTap,
    this.compact = false,
  });
  final bool newest, compact;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final color = AppDesignTokens.inkSubtleOf(context);
    return Tooltip(
      message: newest ? l.logsOldestFirst : l.logsNewestFirst,
      child: PressScale(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.xs),
          child: Padding(
            padding: EdgeInsets.symmetric(
              vertical: 8,
              horizontal: compact ? 8 : 0,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!compact) ...[
                  Flexible(
                    child: Text(
                      l.logsTime,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                Icon(
                  newest
                      ? Symbols.arrow_downward_rounded
                      : Symbols.arrow_upward_rounded,
                  size: compact ? 18 : 14,
                  color: color,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Columns extends StatelessWidget {
  const _Columns({
    required this.time,
    required this.level,
    required this.module,
    required this.message,
    this.header = false,
    this.action,
  });
  final Widget time, level, module, message;
  final Widget? action;
  final bool header;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
    final muted = AppDesignTokens.inkSubtleOf(context);
    return ColoredBox(
      color: header ? muted.withValues(alpha: .055) : Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.only(left: 20, right: 12),
        child: DefaultTextStyle.merge(
          style: TextStyle(
            fontSize: 12,
            color: muted,
            fontWeight: header ? FontWeight.w500 : FontWeight.w400,
          ),
          child: Row(
            children: [
              SizedBox(
                width: 88 * scale,
                child: Align(alignment: Alignment.centerLeft, child: time),
              ),
              SizedBox(width: 68 * scale, child: level),
              SizedBox(width: 124 * scale, child: module),
              const SizedBox(width: 12),
              Expanded(child: message),
              SizedBox(width: 36, child: action),
            ],
          ),
        ),
      ),
    );
  }
}

class _LogRow extends StatelessWidget {
  const _LogRow({
    super.key,
    required this.entry,
    required this.stacked,
    required this.query,
    required this.onTap,
  });
  final RecentLogEntry entry;
  final bool stacked;
  final RegExp? query;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final muted = AppDesignTokens.inkSubtleOf(context);
    final time = Text(
      entry.timeLabel,
      style: TextStyle(fontSize: 13, fontFamily: 'Consolas', color: muted),
    );
    final level = Text(
      entry.level.label,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: _tone(context, entry.level),
      ),
    );
    final module = Tooltip(
      message: entry.tag,
      child: Text(
        entry.tag.isEmpty ? '—' : entry.tag,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 13, color: muted),
      ),
    );
    final style = TextStyle(
      fontSize: 13,
      height: 1.5,
      color: AppDesignTokens.inkOf(context),
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final match = query?.firstMatch(entry.text);
    final message = match == null
        ? Text(
            entry.text,
            maxLines: stacked ? 2 : 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          )
        : Text.rich(
            TextSpan(
              children: [
                if (match.start > 0)
                  TextSpan(text: entry.text.substring(0, match.start)),
                TextSpan(
                  text: match.group(0),
                  style: TextStyle(
                    backgroundColor: AppDesignTokens.accentOf(
                      context,
                    ).withValues(alpha: .16),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (match.end < entry.text.length)
                  TextSpan(text: entry.text.substring(match.end)),
              ],
            ),
            maxLines: stacked ? 2 : 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          );
    final action = _LogButton(
      label: l.logsCopyEntry,
      icon: Symbols.content_copy_rounded,
      iconOnly: true,
      onPressed: () => _copy(context, _line(entry), l.logsCopied),
    );
    return CardHover(
      builder: (context, hovered) => Semantics(
        button: true,
        hint: l.logsDetails,
        child: PressScale(
          scale: .998,
          child: InkWell(
            onTap: onTap,
            focusColor: AppDesignTokens.accentOf(
              context,
            ).withValues(alpha: .12),
            hoverColor: AppDesignTokens.accentOf(
              context,
            ).withValues(alpha: .055),
            child: stacked
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 8, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Wrap(
                                spacing: 12,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  time,
                                  level,
                                  if (entry.tag.isNotEmpty) module,
                                ],
                              ),
                            ),
                            action,
                          ],
                        ),
                        message,
                      ],
                    ),
                  )
                : SizedBox(
                    height: MediaQuery.textScalerOf(context).scale(20) + 18,
                    child: _Columns(
                      time: time,
                      level: level,
                      module: module,
                      message: message,
                      action: hovered ? action : null,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

Future<void> _showEntry(BuildContext context, RecentLogEntry entry) {
  final l = AppLocalizations.of(context)!;
  return _showInfo(
    context,
    l.logsDetails,
    SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              Text(
                entry.time.toIso8601String().replaceFirst('T', ' '),
                style: const TextStyle(fontFamily: 'Consolas', fontSize: 13),
              ),
              Text(
                entry.level.label,
                style: TextStyle(
                  color: _tone(context, entry.level),
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (entry.tag.isNotEmpty) Text(entry.tag),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            entry.text,
            style: TextStyle(
              height: 1.6,
              fontSize: 14,
              fontFamily: 'Consolas',
              fontFamilyFallback: const ['Microsoft YaHei', 'Microsoft JhengHei'],
              color: AppDesignTokens.inkOf(context),
            ),
          ),
        ],
      ),
    ),
    action: PressScale(
      child: TextButton.icon(
        onPressed: () => _copy(context, _line(entry), l.logsCopied),
        icon: const Icon(Symbols.content_copy_rounded, size: 18),
        label: Text(l.logsCopyEntry),
      ),
    ),
  );
}

Future<void> _showInfo(
  BuildContext context,
  String title,
  Widget content, {
  Widget? action,
}) => showAppDialog<void>(
  context: context,
  builder: (dialog) => AlertDialog(
    title: Text(
      title,
      style: Theme.of(
        dialog,
      ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
    ),
    scrollable: true,
    content: SizedBox(
      width: AppResponsive.scaled(dialog, action == null ? 480 : 660),
      child: content,
    ),
    actions: [
      if (action != null) action,
      PressScale(
        child: TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: Text(AppLocalizations.of(dialog)!.close),
        ),
      ),
    ],
  ),
);

class _Environment extends StatelessWidget {
  const _Environment({
    required this.version,
    required this.system,
    required this.engine,
    required this.network,
    required this.logger,
  });
  final String version, system, engine, network;
  final AppLogger logger;

  Future<(int, int)> _usage() async {
    await logger.flush();
    final files = await logger.files();
    var size = 0;
    for (final file in files) {
      size += await file.length();
    }
    return (files.length, size);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return FutureBuilder<(int, int)>(
      future: _usage(),
      builder: (context, snapshot) {
        final usage = snapshot.data;
        final rows = [
          (l.logsVersion, version),
          (l.logsSystem, system),
          (l.logsEngine, engine),
          (l.logsNetwork, network),
          (
            l.logFiles,
            [
              if (usage != null) l.logsUsage(formatBytes(usage.$2), usage.$1),
              if (logger.directory != null) logger.directory!.path,
            ].join('\n'),
          ),
        ];
        return SelectionArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (key, value) in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 1,
                        child: Text(
                          key,
                          style: TextStyle(
                            color: AppDesignTokens.inkSubtleOf(context),
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        flex: 3,
                        child: Text(value.isEmpty ? '—' : value),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// 把 Dart 给的系统版本串修正成正确的 Windows 版本名。
///
/// Win11 的 NT 内核版本仍是 10.0。
/// 英文 locale 下 ProductName 常写 "Windows 10 Pro"。
/// 只看字符串会把 Win11 认成 Win10。
/// 可靠的判据是 Build 号。
/// Build 大于等于 22000 即 Windows 11。
/// 22000 是 Win11 首个正式版。
/// 非 Windows 平台原样返回。
/// 抽成顶层函数是为了能被测试直接覆盖。
@visibleForTesting
String windowsVersionLabel(String raw, bool isWindows) {
  final cleaned = raw.trim().replaceAll('"', '');
  if (!isWindows) return cleaned;
  final match = RegExp(r'Build (\d+)').firstMatch(cleaned);
  final build = match == null ? 0 : int.tryParse(match.group(1)!) ?? 0;
  if (build < 22000) return cleaned;
  return cleaned.replaceFirst(RegExp(r'Windows 10'), 'Windows 11');
}
