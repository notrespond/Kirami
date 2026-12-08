import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/storage/player_volume_store.dart';

final playerVolumeStoreProvider = Provider<PlayerVolumeStore>(
  (ref) => PlayerVolumeStore(),
);

final initialPlayerVolumesProvider = Provider<Map<String, PlayerVolumeEntry>>(
  (ref) => const {},
);

final playerVolumesProvider =
    NotifierProvider<PlayerVolumesController, Map<String, PlayerVolumeEntry>>(
      PlayerVolumesController.new,
    );

class PlayerVolumesController extends Notifier<Map<String, PlayerVolumeEntry>> {
  Future<void> _saveQueue = Future.value();

  @override
  Map<String, PlayerVolumeEntry> build() =>
      Map<String, PlayerVolumeEntry>.from(
        ref.read(initialPlayerVolumesProvider),
      );

  PlayerVolumeEntry resolve(
    String key, {
    double fallbackVolume = 80,
    bool fallbackMuted = false,
  }) {
    final trimmed = key.trim();
    if (trimmed.isNotEmpty) {
      final stored = state[trimmed];
      if (stored != null) return stored;
      final defaultKey = PlayerVolumeKeys.categoryDefault(trimmed);
      if (defaultKey != null) {
        final categoryDefault = state[defaultKey];
        if (categoryDefault != null) return categoryDefault;
        final prefix = PlayerVolumeKeys.categoryPrefix(trimmed)!;
        PlayerVolumeEntry? latestInCategory;
        for (final entry in state.entries) {
          if (entry.key.startsWith(prefix)) {
            latestInCategory = entry.value;
          }
        }
        if (latestInCategory != null) return latestInCategory;
      }
    }
    return PlayerVolumeEntry(
      volume: fallbackVolume.clamp(0, 100).toDouble(),
      muted: fallbackMuted,
    );
  }

  Future<void> setVolumeState(
    String key, {
    required double volume,
    required bool muted,
  }) async {
    final trimmed = key.trim();
    if (trimmed.isEmpty) return;
    final nextEntry = PlayerVolumeEntry(
      volume: volume.clamp(0, 100).toDouble(),
      muted: muted,
    );
    final defaultKey = PlayerVolumeKeys.categoryDefault(trimmed);
    final existing = state[trimmed];
    final existingDefault = defaultKey == null ? nextEntry : state[defaultKey];
    if (existing == nextEntry && existingDefault == nextEntry) return;

    final store = ref.read(playerVolumeStoreProvider);
    final updated = LinkedHashMap<String, PlayerVolumeEntry>.from(state);
    updated.remove(trimmed);
    updated[trimmed] = nextEntry;
    if (defaultKey != null && defaultKey != trimmed) {
      updated.remove(defaultKey);
      updated[defaultKey] = nextEntry;
    }
    while (updated.length > store.maxEntries) {
      updated.remove(updated.keys.first);
    }
    state = Map<String, PlayerVolumeEntry>.unmodifiable(updated);

    final snapshot = state;
    final write = _saveQueue.catchError((Object _) {}).then((_) async {
      await store.save(snapshot);
    });
    _saveQueue = write;
    try {
      await write;
    } catch (error) {
      debugPrint('[player] save per-item volume failed: $error');
    }
  }
}
