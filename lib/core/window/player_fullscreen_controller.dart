import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:window_manager/window_manager.dart';

import '../../services/window_resize_controller.dart';
import 'desktop_window.dart';

/// Coordinates one player page with the native Windows fullscreen state.
///
/// Ordering is deliberate: the native erase background color is synchronized
/// before toggling fullscreen, UI and native fullscreen transitions happen in
/// the same turn without forcing an intermediate mismatched-size frame, and exit
/// only applies fallback maximize/bounds adjustments if native placement leaves
/// a mismatch. A single busy flag absorbs rapid F/Esc/button presses.
class PlayerFullscreenController {
  PlayerFullscreenController({
    required this.window,
    required this.onUiFullscreen,
    required this.themeBackground,
    this.fullscreenBackground = const Color(0xFF0B0B0E),
  });

  final DesktopWindow window;
  final void Function(bool fullscreen) onUiFullscreen;
  final Color Function() themeBackground;
  final Color fullscreenBackground;

  ListenerId? _listener;
  Completer<void>? _pending;
  bool _busy = false;
  bool _disposed = false;
  bool _uiFullscreen = false;
  bool? _wasMaximized;
  Rect? _bounds;

  bool get isBusy => _busy;
  bool get isUiFullscreen => _uiFullscreen;

  void attach() {
    if (!window.enabled) return;
    _listener = window.addWindowListener(_onWindowEvent);
  }

  Future<void> toggle() async {
    if (_busy || _disposed) return;
    final active = window.enabled ? window.isFullScreen : _uiFullscreen;
    if (active) {
      await exit();
    } else {
      await enter();
    }
  }

  Future<void> enter() async {
    if (_busy || _disposed) return;
    if (_uiFullscreen && (!window.enabled || window.isFullScreen)) return;
    _busy = true;
    try {
      _wasMaximized = window.enabled ? window.isMaximized : false;
      _bounds = window.enabled && !window.isMaximized
          ? window.bounds
          : null;
      if (!window.enabled) {
        _setUi(true);
        return;
      }
      // The DWM erase brush must already be dark before the native resize.
      await WindowResizeController.instance.setBackgroundColor(
        fullscreenBackground,
      );
      if (_disposed) return;
      final pending = Completer<void>();
      _pending = pending;
      window.setFullScreen(true);
      _setUi(true);
      await _waitNative(pending);
      if (!_disposed) {
        await WidgetsBinding.instance.endOfFrame;
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> exit({bool restoreUi = true}) async {
    if (_busy || _disposed) return;
    if (!window.enabled) {
      if (!_uiFullscreen) return;
      if (restoreUi) _setUi(false);
      _wasMaximized = null;
      _bounds = null;
      return;
    }
    if (!_uiFullscreen && !window.isFullScreen) return;
    _busy = true;
    try {
      final wasMaximized = _wasMaximized == true;
      final bounds = _bounds;
      if (restoreUi) {
        await WindowResizeController.instance.setBackgroundColor(
          themeBackground(),
        );
        if (_disposed) return;
      }
      final pending = Completer<void>();
      _pending = pending;
      window.setFullScreen(false);
      if (restoreUi) _setUi(false);
      await _waitNative(pending);
      if (_disposed) return;
      if (wasMaximized && !window.isMaximized) {
        window.maximize();
      } else if (!wasMaximized &&
          bounds != null &&
          _boundsDiffer(window.bounds, bounds)) {
        window.setBounds(bounds);
      }
      if (restoreUi && !_disposed) {
        await WidgetsBinding.instance.endOfFrame;
      }
    } finally {
      _busy = false;
      _wasMaximized = null;
      _bounds = null;
    }
  }

  static bool _boundsDiffer(Rect? current, Rect saved) {
    if (current == null) return true;
    const tolerance = 2.0;
    return (current.left - saved.left).abs() > tolerance ||
        (current.top - saved.top).abs() > tolerance ||
        (current.width - saved.width).abs() > tolerance ||
        (current.height - saved.height).abs() > tolerance;
  }

  /// Synchronous teardown used by `dispose()`: leave fullscreen and restore
  /// the maximized state without waiting for frames or notifier callbacks.
  void exitForLeave() {
    if (_disposed) return;
    if (window.enabled && window.isFullScreen) {
      final wasMaximized = _wasMaximized == true;
      final bounds = _bounds;
      window.setFullScreen(false);
      if (wasMaximized) {
        window.maximize();
      } else if (bounds != null) {
        window.setBounds(bounds);
      }
    }
    _wasMaximized = null;
    _bounds = null;
  }

  void _setUi(bool value) {
    _uiFullscreen = value;
    onUiFullscreen(value);
  }

  Future<void> _waitNative(Completer<void> pending) async {
    try {
      await pending.future.timeout(const Duration(milliseconds: 250));
    } catch (_) {
      // The native event is best-effort; the UI must never be blocked by it.
    } finally {
      if (identical(_pending, pending)) _pending = null;
    }
  }

  void _onWindowEvent(WindowEvent event) {
    if (event is WindowEnteredFullScreenEvent ||
        event is WindowExitedFullScreenEvent) {
      final pending = _pending;
      if (pending != null && !pending.isCompleted) pending.complete();
      if (_disposed || _busy) return;
    }
    if (event is WindowEnteredFullScreenEvent) {
      // External entry (for example a native shortcut): keep the Flutter
      // layout in sync instead of leaving a mismatched title bar state.
      _wasMaximized ??= false;
      _setUi(true);
      unawaited(
        WindowResizeController.instance.setBackgroundColor(
          fullscreenBackground,
        ),
      );
    } else if (event is WindowExitedFullScreenEvent) {
      final wasMaximized = _wasMaximized == true;
      _wasMaximized = null;
      _bounds = null;
      _setUi(false);
      if (wasMaximized && !window.isMaximized) window.maximize();
      unawaited(
        WindowResizeController.instance.setBackgroundColor(themeBackground()),
      );
    }
  }

  void dispose() {
    if (_disposed) return;
    final listener = _listener;
    if (listener != null) {
      window.removeWindowListener(listener);
      _listener = null;
    }
    final pending = _pending;
    if (pending != null && !pending.isCompleted) pending.complete();
    _pending = null;
    exitForLeave();
    _disposed = true;
  }
}
