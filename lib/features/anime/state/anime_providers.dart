import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/player/bili_pgc_playback_service.dart';
import '../../../core/player/bili_playback_service.dart';
import '../../../providers/app_providers.dart';
import '../../../providers/app_settings_provider.dart';
import '../danmaku/anime_danmaku_service.dart';
import '../engine/anime_http_client.dart';
import '../engine/anime_source_endpoints.dart';
import '../engine/anime_source_health.dart';
import '../engine/anime_source_latency_probe.dart';
import '../engine/anime_source_parser.dart';
import '../engine/anime_source_store.dart';
import '../engine/http_stream_resolver.dart';
import '../engine/webview_sniff_resolver.dart';
import '../metadata/anime_metadata_provider.dart';
import '../metadata/bangumi_metadata_provider.dart';
import '../metadata/bili_season_service.dart';
import '../metadata/pili_bili_pgc_adapter.dart';
import '../models/anime_item.dart';
import '../models/anime_source.dart';
import '../models/anime_source_probe.dart';
import '../models/anime_watch_progress.dart';
import '../models/bangumi_character_detail.dart';
import 'anime_progress_store.dart';
import 'anime_search_grouping.dart';
import 'anime_source_health_provider.dart';

final animeHttpClientProvider = Provider<AnimeHttpClient>(
  (ref) => AnimeHttpClient(),
);

final animeSourceStoreProvider = Provider<AnimeSourceStore>(
  (ref) => AnimeSourceStore(client: ref.watch(animeHttpClientProvider)),
);

final animeSourceLatencyProbeProvider = Provider<AnimeSourceLatencyProbe>(
  (ref) => const AnimeSourceLatencyProbe(),
);

final animeProgressStoreProvider = Provider<AnimeProgressStore>(
  (ref) => AnimeProgressStore(),
);

final animeSourceParserProvider = Provider<AnimeSourceParser>((ref) {
  final client = ref.watch(animeHttpClientProvider);
  final sniffEnabled = ref.watch(
    appSettingsProvider.select((value) => value.animeWebViewSniffEnabled),
  );
  if (!sniffEnabled) {
    // Turning the experimental setting off must also release the persistent
    // hidden WebView, not just stop using it.
    WebViewSniffResolver.disposeSharedEngine();
  }
  return AnimeSourceParser(
    client,
    resolver: TieredStreamResolver(
      http: HttpStreamResolver(client),
      sniff: WebViewSniffResolver(client),
      sniffEnabled: sniffEnabled,
    ),
    health: ref.read(animeSourceHealthProvider.notifier),
  );
});

/// Bilibili PGC metadata. Danmaku matching must always use this provider,
/// even while the user has switched the timeline/index to Bangumi.
final biliAnimeCatalogProvider = FutureProvider<AnimeMetadataProvider>((
  ref,
) async {
  final client = await ref.watch(networkProvider.future);
  return BiliPgcMetadataProvider(client);
});

/// Bangumi metadata is also used by detail pages when the user has not
/// switched the timeline/index to Bangumi.
final bangumiAnimeCatalogProvider = FutureProvider<AnimeMetadataProvider>((
  ref,
) async {
  final settings = ref.watch(
    appSettingsProvider.select(
      (value) => (
        value.animeBangumiApiBaseUrl,
        value.animeBangumiImageBaseUrl,
        value.animeBangumiProxy,
      ),
    ),
  );
  final catalog = BangumiMetadataProvider(
    apiBaseUrl: settings.$1,
    imageBaseUrl: settings.$2,
    proxy: settings.$3,
  );
  ref.onDispose(catalog.close);
  return catalog;
});

/// Timeline/index metadata. Switching sources only affects the catalog views;
/// playback and danmaku keep their existing providers.
final animeCatalogProvider = FutureProvider<AnimeMetadataProvider>((ref) async {
  final bangumiEnabled = ref.watch(
    appSettingsProvider.select((value) => value.animeBangumiEnabled),
  );
  if (bangumiEnabled) {
    return ref.watch(bangumiAnimeCatalogProvider.future);
  }
  return ref.watch(biliAnimeCatalogProvider.future);
});

final animeTimelineProvider =
    FutureProvider.autoDispose<List<AnimeTimelineDay>>((ref) async {
      final catalog = await ref.watch(animeCatalogProvider.future);
      return catalog.fetchTimeline();
    });

final animeDanmakuServiceProvider = FutureProvider<AnimeDanmakuService>((
  ref,
) async {
  final client = await ref.watch(networkProvider.future);
  final catalog = await ref.watch(biliAnimeCatalogProvider.future);
  return AnimeDanmakuService(
    catalog: catalog,
    seasons: BiliSeasonService(client),
    playback: BiliPlaybackService(client),
    dandanplay: DandanplayDanmakuProvider(),
  );
});

final piliBiliPgcAdapterProvider = FutureProvider<PiliBiliPgcAdapter>((
  ref,
) async {
  final client = await ref.watch(networkProvider.future);
  return PiliBiliPgcAdapter(BiliSeasonService(client));
});

final biliPgcPlaybackServiceProvider = FutureProvider<BiliPgcPlaybackService>((
  ref,
) async {
  final client = await ref.watch(networkProvider.future);
  return BiliPgcPlaybackService(client);
});

class AnimeIndexState {
  const AnimeIndexState({
    required this.items,
    required this.page,
    required this.hasMore,
    this.loadingMore = false,
    this.error,
  });

  final List<AnimeItem> items;
  final int page;
  final bool hasMore;
  final bool loadingMore;
  final String? error;

