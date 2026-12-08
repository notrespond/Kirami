import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

class FloatingMainStage extends StatelessWidget {
  const FloatingMainStage({
    super.key,
    required this.child,
    this.compact = false,
  });

  final Widget child;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final scheme = theme.colorScheme;
    final canvas = dark
        ? AppTheme.darkMainStageBackground
        : scheme.surfaceContainerLow;
    final borderColor = dark
        ? Colors.white.withValues(alpha: 0.06)
        : scheme.outlineVariant.withValues(alpha: 0.6);
    return RepaintBoundary(
      child: Container(
        key: const Key('floating-main-stage'),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.12 : 0.06),
              blurRadius: 18,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: borderColor),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: ColoredBox(
            key: const Key('floating-main-stage-canvas'),
            color: canvas,
            child: child,
          ),
        ),
      ),
    );
  }
}
