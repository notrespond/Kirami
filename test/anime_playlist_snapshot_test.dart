import 'package:bilipure/features/anime/engine/anime_playlist_snapshot.dart';
import 'package:bilipure/features/anime/engine/hls_ad_filter_proxy.dart';
import 'package:flutter_test/flutter_test.dart';

AnimePlaylistSnapshot _snapshot(String id, {String? mediaText}) =>
    AnimePlaylistSnapshot(
      streamUrl: 'https://cdn.example.com/$id.m3u8',
      createdAt: DateTime(2026, 11, 27, 12),
      mediaText: mediaText ?? '#EXTM3U\n',
      mediaBase: Uri.parse('https://cdn.example.com/$id.m3u8'),
    );

void main() {
  test('parses variants with their declared bandwidth', () {
    final infos = parseMasterVariantInfos(
      '#EXTM3U\n'
      '#EXT-X-STREAM-INF:BANDWIDTH=800000\n'
      'low.m3u8\n'
      '#EXT-X-STREAM-INF:BANDWIDTH=2000000\n'
      'high.m3u8\n',
      Uri.parse('https://cdn.example.com/master.m3u8'),
    );
    expect(infos.map((info) => info.bandwidth).toList(), [800000, 2000000]);
    expect(infos[1].uri.toString(), 'https://cdn.example.com/high.m3u8');
  });

  test('snapshot cache is bounded by entries and TTL', () {
    var now = DateTime(2026, 11, 27, 12);
    final cache = AnimePlaylistSnapshotCache(clock: () => now);
    for (var index = 0; index < 9; index++) {
      cache.put(_snapshot('$index'));
    }
    expect(cache.length, 8);
    expect(cache.get('https://cdn.example.com/0.m3u8'), isNull);
    expect(cache.get('https://cdn.example.com/8.m3u8'), isNotNull);

    now = now.add(const Duration(minutes: 4, seconds: 1));
    expect(cache.get('https://cdn.example.com/8.m3u8'), isNull);
  });

  test('snapshot cache is bounded by bytes', () {
    final cache = AnimePlaylistSnapshotCache();
    final fiveMiB = 'a'.padRight(5 * 1024 * 1024, 'a');
    cache.put(_snapshot('a', mediaText: fiveMiB));
    cache.put(_snapshot('b', mediaText: fiveMiB));
    expect(cache.length, 1);
    expect(cache.bytes, lessThanOrEqualTo(8 * 1024 * 1024));
    expect(cache.get('https://cdn.example.com/a.m3u8'), isNull);
  });
}
