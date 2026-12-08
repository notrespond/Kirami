import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';

import '../../../ui/widgets/kirami_wordmark.dart' show deriveKiramiAccentDeep;

const _colorTransition = Duration(milliseconds: 220);
const _writeDuration = Duration(milliseconds: 1350);
const _writeSpan = 0.78;
const _strokeOverlap = 0.15;
const _dotStart = 0.72;
const _dotEnd = 0.88;
const _starStart = 0.80;

/// 「Kirami」关于页手写逐笔动画。
///
/// 200×56 逻辑坐标系；先逐笔书写 `kira`/`mi`，随后双点弹入、双星芒绽放。
/// 播放一次后控制器停止；点击字标或星芒可重播。颜色跟随主题色并做
/// 220ms 过渡，外层独立 [RepaintBoundary]。
class KiramiHandwritingLogo extends StatefulWidget {
  const KiramiHandwritingLogo({
    super.key,
    this.height = 42.0,
    this.colorMain,
    this.colorAccent,
    this.colorAccentDeep,
  });

  static const double viewBoxWidth = 200.0;
  static const double viewBoxHeight = 56.0;

  final double height;
  final Color? colorMain;
  final Color? colorAccent;
  final Color? colorAccentDeep;

  @override
  State<KiramiHandwritingLogo> createState() => _KiramiHandwritingLogoState();
}

class _KiramiHandwritingLogoState extends State<KiramiHandwritingLogo>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _writeDuration,
  );
  bool _started = false;

  @override
  void initState() {
    super.initState();
    // Resolve every PathMetric before the first paint.
    assert(_KiramiHandwritingData.strokes.isNotEmpty);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _controller.forward(from: 0);
    });
  }

  void _replay() {
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
      return;
    }
    if (_controller.isAnimating) return;
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final main = widget.colorMain ?? scheme.onSurface;
    final accent = widget.colorAccent ?? scheme.primary;
    final accentDeep =
        widget.colorAccentDeep ?? deriveKiramiAccentDeep(accent, dark: dark);
    final scale = widget.height / KiramiHandwritingLogo.viewBoxHeight;
    return RepaintBoundary(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _replay,
          child: SizedBox(
            width: KiramiHandwritingLogo.viewBoxWidth * scale,
            height: widget.height,
            child: _animatedColors(main, accent, accentDeep),
          ),
        ),
      ),
    );
  }

  Widget _animatedColors(Color main, Color accent, Color accentDeep) {
    Widget paint(
      Color? animatedMain,
      Color? animatedAccent,
      Color? animatedDeep,
    ) {
      return CustomPaint(
        key: const Key('kirami-handwriting'),
        painter: _KiramiHandwritingPainter(
          repaint: _controller,
          animation: _controller,
          main: animatedMain ?? main,
          accent: animatedAccent ?? accent,
          accentDeep: animatedDeep ?? accentDeep,
        ),
      );
    }

    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: main),
      duration: _colorTransition,
      curve: Curves.easeOut,
      builder: (context, animatedMain, _) => TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: accent),
        duration: _colorTransition,
        curve: Curves.easeOut,
        builder: (context, animatedAccent, _) => TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: accentDeep),
          duration: _colorTransition,
          curve: Curves.easeOut,
          builder: (context, animatedDeep, _) =>
              paint(animatedMain, animatedAccent, animatedDeep),
        ),
      ),
    );
  }
}

class _HandwritingStroke {
  const _HandwritingStroke({
    required this.path,
    required this.metric,
    required this.length,
    required this.start,
    required this.end,
  });

  final Path path;
  final PathMetric metric;
  final double length;
  final double start;
  final double end;
}

abstract final class _KiramiHandwritingData {
  static final List<_HandwritingStroke> strokes = _build();

