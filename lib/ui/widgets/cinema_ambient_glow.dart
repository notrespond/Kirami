import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/ambient_glow_provider.dart';

class CinemaAmbientGlow extends ConsumerWidget {
  const CinemaAmbientGlow({super.key});

  static const duration = Duration(milliseconds: 850);
  static const curve = Curves.easeOutCubic;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(ambientGlowProvider);
    final scheme = Theme.of(context).colorScheme;
    final tint = state.active ? state.tint ?? scheme.primary : scheme.primary;
    final secondary = Color.lerp(tint, scheme.tertiary, 0.42) ?? tint;
    final dx = state.parallax.dx * 60;
    final dy = state.parallax.dy * 60;
    final width = MediaQuery.sizeOf(context).width;
    final primaryLeft = (width / 2 - 260).clamp(-260.0, width - 260.0);
    return IgnorePointer(
      child: RepaintBoundary(
        key: const Key('cinema-ambient-glow'),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: primaryLeft,
              top: -170,
              child: Transform.translate(
                offset: Offset(dx * 0.7, dy * 0.45),
                child: RepaintBoundary(
                  child: _GlowOrb(
                    key: const Key('ambient-glow-primary'),
                    color: tint,
                    size: 520,
                  ),
                ),
              ),
            ),
            Positioned(
              right: -160,
              bottom: -190,
              child: Transform.translate(
                offset: Offset(-dx, -dy),
                child: RepaintBoundary(
                  child: _GlowOrb(
                    key: const Key('ambient-glow-secondary'),
                    color: secondary,
                    size: 480,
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
  const _GlowOrb({super.key, required this.color, required this.size});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    // A 95-sigma blur re-rasterises the whole 520px orb on every color frame.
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
            color.withValues(alpha: 0.22),
            color.withValues(alpha: 0.20),
            color.withValues(alpha: 0.12),
            color.withValues(alpha: 0.04),
            color.withValues(alpha: 0),
          ],
          stops: const [0, 0.22, 0.52, 0.8, 1],
        ),
      ),
    );
  }
}
