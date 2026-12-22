import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'app_storage.dart';

class PlayerVolumeEntry {
  const PlayerVolumeEntry({required this.volume, required this.muted});

  final double volume;
  final bool muted;

  factory PlayerVolumeEntry.fromJson(Map<String, dynamic> json) {
    final rawVolume = json['volume'];
    final volume = rawVolume is num
        ? rawVolume.toDouble().clamp(0, 100).toDouble()
        : 80.0;
    final muted = json['muted'] == true;
    return PlayerVolumeEntry(volume: volume, muted: muted);
  }

  Map<String, Object?> toJson() => {
    'volume': volume.clamp(0, 100).toDouble(),
    'muted': muted,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PlayerVolumeEntry &&
          other.volume == volume &&
          other.muted == muted;

  @override
  int get hashCode => Object.hash(volume, muted);
}

abstract final class PlayerVolumeKeys {
  static const String videoDefault = 'video:_default';
  static const String animeDefault = 'anime:_default';
  static const String liveDefault = 'live:_default';

  static String? categoryPrefix(String key) {
    final trimmed = key.trim();
    if (trimmed.startsWith('video:')) return 'video:';
    if (trimmed.startsWith('anime:')) return 'anime:';
    if (trimmed.startsWith('live:')) return 'live:';
    return null;
  }

  static String? categoryDefault(String key) {
    return switch (categoryPrefix(key)) {
      'video:' => videoDefault,
      'anime:' => animeDefault,
      'live:' => liveDefault,
      _ => null,
    };
  }

  static String video(String bvid) {
    final trimmed = bvid.trim();
    return trimmed.isEmpty ? '' : 'video:$trimmed';
  }

  static String anime(
    String progressKey, {
    int seasonId = 0,
    String title = '',
  }) {
    final trimmed = progressKey.trim();
    if (trimmed.isNotEmpty) return 'anime:$trimmed';
    if (seasonId > 0) return 'anime:pgc:$seasonId';
    final normalizedTitle = title.trim();
    return normalizedTitle.isEmpty ? '' : 'anime:title:$normalizedTitle';
  }

  static String live(int roomId) => roomId > 0 ? 'live:$roomId' : '';
}

/// Persists per-media volume and mute states (`video:<bvid>`, `anime:<key>`,
/// `live:<roomId>`) independently with an LRU cap so players never overwrite
/// each other's audio levels.
class PlayerVolumeStore {
  PlayerVolumeStore({this.directory, this.maxEntries = 500});

  final Directory? directory;
  final int maxEntries;

  Future<File> _file() async {
    final root = directory ?? await AppStorage.ensurePiliPalaDataDir();
    if (!await root.exists()) {
      await AppStorage.retryFileSystem(() => root.create(recursive: true));
    }
    return File(p.join(root.path, 'player_volumes.json'));
  }

  Future<Map<String, PlayerVolumeEntry>> load() async {
    final file = await _file();
    if (!await file.exists()) return const {};
    final raw = await file.readAsString();
    if (raw.trim().isEmpty) return const {};
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) return const {};
    final rawEntries = decoded['entries'];
    if (rawEntries is! Map<String, dynamic>) return const {};
    final loaded = <String, PlayerVolumeEntry>{};
    for (final entry in rawEntries.entries) {
      final key = entry.key.trim();
      final val = entry.value;
      if (key.isEmpty || val is! Map<String, dynamic>) continue;
      loaded[key] = PlayerVolumeEntry.fromJson(val);
    }
    while (loaded.length > maxEntries) {
      loaded.remove(loaded.keys.first);
    }
    return Map<String, PlayerVolumeEntry>.unmodifiable(loaded);
  }

  Future<void> save(Map<String, PlayerVolumeEntry> entries) async {
    final trimmed = LinkedHashMap<String, PlayerVolumeEntry>.from(entries);
    while (trimmed.length > maxEntries) {
      trimmed.remove(trimmed.keys.first);
    }
    final file = await _file();
    await AppStorage.writeFileAtomically(
      file,
      jsonEncode({
        'version': 1,
        'entries': {
          for (final entry in trimmed.entries) entry.key: entry.value.toJson(),
        },
      }),
    );
  }
}
