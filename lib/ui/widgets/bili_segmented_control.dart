import 'package:flutter/material.dart';

/// Compact desktop segmented control used instead of Material's oversized
/// `SegmentedButton`.
///
/// The selected indicator is a single sliding thumb, so every segment shares
/// the same width and the whole control stays 28px tall.
class BiliSegmentedControl<T> extends StatelessWidget {
  const BiliSegmentedControl({
    super.key,
    required this.values,
    required this.selected,
    required this.label,
    required this.onSelected,
    this.scrollable = true,
  });

  final List<T> values;
  final T selected;
  final String Function(T value) label;
  final ValueChanged<T> onSelected;
  final bool scrollable;

  static const _curve = Cubic(0.2, 0, 0, 1);
  static const _duration = Duration(milliseconds: 180);

  @override
  Widget build(BuildContext context) {
    if (values.isEmpty) return const SizedBox.shrink();
    final selectedIndex = values.indexOf(selected);
    final index = selectedIndex < 0 ? 0 : selectedIndex;
    final unit = _segmentWidth(context);
    final content = SizedBox(
      width: unit * values.length,
      height: 22,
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
              key: const Key('segmented-indicator'),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(6),
              ),
            ),
          ),
          Row(
            children: [
              for (var i = 0; i < values.length; i++)
                SizedBox(
                  width: unit,
                  height: 22,
                  child: _SegmentItem(
                    label: label(values[i]),
                    selected: i == index,
                    onTap: () => onSelected(values[i]),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
    return Container(
      height: 28,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Theme.of(context).colorScheme.outline),
      ),
      child: scrollable
          ? SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: content,
            )
          : content,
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
          style: style.copyWith(fontSize: 11.5, fontWeight: FontWeight.w500),
        ),
        maxLines: 1,
        textDirection: textDirection,
        textScaler: scaler,
      )..layout();
      widest = widest < painter.width ? painter.width : widest;
      painter.dispose();
    }
    return (widest + 16).clamp(40.0, 160.0);
  }
}

class _SegmentItem extends StatefulWidget {
  const _SegmentItem({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_SegmentItem> createState() => _SegmentItemState();
}

class _SegmentItemState extends State<_SegmentItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: BiliSegmentedControl._curve,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: !widget.selected && _hover
                ? cs.surfaceContainerHighest.withValues(alpha: 0.55)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            widget.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: widget.selected ? cs.onSurface : cs.onSurfaceVariant,
              fontSize: 11.5,
              fontWeight: widget.selected ? FontWeight.w500 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}
