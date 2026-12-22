import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kReleaseMode, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart' show NativePlayer;
import 'package:media_kit_video/media_kit_video.dart';

import '../../utils/first_frame_profiler.dart';

/// Physical size of the video as actually displayed inside [viewport] with
/// `BoxFit.contain`, rounded down to even pixels and never larger than the
/// viewport.
///
/// mpv renders its output texture at this size. A windowed player therefore
/// never pays for a 2560/4K render target that the compositor would only
/// downscale again; a fullscreen player still gets the display's native
/// physical resolution. The old 2560-wide floor and hard 4K cap are gone.
({int width, int height})? superResolutionTargetSize({
  required int sourceWidth,
  required int sourceHeight,
  required double viewportWidth,
  required double viewportHeight,
}) {
  if (sourceWidth <= 0 ||
      sourceHeight <= 0 ||
      viewportWidth <= 0 ||
      viewportHeight <= 0) {
    return null;
  }
  final scale = math.min(
    viewportWidth / sourceWidth,
    viewportHeight / sourceHeight,
  );
  final width = sourceWidth * scale;
  final height = sourceHeight * scale;
  // Floor to even pixels so the texture never exceeds the visible area and
  // stays aligned for the GLSL passes.
  final targetWidth = math.max(2, (width.floor() ~/ 2) * 2);
  final targetHeight = math.max(2, (height.floor() ~/ 2) * 2);
  return (width: targetWidth, height: targetHeight);
}

/// Whether the source needs a dedicated GLSL upscaling pass at [viewport].
///
/// A 5% tolerance keeps a window whose video is approximately source-sized on
/// the light CAS-only path instead of mounting an expensive 2x CNN chain with
/// no useful magnification target. Unknown dimensions keep the old behavior
/// (request the full chain).
bool shouldUseUpscaleShaders({
  required int sourceWidth,
  required int sourceHeight,
  required int viewportWidth,
  required int viewportHeight,
}) {
  if (sourceWidth <= 0 ||
      sourceHeight <= 0 ||
      viewportWidth <= 0 ||
      viewportHeight <= 0) {
    return true;
  }
  final scale = math.min(
    viewportWidth / sourceWidth,
    viewportHeight / sourceHeight,
  );
  return scale > 1.05;
}

/// Supersampled output size used by the explicit `强制超分` sub-option.
///
/// The target is 1.5x the source while preserving aspect ratio, then clamped
/// to 2560x1440 and to the display's physical size (when known). Dimensions are
/// floored to even pixels. On a display no larger than the source the cap can
/// make the target equal to the source; the GLSL chain still runs, but true
/// supersampling is physically limited by the display.
({int width, int height})? forcedSuperResolutionTargetSize({
  required int sourceWidth,
  required int sourceHeight,
  double? displayWidth,
  double? displayHeight,
}) {
  if (sourceWidth <= 0 || sourceHeight <= 0) return null;
  final capWidth = math.min(
    2560.0,
    displayWidth != null && displayWidth > 0 ? displayWidth : 2560.0,
  );
  final capHeight = math.min(
    1440.0,
    displayHeight != null && displayHeight > 0 ? displayHeight : 1440.0,
  );
  final scale = math.min(
    1.5,
    math.min(capWidth / sourceWidth, capHeight / sourceHeight),
  );
  final width = math.max(2, (sourceWidth * scale).floor() ~/ 2 * 2);
  final height = math.max(2, (sourceHeight * scale).floor() ~/ 2 * 2);
  return (width: width, height: height);
}

/// Debounced `VideoController.setSize` driver shared by both players.
class SuperResolutionRenderer {
  SuperResolutionRenderer({
    required this.videoController,
    @visibleForTesting this.pipNativeSizeSetter,
  }) {
    videoController.rect.addListener(_onVideoOutputRectChanged);
  }

  final VideoController videoController;
  final Future<void> Function(int width, int height)? pipNativeSizeSetter;

  Size? _viewportPhysical;
  int _sourceWidth = 0;
  int _sourceHeight = 0;
  bool _enabled = false;
  bool _forceUpscale = false;
  Size? _displayPhysicalSize;
  Timer? _debounce;
  int _generation = 0;
  int? _appliedWidth;
  int? _appliedHeight;
  bool _appliedNonNative = false;
  bool _pipSized = false;
  bool _disposed = false;
  int? _pipTargetWidth;
  int? _pipTargetHeight;
  int _pipGeneration = 0;
  bool _pipRequestInFlight = false;
  bool _pipReconcilePending = false;
  String? _lastPipCorrectionKey;

