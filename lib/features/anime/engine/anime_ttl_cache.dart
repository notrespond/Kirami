import 'dart:collection';

/// Clock used by [AnimeTtlCache]. Tests can inject a fake clock.
typedef AnimeCacheClock = DateTime Function();

class _AnimeCacheEntry<V> {
  const _AnimeCacheEntry(this.value, this.createdAt, this.size);

  final V value;
  final DateTime createdAt;
  final int size;
}

/// Small in-memory TTL + LRU cache.
///
/// The cache is intentionally single-isolate and not thread-safe; callers use
/// it from the UI isolate only. Entries are evicted on read when expired and
/// on write when either [maxEntries] or [maxBytes] is exceeded.
class AnimeTtlCache<K, V> {
  AnimeTtlCache({
    required this.ttl,
    this.maxEntries = 64,
    this.maxBytes,
    this.sizeOf,
    AnimeCacheClock? clock,
  }) : _clock = clock ?? DateTime.now;

  final Duration ttl;
  final int maxEntries;
  final int? maxBytes;
  final int Function(V value)? sizeOf;
  final AnimeCacheClock _clock;
  final LinkedHashMap<K, _AnimeCacheEntry<V>> _entries = LinkedHashMap();

  int _bytes = 0;

  int get length => _entries.length;
  int get bytes => _bytes;

  V? get(K key) {
    final entry = _entries.remove(key);
    if (entry == null) return null;
    if (_isExpired(entry)) {
      _bytes -= entry.size;
      return null;
    }
    // Re-insert to mark the entry as most recently used.
    _entries[key] = entry;
    return entry.value;
  }

  /// Reads without changing LRU order. Useful for diagnostics.
  V? peek(K key) {
    final entry = _entries[key];
    if (entry == null) return null;
    if (_isExpired(entry)) {
      _entries.remove(key);
      _bytes -= entry.size;
      return null;
    }
    return entry.value;
  }

  void put(K key, V value) {
    final previous = _entries.remove(key);
    if (previous != null) _bytes -= previous.size;
    final size = sizeOf?.call(value) ?? 0;
    _entries[key] = _AnimeCacheEntry(value, _clock(), size);
    _bytes += size;
    _trim();
  }

  V? remove(K key) {
    final entry = _entries.remove(key);
    if (entry == null) return null;
    _bytes -= entry.size;
    return entry.value;
  }

  void removeWhere(bool Function(K key, V value) test) {
    final keys = <K>[];
    for (final entry in _entries.entries) {
      if (test(entry.key, entry.value.value)) keys.add(entry.key);
    }
    for (final key in keys) {
      remove(key);
    }
  }

  void clear() {
    _entries.clear();
    _bytes = 0;
  }

  bool _isExpired(_AnimeCacheEntry<V> entry) =>
      _clock().difference(entry.createdAt) >= ttl;

  void _trim() {
    while (_entries.length > maxEntries) {
      _evictOldest();
    }
    final limit = maxBytes;
    if (limit != null) {
      while (_bytes > limit && _entries.isNotEmpty) {
        _evictOldest();
      }
    }
  }

  void _evictOldest() {
    if (_entries.isEmpty) return;
    final key = _entries.keys.first;
    final entry = _entries.remove(key);
    if (entry != null) _bytes -= entry.size;
  }
}
