import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../core/storage/app_storage.dart';
import '../../../utils/first_frame_profiler.dart';
import '../models/anime_watch_progress.dart';

class AnimeProgressStore {
  AnimeProgressStore({this.directory});

  final Directory? directory;
  Future<void> _saveChain = Future.value();

  Future<File> _file() async {
    final root = directory ?? await AppStorage.ensurePiliPalaDataDir();
    if (!await root.exists()) {
      await AppStorage.retryFileSystem(() => root.create(recursive: true));
    }
    return File(p.join(root.path, 'anime_progress.json'));
  }

  Future<List<AnimeWatchProgress>> load() async {
    final profiler = FirstFrameProfiler.instance;
    final totalWatch = profiler.enabled ? (Stopwatch()..start()) : null;
    Stopwatch? parseWatch;
    var rawBytes = 0;
    void recordProfile(int count) {
      final total = totalWatch;
      if (total == null) return;
      total.stop();
      profiler.recordStorage(
        'anime_progress',
        syncMs: parseWatch == null
            ? 0
            : parseWatch.elapsedMicroseconds / 1000.0,
        totalMs: total.elapsedMilliseconds,
        bytes: rawBytes,
        count: count,
      );
    }

    final file = await _file();
    if (!await file.exists()) {
      recordProfile(0);
      return const [];
    }
    final raw = await file.readAsString();
    rawBytes = raw.length;
    if (raw.trim().isEmpty) {
      recordProfile(0);
      return const [];
    }
    parseWatch = profiler.enabled ? (Stopwatch()..start()) : null;
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      recordProfile(0);
      return const [];
    }
    final source = decoded is Map ? decoded['records'] : decoded;
    if (source is! List) {
      recordProfile(0);
      return const [];
    }
    final byKey = <String, AnimeWatchProgress>{};
    for (final entry in source) {
      if (entry is! Map) continue;
      try {
        final record = AnimeWatchProgress.fromJson(
          Map<String, dynamic>.from(entry),
        );
        if (record.key.isEmpty) continue;
        final existing = byKey[record.key];
        if (existing == null || record.updatedAt.isAfter(existing.updatedAt)) {
          byKey[record.key] = record;
        }
      } catch (_) {
        // Ignore a single corrupt record.
      }
    }
    final records = byKey.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final result = records.take(500).toList();
    recordProfile(result.length);
    return result;
  }

  Future<void> save(List<AnimeWatchProgress> records) {
    final next = _saveChain
        .catchError((Object _) {})
        .then((_) => _write(records));
    _saveChain = next;
    return next;
  }

  Future<void> _write(List<AnimeWatchProgress> records) async {
    final file = await _file();
    await AppStorage.writeFileAtomically(
      file,
      jsonEncode({
        'version': 1,
        'records': [for (final record in records) record.toJson()],
      }),
    );
  }
}