  static final List<Path> _paths = [
    // K stem.
    Path()
      ..moveTo(20.0, 10.0)
      ..cubicTo(17.5, 22.0, 15.5, 34.0, 13.5, 46.5),
    // K right arm and folded leg.
    Path()
      ..moveTo(36.5, 11.5)
      ..cubicTo(30.0, 18.5, 23.0, 24.5, 16.8, 29.0)
      ..cubicTo(22.0, 31.8, 27.5, 38.5, 32.5, 44.5)
      ..cubicTo(35.0, 47.2, 38.5, 47.2, 41.2, 44.8),
    // i stem.
    Path()
      ..moveTo(48.5, 23.5)
      ..cubicTo(47.2, 30.5, 46.2, 37.5, 46.0, 42.0)
      ..cubicTo(45.9, 45.5, 48.5, 46.8, 52.0, 44.2),
    // r stem.
    Path()
      ..moveTo(60.5, 23.5)
      ..cubicTo(59.5, 31.0, 58.2, 38.5, 57.5, 45.5),
    // r shoulder.
    Path()
      ..moveTo(59.5, 31.0)
      ..cubicTo(61.5, 24.5, 65.8, 21.8, 70.5, 22.8)
      ..cubicTo(72.2, 23.2, 73.2, 24.2, 73.8, 25.4),
    // a bowl.
    Path()
      ..moveTo(95.8, 25.8)
      ..cubicTo(93.2, 21.8, 87.8, 21.0, 83.2, 23.8)
      ..cubicTo(78.2, 26.8, 76.2, 33.8, 78.0, 39.8)
      ..cubicTo(79.8, 45.2, 85.8, 46.8, 90.8, 43.2)
      ..cubicTo(93.8, 41.0, 95.5, 36.8, 96.5, 31.5),
    // a stem.
    Path()
      ..moveTo(97.5, 23.2)
      ..cubicTo(96.2, 30.5, 95.2, 37.5, 95.2, 42.0)
      ..cubicTo(95.2, 45.5, 97.8, 46.8, 101.2, 44.2),
    // m left stem.
    Path()
      ..moveTo(110.0, 23.5)
      ..cubicTo(109.0, 31.0, 107.8, 38.5, 107.0, 45.5),
    // m first arch.
    Path()
      ..moveTo(108.8, 30.8)
      ..cubicTo(110.8, 24.0, 115.2, 21.8, 119.2, 22.8)
      ..cubicTo(122.8, 23.8, 124.0, 27.2, 123.2, 33.5)
      ..lineTo(121.6, 45.5),
    // m second arch.
    Path()
      ..moveTo(122.8, 30.8)
      ..cubicTo(124.8, 24.0, 129.2, 21.8, 133.2, 22.8)
      ..cubicTo(136.8, 23.8, 138.0, 27.2, 137.2, 33.5)
      ..lineTo(136.0, 42.0)
      ..cubicTo(135.7, 45.2, 138.0, 46.8, 141.5, 44.4),
    // i tail.
    Path()
      ..moveTo(150.5, 23.5)
      ..cubicTo(149.2, 30.5, 148.2, 37.5, 148.0, 42.0)
      ..cubicTo(147.9, 45.6, 151.0, 47.0, 155.8, 43.6),
  ];

  static List<_HandwritingStroke> _build() {
    final measured = <({Path path, PathMetric metric, double length})>[];
    final weights = <double>[];
    for (final path in _paths) {
      final metric = path.computeMetrics().first;
      measured.add((path: path, metric: metric, length: metric.length));
      weights.add(math.max(metric.length, 8.0));
    }
    final total = weights.fold<double>(0, (sum, weight) => sum + weight);
    final span = total - _strokeOverlap * (total - weights.last);
    final scale = _writeSpan / span;
    var cursor = 0.0;
    final result = <_HandwritingStroke>[];
    for (var index = 0; index < measured.length; index++) {
      final entry = measured[index];
      final duration = weights[index] * scale;
      result.add(
        _HandwritingStroke(
          path: entry.path,
          metric: entry.metric,
          length: entry.length,
          start: cursor,
          end: cursor + duration,
        ),
      );
      cursor += duration * (1 - _strokeOverlap);
    }
    return List.unmodifiable(result);
  }
}

class _KiramiHandwritingPainter extends CustomPainter {
  _KiramiHandwritingPainter({
    required Listenable repaint,
    required this.animation,
    required this.main,
    required this.accent,
    required this.accentDeep,
  }) : super(repaint: repaint);

  final Animation<double> animation;
  final Color main;
  final Color accent;
  final Color accentDeep;

  static final Path _mainStar = _starPath(8.5);
  static final Path _smallStar = _starPath(3.2);

  static Path _starPath(double radius) => Path()
    ..moveTo(0, -radius)
    ..quadraticBezierTo(0, 0, radius, 0)
    ..quadraticBezierTo(0, 0, 0, radius)
    ..quadraticBezierTo(0, 0, -radius, 0)
    ..quadraticBezierTo(0, 0, 0, -radius)
    ..close();

