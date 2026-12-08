import 'package:bilipure/features/anime/engine/anime_prefetch_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 11, 27, 12);

  AnimePrefetchAction decide({
    required Duration position,
    Duration duration = const Duration(minutes: 20),
    bool isNewEpisode = true,
    bool refreshed = false,
    DateTime? prefetchedAt,
    DateTime? failedAt,
    bool inFlight = false,
    bool ready = true,
    bool completed = false,
    bool hasError = false,
    bool busy = false,
    bool hasNext = true,
  }) => decideAnimePrefetch(
    position: position,
    duration: duration,
    isNewEpisode: isNewEpisode,
    refreshed: refreshed,
    prefetchedAt: prefetchedAt,
    failedAt: failedAt,
    now: now,
    inFlight: inFlight,
    ready: ready,
    completed: completed,
    hasError: hasError,
    busy: busy,
    hasNext: hasNext,
  );

  test('waits for 75% or the last three minutes', () {
    expect(
      decide(position: const Duration(minutes: 10)),
      AnimePrefetchAction.none,
    );
    expect(
      decide(position: const Duration(minutes: 15)),
      AnimePrefetchAction.fetch,
    );
    expect(
      decide(position: const Duration(minutes: 17)),
      AnimePrefetchAction.fetch,
    );
    expect(
      decide(position: Duration.zero, duration: const Duration(minutes: 2)),
      AnimePrefetchAction.fetch,
    );
  });

  test('does nothing while not ready, completed, busy or failed', () {
    expect(
      decide(position: const Duration(minutes: 15), ready: false),
      AnimePrefetchAction.none,
    );
    expect(
      decide(position: const Duration(minutes: 15), completed: true),
      AnimePrefetchAction.none,
    );
    expect(
      decide(position: const Duration(minutes: 15), busy: true),
      AnimePrefetchAction.none,
    );
    expect(
      decide(position: const Duration(minutes: 15), hasError: true),
      AnimePrefetchAction.none,
    );
    expect(
      decide(position: const Duration(minutes: 15), hasNext: false),
      AnimePrefetchAction.none,
    );
    expect(
      decide(
        position: const Duration(minutes: 15),
        failedAt: now.subtract(const Duration(seconds: 10)),
      ),
      AnimePrefetchAction.none,
    );
    expect(
      decide(
        position: const Duration(minutes: 15),
        failedAt: now.subtract(const Duration(seconds: 31)),
      ),
      AnimePrefetchAction.fetch,
    );
  });

  test('refreshes a prefetched snapshot only near the end', () {
    final prefetchedAt = now.subtract(const Duration(minutes: 5));
    expect(
      decide(
        position: const Duration(minutes: 17),
        isNewEpisode: false,
        prefetchedAt: prefetchedAt,
      ),
      AnimePrefetchAction.refresh,
    );
    expect(
      decide(
        position: const Duration(minutes: 17),
        isNewEpisode: false,
        prefetchedAt: now.subtract(const Duration(minutes: 1)),
      ),
      AnimePrefetchAction.none,
    );
    expect(
      decide(
        position: const Duration(minutes: 17),
        isNewEpisode: false,
        prefetchedAt: prefetchedAt,
        refreshed: true,
      ),
      AnimePrefetchAction.none,
    );
    expect(
      decide(
        position: const Duration(minutes: 17),
        isNewEpisode: false,
        prefetchedAt: prefetchedAt,
        inFlight: true,
      ),
      AnimePrefetchAction.none,
    );
  });
}
