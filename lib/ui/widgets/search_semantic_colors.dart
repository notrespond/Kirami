import 'package:flutter/material.dart';

/// Semantic colors for the unified search surface.
///
/// Light mode must not reuse the pastel colors that work on a dark canvas.
class SearchSemanticColors {
  const SearchSemanticColors._();

  static bool _dark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  static Color score(BuildContext context) =>
      _dark(context) ? const Color(0xFFFBBF24) : const Color(0xFFB45309);

  static Color vod(BuildContext context) =>
      _dark(context) ? const Color(0xFF9EB8FF) : const Color(0xFF1D5FD6);

  static Color bili(BuildContext context) =>
      _dark(context) ? const Color(0xFFFB7299) : const Color(0xFFC93362);

  static Color vodFill(BuildContext context) =>
      vod(context).withValues(alpha: _dark(context) ? 0.14 : 0.10);

  static Color biliFill(BuildContext context) =>
      bili(context).withValues(alpha: _dark(context) ? 0.14 : 0.10);

  static Color latency(BuildContext context, int latencyMs) {
    if (latencyMs == 0) {
      return Theme.of(context).colorScheme.onSurfaceVariant
          .withValues(alpha: 0.4);
    }
    final dark = _dark(context);
    if (latencyMs < 0) {
      return dark ? const Color(0xFFE58A86) : const Color(0xFFDC2626);
    }
    if (latencyMs < 300) {
      return dark ? const Color(0xFF68C77A) : const Color(0xFF15803D);
    }
    if (latencyMs < 800) {
      return dark ? const Color(0xFFE1B85B) : const Color(0xFFB45309);
    }
    return dark ? const Color(0xFFE58A86) : const Color(0xFFDC2626);
  }
}
