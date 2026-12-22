import 'package:flutter/material.dart';

/// Compact desktop filter chip used by the home channel rail and the live
/// category rail.
///
/// Three states, all animated over the same base colour so no black flashes
/// leak through during interpolation:
///
/// * idle – transparent background, muted label
/// * hover – `surfaceContainerHigh` background, brighter label
/// * selected – `primaryContainer` background, semibold label
class BiliFilterChip extends StatefulWidget {
  const BiliFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<BiliFilterChip> createState() => _BiliFilterChipState();
}

class _BiliFilterChipState extends State<BiliFilterChip> {
  bool _hover = false;

  static const _duration = Duration(milliseconds: 180);
  static const _curve = Cubic(0.2, 0.0, 0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final hoverBg = dark
        ? Color.alphaBlend(
            Colors.white.withValues(alpha: 0.08),
            cs.surfaceContainerHigh,
          )
        : cs.surfaceContainerHigh;
    // Same RGB for idle and hover so alpha animation never dips through black.
    final idleBg = hoverBg.withValues(alpha: 0);
    final background = widget.selected
        ? cs.primaryContainer
        : _hover
        ? hoverBg
        : idleBg;
    final labelColor = widget.selected
        ? cs.onPrimaryContainer
        : _hover
        ? cs.onSurface
        : cs.onSurfaceVariant;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: _duration,
          curve: _curve,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            widget.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.2,
              fontWeight: widget.selected ? FontWeight.w500 : FontWeight.w500,
              color: labelColor,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}