  AnimeIndexState copyWith({
    List<AnimeItem>? items,
    int? page,
    bool? hasMore,
    bool? loadingMore,
    String? error,
    bool clearError = false,
  }) => AnimeIndexState(
    items: items ?? this.items,
    page: page ?? this.page,
    hasMore: hasMore ?? this.hasMore,
    loadingMore: loadingMore ?? this.loadingMore,
    error: clearError ? null : (error ?? this.error),
  );
}

final animeIndexProvider =
    NotifierProvider.autoDispose<AnimeIndexController, AnimeIndexState>(
      AnimeIndexController.new,
    );

class AnimeIndexController extends Notifier<AnimeIndexState> {
  bool _loading = false;
  int _generation = 0;
  AnimeMetadataProvider? _catalog;

  @override
  AnimeIndexState build() {
    ref.listen(animeCatalogProvider, (previous, next) {
      if (next.hasError) {
        _generation++;
        _loading = false;
        state = state.copyWith(loadingMore: false, error: '${next.error}');
        return;
      }
      final catalog = next.value;
      if (catalog == null) return;
      _ensureLoaded(catalog);
    });
    Future<void>.microtask(() async {
      if (!ref.mounted) return;
      try {
        _ensureLoaded(await ref.read(animeCatalogProvider.future));
      } catch (error) {
        if (!ref.mounted) return;
        state = state.copyWith(loadingMore: false, error: '$error');
      }
    });
    return const AnimeIndexState(items: [], page: 0, hasMore: true);
  }

  void _ensureLoaded(AnimeMetadataProvider catalog) {
    if (!ref.mounted || identical(catalog, _catalog)) return;
    _catalog = catalog;
    _generation++;
    _loading = false;
    state = const AnimeIndexState(items: [], page: 0, hasMore: true);
    unawaited(_load(page: 1, replace: true));
  }

  Future<void> loadMore() => _load(page: state.page + 1, replace: false);

  Future<void> refresh() => _load(page: 1, replace: true);

  Future<void> _load({required int page, required bool replace}) async {
    if (_loading || (!replace && !state.hasMore)) return;
    _loading = true;
    final generation = ++_generation;
    state = state.copyWith(loadingMore: true, clearError: true);
    try {
      final catalog = await ref.read(animeCatalogProvider.future);
      final result = await catalog.fetchIndex(page: page);
      if (!ref.mounted || generation != _generation) return;
      state = AnimeIndexState(
        items: replace ? result.items : [...state.items, ...result.items],
        page: page,
        hasMore: result.hasMore,
      );
    } catch (error) {
      if (!ref.mounted || generation != _generation) return;
      state = state.copyWith(loadingMore: false, error: '$error');
    } finally {
      if (generation == _generation) _loading = false;
    }
  }
}

class AnimeSourcesState {
  const AnimeSourcesState({
    this.sources = const [],
    this.sourceOrder = const [],
    this.probeStates = const {},
    this.probeProgress,
    this.disabledIds = const {},
    this.lastCheckedAt,
    this.updatedAt,
    this.syncing = false,
    this.cacheOnly = true,
    this.syncError,
  });

  final List<AnimeSource> sources;

  /// Canonical pre-sort order used as the deterministic tie-breaker while the
  /// display list is re-sorted after each probe result.
  final List<String> sourceOrder;
  final Map<String, AnimeSourceProbeState> probeStates;
  final AnimeProbeProgress? probeProgress;
  final Set<String> disabledIds;
  final DateTime? lastCheckedAt;
  final DateTime? updatedAt;
  final bool syncing;

  /// True while any source is actively probing in the current batch.
  bool get testing =>
      probeProgress?.isRunning == true ||
      probeStates.values.any((probe) => probe.isProbing);

  int get probeTotal => probeProgress?.total ?? 0;
  int get probeCompleted => probeProgress?.completed ?? 0;
  int get probeEpoch => probeProgress?.epoch ?? 0;

  AnimeSourceProbeState probeStateOf(String id) {
    final explicit = probeStates[id];
    if (explicit != null) return explicit;
    for (final source in sources) {
      if (source.id == id) return AnimeSourceProbeState.fromSource(source);
    }
    return const AnimeSourceProbeState.idle();
  }

  /// True while the displayed list only comes from the local cache.
  final bool cacheOnly;
  final String? syncError;

  List<AnimeSource> get enabledSources => [
    for (final source in sources)
      if (!disabledIds.contains(source.id)) source,
  ];

  int get enabledCount => enabledSources.length;

  bool isEnabled(String id) => !disabledIds.contains(id);

  AnimeSourcesState copyWith({
    List<AnimeSource>? sources,
    List<String>? sourceOrder,
    Map<String, AnimeSourceProbeState>? probeStates,
    AnimeProbeProgress? probeProgress,
    bool clearProbeProgress = false,
    Set<String>? disabledIds,
    DateTime? lastCheckedAt,
    DateTime? updatedAt,
    bool? syncing,
    bool? cacheOnly,
    String? syncError,
    bool clearSyncError = false,
  }) => AnimeSourcesState(
    sources: sources ?? this.sources,
    sourceOrder: sourceOrder ?? this.sourceOrder,
    probeStates: probeStates ?? this.probeStates,
    probeProgress: clearProbeProgress
        ? null
        : (probeProgress ?? this.probeProgress),
    disabledIds: disabledIds ?? this.disabledIds,
    lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
    updatedAt: updatedAt ?? this.updatedAt,
    syncing: syncing ?? this.syncing,
    cacheOnly: cacheOnly ?? this.cacheOnly,
    syncError: clearSyncError ? null : (syncError ?? this.syncError),
  );
}

