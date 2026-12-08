import 'package:flutter/material.dart';

import 'bili_motion.dart';

/// Borderless 36px segmented pills used by the second search filter row.
class KiramiSegmentedPills<T> extends StatelessWidget {
  const KiramiSegmentedPills({
    super.key,
    required this.values,
    required this.selected,
    required this.label,
    required this.onSelected,
    this.spacing = 2,
  });

  final List<T> values;
  final T selected;
  final String Function(T value) label;
  final ValueChanged<T> onSelected;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var index = 0; index < values.length; index++) ...[
          _PillSegment(
            value: values[index],
            label: label(values[index]),
            selected: values[index] == selected,
            onTap: () => onSelected(values[index]),
          ),
          if (index != values.length - 1) SizedBox(width: spacing),
        ],
      ],
    );
  }
}

class _PillSegment extends StatefulWidget {
  const _PillSegment({
    required this.value,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final Object? value;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_PillSegment> createState() => _PillSegmentState();
}

class _PillSegmentState extends State<_PillSegment> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final selected = widget.selected;
    return Semantics(
      button: true,
      selected: selected,
      label: widget.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: kCurveM3,
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: selected
                  ? cs.primary.withValues(alpha: 0.15)
                  : _hover
                  ? cs.onSurface.withValues(alpha: 0.06)
                  : cs.surfaceContainerHigh.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(selected ? 12 : 16),
            ),
            child: Center(
              child: Text(
                widget.label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  height: 1,
                  color: selected ? cs.primary : cs.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
