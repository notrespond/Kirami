import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

/// Ensures dark cover-extracted video accents stay bright and crisp against the
/// dark matte buffering capsule (`Color(0xCC141816)`).
Color computeEffectiveVideoAccent(Color rawColor) {
  final hsl = HSLColor.fromColor(rawColor);
  final lightness = hsl.lightness < 0.62 ? 0.62 : hsl.lightness;
  final saturation = hsl.saturation.clamp(0.35, 0.85);
  return hsl.withLightness(lightness).withSaturation(saturation).toColor();
}

/// Formats libmpv download/cache rate (`bytes/s`) with adaptive units.
String formatBufferSpeed(
  double bytesPerSecond, {
  required Duration elapsed,
  String? fallbackText,
}) {
  if (!bytesPerSecond.isFinite || bytesPerSecond < 1024) {
    if (elapsed < const Duration(seconds: 1)) {
      return fallbackText ?? '缓冲中...';
    }
    return '0 KB/s';
  }
  if (bytesPerSecond < 1024 * 1024) {
    return '${(bytesPerSecond / 1024).round()} KB/s';
  }
  return '${(bytesPerSecond / (1024 * 1024)).toStringAsFixed(1)} MB/s';
}

/// Dual-track elastic arc painter (Scheme B): 360° matte track + breathing
/// primary arc sweeping between 0.15 * 2π and 0.74 * 2π.
class ElasticArcLoaderPainter extends CustomPainter {
  const ElasticArcLoaderPainter({
    required this.progress,
    required this.color,
    this.strokeWidth = 2.6,
  });

  final double progress;
  final Color color;
  final double strokeWidth;

  static const double _minSweep = 0.15 * 2 * math.pi;
  static const double _maxSweep = 0.74 * 2 * math.pi;
  static const double _sweepSpan = _maxSweep - _minSweep;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    if (radius <= 0) return;

    final trackPaint = Paint()
      ..color = color.withValues(alpha: 0.20)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..isAntiAlias = true;
    canvas.drawCircle(center, radius, trackPaint);

    final t = progress.clamp(0.0, 1.0);
    final double sweep;
    final double tailAdvance;
    if (t < 0.5) {
      final p = Curves.easeInOutCubic.transform(t * 2.0);
      sweep = _minSweep + _sweepSpan * p;
      tailAdvance = 0.0;
    } else {
      final p = Curves.easeInOutCubic.transform((t - 0.5) * 2.0);
      sweep = _maxSweep - _sweepSpan * p;
      tailAdvance = _sweepSpan * p;
    }
    // Base turn + tailAdvance equals exact 4π at t=1.0 so repeat() wraps seamlessly.
    final startAngle = -math.pi / 2 + (4 * math.pi - _sweepSpan) * t + tailAdvance;

    final arcPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      startAngle,
      sweep,
      false,
      arcPaint,
    );
  }

  @override
  bool shouldRepaint(covariant ElasticArcLoaderPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.color != color ||
      oldDelegate.strokeWidth != strokeWidth;
}

class ElasticArcLoader extends StatefulWidget {
  const ElasticArcLoader({
    super.key,
    required this.color,
    this.size = 24,
    this.strokeWidth = 2.6,
  });

  final Color color;
  final double size;
  final double strokeWidth;

  @override
  State<ElasticArcLoader> createState() => _ElasticArcLoaderState();
}

class _ElasticArcLoaderState extends State<ElasticArcLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _animationsDisabled = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1650),
    )..repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disabled = MediaQuery.disableAnimationsOf(context);
    if (disabled == _animationsDisabled) return;
    _animationsDisabled = disabled;
    if (disabled) {
      _controller.stop();
      _controller.value = 0.25;
    } else {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: SizedBox.square(
        dimension: widget.size,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) => CustomPaint(
            painter: ElasticArcLoaderPainter(
              progress: _controller.value,
              color: widget.color,
              strokeWidth: widget.strokeWidth,
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact matte capsule combining the elastic dual-track arc loader with
/// live `libmpv` cache/network download speed and dynamic video accent color.
class VideoBufferingPill extends StatefulWidget {
  const VideoBufferingPill({
    super.key,
    this.player,
    this.accentColor,
    this.fallbackText,
    this.speedReader,
    this.pollSpeed = true,
  });

  final Player? player;
  final Color? accentColor;
  final String? fallbackText;
  final Future<double?> Function()? speedReader;
  final bool pollSpeed;

  @override
  State<VideoBufferingPill> createState() => _VideoBufferingPillState();
}

class _VideoBufferingPillState extends State<VideoBufferingPill> {
  final Stopwatch _elapsed = Stopwatch()..start();
  Timer? _pollTimer;
  double _bytesPerSecond = 0;
  bool _reading = false;

  bool get _shouldPoll =>
      widget.speedReader != null || (widget.pollSpeed && widget.player != null);

  @override
  void initState() {
    super.initState();
    _syncPolling(resetSample: true);
  }

  @override
  void didUpdateWidget(covariant VideoBufferingPill oldWidget) {
    super.didUpdateWidget(oldWidget);
    final playerChanged = oldWidget.player != widget.player;
    final readerChanged = oldWidget.speedReader != widget.speedReader;
    final pollChanged = oldWidget.pollSpeed != widget.pollSpeed;
    if (playerChanged || readerChanged || pollChanged) {
      _syncPolling(resetSample: true);
    }
  }

  void _syncPolling({bool resetSample = false}) {
    if (!_shouldPoll) {
      _pollTimer?.cancel();
      _pollTimer = null;
      _bytesPerSecond = 0;
      return;
    }
    if (resetSample) {
      unawaited(_refreshSpeed());
    }
    _pollTimer ??= Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => unawaited(_refreshSpeed()),
    );
  }

  Future<double?> _readPlayerCacheSpeed() async {
    final customReader = widget.speedReader;
    if (customReader != null) {
      return customReader();
    }
    if (!widget.pollSpeed) return null;
    final native = widget.player?.platform;
    if (native is! NativePlayer) return null;
    try {
      final raw = (await native.getProperty('cache-speed')).trim();
      final parsed = double.tryParse(raw);
      return parsed != null && parsed.isFinite ? parsed : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _refreshSpeed() async {
    if (!mounted || _reading || !_shouldPoll) return;
    _reading = true;
    try {
      final sampled = await _readPlayerCacheSpeed();
      if (!mounted || !_shouldPoll) return;
      final next = (sampled != null && sampled.isFinite && sampled >= 0)
          ? sampled
          : 0.0;
      if (next != _bytesPerSecond ||
          _elapsed.elapsed >= const Duration(seconds: 1)) {
        setState(() => _bytesPerSecond = next);
      }
    } finally {
      _reading = false;
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _elapsed.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rawAccent =
        widget.accentColor ?? Theme.of(context).colorScheme.primary;
    final effectiveAccent = computeEffectiveVideoAccent(rawAccent);
    final label = _shouldPoll
        ? formatBufferSpeed(
            _bytesPerSecond,
            elapsed: _elapsed.elapsed,
            fallbackText: widget.fallbackText,
          )
        : (widget.fallbackText ?? '缓冲中...');
    return IgnorePointer(
      child: RepaintBoundary(
        child: Container(
          key: const Key('video-buffering-pill'),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xCC141816),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.10),
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TweenAnimationBuilder<Color?>(
                tween: ColorTween(end: effectiveAccent),
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                builder: (context, animatedColor, _) => ElasticArcLoader(
                  size: 24,
                  strokeWidth: 2.6,
                  color: animatedColor ?? effectiveAccent,
                ),
              ),
              const SizedBox(width: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 68),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFFF2F5F3),
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
