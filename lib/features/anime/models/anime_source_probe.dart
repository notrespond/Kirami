import 'anime_source.dart';

/// Explicit per-source latency-probe state.
///
/// The sealed variants keep idle, in-flight, reachable and failed sources
/// mutually exclusive, so UI and ordering code never infer state from a
/// combination of nullable latency fields and global flags.
sealed class AnimeSourceProbeState {
  const AnimeSourceProbeState();

  const factory AnimeSourceProbeState.idle() = AnimeSourceProbeIdle;
  const factory AnimeSourceProbeState.probing() = AnimeSourceProbeProbing;
  const factory AnimeSourceProbeState.reachable(int latencyMs) =
      AnimeSourceProbeReachable;
  const factory AnimeSourceProbeState.failed({
    String probeError,
    String probeDetail,
  }) = AnimeSourceProbeFailed;

  bool get isProbing => this is AnimeSourceProbeProbing;

  /// Reconstructs the explicit state from cached/persisted latency fields.
  factory AnimeSourceProbeState.fromSource(AnimeSource source) {
    if (source.latencyMs > 0) {
      return AnimeSourceProbeState.reachable(source.latencyMs);
    }
    if (source.latencyMs < 0) {
      return AnimeSourceProbeState.failed(
        probeError: source.probeError,
        probeDetail: source.probeDetail,
      );
    }
    return const AnimeSourceProbeState.idle();
  }

  /// Persisted latency value compatible with the existing cache protocol.
  int get latencyMs => switch (this) {
    AnimeSourceProbeIdle() => AnimeSource.latencyUnmeasured,
    AnimeSourceProbeProbing() => AnimeSource.latencyUnmeasured,
    AnimeSourceProbeReachable(:final latencyMs) => latencyMs,
    AnimeSourceProbeFailed() => AnimeSource.latencyTimeout,
  };

  String get probeError => switch (this) {
    AnimeSourceProbeFailed(:final probeError) => probeError,
    _ => '',
  };

  String get probeDetail => switch (this) {
    AnimeSourceProbeFailed(:final probeDetail) => probeDetail,
    _ => '',
  };
}

final class AnimeSourceProbeIdle extends AnimeSourceProbeState {
  const AnimeSourceProbeIdle();
}

final class AnimeSourceProbeProbing extends AnimeSourceProbeState {
  const AnimeSourceProbeProbing();
}

final class AnimeSourceProbeReachable extends AnimeSourceProbeState {
  const AnimeSourceProbeReachable(this.latencyMs) : assert(latencyMs > 0);

  @override
  final int latencyMs;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AnimeSourceProbeReachable && other.latencyMs == latencyMs;

  @override
  int get hashCode => Object.hash(AnimeSourceProbeReachable, latencyMs);
}

final class AnimeSourceProbeFailed extends AnimeSourceProbeState {
  const AnimeSourceProbeFailed({
    this.probeError = '',
    this.probeDetail = '',
  });

  @override
  final String probeError;

  @override
  final String probeDetail;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AnimeSourceProbeFailed &&
          other.probeError == probeError &&
          other.probeDetail == probeDetail;

  @override
  int get hashCode =>
      Object.hash(AnimeSourceProbeFailed, probeError, probeDetail);
}

/// Progress snapshot for one concrete latency-test batch.
class AnimeProbeProgress {
  const AnimeProbeProgress({
    required this.epoch,
    required this.total,
    required this.completed,
  });

  final int epoch;
  final int total;
  final int completed;

  bool get isRunning => completed < total;

  AnimeProbeProgress advanced() => AnimeProbeProgress(
    epoch: epoch,
    total: total,
    completed: completed < total ? completed + 1 : total,
  );
}

/// Shared deterministic ordering comparator for source-manager display.
///
/// Order: reachable (latency ascending) -> probing -> idle -> failed.
/// Sources in the same tier preserve their canonical [sourceOrder]; source ID
/// is the final deterministic tie-breaker when no canonical order exists.
int compareAnimeSourcesForProbe(
  AnimeSource a,
  AnimeSource b, {
  required AnimeSourceProbeState probeA,
  required AnimeSourceProbeState probeB,
  int? orderA,
  int? orderB,
}) {
  final rankDiff = _probeRank(probeA).compareTo(_probeRank(probeB));
  if (rankDiff != 0) return rankDiff;
  if (probeA is AnimeSourceProbeReachable &&
      probeB is AnimeSourceProbeReachable) {
    final latencyDiff = probeA.latencyMs.compareTo(probeB.latencyMs);
    if (latencyDiff != 0) return latencyDiff;
  }
  if (orderA != null && orderB != null && orderA != orderB) {
    return orderA.compareTo(orderB);
  }
  return a.id.compareTo(b.id);
}

int _probeRank(AnimeSourceProbeState state) => switch (state) {
  AnimeSourceProbeReachable() => 0,
  AnimeSourceProbeProbing() => 1,
  AnimeSourceProbeIdle() => 2,
  AnimeSourceProbeFailed() => 3,
};

/// Sorts sources with the single comparator above. [sourceOrder] is the
/// canonical pre-sort ID order; it is preserved across streaming updates so
/// probing/failed rows and equal-latency rows never jitter.
List<AnimeSource> sortAnimeSourcesByProbe(
  Iterable<AnimeSource> sources,
  Map<String, AnimeSourceProbeState> probeStates, {
  List<String> sourceOrder = const [],
}) {
  final orderIndex = <String, int>{
    for (var index = 0; index < sourceOrder.length; index++)
      sourceOrder[index]: index,
  };
  final indexed = <({int index, AnimeSource source})>[
    for (final (index, source) in sources.indexed)
      (index: index, source: source),
  ];
  indexed.sort((left, right) {
    final leftProbe =
        probeStates[left.source.id] ??
        AnimeSourceProbeState.fromSource(left.source);
    final rightProbe =
        probeStates[right.source.id] ??
        AnimeSourceProbeState.fromSource(right.source);
    final compared = compareAnimeSourcesForProbe(
      left.source,
      right.source,
      probeA: leftProbe,
      probeB: rightProbe,
      orderA: orderIndex[left.source.id],
      orderB: orderIndex[right.source.id],
    );
    return compared != 0 ? compared : left.index.compareTo(right.index);
  });
  return [for (final entry in indexed) entry.source];
}

String formatAnimeProbeLabel(
  AnimeSourceProbeState state, {
  bool isLocalCustom = false,
}) => switch (state) {
  AnimeSourceProbeReachable(:final latencyMs) => '${latencyMs}ms',
  AnimeSourceProbeProbing() => '测速中',
  AnimeSourceProbeIdle() => isLocalCustom ? '本地' : '未测速',
  AnimeSourceProbeFailed(:final probeError) => formatAnimeLatencyLabel(
    AnimeSource.latencyTimeout,
    probeError: probeError,
  ),
};
