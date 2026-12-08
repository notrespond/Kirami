import 'package:flutter/material.dart';

/// Shared danmaku settings slider.
///
/// The inactive track is explicitly toned for both themes (the default value
/// disappears on dark matte panels), and a full-width track shape keeps the
/// rail aligned with the label above and the percentage on the right.
class KiramiDanmakuSlider extends StatelessWidget {
  const KiramiDanmakuSlider({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      height: 30,
      child: SliderTheme(
        data: SliderTheme.of(context).copyWith(
          trackHeight: 4,
          trackShape: const _KiramiSliderTrackShape(),
          inactiveTrackColor: dark
              ? Colors.white.withValues(alpha: 0.20)
              : Colors.black.withValues(alpha: 0.14),
          activeTrackColor: cs.primary,
          thumbColor: cs.primary,
          overlayColor: cs.primary.withValues(alpha: 0.12),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
          showValueIndicator: ShowValueIndicator.never,
        ),
        child: Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          onChanged: onChanged,
        ),
      ),
    );
  }
}

class _KiramiSliderTrackShape extends SliderTrackShape {
  const _KiramiSliderTrackShape();

  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final trackHeight = sliderTheme.trackHeight ?? 4;
    final top = offset.dy + (parentBox.size.height - trackHeight) / 2;
    return Rect.fromLTWH(offset.dx, top, parentBox.size.width, trackHeight);
  }

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isEnabled = false,
    bool isDiscrete = false,
    required TextDirection textDirection,
  }) {
    final trackRect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    if (trackRect.isEmpty) return;
    final radius = Radius.circular(trackRect.height / 2);
    context.canvas.drawRRect(
      RRect.fromRectAndRadius(trackRect, radius),
      Paint()..color = sliderTheme.inactiveTrackColor ?? Colors.transparent,
    );
    final traveled = textDirection == TextDirection.ltr
        ? thumbCenter.dx - trackRect.left
        : trackRect.right - thumbCenter.dx;
    final activeWidth = traveled.clamp(0.0, trackRect.width);
    if (activeWidth <= 0) return;
    final activeRect = textDirection == TextDirection.ltr
        ? Rect.fromLTWH(
            trackRect.left,
            trackRect.top,
            activeWidth,
            trackRect.height,
          )
        : Rect.fromLTWH(
            trackRect.right - activeWidth,
            trackRect.top,
            activeWidth,
            trackRect.height,
          );
    context.canvas.drawRRect(
      RRect.fromRectAndRadius(activeRect, radius),
      Paint()..color = sliderTheme.activeTrackColor ?? Colors.transparent,
    );
  }
}