  void setViewport(Size logicalSize, double devicePixelRatio) {
    if (_disposed || logicalSize.isEmpty) return;
    final physical = Size(
      logicalSize.width * devicePixelRatio,
      logicalSize.height * devicePixelRatio,
    );
    final current = _viewportPhysical;
    if (current != null &&
        (current.width - physical.width).abs() < 0.5 &&
        (current.height - physical.height).abs() < 0.5) {
      return;
    }
    _viewportPhysical = physical;
    // PiP keeps its own small output texture sized for the floating window;
    // viewport changes from the hidden detail page must not resize it back.
    if (_pipSized) return;
    // With enhancement off and the texture still native, a viewport change
    // needs no timer and no setSize at all.
    if (_enabled || _appliedNonNative) _schedule();
  }

  void update({
    required bool enabled,
    required int sourceWidth,
    required int sourceHeight,
    bool forceUpscale = false,
  }) {
    if (_disposed) return;
    if (_enabled == enabled &&
        _forceUpscale == forceUpscale &&
        _sourceWidth == sourceWidth &&
        _sourceHeight == sourceHeight) {
      if (_pipSized) _reconcilePipSize();
      return;
    }
    _enabled = enabled;
    _forceUpscale = forceUpscale;
    _sourceWidth = sourceWidth;
    _sourceHeight = sourceHeight;
    if (_pipSized) {
      // media_kit's NativeVideoController reacts to the same videoParams event
      // by resetting the output to the source resolution. Reconcile
      // immediately when the measured output is already out of sync; later
      // native resizes are caught by the rect listener. A new source state
      // gets a fresh correction attempt.
      _lastPipCorrectionKey = null;
      _reconcilePipSize();
      return;
    }
    if (_enabled || _appliedNonNative) _schedule();
  }

  /// Cancels the pending upscale pass and marks the output as PiP-owned so the
  /// transition does not move the texture through an intermediate native size.
  /// The actual small texture size is applied by [applyPipSize] once the PiP
  /// surface is laid out.
  void suspendForPip() {
    if (_disposed) return;
    _debounce?.cancel();
    _debounce = null;
    _generation++;
    _enabled = false;
    _forceUpscale = false;
    _pipSized = true;
    _pipTargetWidth = null;
    _pipTargetHeight = null;
    _pipGeneration++;
    _pipRequestInFlight = false;
    _pipReconcilePending = false;
    _lastPipCorrectionKey = null;
  }

  /// Shrinks the mpv output texture to the floating mini-PiP window while
  /// bypassing all upscaling. libmpv/ANGLE then render frames at ~304-480 px
  /// logical width instead of re-creating a full-screen or native-4K surface.
  Future<void> applyPipSize({required int width, required int height}) async {
    if (_disposed) return;
    final targetWidth = math.max(2, (width ~/ 2) * 2);
    final targetHeight = math.max(2, (height ~/ 2) * 2);
    _debounce?.cancel();
    _debounce = null;
    _generation++;
    _enabled = false;
    _forceUpscale = false;
    final alreadyApplied =
        _pipSized &&
        _appliedWidth == targetWidth &&
        _appliedHeight == targetHeight &&
        _pipTargetWidth == targetWidth &&
        _pipTargetHeight == targetHeight;
    _pipSized = true;
    _pipTargetWidth = targetWidth;
    _pipTargetHeight = targetHeight;
    if (alreadyApplied) {
      _reconcilePipSize();
      return;
    }
    _appliedNonNative = true;
    _appliedWidth = targetWidth;
    _appliedHeight = targetHeight;
    _lastPipCorrectionKey = null;
    _pipReconcilePending = false;
    final pipGeneration = ++_pipGeneration;
    _pipRequestInFlight = true;
    if (!kReleaseMode) {
      debugPrint(
        '[render] pip texture ${_sourceWidth}x$_sourceHeight -> '
        '${targetWidth}x$targetHeight',
      );
    }
    try {
      // Keep NativeVideoController's cached width/height in sync so
      // exitPipSize() can restore the native size later.
      await videoController.setSize(width: targetWidth, height: targetHeight);
    } catch (error) {
      debugPrint('[render] pip texture setSize failed: $error');
    } finally {
      if (pipGeneration == _pipGeneration) {
        _pipRequestInFlight = false;
        if (_pipReconcilePending) {
          _pipReconcilePending = false;
          _reconcilePipSize();
        }
      }
    }
  }

