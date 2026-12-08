import 'package:flutter/material.dart';

/// Compact "UP" badge shared by video cards.
///
/// Fixed 16px height and a single 1px outline keep the glyphs crisp; the text
/// is centered with layout (no FittedBox/Transform) so it never blurs.
class UpBadge extends StatelessWidget {
  const UpBadge({super.key, this.highlighted = false});

  final bool highlighted;

  static const String label = 'UP';
  static const double height = 16;
  static const double fontSize = 9.5;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final idleBackground = isDark
        ? const Color(0xFF2B2B33)
        : cs.surfaceContainerHigh;
    final activeBackground = cs.primary.withValues(alpha: isDark ? 0.18 : 0.12);
    final idleBorder = isDark
        ? const Color(0xFF8E8E96).withValues(alpha: 0.55)
        : cs.outlineVariant;
    final activeBorder = cs.primary.withValues(alpha: 0.72);
    final idleText = isDark ? const Color(0xFFE4E4EA) : cs.onSurfaceVariant;
    final activeText = cs.primary;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: highlighted ? 1.0 : 0.0),
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      builder: (context, t, _) {
        final background = Color.lerp(idleBackground, activeBackground, t)!;
        final borderColor = Color.lerp(idleBorder, activeBorder, t)!;
        final textColor = Color.lerp(idleText, activeText, t)!;
        return Align(
          widthFactor: 1,
          heightFactor: 1,
          child: Container(
            key: const Key('up-badge'),
            height: height,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(3.5),
              border: Border.all(color: borderColor, width: 1),
            ),
            child: Text(
              label,
              maxLines: 1,
              style: TextStyle(
                fontSize: fontSize,
                height: 1,
                fontWeight: FontWeight.w500,
                letterSpacing: 0.3,
                color: textColor,
              ),
            ),
          ),
        );
      },
    );
  }
}
