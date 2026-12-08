import 'package:flutter/material.dart';

import 'anime_source_vector_icon.dart';

/// Shared borderless "源管理 (N)" entry for search and the anime page.
class AnimeSourceManagerButton extends StatefulWidget {
  const AnimeSourceManagerButton({
    super.key,
    required this.count,
    required this.onTap,
  });

  final int count;
  final VoidCallback onTap;

  @override
  State<AnimeSourceManagerButton> createState() =>
      _AnimeSourceManagerButtonState();
}

class _AnimeSourceManagerButtonState extends State<AnimeSourceManagerButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: '源管理，${widget.count} 个源已启用',
      child: MouseRegion(
        key: const Key('anime-source-manager'),
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOutCubic,
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: _hover
                  ? cs.surfaceContainerHighest
                  : cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimeSourceVectorIcon(
                  size: 15,
                  color: cs.onSurfaceVariant,
                  accentFillColor: cs.primary.withValues(
                    alpha: _hover ? 0.22 : 0,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '源管理',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: cs.onSurface,
                  ),
                ),
                const SizedBox(width: 6),
                _SourceCountBadge(count: widget.count),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SourceCountBadge extends StatelessWidget {
  const _SourceCountBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final active = count > 0;
    return Container(
      height: 18,
      constraints: const BoxConstraints(minWidth: 18),
      padding: const EdgeInsets.symmetric(horizontal: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: active
            ? cs.primary.withValues(alpha: 0.18)
            : cs.onSurface.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        '$count',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w500,
          height: 1,
          color: active ? cs.primary : cs.onSurfaceVariant,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}
