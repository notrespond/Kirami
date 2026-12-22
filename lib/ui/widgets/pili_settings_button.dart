import 'package:flutter/material.dart';

import '../../core/widgets/pili_loader.dart';

enum PiliSettingsButtonVariant { secondary, primary, ghost }

/// Compact desktop action used across the settings page.
///
/// Secondary buttons get a matte raised fill, primary buttons a soft theme
/// wash, and ghost buttons stay transparent until hover. Every variant is
/// 30px tall with an 8px radius so the action rows stay aligned.
class PiliSettingsButton extends StatelessWidget {
  const PiliSettingsButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.variant = PiliSettingsButtonVariant.secondary,
    this.icon,
    this.busy = false,
    this.hoverDanger = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final PiliSettingsButtonVariant variant;
  final IconData? icon;
  final bool busy;

  /// When true on a [PiliSettingsButtonVariant.secondary] button, hovering
  /// transitions softly to a low-saturation warning red tint.
  final bool hoverDanger;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final danger = dark ? const Color(0xFFE07A7A) : const Color(0xFFB84A4A);
    Color background(Set<WidgetState> states) {
      if (onPressed == null) return Colors.transparent;
      final hovered = states.contains(WidgetState.hovered);
      if (variant == PiliSettingsButtonVariant.secondary &&
          hoverDanger &&
          hovered) {
        return danger.withValues(alpha: dark ? 0.14 : 0.08);
      }
      return switch (variant) {
        PiliSettingsButtonVariant.secondary =>
          dark
              ? (hovered ? const Color(0xFF31313D) : const Color(0xFF272730))
              : (hovered
                    ? cs.surfaceContainerHighest
                    : cs.surfaceContainerHigh),
        PiliSettingsButtonVariant.primary => cs.primary.withValues(
          alpha: hovered ? 0.22 : 0.14,
        ),
        PiliSettingsButtonVariant.ghost =>
          hovered
              ? (dark
                    ? Colors.white.withValues(alpha: 0.06)
                    : Colors.black.withValues(alpha: 0.04))
              : Colors.transparent,
      };
    }

    Color foreground(Set<WidgetState> states) {
      if (onPressed == null) {
        return cs.onSurfaceVariant.withValues(alpha: 0.45);
      }
      final hovered = states.contains(WidgetState.hovered);
      if (variant == PiliSettingsButtonVariant.secondary &&
          hoverDanger &&
          hovered) {
        return danger;
      }
      return switch (variant) {
        PiliSettingsButtonVariant.secondary =>
          dark
              ? (hovered ? Colors.white : const Color(0xFFD4D4D8))
              : (hovered ? cs.onSurface : cs.onSurfaceVariant),
        PiliSettingsButtonVariant.primary => cs.primary,
        PiliSettingsButtonVariant.ghost =>
          dark
              ? (hovered ? const Color(0xFFE4E4E7) : const Color(0xFF8E8E96))
              : (hovered ? cs.onSurface : cs.onSurfaceVariant),
      };
    }

    BorderSide border(Set<WidgetState> states) {
      final hovered = states.contains(WidgetState.hovered);
      if (onPressed != null &&
          variant == PiliSettingsButtonVariant.secondary &&
          hoverDanger &&
          hovered) {
        return BorderSide(color: danger.withValues(alpha: dark ? 0.34 : 0.24));
      }
      return switch (variant) {
        PiliSettingsButtonVariant.secondary => BorderSide(
          color: dark
              ? Colors.white.withValues(alpha: hovered ? 0.16 : 0.09)
              : Colors.black.withValues(alpha: hovered ? 0.14 : 0.08),
        ),
        PiliSettingsButtonVariant.primary => BorderSide(
          color: cs.primary.withValues(alpha: hovered ? 0.50 : 0.36),
        ),
        PiliSettingsButtonVariant.ghost => BorderSide(
          color: hovered
              ? (dark
                    ? Colors.white.withValues(alpha: 0.08)
                    : Colors.black.withValues(alpha: 0.08))
              : Colors.transparent,
        ),
      };
    }

    return SizedBox(
      height: 30,
      child: TextButton(
        onPressed: onPressed,
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(0, 30)),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 12),
          ),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
          backgroundColor: WidgetStateProperty.resolveWith(background),
          foregroundColor: WidgetStateProperty.resolveWith(foreground),
          side: WidgetStateProperty.resolveWith(border),
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          shape: const WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(8)),
            ),
          ),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy)
              const SizedBox(width: 12, height: 12, child: PiliLoader.micro())
            else ...[
              if (icon != null) ...[
                Icon(icon, size: 14),
                const SizedBox(width: 6),
              ],
              Text(label),
            ],
          ],
        ),
      ),
    );
  }
}
