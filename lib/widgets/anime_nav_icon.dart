import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Minimal clapperboard icon used by the sidebar "看番" entry.
///
/// Hover lifts the top board and selecting plays a short clap sequence. Both
/// animations are idle (zero frame work) when the pointer is away and the
/// controller is not running.
class AnimeNavIcon extends StatefulWidget {
  const AnimeNavIcon({
    super.key,
    required this.isSelected,
    required this.isHovered,
    required this.color,
    this.size = 22,
  });

  final bool isSelected;
  final bool isHovered;
  final Color color;
  final double size;

  @override
  State<AnimeNavIcon> createState() => _AnimeNavIconState();
}

class _AnimeNavIconState extends State<AnimeNavIcon>
    with TickerProviderStateMixin {
  late final AnimationController _hoverController;
  late final AnimationController _clapController;

  late final Animation<double> _clapAngle;
  late final Animation<double> _bodySquash;
  late final Animation<double> _playPulse;

  @override
  void initState() {
    super.initState();
    _hoverController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 170),
      reverseDuration: const Duration(milliseconds: 150),
      value: widget.isHovered ? 1.0 : 0.0,
    );
    _clapController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
    );
    _clapAngle = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(
          begin: 0.0,
          end: -18.0 * math.pi / 180.0,
        ).chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 30,
      ),
      TweenSequenceItem(
        tween: Tween(
          begin: -18.0 * math.pi / 180.0,
          end: 0.0,
        ).chain(CurveTween(curve: Curves.easeInCubic)),
        weight: 35,
      ),
      TweenSequenceItem(tween: ConstantTween(0.0), weight: 35),
    ]).animate(_clapController);
    _bodySquash = TweenSequence<double>([
      TweenSequenceItem(tween: ConstantTween(1.0), weight: 60),
      TweenSequenceItem(
        tween: Tween(
          begin: 1.0,
          end: 0.94,
        ).chain(CurveTween(curve: Curves.easeOut)),
        weight: 16,
      ),
      TweenSequenceItem(
        tween: Tween(
          begin: 0.94,
          end: 1.0,
        ).chain(CurveTween(curve: Curves.easeOutBack)),
        weight: 24,
      ),
    ]).animate(_clapController);
    _playPulse = TweenSequence<double>([
      TweenSequenceItem(tween: ConstantTween(1.0), weight: 62),
      TweenSequenceItem(
        tween: Tween(
          begin: 1.0,
          end: 1.14,
        ).chain(CurveTween(curve: Curves.easeOut)),
        weight: 16,
      ),
      TweenSequenceItem(
        tween: Tween(
          begin: 1.14,
          end: 1.0,
        ).chain(CurveTween(curve: Curves.easeOut)),
        weight: 22,
      ),
    ]).animate(_clapController);
  }

  @override
  void didUpdateWidget(covariant AnimeNavIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isHovered != oldWidget.isHovered) {
      if (widget.isHovered) {
        _hoverController.forward();
      } else {
        _hoverController.reverse();
      }
    }
    if (widget.isSelected && !oldWidget.isSelected) {
      _clapController.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _hoverController.dispose();
    _clapController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: Listenable.merge([_hoverController, _clapController]),
        builder: (context, _) {
          final hoverAngle =
              Curves.easeOutCubic.transform(_hoverController.value) *
              (-11.0 * math.pi / 180.0);
          final angle = _clapController.isAnimating
              ? _clapAngle.value
              : hoverAngle;
          final squash = _clapController.isAnimating ? _bodySquash.value : 1.0;
          final pulse = _clapController.isAnimating ? _playPulse.value : 1.0;
          return SizedBox(
            width: widget.size,
            height: widget.size,
            child: CustomPaint(
              painter: _AnimeClapperPainter(
                color: widget.color,
                isSelected: widget.isSelected,
                clapAngle: angle,
                bodySquash: squash,
                playPulse: pulse,
              ),
            ),
          );
        },
      ),
    );
  }
}

