import 'package:flutter/material.dart';

/// M3 Expressive grouped row corners: large outer corners (`16px`), small
/// spliced inner corners (`4px`), or uniform `16px` for single-item groups.
BorderRadius m3eGroupedRadius(int index, int count) {
  if (count <= 1) return BorderRadius.circular(16);
  if (index == 0) {
    return const BorderRadius.vertical(
      top: Radius.circular(16),
      bottom: Radius.circular(4),
    );
  }
  if (index >= count - 1) {
    return const BorderRadius.vertical(
      top: Radius.circular(4),
      bottom: Radius.circular(16),
    );
  }
  return BorderRadius.circular(4);
}

/// Compact `30×30` M3E dialog/popover close button (`15px` -> `10px` on hover).
class M3eDialogCloseButton extends StatefulWidget {
  const M3eDialogCloseButton({
    super.key,
    required this.onPressed,
    this.tooltip = '关闭',
  });

  final VoidCallback onPressed;
  final String tooltip;

  @override
  State<M3eDialogCloseButton> createState() => _M3eDialogCloseButtonState();
}

class _M3eDialogCloseButtonState extends State<M3eDialogCloseButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) {
          if (!_hovered) setState(() => _hovered = true);
        },
        onExit: (_) {
          if (_hovered) setState(() => _hovered = false);
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _hovered
                  ? cs.surfaceContainerHighest
                  : cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(_hovered ? 10 : 15),
            ),
            child: Icon(
              Icons.close_rounded,
              size: 16,
              color: cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

/// Borderless Material 3 Expressive sliding segmented control.
///
/// Outer track (`34px` height, `17px` pill radius, `3px` inset) houses a solid
/// `primaryContainer` sliding thumb (`28px` height, `14px` radius) animated with
/// the M3E spring curve `Cubic(0.34, 1.26, 0.64, 1.0)`.
class M3eSegmentedControl<T> extends StatelessWidget {
  const M3eSegmentedControl({
    super.key,
    required this.values,
    required this.selected,
    required this.label,
    required this.onSelected,
    this.expand = false,
    this.enabled = true,
    this.trackColor,
    this.fontSize = 11.5,
    this.height = 34,
  });

  final List<T> values;
  final T selected;
  final String Function(T value) label;
  final ValueChanged<T> onSelected;
  final bool expand;
  final bool enabled;
  final Color? trackColor;
  final double fontSize;
  final double height;

  static const _springCurve = Cubic(0.34, 1.26, 0.64, 1.0);
  static const _duration = Duration(milliseconds: 240);

  @override
  Widget build(BuildContext context) {
    if (values.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final selectedIndex = values.indexOf(selected);
    final index = selectedIndex < 0 ? 0 : selectedIndex;
    final resolvedTrack = trackColor ?? cs.surfaceContainerHighest;
    final outerRadius = height / 2;
    final thumbHeight = (height - 6).clamp(18.0, height);
    final thumbRadius = thumbHeight / 2;

    Widget buildWithUnit(double unit) {
      return Container(
        height: height,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: resolvedTrack,
          borderRadius: BorderRadius.circular(outerRadius),
        ),
        child: SizedBox(
          width: unit * values.length,
          height: thumbHeight,
          child: Stack(
            children: [
              AnimatedPositioned(
                duration: _duration,
                curve: _springCurve,
                left: index * unit,
                top: 0,
                bottom: 0,
                width: unit,
                child: DecoratedBox(
                  key: const Key('m3e-segmented-indicator'),
                  decoration: BoxDecoration(
                    color: cs.primaryContainer,
                    borderRadius: BorderRadius.circular(thumbRadius),
                  ),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < values.length; i++)
                    SizedBox(
                      width: unit,
                      height: thumbHeight,
                      child: _M3eSegmentItem(
                        label: label(values[i]),
                        selected: i == index,
                        enabled: enabled,
                        fontSize: fontSize,
                        radius: thumbRadius,
                        onTap: () => onSelected(values[i]),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    if (expand) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final maxW = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : values.length * 80.0;
          final innerW = (maxW - 6).clamp(values.length * 40.0, double.infinity);
          return buildWithUnit(innerW / values.length);
        },
      );
    }

    return buildWithUnit(_measureSegmentWidth(context));
  }

  double _measureSegmentWidth(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final style = DefaultTextStyle.of(context).style;
    final direction = Directionality.of(context);
    var widest = 0.0;
    for (final value in values) {
      final painter = TextPainter(
        text: TextSpan(
          text: label(value),
          style: style.copyWith(fontSize: fontSize, fontWeight: FontWeight.w600),
        ),
        maxLines: 1,
        textDirection: direction,
        textScaler: scaler,
      )..layout();
      if (painter.width > widest) widest = painter.width;
      painter.dispose();
    }
    return (widest + 20).clamp(46.0, 148.0);
  }
}

class _M3eSegmentItem extends StatefulWidget {
  const _M3eSegmentItem({
    required this.label,
    required this.selected,
    required this.enabled,
    required this.fontSize,
    required this.radius,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool enabled;
  final double fontSize;
  final double radius;
  final VoidCallback onTap;

  @override
  State<_M3eSegmentItem> createState() => _M3eSegmentItemState();
}

class _M3eSegmentItemState extends State<_M3eSegmentItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final activeColor = !widget.selected && _hovered && widget.enabled
        ? cs.onSurface.withValues(alpha: 0.06)
        : Colors.transparent;

    return MouseRegion(
      cursor: widget.enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? widget.onTap : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: activeColor,
            borderRadius: BorderRadius.circular(widget.radius),
          ),
          child: Text(
            widget.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: widget.fontSize,
              fontWeight: widget.selected ? FontWeight.w600 : FontWeight.w500,
              color: widget.selected
                  ? cs.onPrimaryContainer
                  : cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}