class AnimeSourceSyncOutcome {
  const AnimeSourceSyncOutcome({
    required this.updated,
    required this.count,
    this.configured = true,
  });

  final bool updated;
  final int count;
  final bool configured;
}

final animeSourcesProvider =
    AsyncNotifierProvider<AnimeSourcesController, AnimeSourcesState>(
      AnimeSourcesController.new,
    );

class AnimeSourcesController extends AsyncNotifier<AnimeSourcesState> {
  AnimeSourceCache? _cache;
  bool _syncing = false;
  int _probeEpoch = 0;

  /// Monotonic token for the latest probe batch (including cancelled runs).
  int get probeEpoch => _probeEpoch;

  @override
  Future<AnimeSourcesState> build() async {
    ref.onDispose(() {
      _probeEpoch++;
    });
    final store = ref.read(animeSourceStoreProvider);
    final cacheFuture = store.loadCache();
    final localFuture = store.loadLocalCustom();
    final disabledFuture = store.loadDisabledIds();
    final cache = await cacheFuture;
    final local = await localFuture;
    final disabled = await disabledFuture;
    _cache = cache;
    final initial = _compose(
      cloud: cache.sources,
      local: local,
      disabled: disabled,
      lastCheckedAt: cache.lastCheckedAt,
      updatedAt: cache.updatedAt,
    );
    // Wait until Riverpod has published the cached state, otherwise the sync
    // would see AsyncLoading and return without doing anything.
    unawaited(
      Future<void>.delayed(Duration.zero, () => _syncSilently(initial)),
    );
    return initial;
  }

  Future<void> _syncSilently(AnimeSourcesState initial) async {
    if (!ref.mounted || !AnimeSourceEndpoints.isConfigured) return;
    try {
      await _runSync(manual: false, fallback: initial);
    } catch (_) {
      // Silent sync keeps the cached list; the dialog can retry manually.
    }
  }

  Future<AnimeSourceSyncOutcome> syncNow() async {
    _invalidateProbeRun();
    if (!AnimeSourceEndpoints.isConfigured) {
      return const AnimeSourceSyncOutcome(
        updated: false,
        count: 0,
        configured: false,
      );
    }
    // A failed local cache read must not block a manual cloud sync. Start from
    // an empty state and let the remote response populate it.
    return _runSync(
      manual: true,
      fallback: state.asData?.value ?? const AnimeSourcesState(),
    );
  }

  Future<AnimeSourceSyncOutcome> _runSync({
    required bool manual,
    AnimeSourcesState? fallback,
  }) async {
    if (_syncing) {
      return const AnimeSourceSyncOutcome(updated: false, count: 0);
    }
    _invalidateProbeRun();
    var before = state.asData?.value ?? fallback;
    if (before != null &&
        (before.testing || before.probeProgress != null)) {
      before = _normalizedStateWithoutProbe(before);
    }
    if (before == null) {
      return const AnimeSourceSyncOutcome(updated: false, count: 0);
    }
    _syncing = true;
    state = AsyncData(before.copyWith(syncing: true, clearSyncError: true));
    try {
      final store = ref.read(animeSourceStoreProvider);
      final cache =
          _cache ??
          AnimeSourceCache(
            sources: [
              for (final source in before.sources)
                if (!source.isLocalCustom) source,
            ],
            lastCheckedAt: before.lastCheckedAt,
            updatedAt: before.updatedAt,
          );
      final result = await store.sync(
        primaryUrl: AnimeSourceEndpoints.primaryUrl,
        fallbackUrl: AnimeSourceEndpoints.fallbackUrl,
        current: cache,
      );
      final latest = state.asData?.value ?? before;
      final cloud = result.notModified ? cache.sources : result.sources;
      _cache = AnimeSourceCache(
        sources: cloud,
        etag: result.etag,
        updatedAt: result.updatedAt ?? cache.updatedAt,
        lastCheckedAt: result.checkedAt,
      );
      if (!ref.mounted) {
        return AnimeSourceSyncOutcome(
          updated: !result.notModified,
          count: result.notModified ? 0 : result.sources.length,
        );
      }
      state = AsyncData(
        _compose(
          cloud: cloud,
          local: [
            for (final source in latest.sources)
              if (source.isLocalCustom) source,
          ],
          disabled: latest.disabledIds,
          lastCheckedAt: result.checkedAt,
          updatedAt: result.updatedAt ?? latest.updatedAt,
          cacheOnly: false,
        ),
      );
      return AnimeSourceSyncOutcome(
        updated: !result.notModified,
        count: result.notModified ? 0 : result.sources.length,
      );
    } catch (error) {
      final latest = state.asData?.value ?? before;
      if (ref.mounted) {
        state = AsyncData(
          latest.copyWith(syncing: false, cacheOnly: true, syncError: '$error'),
        );
      }
      if (manual) rethrow;
      return const AnimeSourceSyncOutcome(updated: false, count: 0);
    } finally {
      _syncing = false;
    }
  }

