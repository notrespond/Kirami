import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../core/router/kirami_page_transitions.dart';
import '../../../core/widgets/pili_loader.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../ui/widgets/bili_network_image.dart';
import '../engine/anime_source_parser.dart';
import '../models/anime_item.dart';
import '../models/anime_source.dart';
import '../state/anime_providers.dart';
import '../state/anime_search_grouping.dart';

/// Opens the grouped source picker and returns the selected hit.
Future<AnimeSearchHit?> showAnimeSourcePicker(
  BuildContext context, {
  required String title,
  required List<AnimeSource> sources,
  String? alternateTitle,
  List<AnimeSearchHit>? initialHits,
}) {
  return showGeneralDialog<AnimeSearchHit>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭搜源',
    barrierColor: Colors.black.withValues(alpha: 0.42),
    transitionDuration: KiramiDesktopFadeTransitionBuilder.enterDuration,
    pageBuilder: (context, animation, secondaryAnimation) =>
        _SourcePickerDialog(
          title: title,
          sources: sources,
          alternateTitle: alternateTitle,
          initialHits: initialHits,
        ),
    transitionBuilder: KiramiDesktopFadeTransitionBuilder.buildRouteTransitions,
  );
}

/// Public row used by the direct-search tab. The picker itself renders the
/// private tile inside grouped cards.
class AnimeSearchHitRow extends StatelessWidget {
  const AnimeSearchHitRow({
    super.key,
    required this.hit,
    required this.index,
    required this.onTap,
    this.onDetail,
  });

  final AnimeSearchHit hit;
  final int index;
  final VoidCallback onTap;
  final VoidCallback? onDetail;

  @override
  Widget build(BuildContext context) {
    return _SourceHitTile(
      hit: hit,
      onTap: onTap,
      onDetail: onDetail,
      sourceLabel: hit.sourceName,
    );
  }
}

class _SourcePickerDialog extends ConsumerStatefulWidget {
  const _SourcePickerDialog({
    required this.title,
    required this.sources,
    this.alternateTitle,
    this.initialHits,
  });

  final String title;
  final List<AnimeSource> sources;
  final String? alternateTitle;

  /// When provided, the dialog opens with these already-grouped hits and
  /// skips the network search entirely (used by the aggregated source cards).
  final List<AnimeSearchHit>? initialHits;

  @override
  ConsumerState<_SourcePickerDialog> createState() =>
      _SourcePickerDialogState();
}

class _SourcePickerDialogState extends ConsumerState<_SourcePickerDialog> {
  final _hits = <AnimeSearchHit>[];
  final _sourceErrors = <String, String>{};
  final _chipScroll = ScrollController();
  final _listScroll = ScrollController();

  /// Grouping is expensive enough that it must never run inside `build()`:
  /// every pointer hover rebuilds this dialog.
  List<AnimeSearchSourceGroup> _groups = const [];
  int _total = 0;
  String? _selectedSourceId;
  bool _loading = true;

  /// Entrance animation is only allowed for the first paint of a freshly
  /// opened dialog. Any filter interaction disables it permanently so chips
  /// never replays a staggered animation or recreates controllers.
  bool _entranceActive = true;
  bool _filterTouched = false;

  late final List<String> _variants;

  @override
  void initState() {
    super.initState();
    _variants = _buildVariants();
    final initial = widget.initialHits;
    if (initial != null) {
      _hits.addAll(initial);
      _loading = false;
    }
    _recomputeGroups();
    if (initial == null) {
      unawaited(_search());
    }
  }

  /// Search keywords in priority order: the display title, its cleaned form,
  /// then the original/alternate title and its cleaned form.
  List<String> _buildVariants() {
    final values = <String>[];
    void add(String value) {
      final text = value.trim();
      if (text.isEmpty || values.contains(text)) return;
      values.add(text);
    }

    add(widget.title);
    add(cleanAnimeTitle(widget.title));
    final alternate = widget.alternateTitle?.trim() ?? '';
    if (alternate.isNotEmpty) {
      add(alternate);
      add(cleanAnimeTitle(alternate));
    }
    return values;
  }

