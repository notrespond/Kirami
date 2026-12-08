import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';

import 'pili_shimmer_scope.dart';

/// Semantic loading visuals for BiliPure.
///
/// Six variants share one lightweight pattern: a single
/// [AnimationController], a single [RepaintBoundary], and a [CustomPainter]
/// that paints vectors only. No `BackdropFilter`, no per-frame
/// `MaskFilter.blur`, no `ImageFilter` — the GPU cost stays flat while a page
/// is loading.
///
/// Every path is authored in a 48×48 logical space and scaled uniformly, so
/// Windows HiDPI rendering stays sharp at any size. Pick a variant by meaning,
/// not by size: [PiliLoader.micro] for buttons and list footers,
/// [PiliLoader.video] for playback startup/buffering,
/// [PiliLoader.switchStream] for quality/line/episode switches,
/// [PiliLoader.stream] for search and comment/danmaku streams,
/// [PiliLoader.page] for main-site pages and [PiliLoader.animePage] for the
/// anime section.
enum PiliLoaderVariant { micro, video, switchStream, stream, page, animePage }

class PiliLoader extends StatefulWidget {
  const PiliLoader.micro({
    super.key,
    this.size = 16,
    this.color,
    this.label,
    this.dark,
  }) : variant = PiliLoaderVariant.micro;

  const PiliLoader.video({
    super.key,
    this.size = 48,
    this.color,
    this.label,
    this.dark,
  }) : variant = PiliLoaderVariant.video;

  const PiliLoader.switchStream({
    super.key,
    this.size = 30,
    this.color,
    this.label,
    this.dark,
  }) : variant = PiliLoaderVariant.switchStream;

  const PiliLoader.stream({
    super.key,
    this.size = 26,
    this.color,
    this.label,
    this.dark,
  }) : variant = PiliLoaderVariant.stream;

  const PiliLoader.page({
    super.key,
    this.size = 44,
    this.color,
    this.label,
    this.dark,
  }) : variant = PiliLoaderVariant.page;

  const PiliLoader.animePage({
    super.key,
    this.size = 44,
    this.color,
    this.label,
    this.dark,
  }) : variant = PiliLoaderVariant.animePage;

  /// Internal variant selector; prefer the semantic constructors above.
  final PiliLoaderVariant variant;

  /// Logical width in pixels. `stream` keeps a 48×36 aspect; every other
  /// variant is square.
  final double size;

  /// Accent colour. Defaults to `colorScheme.primary`.
  final Color? color;

  /// Optional caption painted below the indicator.
  final String? label;

  /// Forces the dark-surface track / triangle palette. The player stage is
  /// always near-black even when the application theme is light.
  final bool? dark;

  @override
  State<PiliLoader> createState() => _PiliLoaderState();
}

Duration _durationFor(PiliLoaderVariant variant) => switch (variant) {
  PiliLoaderVariant.micro => const Duration(milliseconds: 1000),
  PiliLoaderVariant.video => const Duration(milliseconds: 1150),
  PiliLoaderVariant.switchStream => const Duration(milliseconds: 1450),
  PiliLoaderVariant.stream => const Duration(milliseconds: 1250),
  PiliLoaderVariant.page => const Duration(milliseconds: 1600),
  PiliLoaderVariant.animePage => const Duration(milliseconds: 1700),
};

