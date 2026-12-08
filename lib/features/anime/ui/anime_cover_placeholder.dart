import 'package:flutter/material.dart';

/// Soft, low-saturation fallback for missing or failed anime covers.
///
/// It is intentionally not a flat grey box: a subtle gradient and a muted film
/// glyph keep card rows visually aligned without looking broken.
class AnimeCoverPlaceholder extends StatelessWidget {
  const AnimeCoverPlaceholder({super.key, this.iconSize = 18});

  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final colors = dark
        ? const [Color(0xFF26262D), Color(0xFF1C1C21)]
        : [const Color(0xFFE9EEF5), const Color(0xFFD8E1EB)];
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
        border: Border.all(
          color: dark
              ? Colors.white.withValues(alpha: 0.06)
              : cs.outlineVariant,
        ),
      ),
      child: Center(
        child: Icon(
          Icons.movie_filter_outlined,
          size: iconSize,
          color: cs.onSurfaceVariant.withValues(alpha: 0.55),
        ),
      ),
    );
  }
}
