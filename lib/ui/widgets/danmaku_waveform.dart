import 'dart:math' as math;

import 'package:flutter/material.dart';

List<double> danmakuDensity(
  List<Duration> times,
  Duration duration, {
  int bins = 160,
}) {
  final total = duration.inMicroseconds;
  if (total <= 0 || times.isEmpty) return List.filled(bins, 0);
  final counts = List<int>.filled(bins, 0);
  for (final time in times) {
    final fraction = time.inMicroseconds / total;
    final index = (fraction * bins).floor().clamp(0, bins - 1);
    counts[index]++;
  }
  final maxCount = counts.reduce(math.max).toDouble();
  if (maxCount <= 0) return List.filled(bins, 0);
  return [
    for (final count in counts)
      count == 0 ? 0 : math.log(count + 1) / math.log(maxCount + 1),
  ];
}

int _lowerBoundMs(List<Duration> times, num target) {
  var low = 0;
  var high = times.length;
  while (low < high) {
    final middle = (low + high) >> 1;
    if (times[middle].inMilliseconds < target) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  return low;
}

int _upperBoundMs(List<Duration> times, num target) {
  var low = 0;
  var high = times.length;
  while (low < high) {
    final middle = (low + high) >> 1;
    if (times[middle].inMilliseconds <= target) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  return low;
}

/// Number of comments within one waveform bin of [position].
///
/// [times] must be sorted ascending, which all callers guarantee (comments are
/// sorted by time). Binary search keeps hover previews O(log n) instead of
/// scanning thousands of comments on every pointer move.
double danmakuDensityAt(
  List<Duration> times,
  Duration duration,
  Duration position,
) {
  if (duration.inMilliseconds <= 0 || times.isEmpty) return 0;
  final window = duration.inMilliseconds / 160;
  final target = position.inMilliseconds;
  final start = _lowerBoundMs(times, target - window);
  final end = _upperBoundMs(times, target + window);
  return (end - start).toDouble();
}

/// Caches the density histogram across position-only rebuilds.
///
/// [StealthProgressBar] rebuilds on every `position` update; recomputing the
/// histogram from thousands of comments there used to burn UI-thread time even
/// while the dock was hidden. The list instance only changes when the dock
/// itself rebuilds, so identity is the correct cache key.
class DanmakuWaveform extends StatefulWidget {
  const DanmakuWaveform({
    super.key,
    required this.times,
    required this.duration,
    required this.progress,
    required this.color,
  });

  final List<Duration> times;
  final Duration duration;
  final double progress;
  final Color color;

  @override
  State<DanmakuWaveform> createState() => _DanmakuWaveformState();
}

class _WaveformGeometryCache {
  List<double>? density;
  Size? size;
  Color? color;
  Path? path;
  Paint? fillPaint;
  Paint? strokePaint;
}

class _DanmakuWaveformState extends State<DanmakuWaveform> {
  final _geometry = _WaveformGeometryCache();
  List<double>? _density;
  List<Duration>? _times;
  Duration? _duration;

  @override
  void initState() {
    super.initState();
    _refreshDensity();
  }

  @override
  void didUpdateWidget(covariant DanmakuWaveform oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.times, _times) || widget.duration != _duration) {
      _refreshDensity();
    }
  }

  void _refreshDensity() {
    _times = widget.times;
    _duration = widget.duration;
    _density = danmakuDensity(widget.times, widget.duration);
    _geometry
      ..density = null
      ..path = null;
  }

  @override
  Widget build(BuildContext context) {
    final density = _density!;
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: CustomPaint(
            painter: _StaticWaveformPainter(
              density: density,
              color: widget.color,
              cache: _geometry,
            ),
          ),
        ),
        CustomPaint(
          painter: _WaveformPlayheadPainter(progress: widget.progress),
        ),
      ],
    );
  }
}

Path _buildWaveformPath(List<double> density, Size size) {
  final path = Path();
  final step = size.width / (density.length - 1).clamp(1, 9999);
  path.moveTo(0, size.height);
  for (var i = 0; i < density.length; i++) {
    final x = i * step;
    final y = size.height - density[i] * size.height * 0.92 - 1;
    if (i == 0) {
      path.lineTo(x, y);
    } else {
      final previousX = (i - 1) * step;
      final previousY = size.height - density[i - 1] * size.height * 0.92 - 1;
      final controlX = (previousX + x) / 2;
      path.cubicTo(controlX, previousY, controlX, y, x, y);
    }
  }
  path
    ..lineTo(size.width, size.height)
    ..lineTo(0, size.height)
    ..close();
  return path;
}

class _StaticWaveformPainter extends CustomPainter {
  const _StaticWaveformPainter({
    required this.density,
    required this.color,
    required this.cache,
  });

  final List<double> density;
  final Color color;
  final _WaveformGeometryCache cache;

  @override
  void paint(Canvas canvas, Size size) {
    if (density.isEmpty || size.width <= 0 || size.height <= 0) return;
    if (!identical(cache.density, density) ||
        cache.size != size ||
        cache.path == null) {
      cache
        ..density = density
        ..size = size
        ..path = _buildWaveformPath(density, size)
        ..color = null;
    }
    if (cache.color != color ||
        cache.fillPaint == null ||
        cache.strokePaint == null) {
      cache
        ..color = color
        ..fillPaint = (Paint()
          ..shader = LinearGradient(
            colors: [
              color.withValues(alpha: 0.26),
              color.withValues(alpha: 0.62),
              color.withValues(alpha: 0.26),
            ],
          ).createShader(Offset.zero & size))
        ..strokePaint = (Paint()
          ..color = color.withValues(alpha: 0.58)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1);
    }
    canvas.drawPath(cache.path!, cache.fillPaint!);
    canvas.drawPath(cache.path!, cache.strokePaint!);
  }

  @override
  bool shouldRepaint(covariant _StaticWaveformPainter oldDelegate) =>
      oldDelegate.color != color || !identical(oldDelegate.density, density);
}

class _WaveformPlayheadPainter extends CustomPainter {
  const _WaveformPlayheadPainter({required this.progress});

  final double progress;

  static final Paint _linePaint = Paint()
    ..color = Colors.white.withValues(alpha: 0.45)
    ..strokeWidth = 1;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final playedX = size.width * progress.clamp(0.0, 1.0);
    canvas.drawLine(
      Offset(playedX, 0),
      Offset(playedX, size.height),
      _linePaint,
    );
  }

  @override
  bool shouldRepaint(covariant _WaveformPlayheadPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

class DanmakuWaveformPainter extends CustomPainter {
  const DanmakuWaveformPainter({
    required this.density,
    required this.progress,
    required this.color,
  });

  final List<double> density;
  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (density.isEmpty || size.width <= 0 || size.height <= 0) return;
    final path = _buildWaveformPath(density, size);
    final playedX = size.width * progress.clamp(0.0, 1.0);
    final rect = Offset.zero & size;
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          colors: [
            color.withValues(alpha: 0.26),
            color.withValues(alpha: 0.62),
            color.withValues(alpha: 0.26),
          ],
        ).createShader(rect),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = color.withValues(alpha: 0.58)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    canvas.drawLine(
      Offset(playedX, 0),
      Offset(playedX, size.height),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.45)
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant DanmakuWaveformPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.color != color ||
      oldDelegate.density != density;
}