class _PiliLoaderState extends State<PiliLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _reducedMotion = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: _durationFor(widget.variant),
    )..repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disabled = MediaQuery.disableAnimationsOf(context);
    if (disabled == _reducedMotion) return;
    _reducedMotion = disabled;
    if (disabled) {
      _controller.stop();
      _controller.value = 0.35;
    } else {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant PiliLoader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.variant != widget.variant) {
      _controller.duration = _durationFor(widget.variant);
      if (!_reducedMotion) _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = widget.dark ?? theme.brightness == Brightness.dark;
    final primary = widget.color ?? theme.colorScheme.primary;
    final trackAlpha = widget.variant == PiliLoaderVariant.animePage
        ? 0.09
        : 0.10;
    final track = (dark ? Colors.white : Colors.black).withValues(
      alpha: trackAlpha,
    );
    final secondary = primary.withValues(
      alpha: widget.variant == PiliLoaderVariant.animePage ? 0.55 : 0.42,
    );
    final isStream = widget.variant == PiliLoaderVariant.stream;
    final label = widget.label;

    final animatedIndicator = AnimatedBuilder(
      animation: _controller,
      builder: (context, _) => CustomPaint(
        painter: _painterFor(
          widget.variant,
          progress: _controller.value,
          primary: primary,
          track: track,
          secondary: secondary,
          triangleColor: dark ? const Color(0xFFF4F4F5) : primary,
        ),
      ),
    );
    // Every variant except the 48×36 `stream` track is a strict square, so
    // the rotation anchor is the geometric centre and the stroke never needs
    // negative clipping.
    Widget indicator = isStream
        ? SizedBox(
            width: widget.size,
            height: widget.size * 36 / 48,
            child: animatedIndicator,
          )
        : SizedBox.square(dimension: widget.size, child: animatedIndicator);

    if (label != null && label.isNotEmpty) {
      indicator = Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          indicator,
          const SizedBox(height: 9),
          AnimatedBuilder(
            animation: _controller,
            builder: (context, child) {
              final opacity = _reducedMotion
                  ? 1.0
                  : 0.72 +
                        0.28 *
                            (0.5 +
                                0.5 *
                                    math.sin(_controller.value * math.pi * 2));
              return Opacity(opacity: opacity, child: child);
            },
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.2,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      );
    }

    return Semantics(
      label: label ?? '加载中',
      child: RepaintBoundary(child: indicator),
    );
  }
}

_PiliLoaderPainter _painterFor(
  PiliLoaderVariant variant, {
  required double progress,
  required Color primary,
  required Color track,
  required Color secondary,
  Color? triangleColor,
}) {
  return switch (variant) {
    PiliLoaderVariant.micro => _PiliMicroPainter(
      progress: progress,
      primary: primary,
      track: track,
      secondary: secondary,
    ),
    PiliLoaderVariant.video => _PiliVideoPainter(
      progress: progress,
      primary: primary,
      track: track,
      secondary: secondary,
      triangleColor: triangleColor ?? primary,
    ),
    PiliLoaderVariant.switchStream => _PiliSwitchStreamPainter(
      progress: progress,
      primary: primary,
      track: track,
      secondary: secondary,
    ),
    PiliLoaderVariant.stream => _PiliStreamPainter(
      progress: progress,
      primary: primary,
      track: track,
      secondary: secondary,
    ),
    PiliLoaderVariant.page => _PiliPagePainter(
      progress: progress,
      primary: primary,
      track: track,
      secondary: secondary,
    ),
    PiliLoaderVariant.animePage => _PiliAnimePagePainter(
      progress: progress,
      primary: primary,
      track: track,
      secondary: secondary,
    ),
  };
}

abstract class _PiliLoaderPainter extends CustomPainter {
  const _PiliLoaderPainter({
    required this.progress,
    required this.primary,
    required this.track,
    required this.secondary,
  });

  final double progress;
  final Color primary;
  final Color track;
  final Color secondary;

