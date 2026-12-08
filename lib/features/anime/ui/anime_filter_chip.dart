import 'package:flutter/material.dart';

/// Compact desktop chip used by the anime direct-search and watch toolbars.
///
/// The label keeps the same weight and padding in every state so selecting a
/// chip never reflows the row.
class AnimeFilterChip extends StatefulWidget {
  const AnimeFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.height = 30,
    this.borderRadius = 999,
    this.maxWidth,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final double height;
  final double borderRadius;
  final double? maxWidth;

  @override
  State<AnimeFilterChip> createState() => _AnimeFilterChipState();
}

class _AnimeFilterChipState extends State<AnimeFilterChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final baseColor = dark ? const Color(0xFF222228) : cs.surfaceContainerLow;
    final hoverColor = dark ? const Color(0xFF2A2A32) : cs.surfaceContainerHigh;
    final baseBorder = dark
        ? Colors.white.withValues(alpha: 0.06)
        : cs.outlineVariant;
    final background = widget.selected
        ? cs.primary.withValues(alpha: 0.18)
        : _hover
        ? hoverColor
        : baseColor;
    final border = widget.selected
        ? cs.primary.withValues(alpha: 0.45)
        : _hover
        ? (dark ? Colors.white.withValues(alpha: 0.14) : cs.outline)
        : baseBorder;
    final textColor = widget.selected
        ? cs.primary
        : _hover
        ? (dark ? const Color(0xFFE4E4E7) : cs.onSurface)
        : (dark ? const Color(0xFFB4B4BE) : cs.onSurfaceVariant);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: widget.maxWidth ?? double.infinity,
          ),
          // A Container with `alignment` expands to its bounded max width. In
          // a Wrap that turned short labels into wide bars, so force the chip
          // back to its intrinsic content width.
          child: IntrinsicWidth(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              curve: Curves.easeOutCubic,
              height: widget.height,
              padding: const EdgeInsets.symmetric(horizontal: 11),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: background,
                borderRadius: BorderRadius.circular(widget.borderRadius),
                border: Border.all(color: border),
              ),
              child: Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: textColor,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