  @override
  void dispose() {
    _chipScroll.dispose();
    _listScroll.dispose();
    super.dispose();
  }

  void _recomputeGroups() {
    _groups = groupSearchHits(widget.sources, _hits);
    _total = _groups.fold<int>(0, (sum, group) => sum + group.hits.length);
  }

  void _setHits(List<AnimeSearchHit> next) {
    setState(() {
      _hits
        ..clear()
        ..addAll(next);
      _recomputeGroups();
    });
  }

  void _selectSource(String? sourceId) {
    setState(() {
      _selectedSourceId = sourceId;
      _filterTouched = true;
      _entranceActive = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_listScroll.hasClients) _listScroll.jumpTo(0);
    });
  }

  List<String> get _errorLines => [
    for (final entry in _sourceErrors.entries)
      '${_sourceName(entry.key)}：${entry.value}',
  ];

  String _sourceName(String id) {
    for (final source in widget.sources) {
      if (source.id == id) return source.name;
    }
    return id;
  }

  /// A compact footer naming enabled sources that produced no visible group,
  /// so a silent source failure is not mistaken for a missing source.
  String get _missingNotice {
    // Preloaded groups intentionally contain only the matched sources.
    if (widget.initialHits != null) return '';
    final shown = {for (final group in _groups) group.sourceId};
    final unmatched = <String>[];
    final failed = <String>[];
    for (final source in widget.sources) {
      if (shown.contains(source.id)) continue;
      if (_sourceErrors.containsKey(source.id)) {
        failed.add(source.name);
      } else {
        unmatched.add(source.name);
      }
    }
    final parts = <String>[];
    if (unmatched.isNotEmpty) parts.add('未匹配：${_shortNames(unmatched)}');
    if (failed.isNotEmpty) parts.add('失败：${_shortNames(failed)}');
    return parts.join(' · ');
  }

  static String _shortNames(List<String> names) {
    if (names.length <= 3) return names.join('、');
    return '${names.take(3).join('、')} 等 ${names.length} 个';
  }

  Future<void> _search() async {
    final parser = ref.read(animeSourceParserProvider);
    final queue = [...widget.sources];
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        if (!mounted) return;
        final source = queue.removeAt(0);
        // Each source walks the keyword variants until one produces hits.
        // This keeps sources that only match the cleaned/alternate title from
        // silently disappearing, without re-querying sources that already
        // matched the display title.
        final budget = Stopwatch()..start();
        for (final keyword in _variants) {
          if (!mounted) return;
          if (budget.elapsed > const Duration(seconds: 12)) break;
          try {
            final result = await parser
                .search(source, keyword)
                .timeout(const Duration(seconds: 5));
            if (!mounted) return;
            if (result.isEmpty) {
              _sourceErrors.remove(source.id);
              continue;
            }
            final relevant = filterRelevantSearchHits(result, _variants);
            if (relevant.isEmpty) {
              _sourceErrors.remove(source.id);
              continue;
            }
            _sourceErrors.remove(source.id);
            _setHits(
              rankSearchHits(
                dedupeSearchHits([..._hits, ...relevant]),
                _variants,
              ),
            );
            break;
          } catch (error) {
            if (!mounted) return;
            setState(() => _sourceErrors[source.id] = '$error');
            break;
          }
        }
      }
    }

    await Future.wait([for (var i = 0; i < 4; i++) worker()]);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _entranceActive = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final groups = _groups;
    final total = _total;
    AnimeSearchSourceGroup? selected;
    if (_selectedSourceId != null) {
      for (final group in groups) {
        if (group.sourceId == _selectedSourceId) {
          selected = group;
          break;
        }
      }
    }
    final dialogColor = dark ? const Color(0xFF1B1B1F) : cs.surfaceContainer;
    final borderColor = dark
        ? Colors.white.withValues(alpha: 0.08)
        : cs.outlineVariant;
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 580,
          maxHeight: MediaQuery.sizeOf(context).height * 0.72,
        ),
        child: Container(
          decoration: BoxDecoration(
            color: dialogColor,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: borderColor),
            boxShadow: const [
              BoxShadow(
                color: Colors.black54,
                blurRadius: 32,
                offset: Offset(0, 12),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _topBar(cs, total),
                if (groups.isNotEmpty) _filterBar(cs, dark, groups, total),
                Flexible(
                  // Single tree + RepaintBoundary: switching chips swaps data
                  // in place instead of laying out two full ListViews.
                  child: RepaintBoundary(
                    child: _body(cs, dark, groups, selected),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _topBar(ColorScheme cs, int total) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 10, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              widget.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: cs.onSurface,
              ),
            ),
          ),
          if (total > 0) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: cs.onSurface.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '$total',
                style: TextStyle(
                  fontSize: 10,
                  color: cs.onSurfaceVariant,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
          const SizedBox(width: 6),
          _CloseButton(onTap: () => Navigator.of(context).pop()),
        ],
      ),
    );
  }

  Widget _filterBar(
    ColorScheme cs,
    bool dark,
    List<AnimeSearchSourceGroup> groups,
    int total,
  ) {
    final troughColor = dark
        ? const Color(0xFF151518)
        : cs.onSurface.withValues(alpha: 0.045);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: troughColor,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Listener(
          onPointerSignal: (event) {
            if (event is! PointerScrollEvent || !_chipScroll.hasClients) return;
            final delta = event.scrollDelta.dy != 0
                ? event.scrollDelta.dy
                : event.scrollDelta.dx;
            if (delta == 0) return;
            final target = (_chipScroll.offset + delta).clamp(
              0.0,
              _chipScroll.position.maxScrollExtent,
            );
            _chipScroll.jumpTo(target);
          },
          child: SingleChildScrollView(
            controller: _chipScroll,
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _FilterPill(
                  label: '全部',
                  count: total,
                  selected: _selectedSourceId == null,
                  onTap: () => _selectSource(null),
                ),
                for (final group in groups) ...[
                  const SizedBox(width: 4),
                  _FilterPill(
                    label: group.sourceName,
                    count: group.hits.length,
                    selected: _selectedSourceId == group.sourceId,
                    onTap: () => _selectSource(group.sourceId),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(
    ColorScheme cs,
    bool dark,
    List<AnimeSearchSourceGroup> groups,
    AnimeSearchSourceGroup? selected,
  ) {
    if (_loading && _hits.isEmpty) {
      return const SizedBox(
        height: 180,
        child: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: PiliLoader.stream(size: 24),
          ),
        ),
      );
    }
    if (_hits.isEmpty) {
      return _emptyState(cs);
    }
    final animateEntrance = _entranceActive && !_filterTouched;
    if (selected != null) {
      return ListView(
        controller: _listScroll,
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        children: [
          _SourceGroupCard(group: selected, dark: dark, showHeader: false),
        ],
      );
    }
    final missing = _loading ? '' : _missingNotice;
    return ListView(
      controller: _listScroll,
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      children: [
        for (var index = 0; index < groups.length; index++)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: animateEntrance
                ? _StaggeredReveal(
                    key: ValueKey('entrance:${groups[index].sourceId}'),
                    index: index,
                    child: _SourceGroupCard(
                      group: groups[index],
                      dark: dark,
                      showHeader: true,
                    ),
                  )
                : _SourceGroupCard(
                    group: groups[index],
                    dark: dark,
                    showHeader: true,
                  ),
          ),
        if (missing.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
            child: Text(
              missing,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.4,
                color: cs.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }

  Widget _emptyState(ColorScheme cs) {
    return SizedBox(
      height: 180,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.search_off_rounded,
                size: 26,
                color: cs.onSurfaceVariant,
              ),
              const SizedBox(height: 8),
              Text(
                _errorLines.isEmpty
                    ? '没有找到匹配的番源'
                    : '没有找到匹配的番源\n${_errorLines.take(3).join('\n')}',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.5,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CloseButton extends StatefulWidget {
  const _CloseButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_CloseButton> createState() => _CloseButtonState();
}

class _CloseButtonState extends State<_CloseButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: '关闭',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedScale(
            scale: _hover ? 1.05 : 1,
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: _hover
                    ? cs.onSurface.withValues(alpha: 0.08)
                    : Colors.transparent,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.close_rounded,
                size: 18,
                color: cs.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FilterPill extends StatefulWidget {
  const _FilterPill({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_FilterPill> createState() => _FilterPillState();
}

class _FilterPillState extends State<_FilterPill> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final baseStyle = DefaultTextStyle.of(context).style;
    final color = widget.selected
        ? cs.primary
        : _hover
        ? cs.onSurface.withValues(alpha: 0.06)
        : Colors.transparent;
    final textColor = widget.selected ? cs.onPrimary : cs.onSurfaceVariant;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(999),
          ),
          child: AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 130),
            curve: Curves.easeOutCubic,
            // 选中与未选中保持相同的字重和内边距，避免整排胶囊在点击瞬间
            // 改变宽度、触发横向重排。
            style: baseStyle.copyWith(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: textColor,
            ),
            child: Text('${widget.label} (${widget.count})'),
          ),
        ),
      ),
    );
  }
}

class _SourceGroupCard extends StatelessWidget {
  const _SourceGroupCard({
    required this.group,
    required this.dark,
    required this.showHeader,
  });

  final AnimeSearchSourceGroup group;
  final bool dark;
  final bool showHeader;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final cardColor = dark ? const Color(0xFF222228) : cs.surfaceContainerLow;
    final cardBorder = dark
        ? Colors.white.withValues(alpha: 0.05)
        : cs.outlineVariant;
    final dividerColor = dark
        ? Colors.white.withValues(alpha: 0.04)
        : cs.outlineVariant.withValues(alpha: 0.6);
    return Container(
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cardBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showHeader) _groupHeader(cs, dividerColor),
          for (var index = 0; index < group.hits.length; index++) ...[
            if (index > 0)
              Divider(
                height: 1,
                indent: 14,
                endIndent: 14,
                color: dividerColor,
              ),
            _SourceHitTile(
              hit: group.hits[index],
              onTap: () => Navigator.of(context).pop(group.hits[index]),
            ),
          ],
        ],
      ),
    );
  }

  Widget _groupHeader(ColorScheme cs, Color dividerColor) {
    final latencyColor = _latencyColor(cs);
    return SizedBox(
      height: 34,
      child: Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 12, 0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 3,
                          height: 12,
                          decoration: BoxDecoration(
                            color: cs.primary,
                            borderRadius: BorderRadius.circular(1.5),
                          ),
                        ),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            group.sourceName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                        if (group.typeLabel.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Text(
                            group.typeLabel,
                            style: TextStyle(
                              fontSize: 10,
                              letterSpacing: 0.4,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                        if (group.latencyMs != 0) ...[
                          const SizedBox(width: 6),
                          if (group.latencyMs > 0) ...[
                            Container(
                              width: 4,
                              height: 4,
                              decoration: BoxDecoration(
                                color: latencyColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 3),
                          ],
                          _latencyLabelWidget(latencyColor),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${group.hits.length} 项',
                    key: const ValueKey('source-group-count'),
                    style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          Container(height: 1, color: dividerColor),
        ],
      ),
    );
  }

  Widget _latencyLabelWidget(Color latencyColor) {
    final text = Text(
      formatAnimeLatencyLabel(group.latencyMs, probeError: group.probeError),
      style: TextStyle(fontSize: 10, color: latencyColor),
    );
    if (group.latencyMs < 0 && group.probeDetail.isNotEmpty) {
      return Tooltip(
        message: group.probeDetail,
        waitDuration: const Duration(milliseconds: 300),
        child: text,
      );
    }
    return text;
  }

  Color _latencyColor(ColorScheme cs) {
    if (group.latencyMs < 0) {
      return dark ? const Color(0xFFD98A8A) : const Color(0xFFB45454);
    }
    if (group.latencyMs < 300) {
      return dark ? const Color(0xFF7BCF9B) : const Color(0xFF2E7D5B);
    }
    if (group.latencyMs <= 800) {
      return dark ? const Color(0xFFE8C46A) : const Color(0xFF9A6B00);
    }
    return dark ? const Color(0xFFE0A070) : const Color(0xFFB4652E);
  }
}

class _SourceHitTile extends StatefulWidget {
  const _SourceHitTile({
    required this.hit,
    required this.onTap,
    this.onDetail,
    this.sourceLabel,
  });

  final AnimeSearchHit hit;
  final VoidCallback onTap;
  final VoidCallback? onDetail;
  final String? sourceLabel;

  @override
  State<_SourceHitTile> createState() => _SourceHitTileState();
}

class _SourceHitTileState extends State<_SourceHitTile> {
  bool _hover = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final baseStyle = DefaultTextStyle.of(context).style;
    final cover = widget.hit.coverUrl.trim();
    final hasCover = cover.isNotEmpty;
    final source = widget.sourceLabel?.trim() ?? '';
    final latest = widget.hit.latestEpisode?.trim() ?? '';
    final subtitle = [
      if (source.isNotEmpty) source,
      if (latest.isNotEmpty) latest,
    ].join(' · ');
    final hoverColor = dark
        ? const Color(0xFF2A2A32)
        : cs.onSurface.withValues(alpha: 0.06);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _pressed ? 0.985 : 1,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.fromLTRB(14, 8, 12, 8),
            decoration: BoxDecoration(
              color: _hover ? hoverColor : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Row(
              children: [
                if (hasCover) ...[
                  SizedBox(
                    width: 32,
                    height: 44,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: BiliNetworkImage(
                        url: cover,
                        fit: BoxFit.cover,
                        memCacheWidth: 96,
                        minDecodeWidth: 360,
                        preset: BiliImagePreset.original,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 140),
                        curve: Curves.easeOutCubic,
                        style: baseStyle.copyWith(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: _hover
                              ? cs.onSurface
                              : cs.onSurface.withValues(alpha: 0.9),
                        ),
                        child: Text(
                          widget.hit.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (subtitle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (widget.onDetail != null) ...[
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onDetail,
                    child: SizedBox(
                      width: 26,
                      height: 26,
                      child: Icon(
                        Icons.info_outline_rounded,
                        size: 16,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(width: 2),
                ],
                _PlayButton(hovered: _hover, onTap: widget.onTap),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.hovered, required this.onTap});

  final bool hovered;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        key: const ValueKey('source-hit-play'),
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
        width: 28,
        height: 28,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: hovered ? cs.primary : cs.onSurface.withValues(alpha: 0.06),
          shape: BoxShape.circle,
        ),
        // 仅缩放，禁止任何位移：Hover 前后保持同一几何中心。
        child: AnimatedScale(
          alignment: Alignment.center,
          scale: hovered ? 1.06 : 1,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          child: Padding(
            // play_arrow_rounded 的字形视觉重心略偏左，静态补偿 1.5px；
            // Hover 时绝不再改动该内边距。
            padding: const EdgeInsets.only(left: 1.5),
            child: TweenAnimationBuilder<Color?>(
              tween: ColorTween(
                end: hovered ? cs.onPrimary : cs.onSurfaceVariant,
              ),
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOutCubic,
              builder: (context, color, child) =>
                  Icon(Icons.play_arrow_rounded, size: 18, color: color),
            ),
          ),
        ),
      ),
    );
  }
}

class _StaggeredReveal extends StatefulWidget {
  const _StaggeredReveal({super.key, required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  State<_StaggeredReveal> createState() => _StaggeredRevealState();
}

class _StaggeredRevealState extends State<_StaggeredReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    final delay = Duration(milliseconds: widget.index.clamp(0, 6) * 30);
    _timer = Timer(delay, () {
      if (mounted) _controller.forward();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _timer?.cancel();
      _controller.value = 1;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final progress = Curves.easeOutCubic.transform(_controller.value);
        return Opacity(
          opacity: progress,
          child: Transform.translate(
            offset: Offset(0, 8 * (1 - progress)),
            child: child,
          ),
        );
      },
    );
  }
}
