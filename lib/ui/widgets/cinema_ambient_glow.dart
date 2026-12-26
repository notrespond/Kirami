import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/ambient_glow_provider.dart';

class CinemaAmbientGlow extends ConsumerWidget {
  const CinemaAmbientGlow({super.key});

  static const duration = Duration(milliseconds: 850);
  static const curve = Curves.easeOutCubic;

  /// Option 2 ambient light intensity baseline (55% of the full scale).
  static const double primaryPeakAlpha = 0.165;
  static const double secondaryPeakAlpha = 0.11;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(ambientGlowProvider);
    final scheme = Theme.of(context).colorScheme;
    final tint = state.active ? state.tint ?? scheme.primary : scheme.primary;
    final secondary = Color.lerp(tint, scheme.tertiary, 0.42) ?? tint;
    final dx = state.parallax.dx * 60;
    final dy = state.parallax.dy * 60;
    final width = MediaQuery.sizeOf(context).width;
    final primaryLeft = (width * 0.34 - 280).clamp(-280.0, width - 280.0);
    return IgnorePointer(
      child: RepaintBoundary(
        key: const Key('cinema-ambient-glow'),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: primaryLeft,
              top: -210,
              child: Transform.translate(
                offset: Offset(dx * 0.65, dy * 0.45),
                child: RepaintBoundary(
                  child: _GlowOrb(
                    key: const Key('ambient-glow-primary'),
                    color: tint,
                    size: 560,
                    peakAlpha: primaryPeakAlpha,
                  ),
                ),
              ),
            ),
            Positioned(
              right: -170,
              bottom: -200,
              child: Transform.translate(
                offset: Offset(-dx, -dy),
                child: RepaintBoundary(
                  child: _GlowOrb(
                    key: const Key('ambient-glow-secondary'),
                    color: secondary,
                    size: 500,
                    peakAlpha: secondaryPeakAlpha,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GlowOrb extends StatelessWidget {
  const _GlowOrb({
    super.key,
    required this.color,
    required this.size,
    required this.peakAlpha,
  });

  final Color color;
  final double size;
  final double peakAlpha;

  @override
  Widget build(BuildContext context) {
    // A 95-sigma blur re-rasterises the whole 560px orb on every color frame.
    // Hovering any cover starts an 850ms tint transition, and that GPU work
    // steals frames from the simultaneous 180–240ms cover scale. A radial
    // gradient keeps the same soft falloff while costing only a gradient fill.
    return AnimatedContainer(
      duration: CinemaAmbientGlow.duration,
      curve: CinemaAmbientGlow.curve,
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [
            color.withValues(alpha: peakAlpha),
            color.withValues(alpha: peakAlpha * 0.88),
            color.withValues(alpha: peakAlpha * 0.52),
            color.withValues(alpha: peakAlpha * 0.18),
            color.withValues(alpha: 0),
          ],
          stops: const [0, 0.22, 0.52, 0.8, 1],
        ),
      ),
    );
  }
}