  Future<int> importFromText(String raw) async {
    final parsed = AnimeSourceStore.parseImport(raw);
    _invalidateProbeRun();
    final current = state.asData?.value;
    if (current == null) {
      throw StateError('源列表尚未加载');
    }
    final cloudIds = {
      for (final source in current.sources)
        if (!source.isLocalCustom) source.id,
    };
    for (final source in parsed) {
      if (cloudIds.contains(source.id)) {
        throw FormatException('源 ID「${source.id}」与云端源冲突');
      }
    }
    final locals = [
      for (final source in current.sources)
        if (source.isLocalCustom) source,
    ];
    var imported = 0;
    for (final source in parsed) {
      final index = locals.indexWhere((item) => item.id == source.id);
      if (index >= 0) {
        locals[index] = source;
      } else {
        locals.add(source);
        imported++;
      }
    }
    final disabled = {...current.disabledIds}
      ..removeAll(parsed.map((source) => source.id));
    final parser = ref.read(animeSourceParserProvider);
    for (final source in parsed) {
      parser.clearSource(source.id);
    }
    final next = _compose(
      cloud: [
        for (final source in current.sources)
          if (!source.isLocalCustom) source,
      ],
      local: locals,
      disabled: disabled,
      lastCheckedAt: current.lastCheckedAt,
      updatedAt: current.updatedAt,
      syncing: current.syncing,
      cacheOnly: current.cacheOnly,
      syncError: current.syncError,
    );
    state = AsyncData(next);
    try {
      final store = ref.read(animeSourceStoreProvider);
      await store.saveLocalCustom(locals);
      await store.saveDisabledIds(disabled);
    } catch (error) {
      state = AsyncData(current);
      rethrow;
    }
    return imported;
  }

  Future<void> setEnabled(String id, bool enabled) async {
    _invalidateProbeRun();
    final current = state.asData?.value;
    if (current == null) return;
    final disabled = {...current.disabledIds};
    if (enabled) {
      disabled.remove(id);
    } else {
      disabled.add(id);
    }
    if (disabled.length == current.disabledIds.length &&
        disabled.containsAll(current.disabledIds)) {
      return;
    }
    if (!enabled) {
      ref.read(animeSourceParserProvider).clearSource(id);
    }
    state = AsyncData(
      current.copyWith(disabledIds: Set.unmodifiable(disabled)),
    );
    try {
      await ref.read(animeSourceStoreProvider).saveDisabledIds(disabled);
    } catch (error) {
      state = AsyncData(current);
      rethrow;
    }
  }

  Future<void> removeLocalSource(String id) async {
    _invalidateProbeRun();
    final current = state.asData?.value;
    if (current == null) return;
    final target = current.sources.where(
      (source) => source.id == id && source.isLocalCustom,
    );
    if (target.isEmpty) return;
    final locals = [
      for (final source in current.sources)
        if (source.isLocalCustom && source.id != id) source,
    ];
    final disabled = {...current.disabledIds}..remove(id);
    ref.read(animeSourceParserProvider).clearSource(id);
    state = AsyncData(
      _compose(
        cloud: [
          for (final source in current.sources)
            if (!source.isLocalCustom) source,
        ],
        local: locals,
        disabled: disabled,
        lastCheckedAt: current.lastCheckedAt,
        updatedAt: current.updatedAt,
        syncing: current.syncing,
        cacheOnly: current.cacheOnly,
        syncError: current.syncError,
      ),
    );
    try {
      final store = ref.read(animeSourceStoreProvider);
      await store.saveLocalCustom(locals);
      await store.saveDisabledIds(disabled);
    } catch (error) {
      state = AsyncData(current);
      rethrow;
    }
  }

