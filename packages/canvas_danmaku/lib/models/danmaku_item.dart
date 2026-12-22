import 'dart:ui' as ui;

import 'package:canvas_danmaku/models/danmaku_content_item.dart';
import 'package:canvas_danmaku/utils/utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// Defers `ui.Image.dispose()` until after one more frame has been submitted.
///
/// Clearing a screen or switching episodes must not destroy a texture while
/// the raster thread may still be sampling it from the frame currently being
/// drawn. Disposing two frames later is cheap and removes that race.
abstract final class DanmakuImageDisposer {
  static final _pending = <ui.Image>[];
  static bool _scheduled = false;
  static int _inFlightCount = 0;
  static int _totalEnqueued = 0;
  static int _totalDisposed = 0;

  static int get pendingCount => _pending.length;
  static int get inFlightCount => _inFlightCount;
  static int get totalEnqueued => _totalEnqueued;
  static int get totalDisposed => _totalDisposed;

  static void enqueue(ui.Image? image) {
    if (image == null) return;
    _pending.add(image);
    _totalEnqueued++;
    if (_scheduled) return;
    _scheduled = true;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      // Snapshot this batch and wait one more submitted frame before touching
      // the textures. Images queued after this point get their own two-frame
      // grace period instead of being disposed alongside an older batch.
      final images = List<ui.Image>.of(_pending);
      _pending.clear();
      _scheduled = false;
      _inFlightCount += images.length;
      binding.addPostFrameCallback((_) {
        for (final image in images) {
          image.dispose();
        }
        _inFlightCount = (_inFlightCount - images.length).clamp(0, 1 << 30);
        _totalDisposed += images.length;
      });
      if (!SchedulerBinding.instance.hasScheduledFrame) {
        SchedulerBinding.instance.scheduleFrame();
      }
    });
    if (!SchedulerBinding.instance.hasScheduledFrame) {
      SchedulerBinding.instance.scheduleFrame();
    }
  }
}

class DanmakuItem<T> {
  /// 弹幕内容
  final DanmakuContentItem<T> content;

  /// 弹幕宽度
  double width;

  /// 弹幕高度
  double height;

  /// 弹幕水平方向位置
  double xPosition;

  /// 弹幕竖直方向位置
  double yPosition;

  /// 上次绘制时间
  int? drawTick;

  /// 上次推进位置的高精度时间戳（微秒）
  int? drawTickUs;

  /// 固定/特殊弹幕按播放倍速累计的已显示时长（毫秒）。
  /// 每帧 `elapsedMs += dt * rate`，切倍速时只改变后续增量斜率。
  double elapsedMs = 0;

  /// 弹幕布局缓存
  ui.Image? image;

  VoidCallback? _onDisposeImage;

  bool expired = false;

  bool suspend = false;

  /// Row index assigned by [DanmakuScreen] for its current track list.
  int? trackIndex;

  @pragma("vm:prefer-inline")
  bool needRemove(bool needRemove) {
    if (needRemove) {
      dispose();
    }
    return needRemove;
  }

  void dispose() {
    final onDisposeImage = _onDisposeImage;
    _onDisposeImage = null;
    if (onDisposeImage != null) {
      image = null;
      onDisposeImage();
      return;
    }
    DanmakuImageDisposer.enqueue(image);
    image = null;
  }

  DanmakuItem({
    required this.content,
    required this.height,
    required this.width,
    this.xPosition = 0,
    this.yPosition = 0,
    this.image,
    this.drawTick,
    this.trackIndex,
    VoidCallback? onDisposeImage,
  }) : _onDisposeImage = onDisposeImage;

  /// Releases the previous texture and installs a freshly rasterized bitmap.
  void replaceImage({
    required ui.Image image,
    required VoidCallback onDisposeImage,
    required double width,
    required double height,
  }) {
    dispose();
    this.image = image;
    this.width = width;
    this.height = height;
    _onDisposeImage = onDisposeImage;
  }

  void drawParagraphIfNeeded(
    double fontSize,
    int fontWeight,
    double strokeWidth,
    double devicePixelRatio, {
    String? fontFamily,
    List<String> fontFamilyFallback = const [],
    List<ui.Shadow> shadows = const [],
    Color strokeColor = Colors.black,
    StrokeJoin strokeJoin = StrokeJoin.round,
    StrokeCap strokeCap = StrokeCap.round,
  }) {
    if (image == null) {
      final effectiveFontSize = DmUtils.effectiveFontSize(content, fontSize);
      final paragraph = DmUtils.generateParagraph(
        content: content,
        fontSize: effectiveFontSize,
        fontWeight: fontWeight,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
        shadows: shadows,
      );
      final layout = DmUtils.measureDanmakuLayout(
        contentParagraph: paragraph,
        content: content,
        fontSize: effectiveFontSize,
        strokeWidth: strokeWidth,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
      );
      image = DmUtils.recordDanmakuImage(
        contentParagraph: paragraph,
        content: content,
        fontSize: effectiveFontSize,
        fontWeight: fontWeight,
        strokeWidth: strokeWidth,
        devicePixelRatio: devicePixelRatio,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
        strokeColor: strokeColor,
        strokeJoin: strokeJoin,
        strokeCap: strokeCap,
      );
      width = layout.width;
      height = layout.height;
      paragraph.dispose();
    }
  }

  @override
  String toString() {
    return 'DanmakuItem(content=$content, xPos=$xPosition, yPos=$yPosition, size=${ui.Size(width, height)}, drawTick=$drawTick)';
  }
}
