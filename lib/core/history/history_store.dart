import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../models/history_entry.dart';
import '../storage/app_storage.dart';

class HistoryLocalState {
  const HistoryLocalState({
    this.items = const [],
    this.dismissedAtMs = const {},
    this.clearedAtMs = 0,
  });

  final List<HistoryEntry> items;
  final Map<String, int> dismissedAtMs;
  final int clearedAtMs;

  HistoryLocalState copyWith({
    List<HistoryEntry>? items,
    Map<String, int>? dismissedAtMs,
    int? clearedAtMs,
  }) => HistoryLocalState(
    items: items ?? this.items,
    dismissedAtMs: dismissedAtMs ?? this.dismissedAtMs,
    clearedAtMs: clearedAtMs ?? this.clearedAtMs,
  );
}

class HistoryStore {
  HistoryStore({this.directory});

  final Directory? directory;

  static const _maxDismissed = 500;

  Future<File> _file() async {
    final root = directory ?? await AppStorage.resolveRoot();
    await root.create(recursive: true);
    return File(p.join(root.path, 'history.json'));
  }

  Future<List<HistoryEntry>> load() async => (await loadState()).items;

  Future<void> save(List<HistoryEntry> entries) =>
      saveState(HistoryLocalState(items: entries));

  Future<HistoryLocalState> loadState() async {
    final file = await _file();
    if (!await file.exists()) return const HistoryLocalState();
    final raw = await file.readAsString();
    if (raw.trim().isEmpty) return const HistoryLocalState();
    final decoded = jsonDecode(raw);
    final list = decoded is Map ? decoded['items'] : decoded;
    if (list is! List) return const HistoryLocalState();
    final items = <HistoryEntry>[
      for (final entry in list)
        if (entry is Map<String, dynamic>) HistoryEntry.fromJson(entry),
    ];
    final dismissedAtMs = <String, int>{};
    var clearedAtMs = 0;
    if (decoded is Map) {
      final rawCleared = decoded['clearedAt'];
      if (rawCleared is num) clearedAtMs = rawCleared.toInt();
      final rawDismissed = decoded['dismissed'];
      if (rawDismissed is Map) {
        for (final entry in rawDismissed.entries) {
          final ts = entry.value;
          if (ts is num && ts.toInt() > clearedAtMs) {
            dismissedAtMs[entry.key.toString()] = ts.toInt();
          }
        }
      }
    }
    return HistoryLocalState(
      items: items,
      dismissedAtMs: dismissedAtMs,
      clearedAtMs: clearedAtMs,
    );
  }

  Future<void> saveState(HistoryLocalState state) async {
    final file = await _file();
    final temp = File('${file.path}.tmp');
    final prunedDismissed = _pruneDismissed(
      state.dismissedAtMs,
      state.clearedAtMs,
    );
    await temp.writeAsString(
      jsonEncode({
        'version': 2,
        'items': [for (final e in state.items) e.toJson()],
        if (prunedDismissed.isNotEmpty) 'dismissed': prunedDismissed,
        if (state.clearedAtMs > 0) 'clearedAt': state.clearedAtMs,
      }),
      flush: true,
    );
    if (await file.exists()) await file.delete();
    await temp.rename(file.path);
  }

  static Map<String, int> _pruneDismissed(
    Map<String, int> source,
    int clearedAtMs,
  ) {
    if (source.isEmpty) return const {};
    final kept = [
      for (final entry in source.entries)
        if (entry.value > clearedAtMs) entry,
    ]..sort((a, b) => b.value.compareTo(a.value));
    return {
      for (final entry in kept.take(_maxDismissed)) entry.key: entry.value,
    };
  }
}
