import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/storage/watched_episodes_store.dart';

final watchedEpisodesStoreProvider = Provider<WatchedEpisodesStore>(
  (ref) => WatchedEpisodesStore(),
);

final watchedEpisodesProvider =
    AsyncNotifierProvider<
      WatchedEpisodesController,
      Map<String, Set<String>>
    >(WatchedEpisodesController.new);

/// Tracks watched episode keys per media.
///
/// Only the player pages write here, and only after the playback threshold is
/// met. Keys are never inferred from an index or an episode's position in a
/// list.
class WatchedEpisodesController
    extends AsyncNotifier<Map<String, Set<String>>> {
  Timer? _flushTimer;
  Map<String, Set<String>> _latest = const <String, Set<String>>{};
  Map<String, Set<String>> _pending = const <String, Set<String>>{};
  bool _loaded = false;

  @override
  Future<Map<String, Set<String>>> build() async {
    final store = ref.read(watchedEpisodesStoreProvider);
    ref.onDispose(() {
      _flushTimer?.cancel();
      if (_loaded) unawaited(store.save(_latest));
    });
    final records = await store.load();
    final merged = _merge(records, _pending);
    _pending = const <String, Set<String>>{};
    _latest = merged;
    _loaded = true;
    return merged;
  }

  Set<String> watchedFor(String mediaKey) =>
      state.asData?.value[mediaKey] ?? const <String>{};

  void markWatched(String mediaKey, String episodeKey) {
    if (mediaKey.isEmpty || episodeKey.isEmpty) return;
    if (!_loaded) {
      _pending = _merge(_pending, {
        mediaKey: <String>{episodeKey},
      });
      return;
    }
    final current = state.asData?.value ?? const <String, Set<String>>{};
    final existing = current[mediaKey] ?? const <String>{};
    if (existing.contains(episodeKey)) return;
    final keys = <String>{...existing, episodeKey};
    while (keys.length > WatchedEpisodesControllerLimits.maxKeysPerMedia) {
      keys.remove(keys.first);
    }
    final next = <String, Set<String>>{
      for (final entry in current.entries)
        if (entry.key != mediaKey) entry.key: entry.value,
      mediaKey: keys,
    };
    while (next.length > WatchedEpisodesControllerLimits.maxMedia) {
      next.remove(next.keys.first);
    }
    _latest = next;
    state = AsyncData(next);
    _flushTimer?.cancel();
    _flushTimer = Timer(
      const Duration(milliseconds: 800),
      () => unawaited(flush()),
    );
  }

  Future<void> flush() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (!_loaded) return;
    try {
      await ref.read(watchedEpisodesStoreProvider).save(_latest);
    } catch (_) {
      // Watching bookkeeping must never interrupt playback.
    }
  }

  static Map<String, Set<String>> _merge(
    Map<String, Set<String>> base,
    Map<String, Set<String>> incoming,
  ) {
    if (incoming.isEmpty) return base;
    final result = <String, Set<String>>{
      for (final entry in base.entries) entry.key: <String>{...entry.value},
    };
    for (final entry in incoming.entries) {
      result.update(
        entry.key,
        (existing) => <String>{...existing, ...entry.value},
        ifAbsent: () => <String>{...entry.value},
      );
    }
    return result;
  }
}
