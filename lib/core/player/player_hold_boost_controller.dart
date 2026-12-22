import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// State machine coordinating desktop short-press seek vs long-press temporary
/// speed boost on the Right Arrow (`→`) and Numpad Right (`numpad6` / `→`).
///
/// Key repeat events are swallowed while held, and any focus/lifecycle/route
/// loss invokes [cancelAndRestore] so playback speed never stays stuck above
/// the user's original rate.
class PlayerHoldBoostController extends ChangeNotifier {
  PlayerHoldBoostController({
    this.holdThreshold = defaultHoldThreshold,
    this.targetBoostRate = defaultBoostRate,
    this.fallbackBoostRate = stepUpBoostRate,
    required this.readRate,
    required this.applyRate,
    required this.onShortSeek,
    required this.canBoost,
    this.keyMatcher,
  });

  static const Duration defaultHoldThreshold = Duration(milliseconds: 260);
  static const double defaultBoostRate = 2.0;
  static const double stepUpBoostRate = 3.0;

  final Duration holdThreshold;
  final double targetBoostRate;
  final double fallbackBoostRate;
  final double Function() readRate;
  final void Function(double rate) applyRate;
  final VoidCallback onShortSeek;
  final bool Function() canBoost;
  final bool Function(LogicalKeyboardKey key)? keyMatcher;

  bool _matchesKey(LogicalKeyboardKey key) =>
      keyMatcher?.call(key) ?? isTargetKey(key);

  bool _isRightKeyDown = false;
  bool _isKeyLongPressBoosting = false;
  double _savedRateBeforeBoost = 1.0;
  double? _activeBoostRate;
  Timer? _longPressTimer;

  bool get isRightKeyDown => _isRightKeyDown;
  bool get isBoosting => _isKeyLongPressBoosting;
  double get savedRateBeforeBoost => _savedRateBeforeBoost;
  double? get activeBoostRate => _activeBoostRate;

  /// Matches primary right arrow (including NumLock-off numpad right) and
  /// `numpad6` (NumLock-on right key).
  static bool isTargetKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.arrowRight ||
      key == LogicalKeyboardKey.numpad6;

  /// Handles [event] and returns true when consumed by short-seek or
  /// long-press boost. Returns false when text inputs own focus or modifiers
  /// are active so normal editing / `Shift+→` episode shortcuts still work.
  bool handleKeyEvent(
    KeyEvent event, {
    required bool inputFocused,
    bool blocked = false,
    bool hasModifiers = false,
  }) {
    if (inputFocused || blocked) {
      if (_isRightKeyDown || _isKeyLongPressBoosting) {
        cancelAndRestore();
      }
      return false;
    }
    if (!_matchesKey(event.logicalKey)) return false;

    if (event is KeyDownEvent) {
      if (hasModifiers) return false;
      if (_isRightKeyDown) return true;
      _isRightKeyDown = true;
      _longPressTimer?.cancel();
      _longPressTimer = Timer(holdThreshold, _enterBoostMode);
      return true;
    }

    if (event is KeyRepeatEvent) {
      return _isRightKeyDown;
    }

    if (event is KeyUpEvent) {
      if (!_isRightKeyDown) return false;
      _longPressTimer?.cancel();
      _longPressTimer = null;
      _isRightKeyDown = false;
      if (_isKeyLongPressBoosting) {
        final restore = _savedRateBeforeBoost;
        _isKeyLongPressBoosting = false;
        _activeBoostRate = null;
        applyRate(restore);
        notifyListeners();
        return true;
      }
      onShortSeek();
      return true;
    }

    return false;
  }

  void _enterBoostMode() {
    _longPressTimer = null;
    if (!_isRightKeyDown || _isKeyLongPressBoosting) return;
    if (!canBoost()) {
      _isRightKeyDown = false;
      return;
    }
    final current = readRate();
    _savedRateBeforeBoost = current;
    final nextBoost = current >= targetBoostRate - 0.001
        ? fallbackBoostRate
        : targetBoostRate;
    _isKeyLongPressBoosting = true;
    _activeBoostRate = nextBoost;
    applyRate(nextBoost);
    notifyListeners();
  }

  /// Cancels any pending hold timer and restores the pre-boost playback rate
  /// if temporary boost is currently active. Safe to call repeatedly.
  void cancelAndRestore() {
    _longPressTimer?.cancel();
    _longPressTimer = null;
    final wasBoosting = _isKeyLongPressBoosting;
    final restore = _savedRateBeforeBoost;
    _isRightKeyDown = false;
    _isKeyLongPressBoosting = false;
    _activeBoostRate = null;
    if (wasBoosting) {
      applyRate(restore);
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _longPressTimer?.cancel();
    _longPressTimer = null;
    super.dispose();
  }
}