  @override
  bool shouldRepaint(covariant _PiliLoaderPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.primary != primary ||
      oldDelegate.track != track ||
      oldDelegate.secondary != secondary;
}

/// Runs [paint] inside a centred, uniformly scaled logical space.
void _paintInLogicalSpace(
  Canvas canvas,
  Size size,
  Size logical,
  void Function(Canvas canvas, double unit) paint,
) {
  final unit = math.min(
    size.width / logical.width,
    size.height / logical.height,
  );
  canvas.save();
  canvas.translate(
    (size.width - logical.width * unit) / 2,
    (size.height - logical.height * unit) / 2,
  );
  canvas.scale(unit);
  paint(canvas, unit);
  canvas.restore();
}

/// Builds a polygon whose corners are rounded with quadratic Béziers.
Path _roundedPolygon(List<Offset> vertices, double radius) {
  final path = Path();
  final count = vertices.length;
  for (var index = 0; index < count; index++) {
    final previous = vertices[(index - 1 + count) % count];
    final current = vertices[index];
    final next = vertices[(index + 1) % count];
    final toPrevious = previous - current;
    final toNext = next - current;
    final previousLength = toPrevious.distance;
    final nextLength = toNext.distance;
    if (previousLength == 0 || nextLength == 0) continue;
    final corner = math.min(radius, math.min(previousLength, nextLength) / 2);
    final enter = current + toPrevious / previousLength * corner;
    final leave = current + toNext / nextLength * corner;
    if (index == 0) {
      path.moveTo(enter.dx, enter.dy);
    } else {
      path.lineTo(enter.dx, enter.dy);
    }
    path.quadraticBezierTo(current.dx, current.dy, leave.dx, leave.dy);
  }
  path.close();
  return path;
}

// ---------------------------------------------------------------------------
// micro — three-leaf aperture shutter
// ---------------------------------------------------------------------------

class _PiliMicroPainter extends _PiliLoaderPainter {
  const _PiliMicroPainter({
    required super.progress,
    required super.primary,
    required super.track,
    required super.secondary,
  });

  static const _tau = math.pi * 2;

  @override
  void paint(Canvas canvas, Size size) {
    _paintInLogicalSpace(canvas, size, const Size(48, 48), (canvas, unit) {
      // Keep the visual stroke at 1.8px in 12–18px slots. Breathing the
      // radius at this scale produced sub-pixel shimmer, so the leaves stay
      // on one fixed ring and only rotate.
      final stroke = 1.8 / unit;
      final rotation = progress * _tau;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = primary;
      final bounds = Rect.fromCircle(
        center: const Offset(24, 24),
        radius: 15.5,
      );
      for (var index = 0; index < 3; index++) {
        canvas.drawArc(bounds, rotation + index * _tau / 3, 1.44, false, paint);
      }
    });
  }
}

// ---------------------------------------------------------------------------
// video — breathing ring + rounded play triangle
// ---------------------------------------------------------------------------

const double _videoSweepMin = 120 * math.pi / 180;
const double _videoSweepMax = 180 * math.pi / 180;
const double _videoAnchor = _videoSweepMin / 2;

/// Arc geometry for [PiliLoaderVariant.video] at normalized [progress].
///
/// The breathing sweep is anchored at its midpoint, so both round caps keep
/// moving in the same direction while the arc grows and shrinks. Easing the
/// sweep directly around the old start angle reversed the caps' angular
/// velocity every cycle; this helper is exposed so the regression test can
/// assert that never happens again.
@visibleForTesting
({double start, double sweep}) piliVideoRingFrame(double progress) {
  final rotation = progress * math.pi * 2;
  final breath = 0.5 - 0.5 * math.cos(progress * math.pi * 2);
  final sweep = _videoSweepMin + (_videoSweepMax - _videoSweepMin) * breath;
  return (start: rotation + _videoAnchor - sweep / 2, sweep: sweep);
}

class _PiliVideoPainter extends _PiliLoaderPainter {
  const _PiliVideoPainter({
    required super.progress,
    required super.primary,
    required super.track,
    required super.secondary,
    required this.triangleColor,
  });

  final Color triangleColor;

  static const _tau = math.pi * 2;
  static const _radius = 20.5;
  static const _stroke = 3.2;
  static const _tail = 36 * math.pi / 180;

