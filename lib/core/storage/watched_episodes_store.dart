import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'app_storage.dart';

/// Lightweight per-media watched episode key sets.
///
/// Keys are scoped to a media key (`pgc:<season>`, `ugc:<bvid>`, or the anime
/// progress key) and only real playback writes them. The store caps records to
/// keep the JSON small even after years of use.
class WatchedEpisodesStore {
  WatchedEpisodesStore({this.directory});

  final Directory? directory;
  Future<void> _saveChain = Future.value();

  Future<File> _file() async {
    final root = directory ?? await AppStorage.ensurePiliPalaDataDir();
    if (!await root.exists()) {
      await AppStorage.retryFileSystem(() => root.create(recursive: true));
    }
    return File(p.join(root.path, 'watched_episodes.json'));
  }

  Future<Map<String, Set<String>>> load() async {
    final file = await _file();
    if (!await file.exists()) return <String, Set<String>>{};
    final raw = await file.readAsString();
    if (raw.trim().isEmpty) return <String, Set<String>>{};
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return <String, Set<String>>{};
    }
    final media = decoded is Map ? decoded['media'] : null;
    if (media is! Map) return <String, Set<String>>{};
    final result = <String, Set<String>>{};
    for (final entry in media.entries) {
      final mediaKey = entry.key.toString();
      final value = entry.value;
      if (mediaKey.isEmpty || value is! List) continue;
      final keys = <String>{};
      for (final item in value) {
        final key = item?.toString() ?? '';
        if (key.isEmpty) continue;
        keys.add(key);
        if (keys.length >= WatchedEpisodesControllerLimits.maxKeysPerMedia) {
          break;
        }
      }
      if (keys.isEmpty) continue;
      result[mediaKey] = keys;
      if (result.length >= WatchedEpisodesControllerLimits.maxMedia) break;
    }
    return result;
  }

  Future<void> save(Map<String, Set<String>> watched) {
    final next = _saveChain
        .catchError((Object _) {})
        .then((_) => _write(watched));
    _saveChain = next;
    return next;
  }

  /// Waits for queued writes (used by tests and orderly teardown).
  Future<void> flush() => _saveChain;


  Future<void> _write(Map<String, Set<String>> watched) async {
    final file = await _file();
    await AppStorage.writeFileAtomically(
      file,
      jsonEncode({
        'version': 1,
        'media': {
          for (final entry in watched.entries) entry.key: entry.value.toList(),
        },
      }),
    );
  }
}

/// Shared limits used by the store and controller.
abstract final class WatchedEpisodesControllerLimits {
  static const maxMedia = 200;
  static const maxKeysPerMedia = 500;
}
