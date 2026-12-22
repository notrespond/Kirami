import '../models/anime_source.dart';

/// Runtime health of a PiliPala source. This is deliberately **not** persisted:
/// it describes the current app session only and must not overwrite the cloud
/// source cache.
class AnimeSourceHealth {
  const AnimeSourceHealth({
    this.consecutiveFailures = 0,
    this.lastFailureAt,
    this.cooldownUntil,
    this.lastSuccessAt,
  });

  final int consecutiveFailures;
  final DateTime? lastFailureAt;
  final DateTime? cooldownUntil;
  final DateTime? lastSuccessAt;

  bool isCoolingDown(DateTime now) =>
      cooldownUntil != null && cooldownUntil!.isAfter(now);

  AnimeSourceHealth succeeded(DateTime now) => AnimeSourceHealth(
    consecutiveFailures: 0,
    lastFailureAt: lastFailureAt,
    lastSuccessAt: now,
  );

  AnimeSourceHealth failed(
    DateTime now, {
    required int failureThreshold,
    required Duration cooldown,
  }) {
    final count = consecutiveFailures + 1;
    return AnimeSourceHealth(
      consecutiveFailures: count,
      lastFailureAt: now,
      cooldownUntil: count >= failureThreshold
          ? now.add(cooldown)
          : cooldownUntil,
      lastSuccessAt: lastSuccessAt,
    );
  }
}

/// Callback surface used by the parser without importing Riverpod.
abstract interface class AnimeSourceHealthSink {
  void recordSuccess(String sourceId);

  void recordFailure(String sourceId);
}

/// Orders sources by "recently healthy + low latency" while keeping the
/// original order as the final tie-breaker.
///
/// Sources in cooldown remain enabled and selectable; they are only moved to
/// the end so automatic fallback does not keep hitting a known-bad source.
List<AnimeSource> rankAnimeSources(
  List<AnimeSource> sources,
  Map<String, AnimeSourceHealth> health,
  DateTime now, {
  bool sniffEnabled = true,
}) {
  final indexed = sources.asMap().entries.toList();
  indexed.sort((a, b) {
    final healthA = health[a.value.id];
    final healthB = health[b.value.id];
    final coolingA = healthA?.isCoolingDown(now) ?? false;
    final coolingB = healthB?.isCoolingDown(now) ?? false;
    if (coolingA != coolingB) return coolingA ? 1 : -1;
    if (coolingA && coolingB) {
      final untilA = healthA?.cooldownUntil;
      final untilB = healthB?.cooldownUntil;
      if (untilA != null && untilB != null && untilA != untilB) {
        return untilA.compareTo(untilB);
      }
    }
    // When dynamic sniffing is off, preferring pure-HTTP sources keeps the
    // automatic fallback from spending its budget on sources that can only
    // work through the disabled WebView tier.
    final sniffA = !sniffEnabled && a.value.stream.strategy == 'webview_sniff';
    final sniffB = !sniffEnabled && b.value.stream.strategy == 'webview_sniff';
    if (sniffA != sniffB) return sniffA ? 1 : -1;
    final latencyA = _latencyRank(a.value.latencyMs);
    final latencyB = _latencyRank(b.value.latencyMs);
    if (latencyA != latencyB) return latencyA.compareTo(latencyB);
    final failuresA = healthA?.consecutiveFailures ?? 0;
    final failuresB = healthB?.consecutiveFailures ?? 0;
    if (failuresA != failuresB) return failuresA.compareTo(failuresB);
    return a.key.compareTo(b.key);
  });
  return [for (final entry in indexed) entry.value];
}

int _latencyRank(int latencyMs) {
  if (latencyMs > 0) return latencyMs;
  if (latencyMs == 0) return 0x3fffffff; // unmeasured
  return 0x7fffffff; // timeout / failure
}
