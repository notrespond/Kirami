import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../engine/anime_source_health.dart';

/// Runtime-only source failures/cooldowns. Restarting the app clears them;
/// this must never be written to `cached_remote_sources.json`.
final animeSourceHealthProvider =
    NotifierProvider<
      AnimeSourceHealthController,
      Map<String, AnimeSourceHealth>
    >(AnimeSourceHealthController.new);

class AnimeSourceHealthController
    extends Notifier<Map<String, AnimeSourceHealth>>
    implements AnimeSourceHealthSink {
  static const failureThreshold = 2;
  static const cooldown = Duration(minutes: 10);
  static const _maxEntries = 128;

  Timer? _expiryTimer;

  @override
  Map<String, AnimeSourceHealth> build() {
    ref.onDispose(() {
      _expiryTimer?.cancel();
      _expiryTimer = null;
    });
    return const {};
  }

  @override
  void recordSuccess(String sourceId) {
    final id = sourceId.trim();
    if (id.isEmpty) return;
    final previous = state[id];
    // A source with no recorded failures/cooldown is already fully healthy;
    // avoid rebuilding ranked-source consumers on every successful request.
    if (previous == null ||
        (previous.consecutiveFailures == 0 && previous.cooldownUntil == null)) {
      return;
    }
    final now = DateTime.now();
    final next = Map<String, AnimeSourceHealth>.of(state);
    next[id] = previous.succeeded(now);
    _publish(next);
  }

  @override
  void recordFailure(String sourceId) {
    final id = sourceId.trim();
    if (id.isEmpty) return;
    final now = DateTime.now();
    final next = Map<String, AnimeSourceHealth>.of(state);
    next[id] = (next[id] ?? const AnimeSourceHealth()).failed(
      now,
      failureThreshold: failureThreshold,
      cooldown: cooldown,
    );
    _prune(next, now);
    _publish(next);
  }

  void _publish(Map<String, AnimeSourceHealth> next) {
    state = Map<String, AnimeSourceHealth>.unmodifiable(next);
    _scheduleExpiry();
  }

  void _prune(Map<String, AnimeSourceHealth> next, DateTime now) {
    if (next.length <= _maxEntries) return;
    final removable = [
      for (final entry in next.entries)
        if (!(entry.value.isCoolingDown(now))) entry.key,
    ];
    removable.sort((a, b) {
      final left = next[a];
      final right = next[b];
      final leftAt = left?.lastFailureAt ?? left?.lastSuccessAt;
      final rightAt = right?.lastFailureAt ?? right?.lastSuccessAt;
      if (leftAt == null) return -1;
      if (rightAt == null) return 1;
      return leftAt.compareTo(rightAt);
    });
    for (final id in removable) {
      if (next.length <= _maxEntries) break;
      next.remove(id);
    }
  }

  /// Rebuilds the state map when the earliest cooldown expires so consumers
  /// re-rank without polling. Only one timer is kept alive.
  void _scheduleExpiry() {
    _expiryTimer?.cancel();
    _expiryTimer = null;
    final now = DateTime.now();
    DateTime? earliest;
    for (final health in state.values) {
      final until = health.cooldownUntil;
      if (until == null || !until.isAfter(now)) continue;
      if (earliest == null || until.isBefore(earliest)) earliest = until;
    }
    if (earliest == null) return;
    final delay = earliest.difference(now) + const Duration(milliseconds: 50);
    _expiryTimer = Timer(delay, () {
      if (!ref.mounted) return;
      state = Map<String, AnimeSourceHealth>.unmodifiable(Map.of(state));
      _scheduleExpiry();
    });
  }
}
