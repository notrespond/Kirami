import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

const _hoverCurve = Cubic(0.22, 1.0, 0.36, 1.0);
const _dotTwoInterval = Interval(0.14, 1.0);
const _colorTransition = Duration(milliseconds: 220);

/// Derives the deeper accent from the live theme primary.
///
/// Dark mode raises saturation by 0.08 and lowers lightness by 0.04; light
/// mode lowers lightness by 0.08. Both axes are hard-clamped. Pure white /
/// near-grey primaries blend smoothly into a neutral high-contrast tone.
Color deriveKiramiAccentDeep(Color primary, {required bool dark}) {
  final hsl = HSLColor.fromColor(primary);
  final saturation = (hsl.saturation + (dark ? 0.08 : 0.0)).clamp(0.0, 1.0);
  final lightness = (hsl.lightness + (dark ? -0.04 : -0.08)).clamp(0.0, 1.0);
  final derived = hsl
      .withSaturation(saturation)
      .withLightness(lightness)
      .toColor();
  const lowSaturation = 0.08;
  if (hsl.saturation >= lowSaturation) return derived;
  final neutral = dark ? const Color(0xFFC9C9D1) : const Color(0xFF5E5E66);
  final blend = (hsl.saturation / lowSaturation).clamp(0.0, 1.0);
  return Color.lerp(neutral, derived, Curves.easeOut.transform(blend))!;
}

/// 「Kirami」单线流体字标。
///
/// 原始 `viewBox = 164 × 48`，默认高度 24 逻辑像素（宽度约 82px）。字形
/// 全部为圆头描边 / 实心圆点，不依赖字体或位图；默认跟随主题色并做
/// 220ms 平滑过渡。悬停只驱动双 `i` 圆点，静止后 Ticker 停止。
class KiramiWordmark extends StatefulWidget {
  const KiramiWordmark({
    super.key,
    this.height = 24.0,
    this.colorMain,
    this.colorAccent,
    this.colorAccentDeep,
  });

  static const double viewBoxWidth = 164.0;
  static const double viewBoxHeight = 48.0;

  final double height;
  final Color? colorMain;
  final Color? colorAccent;
  final Color? colorAccentDeep;

  @override
  State<KiramiWordmark> createState() => _KiramiWordmarkState();
}

