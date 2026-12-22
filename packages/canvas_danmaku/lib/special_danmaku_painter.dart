import 'dart:math' show min;
import 'dart:ui' as ui;

import 'package:canvas_danmaku/base_danmaku_painter.dart';
import 'package:canvas_danmaku/models/danmaku_content_item.dart';
import 'package:canvas_danmaku/models/danmaku_item.dart';
import 'package:canvas_danmaku/utils/utils.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

final class SpecialDanmakuPainter extends BaseDanmakuPainter {
  final ValueListenable<int>? tickMsListenable;

  SpecialDanmakuPainter({
    super.repaint,
    required super.length,
    required super.danmakuItems,
    required super.fontSize,
    required super.fontWeight,
    required super.strokeWidth,
    required super.devicePixelRatio,
    required super.running,
    required super.tick,
    this.tickMsListenable,
    super.opacity,
    super.fontFamily,
    super.fontFamilyFallback,
    super.shadows,
    super.strokeColor,
    super.strokeJoin,
    super.strokeCap,
    super.safeBottomY,
    super.batchThreshold,
  });

  static final _paint = Paint()..filterQuality = FilterQuality.low;

  @override
  void paintDanmaku(ui.Canvas canvas, ui.Size size, DanmakuItem item) {
    // The screen accumulates `elapsedMs += dt * rate` each tick so the same
    // item keeps its progress across playback-rate changes.
    final elapsed = item.elapsedMs;
    final content = item.content as SpecialDanmakuContentItem;
    if (elapsed >= 0 && elapsed < content.duration) {
      _paintSpecialDanmaku(canvas, item, content, size, elapsed);
    } else {
      item.expired = true;
    }
  }

  @pragma("vm:prefer-inline")
  void _paintSpecialDanmaku(Canvas canvas, DanmakuItem dm,
      SpecialDanmakuContentItem item, Size size, double elapsed) {
    // 透明度动画（叠加整层不透明度，避免外层 Opacity 离屏合成）
    final animatedAlpha = item.alphaTween == null
        ? item.color.a
        : item.alphaTween!.transform(elapsed / item.duration);
    final color = item.color.withValues(
      alpha: (animatedAlpha * opacity).clamp(0.0, 1.0),
    );

    // 位移动画
    double dx, dy;
    if (elapsed > item.translationStartDelay) {
      late final translateProgress = item.easingType.transform(min(1.0,
          (elapsed - item.translationStartDelay) / item.translationDuration));

      double getOffset(Tween<double> tween) => tween is ConstantTween
          ? tween.begin!
          : tween.transform(translateProgress);

      dx = getOffset(item.translateXTween) * size.width;
      dy = getOffset(item.translateYTween) * size.height;
    } else {
      dx = item.translateXTween.begin! * size.width;
      dy = item.translateYTween.begin! * size.height;
    }
    dx += item.rect.left;
    dy += item.rect.top;

    paintImg(
      canvas,
      dm.image ??= DmUtils.recordSpecialDanmakuImg(
        content: item,
        fontWeight: fontWeight,
        strokeWidth: strokeWidth,
        devicePixelRatio: devicePixelRatio,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
      ),
      dx,
      dy,
      _paint..color = color,
    );
  }

  void paintImg(
    ui.Canvas canvas,
    ui.Image image,
    double dx,
    double dy,
    Paint paint,
  ) {
    final alignedY = (dy * devicePixelRatio).roundToDouble() / devicePixelRatio;
    if (devicePixelRatio == 1.0) {
      canvas.drawImage(image, Offset(dx, alignedY), paint);
    } else {
      final src =
          Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
      final dst = Rect.fromLTWH(
        dx,
        alignedY,
        image.width / devicePixelRatio,
        image.height / devicePixelRatio,
      );
      canvas.drawImageRect(image, src, dst, paint);
    }
  }
}