  /// Leaves the mini-PiP output sizing and restores the native texture size
  /// until a normal shader target is resolved for the reopened player page.
  Future<void> exitPipSize() async {
    if (_disposed || !_pipSized) return;
    _pipSized = false;
    _pipTargetWidth = null;
    _pipTargetHeight = null;
    _pipGeneration++;
    _pipRequestInFlight = false;
    _pipReconcilePending = false;
    _lastPipCorrectionKey = null;
    _enabled = false;
    _forceUpscale = false;
    _appliedWidth = null;
    _appliedHeight = null;
    if (!_appliedNonNative) return;
    _appliedNonNative = false;
    try {
      await videoController.setSize(width: null, height: null);
      await _requestNativeResize();
      if (!kReleaseMode) {
        debugPrint('[render] pip exit restored native texture size');
      }
    } catch (error) {
      debugPrint('[render] pip exit setSize failed: $error');
    }
  }

  /// Forces one native size check even when the stream is paused and no new
  /// decoded frame would otherwise trigger VideoOutput::CheckAndResize.
  Future<void> _requestNativeResize() async {
    final player = videoController.player;
    if (player.platform is! NativePlayer) return;
    final handle = await player.handle;
    await const MethodChannel('com.alexmercerind/media_kit_video')
        .invokeMethod<void>('VideoOutputManager.RequestResize', {
          'handle': handle.toString(),
        });
  }

  void _onVideoOutputRectChanged() {
    _reconcilePipSize();
  }

  /// Event-driven PiP size lock.
  ///
  /// media_kit_video 2.0.1's NativeVideoController unconditionally calls
  /// `VideoOutputManager.SetSize(nativeWidth, nativeHeight)` on every
  /// `videoParams` event (bypassing `VideoController.setSize`'s cache), so a
  /// PiP surface can be reset to 1080p/4K. We observe the actual output size
  /// via [VideoController.rect] (updated from native `VideoOutput.Resize`)
  /// and re-issue the small PiP size only when it differs from the target.
  void _reconcilePipSize() {
    if (_disposed || !_pipSized) return;
    final targetWidth = _pipTargetWidth;
    final targetHeight = _pipTargetHeight;
    if (targetWidth == null || targetHeight == null) return;
    final rect = videoController.rect.value;
    if (rect == null || rect.width <= 1 || rect.height <= 1) return;
    final actualWidth = rect.width.round();
    final actualHeight = rect.height.round();
    if (actualWidth == targetWidth && actualHeight == targetHeight) {
      _pipReconcilePending = false;
      _lastPipCorrectionKey = null;
      return;
    }
    if (_pipRequestInFlight) {
      _pipReconcilePending = true;
      return;
    }
    final key = '$actualWidth x $actualHeight -> $targetWidth x $targetHeight';
    if (_lastPipCorrectionKey == key) return;
    _lastPipCorrectionKey = key;
    final pipGeneration = _pipGeneration;
    _pipRequestInFlight = true;
    unawaited(() async {
      try {
        await _sendNativePipSize(targetWidth, targetHeight);
      } catch (error) {
        debugPrint('[render] pip size correction failed: $error');
      } finally {
        if (pipGeneration == _pipGeneration) {
          _pipRequestInFlight = false;
          _pipReconcilePending = false;
          _reconcilePipSize();
        }
      }
    }());
  }

  Future<void> _sendNativePipSize(int width, int height) async {
    final custom = pipNativeSizeSetter;
    if (custom != null) {
      await custom(width, height);
      return;
    }
    final player = videoController.player;
    if (player.platform is NativePlayer) {
      final handle = await player.handle;
      await const MethodChannel('com.alexmercerind/media_kit_video')
          .invokeMethod<void>('VideoOutputManager.SetSize', {
            'handle': handle.toString(),
            'width': width.toString(),
            'height': height.toString(),
          });
      return;
    }
    await videoController.setSize(width: width, height: height);
  }

