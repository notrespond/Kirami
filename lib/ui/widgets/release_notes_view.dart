import 'package:flutter/material.dart';

import '../../models/update_manifest.dart';

class ReleaseNotesView extends StatelessWidget {
  const ReleaseNotesView({
    super.key,
    required this.release,
    this.compact = false,
    this.showHighlights = true,
  });

  final UpdateRelease release;
  final bool compact;
  final bool showHighlights;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final categories = <_NoteCategory>[
      _NoteCategory(label: '新增', color: cs.primary, items: release.addedNotes),
      _NoteCategory(
        label: '优化',
        color: dark ? const Color(0xFF67E8F9) : const Color(0xFF0E7490),
        items: release.improvedNotes,
      ),
      _NoteCategory(
        label: '修复',
        color: dark ? const Color(0xFFFCD34D) : const Color(0xFFB45309),
        items: release.fixedNotes,
      ),
    ];
    final hasSections = categories.any((category) => category.items.isNotEmpty);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showHighlights && release.highlights.isNotEmpty) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            decoration: BoxDecoration(
              color: cs.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
              border: Border(left: BorderSide(color: cs.primary, width: 2)),
            ),
            child: Text(
              release.highlights,
              style: TextStyle(
                color: cs.onSurface,
                fontSize: compact ? 11 : 11.5,
                height: 1.45,
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (hasSections) ...[
          for (final category in categories)
            if (category.items.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _CategoryPill(label: category.label, color: category.color),
                    const SizedBox(height: 6),
                    for (final item in category.items)
                      _NoteLine(
                        text: item,
                        color: category.color,
                        compact: compact,
                      ),
                  ],
                ),
              ),
        ] else if (release.notes.isNotEmpty) ...[
          for (final item in release.notes)
            _NoteLine(text: item, color: cs.onSurfaceVariant, compact: compact),
        ] else
          Text(
            '此版本未提供更新说明。',
            style: TextStyle(
              color: cs.onSurfaceVariant,
              fontSize: compact ? 11 : 11.5,
              height: 1.45,
            ),
          ),
      ],
    );
  }
}

class _NoteCategory {
  const _NoteCategory({
    required this.label,
    required this.color,
    required this.items,
  });

  final String label;
  final Color color;
  final List<String> items;
}

class _CategoryPill extends StatelessWidget {
  const _CategoryPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 9.5,
          height: 1,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

class _NoteLine extends StatelessWidget {
  const _NoteLine({
    required this.text,
    required this.color,
    required this.compact,
  });

  final String text;
  final Color color;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: SizedBox(
              width: 4,
              height: 4,
              child: DecoratedBox(
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: cs.onSurfaceVariant,
                fontSize: compact ? 11 : 11.5,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
