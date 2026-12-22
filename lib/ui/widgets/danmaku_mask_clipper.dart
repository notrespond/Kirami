import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../../core/player/danmaku_mask_parser.dart';

/// Computes the rendered `BoxFit.contain` rectangle for a video of size
/// `(sourceWidth, sourceHeight)` inside [stageSize].
Rect computeContainedVideoRect(
  Size stageSize,
  int sourceWidth,
  int sourceHeight,
) {
  if (stageSize.isEmpty || sourceWidth <= 0 || sourceHeight <= 0) {
    return Offset.zero & stageSize;
  }
  final stageAspect = stageSize.width / stageSize.height;
  final videoAspect = sourceWidth / sourceHeight;
  if (videoAspect > stageAspect) {
    final width = stageSize.width;
    final height = width / videoAspect;
    return Rect.fromLTWH(0, (stageSize.height - height) / 2, width, height);
  }
  final height = stageSize.height;
  final width = height * videoAspect;
  return Rect.fromLTWH((stageSize.width - width) / 2, 0, width, height);
}

class DanmakuMaskClipper extends CustomClipper<Path> {
  const DanmakuMaskClipper({required this.frame, required this.videoRect});

  final DanmakuMaskFrame frame;
  final Rect videoRect;

  @override
  Path getClip(Size size) => frame.buildStageClipPath(size, videoRect);

  @override
  bool shouldReclip(covariant DanmakuMaskClipper oldClipper) =>
      !identical(oldClipper.frame, frame) || oldClipper.videoRect != videoRect;
}

/// Applies Bilibili's `.webmask` cutout to the danmaku layer.
///
/// The default fast path is a zero-`saveLayer` `ClipPath`. When [feather] is
/// enabled an optional low-resolution blurred alpha mask is composited with
/// [BlendMode.dstIn]. Both modes share one constant-depth render object so
/// toggling the mask or receiving the first frame never recreates the danmaku
/// renderer.
class DanmakuMaskClipLayer extends StatelessWidget {
  const DanmakuMaskClipLayer({
    super.key,
    required this.enabled,
    required this.frameListenable,
    required this.sourceWidth,
    required this.sourceHeight,
    required this.child,
    this.feather = false,
  });

  static const int featherMaskWidth = 320;
  static const double featherSigma = 2.5;

  final bool enabled;
  final ValueListenable<DanmakuMaskFrame?> frameListenable;
  final int sourceWidth;
  final int sourceHeight;
  final Widget child;
  final bool feather;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final stageSize = Size(constraints.maxWidth, constraints.maxHeight);
        final videoRect = computeContainedVideoRect(
          stageSize,
          sourceWidth,
          sourceHeight,
        );
        return ValueListenableBuilder<DanmakuMaskFrame?>(
          valueListenable: frameListenable,
          builder: (context, frame, inner) {
            final active = enabled && frame != null && !frame.isEmpty;
            return _DanmakuMaskRenderWidget(
              key: const Key('danmaku-smart-mask-clip'),
              frame: active ? frame : null,
              videoRect: videoRect,
              feather: active && feather,
              child: inner,
            );
          },
          child: child,
        );
      },
    );
  }
}

class _DanmakuMaskRenderWidget extends SingleChildRenderObjectWidget {
  const _DanmakuMaskRenderWidget({
    super.key,
    required this.frame,
    required this.videoRect,
    required this.feather,
    required super.child,
  });

  final DanmakuMaskFrame? frame;
  final Rect videoRect;
  final bool feather;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderDanmakuMaskLayer(frame, videoRect, feather);
  }

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderDanmakuMaskLayer renderObject,
  ) {
    renderObject
      ..frame = frame
      ..videoRect = videoRect
      ..feather = feather;
  }
}

class _RenderDanmakuMaskLayer extends RenderProxyBox {
  _RenderDanmakuMaskLayer(this._frame, this._videoRect, this._feather);

  DanmakuMaskFrame? _frame;
  Rect _videoRect;
  bool _feather;

  ui.Image? _maskImage;
  DanmakuMaskFrame? _maskImageFrame;
  Size? _maskImageStageSize;
  Rect? _maskImageVideoRect;
  ImageShader? _maskShader;
  final Map<Timer, ui.Image> _retiringImages = {};

  DanmakuMaskFrame? get frame => _frame;
  set frame(DanmakuMaskFrame? value) {
    if (identical(_frame, value)) return;
    _frame = value;
    if (value == null) _releaseMask();
    markNeedsPaint();
  }

