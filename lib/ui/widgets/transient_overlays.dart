import 'dart:ui' show VoidCallback;

import 'package:flutter/foundation.dart' show debugPrint, debugPrintStack;

/// Tracks app-owned dialog drawers and popovers so navigation can dismiss any
/// that would otherwise survive a route switch.
abstract final class TransientOverlays {
  static final Set<VoidCallback> _closers = <VoidCallback>{};

  static void register(VoidCallback close) => _closers.add(close);

  static void unregister(VoidCallback close) => _closers.remove(close);

  static void closeAll() {
    if (_closers.isEmpty) return;
    final closers = List<VoidCallback>.of(_closers);
    _closers.clear();
    for (final close in closers) {
      try {
        close();
      } catch (error, stack) {
        debugPrint('[overlay] close failed: $error');
        debugPrintStack(
          label: '[overlay] close failure stack',
          stackTrace: stack,
        );
      }
    }
  }
}
