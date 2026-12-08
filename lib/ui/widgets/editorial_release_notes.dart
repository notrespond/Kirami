import 'package:flutter/material.dart';

import '../../models/update_manifest.dart';

/// De-boxed editorial notes shared by the What's New and full changelog
/// dialogs. Category labels sit in a fixed 76px left column; the right column
/// is plain 14px body text with low-saturation dots and no frames.
class EditorialReleaseNotes extends StatelessWidget {
  const EditorialReleaseNotes({super.key, required this.release});

  final UpdateRelease release;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final categories = <_EditorialCategory>[
      _EditorialCategory(
        label: '新增',
        color: cs.primary,
        background: cs.primary.withValues(alpha: 0.14),
        items: release.addedNotes,
      ),
      _EditorialCategory(
        label: '优化',
        color: cs.onSurface.withValues(alpha: 0.85),
        background: cs.onSurface.withValues(alpha: 0.08),
        items: release.improvedNotes,
      ),
      _EditorialCategory(
        label: '修复',
        color: cs.onSurfaceVariant,
        background: cs.onSurface.withValues(alpha: 0.06),
        items: release.fixedNotes,
      ),
    ];
    final visible = categories
        .where((category) => category.items.isNotEmpty)
        .toList();
    if (visible.isEmpty) {
      if (release.notes.isEmpty) {
        return Text(
          '此版本未提供更新说明。',
          style: TextStyle(
            color: cs.onSurfaceVariant,
            fontSize: 14,
            height: 1.55,
          ),
        );
      }
      visible.add(
        _EditorialCategory(
          label: '更新',
          color: cs.onSurfaceVariant,
          background: cs.onSurface.withValues(alpha: 0.06),
          items: release.notes,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var index = 0; index < visible.length; index++) ...[
          if (index > 0) const SizedBox(height: 20),
          _CategoryRow(category: visible[index]),
        ],
      ],
    );
  }
}

class _EditorialCategory {
  const _EditorialCategory({
    required this.label,
    required this.color,
    required this.background,
    required this.items,
  });

  final String label;
  final Color color;
  final Color background;
  final List<String> items;
}

class _CategoryRow extends StatelessWidget {
  const _CategoryRow({required this.category});

  final _EditorialCategory category;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 76,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(
              height: 24,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: category.background,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                category.label,
                style: TextStyle(
                  color: category.color,
                  fontSize: 11.5,
                  height: 1,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var index = 0; index < category.items.length; index++)
                Padding(
                  padding: EdgeInsets.only(
                    bottom: index == category.items.length - 1 ? 0 : 10,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 9.5),
                        child: SizedBox(
                          width: 4,
                          height: 4,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: cs.onSurface.withValues(alpha: 0.35),
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          category.items[index],
                          style: TextStyle(
                            color: cs.onSurface.withValues(alpha: 0.92),
                            fontSize: 14,
                            height: 1.65,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