  @override
  void paint(Canvas canvas, Size size) {
    _paintInLogicalSpace(canvas, size, const Size(48, 48), (canvas, _) {
      const center = Offset(24, 24);
      final bounds = Rect.fromCircle(center: center, radius: _radius);
      final frame = piliVideoRingFrame(progress);
      final start = frame.start;
      final sweep = frame.sweep;
      final breath =
          (sweep - _videoSweepMin) / (_videoSweepMax - _videoSweepMin);

      canvas.drawArc(
        bounds,
        0,
        _tau,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = _stroke
          ..strokeCap = StrokeCap.round
          ..color = track.withValues(alpha: 0.16),
      );
      // Paint the short tail first so the opaque main cap covers the joint
      // instead of stacking two translucent round caps at the same angle.
      canvas.drawArc(
        bounds,
        start + sweep,
        _tail,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = _stroke
          ..strokeCap = StrokeCap.round
          ..color = secondary,
      );
      canvas.drawArc(
        bounds,
        start,
        sweep,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = _stroke
          ..strokeCap = StrokeCap.round
          ..color = primary,
      );

      const triangleCenter = Offset(25.4, 24);
      const radius = 9.5;
      final triangle = _roundedPolygon([
        triangleCenter + const Offset(radius, 0),
        triangleCenter + Offset(-radius / 2, -radius * math.sqrt(3) / 2),
        triangleCenter + Offset(-radius / 2, radius * math.sqrt(3) / 2),
      ], 2.2);
      final scale = 0.94 + 0.08 * breath;
      final alpha = 0.86 + 0.14 * breath;
      canvas.save();
      canvas.translate(triangleCenter.dx, triangleCenter.dy);
      canvas.scale(scale);
      canvas.translate(-triangleCenter.dx, -triangleCenter.dy);
      canvas.drawPath(
        triangle,
        Paint()..color = triangleColor.withValues(alpha: alpha),
      );
      canvas.restore();
    });
  }
}

// ---------------------------------------------------------------------------
// switchStream — two prism frames
// ---------------------------------------------------------------------------

class _PiliSwitchStreamPainter extends _PiliLoaderPainter {
  const _PiliSwitchStreamPainter({
    required super.progress,
    required super.primary,
    required super.track,
    required super.secondary,
  });

  static const _slide = Cubic(0.65, 0.0, 0.35, 1.0);

  @override
  void paint(Canvas canvas, Size size) {
    _paintInLogicalSpace(canvas, size, const Size(48, 48), (canvas, unit) {
      final half = (progress * 2) % 1.0;
      final eased = _slide.transform(half);
      final direction = (progress * 2).floor().isEven ? 1.0 : -1.0;
      final offset = 5.2 * direction * (1 - 2 * eased);
      final overlap = 1 - offset.abs() / 5.2;
      final scale = 1.0 + 0.06 * overlap;
      final tilt = 0.05 * (offset / 5.2);
      // Keep the prism readable in the 14–16px status pill.
      final stroke = math.max(2.4, 1.3 / unit);
      _drawFrame(
        canvas,
        Offset(24 + offset, 24),
        primary,
        math.pi / 4 + tilt,
        scale,
        stroke,
      );
      _drawFrame(
        canvas,
        Offset(24 - offset, 24),
        secondary,
        math.pi / 4 - tilt,
        scale,
        stroke,
      );
    });
  }

  void _drawFrame(
    Canvas canvas,
    Offset center,
    Color color,
    double angle,
    double scale,
    double stroke,
  ) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle);
    canvas.scale(scale);
    final frame = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset.zero, width: 16.8, height: 16.8),
      const Radius.circular(3.8),
    );
    canvas.drawRRect(
      frame,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = color,
    );
    canvas.restore();
  }
}

// ---------------------------------------------------------------------------
// stream — three parallax light trails
// ---------------------------------------------------------------------------

class _PiliStreamPainter extends _PiliLoaderPainter {
  const _PiliStreamPainter({
    required super.progress,
    required super.primary,
    required super.track,
    required super.secondary,
  });

  static const _flow = Cubic(0.65, 0.0, 0.35, 1.0);

