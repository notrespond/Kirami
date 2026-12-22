import 'dart:ui' as ui;

import 'package:canvas_danmaku/base_danmaku_painter.dart';
import 'package:canvas_danmaku/models/danmaku_content_item.dart';
import 'package:canvas_danmaku/models/danmaku_item.dart';
import 'package:flutter/material.dart';

final class StaticDanmakuPainter extends CustomPainter {
  final int length;
  final List<DanmakuItem> danmakuItems;
  final double staticDurationInMilliseconds;
  final double fontSize;
  final int fontWeight;
  final double strokeWidth;
  final double devicePixelRatio;
  final int tick;
  final double opacity;
  final String? fontFamily;
  final List<String> fontFamilyFallback;
  final List<ui.Shadow> shadows;
  final Color strokeColor;
  final StrokeJoin strokeJoin;
  final StrokeCap strokeCap;
  final double safeBottomY;

  StaticDanmakuPainter({
    required this.length,
    required this.danmakuItems,
    required this.staticDurationInMilliseconds,
    required this.fontSize,
    required this.fontWeight,
    required this.strokeWidth,
    required this.devicePixelRatio,
    required this.tick,
    this.opacity = 1.0,
    this.fontFamily,
    this.fontFamilyFallback = const [],
    this.shadows = const [],
    this.strokeColor = Colors.black,
    this.strokeJoin = StrokeJoin.round,
    this.strokeCap = StrokeCap.round,
    this.safeBottomY = double.infinity,
  });

  double _visualBottomY(DanmakuItem item, Size size) {
    if (item.content.type == DanmakuItemType.bottom) {
      return size.height - item.yPosition;
    }
    return item.yPosition + item.height;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final guard = safeBottomY.isFinite && safeBottomY > 0;
    final safeClip = guard
        ? Rect.fromLTWH(0, 0, size.width, safeBottomY)
        : null;
    for (var item in danmakuItems) {
      if (guard && _visualBottomY(item, size) > safeBottomY + 0.5) continue;
      item
        ..drawTick ??= tick
        ..drawParagraphIfNeeded(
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
        )
        ..xPosition = (size.width - item.width) / 2;

      if (guard) {
        canvas
          ..save()
          ..clipRect(safeClip!);
        BaseDanmakuPainter.paintImg(
          canvas,
          item,
          item.xPosition,
          item.content.type == DanmakuItemType.bottom
              ? size.height - item.yPosition - item.height
              : item.yPosition,
          devicePixelRatio,
          opacity: opacity,
        );
        canvas.restore();
      } else {
        BaseDanmakuPainter.paintImg(
          canvas,
          item,
          item.xPosition,
          item.content.type == DanmakuItemType.bottom
              ? size.height - item.yPosition - item.height
              : item.yPosition,
          devicePixelRatio,
          opacity: opacity,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant StaticDanmakuPainter oldDelegate) =>
      oldDelegate.length != length ||
      oldDelegate.fontSize != fontSize ||
      oldDelegate.fontWeight != fontWeight ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.devicePixelRatio != devicePixelRatio ||
      oldDelegate.fontFamily != fontFamily ||
      oldDelegate.strokeColor != strokeColor ||
      oldDelegate.strokeJoin != strokeJoin ||
      oldDelegate.strokeCap != strokeCap ||
      oldDelegate.opacity != opacity ||
      oldDelegate.safeBottomY != safeBottomY;
}
