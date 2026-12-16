import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_dialog.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../domain/models/video.dart';
import '../../domain/models/video_title.dart';
import '../shared/press_scale.dart';

Future<VideoCard?> showCommentEpisodeDialog(
  BuildContext context, {
  required List<VideoCard> episodes,
  required String selectedId,
}) => showAppDialog<VideoCard>(
  context: context,
  builder: (_) => _EpisodePicker(episodes: episodes, selectedId: selectedId),
);

class _EpisodePicker extends StatefulWidget {
  const _EpisodePicker({required this.episodes, required this.selectedId});
  final List<VideoCard> episodes;
  final String selectedId;
  @override
  State<_EpisodePicker> createState() => _EpisodePickerState();
}

class _EpisodePickerState extends State<_EpisodePicker> {
  final _search = TextEditingController();
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || _search.text.isNotEmpty) return;
      final index = widget.episodes.indexWhere(
        (e) => e.id == widget.selectedId,
      );
      if (index < 1) return;
      final position = _scroll.position;
      final offset = (index + .5) * _height - position.viewportDimension / 2;
      _scroll.jumpTo(offset.clamp(0.0, position.maxScrollExtent));
    });
  }

  double get _height => 20 + MediaQuery.textScalerOf(context).scale(26);
  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final muted = AppDesignTokens.inkSubtleOf(context);
    final query = _search.text.trim().toLowerCase();
    final filtered = widget.episodes.indexed
        .where(
          (e) =>
              query.isEmpty ||
              e.$2.title.toLowerCase().contains(query) ||
              e.$2.id.toLowerCase().contains(query) ||
              (e.$1 + 1).toString() == query,
        )
        .toList(growable: false);
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: AppResponsive.scaled(context, 460),
          maxHeight: MediaQuery.sizeOf(context).height * .74,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      l.episodeList,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  PressScale(
                    child: IconButton(
                      tooltip: l.close,
                      onPressed: () => Navigator.pop(context),
                      icon: Icon(Symbols.close_rounded, color: muted, size: 20),
                    ),
                  ),
                ],
              ),
            ),
            if (widget.episodes.length > 8)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: TextField(
                  controller: _search,
                  style: const TextStyle(fontSize: 14),
                  onChanged: (_) {
                    if (_scroll.hasClients) _scroll.jumpTo(0);
                    setState(() {});
                  },
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: l.searchEpisodes,
                    prefixIcon: const Icon(Symbols.search_rounded, size: 19),
                    suffixIcon: query.isEmpty
                        ? null
                        : PressScale(
                            child: IconButton(
                              tooltip: l.clear,
                              onPressed: () => setState(_search.clear),
                              icon: const Icon(Symbols.close_rounded, size: 18),
                            ),
                          ),
                    filled: true,
                    fillColor: AppDesignTokens.fieldFillOf(context),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
            Flexible(
              child: filtered.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(l.noMatchingEpisodes),
                    )
                  : ListView.builder(
                      controller: _scroll,
                      shrinkWrap: true,
                      itemExtent: _height,
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      itemCount: filtered.length,
                      itemBuilder: (context, index) {
                        final (number, episode) = filtered[index];
                        final selected = episode.id == widget.selectedId;
                        final radius = BorderRadius.circular(AppRadius.sm);
                        return Semantics(
                          selected: selected,
                          child: Material(
                            color: selected
                                ? scheme.primary.withValues(alpha: .08)
                                : Colors.transparent,
                            borderRadius: radius,
                            child: PressScale(
                              scale: .99,
                              child: InkWell(
                                onTap: () => Navigator.pop(context, episode),
                                borderRadius: radius,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  child: Row(
                                    children: [
                                      Text(
                                        '${number + 1}'.padLeft(2, '0'),
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                          color: muted,
                                        ),
                                      ),
                                      const SizedBox(width: 16),
                                      Expanded(
                                        child: Tooltip(
                                          message: episode.displayTitle,
                                          child: Text(
                                            episodeTitleAfterNumber(
                                              episode.title,
                                              number + 1,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: selected
                                                  ? FontWeight.w600
                                                  : FontWeight.w400,
                                              color: selected
                                                  ? scheme.primary
                                                  : scheme.onSurface,
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (selected) ...[
                                        const SizedBox(width: 8),
                                        Icon(
                                          Symbols.check_rounded,
                                          color: scheme.primary,
                                          size: 18,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
