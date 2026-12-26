import 'package:flutter/material.dart';

/// Compact matte segmented control for the settings page.
///
/// The selected segment uses the same soft primary wash as the player's
/// selection popovers, with an outer radius of 8 and a 2.5px inset so the
/// inner 6px radius stays concentric.
class PiliSegmentedControl<T> extends StatelessWidget {
  const PiliSegmentedControl({
    super.key,
    required this.values,
    required this.selected,
    required this.label,
    required this.onSelected,
  });

  final List<T> values;
  final T selected;
  final String Function(T value) label;
  final ValueChanged<T> onSelected;

  static const _duration = Duration(milliseconds: 150);
  static const _curve = Curves.easeOutCubic;

  @override
  Widget build(BuildContext context) {
    if (values.isEmpty) return const SizedBox.shrink();
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final selectedIndex = values.indexOf(selected);
    final index = selectedIndex < 0 ? 0 : selectedIndex;
    final unit = _segmentWidth(context);
    final containerColor = dark
        ? Colors.black.withValues(alpha: 0.24)
        : cs.surfaceContainerLow;
    final borderColor = dark
        ? Colors.white.withValues(alpha: 0.07)
        : Colors.black.withValues(alpha: 0.08);
    final indicatorColor = cs.primary.withValues(alpha: 0.16);
    final indicatorBorder = cs.primary.withValues(alpha: 0.38);
    final content = SizedBox(
      width: unit * values.length,
      height: 25,
      child: Stack(
        children: [
          AnimatedPositioned(
            duration: _duration,
            curve: _curve,
            left: index * unit,
            top: 0,
            bottom: 0,
            width: unit,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: indicatorColor,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: indicatorBorder),
              ),
            ),
          ),
          Row(
            children: [
              for (var i = 0; i < values.length; i++)
                SizedBox(
                  width: unit,
                  height: 25,
                  child: _PiliSegment(
                    label: label(values[i]),
                    selected: i == index,
                    dark: dark,
                    onTap: () => onSelected(values[i]),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
    return Container(
      height: 30,
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        color: containerColor,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: borderColor),
      ),
      child: content,
    );
  }

  double _segmentWidth(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final style = DefaultTextStyle.of(context).style;
    final textDirection = Directionality.of(context);
    var widest = 0.0;
    for (final value in values) {
      final painter = TextPainter(
        text: TextSpan(
          text: label(value),
          style: style.copyWith(
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        maxLines: 1,
        textDirection: textDirection,
        textScaler: scaler,
      )..layout();
      widest = widest < painter.width ? painter.width : widest;
      painter.dispose();
    }
    return (widest + 14).clamp(42.0, 160.0);
  }
}

class _PiliSegment extends StatefulWidget {
  const _PiliSegment({
    required this.label,
    required this.selected,
    required this.dark,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool dark;
  final VoidCallback onTap;

  @override
  State<_PiliSegment> createState() => _PiliSegmentState();
}

class _PiliSegmentState extends State<_PiliSegment> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = widget.selected
        ? cs.primary
        : _hover
        ? widget.dark
              ? const Color(0xFFD4D4D8)
              : cs.onSurface
        : widget.dark
        ? const Color(0xFF8E8E96)
        : cs.onSurfaceVariant;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedDefaultTextStyle(
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
          child: Center(child: Text(widget.label, maxLines: 1)),
        ),
      ),
    );
  }
}
