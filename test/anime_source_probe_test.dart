import 'dart:async';
import 'dart:io';

import 'package:bilipure/features/anime/engine/anime_http_client.dart';
import 'package:bilipure/features/anime/engine/anime_source_latency_probe.dart';
import 'package:bilipure/features/anime/engine/anime_source_store.dart';
import 'package:bilipure/features/anime/models/anime_source.dart';
import 'package:bilipure/features/anime/models/anime_source_probe.dart';
import 'package:bilipure/features/anime/state/anime_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoSyncAnimeSourceStore extends AnimeSourceStore {
  _NoSyncAnimeSourceStore({super.directory});

  @override
  Future<AnimeSourceSyncResult> sync({
    required String primaryUrl,
    required String fallbackUrl,
    required AnimeSourceCache current,
  }) async => AnimeSourceSyncResult(
    notModified: true,
    fromFallback: false,
    sources: current.sources,
    etag: current.etag,
    updatedAt: current.updatedAt,
    checkedAt: DateTime.now(),
  );
}

class _ControlledLatencyProbe extends AnimeSourceLatencyProbe {
  final Map<String, List<Completer<AnimeSourceProbeState>>> attempts = {};

  @override
  Future<AnimeSourceProbeState> probe(
    AnimeHttpClient client,
    AnimeSource source,
  ) {
    final completer = Completer<AnimeSourceProbeState>();
    attempts.putIfAbsent(source.id, () => []).add(completer);
    return completer.future;
  }

  void complete(String sourceId, AnimeSourceProbeState state, {int index = 0}) {
    final completer = attempts[sourceId]![index];
    if (!completer.isCompleted) completer.complete(state);
  }

  int attemptCount(String sourceId) => attempts[sourceId]?.length ?? 0;
}

AnimeSource _source(String id, {String? name}) => AnimeSource(
  id: id,
  name: name ?? id,
  type: AnimeSourceType.maccmsJson,
  apiUrl: 'https://$id.example/api.php/provide/vod/',
);

Future<void> _pumpAsync() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

void _expectSortedInvariant(AnimeSourcesState state) {
  final order = <String, int>{
    for (var index = 0; index < state.sources.length; index++)
      state.sources[index].id: state.sourceOrder.isEmpty
          ? index
          : state.sourceOrder.indexOf(state.sources[index].id),
  };
  final probes = [
    for (final source in state.sources) state.probeStateOf(source.id),
  ];
  int rank(AnimeSourceProbeState probe) => switch (probe) {
    AnimeSourceProbeReachable() => 0,
    AnimeSourceProbeProbing() => 1,
    AnimeSourceProbeIdle() => 2,
    AnimeSourceProbeFailed() => 3,
  };

  for (var index = 1; index < probes.length; index++) {
    final prev = probes[index - 1];
    final next = probes[index];
    expect(
      rank(prev),
      lessThanOrEqualTo(rank(next)),
      reason: 'rows must be reachable -> probing -> idle -> failed',
    );
    if (prev is AnimeSourceProbeReachable && next is AnimeSourceProbeReachable) {
      expect(prev.latencyMs, lessThanOrEqualTo(next.latencyMs));
    } else if (rank(prev) == rank(next)) {
      final prevOrder = order[state.sources[index - 1].id]!;
      final nextOrder = order[state.sources[index].id]!;
      final prevId = state.sources[index - 1].id;
      final nextId = state.sources[index].id;
      expect(
        prevOrder < nextOrder ||
            (prevOrder == nextOrder && prevId.compareTo(nextId) <= 0),
        isTrue,
        reason: 'same-tier rows must keep canonical order',
      );
    }
  }
}

