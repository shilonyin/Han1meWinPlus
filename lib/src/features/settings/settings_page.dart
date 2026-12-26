import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:material_symbols_icons/symbols.dart';
import '../../../l10n/app_localizations.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_responsive.dart';
import '../../core/app_shell.dart';

import '../shared/app_page_transition.dart';
import '../shared/hero_theme.dart';
import '../shared/ink_action.dart';
import '../shared/press_scale.dart';
import 'settings_landscape.dart';
import 'about_page.dart';
import 'comment_settings_page.dart';
import 'hotkey_settings_page.dart';
import 'language_settings_page.dart';
import 'layout_settings_page.dart';
import 'log_settings_page.dart';
import 'network_settings_page.dart';
import 'playback_settings_page.dart';
import 'selection_settings_pages.dart';
import 'settings_list.dart';
import 'settings_pane_scope.dart';
import 'storage_settings_page.dart';
import 'theme_settings_page.dart';
import 'webdav_settings_page.dart';
import '../shared/app_top_bar.dart';

/// One entry in the settings navigation, used by both layouts.
class _SettingsEntry {
  const _SettingsEntry(this.icon, this.label, this.page, this.route);

  final IconData icon;
  final String label;
  final Widget page;
  final String route;
}

Map<String, String> _settingsSubtitles(AppLocalizations l10n) => {
  'layout': l10n.subLayout,
  'playback': l10n.subPlayback,
  'hotkeys': l10n.subHotkeys,
  'network': l10n.subNetwork,
  'webdav': l10n.subWebdav,
  'previews': l10n.subPreviews,
  'comments': l10n.subComments,
  'language': l10n.subLanguage,
  'storage': l10n.subStorage,
  'logs': l10n.subLogs,
};

/// Grouped only where the group adds meaning; order matches the reading order
/// of the old single-column list.
List<(String, List<_SettingsEntry>)> _settingsSections(
  AppLocalizations l10n, {
  FocusNode? logSearch,
}) => [
  (
    l10n.appearance,
    [
      _SettingsEntry(
        Symbols.palette_rounded,
        l10n.themeAndColor,
        const ThemeSettingsPage(),
        '/settings/theme',
      ),
      _SettingsEntry(
        Symbols.dashboard_customize_rounded,
        l10n.interfaceLayout,
        const LayoutSettingsPage(),
        '/settings/layout',
      ),
      // 显示语言属于外观层，从「内容」组移上来。
      _SettingsEntry(
        Symbols.translate_rounded,
        l10n.languageSettings,
        const LanguageSettingsPage(),
        '/settings/language',
      ),
    ],
  ),
  (
    l10n.playback,
    [
      _SettingsEntry(
        Symbols.smart_display_rounded,
        l10n.playbackSettings,
        const PlaybackSettingsPage(),
        '/settings/playback',
      ),
      _SettingsEntry(
        Symbols.keyboard_rounded,
        l10n.settingsHotkeys,
        const HotkeySettingsPage(),
        '/settings/hotkeys',
      ),
    ],
  ),
  (
    l10n.network,
    [
      _SettingsEntry(
        Symbols.language_rounded,
        l10n.networkSettings,
        const NetworkSettingsPage(),
        '/settings/network',
      ),
      _SettingsEntry(
        Symbols.cloud_sync_rounded,
        l10n.webDavSettings,
        const WebDavSettingsPage(),
        '/settings/webdav',
      ),
    ],
  ),
  (
    l10n.content,
    [
      _SettingsEntry(
        Symbols.calendar_month_rounded,
        l10n.previewSource,
        const PreviewSourceSettingsPage(),
        '/settings/previews',
      ),
      _SettingsEntry(
        Symbols.forum_rounded,
        l10n.commentSettings,
        const CommentSettingsPage(),
        '/settings/comments',
      ),
    ],
  ),
  (
    l10n.storage,
    [
      _SettingsEntry(
        Symbols.sd_storage_rounded,
        l10n.storage,
        const StorageSettingsPage(),
        '/settings/storage',
      ),
    ],
  ),
  (
    l10n.other,
    [
      _SettingsEntry(
        Symbols.receipt_long_rounded,
        l10n.logs,
        LogSettingsPage(embedded: true, searchFocus: logSearch),
        '/settings/logs',
      ),
      _SettingsEntry(
        Symbols.info_rounded,
        l10n.about,
        const AboutPage(),
        '/settings/about',
      ),
    ],
  ),
];

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, this.initialPane});

  /// 打开时落在哪个分类（路由里的 `?pane=theme`）。为空时落在第一个。
  ///
  /// 用途：`--preview=/settings?pane=theme` 逐页截图；也方便别的页面直接深链到
  /// 某个设置分类。匹配的是分类对应路由的**最后一段**（`theme`、`layout`…）。
  final String? initialPane;

  /// Below this width the two panes do not fit, so the categories fall back to
  /// a plain pushed list.
  static const double minPaneWidth = settingsPaneMinWidth;

  @override
  Widget build(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= minPaneWidth
      ? _SettingsPanes(initialPane: initialPane)
      : const _SettingsCategoryList();
}

