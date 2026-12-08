import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;

/// Debounces user volume changes before they are written to [AppSettings].
///
/// Slider drags and wheel steps can emit dozens of values per second; only the
/// final value needs to hit disk. Mute toggles and keyboard steps pass
/// `immediate: true` so they survive a quick exit.
class PlayerVolumePersistence {
  PlayerVolumePersistence(
    this._write, {
    this.delay = const Duration(milliseconds: 200),
  });

  final Future<void> Function(double volume, bool muted) _write;
  final Duration delay;
  Timer? _timer;
  double? _volume;
  bool? _muted;
  bool _disposed = false;

  void schedule({
    required double volume,
    required bool muted,
    bool immediate = false,
  }) {
    if (_disposed) return;
    _volume = volume;
    _muted = muted;
    _timer?.cancel();
    _timer = null;
    if (immediate) {
      unawaited(_flushNow());
      return;
    }
    _timer = Timer(delay, () => unawaited(_flushNow()));
  }

  /// Writes the pending value immediately. Called before the player leaves so
  /// a change made within the debounce window is not lost.
  Future<void> flush() => _flushNow();

  void dispose() {
    final hasPending = _volume != null && _muted != null;
    if (hasPending) {
      unawaited(_flushNow());
    } else {
      _timer?.cancel();
      _timer = null;
      _volume = null;
      _muted = null;
    }
    _disposed = true;
  }

  Future<void> _flushNow() async {
    _timer?.cancel();
    _timer = null;
    final volume = _volume;
    final muted = _muted;
    _volume = null;
    _muted = null;
    if (volume == null || muted == null) return;
    try {
      await _write(volume, muted);
    } catch (error) {
      debugPrint('[player] volume persistence failed: $error');
    }
  }
}
