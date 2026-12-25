part of 'comic_pages.dart';

class _ReaderPreferences extends StatefulWidget {
  const _ReaderPreferences({required this.values, required this.independent});
  final Map<String, dynamic> values;
  final bool independent;

  @override
  State<_ReaderPreferences> createState() => _ReaderPreferencesState();
}

class _ReaderPreferencesState extends State<_ReaderPreferences> {
  late final draft = {...widget.values};
  late bool independent = widget.independent;
  late int direction = draft['rightToLeft'] == true ? 1 : 0;

  void _set(String key, Object value) => setState(() => draft[key] = value);

  Widget _choice(
    String label,
    bool selected,
    VoidCallback onTap, {
    IconData? icon,
    Color? swatch,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      selected: selected,
      button: true,
      child: InkAction(
        radius: AppRadius.sm,
        color: selected ? scheme.primary : scheme.onSurfaceVariant,
        onTap: onTap,
        child: AnimatedContainer(
          duration: motionDuration(context, AppMotion.brief),
          curve: AppMotion.settle,
          decoration: BoxDecoration(
            borderRadius: AppRadius.all(AppRadius.sm),
            color: selected
                ? scheme.primary.withValues(alpha: .12)
                : Colors.transparent,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (swatch != null) ...[
                DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: swatch,
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: const SizedBox.square(dimension: 16),
                ),
                const SizedBox(width: 6),
              ],
              if (icon != null) ...[
                Icon(icon, size: 18),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(String title, List<Widget> children) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final label = Text(
          title,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
        );
        final body = Wrap(spacing: 4, runSpacing: 4, children: children);
        if (constraints.maxWidth < AppResponsive.scaled(context, 480)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [label, const SizedBox(height: 6), body],
          );
        }
        return Row(
          children: [
            SizedBox(
              width: 108 * AppResponsive.textScaleOf(context),
              child: label,
            ),
            Expanded(child: body),
          ],
        );
      },
    ),
  );

  Widget _slider(
    String title,
    String key, {
    int min = 0,
    int max = 48,
    String? mirror,
  }) {
    final value = (draft[key] as num).toDouble().clamp(
      min.toDouble(),
      max.toDouble(),
    );
    return Row(
      children: [
        SizedBox(
          width: 108 * AppResponsive.textScaleOf(context),
          child: Text(title, style: const TextStyle(fontSize: 13)),
        ),
        Expanded(
          child: Slider(
            min: min.toDouble(),
            max: max.toDouble(),
            value: value,
            onChanged: (next) => setState(() {
              draft[key] = next.round();
              if (mirror != null) draft[mirror] = next.round();
            }),
          ),
        ),
        SizedBox(
          width: 36,
          child: Text(
            '${value.round()}',
            textAlign: TextAlign.end,
            style: const TextStyle(
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }

  Widget _toggle(String title, String key, [String? subtitle]) =>
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        visualDensity: VisualDensity.compact,
        hoverColor: Colors.transparent,
        title: Text(title, style: const TextStyle(fontSize: 14)),
        subtitle: subtitle == null
            ? null
            : Text(
                subtitle,
                style: TextStyle(
                  fontSize: 12,
                  color: AppDesignTokens.inkSubtleOf(context),
                ),
              ),
        value: draft[key] == true,
        onChanged: (value) => _set(key, value),
      );

  Widget _tab(List<Widget> children) => SingleChildScrollView(
    primary: false,
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );

  Widget _layouts(AppLocalizations l, int layout, ValueChanged<int> pick) {
    final scheme = Theme.of(context).colorScheme;
    final items = [
      (0, l.comicSinglePage),
      (2, l.comicDoublePage),
      (6, l.comicHorizontalStrip),
      (5, l.comicScrollContinuous),
      (4, l.comicJoinPages),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l.comicPageLayout,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final count =
                constraints.maxWidth >= AppResponsive.scaled(context, 540)
                ? 5
                : 3;
            final width = (constraints.maxWidth - 8 * (count - 1)) / count;
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (id, name) in items)
                  SizedBox(
                    width: width,
                    child: Semantics(
                      button: true,
                      selected: layout == id,
                      child: InkAction(
                        radius: AppRadius.sm,
                        color: layout == id
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                        onTap: () => pick(id),
                        child: AnimatedContainer(
                          duration: motionDuration(context, AppMotion.standard),
                          curve: AppMotion.settle,
                          padding: const EdgeInsets.symmetric(
                            vertical: 12,
                            horizontal: 4,
                          ),
                          decoration: BoxDecoration(
                            color: layout == id
                                ? scheme.primary.withValues(alpha: .10)
                                : AppDesignTokens.fieldFillOf(context),
                            borderRadius: AppRadius.all(AppRadius.sm),
                            border: Border.all(
                              color: layout == id
                                  ? scheme.primary
                                  : Colors.transparent,
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _PagePreview(layout: id),
                              const SizedBox(height: 8),
                              Text(
                                name,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: layout == id
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _reading(AppLocalizations l) {
    final effect = draft['pageEffect'] as int;
    final mode = draft['mode'] as int;
    final horizontal = mode == 6;
    final vertical = !horizontal && (mode >= 4 || effect == 4);
    final layout = horizontal
        ? 6
        : vertical
        ? (effect == 4 ? 4 : 5)
        : draft['doubleSpread'] == true
        ? 2
        : 0;
    void pick(int id) => setState(() {
      draft['mode'] = id >= 4 ? id : 0;
      draft['doubleSpread'] = id == 2;
      if (id == 4) {
        draft['pageEffect'] = 4;
      } else if (id >= 5 || effect == 4) {
        draft['pageEffect'] = direction;
      }
    });
    return _tab([
      _layouts(l, layout, pick),
      const Divider(height: 20),
      if (!vertical)
        _row(l.comicFlowDirection, [
          for (final (i, text)
              in (horizontal
                      ? [l.comicFlowLTR, l.comicFlowRTL]
                      : [l.comicDirectionRL, l.comicDirectionLR])
                  .indexed)
            _choice(
              text,
              direction == i,
              () {
                direction = i;
                _set('rightToLeft', i == 1);
                if (effect < 2) _set('pageEffect', i);
              },
              icon: i == 0
                  ? Symbols.arrow_forward_rounded
                  : Symbols.arrow_back_rounded,
            ),
        ]),
      if (!horizontal && !vertical)
        _row(l.comicPageEffect, [
          _choice(
            l.comicPageCurl,
            effect < 2,
            () => _set('pageEffect', direction),
          ),
          _choice(
            l.comicAnimDissolve,
            effect == 2,
            () => _set('pageEffect', 2),
          ),
          _choice(l.comicAnimNone, effect == 3, () => _set('pageEffect', 3)),
        ]),
      if (horizontal || effect == 4)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            horizontal ? l.comicHorizontalHint : l.comicNoPageGap,
            style: TextStyle(
              color: AppDesignTokens.inkSubtleOf(context),
              fontSize: 13,
            ),
          ),
        ),
      if (vertical)
        _slider(
          Localizations.localeOf(context).languageCode == 'en'
              ? 'Strip width (%)'
              : '条漫宽度 (%)',
          'stripWidthPercent',
          min: 40,
          max: 100,
        ),
      _slider(l.comicPreload, 'prefetchCount', min: 1, max: 20),
    ]);
  }

  Widget _operation(AppLocalizations l) => _tab([
    _row(l.comicTurnDuration, [
      for (final (i, name) in [
        l.comicSpeedFast,
        l.comicSpeedNormal,
        l.comicSpeedSlow,
      ].indexed)
        _choice(name, draft['turnLevel'] == i, () => _set('turnLevel', i)),
    ]),
    _toggle(l.comicTapLeftRight, 'tapTurn'),
    _toggle(l.comicSwipeTurn, 'swipeTurn'),
    _toggle(l.comicOneHandMode, 'singleHand'),
    _toggle(l.comicReverseTap, 'reverseTap'),
    _toggle(l.comicVolumeKeyTurn, 'volumeKeyTurn'),
    ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      title: Text(l.comicTapZone, style: const TextStyle(fontSize: 14)),
      subtitle: Text(
        l.comicTapZoneCustomHint,
        style: const TextStyle(fontSize: 12),
      ),
      trailing: const Icon(Symbols.chevron_right_rounded, size: 18),
      onTap: () async {
        final result = await Navigator.of(context).push<List<int>>(
          PageRouteBuilder<List<int>>(
            opaque: false,
            barrierColor: Colors.transparent,
            transitionDuration: motionDuration(context, AppMotion.standard),
            reverseTransitionDuration: motionDuration(context, AppMotion.brief),
            pageBuilder: (_, __, ___) => _TapZoneEditorPage(
              initial: List<int>.from(draft['tapZones'] as List),
            ),
            transitionsBuilder: (_, animation, __, child) => FadeTransition(
              opacity: CurveTween(curve: AppMotion.settle).animate(animation),
              child: child,
            ),
          ),
        );
        if (result != null && mounted) _set('tapZones', result);
      },
    ),
  ]);

  Widget _display(AppLocalizations l) => _tab([
    _row(l.comicReaderBackground, [
      for (final color in _ComicReaderPageState.backgroundColors)
        _choice(
          _ComicReaderPageState.backgroundLabel(color, l),
          _ComicReaderPageState.backgroundName(color) == draft['background'],
          () => _set('background', _ComicReaderPageState.backgroundName(color)),
          swatch: color,
        ),
    ]),
    _toggle(l.comicShowStatusBars, 'showStatusBar'),
    _toggle(l.comicExpandToolbar, 'showToolbar'),
    _toggle(l.comicAutoTrim, 'trimEdges', l.comicAutoTrimHint),
    _toggle(l.comicInkMode, 'inkScreen', l.comicInkModeHint),
    _toggle(l.comicKeepAwake, 'keepScreenOn', l.comicKeepAwakeHint),
  ]);

  Widget _margins(AppLocalizations l) => _tab([
    _slider(l.comicPageMargin, 'pagePadding'),
    _slider(l.comicSpreadGap, 'spreadGap', max: 32),
    const Divider(height: 16),
    Text(l.comicHeader, style: const TextStyle(fontWeight: FontWeight.w600)),
    _slider(l.comicSideMargin, 'headerLeft', mirror: 'headerRight'),
    _slider(l.comicTopMargin, 'headerTop'),
    const Divider(height: 16),
    Text(l.comicFooter, style: const TextStyle(fontWeight: FontWeight.w600)),
    _slider(l.comicSideMargin, 'footerLeft', mirror: 'footerRight'),
    _slider(l.comicBottomMargin, 'footerBottom'),
  ]);

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final size = MediaQuery.sizeOf(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      backgroundColor: AppDesignTokens.surfaceOf(context),
      shape: RoundedRectangleBorder(borderRadius: AppRadius.all(AppRadius.lg)),
      child: SizedBox(
        width: (size.width - 32).clamp(0.0, 800.0),
        height: (size.height - 48).clamp(
          0.0,
          AppResponsive.scaled(context, 516),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: size.width < 600 ? 16 : 24,
            vertical: 12,
          ),
          child: DefaultTabController(
            length: 4,
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        l.comicReadingOptions,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Tooltip(
                      message: independent
                          ? l.comicOnlyThisBook
                          : l.comicGlobalSettingsHint,
                      child: Text(
                        l.comicPerComicSettings,
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Switch(
                      value: independent,
                      onChanged: (value) => setState(() => independent = value),
                    ),
                  ],
                ),
                TabBar(
                  labelColor: scheme.primary,
                  unselectedLabelColor: scheme.onSurfaceVariant,
                  indicatorColor: scheme.primary,
                  overlayColor: const WidgetStatePropertyAll(
                    Colors.transparent,
                  ),
                  tabs: [
                    InkTab(text: l.comicGroupReading),
                    InkTab(text: l.comicGroupAction),
                    InkTab(text: l.comicGroupDisplay),
                    InkTab(text: l.comicGroupMargin),
                  ],
                ),
                Expanded(
                  child: Builder(
                    builder: (context) {
                      final controller = DefaultTabController.of(context);
                      return AnimatedBuilder(
                        animation: controller,
                        builder: (context, _) => AppTabStack(
                          index: controller.index,
                          itemCount: 4,
                          itemBuilder: (_, index) => switch (index) {
                            0 => _reading(l),
                            1 => _operation(l),
                            2 => _display(l),
                            _ => _margins(l),
                          },
                        ),
                      );
                    },
                  ),
                ),
                const Divider(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        independent
                            ? l.comicOnlyThisBook
                            : l.comicGlobalSettingsHint,
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    PressScale(
                      child: TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: Text(l.cancel),
                      ),
                    ),
                    const SizedBox(width: 8),
                    PressScale(
                      child: FilledButton(
                        onPressed: () =>
                            Navigator.pop(context, (independent, draft)),
                        child: Text(l.comicConfirm),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PagePreview extends StatelessWidget {
  const _PagePreview({required this.layout});
  final int layout;
  @override
  Widget build(BuildContext context) {
    final ink = IconTheme.of(context).color!;
    Widget leaf(double width, double height, [double opacity = 1]) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: ink.withValues(alpha: .15 * opacity),
        border: Border.all(
          color: ink.withValues(alpha: .85 * opacity),
          width: 1.25,
        ),
        borderRadius: AppRadius.all(AppRadius.xs),
      ),
    );
    return SizedBox(
      height: 40,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: switch (layout) {
          0 => leaf(28, 40),
          2 => Row(spacing: 2, children: [leaf(28, 40), leaf(28, 40)]),
          6 => ClipRect(
            child: SizedBox(
              width: 64,
              height: 40,
              child: OverflowBox(
                minWidth: 0,
                maxWidth: double.infinity,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 2,
                  children: [leaf(28, 40, .5), leaf(28, 40), leaf(28, 40, .5)],
                ),
              ),
            ),
          ),
          5 => Column(spacing: 4, children: [leaf(32, 18), leaf(32, 18)]),
          _ => Stack(
            alignment: Alignment.center,
            children: [
              leaf(32, 40),
              SizedBox(width: 32, child: Divider(height: 1, color: ink)),
            ],
          ),
        },
      ),
    );
  }
}

class _ReaderOutline extends StatefulWidget {
  const _ReaderOutline({required this.comic, required this.page});
  final ComicDetail comic;
  final int page;
  @override
  State<_ReaderOutline> createState() => _ReaderOutlineState();
}

class _ReaderOutlineState extends State<_ReaderOutline> {
  late int page = widget.page;
  late final _field = TextEditingController(text: '${page + 1}');
  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _choose(int index) =>
      Navigator.pop(context, (page: page, chapter: index));

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final comic = widget.comic;
    final total = comic.imageUrls.length;
    final current = comic.currentChapterId == null
        ? 0
        : comic.chapters.indexWhere((c) => c.id == comic.currentChapterId);
    final scheme = Theme.of(context).colorScheme;
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      backgroundColor: AppDesignTokens.surfaceOf(context),
      shape: RoundedRectangleBorder(borderRadius: AppRadius.all(AppRadius.lg)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: AppResponsive.scaled(context, 504),
          maxHeight: MediaQuery.sizeOf(context).height * .76,
        ),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l.comicOutline,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  PressScale(
                    child: IconButton(
                      onPressed: () => Navigator.pop(context),
                      tooltip: l.close,
                      icon: Icon(
                        Symbols.close_rounded,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  SizedBox(
                    width: 76,
                    child: TextField(
                      controller: _field,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: InputDecoration(
                        labelText: l.pageNumber,
                        isDense: true,
                      ),
                      onChanged: (value) => setState(
                        () => page = ((int.tryParse(value) ?? 1) - 1).clamp(
                          0,
                          total - 1,
                        ),
                      ),
                      onSubmitted: (_) => _choose(current),
                    ),
                  ),
                  Expanded(
                    child: Slider(
                      value: page.toDouble(),
                      max: total > 1 ? total - 1.0 : 1,
                      onChanged: total < 2
                          ? null
                          : (v) => setState(() {
                              page = v.round();
                              _field.text = '${page + 1}';
                            }),
                    ),
                  ),
                  Text('/ $total'),
                  const SizedBox(width: 12),
                  PressScale(
                    child: FilledButton(
                      onPressed: () => _choose(current),
                      child: Text(l.comicConfirm),
                    ),
                  ),
                ],
              ),
              if (comic.chapters.length > 1) ...[
                const Divider(height: 24),
                Flexible(
                  child: ListView.builder(
                    primary: false,
                    shrinkWrap: true,
                    itemCount: comic.chapters.length,
                    itemBuilder: (context, i) {
                      final chapter = comic.chapters[i];
                      final title = chapter.title.isEmpty
                          ? l.comicChapterN(chapter.number)
                          : chapter.title;
                      return InkAction(
                        color: i == current ? scheme.primary : scheme.onSurface,
                        onTap: () => _choose(i),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 12,
                            horizontal: 4,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (i == current)
                                const Icon(Symbols.menu_book_rounded, size: 18),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