  @override
  void paint(Canvas canvas, Size size) {
    _paintInLogicalSpace(canvas, size, const Size(48, 36), (canvas, _) {
      final viewport = RRect.fromRectAndRadius(
        const Rect.fromLTWH(0, 0, 48, 36),
        const Radius.circular(8),
      );
      canvas.save();
      canvas.clipRRect(viewport);
      for (var index = 0; index < 3; index++) {
        final local = (progress + index / 3) % 1.0;
        final eased = _flow.transform(local);
        final centerX = -14 + 76 * eased;
        final width = 8 + 22 * math.sin(math.pi * local);
        final y = 9.0 + index * 9.0;
        final color = index == 1
            ? primary
            : primary.withValues(alpha: index == 0 ? 0.42 : 0.28);
        final trail = RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(centerX, y),
            width: width,
            height: 3.6,
          ),
          const Radius.circular(1.8),
        );
        canvas.drawRRect(trail, Paint()..color = color);
      }
      canvas.restore();
    });
  }
}

// ---------------------------------------------------------------------------
// page — "P" architectural loop
// ---------------------------------------------------------------------------

class _PiliPagePainter extends _PiliLoaderPainter {
  const _PiliPagePainter({
    required super.progress,
    required super.primary,
    required super.track,
    required super.secondary,
  });

  static final Path _letter = Path()
    ..moveTo(15, 39)
    ..lineTo(15, 10)
    ..lineTo(26.5, 10)
    ..cubicTo(33.8, 10, 38, 14.2, 38, 20)
    ..cubicTo(38, 25.8, 33.8, 30, 26.5, 30)
    ..lineTo(15, 30);

  static final Path _playGlyph = _roundedPolygon(const [
    Offset(23.4, 17.2),
    Offset(28.8, 20),
    Offset(23.4, 22.8),
  ], 1.2);

  @override
  void paint(Canvas canvas, Size size) {
    _paintInLogicalSpace(canvas, size, const Size(48, 48), (canvas, _) {
      final trackPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = track;
      canvas.drawPath(_letter, trackPaint);

      // `PathMetrics.iterator` returns the same iterator on every call, so a
      // single `moveNext()` is required; `isNotEmpty` followed by `first`
      // would consume it twice and throw.
      final metrics = _letter.computeMetrics().iterator;
      if (metrics.moveNext()) {
        final metric = metrics.current;
        final length = metric.length;
        if (length > 0) {
          final head = Curves.easeInOutCubic.transform(progress);
          final tail = math.max(0.0, head - 0.34);
          final fadeIn = Curves.easeOut.transform(
            (progress / 0.08).clamp(0.0, 1.0),
          );
          final fadeOut =
              1 -
              Curves.easeIn.transform(
                ((progress - 0.88) / 0.12).clamp(0.0, 1.0),
              );
          final alpha = math.min(fadeIn, fadeOut);
          if (alpha > 0) {
            canvas.drawPath(
              metric.extractPath(length * tail, length * head),
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = 2.6
                ..strokeCap = StrokeCap.round
                ..strokeJoin = StrokeJoin.round
                ..color = primary.withValues(alpha: alpha),
            );
          }
        }
      }

      final pulse = 0.5 + 0.5 * math.sin(progress * math.pi * 2);
      final scale = 0.86 + 0.22 * pulse;
      canvas.save();
      canvas.translate(25.5, 20);
      canvas.scale(scale);
      canvas.translate(-25.5, -20);
      canvas.drawPath(_playGlyph, Paint()..color = primary);
      canvas.restore();
    });
  }
}

// ---------------------------------------------------------------------------
// animePage — ribbon infinity knot
// ---------------------------------------------------------------------------

class _PiliAnimePagePainter extends _PiliLoaderPainter {
  const _PiliAnimePagePainter({
    required super.progress,
    required super.primary,
    required super.track,
    required super.secondary,
  });

