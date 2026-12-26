import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/account.dart';
import 'auth_service.dart';

/// A single modal owns a single controller. No poll or generate response can
/// affect another modal or overwrite an account after this one is closed.
class QrLoginController extends ChangeNotifier {
  QrLoginController({
    required this.auth,
    required this.onAuthenticated,
    this.pollInterval = const Duration(seconds: 2),
    this.requestTimeout = const Duration(seconds: 20),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;
  final AuthService auth;
  final void Function(Account) onAuthenticated;
  final Duration pollInterval;
  final Duration requestTimeout;
  final DateTime Function() _now;
  QrStatus status = QrStatus.generating;
  LoginQr? qr;
  Object? error;
  bool _disposed = false;
  bool _paused = false;
  int _generation = 0;
  Timer? _timer;
  Timer? _expiryTimer;
  Timer? _requestTimer;
  CancelToken? _cancel;
  QrSession? _session;
  bool _committing = false;

  bool get committing => _committing;
  bool get pollingPaused => _paused;
  bool get hasValidQr =>
      qr != null &&
      status != QrStatus.expired &&
      _now().isBefore(qr!.expiresAt);
  bool _current(int generation) =>
      !_disposed && !_paused && generation == _generation;

  /// Pauses background QR polling while the user is on the SMS or password tab
  /// so timer ticks never trigger rebuilds during tab animations.
  void pausePolling() {
    if (_disposed || _paused) return;
    _paused = true;
    _generation++;
    _timer?.cancel();
    _timer = null;
    _requestTimer?.cancel();
    _requestTimer = null;
    _cancel?.cancel('qr_polling_paused');
    _cancel = null;
  }

  /// Resumes polling when switching back to the QR tab. Refreshes automatically
  /// if the previous QR expired while paused.
  void resumePolling() {
    if (_disposed || _committing || !_paused) return;
    _paused = false;
    if (status == QrStatus.success) return;
    if (hasValidQr &&
        _session != null &&
        (status == QrStatus.waiting || status == QrStatus.scanned)) {
      _generation++;
      _cancel = CancelToken();
      _schedule(_generation);
      return;
    }
    if (status != QrStatus.verifying) {
      unawaited(start());
    }
  }

  Future<void> start() async {
    if (_disposed || _committing) return;
    _paused = false;
    _stop();
    final generation = ++_generation;
    final token = CancelToken();
    _cancel = token;
    qr = null;
    error = null;
    status = QrStatus.generating;
    notifyListeners();
    try {
      final session = await _withDeadline(auth.generate(token), token);
      if (!_current(generation)) {
        session.close();
        return;
      }
      _session = session;
      qr = session.qr;
      _expiryTimer = Timer(
        qr!.expiresAt.difference(_now()),
        () => _expire(generation),
      );
      status = QrStatus.waiting;
      notifyListeners();
      _schedule(generation);
    } catch (error) {
      _failed(generation, error);
    }
  }

  void _schedule(int generation) {
    if (!_current(generation)) return;
    _timer = Timer(pollInterval, () => _poll(generation));
  }

  Future<void> _poll(int generation) async {
    if (!_current(generation)) return;
    if (!_now().isBefore(qr!.expiresAt)) {
      _expire(generation);
      return;
    }
    try {
      final session = _session!;
      final result = await _withDeadline(
        auth.poll(session, _cancel!),
        _cancel!,
      );
      if (!_current(generation)) return;
      status = result.status;
      if (status == QrStatus.verifying) {
        notifyListeners();
        final account = await _withDeadline(
          auth.verify(session, _cancel!),
          _cancel!,
        );
        if (!_current(generation)) return;
        // Once disk commit begins, keep this modal open until it finishes.
        _committing = true;
        notifyListeners();
        try {
          await auth.client.cookies.replaceSession(
            result.cookies,
            refreshToken: result.refreshToken,
          );
          if (!_current(generation)) return;
          onAuthenticated(account);
          status = QrStatus.success;
        } finally {
          _committing = false;
        }
        _stop();
        notifyListeners();
      } else if (status == QrStatus.expired) {
        _stop();
        notifyListeners();
      } else {
        notifyListeners();
        _schedule(generation);
      }
    } catch (error) {
      _failed(generation, error);
    }
  }

  void _failed(int generation, Object failure) {
    if (!_current(generation)) return;
    error = failure;
    status = QrStatus.error;
    _stop(keepExpiry: hasValidQr);
    notifyListeners();
  }

  Future<T> _withDeadline<T>(Future<T> request, CancelToken token) async {
    final timeout = Completer<T>();
    final timer = Timer(requestTimeout, () {
      timeout.completeError(TimeoutException('获取二维码超时，请检查网络'));
      token.cancel('QR request timed out');
    });
    _requestTimer = timer;
    try {
      return await Future.any([request, timeout.future]);
    } finally {
      timer.cancel();
      if (identical(_requestTimer, timer)) _requestTimer = null;
    }
  }

  void _expire(int generation) {
    if (!_current(generation) || _committing) return;
    _generation++;
    status = QrStatus.expired;
    _stop();
    notifyListeners();
  }

  void _stop({bool keepExpiry = false}) {
    if (!keepExpiry) {
      _expiryTimer?.cancel();
      _expiryTimer = null;
    }
    _requestTimer?.cancel();
    _requestTimer = null;
    _timer?.cancel();
    _timer = null;
    _cancel?.cancel();
    _cancel = null;
    _session?.close();
    _session = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _stop();
    super.dispose();
  }
}
