import 'package:flutter/material.dart';

/// A dependency-free vector mark for the anime source manager: three stacked
/// layers drawn in a 24×24 coordinate space and scaled to the requested size.
///
/// The icon is painted with paths rather than an image asset, so it stays sharp
/// at any HiDPI scale and can tint its top layer on hover.
class AnimeSourceVectorIcon extends StatelessWidget {
  const AnimeSourceVectorIcon({
    super.key,
    this.size = 15,
    this.color,
    this.accentFillColor,
  });

  final double size;

  /// Stroke color. Defaults to [ColorScheme.onSurface].
  final Color? color;

  /// Optional translucent fill for the top diamond.
  final Color? accentFillColor;

  @override
  Widget build(BuildContext context) {
    final resolved = color ?? Theme.of(context).colorScheme.onSurface;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _AnimeSourceVectorPainter(
          color: resolved,
          accentFillColor: accentFillColor,
        ),
      ),
    );
  }
}

class _AnimeSourceVectorPainter extends CustomPainter {
  const _AnimeSourceVectorPainter({required this.color, this.accentFillColor});

  final Color color;
  final Color? accentFillColor;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / 24;
    if (scale <= 0) return;

    final top = Path()
      ..moveTo(12 * scale, 3 * scale)
      ..lineTo(21 * scale, 7.8 * scale)
      ..lineTo(12 * scale, 12.6 * scale)
      ..lineTo(3 * scale, 7.8 * scale)
      ..close();
    final middle = Path()
      ..moveTo(3 * scale, 12.5 * scale)
      ..lineTo(12 * scale, 17.3 * scale)
      ..lineTo(21 * scale, 12.5 * scale);
    final bottom = Path()
      ..moveTo(3 * scale, 17.2 * scale)
      ..lineTo(12 * scale, 22 * scale)
      ..lineTo(21 * scale, 17.2 * scale);

    final fill = accentFillColor;
    if (fill != null && fill.a > 0) {
      canvas.drawPath(
        top,
        Paint()
          ..color = fill
          ..style = PaintingStyle.fill,
      );
    }
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8 * scale
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(top, stroke);
    canvas.drawPath(middle, stroke);
    canvas.drawPath(bottom, stroke);
  }

  @override
  bool shouldRepaint(_AnimeSourceVectorPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.accentFillColor != accentFillColor;
}