  static final Path _ribbon = Path()
    ..moveTo(24, 24)
    ..cubicTo(18, 12, 6, 12, 6, 24)
    ..cubicTo(6, 36, 18, 36, 24, 24)
    ..cubicTo(30, 12, 42, 12, 42, 24)
    ..cubicTo(42, 36, 30, 36, 24, 24)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    _paintInLogicalSpace(canvas, size, const Size(48, 48), (canvas, _) {
      canvas.drawPath(
        _ribbon,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.8
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = track,
      );
      final metrics = _ribbon.computeMetrics().iterator;
      if (!metrics.moveNext()) return;
      final metric = metrics.current;
      if (metric.length <= 0) return;
      _drawWrapped(canvas, metric, progress, 0.34, 2.8, primary);
      _drawWrapped(canvas, metric, progress + 0.5, 0.32, 2.2, secondary);
    });
  }

  void _drawWrapped(
    Canvas canvas,
    PathMetric metric,
    double head,
    double span,
    double width,
    Color color,
  ) {
    final length = metric.length;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color;
    final end = (head % 1.0 + 1.0) % 1.0;
    final start = (end - span) % 1.0;
    if (start < end) {
      canvas.drawPath(metric.extractPath(start * length, end * length), paint);
    } else {
      canvas.drawPath(metric.extractPath(start * length, length), paint);
      canvas.drawPath(metric.extractPath(0, end * length), paint);
    }
  }
}

/// Matte shimmer placeholder for first-paint skeletons.
///
/// The highlight is painted as a translated linear gradient inside a rounded
/// rect — no `ShaderMask`, no blur, no extra layer beyond one
/// [RepaintBoundary].
///
/// The animation is supplied by an ancestor [PiliShimmerScope]; this widget
/// never creates its own controller, so a grid of placeholders does not start
/// one animation per card. Without a scope it renders the static matte base.
class PiliShimmerBox extends StatefulWidget {
  const PiliShimmerBox({
    super.key,
    this.width,
    this.height = 12,
    this.borderRadius = 8,
  });

  final double? width;
  final double? height;
  final double borderRadius;

  @override
  State<PiliShimmerBox> createState() => _PiliShimmerBoxState();
}

class _PiliShimmerBoxState extends State<PiliShimmerBox> {
  PiliShimmerClock? _clock;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final clock = PiliShimmerScopeAccess.maybeOf(context);
    if (identical(clock, _clock)) return;
    _clock?.release();
    _clock = clock;
    clock?.acquire();
  }

  @override
  void dispose() {
    _clock?.release();
    _clock = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final clock = _clock;
    if (clock == null) return _box(context, 0.5);
    return AnimatedBuilder(
      animation: clock.animation,
      builder: (context, _) => _box(context, clock.animation.value),
    );
  }

  Widget _box(BuildContext context, double progress) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = dark ? const Color(0xFF1E1E24) : const Color(0xFFE9E9EE);
    final highlight = dark ? const Color(0xFF282831) : const Color(0xFFF4F4F8);
    return RepaintBoundary(
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: CustomPaint(
          painter: _PiliShimmerPainter(
            progress: progress,
            base: base,
            highlight: highlight,
            radius: widget.borderRadius,
          ),
        ),
      ),
    );
  }
}

class _PiliShimmerPainter extends CustomPainter {
  const _PiliShimmerPainter({
    required this.progress,
    required this.base,
    required this.highlight,
    required this.radius,
  });

  final double progress;
  final Color base;
  final Color highlight;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    canvas.drawRRect(rrect, Paint()..color = base);
    canvas.save();
    canvas.clipRRect(rrect);
    // Sweep travels one full width plus the gradient band on each side.
    final band = size.width * 0.55;
    final travel = size.width + band * 2;
    final dx = -band + travel * progress;
    final shader = LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      colors: [
        highlight.withValues(alpha: 0),
        highlight,
        highlight.withValues(alpha: 0),
      ],
      stops: const [0, 0.5, 1],
    ).createShader(Rect.fromLTWH(dx - band / 2, 0, band, size.height));
    canvas.drawRect(
      Rect.fromLTWH(dx - band / 2, 0, band, size.height),
      Paint()..shader = shader,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _PiliShimmerPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.base != base ||
      oldDelegate.highlight != highlight;
}