/// Wide layout: categories on the left, the selected page on the right.
class _SettingsPanes extends StatefulWidget {
  const _SettingsPanes({this.initialPane});

  /// 初始选中的分类（路由 `?pane=` 的最后一段），为空时用第一个。
  final String? initialPane;

  @override
  State<_SettingsPanes> createState() => _SettingsPanesState();
}

class _SettingsPanesState extends State<_SettingsPanes> {
  var _group = 0;
  var _item = 0;
  var _appliedInitialPane = false;
  final _focusNodes = <String, FocusNode>{};
  final _logSearch = FocusNode();

  int _flatIndex(
    List<(String, List<_SettingsEntry>)> sections,
    int group,
    int item,
  ) {
    var index = 0;
    for (var g = 0; g < sections.length; g++) {
      if (g == group) return index + item;
      index += sections[g].$2.length;
    }
    return index;
  }

  bool _selectPaneByName(
    List<(String, List<_SettingsEntry>)> sections,
    String pane,
  ) {
    for (var g = 0; g < sections.length; g++) {
      for (var i = 0; i < sections[g].$2.length; i++) {
        // 路由形如 `/settings/theme`，取最后一段比对。
        final segments = sections[g].$2[i].route.split('/');
        if (segments.last == pane) {
          if (g == _group && i == _item) return false;
          _group = g;
          _item = i;
          return true;
        }
      }
    }
    return false;
  }

  @override
  void didUpdateWidget(covariant _SettingsPanes oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextPane = widget.initialPane;
    if (nextPane != null &&
        nextPane.isNotEmpty &&
        nextPane != oldWidget.initialPane) {
      final sections = _settingsSections(AppLocalizations.of(context)!);
      _selectPaneByName(sections, nextPane);
    }
  }

