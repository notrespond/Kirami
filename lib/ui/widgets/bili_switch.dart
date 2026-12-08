import 'package:flutter/material.dart';

import 'bili_motion.dart' show kCurveSpring;

/// Compact desktop switch: 44×24 capsule with a spring-driven thumb.
///
/// [width] and [height] let cramped panels (danmaku settings) use 40×22 while
/// everything else keeps the default size.
class BiliSwitch extends StatelessWidget {
  const BiliSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.semanticLabel,
    this.width = 44,
    this.height = 24,
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final String? semanticLabel;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // Keep the thumb proportional when the capsule shrinks.
    final bigThumb = height - 8;
    final smallThumb = height - 11;
    return Semantics(
      label: semanticLabel,
      toggled: value,
      button: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onChanged(!value),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 260),
            curve: kCurveSpring,
            width: width,
            height: height,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(
              color: value ? cs.primary : cs.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: value ? cs.primary : cs.outline,
                width: 1.5,
              ),
            ),
            child: AnimatedAlign(
              duration: const Duration(milliseconds: 260),
              curve: kCurveSpring,
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 260),
                curve: kCurveSpring,
                width: value ? bigThumb : smallThumb,
                height: value ? bigThumb : smallThumb,
                decoration: BoxDecoration(
                  color: value ? cs.onPrimary : cs.onSurfaceVariant,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
