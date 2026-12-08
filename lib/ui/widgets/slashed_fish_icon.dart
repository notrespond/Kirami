import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Custom single-line geometric icon depicting an open-tail fish with an
/// animated 45-degree transparent-cutout slash, used across Kirami's "净评"
/// AI filter UI.
class SlashedFishIcon extends StatefulWidget {
  const SlashedFishIcon({
    super.key,
    this.size = 17,
    required this.color,
    this.slashed = true,
  });

  final double size;
  final Color color;
  final bool slashed;

  @override
  State<SlashedFishIcon> createState() => _SlashedFishIconState();
}

class _SlashedFishIconState extends State<SlashedFishIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _slashAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      value: widget.slashed ? 1.0 : 0.0,
      duration: const Duration(milliseconds: 260),
      reverseDuration: const Duration(milliseconds: 180),
    );
    _slashAnimation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
  }

  @override
  void didUpdateWidget(covariant SlashedFishIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.slashed != oldWidget.slashed) {
      if (widget.slashed) {
        _controller.forward();
      } else {
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    _slashAnimation.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _slashAnimation,
      builder: (context, _) {
        return SizedBox.square(
          dimension: widget.size,
          child: CustomPaint(
            painter: _SlashedFishPainter(
              color: widget.color,
              dimension: widget.size,
              slashProgress: _slashAnimation.value,
            ),
          ),
        );
      },
    );
  }
}

class _SlashedFishPainter extends CustomPainter {
  const _SlashedFishPainter({
    required this.color,
    required this.dimension,
    required this.slashProgress,
  });

  final Color color;
  final double dimension;
  final double slashProgress;

  @override
  void paint(Canvas canvas, Size size) {
    final progress = slashProgress.clamp(0.0, 1.0);
    final hasSlash = progress > 0.001;
    if (hasSlash) {
      canvas.saveLayer(Offset.zero & size, Paint());
    } else {
      canvas.save();
    }
    final s = math.min(size.width, size.height) / 18.0;
    canvas.translate(size.width / 2, size.height / 2);

    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5 * s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    final upperBody = Path()
      ..moveTo(-7.0 * s, 0)
      ..cubicTo(-4.0 * s, -5.4 * s, 1.4 * s, -4.0 * s, 4.0 * s, 0);
    final lowerBody = Path()
      ..moveTo(-7.0 * s, 0)
      ..cubicTo(-4.0 * s, 5.4 * s, 1.4 * s, 4.0 * s, 4.0 * s, 0);

    canvas.drawPath(upperBody, strokePaint);
    canvas.drawPath(lowerBody, strokePaint);
    canvas.drawLine(
      Offset(4.0 * s, 0),
      Offset(7.4 * s, -3.3 * s),
      strokePaint,
    );
    canvas.drawLine(
      Offset(4.0 * s, 0),
      Offset(7.4 * s, 3.3 * s),
      strokePaint,
    );

    final fillPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    canvas.drawCircle(Offset(-3.5 * s, -0.7 * s), 0.9 * s, fillPaint);

    if (hasSlash) {
      final slashStart = Offset(-6.8 * s, -6.4 * s);
      final slashEnd = Offset.lerp(
        slashStart,
        Offset(6.8 * s, 6.4 * s),
        progress,
      )!;
      final tipScale = (progress / 0.12).clamp(0.0, 1.0);

      final clearHaloPaint = Paint()
        ..blendMode = BlendMode.clear
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5 * s * tipScale
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true;
      canvas.drawLine(slashStart, slashEnd, clearHaloPaint);

      final slashPaint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.55 * s * tipScale
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true;
      canvas.drawLine(slashStart, slashEnd, slashPaint);
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SlashedFishPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.dimension != dimension ||
      oldDelegate.slashProgress != slashProgress;
}
