import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Minimal four-blade Bilibili windmill used for the Dynamic navigation item.
class BiliDynamicIcon extends StatelessWidget {
  final bool isSelected;
  final Color color;
  final double size;

  const BiliDynamicIcon({
    super.key,
    required this.isSelected,
    required this.color,
    this.size = 22.0,
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _BiliDynamicPainter(isSelected: isSelected, color: color),
    );
  }
}

class _BiliDynamicPainter extends CustomPainter {
  final bool isSelected;
  final Color color;

  _BiliDynamicPainter({required this.isSelected, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final r = size.width * 0.42;

    final paint = Paint()
      ..color = color
      ..isAntiAlias = true
      ..style = isSelected ? PaintingStyle.fill : PaintingStyle.stroke
      ..strokeWidth = 1.85
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    for (int i = 0; i < 4; i++) {
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(i * (math.pi / 2));

      final path = Path()
        ..moveTo(0, -r * 0.22)
        ..quadraticBezierTo(r * 0.15, -r * 0.95, r * 0.72, -r * 0.72)
        ..quadraticBezierTo(r * 0.95, -r * 0.15, r * 0.22, 0)
        ..close();

      canvas.drawPath(path, paint);
      canvas.restore();
    }

    if (!isSelected) {
      canvas.drawCircle(
        center,
        1.6,
        Paint()
          ..color = color
          ..isAntiAlias = true,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BiliDynamicPainter old) =>
      old.isSelected != isSelected || old.color != color;
}
