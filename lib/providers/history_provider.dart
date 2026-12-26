import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/history/bili_history_service.dart';
import '../core/history/history_store.dart';
import '../models/history_entry.dart';
import 'account_provider.dart';
import 'app_providers.dart';
import 'profile_preferences_provider.dart';

final historyStoreProvider = Provider<HistoryStore>((ref) => HistoryStore());

final historySyncServiceProvider = FutureProvider<HistorySyncService>((
  ref,
) async {
  final client = await ref.watch(networkProvider.future);
  return BiliHistoryService(client);
});

class HistorySyncState {
  const HistorySyncState({
    this.syncing = false,
    this.loadingMore = false,
    this.hasMore = false,
    this.cloudSynced = false,
    this.error,
  });

  final bool syncing;
  final bool loadingMore;
  final bool hasMore;
  final bool cloudSynced;
  final String? error;

  HistorySyncState copyWith({
    bool? syncing,
    bool? loadingMore,
    bool? hasMore,
    bool? cloudSynced,
    String? error,
    bool clearError = false,
  }) => HistorySyncState(
    syncing: syncing ?? this.syncing,
    loadingMore: loadingMore ?? this.loadingMore,
    hasMore: hasMore ?? this.hasMore,
    cloudSynced: cloudSynced ?? this.cloudSynced,
    error: clearError ? null : (error ?? this.error),
  );
}

class HistorySyncStatusController extends Notifier<HistorySyncState> {
  @override
  HistorySyncState build() => const HistorySyncState();

  void update(HistorySyncState next) => state = next;
}

final historySyncStateProvider =
    NotifierProvider<HistorySyncStatusController, HistorySyncState>(
      HistorySyncStatusController.new,
    );

final historyCloudSyncProvider = Provider<void>((ref) {
  final mid = ref.watch(accountProvider.select((v) => v.asData?.value?.mid));
  final notifier = ref.read(historyProvider.notifier);
  Future.microtask(() => notifier.syncAccount(mid));
});

final historyProvider =
    AsyncNotifierProvider<HistoryController, List<HistoryEntry>>(
      HistoryController.new,
    );

class HistoryController extends AsyncNotifier<List<HistoryEntry>> {
  static const _heartbeatInterval = Duration(seconds: 15);
  static const _maxEmptyCursorHops = 3;

  Future<void> _saveQueue = Future.value();
  Future<HistoryLocalState>? _loading;
  HistoryLocalState? _localState;
  List<HistoryEntry> _cloudItems = const [];
  CloudHistoryCursor? _cursor;
  bool _hasMoreCloud = false;
  int? _activeMid;
  int? _syncedMid;
  int _syncRevision = 0;

  DateTime _lastHeartbeatAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _lastHeartbeatCid = 0;
  int _lastHeartbeatSeconds = -1;
  bool _lastHeartbeatCompleted = false;
  bool? _cachedHistoryShadow;
  int? _shadowCheckedMid;
  DateTime _shadowCheckedAt = DateTime.fromMillisecondsSinceEpoch(0);
  Future<bool>? _shadowCheckInFlight;
  int? _shadowCheckInFlightMid;

  @override
  Future<List<HistoryEntry>> build() async {
    final local = await _loadLocalOnce();
    if (!ref.mounted) return local.items;
    return _mergedItems(local);
  }

  Future<void> syncAccount(int? mid) async {
    if (!ref.mounted) return;
    _activeMid = mid;
    if (mid == null || mid <= 0) {
      if (_syncedMid != null) {
        _syncedMid = null;
        _cloudItems = const [];
        _cursor = null;
        _hasMoreCloud = false;
        _cachedHistoryShadow = null;
        _shadowCheckedMid = null;
        _shadowCheckInFlight = null;
        _shadowCheckInFlightMid = null;
        _lastHeartbeatCid = 0;
        _lastHeartbeatSeconds = -1;
        _lastHeartbeatCompleted = false;
        _lastHeartbeatAt = DateTime.fromMillisecondsSinceEpoch(0);
        _syncRevision++;
        _setSyncState(const HistorySyncState());
        final local = await _currentLocal();
        if (ref.mounted) state = AsyncData(_mergedItems(local));
      }
      return;
    }

    if (_syncedMid != mid) {
      _syncedMid = mid;
      _cloudItems = const [];
      _cursor = null;
      _hasMoreCloud = false;
      _cachedHistoryShadow = null;
      _shadowCheckedMid = null;
      _shadowCheckInFlight = null;
      _shadowCheckInFlightMid = null;
      _lastHeartbeatCid = 0;
      _lastHeartbeatSeconds = -1;
      _lastHeartbeatCompleted = false;
      _lastHeartbeatAt = DateTime.fromMillisecondsSinceEpoch(0);
      await syncFromCloud(reset: true);
    }
  }

