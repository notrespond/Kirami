import 'package:flutter/material.dart';

import '../../core/widgets/pili_context_menu.dart';
import '../../core/widgets/pili_popover_menu.dart';
import 'bili_motion.dart';

class KiramiFilterMenuOption<T> {
  const KiramiFilterMenuOption({required this.value, required this.label});

  final T value;
  final String label;
}

/// 32px borderless filter capsule with a soft open state.
class KiramiFilterMenu<T> extends StatefulWidget {
  const KiramiFilterMenu({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.active = false,
  });

  final String label;
  final T value;
  final List<KiramiFilterMenuOption<T>> options;
  final ValueChanged<T> onChanged;

  /// Whether the current value differs from the default; the caller owns that
  /// definition so the pill stays a dumb visual component.
  final bool active;

  @override
  State<KiramiFilterMenu<T>> createState() => _KiramiFilterMenuState<T>();
}

class _KiramiFilterMenuState<T> extends State<KiramiFilterMenu<T>> {
  bool _hover = false;
  bool _open = false;

  Future<void> _openMenu() async {
    if (_open) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    setState(() => _open = true);
    final origin = box.localToGlobal(Offset(0, box.size.height + 6));
    final selected = await showPiliContextMenu<T>(
      context: context,
      globalPosition: origin,
      width: 184,
      items: [
        for (final option in widget.options)
          PiliPopoverMenuItem<T>(
            value: option.value,
            label: option.label,
            selected: option.value == widget.value,
          ),
      ],
    );
    if (!mounted) return;
    setState(() => _open = false);
    if (selected != null && selected != widget.value) {
      widget.onChanged(selected);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final highlighted = widget.active || _open;
    return Semantics(
      button: true,
      label: widget.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _openMenu,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: kCurveM3,
            height: 32,
            padding: const EdgeInsets.fromLTRB(12, 0, 8, 0),
            decoration: BoxDecoration(
              color: highlighted
                  ? cs.primary.withValues(alpha: 0.15)
                  : _hover
                  ? cs.surfaceContainerHighest
                  : cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(_open ? 10 : 16),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1,
                    fontWeight: FontWeight.w500,
                    color: highlighted ? cs.primary : cs.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 2),
                AnimatedRotation(
                  duration: const Duration(milliseconds: 160),
                  curve: kCurveM3,
                  turns: _open ? 0.5 : 0,
                  child: Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 16,
                    color: highlighted ? cs.primary : cs.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
