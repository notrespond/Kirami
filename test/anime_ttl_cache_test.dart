import 'package:bilipure/features/anime/engine/anime_ttl_cache.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late DateTime now;

  setUp(() {
    now = DateTime(2026, 11, 27, 12);
  });

  AnimeTtlCache<String, String> cache({
    Duration ttl = const Duration(minutes: 3),
    int maxEntries = 4,
    int? maxBytes,
  }) => AnimeTtlCache<String, String>(
    ttl: ttl,
    maxEntries: maxEntries,
    maxBytes: maxBytes,
    sizeOf: maxBytes == null ? null : (value) => value.length,
    clock: () => now,
  );

  test('expires entries after the TTL', () {
    final value = cache(ttl: const Duration(seconds: 10));
    value.put('a', 'alpha');
    now = now.add(const Duration(seconds: 9));
    expect(value.get('a'), 'alpha');
    now = now.add(const Duration(seconds: 2));
    expect(value.get('a'), isNull);
    expect(value.length, 0);
  });

  test('evicts the least recently used entry at maxEntries', () {
    final value = cache(maxEntries: 2);
    value.put('a', 'alpha');
    value.put('b', 'beta');
    expect(value.get('a'), 'alpha'); // touch a, b becomes oldest
    value.put('c', 'gamma');
    expect(value.get('b'), isNull);
    expect(value.get('a'), 'alpha');
    expect(value.get('c'), 'gamma');
  });

  test('enforces the byte budget and drops oversized entries', () {
    final value = cache(maxEntries: 10, maxBytes: 5);
    value.put('a', '123');
    value.put('b', '4567');
    expect(value.bytes, 4);
    expect(value.get('a'), isNull);
    expect(value.get('b'), '4567');

    value.put('c', '1234567890');
    expect(value.get('c'), isNull);
    expect(value.bytes, 0);
  });

  test('removeWhere and clear release accounted bytes', () {
    final value = cache(maxBytes: 100);
    value.put('source-a|1', '123');
    value.put('source-b|2', '4567');
    value.removeWhere((key, _) => key.startsWith('source-a|'));
    expect(value.get('source-a|1'), isNull);
    expect(value.bytes, 4);
    value.clear();
    expect(value.length, 0);
    expect(value.bytes, 0);
  });
}
