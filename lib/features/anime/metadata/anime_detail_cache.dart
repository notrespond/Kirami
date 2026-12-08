import 'dart:collection';

import '../models/anime_subject_detail.dart';

/// Small in-memory LRU shared by all detail providers. It is intentionally
/// not persisted: metadata goes stale and the page has an explicit refresh.
class AnimeDetailCache {
  AnimeDetailCache._();

  static final AnimeDetailCache instance = AnimeDetailCache._();
  static const _maxEntries = 32;

  final LinkedHashMap<String, AnimeSubjectDetail> _entries = LinkedHashMap();

  static String key(String source, String id) => '$source:$id';

  AnimeSubjectDetail? get(String key) {
    final value = _entries.remove(key);
    if (value != null) _entries[key] = value;
    return value;
  }

  void put(String key, AnimeSubjectDetail value) {
    _entries.remove(key);
    _entries[key] = value;
    while (_entries.length > _maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  void clear() => _entries.clear();
}
