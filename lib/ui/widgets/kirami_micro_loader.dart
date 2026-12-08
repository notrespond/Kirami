import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Small M3E geometric loader used by the unified search status slots.
///
/// The controller only runs while [loading] is true; when the request finishes
/// it stops immediately instead of leaving a ticker running behind the page.
class KiramiMicroLoader extends StatefulWidget {
  const KiramiMicroLoader({
    super.key,
    this.size = 14,
    this.loading = true,
    this.color,
  });

  final double size;
  final bool loading;
  final Color? color;

  @override
  State<KiramiMicroLoader> createState() => _KiramiMicroLoaderState();
}

class _KiramiMicroLoaderState extends State<KiramiMicroLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void initState() {
    super.initState();
    if (widget.loading) _controller.repeat();
  }

  @override
  void didUpdateWidget(covariant KiramiMicroLoader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.loading == oldWidget.loading) return;
    if (widget.loading) {
      _controller.repeat();
    } else {
      _controller
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? Theme.of(context).colorScheme.primary;
    return RepaintBoundary(
      child: SizedBox.square(
        dimension: widget.size,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) => CustomPaint(
            painter: _MorphLoaderPainter(
              progress: _controller.value,
              color: color,
            ),
          ),
        ),
      ),
    );
  }
}

class _MorphLoaderPainter extends CustomPainter {
  const _MorphLoaderPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    final rect = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: side * 0.78,
      height: side * 0.78,
    );
    final wave = 0.5 + 0.5 * math.sin(progress * math.pi * 2);
    final radius = side * (0.14 + 0.28 * (1 - wave));
    final paint = Paint()..color = color;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(progress * math.pi / 2);
    canvas.translate(-size.width / 2, -size.height / 2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(radius)),
      paint,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _MorphLoaderPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}