  Future<HistoryLocalState> _loadLocalOnce() {
    final existing = _localState;
    if (existing != null) return Future.value(existing);
    final loading = _loading ??= ref.read(historyStoreProvider).loadState().then((
      loaded,
    ) {
      _localState = loaded;
      return loaded;
    });
    return loading;
  }

  Future<HistoryLocalState> _currentLocal() async {
    final cached = _localState;
    if (cached != null) return cached;
    return _loadLocalOnce();
  }

  void _setSyncState(HistorySyncState next) {
    if (!ref.mounted) return;
    ref.read(historySyncStateProvider.notifier).update(next);
  }

  HistorySyncState _syncStateSnapshot() =>
      ref.read(historySyncStateProvider);

  Future<void> refresh() => syncFromCloud(reset: true, throwOnError: true);

  Future<void> loadMore() async {
    if (!_hasMoreCloud) return;
    await syncFromCloud(reset: false, throwOnError: true);
  }

  Future<void> syncFromCloud({
    bool reset = true,
    bool throwOnError = false,
  }) async {
    final mid = _activeMid;
    if (mid == null || mid <= 0) {
      _setSyncState(const HistorySyncState());
      return;
    }
    final currentSync = _syncStateSnapshot();
    if (!reset && (currentSync.loadingMore || currentSync.syncing)) return;

    final revision = ++_syncRevision;
    _setSyncState(
      currentSync.copyWith(
        syncing: reset,
        loadingMore: !reset,
        clearError: true,
      ),
    );
    try {
      final service = await ref.read(historySyncServiceProvider.future);
      var max = reset ? 0 : (_cursor?.max ?? 0);
      var viewAt = reset ? 0 : (_cursor?.viewAt ?? 0);
      var business = reset ? '' : (_cursor?.business ?? '');
      var hasMore = false;
      CloudHistoryCursor? nextCursor = _cursor;
      final fetched = <HistoryEntry>[];

      for (var hop = 0; hop < _maxEmptyCursorHops; hop++) {
        final page = await service.fetchCursor(
          max: max,
          viewAt: viewAt,
          business: business,
        );
        if (!ref.mounted || revision != _syncRevision) return;
        nextCursor = page.cursor;
        hasMore = page.hasMore;
        fetched.addAll(page.items);
        if (page.items.isNotEmpty || !hasMore) break;
        max = page.cursor.max;
        viewAt = page.cursor.viewAt;
        business = page.cursor.business;
      }

      final local = await _currentLocal();
      if (!ref.mounted || revision != _syncRevision) return;

      _cursor = nextCursor;
      _hasMoreCloud = hasMore;
      _cloudItems = reset
          ? fetched
          : _mergeLists(_cloudItems, fetched);
      state = AsyncData(_mergedItems(local));
      _setSyncState(
        HistorySyncState(
          syncing: false,
          loadingMore: false,
          hasMore: _hasMoreCloud,
          cloudSynced: true,
        ),
      );
    } catch (error) {
      debugPrint('[history] cloud sync failed: $error');
      if (!ref.mounted || revision != _syncRevision) return;
      _setSyncState(
        _syncStateSnapshot().copyWith(
          syncing: false,
          loadingMore: false,
          error: '$error',
        ),
      );
      if (throwOnError) rethrow;
    }
  }

  /// Finds the freshest known history entry for [bvid] or PGC [seasonId]/[epId].
  HistoryEntry? findEntry({String bvid = '', int seasonId = 0, int epId = 0}) {
    final items = state.asData?.value ?? _localState?.items ?? const [];
    for (final item in items) {
      if (seasonId > 0 && item.kind == 'pgc' && item.seasonId == seasonId) {
        if (epId <= 0 || item.epId == epId) return item;
      }
      if (bvid.isNotEmpty && item.bvid == bvid) return item;
    }
    return null;
  }

