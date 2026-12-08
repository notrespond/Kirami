/// Decision for the next-episode playlist prefetcher.
enum AnimePrefetchAction {
  /// No prefetch should run now.
  none,

  /// Resolve the next episode and warm its playlist snapshot.
  fetch,

  /// Re-fetch only the playlist snapshot because the previous one is close to
  /// the 2-minute TTL while the episode is still playing.
  refresh,
}

/// Pure trigger policy for next-episode prefetching.
///
/// The stream cache and playlist snapshot TTLs are 4 minutes. Prefetching at
/// exactly 75% can therefore be too early for a long episode; [refresh] keeps
/// the snapshot warm once the remaining time drops below three minutes.
AnimePrefetchAction decideAnimePrefetch({
  required Duration position,
  required Duration duration,
  required bool isNewEpisode,
  required bool refreshed,
  required DateTime? prefetchedAt,
  required DateTime? failedAt,
  required DateTime now,
  required bool inFlight,
  required bool ready,
  required bool completed,
  required bool hasError,
  required bool busy,
  required bool hasNext,
}) {
  if (!ready || completed || hasError || busy || !hasNext) {
    return AnimePrefetchAction.none;
  }
  if (duration <= Duration.zero) return AnimePrefetchAction.none;
  final remaining = duration - position;
  final reachedThreshold =
      position.inMilliseconds * 100 >= duration.inMilliseconds * 75 ||
      remaining <= const Duration(minutes: 3);
  if (!reachedThreshold) return AnimePrefetchAction.none;
  if (inFlight) return AnimePrefetchAction.none;
  if (failedAt != null &&
      now.difference(failedAt) < const Duration(seconds: 30)) {
    return AnimePrefetchAction.none;
  }
  if (isNewEpisode) return AnimePrefetchAction.fetch;
  final needsRefresh =
      remaining <= const Duration(minutes: 3) &&
      !refreshed &&
      prefetchedAt != null &&
      now.difference(prefetchedAt) >= const Duration(minutes: 2);
  return needsRefresh ? AnimePrefetchAction.refresh : AnimePrefetchAction.none;
}
