import 'dart:ui' as ui;

import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/material.dart';

abstract base class BaseDanmakuPainter extends CustomPainter {
  final int length;
  final List<DanmakuItem> danmakuItems;
  final double fontSize;
  final int fontWeight;
  final double strokeWidth;
  final double devicePixelRatio;
  final bool running;
  final int batchThreshold;
  final int tick;
  final double opacity;
  final String? fontFamily;
  final List<String> fontFamilyFallback;
  final List<ui.Shadow> shadows;
  final Color strokeColor;
  final StrokeJoin strokeJoin;
  final StrokeCap strokeCap;

  static final Paint _paint = Paint()..filterQuality = FilterQuality.low;

  const BaseDanmakuPainter({
    required this.length,
    required this.danmakuItems,
    required this.fontSize,
    required this.fontWeight,
    required this.strokeWidth,
    required this.devicePixelRatio,
    required this.running,
    required this.tick,
    this.opacity = 1.0,
    this.fontFamily,
    this.fontFamilyFallback = const [],
    this.shadows = const [],
    this.strokeColor = Colors.black,
    this.strokeJoin = StrokeJoin.round,
    this.strokeCap = StrokeCap.round,
    this.batchThreshold = 10, // 默认值为10，可以自行调整
  });

  static void paintImg(
    Canvas canvas,
    DanmakuItem item,
    double dx,
    double dy,
    double devicePixelRatio, {
    double opacity = 1.0,
  }) {
    final img = item.image!;
    final alignedY = (dy * devicePixelRatio).roundToDouble() / devicePixelRatio;
    // Only the alpha channel of Paint.color applies to drawImage; this keeps
    // the whole layer at its configured opacity without an expensive
    // full-screen Opacity/saveLayer pass per frame.
    _paint.color = Color.fromRGBO(0, 0, 0, opacity.clamp(0.0, 1.0));
    if (devicePixelRatio == 1.0) {
      canvas.drawImage(img, Offset(dx, alignedY), _paint);
    } else {
      final src =
          Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble());
      final dst = Rect.fromLTWH(dx, alignedY, item.width, item.height);
      canvas.drawImageRect(img, src, dst, _paint);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    DanmakuItem? suspend;
    for (var i in danmakuItems) {
      if (i.expired) continue;

      if (i.suspend) {
        suspend = i;
        continue;
      }

      paintDanmaku(canvas, size, i);
    }

    if (suspend case final suspend?) {
      paintDanmaku(canvas, size, suspend);
    }
  }

  void paintDanmaku(Canvas canvas, Size size, DanmakuItem item);

  @override
  bool shouldRepaint(covariant BaseDanmakuPainter oldDelegate) {
    return (running && length != 0) ||
        oldDelegate.length != length ||
        oldDelegate.fontSize != fontSize ||
        oldDelegate.fontWeight != fontWeight ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.devicePixelRatio != devicePixelRatio ||
        oldDelegate.fontFamily != fontFamily ||
        oldDelegate.strokeColor != strokeColor ||
        oldDelegate.strokeJoin != strokeJoin ||
        oldDelegate.strokeCap != strokeCap ||
        oldDelegate.opacity != opacity;
  }
}