  Future<void> record({
    required String bvid,
    required int aid,
    required String title,
    required String coverUrl,
    required String ownerName,
    int ownerMid = 0,
    String kind = 'video',
    int seasonId = 0,
    int epId = 0,
    int cid = 0,
    String partTitle = '',
    int subType = 0,
    required Duration duration,
    required Duration position,
    required String qualityLabel,
    bool completed = false,
    bool reportCloud = true,
    bool forceCloud = false,
  }) async {
    final isPgc = kind == 'pgc';
    if ((bvid.isEmpty && (!isPgc || seasonId <= 0)) || title.isEmpty) return;
    final now = DateTime.now();
    final local = await _currentLocal();
    final entryKey = isPgc && seasonId > 0 ? 'pgc:$seasonId' : bvid;
    final previous = local.items
        .where((item) => _matchesKey(item, entryKey) ||
            (bvid.isNotEmpty && item.bvid == bvid))
        .firstOrNull;
    final entry = HistoryEntry(
      bvid: bvid,
      aid: aid,
      title: title,
      coverUrl: coverUrl,
      ownerName: ownerName,
      ownerMid: ownerMid,
      kind: kind,
      seasonId: seasonId,
      epId: epId,
      cid: cid,
      partTitle: partTitle,
      duration: duration,
      position: position,
      qualityLabel: qualityLabel,
      updatedAt: now,
      completed: completed || previous?.completed == true,
    );
    final nextItems = [
      entry,
      for (final item in local.items)
        if (!_matchesKey(item, entryKey) &&
            (bvid.isEmpty || item.bvid != bvid))
          item,
    ];
    final nextDismissed = Map<String, int>.from(local.dismissedAtMs)
      ..remove(entryKey);
    if (bvid.isNotEmpty) nextDismissed.remove(bvid);
    final nextLocal = local.copyWith(
      items: nextItems,
      dismissedAtMs: nextDismissed,
    );
    _localState = nextLocal;
    state = AsyncData(_mergedItems(nextLocal));
    await _save(nextLocal);

    if (reportCloud && cid > 0) {
      unawaited(
        _maybeReportHeartbeat(
          aid: aid,
          cid: cid,
          bvid: bvid,
          playedSeconds: position.inSeconds,
          completed: entry.completed,
          isPgc: isPgc,
          seasonId: seasonId,
          epId: epId,
          subType: subType,
          force: forceCloud,
        ),
      );
    }
  }

  Future<void> _maybeReportHeartbeat({
    required int aid,
    required int cid,
    required String bvid,
    required int playedSeconds,
    required bool completed,
    required bool isPgc,
    required int seasonId,
    required int epId,
    required int subType,
    required bool force,
  }) async {
    final mid = _activeMid;
    if (mid == null || mid <= 0) return;

    final now = DateTime.now();
    final sameTarget =
        cid == _lastHeartbeatCid &&
        playedSeconds == _lastHeartbeatSeconds &&
        completed == _lastHeartbeatCompleted;
    if (sameTarget) return;
    if (!force &&
        !completed &&
        cid == _lastHeartbeatCid &&
        now.difference(_lastHeartbeatAt) < _heartbeatInterval) {
      return;
    }

    if (await _isHistoryShadowEnabled(mid)) return;
    if (!ref.mounted || _activeMid != mid) return;

    _lastHeartbeatAt = now;
    _lastHeartbeatCid = cid;
    _lastHeartbeatSeconds = playedSeconds;
    _lastHeartbeatCompleted = completed;

    try {
      final service = await ref.read(historySyncServiceProvider.future);
      if (!ref.mounted || _activeMid != mid) return;
      await service.reportHeartbeat(
        aid: aid,
        cid: cid,
        bvid: bvid,
        playedSeconds: playedSeconds,
        completed: completed,
        isPgc: isPgc,
        seasonId: seasonId,
        epId: epId,
        subType: subType,
      );
    } catch (error) {
      debugPrint('[history] cloud heartbeat failed: $error');
    }
  }

  Future<bool> _isHistoryShadowEnabled(int mid) async {
    final now = DateTime.now();
    if (_shadowCheckedMid == mid &&
        _cachedHistoryShadow != null &&
        now.difference(_shadowCheckedAt) < const Duration(minutes: 1)) {
      return _cachedHistoryShadow!;
    }
    final inFlight = _shadowCheckInFlight;
    if (inFlight != null && _shadowCheckInFlightMid == mid) return inFlight;
    late final Future<bool> check;
    check = () async {
      try {
        final service = await ref.read(profileSettingsServiceProvider.future);
        final shadow = await service.historyShadow();
        if (ref.mounted && _activeMid == mid) {
          _shadowCheckedMid = mid;
          _shadowCheckedAt = DateTime.now();
          _cachedHistoryShadow = shadow;
        }
        return shadow;
      } catch (_) {
        return false;
      } finally {
        if (identical(_shadowCheckInFlight, check)) {
          _shadowCheckInFlight = null;
          _shadowCheckInFlightMid = null;
        }
      }
    }();
    _shadowCheckInFlight = check;
    _shadowCheckInFlightMid = mid;
    return check;
  }

  void invalidateHistoryShadowCache() {
    _cachedHistoryShadow = null;
    _shadowCheckedMid = null;
  }