void main() {
  test(
    'streams four probe results immediately in deterministic latency order',
    () async {
      final tempDir = Directory.systemTemp.createTempSync(
        'kirami_probe_stream_',
      );
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final store = _NoSyncAnimeSourceStore(directory: tempDir);
      await store.saveCache(
        AnimeSourceCache(
          sources: [
            _source('slow', name: '慢源'),
            _source('fast', name: '快源'),
            _source('timeout', name: '超时源'),
            _source('medium', name: '中源'),
          ],
        ),
      );
      final probe = _ControlledLatencyProbe();
      final container = ProviderContainer(
        overrides: [
          animeSourceStoreProvider.overrideWithValue(store),
          animeSourceLatencyProbeProvider.overrideWithValue(probe),
        ],
      );
      addTearDown(container.dispose);
      final keepAlive = container.listen(animeSourcesProvider, (_, _) {});
      addTearDown(keepAlive.close);
      await container.read(animeSourcesProvider.future);
      await _pumpAsync();

      final emissions = <AnimeSourcesState>[];
      final listener = container.listen(animeSourcesProvider, (_, next) {
        final state = next.asData?.value;
        if (state != null) emissions.add(state);
      });
      addTearDown(listener.close);

      final notifier = container.read(animeSourcesProvider.notifier);
      final run = notifier.testLatency();
      await _pumpAsync();
      expect(emissions, hasLength(1));
      var current = emissions.last;
      expect(current.testing, isTrue);
      expect(current.probeTotal, 4);
      expect(current.probeCompleted, 0);
      expect(current.sources.map((source) => source.id), [
        'slow',
        'fast',
        'timeout',
        'medium',
      ]);
      for (final id in ['slow', 'fast', 'timeout', 'medium']) {
        expect(probe.attemptCount(id), 1);
        expect(current.probeStateOf(id), isA<AnimeSourceProbeProbing>());
      }
      _expectSortedInvariant(current);

      Future<void> finish(
        String sourceId,
        AnimeSourceProbeState result,
        List<String> expectedOrder,
        int expectedCompleted,
      ) async {
        final beforeCount = emissions.length;
        probe.complete(sourceId, result);
        await _pumpAsync();
        expect(emissions, hasLength(beforeCount + 1));
        current = emissions.last;
        expect(current.sources.map((source) => source.id), expectedOrder);
        expect(current.probeStateOf(sourceId), result);
        expect(current.probeCompleted, expectedCompleted);
        expect(current.testing, isTrue);
        _expectSortedInvariant(current);
      }

      // Out-of-order completion: medium, timeout failure, fast, slow.
      await finish(
        'medium',
        const AnimeSourceProbeState.reachable(180),
        ['medium', 'slow', 'fast', 'timeout'],
        1,
      );
      await finish(
        'timeout',
        const AnimeSourceProbeState.failed(
          probeError: 'timeout',
          probeDetail: '请求超时',
        ),
        ['medium', 'slow', 'fast', 'timeout'],
        2,
      );
      await finish(
        'fast',
        const AnimeSourceProbeState.reachable(50),
        ['fast', 'medium', 'slow', 'timeout'],
        3,
      );

      final beforeLast = emissions.length;
      probe.complete('slow', const AnimeSourceProbeState.reachable(400));
      await _pumpAsync();
      expect(emissions, hasLength(beforeLast + 1));
      current = emissions.last;
      expect(current.testing, isFalse);
      expect(current.sources.map((source) => source.id), [
        'fast',
        'medium',
        'slow',
        'timeout',
      ]);
      expect(current.sources.map((source) => source.latencyMs), [
        50,
        180,
        400,
        AnimeSource.latencyTimeout,
      ]);
      expect(current.probeStateOf('timeout'), isA<AnimeSourceProbeFailed>());
      _expectSortedInvariant(current);
      await run;

      final cache = await store.loadCache();
      expect(cache.sources.map((source) => source.id), [
        'fast',
        'medium',
        'slow',
        'timeout',
      ]);
    },
  );

  test('restarting a probe discards late callbacks from the old epoch', () async {
    final tempDir = Directory.systemTemp.createTempSync('kirami_probe_epoch_');
    addTearDown(() => tempDir.deleteSync(recursive: true));
    final store = _NoSyncAnimeSourceStore(directory: tempDir);
    await store.saveCache(
      AnimeSourceCache(sources: [_source('a'), _source('b')]),
    );
    final probe = _ControlledLatencyProbe();
    final container = ProviderContainer(
      overrides: [
        animeSourceStoreProvider.overrideWithValue(store),
        animeSourceLatencyProbeProvider.overrideWithValue(probe),
      ],
    );
    addTearDown(container.dispose);
    final keepAlive = container.listen(animeSourcesProvider, (_, _) {});
    addTearDown(keepAlive.close);
    await container.read(animeSourcesProvider.future);
    await _pumpAsync();

    final emissions = <AnimeSourcesState>[];
    final listener = container.listen(animeSourcesProvider, (_, next) {
      final state = next.asData?.value;
      if (state != null) emissions.add(state);
    });
    addTearDown(listener.close);
    final notifier = container.read(animeSourcesProvider.notifier);

    final firstRun = notifier.testLatency();
    await _pumpAsync();
    probe.complete('a', const AnimeSourceProbeState.reachable(90));
    await _pumpAsync();
    expect(emissions.last.probeStateOf('a'), const AnimeSourceProbeState.reachable(90));

    final secondRun = notifier.testLatency();
    await _pumpAsync();
    final secondStart = emissions.last;
    expect(secondStart.testing, isTrue);
    expect(secondStart.probeTotal, 2);
    expect(secondStart.probeCompleted, 0);
    expect(secondStart.sources.map((source) => source.id), ['a', 'b']);
    expect(secondStart.probeStateOf('a'), isA<AnimeSourceProbeProbing>());
    expect(secondStart.probeStateOf('b'), isA<AnimeSourceProbeProbing>());
    expect(probe.attemptCount('a'), 2);
    expect(probe.attemptCount('b'), 2);

    final emissionsBeforeLate = emissions.length;
    probe.complete('b', const AnimeSourceProbeState.reachable(10), index: 0);
    await _pumpAsync();
    await firstRun;
    expect(emissions, hasLength(emissionsBeforeLate));
    expect(emissions.last.probeStateOf('b'), isA<AnimeSourceProbeProbing>());
    expect(emissions.last.testing, isTrue);
    expect(emissions.last.probeCompleted, 0);

    probe.complete('a', const AnimeSourceProbeState.reachable(200), index: 1);
    await _pumpAsync();
    expect(emissions.last.sources.map((source) => source.id), ['a', 'b']);
    expect(emissions.last.probeStateOf('a'), const AnimeSourceProbeState.reachable(200));
    probe.complete('b', const AnimeSourceProbeState.reachable(20), index: 1);
    await _pumpAsync();
    await secondRun;

    final finalState = container.read(animeSourcesProvider).requireValue;
    expect(finalState.testing, isFalse);
    expect(finalState.sources.map((source) => source.id), ['b', 'a']);
    expect(finalState.sources.map((source) => source.latencyMs), [20, 200]);
    expect(finalState.probeStateOf('a'), const AnimeSourceProbeState.reachable(200));
    expect(finalState.probeStateOf('b'), const AnimeSourceProbeState.reachable(20));
    _expectSortedInvariant(finalState);
  });

  test('toggling a source cancels probing and ignores old results', () async {
    final tempDir = Directory.systemTemp.createTempSync('kirami_probe_cancel_');
    addTearDown(() => tempDir.deleteSync(recursive: true));
    final store = _NoSyncAnimeSourceStore(directory: tempDir);
    await store.saveCache(
      AnimeSourceCache(sources: [_source('a'), _source('b')]),
    );
    final probe = _ControlledLatencyProbe();
    final container = ProviderContainer(
      overrides: [
        animeSourceStoreProvider.overrideWithValue(store),
        animeSourceLatencyProbeProvider.overrideWithValue(probe),
      ],
    );
    addTearDown(container.dispose);
    final keepAlive = container.listen(animeSourcesProvider, (_, _) {});
    addTearDown(keepAlive.close);
    await container.read(animeSourcesProvider.future);
    await _pumpAsync();

    final notifier = container.read(animeSourcesProvider.notifier);
    final run = notifier.testLatency();
    await _pumpAsync();
    probe.complete('a', const AnimeSourceProbeState.reachable(70));
    await _pumpAsync();
    await notifier.setEnabled('a', false);
    await _pumpAsync();

    var state = container.read(animeSourcesProvider).requireValue;
    expect(state.testing, isFalse);
    expect(state.isEnabled('a'), isFalse);
    expect(state.probeStateOf('a'), const AnimeSourceProbeState.reachable(70));
    expect(state.probeStateOf('b'), isA<AnimeSourceProbeIdle>());

    probe.complete('b', const AnimeSourceProbeState.reachable(5), index: 0);
    await _pumpAsync();
    await run;
    state = container.read(animeSourcesProvider).requireValue;
    expect(state.testing, isFalse);
    expect(state.probeStateOf('b'), isA<AnimeSourceProbeIdle>());
    expect(
      state.sources.singleWhere((source) => source.id == 'b').latencyMs,
      AnimeSource.latencyUnmeasured,
    );
    expect(state.sources.singleWhere((source) => source.id == 'a').latencyMs, 70);
  });

  test('discarding on exit drops old callbacks before deferred cancel', () async {
    final tempDir = Directory.systemTemp.createTempSync('kirami_probe_exit_');
    addTearDown(() => tempDir.deleteSync(recursive: true));
    final store = _NoSyncAnimeSourceStore(directory: tempDir);
    await store.saveCache(
      AnimeSourceCache(sources: [_source('a'), _source('b')]),
    );
    final probe = _ControlledLatencyProbe();
    final container = ProviderContainer(
      overrides: [
        animeSourceStoreProvider.overrideWithValue(store),
        animeSourceLatencyProbeProvider.overrideWithValue(probe),
      ],
    );
    addTearDown(container.dispose);
    final keepAlive = container.listen(animeSourcesProvider, (_, _) {});
    addTearDown(keepAlive.close);
    await container.read(animeSourcesProvider.future);
    await _pumpAsync();

    final notifier = container.read(animeSourcesProvider.notifier);
    final run = notifier.testLatency();
    await _pumpAsync();
    probe.complete('a', const AnimeSourceProbeState.reachable(70));
    await _pumpAsync();
    final emissionsBeforeExit = container.read(animeSourcesProvider).requireValue;
    expect(emissionsBeforeExit.probeCompleted, 1);

    // Dispose cannot mutate providers synchronously; discard must already
    // make the old worker's late result a no-op.
    notifier.discardLatencyTest();
    probe.complete('b', const AnimeSourceProbeState.reachable(5), index: 0);
    await _pumpAsync();
    await run;

    var state = container.read(animeSourcesProvider).requireValue;
    expect(identical(state, emissionsBeforeExit), isTrue);
    expect(state.probeStateOf('b'), isA<AnimeSourceProbeProbing>());
    expect(
      state.sources.singleWhere((source) => source.id == 'b').latencyMs,
      AnimeSource.latencyUnmeasured,
    );

    notifier.cancelLatencyTest();
    state = container.read(animeSourcesProvider).requireValue;
    expect(state.testing, isFalse);
    expect(state.probeStateOf('a'), const AnimeSourceProbeState.reachable(70));
    expect(state.probeStateOf('b'), isA<AnimeSourceProbeIdle>());
    _expectSortedInvariant(state);

    final cache = await store.loadCache();
    expect(
      cache.sources.every((source) => source.latencyMs == AnimeSource.latencyUnmeasured),
      isTrue,
    );
  });
}
