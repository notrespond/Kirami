import 'package:flutter/material.dart';

import 'bili_motion.dart';

/// Borderless M3E shape-morphing tabs shared by search and the anime page.
///
/// Unselected items only reveal a 16px capsule on hover; the selected item
/// settles into a 10px rounded square with a soft primary fill. Both radii are
/// below the actual half height, so the lerp never collapses.
class KiramiMorphTabs<T> extends StatelessWidget {
  const KiramiMorphTabs({
    super.key,
    required this.values,
    required this.selected,
    required this.label,
    required this.onSelected,
    this.trailingBuilder,
    this.height = 32,
    this.spacing = 6,
    this.fontSize = 13.5,
  });

  final List<T> values;
  final T selected;
  final String Function(T value) label;
  final ValueChanged<T> onSelected;
  final Widget? Function(T value)? trailingBuilder;
  final double height;
  final double spacing;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var index = 0; index < values.length; index++) ...[
          _MorphTabItem<T>(
            value: values[index],
            label: label(values[index]),
            selected: values[index] == selected,
            trailing: trailingBuilder?.call(values[index]),
            onTap: () => onSelected(values[index]),
            height: height,
            fontSize: fontSize,
          ),
          if (index != values.length - 1) SizedBox(width: spacing),
        ],
      ],
    );
  }
}

class _MorphTabItem<T> extends StatefulWidget {
  const _MorphTabItem({
    required this.value,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.height,
    required this.fontSize,
    this.trailing,
  });

  final T value;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final double height;
  final double fontSize;
  final Widget? trailing;

  @override
  State<_MorphTabItem<T>> createState() => _MorphTabItemState<T>();
}

class _MorphTabItemState<T> extends State<_MorphTabItem<T>> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final selected = widget.selected;
    final color = selected
        ? cs.primary
        : _hover
        ? cs.onSurface
        : cs.onSurfaceVariant;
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
            key: ValueKey<T>(widget.value),
            duration: const Duration(milliseconds: 180),
            curve: kCurveM3,
            height: widget.height,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: selected
                  ? cs.primary.withValues(alpha: 0.15)
                  : _hover
                  ? cs.onSurface.withValues(alpha: 0.06)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(selected ? 10 : 16),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: widget.fontSize,
                    fontWeight: FontWeight.w500,
                    color: color,
                    height: 1,
                  ),
                ),
                if (widget.trailing != null) ...[
                  const SizedBox(width: 6),
                  widget.trailing!,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