class _AnimeClapperPainter extends CustomPainter {
  _AnimeClapperPainter({
    required this.color,
    required this.isSelected,
    required this.clapAngle,
    required this.bodySquash,
    required this.playPulse,
  });

  final Color color;
  final bool isSelected;
  final double clapAngle;
  final double bodySquash;
  final double playPulse;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    canvas.save();
    // Squash around the body base so the visual centre stays put.
    canvas.translate(12.0 * s, 19.5 * s);
    canvas.scale(1.0 / math.sqrt(bodySquash), bodySquash);
    canvas.translate(-12.0 * s, -19.5 * s);

    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = (isSelected ? 1.9 : 1.75) * s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final bodyPath = Path()
      ..moveTo(3.5 * s, 9.6 * s)
      ..lineTo(20.5 * s, 9.6 * s)
      ..lineTo(20.5 * s, 16.8 * s)
      ..quadraticBezierTo(20.5 * s, 19.6 * s, 17.7 * s, 19.6 * s)
      ..lineTo(6.3 * s, 19.6 * s)
      ..quadraticBezierTo(3.5 * s, 19.6 * s, 3.5 * s, 16.8 * s)
      ..close();

    if (isSelected) {
      canvas.drawPath(
        bodyPath,
        Paint()
          ..color = color.withValues(alpha: 0.14)
          ..style = PaintingStyle.fill,
      );
    }
    canvas.drawPath(bodyPath, strokePaint);

    canvas.save();
    canvas.translate(12.2 * s, 14.6 * s);
    canvas.scale(playPulse);
    final playPath = Path()
      ..moveTo(-1.7 * s, -2.0 * s)
      ..lineTo(2.1 * s, 0.0)
      ..lineTo(-1.7 * s, 2.0 * s)
      ..close();
    canvas.drawPath(
      playPath,
      Paint()
        ..color = color
        ..style = isSelected ? PaintingStyle.fill : PaintingStyle.stroke
        ..strokeWidth = 1.5 * s
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.restore();

    canvas.save();
    canvas.translate(3.5 * s, 9.6 * s);
    canvas.rotate(clapAngle);
    canvas.translate(-3.5 * s, -9.6 * s);

    final topArch = Path()
      ..moveTo(3.5 * s, 9.6 * s)
      ..lineTo(3.5 * s, 7.1 * s)
      ..quadraticBezierTo(3.5 * s, 4.8 * s, 5.8 * s, 4.8 * s)
      ..lineTo(18.2 * s, 4.8 * s)
      ..quadraticBezierTo(20.5 * s, 4.8 * s, 20.5 * s, 7.1 * s)
      ..lineTo(20.5 * s, 9.6 * s);

    if (isSelected) {
      final topFill = Path.from(topArch)..close();
      canvas.drawPath(
        topFill,
        Paint()
          ..color = color.withValues(alpha: 0.18)
          ..style = PaintingStyle.fill,
      );
    }
    canvas.drawPath(topArch, strokePaint);

    final openProgress = (clapAngle.abs() / (10.0 * math.pi / 180.0)).clamp(
      0.0,
      1.0,
    );
    if (openProgress > 0.02) {
      canvas.drawLine(
        Offset(3.5 * s, 9.6 * s),
        Offset(20.5 * s, 9.6 * s),
        Paint()
          ..color = color.withValues(alpha: openProgress)
          ..style = PaintingStyle.stroke
          ..strokeWidth = (isSelected ? 1.85 : 1.7) * s
          ..strokeCap = StrokeCap.round,
      );
    }

    canvas.drawLine(
      Offset(9.3 * s, 4.8 * s),
      Offset(7.6 * s, 9.6 * s),
      strokePaint,
    );
    canvas.drawLine(
      Offset(15.0 * s, 4.8 * s),
      Offset(13.3 * s, 9.6 * s),
      strokePaint,
    );

    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _AnimeClapperPainter old) {
    return old.color != color ||
        old.isSelected != isSelected ||
        old.clapAngle != clapAngle ||
        old.bodySquash != bodySquash ||
        old.playPulse != playPulse;
  }
}
