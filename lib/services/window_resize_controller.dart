import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Receives the native `WM_SIZING` / `WM_EXITSIZEMOVE` lifecycle from
/// `windows/runner/flutter_window.cpp`.
///
/// A 400ms safety timer recovers from a lost end message. Every native sizing
/// tick resets that timer, so long drags do not unfreeze midway.
class WindowResizeController {
  WindowResizeController._();

  static final WindowResizeController instance = WindowResizeController._();

  static const MethodChannel _channel = MethodChannel(
    'bilipure/window_lifecycle',
  );

  final ValueNotifier<bool> isResizing = ValueNotifier<bool>(false);

  Timer? _safetyTimer;
  bool _initialized = false;
  int? _lastBackground;

  void initialize() {
    if (_initialized) return;
    _initialized = true;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onWindowResizeStart':
        case 'onWindowResizeTick':
          _markResizing(true);
        case 'onWindowResizeEnd':
          _markResizing(false);
      }
      return null;
    });
  }

  void _markResizing(bool value) {
    _safetyTimer?.cancel();
    if (value) {
      if (!isResizing.value) {
        debugPrint('[resize] start');
        isResizing.value = true;
      }
      _safetyTimer = Timer(const Duration(milliseconds: 400), () {
        _safetyTimer = null;
        debugPrint('[resize] safety timeout');
        isResizing.value = false;
      });
    } else {
      _safetyTimer = null;
      if (isResizing.value) {
        debugPrint('[resize] end');
        isResizing.value = false;
      }
    }
  }

  /// Keeps the native parent erase brush in sync with the Flutter theme.
  Future<void> setBackgroundColor(Color color) async {
    final argb = color.toARGB32();
    if (_lastBackground == argb) return;
    _lastBackground = argb;
    try {
      await _channel.invokeMethod<void>('setWindowBackgroundColor', argb);
    } catch (_) {
      // Widget tests and non-Windows hosts have no native handler.
      _lastBackground = null;
    }
  }
}