class _KiramiWordmarkState extends State<KiramiWordmark>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onEnter(PointerEnterEvent event) => _controller.forward();

  void _onExit(PointerExitEvent event) => _controller.reverse();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final main = widget.colorMain ?? scheme.onSurface;
    final accent = widget.colorAccent ?? scheme.primary;
    final accentDeep =
        widget.colorAccentDeep ?? deriveKiramiAccentDeep(accent, dark: dark);
    final scale = widget.height / KiramiWordmark.viewBoxHeight;
    return RepaintBoundary(
      child: MouseRegion(
        onEnter: _onEnter,
        onExit: _onExit,
        child: SizedBox(
          width: KiramiWordmark.viewBoxWidth * scale,
          height: widget.height,
          child: _animatedColors(main, accent, accentDeep),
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
        painter: _KiramiWordmarkPainter(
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

class _KiramiWordmarkPainter extends CustomPainter {
  _KiramiWordmarkPainter({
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

  static final Path _kStem = Path()
    ..moveTo(11, 8.5)
    ..lineTo(11, 38.5);

  static final Path _kArm = Path()
    ..moveTo(26.2, 19.5)
    ..quadraticBezierTo(19.0, 25.5, 12.2, 29.0);

  static final Path _kLeg = Path()
    ..moveTo(16.5, 26.6)
    ..lineTo(24.8, 36.6)
    ..cubicTo(26.2, 38.3, 27.8, 39.0, 29.8, 38.2);

  static final Path _i1 = Path()
    ..moveTo(38.5, 20.5)
    ..lineTo(38.5, 34.5)
    ..cubicTo(38.5, 37.8, 40.8, 39.2, 43.4, 38.3);

  static final Path _rStem = Path()
    ..moveTo(52.5, 20.0)
    ..lineTo(52.5, 38.5);

  static final Path _rShoulder = Path()
    ..moveTo(52.5, 27.5)
    ..cubicTo(52.5, 21.8, 56.2, 19.0, 61.2, 19.0)
    ..cubicTo(62.8, 19.0, 64.0, 19.4, 64.8, 20.0);

  static final Path _aBowl = Path()
    ..moveTo(89.7, 28.5)
    ..cubicTo(89.7, 22.0, 85.5, 19.0, 80.5, 19.0)
    ..cubicTo(75.1, 19.0, 71.5, 23.0, 71.5, 29.0)
    ..cubicTo(71.5, 35.0, 75.1, 39.0, 80.5, 39.0)
    ..cubicTo(85.5, 39.0, 89.7, 36.0, 89.7, 29.5);

  static final Path _aStem = Path()
    ..moveTo(89.7, 20.0)
    ..lineTo(89.7, 34.5)
    ..cubicTo(89.7, 37.8, 92.0, 39.2, 94.6, 38.3);

  static final Path _mLeft = Path()
    ..moveTo(104.5, 20.0)
    ..lineTo(104.5, 38.5);

  static final Path _mArch1 = Path()
    ..moveTo(104.5, 27.2)
    ..cubicTo(104.5, 21.5, 107.8, 19.0, 112.0, 19.0)
    ..cubicTo(116.2, 19.0, 119.2, 21.8, 119.2, 27.2)
    ..lineTo(119.2, 38.5);

  static final Path _mArch2 = Path()
    ..moveTo(119.2, 27.2)
    ..cubicTo(119.2, 21.5, 122.5, 19.0, 126.7, 19.0)
    ..cubicTo(130.9, 19.0, 133.9, 21.8, 133.9, 27.2)
    ..lineTo(133.9, 34.5)
    ..cubicTo(133.9, 37.8, 136.2, 39.2, 138.8, 38.3);

  static final Path _i2 = Path()
    ..moveTo(146.5, 20.5)
    ..lineTo(146.5, 34.5)
    ..cubicTo(146.5, 37.8, 149.2, 39.4, 153.2, 37.8);

  static final RRect _dotOne = RRect.fromLTRBR(
    36.3,
    9.6,
    40.7,
    15.2,
    const Radius.circular(2.2),
  );

  static final RRect _dotTwo = RRect.fromLTRBR(
    144.3,
    9.6,
    148.7,
    15.2,
    const Radius.circular(2.2),
  );

  final Paint _strokePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 4.0
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..isAntiAlias = true;

  final Paint _fillPaint = Paint()
    ..style = PaintingStyle.fill
    ..isAntiAlias = true;

  double get _dotOneProgress => _hoverCurve.transform(animation.value);

  double get _dotTwoProgress =>
      _hoverCurve.transform(_dotTwoInterval.transform(animation.value));

  void _drawDot(
    Canvas canvas,
    RRect dot,
    Color color,
    double lift,
    double scale,
    double progress,
  ) {
    final center = dot.center;
    final dy = lift * progress;
    final dotScale = 1.0 + (scale - 1.0) * progress;
    canvas.save();
    canvas.translate(center.dx, center.dy + dy);
    canvas.scale(dotScale);
    canvas.translate(-center.dx, -center.dy);
    _fillPaint.color = color;
    canvas.drawRRect(dot, _fillPaint);
    canvas.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.height / KiramiWordmark.viewBoxHeight;
    if (scale <= 0) return;
    canvas.save();
    canvas.scale(scale);

    _strokePaint.color = main;
    for (final path in [
      _kStem,
      _kArm,
      _kLeg,
      _i1,
      _rStem,
      _rShoulder,
      _aBowl,
      _aStem,
    ]) {
      canvas.drawPath(path, _strokePaint);
    }

    _strokePaint.color = accent;
    for (final path in [_mLeft, _mArch1, _mArch2, _i2]) {
      canvas.drawPath(path, _strokePaint);
    }

    _drawDot(canvas, _dotOne, accent, -2.2, 1.08, _dotOneProgress);
    _drawDot(canvas, _dotTwo, accentDeep, -2.6, 1.10, _dotTwoProgress);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _KiramiWordmarkPainter oldDelegate) =>
      oldDelegate.main != main ||
      oldDelegate.accent != accent ||
      oldDelegate.accentDeep != accentDeep ||
      oldDelegate.animation != animation ||
      oldDelegate.animation.value != animation.value;
}
