import 'package:flutter/material.dart';

/// Compact 36×20 desktop switch used by the settings page.
///
/// The on state softens the theme accent to 82% and uses a near-white thumb;
/// the off state is a matte charcoal track with a muted thumb. The 160ms
/// easeOutCubic motion is intentionally quieter than the spring used by the
/// player chrome.
class PiliSwitch extends StatefulWidget {
  const PiliSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.semanticLabel,
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final String? semanticLabel;

  @override
  State<PiliSwitch> createState() => _PiliSwitchState();
}

class _PiliSwitchState extends State<PiliSwitch> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final track = widget.value
        ? cs.primary.withValues(alpha: 0.82)
        : dark
        ? const Color(0xFF272730)
        : cs.surfaceContainerHighest;
    final border = widget.value
        ? cs.primary.withValues(alpha: 0.90)
        : dark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.black.withValues(alpha: 0.12);
    final thumb = widget.value
        ? const Color(0xFFFAFAFC)
        : dark
        ? (_hover ? const Color(0xFFD4D4D8) : const Color(0xFF9E9EA8))
        : (_hover ? cs.onSurface : const Color(0xFF8A8A93));
    return Semantics(
      button: true,
      toggled: widget.value,
      label: widget.semanticLabel,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onChanged(!widget.value),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            width: 36,
            height: 20,
            padding: const EdgeInsets.symmetric(horizontal: 3),
            decoration: BoxDecoration(
              color: track,
              borderRadius: BorderRadius.circular(10),
            ),
            foregroundDecoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: border),
            ),
            child: AnimatedAlign(
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
              alignment: widget.value
                  ? Alignment.centerRight
                  : Alignment.centerLeft,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: thumb,
                  shape: BoxShape.circle,
                  border: widget.value
                      ? Border.all(
                          color: Colors.black.withValues(alpha: 0.06),
                          width: 0.5,
                        )
                      : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