  @override
  void dispose() {
    _logSearch.dispose();
    for (final node in _focusNodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _step(
    List<(String, List<_SettingsEntry>)> sections,
    String route,
    int delta,
  ) {
    final entries = [
      for (final (g, section) in sections.indexed)
        for (final (i, item) in section.$2.indexed) (g, i, item.route),
    ];
    final target = entries.indexWhere((item) => item.$3 == route) + delta;
    if (target < 0 || target >= entries.length) return;
    final (group, item, next) = entries[target];
    setState(() {
      _group = group;
      _item = item;
    });
    final node = _focusNodes[next];
    node?.requestFocus();
    final itemContext = node?.context;
    if (itemContext != null)
      Scrollable.ensureVisible(
        itemContext,
        alignment: delta > 0 ? 1 : 0,
        alignmentPolicy: delta > 0
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
            : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        duration: motionDuration(context, AppMotion.brief),
        curve: AppMotion.settle,
      );
  }

  /// 把 `?pane=theme` 解析成 (group, item)。只在第一次 build 时做一次：
  /// 之后用户自己点导航就不能再被它拽回去。
  ///
  /// 放在 build 里而不是 initState：`AppLocalizations.of(context)` 依赖
  /// Localizations 祖先，initState 阶段还拿不到（会抛）。
  void _applyInitialPaneIfNeeded(BuildContext context) {
    if (_appliedInitialPane) return;
    _appliedInitialPane = true;
    final pane = widget.initialPane;
    if (pane == null || pane.isEmpty) return;
    final sections = _settingsSections(AppLocalizations.of(context)!);
    _selectPaneByName(sections, pane);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    _applyInitialPaneIfNeeded(context);
    final sections = _settingsSections(l10n, logSearch: _logSearch);
    final flatEntries = <_SettingsEntry>[
      for (final section in sections) ...section.$2,
    ];
    final selectedFlat = _flatIndex(sections, _group, _item);
    final selected = sections[_group].$2[_item];
    final pane = selected.route.split('/').last;
    final subtitle = _settingsSubtitles(l10n)[pane];
    final background = AppDesignTokens.pageBackgroundOf(context);
    return Scaffold(
      backgroundColor: background,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: AppResponsive.scaled(context, 204).clamp(188, 264),
            child: ScrollConfiguration(
              // 设置左栏保留极简视觉，不叠灰色滚动条。
              behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
              child: SingleChildScrollView(
                primary: false,
                padding: const EdgeInsets.fromLTRB(16, 24, 12, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 12, bottom: 12),
                    child: Text(
                      l10n.settings,
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w700,
                        color: heroInkOf(context),
                      ),
                    ),
                  ),
                  for (final (g, section) in sections.indexed) ...[
                    if (section.$2.length == 1 &&
                        section.$1 == section.$2.single.label)
                      const SizedBox(height: 16)
                    else
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                        child: Semantics(
                          header: true,
                          child: Text(
                            section.$1,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: AppDesignTokens.inkSubtleOf(context),
                            ),
                          ),
                        ),
                      ),
                    for (final (i, entry) in section.$2.indexed)
                      CallbackShortcuts(
                        bindings: {
                          if (pane == 'logs')
                            const SingleActivator(
                              LogicalKeyboardKey.keyF,
                              control: true,
                            ): _logSearch.requestFocus,
                          const SingleActivator(
                            LogicalKeyboardKey.arrowUp,
                          ): () =>
                              _step(sections, entry.route, -1),
                          const SingleActivator(
                            LogicalKeyboardKey.arrowDown,
                          ): () =>
                              _step(sections, entry.route, 1),
                        },
                        child: _NavItem(
                          focusNode: _focusNodes.putIfAbsent(
                            entry.route,
                            () => FocusNode(debugLabel: entry.route),
                          ),
                          icon: entry.icon,
                          label: entry.label,
                          selected: g == _group && i == _item,
                          onTap: () {
                            if (g == _group && i == _item) return;
                            setState(() {
                              _group = g;
                              _item = i;
                            });
                          },
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _PaneHeader(
                  title: selected.label,
                  quiet: pane != "theme",
                  subtitle: pane == 'theme'
                      ? const ThemeSelectionSummary()
                      : subtitle == null
                      ? null
                      : Text(subtitle),
                ),
                Expanded(
                  child: AppTabStack(
                    axis: Axis.vertical,
                    index: selectedFlat,
                    itemCount: flatEntries.length,
                    itemBuilder: (_, index) => flatEntries[index].page,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PaneHeader extends StatelessWidget {
  const _PaneHeader({required this.title, required this.quiet, this.subtitle});

  final bool quiet;

  final String title;
  final Widget? subtitle;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final compact =
        size.height < 650 || MediaQuery.textScalerOf(context).scale(1) > 1.4;
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(child: SettingsLandscape(quiet: quiet)),
        ),
        SettingsContentFrame(
          child: Container(
            alignment: Alignment.centerLeft,
            constraints: BoxConstraints(minHeight: compact ? 76 : 120),
            padding: EdgeInsets.symmetric(vertical: compact ? 12 : 20),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: compact ? 22 : 27,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                            color: heroInkOf(context),
                          ),
                        ),
                      ),
                      if (subtitle != null && !compact) ...[
                        const SizedBox(height: 8),
                        DefaultTextStyle(
                          style: TextStyle(
                            color: heroInkSubtleOf(context),
                            fontSize: 14,
                            height: 1.4,
                          ),
                          child: subtitle!,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.focusNode,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final FocusNode focusNode;
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = AppDesignTokens.accentOf(context);
    final foreground = selected ? accent : AppDesignTokens.inkOf(context);
    final dur = motionDuration(context, AppMotion.standard);
    return Semantics(
      selected: selected,
      button: true,
      child: AnimatedContainer(
        duration: dur,
        curve: AppMotion.settle,
        decoration: BoxDecoration(
          color: selected ? accent.withValues(alpha: .08) : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        child: InkAction(
          scale: .985,
          radius: AppRadius.sm,
          color: foreground,
          hoverColor: selected ? accent : Color.lerp(foreground, accent, .72),
          focusNode: focusNode,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: dur,
                  curve: selected ? AppMotion.glide : AppMotion.crispExit,
                  width: 3,
                  height: selected ? 16 : 0,
                  decoration: BoxDecoration(
                    color: accent,
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                  ),
                ),
                const SizedBox(width: 8),
                Icon(icon, size: 18, fill: selected ? 1 : 0),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 14,
                      height: 20 / 14,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Narrow layout: the original single-column list of categories.
class _SettingsCategoryList extends ConsumerWidget {
  const _SettingsCategoryList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    // 与宽窗布局一致：分类标题用中性强文本色，不跟选中项抢主题色。
    Text sectionTitle(String value) => Text(
      value,
      style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
    );
    final sections = _settingsSections(l10n);
    return Scaffold(
      appBar: permanentNavigationDrawer(context)
          ? null
          : AppTopBar(
              leading: permanentNavigationDrawer(context)
                  ? null
                  : PressScale(
                      child: IconButton(
                        // 抽屉入口在窄窗（<600 逻辑像素）才出现，图标是个汉堡，光看图标
                        // 猜不出点开是什么；补 tooltip 让鼠标有提示、读屏有名字。
                        tooltip: l10n.navigationDrawer,
                        onPressed: openAppDrawer,
                        icon: const Icon(Symbols.menu_rounded),
                      ),
                    ),
              title: Text(l10n.settings),
            ),
      body: SettingsList(
        contentPadding: EdgeInsets.only(
          bottom: MediaQuery.paddingOf(context).bottom,
        ),
        // 窄屏单栏也按可用宽度限宽，窗口拉宽时不让分类列表一条条铺到边缘。
        maxWidth: settingsContentWidth(MediaQuery.sizeOf(context).width),
        sections: [
          for (final section in sections)
            SettingsSection(
              title: sectionTitle(section.$1),
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              tiles: [
                for (final entry in section.$2)
                  SettingsTile.navigation(
                    leading: Icon(entry.icon),
                    title: Text(entry.label),
                    value: const Icon(Symbols.chevron_right_rounded),
                    onPressed: (context) => context.push(entry.route),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