  /// Measures every enabled source from this machine.
  ///
  /// Concurrency is capped at 4. Each source is measured with the explicit
  /// timeout/retry budget in [AnimeSourceLatencyProbe] and every finished
  /// source updates the provider immediately: completed rows show their
  /// latency/failure right away and re-sort through the shared comparator,
  /// while the remaining rows keep probing. Starting a new run invalidates the
  /// previous epoch so late results from the old batch are dropped. Completed
  /// values are persisted once the whole current batch finishes.
  Future<void> testLatency() async {
    final current = state.asData?.value;
    if (current == null || !ref.mounted) return;
    final targets = current.enabledSources;
    if (targets.isEmpty) {
      _invalidateProbeRun();
      return;
    }
    final epoch = ++_probeEpoch;
    final client = ref.read(animeHttpClientProvider);
    final probe = ref.read(animeSourceLatencyProbeProvider);
    final canonicalOrder = current.sourceOrder.isNotEmpty
        ? current.sourceOrder
        : [for (final source in current.sources) source.id];
    final probes = _probeStatesForSources(current.sources);
    for (final source in targets) {
      probes[source.id] = const AnimeSourceProbeState.probing();
    }
    final startSources = sortAnimeSourcesByProbe(
      current.sources,
      probes,
      sourceOrder: canonicalOrder,
    );
    state = AsyncData(
      current.copyWith(
        sources: startSources,
        sourceOrder: List.unmodifiable(canonicalOrder),
        probeStates: Map.unmodifiable(probes),
        probeProgress: AnimeProbeProgress(
          epoch: epoch,
          total: targets.length,
          completed: 0,
        ),
      ),
    );

    final queue = [...targets];
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        if (!ref.mounted || epoch != _probeEpoch) return;
        final source = queue.removeAt(0);
        AnimeSourceProbeState measured;
        try {
          measured = await probe.probe(client, source);
        } catch (error) {
          measured = AnimeSourceProbeState.failed(
            probeError: 'network',
            probeDetail: '$error',
          );
        }
        if (!ref.mounted || epoch != _probeEpoch) return;
        final latest = state.asData?.value;
        if (latest == null) return;
        final nextProbes = Map<String, AnimeSourceProbeState>.of(
          latest.probeStates,
        );
        nextProbes[source.id] = measured;
        final nextSources = [
          for (final item in latest.sources)
            if (item.id == source.id)
              item.withLatency(
                measured.latencyMs,
                probeError: measured.probeError,
                probeDetail: measured.probeDetail,
              )
            else
              item,
        ];
        final nextOrder = latest.sourceOrder.isNotEmpty
            ? latest.sourceOrder
            : canonicalOrder;
        final progress = latest.probeProgress;
        AnimeProbeProgress? nextProgress;
        var clearProgress = false;
        if (progress != null && progress.epoch == epoch) {
          final advanced = progress.advanced();
          if (advanced.isRunning) {
            nextProgress = advanced;
          } else {
            clearProgress = true;
          }
        } else {
          clearProgress = true;
        }
        final sorted = sortAnimeSourcesByProbe(
          nextSources,
          nextProbes,
          sourceOrder: nextOrder,
        );
        state = AsyncData(
          latest.copyWith(
            sources: sorted,
            sourceOrder: List.unmodifiable(nextOrder),
            probeStates: Map.unmodifiable(nextProbes),
            probeProgress: nextProgress,
            clearProbeProgress: clearProgress,
          ),
        );
      }
    }

    final workerCount = targets.length < 4 ? targets.length : 4;
    await Future.wait([for (var index = 0; index < workerCount; index++) worker()]);
    if (!ref.mounted || epoch != _probeEpoch) return;
    final latest = state.asData?.value;
    if (latest == null) return;
    await _persistLatency(latest, epoch);
  }

  /// Synchronously invalidates the active probe batch without writing provider
  /// state. Use this when provider mutation is disallowed (for example widget
  /// dispose), then call [cancelLatencyTest] once mutation is safe to restore
  /// the idle button/rows. Late callbacks from the old epoch are dropped
  /// immediately, even before the scheduled cancel runs.
  void discardLatencyTest() {
    _probeEpoch++;
  }

  /// Cancels the active probe batch and restores each probing row to its last
  /// persisted state. Late callbacks from the cancelled epoch are ignored.
  void cancelLatencyTest() => _invalidateProbeRun();

  Map<String, AnimeSourceProbeState> _probeStatesForSources(
    Iterable<AnimeSource> sources,
  ) => {
    for (final source in sources)
      source.id: AnimeSourceProbeState.fromSource(source),
  };

  AnimeSourcesState _normalizedStateWithoutProbe(AnimeSourcesState current) {
    final probes = _probeStatesForSources(current.sources);
    final order = current.sourceOrder.isNotEmpty
        ? current.sourceOrder
        : [for (final source in current.sources) source.id];
    final sorted = sortAnimeSourcesByProbe(
      current.sources,
      probes,
      sourceOrder: order,
    );
    return current.copyWith(
      sources: sorted,
      sourceOrder: List.unmodifiable(order),
      probeStates: Map.unmodifiable(probes),
      clearProbeProgress: true,
    );
  }

  void _invalidateProbeRun() {
    _probeEpoch++;
    if (!ref.mounted) return;
    final current = state.asData?.value;
    if (current == null) return;
    if (!current.testing && current.probeProgress == null) return;
    state = AsyncData(_normalizedStateWithoutProbe(current));
  }

  Future<void> _persistLatency(AnimeSourcesState latest, int epoch) async {
    if (!ref.mounted || epoch != _probeEpoch) return;
    final store = ref.read(animeSourceStoreProvider);
    final cloud = [
      for (final source in latest.sources)
        if (!source.isLocalCustom) source,
    ];
    final local = [
      for (final source in latest.sources)
        if (source.isLocalCustom) source,
    ];
    final base = _cache;
    final cache = AnimeSourceCache(
      sources: cloud,
      etag: base?.etag ?? '',
      updatedAt: base?.updatedAt ?? latest.updatedAt,
      lastCheckedAt: base?.lastCheckedAt ?? latest.lastCheckedAt,
    );
    try {
      await store.saveCache(cache);
      if (!ref.mounted || epoch != _probeEpoch) return;
      await store.saveLocalCustom(local);
      if (!ref.mounted || epoch != _probeEpoch) return;
      _cache = cache;
    } catch (_) {
      // A failed cache write must not discard the measured values in memory.
      if (ref.mounted && epoch == _probeEpoch) _cache = cache;
    }
  }

  AnimeSourcesState _compose({
    required List<AnimeSource> cloud,
    required List<AnimeSource> local,
    required Set<String> disabled,
    DateTime? lastCheckedAt,
    DateTime? updatedAt,
    bool syncing = false,
    bool cacheOnly = true,
    String? syncError,
  }) {
    final seen = <String>{};
    // Local custom sources win if a later cloud update reuses their id.
    final merged = <AnimeSource>[
      for (final source in [...local, ...cloud])
        if (seen.add(source.id)) source,
    ];
    final order = [for (final source in merged) source.id];
    final probes = _probeStatesForSources(merged);
    return AnimeSourcesState(
      sources: sortAnimeSourcesByProbe(
        merged,
        probes,
        sourceOrder: order,
      ),
      sourceOrder: List.unmodifiable(order),
      probeStates: Map.unmodifiable(probes),
      disabledIds: Set.unmodifiable(disabled),
      lastCheckedAt: lastCheckedAt,
      updatedAt: updatedAt,
      syncing: syncing,
      cacheOnly: cacheOnly,
      syncError: syncError,
    );
  }
}

/// Sources ordered by runtime health first, then measured latency. Cooldown
/// sources remain enabled but are moved to the end for automatic fallback.
final animeRankedSourcesProvider = Provider<List<AnimeSource>>((ref) {
  final sources =
      ref.watch(animeSourcesProvider).asData?.value.enabledSources ??
      const <AnimeSource>[];
  if (sources.isEmpty) return const <AnimeSource>[];
  final health = ref.watch(animeSourceHealthProvider);
  final sniffEnabled = ref.watch(
    appSettingsProvider.select((value) => value.animeWebViewSniffEnabled),
  );
  return rankAnimeSources(
    sources,
    health,
    DateTime.now(),
    sniffEnabled: sniffEnabled,
  );
});