  /// Physical size of the monitor, used only as the forced upscale cap.
  void setDisplayPhysicalSize(Size? size) {
    if (_disposed) return;
    if (size == null || size.isEmpty) return;
    if (_displayPhysicalSize == size) return;
    _displayPhysicalSize = size;
    if (_enabled && _forceUpscale) _schedule();
  }

  /// Forces a fresh `setSize` pass for the current source and viewport.
  ///
  /// Opening a new file resets mpv's output texture, so the cached applied
  /// size must not suppress the call after a source/quality/episode switch.
  Future<void> reapply() async {
    if (_disposed || _pipSized) return;
    if (!_enabled) {
      // The common case: supersampling is off. A new stream must not rebuild
      // the shared D3D11 texture just because the first frame arrived.
      if (_appliedNonNative) await _apply();
      return;
    }
    _debounce?.cancel();
    _debounce = null;
    _appliedWidth = null;
    _appliedHeight = null;
    await _apply();
  }

  void _schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), _apply);
  }

  Future<void> _apply() async {
    if (_disposed || _pipSized) return;
    final generation = ++_generation;
    if (!_enabled) {
      // Never touch the texture before supersampling was actually enabled.
      if (!_appliedNonNative) return;
      _appliedNonNative = false;
      _appliedWidth = null;
      _appliedHeight = null;
      FirstFrameProfiler.instance.recordSetSize(
        null,
        null,
        source: 'restore-native',
      );
      try {
        await videoController.setSize(width: null, height: null);
        if (!kReleaseMode) {
          debugPrint('[render] super-resolution off, restored native size');
        }
      } catch (error) {
        debugPrint('[render] restore size failed: $error');
      }
      return;
    }
    final viewport = _viewportPhysical;
    final normalTarget = superResolutionTargetSize(
      sourceWidth: _sourceWidth,
      sourceHeight: _sourceHeight,
      viewportWidth: viewport?.width ?? 0,
      viewportHeight: viewport?.height ?? 0,
    );
    final forcedTarget = _forceUpscale
        ? forcedSuperResolutionTargetSize(
            sourceWidth: _sourceWidth,
            sourceHeight: _sourceHeight,
            displayWidth: _displayPhysicalSize?.width,
            displayHeight: _displayPhysicalSize?.height,
          )
        : null;
    // In a large/fullscreen viewport the normal target may already be larger
    // than the 1.5x source target. Never shrink the texture just because force
    // is enabled; only lift it when supersampling actually adds pixels.
    final target = forcedTarget == null || normalTarget == null
        ? forcedTarget ?? normalTarget
        : forcedTarget.width * forcedTarget.height >=
              normalTarget.width * normalTarget.height
        ? forcedTarget
        : normalTarget;
    if (target == null) return;
    final lastWidth = _appliedWidth;
    final lastHeight = _appliedHeight;
    if (lastWidth != null &&
        lastHeight != null &&
        (target.width - lastWidth).abs() < 16 &&
        (target.height - lastHeight).abs() < 16) {
      return;
    }
    // Record the non-native request before awaiting so a disable that lands
    // while setSize is in flight still restores the native texture instead of
    // assuming the player never left its default size.
    _appliedNonNative = true;
    FirstFrameProfiler.instance.recordSetSize(
      target.width,
      target.height,
      source: _forceUpscale ? 'force' : 'viewport',
    );
    try {
      await videoController.setSize(width: target.width, height: target.height);
      if (_disposed || generation != _generation) return;
      _appliedWidth = target.width;
      _appliedHeight = target.height;
      if (!kReleaseMode) {
        debugPrint(
          '[render] super-resolution texture '
          '${_sourceWidth}x$_sourceHeight -> '
          '${target.width}x${target.height} '
          'force=$_forceUpscale '
          '(viewport ${viewport?.width.round()}x${viewport?.height.round()}, '
          'display ${_displayPhysicalSize?.width.round()}x'
          '${_displayPhysicalSize?.height.round()})',
        );
      }
    } catch (error) {
      if (generation == _generation) _appliedNonNative = false;
      debugPrint('[render] setSize failed: $error');
    }
  }

  void dispose() {
    _disposed = true;
    _pipGeneration++;
    videoController.rect.removeListener(_onVideoOutputRectChanged);
    _debounce?.cancel();
    _debounce = null;
    _generation++;
  }
}