  Rect get videoRect => _videoRect;
  set videoRect(Rect value) {
    if (_videoRect == value) return;
    _videoRect = value;
    markNeedsPaint();
  }

  bool get feather => _feather;
  set feather(bool value) {
    if (_feather == value) return;
    _feather = value;
    if (!value) _releaseMask();
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => child != null;

  void _releaseMask() {
    _maskShader = null;
    _maskImageFrame = null;
    _maskImageStageSize = null;
    _maskImageVideoRect = null;
    final image = _maskImage;
    _maskImage = null;
    if (image != null) _retireImage(image);
  }

  void _retireImage(ui.Image image) {
    late final Timer timer;
    timer = Timer(const Duration(milliseconds: 150), () {
      _retiringImages.remove(timer);
      image.dispose();
    });
    _retiringImages[timer] = image;
  }

  static Float64List _scaleMatrix(double sx, double sy) {
    return Float64List(16)
      ..[0] = sx
      ..[5] = sy
      ..[10] = 1
      ..[15] = 1;
  }

  ui.Image _ensureMaskImage(Size stageSize) {
    final currentFrame = _frame!;
    final existing = _maskImage;
    if (existing != null &&
        identical(_maskImageFrame, currentFrame) &&
        _maskImageStageSize == stageSize &&
        _maskImageVideoRect == _videoRect) {
      return existing;
    }

    final width = math.max(
      1,
      math.min(DanmakuMaskClipLayer.featherMaskWidth, stageSize.width.ceil()),
    );
    final height = math.max(
      1,
      (width * stageSize.height / stageSize.width).round(),
    );
    final path = currentFrame.buildStageClipPath(stageSize, _videoRect);
    final lowResPath = path.transform(
      _scaleMatrix(width / stageSize.width, height / stageSize.height),
    );
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(
      recorder,
      ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    );
    final paint = ui.Paint()
      ..color = const ui.Color(0xFFFFFFFF)
      ..isAntiAlias = true
      ..maskFilter = ui.MaskFilter.blur(
        ui.BlurStyle.normal,
        DanmakuMaskClipLayer.featherSigma,
      );
    canvas.drawPath(lowResPath, paint);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(width, height);
    picture.dispose();

    final previous = _maskImage;
    _maskImage = image;
    _maskImageFrame = currentFrame;
    _maskImageStageSize = stageSize;
    _maskImageVideoRect = _videoRect;
    _maskShader = null;
    if (previous != null) _retireImage(previous);
    return image;
  }

  ImageShader _ensureShader(Size stageSize, ui.Image image) {
    final existing = _maskShader;
    if (existing != null) return existing;
    final shader = ui.ImageShader(
      image,
      ui.TileMode.clamp,
      ui.TileMode.clamp,
      _scaleMatrix(
        stageSize.width / image.width,
        stageSize.height / image.height,
      ),
      filterQuality: ui.FilterQuality.low,
    );
    _maskShader = shader;
    return shader;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) {
      layer = null;
      return;
    }
    final currentFrame = _frame;
    if (currentFrame == null) {
      _releaseMask();
      layer = null;
      context.paintChild(child, offset);
      return;
    }
    if (!_feather) {
      _releaseMask();
      final path = currentFrame.buildStageClipPath(size, _videoRect);
      final existing = layer is ClipPathLayer ? layer as ClipPathLayer : null;
      layer = context.pushClipPath(
        needsCompositing,
        offset,
        Offset.zero & size,
        path,
        super.paint,
        clipBehavior: Clip.antiAlias,
        oldLayer: existing,
      );
      return;
    }

    final image = _ensureMaskImage(size);
    final shader = _ensureShader(size, image);
    ShaderMaskLayer shaderLayer;
    final currentLayer = layer;
    if (currentLayer is ShaderMaskLayer) {
      shaderLayer = currentLayer;
    } else {
      shaderLayer = ShaderMaskLayer();
      layer = shaderLayer;
    }
    shaderLayer
      ..shader = shader
      ..maskRect = offset & size
      ..blendMode = BlendMode.dstIn;
    context.pushLayer(shaderLayer, super.paint, offset);
  }

  @override
  void dispose() {
    for (final entry in _retiringImages.entries) {
      entry.key.cancel();
      entry.value.dispose();
    }
    _retiringImages.clear();
    _maskImage?.dispose();
    _maskImage = null;
    _maskShader = null;
    super.dispose();
  }
}