final animeProgressProvider =
    AsyncNotifierProvider<AnimeProgressController, List<AnimeWatchProgress>>(
      AnimeProgressController.new,
    );

class AnimeProgressController extends AsyncNotifier<List<AnimeWatchProgress>> {
  Timer? _flushTimer;
  List<AnimeWatchProgress> _latest = const <AnimeWatchProgress>[];
  bool _loaded = false;

  @override
  Future<List<AnimeWatchProgress>> build() async {
    final store = ref.read(animeProgressStoreProvider);
    ref.onDispose(() {
      _flushTimer?.cancel();
      // `state` cannot be read from `onDispose` (Riverpod invalidates the ref
      // first); keep a plain copy of the latest records instead.
      if (_loaded) unawaited(store.save(_latest));
    });
    final records = await store.load();
    if (_pendingClear) {
      _pendingClear = false;
      _pendingUpserts.clear();
      _pendingRemovals.clear();
      _remember(const <AnimeWatchProgress>[]);
      return const <AnimeWatchProgress>[];
    }
    final merged = [
      ..._pendingUpserts.values,
      for (final existing in records)
        if (!_pendingRemovals.contains(existing.key) &&
            !_pendingUpserts.containsKey(existing.key))
          existing,
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final trimmed = merged.take(500).toList();
    final hadPending =
        _pendingUpserts.isNotEmpty || _pendingRemovals.isNotEmpty;
    _pendingUpserts.clear();
    _pendingRemovals.clear();
    _remember(trimmed);
    if (hadPending) {
      _flushTimer?.cancel();
      _flushTimer = Timer(const Duration(seconds: 2), () {
        unawaited(flush());
      });
    }
    return trimmed;
  }

  bool _pendingClear = false;
  final Map<String, AnimeWatchProgress> _pendingUpserts = {};
  final Set<String> _pendingRemovals = {};

  void _remember(List<AnimeWatchProgress> records) {
    _latest = records;
    _loaded = true;
  }

  void recordProgress(AnimeWatchProgress record) {
    if (!_loaded) {
      _pendingRemovals.remove(record.key);
      _pendingUpserts[record.key] = record;
      final preview = [
        record,
        for (final existing in _latest)
          if (existing.key != record.key) existing,
      ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      _latest = preview.take(500).toList();
      return;
    }
    final current = state.asData?.value ?? _latest;
    final next = [
      record,
      for (final existing in current)
        if (existing.key != record.key) existing,
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final trimmed = next.take(500).toList();
    _remember(trimmed);
    state = AsyncData(trimmed);
    _flushTimer?.cancel();
    _flushTimer = Timer(const Duration(seconds: 2), () {
      unawaited(flush());
    });
  }

  void remove(String key) {
    if (!_loaded) {
      _pendingUpserts.remove(key);
      _pendingRemovals.add(key);
      _latest = _latest.where((record) => record.key != key).toList();
      return;
    }
    final current = state.asData?.value;
    if (current == null) return;
    final next = current.where((record) => record.key != key).toList();
    _remember(next);
    state = AsyncData(next);
    _flushTimer?.cancel();
    _flushTimer = Timer(const Duration(seconds: 2), () {
      unawaited(flush());
    });
  }

  Future<void> clear() async {
    final previous = state.asData?.value ?? _latest;
    _flushTimer?.cancel();
    _flushTimer = null;
    if (!_loaded) {
      _pendingClear = true;
      _pendingUpserts.clear();
      _pendingRemovals.clear();
      _latest = const <AnimeWatchProgress>[];
      return;
    }
    _remember(const <AnimeWatchProgress>[]);
    state = const AsyncData([]);
    try {
      await ref.read(animeProgressStoreProvider).save(const []);
    } catch (error) {
      _remember(previous);
      state = AsyncData(previous);
      rethrow;
    }
  }

  Future<void> flush() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (!_loaded) return;
    try {
      await ref.read(animeProgressStoreProvider).save(_latest);
    } catch (_) {
      // Progress persistence must never interrupt playback.
    }
  }
}

class AnimeLibrarySearchState {
  const AnimeLibrarySearchState({
    this.loading = false,
    this.keyword = '',
    this.items = const [],
    this.error,
    this.elapsed,
  });

  final bool loading;
  final String keyword;
  final List<AnimeItem> items;
  final String? error;
  final Duration? elapsed;

  AnimeLibrarySearchState copyWith({
    bool? loading,
    String? keyword,
    List<AnimeItem>? items,
    String? error,
    Duration? elapsed,
    bool clearError = false,
  }) => AnimeLibrarySearchState(
    loading: loading ?? this.loading,
    keyword: keyword ?? this.keyword,
    items: items ?? this.items,
    error: clearError ? null : (error ?? this.error),
    elapsed: elapsed ?? this.elapsed,
  );
}

final animeLibrarySearchProvider =
    NotifierProvider.autoDispose<
      AnimeLibrarySearchController,
      AnimeLibrarySearchState
    >(AnimeLibrarySearchController.new);

class AnimeLibrarySearchController extends Notifier<AnimeLibrarySearchState> {
  int _generation = 0;

  @override
  AnimeLibrarySearchState build() => const AnimeLibrarySearchState();

  Future<void> search(String keyword) async {
    final term = keyword.trim();
    final generation = ++_generation;
    state = AnimeLibrarySearchState(loading: term.isNotEmpty, keyword: term);
    if (term.isEmpty) return;
    final stopwatch = Stopwatch()..start();
    try {
      final catalog = await ref.read(animeCatalogProvider.future);
      final items = await catalog
          .searchAnime(term)
          .timeout(const Duration(seconds: 15));
      if (!ref.mounted || generation != _generation) return;
      stopwatch.stop();
      state = AnimeLibrarySearchState(
        keyword: term,
        items: items,
        elapsed: stopwatch.elapsed,
      );
    } catch (error) {
      if (!ref.mounted || generation != _generation) return;
      state = AnimeLibrarySearchState(keyword: term, error: '$error');
    }
  }

  void clear() {
    _generation++;
    state = const AnimeLibrarySearchState();
  }
}

class AnimeDirectSearchState {
  const AnimeDirectSearchState({
    this.loading = false,
    this.keyword = '',
    this.hits = const [],
    this.errors = const {},
    this.elapsed,
  });

  final bool loading;
  final String keyword;
  final List<AnimeSearchHit> hits;
  final Map<String, String> errors;

  /// Wall-clock duration of the last completed search.
  final Duration? elapsed;

  AnimeDirectSearchState copyWith({
    bool? loading,
    String? keyword,
    List<AnimeSearchHit>? hits,
    Map<String, String>? errors,
    Duration? elapsed,
  }) => AnimeDirectSearchState(
    loading: loading ?? this.loading,
    keyword: keyword ?? this.keyword,
    hits: hits ?? this.hits,
    errors: errors ?? this.errors,
    elapsed: elapsed ?? this.elapsed,
  );
}

final animeDirectSearchProvider =
    NotifierProvider.autoDispose<
      AnimeDirectSearchController,
      AnimeDirectSearchState
    >(AnimeDirectSearchController.new);

class AnimeDirectSearchController extends Notifier<AnimeDirectSearchState> {
  CancelToken? _cancel;
  int _generation = 0;

  @override
  AnimeDirectSearchState build() {
    ref.onDispose(() {
      _cancel?.cancel();
      _cancel = null;
    });
    return const AnimeDirectSearchState();
  }

  Future<void> search(String keyword) async {
    final term = keyword.trim();
    _cancel?.cancel();
    final token = _cancel = CancelToken();
    final generation = ++_generation;
    final sources = ref.read(animeRankedSourcesProvider);
    state = AnimeDirectSearchState(
      loading: term.isNotEmpty && sources.isNotEmpty,
      keyword: term,
    );
    if (term.isEmpty || sources.isEmpty) return;

    final parser = ref.read(animeSourceParserProvider);
    final queue = [...sources];
    final errors = <String, String>{};
    final hits = <AnimeSearchHit>[];
    final stopwatch = Stopwatch()..start();

    Future<void> worker() async {
      while (queue.isNotEmpty) {
        if (token.isCancelled || generation != _generation) return;
        final source = queue.removeAt(0);
        try {
          final result = await parser
              .search(source, term, cancelToken: token)
              .timeout(const Duration(seconds: 5));
          if (token.isCancelled || generation != _generation) return;
          final merged = dedupeNearDuplicateSearchHits([...hits, ...result]);
          hits
            ..clear()
            ..addAll(merged);
          if (hits.length > 200) hits.removeRange(200, hits.length);
          state = state.copyWith(
            loading: true,
            hits: List.unmodifiable(hits),
            errors: Map<String, String>.unmodifiable(errors),
          );
        } on TimeoutException {
          errors[source.name] = '搜索超时';
        } catch (error) {
          if (token.isCancelled) return;
          errors[source.name] = '$error';
        }
      }
    }

    await Future.wait([for (var index = 0; index < 4; index++) worker()]);
    if (token.isCancelled || generation != _generation) return;
    stopwatch.stop();
    state = state.copyWith(
      loading: false,
      hits: List.unmodifiable(hits),
      errors: Map<String, String>.unmodifiable(errors),
      elapsed: stopwatch.elapsed,
    );
  }

  void clear() {
    _cancel?.cancel();
    _generation++;
    state = const AnimeDirectSearchState();
  }
}

class AnimeTrendingState {
  const AnimeTrendingState({
    this.selectedTag = '全部',
    this.items = const [],
    this.page = 0,
    this.hasMore = true,
    this.loadingInitial = false,
    this.loadingMore = false,
    this.usingFallback = false,
    this.error,
  });

  final String selectedTag;
  final List<AnimeItem> items;
  final int page;
  final bool hasMore;
  final bool loadingInitial;
  final bool loadingMore;
  final bool usingFallback;
  final String? error;

  AnimeTrendingState copyWith({
    String? selectedTag,
    List<AnimeItem>? items,
    int? page,
    bool? hasMore,
    bool? loadingInitial,
    bool? loadingMore,
    bool? usingFallback,
    String? error,
    bool clearError = false,
  }) => AnimeTrendingState(
    selectedTag: selectedTag ?? this.selectedTag,
    items: items ?? this.items,
    page: page ?? this.page,
    hasMore: hasMore ?? this.hasMore,
    loadingInitial: loadingInitial ?? this.loadingInitial,
    loadingMore: loadingMore ?? this.loadingMore,
    usingFallback: usingFallback ?? this.usingFallback,
    error: clearError ? null : (error ?? this.error),
  );
}

final animeTrendingProvider =
    NotifierProvider.autoDispose<AnimeTrendingController, AnimeTrendingState>(
      AnimeTrendingController.new,
    );

class AnimeTrendingController extends Notifier<AnimeTrendingState> {
  CancelToken? _cancelToken;
  Timer? _tagDebounce;
  int _generation = 0;
  bool _loading = false;
  final _seenKeys = <String>{};

  @override
  AnimeTrendingState build() {
    ref.onDispose(() {
      _tagDebounce?.cancel();
      _tagDebounce = null;
      _cancelToken?.cancel('trending_disposed');
      _cancelToken = null;
    });
    Future<void>.microtask(() {
      if (ref.mounted) unawaited(_load(page: 1, replace: true));
    });
    return const AnimeTrendingState(loadingInitial: true);
  }

  void selectTag(String tag) {
    final nextTag = tag.trim().isEmpty ? '全部' : tag.trim();
    if (nextTag == state.selectedTag && state.error == null) return;
    _tagDebounce?.cancel();
    _cancelToken?.cancel('tag_switched');
    final generation = ++_generation;
    _loading = false;
    _seenKeys.clear();
    state = AnimeTrendingState(
      selectedTag: nextTag,
      loadingInitial: true,
    );
    _tagDebounce = Timer(const Duration(milliseconds: 140), () {
      if (!ref.mounted || generation != _generation) return;
      unawaited(_load(page: 1, replace: true));
    });
  }

  Future<void> refresh() {
    _tagDebounce?.cancel();
    _cancelToken?.cancel('trending_refresh');
    _generation++;
    _loading = false;
    _seenKeys.clear();
    state = AnimeTrendingState(
      selectedTag: state.selectedTag,
      loadingInitial: true,
    );
    return _load(page: 1, replace: true);
  }

  Future<void> loadMore() {
    if (_loading || state.loadingInitial || !state.hasMore) {
      return Future.value();
    }
    return _load(page: state.page + 1, replace: false);
  }

  Future<void> _load({required int page, required bool replace}) async {
    if (_loading && !replace) return;
    _cancelToken?.cancel('new_trending_request');
    final token = _cancelToken = CancelToken();
    final generation = ++_generation;
    _loading = true;
    final tag = state.selectedTag == '全部' ? null : state.selectedTag;
    var usingFallback = !replace && state.usingFallback;

    if (!replace) {
      state = state.copyWith(loadingMore: true, clearError: true);
    }

    try {
      AnimeIndexPage result;
      if (!usingFallback) {
        try {
          final primary = await ref.read(bangumiAnimeCatalogProvider.future);
          if (primary is AnimeTrendingProvider) {
            result = await (primary as AnimeTrendingProvider).fetchTrending(
              tag: tag,
              page: page,
              cancelToken: token,
            );
          } else {
            throw const AnimeMetadataException('当前 Bangumi 目录未提供趋势接口');
          }
        } catch (primaryError) {
          if (token.isCancelled ||
              (primaryError is DioException &&
                  CancelToken.isCancel(primaryError))) {
            return;
          }
          // Fall back to Bilibili PGC index hot-sort when Bangumi proxy blocks
          // or fails to forward `/v0/search/subjects`.
          final bili = await ref.read(biliAnimeCatalogProvider.future);
          if (bili is AnimeTrendingProvider) {
            usingFallback = true;
            result = await (bili as AnimeTrendingProvider).fetchTrending(
              tag: tag,
              page: page,
              cancelToken: token,
            );
          } else {
            rethrow;
          }
        }
      } else {
        final bili = await ref.read(biliAnimeCatalogProvider.future);
        if (bili is AnimeTrendingProvider) {
          result = await (bili as AnimeTrendingProvider).fetchTrending(
            tag: tag,
            page: page,
            cancelToken: token,
          );
        } else {
          throw const AnimeMetadataException('暂无可用的趋势数据源');
        }
      }

      if (!ref.mounted || token.isCancelled || generation != _generation) {
        return;
      }

      if (replace) _seenKeys.clear();
      final merged = replace ? <AnimeItem>[] : [...state.items];
      for (final item in result.items) {
        if (_seenKeys.add(item.key)) {
          merged.add(item);
        }
      }
      state = AnimeTrendingState(
        selectedTag: state.selectedTag,
        items: List.unmodifiable(merged),
        page: page,
        hasMore: result.hasMore,
        loadingInitial: false,
        loadingMore: false,
        usingFallback: usingFallback,
      );
    } catch (error) {
      if (token.isCancelled ||
          (error is DioException && CancelToken.isCancel(error))) {
        return;
      }
      if (!ref.mounted || generation != _generation) return;
      state = state.copyWith(
        loadingInitial: false,
        loadingMore: false,
        error: '$error',
      );
    } finally {
      if (generation == _generation) _loading = false;
    }
  }
}

final animeCharacterDetailProvider = FutureProvider.autoDispose
    .family<BangumiCharacterDetail, CharacterDetailRequest>((
      ref,
      request,
    ) async {
      final token = CancelToken();
      ref.onDispose(() => token.cancel('character_page_disposed'));
      final catalog = await ref.watch(bangumiAnimeCatalogProvider.future);
      if (catalog is BangumiCharacterProvider) {
        return (catalog as BangumiCharacterProvider).fetchCharacterDetail(
          characterId: request.character.id,
          fallback: request.character,
          cancelToken: token,
        );
      }
      return BangumiCharacterDetail(
        id: request.character.id ?? 0,
        name: request.character.name,
        role: request.character.role,
        avatarUrl: request.character.avatarUrl,
        portraitUrl: request.character.avatarUrl,
        actors: [
          if (request.character.cvName?.trim().isNotEmpty == true)
            BangumiCharacterPerson(
              id: 0,
              name: request.character.cvName!.trim(),
            ),
        ],
        enriched: false,
      );
    });
