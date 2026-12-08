import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

/// Pure vector play (triangle) <-> pause (dual bars) morphing icon using
/// M3E two-half 4-vertex polygon interpolation with optical center compensation.
///
/// `progress = 0.0` renders play ▶; `progress = 1.0` renders pause ❚❚.
class MorphingPlayPauseIcon extends StatelessWidget {
  const MorphingPlayPauseIcon({
    super.key,
    required this.progress,
    this.size = 22,
    this.color = Colors.white,
  });

  final double progress;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(
          painter: _MorphingPlayPausePainter(
            progress: progress,
            color: color,
          ),
        ),
      ),
    );
  }
}

class _MorphingPlayPausePainter extends CustomPainter {
  const _MorphingPlayPausePainter({
    required this.progress,
    required this.color,
  });

  final double progress;
  final Color color;

  static const _leftPlay = <Offset>[
    Offset(0.20, 0.14),
    Offset(0.52, 0.32),
    Offset(0.52, 0.68),
    Offset(0.20, 0.86),
  ];
  static const _leftPause = <Offset>[
    Offset(0.22, 0.16),
    Offset(0.42, 0.16),
    Offset(0.42, 0.84),
    Offset(0.22, 0.84),
  ];

  // Slight 0.01 overlap on the left edge at t = 0 avoids a 1px AA seam.
  static const _rightPlay = <Offset>[
    Offset(0.51, 0.315),
    Offset(0.86, 0.50),
    Offset(0.86, 0.50),
    Offset(0.51, 0.685),
  ];
  static const _rightPause = <Offset>[
    Offset(0.58, 0.16),
    Offset(0.78, 0.16),
    Offset(0.78, 0.84),
    Offset(0.58, 0.84),
  ];

  Path _buildQuadPath(List<Offset> from, List<Offset> to, double t, Size size) {
    final path = Path();
    for (var i = 0; i < 4; i++) {
      final nx = lerpDouble(from[i].dx, to[i].dx, t)!;
      final ny = lerpDouble(from[i].dy, to[i].dy, t)!;
      final px = nx * size.width;
      final py = ny * size.height;
      if (i == 0) {
        path.moveTo(px, py);
      } else {
        path.lineTo(px, py);
      }
    }
    path.close();
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress.clamp(0.0, 1.0);
    canvas.save();
    canvas.translate(size.width * 0.055 * (1.0 - t), 0);

    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final roundStroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = (size.width * 0.06).clamp(1.0, 2.2)
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;

    final leftPath = _buildQuadPath(_leftPlay, _leftPause, t, size);
    final rightPath = _buildQuadPath(_rightPlay, _rightPause, t, size);

    canvas.drawPath(leftPath, fill);
    canvas.drawPath(leftPath, roundStroke);
    canvas.drawPath(rightPath, fill);
    canvas.drawPath(rightPath, roundStroke);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _MorphingPlayPausePainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}
