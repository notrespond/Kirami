import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../widgets/cinema_ambient_glow.dart';

class FloatingMainStage extends StatelessWidget {
  const FloatingMainStage({
    super.key,
    required this.child,
    this.compact = false,
    this.ambientTint,
  });

  final Widget child;
  final bool compact;
  final Color? ambientTint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final scheme = theme.colorScheme;
    final canvas = dark
        ? scheme.surfaceContainer.withValues(
            alpha: AppTheme.darkSurfaceGlowOpacity,
          )
        : scheme.surfaceContainerLow;
    final borderColor = dark
        ? Colors.white.withValues(alpha: 0.08)
        : scheme.outlineVariant.withValues(alpha: 0.6);
    final content = dark
        ? Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: RepaintBoundary(
                    child: _DarkStageSurfaceOverlay(
                      tint: ambientTint ?? scheme.primary,
                    ),
                  ),
                ),
              ),
              child,
            ],
          )
        : child;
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
            child: content,
          ),
        ),
      ),
    );
  }
}

class _DarkStageSurfaceOverlay extends StatelessWidget {
  const _DarkStageSurfaceOverlay({required this.tint});

  final Color tint;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        // Option 2 subtle single-direction top key light tinted by the active
        // palette (or hovered cover once extracted). Zero blur, pure gradient.
        AnimatedContainer(
          key: const Key('floating-main-stage-light'),
          duration: CinemaAmbientGlow.duration,
          curve: CinemaAmbientGlow.curve,
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(-0.12, -1.24),
              radius: 1.45,
              colors: [
                tint.withValues(alpha: 0.121),
                tint.withValues(alpha: 0.052),
                Colors.transparent,
              ],
              stops: const [0, 0.42, 1],
            ),
          ),
        ),
        // Faint vertical falloff so the tinted canvas feels subtly lit from top.
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.white.withValues(alpha: 0.028),
                Colors.transparent,
                Colors.black.withValues(alpha: 0.14),
              ],
              stops: const [0, 0.28, 1],
            ),
          ),
        ),
      ],
    );
  }
}