  late final Paint _strokePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3.2
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..isAntiAlias = true
    ..shader =
        LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [main, main, accent, accentDeep],
          stops: const [0, 0.38, 0.68, 1],
        ).createShader(
          const Rect.fromLTWH(
            0,
            0,
            KiramiHandwritingLogo.viewBoxWidth,
            KiramiHandwritingLogo.viewBoxHeight,
          ),
        );

  final Paint _fillPaint = Paint()
    ..style = PaintingStyle.fill
    ..isAntiAlias = true;

  @override
  void paint(Canvas canvas, Size size) {
    final unit = math.min(
      size.width / KiramiHandwritingLogo.viewBoxWidth,
      size.height / KiramiHandwritingLogo.viewBoxHeight,
    );
    if (unit <= 0) return;
    canvas.save();
    canvas.translate(
      (size.width - KiramiHandwritingLogo.viewBoxWidth * unit) / 2,
      (size.height - KiramiHandwritingLogo.viewBoxHeight * unit) / 2,
    );
    canvas.scale(unit);

    final progress = animation.value;
    _drawStrokes(canvas, progress);
    _drawDots(canvas, progress);
    _drawStars(canvas, progress);

    canvas.restore();
  }

  void _drawStrokes(Canvas canvas, double progress) {
    Offset? tip;
    for (final stroke in _KiramiHandwritingData.strokes) {
      if (progress < stroke.start) break;
      final local = ((progress - stroke.start) / (stroke.end - stroke.start))
          .clamp(0.0, 1.0);
      if (local <= 0) continue;
      final eased = Curves.easeInOutCubic.transform(local);
      canvas.drawPath(
        stroke.metric.extractPath(0, stroke.length * eased),
        _strokePaint,
      );
      if (local < 1) {
        final tangent = stroke.metric.getTangentForOffset(
          stroke.length * eased,
        );
        if (tangent != null) tip = tangent.position;
      }
    }
    if (tip != null) {
      _fillPaint.color = accent.withValues(alpha: 0.9);
      canvas.drawCircle(tip, 2.4, _fillPaint);
    }
  }

  void _drawDots(Canvas canvas, double progress) {
    _drawPop(
      canvas,
      const Offset(50.2, 14.8),
      2.3,
      accent,
      _dotStart,
      _dotEnd,
      progress,
    );
    _drawPop(
      canvas,
      const Offset(152.2, 14.8),
      2.3,
      accentDeep,
      _dotStart + 60 / _writeDuration.inMilliseconds,
      _dotEnd,
      progress,
    );
  }

  void _drawStars(Canvas canvas, double progress) {
    _drawStar(
      canvas,
      _mainStar,
      const Offset(176.0, 21.0),
      accent,
      _starStart,
      1.0,
      progress,
    );
    _drawStar(
      canvas,
      _smallStar,
      const Offset(189.0, 13.0),
      accentDeep.withValues(alpha: 0.85),
      _starStart + 50 / _writeDuration.inMilliseconds,
      1.0,
      progress,
    );
  }

  void _drawPop(
    Canvas canvas,
    Offset center,
    double radius,
    Color color,
    double start,
    double end,
    double progress,
  ) {
    if (progress <= start) return;
    final local = ((progress - start) / (end - start)).clamp(0.0, 1.0);
    final eased = Curves.easeOutBack.transform(local).clamp(0.0, 1.15);
    _fillPaint.color = color;
    canvas.drawCircle(center, radius * eased, _fillPaint);
  }

  void _drawStar(
    Canvas canvas,
    Path path,
    Offset center,
    Color color,
    double start,
    double end,
    double progress,
  ) {
    if (progress <= start) return;
    final local = ((progress - start) / (end - start)).clamp(0.0, 1.0);
    final eased = Curves.easeOutBack.transform(local);
    final scale = eased.clamp(0.0, 1.15);
    final angle = -35 * math.pi / 180 * (1 - eased.clamp(0.0, 1.0));
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle);
    canvas.scale(scale);
    _fillPaint.color = color;
    canvas.drawPath(path, _fillPaint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _KiramiHandwritingPainter oldDelegate) =>
      oldDelegate.main != main ||
      oldDelegate.accent != accent ||
      oldDelegate.accentDeep != accentDeep ||
      oldDelegate.animation != animation ||
      oldDelegate.animation.value != animation.value;
}
