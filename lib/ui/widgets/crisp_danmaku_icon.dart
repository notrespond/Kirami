import 'package:flutter/material.dart';

/// Small, low-density danmaku glyph for cover stats.
///
/// Material's outlined subtitle/sms icons collapse into noisy strokes around
/// 11-13px. This glyph keeps a single rounded screen outline plus two widely
/// spaced bars, centered on the canvas and snapped symmetrically to physical
/// half-pixels so it stays as crisp as the filled play triangle next to it on
/// Windows.
class CrispDanmakuIcon extends StatelessWidget {
  const CrispDanmakuIcon({
    super.key,
    this.size = 12,
    this.color = Colors.white,
  });

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _CrispDanmakuIconPainter(
          color: color,
          devicePixelRatio: dpr,
        ),
      ),
    );
  }
}

class _CrispDanmakuIconPainter extends CustomPainter {
  const _CrispDanmakuIconPainter({
    required this.color,
    required this.devicePixelRatio,
  });

  final Color color;
  final double devicePixelRatio;

  static const _strokeWidth = 1.4;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final dpr = devicePixelRatio > 0 ? devicePixelRatio : 1.0;
    final unit = size.shortestSide / 12.0;
    final center = Offset(size.width / 2, size.height / 2);
    final physicalWidth = size.width * dpr;
    final physicalHeight = size.height * dpr;

    // Returns a symmetric half-extent in logical pixels. The two mirrored
    // edges land on physical half-pixel centers whenever the physical canvas
    // size is integral (Windows 100% / 125% / 150% DPI all qualify for 12px).
    double symmetricHalfExtent(double physicalFull, double desiredLogical) {
      final desiredPhysical = desiredLogical * unit * dpr;
      final centerPhysical = physicalFull / 2;
      final left =
          ((centerPhysical - desiredPhysical) - 0.5).roundToDouble() + 0.5;
      final extent = centerPhysical - left;
      return (extent > 0.5 ? extent : 0.5) / dpr;
    }

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = _strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    final outerHalfW = symmetricHalfExtent(physicalWidth, 4.5);
    final outerHalfH = symmetricHalfExtent(physicalHeight, 4.5);
    final outline = Rect.fromLTRB(
      center.dx - outerHalfW,
      center.dy - outerHalfH,
      center.dx + outerHalfW,
      center.dy + outerHalfH,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(outline, Radius.circular(2.2 * unit)),
      stroke,
    );

    final bars = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = _strokeWidth
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;

    final barGap = symmetricHalfExtent(physicalHeight, 1.75);
    final yTop = center.dy - barGap;
    final yBottom = center.dy + barGap;
    final topHalf = symmetricHalfExtent(physicalWidth, 2.5);
    final bottomHalf = symmetricHalfExtent(physicalWidth, 1.5);
    canvas.drawLine(
      Offset(center.dx - topHalf, yTop),
      Offset(center.dx + topHalf, yTop),
      bars,
    );
    canvas.drawLine(
      Offset(center.dx - bottomHalf, yBottom),
      Offset(center.dx + bottomHalf, yBottom),
      bars,
    );
  }

  @override
  bool shouldRepaint(covariant _CrispDanmakuIconPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.devicePixelRatio != devicePixelRatio;
}
