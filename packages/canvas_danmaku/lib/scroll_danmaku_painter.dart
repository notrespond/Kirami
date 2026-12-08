import 'dart:ui' as ui;

import 'package:canvas_danmaku/base_danmaku_painter.dart';
import 'package:canvas_danmaku/models/danmaku_item.dart';
import 'package:flutter/material.dart';

final class ScrollDanmakuPainter extends BaseDanmakuPainter {
  final double durationInMilliseconds;

  late final Paint selfSendPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = strokeWidth
    ..color = Colors.green;

  ScrollDanmakuPainter({
    required super.length,
    required super.danmakuItems,
    required this.durationInMilliseconds,
    required super.fontSize,
    required super.fontWeight,
    required super.strokeWidth,
    required super.devicePixelRatio,
    required super.running,
    required super.tick,
    super.opacity,
    super.fontFamily,
    super.fontFamilyFallback,
    super.shadows,
    super.strokeColor,
    super.strokeJoin,
    super.strokeCap,
    super.batchThreshold,
  });

  @override
  void paintDanmaku(ui.Canvas canvas, ui.Size size, DanmakuItem item) {
    item.drawParagraphIfNeeded(
      fontSize,
      fontWeight,
      strokeWidth,
      devicePixelRatio,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
      shadows: shadows,
      strokeColor: strokeColor,
      strokeJoin: strokeJoin,
      strokeCap: strokeCap,
    );
    if (!item.suspend) {
      final startPosition = size.width;
      final endPosition = -item.width;
      final distance = startPosition - endPosition;
      final previousTick = item.drawTick;
      // Advance by the elapsed wall time, but cap a stalled frame at 50ms so
      // one janky frame cannot teleport the whole layer across the screen.
      if (previousTick != null && durationInMilliseconds > 0) {
        final elapsed = (tick - previousTick).clamp(0, 50);
        item.xPosition -= elapsed / durationInMilliseconds * distance;
      }

      if (item.xPosition < endPosition || item.xPosition > startPosition) {
        item.expired = true;
        return;
      }
    }

    BaseDanmakuPainter.paintImg(
      canvas,
      item,
      item.xPosition,
      item.yPosition,
      devicePixelRatio,
      opacity: opacity,
    );

    item.drawTick = tick;
  }
}