  Future<void> remove(String key) async {
    if (key.isEmpty) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final local = await _currentLocal();
    final removed = <HistoryEntry>[
      for (final item in [...local.items, ..._cloudItems])
        if (_matchesKey(item, key)) item,
    ];
    final nextDismissed = Map<String, int>.from(local.dismissedAtMs)
      ..[key] = nowMs;
    for (final item in removed) {
      nextDismissed[item.historyKey] = nowMs;
      if (item.bvid.isNotEmpty) nextDismissed[item.bvid] = nowMs;
    }
    final nextLocal = local.copyWith(
      items: [
        for (final item in local.items)
          if (!_matchesKey(item, key)) item,
      ],
      dismissedAtMs: nextDismissed,
    );
    _cloudItems = [
      for (final item in _cloudItems)
        if (!_matchesKey(item, key)) item,
    ];
    _localState = nextLocal;
    state = AsyncData(_mergedItems(nextLocal));
    await _save(nextLocal);
  }

  Future<void> clear() async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final local = await _currentLocal();
    final nextLocal = local.copyWith(
      items: const [],
      dismissedAtMs: const {},
      clearedAtMs: nowMs,
    );
    _cloudItems = const [];
    _cursor = null;
    _hasMoreCloud = false;
    _localState = nextLocal;
    state = const AsyncData([]);
    _setSyncState(_syncStateSnapshot().copyWith(hasMore: false));
    await _save(nextLocal);
  }

  List<HistoryEntry> _mergedItems(HistoryLocalState local) {
    final filteredCloud = <HistoryEntry>[
      for (final item in _cloudItems)
        if (!_isDismissed(item, local)) item,
    ];
    return _mergeLists(local.items, filteredCloud);
  }

  static bool _isDismissed(HistoryEntry item, HistoryLocalState local) {
    final updatedMs = item.updatedAt.millisecondsSinceEpoch;
    if (local.clearedAtMs > 0 && updatedMs <= local.clearedAtMs) return true;
    final byKey = local.dismissedAtMs[item.historyKey];
    if (byKey != null && updatedMs <= byKey) return true;
    if (item.bvid.isNotEmpty) {
      final byBvid = local.dismissedAtMs[item.bvid];
      if (byBvid != null && updatedMs <= byBvid) return true;
    }
    return false;
  }

  static bool _matchesKey(HistoryEntry item, String key) =>
      item.historyKey == key || (item.bvid.isNotEmpty && item.bvid == key);

  static List<HistoryEntry> _mergeLists(
    List<HistoryEntry> primary,
    List<HistoryEntry> secondary,
  ) {
    final byKey = <String, HistoryEntry>{};
    for (final entry in [...primary, ...secondary]) {
      final key = entry.historyKey;
      final existing = byKey[key];
      if (existing == null) {
        byKey[key] = entry;
      } else {
        byKey[key] = _pickFresher(existing, entry);
      }
    }
    final merged = byKey.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return merged;
  }

  static HistoryEntry _pickFresher(HistoryEntry a, HistoryEntry b) {
    final newer = a.updatedAt.isAfter(b.updatedAt) ? a : b;
    final older = identical(newer, a) ? b : a;
    return HistoryEntry(
      bvid: newer.bvid.isNotEmpty ? newer.bvid : older.bvid,
      aid: newer.aid > 0 ? newer.aid : older.aid,
      title: newer.title.isNotEmpty ? newer.title : older.title,
      coverUrl: newer.coverUrl.isNotEmpty ? newer.coverUrl : older.coverUrl,
      ownerName: newer.ownerName.isNotEmpty ? newer.ownerName : older.ownerName,
      ownerMid: newer.ownerMid > 0 ? newer.ownerMid : older.ownerMid,
      kind: newer.kind,
      seasonId: newer.seasonId > 0 ? newer.seasonId : older.seasonId,
      epId: newer.epId > 0 ? newer.epId : older.epId,
      cid: newer.cid > 0 ? newer.cid : older.cid,
      partTitle: newer.partTitle.isNotEmpty ? newer.partTitle : older.partTitle,
      duration: newer.duration > Duration.zero ? newer.duration : older.duration,
      position: newer.position,
      qualityLabel: newer.qualityLabel.isNotEmpty
          ? newer.qualityLabel
          : older.qualityLabel,
      updatedAt: newer.updatedAt,
      completed: newer.completed,
    );
  }

  Future<void> _save(HistoryLocalState local) {
    final snapshot = HistoryLocalState(
      items: List<HistoryEntry>.unmodifiable(local.items),
      dismissedAtMs: Map<String, int>.unmodifiable(local.dismissedAtMs),
      clearedAtMs: local.clearedAtMs,
    );
    _saveQueue = _saveQueue
        .catchError((Object _) {})
        .then((_) => ref.read(historyStoreProvider).saveState(snapshot));
    return _saveQueue;
  }
}
