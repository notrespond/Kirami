import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../models/anime_stream_models.dart';
import 'anime_http_client.dart';
import 'anime_ttl_cache.dart';
import 'hls_ad_filter_proxy.dart';

/// In-memory cache for next-episode playlist snapshots. It never stores media
/// segments and is intentionally small (8 playlists / 8 MiB / 4 minutes,
/// aligned with the resolved-stream TTL).
class AnimePlaylistSnapshotCache {
  AnimePlaylistSnapshotCache({AnimeCacheClock? clock})
    : _cache = AnimeTtlCache<String, AnimePlaylistSnapshot>(
        ttl: const Duration(minutes: 4),
        maxEntries: 8,
        maxBytes: 8 * 1024 * 1024,
        sizeOf: (snapshot) => snapshot.byteLength,
        clock: clock,
      );

  final AnimeTtlCache<String, AnimePlaylistSnapshot> _cache;

  AnimePlaylistSnapshot? get(String streamUrl) => _cache.get(streamUrl);

  void put(AnimePlaylistSnapshot snapshot) =>
      _cache.put(snapshot.streamUrl, snapshot);

  void remove(String streamUrl) => _cache.remove(streamUrl);

  void clear() => _cache.clear();

  int get length => _cache.length;
  int get bytes => _cache.bytes;
}

/// Fetches and validates a VOD HLS playlist (master + the highest-bandwidth
/// variant) without downloading any media segments.
class AnimePlaylistPrefetcher {
  static Future<AnimePlaylistSnapshot?> fetch({
    required AnimeResolvedStream stream,
    required AnimeHttpClient client,
    CancelToken? cancelToken,
    bool verifySsl = true,
  }) async {
    if (stream.kind != AnimeStreamKind.hls) return null;
    final response = await client.get(
      stream.url,
      headers: stream.headers,
      timeout: const Duration(seconds: 8),
      retries: 1,
      cancelToken: cancelToken,
      verifySsl: verifySsl,
    );
    if (cancelToken?.isCancelled ?? false) return null;
    if (!response.text.contains('#EXTM3U')) return null;
    final base = response.uri;
    if (!looksLikeMasterPlaylist(response.text)) {
      return AnimePlaylistSnapshot(
        streamUrl: stream.url,
        createdAt: DateTime.now(),
        mediaText: response.text,
        mediaBase: base,
      );
    }

    final infos = parseMasterVariantInfos(response.text, base);
    if (infos.isEmpty) return null;
    var preferred = 0;
    for (var index = 1; index < infos.length; index++) {
      if (infos[index].bandwidth > infos[preferred].bandwidth) {
        preferred = index;
      }
    }
    String? variantText;
    Uri? variantBase;
    try {
      final variant = await client.get(
        infos[preferred].uri.toString(),
        headers: stream.headers,
        timeout: const Duration(seconds: 8),
        retries: 1,
        cancelToken: cancelToken,
        verifySsl: verifySsl,
      );
      if (!(cancelToken?.isCancelled ?? false) &&
          variant.text.contains('#EXTM3U')) {
        variantText = variant.text;
        variantBase = variant.uri;
      }
    } catch (error) {
      // A master-only snapshot still lets prepare() skip the first request.
      debugPrint('[anime] playlist variant prefetch failed: $error');
    }
    return AnimePlaylistSnapshot(
      streamUrl: stream.url,
      createdAt: DateTime.now(),
      masterText: response.text,
      masterBase: base,
      variants: [for (final info in infos) info.uri],
      prefetchedVariantIndex: variantText == null ? null : preferred,
      prefetchedVariantText: variantText,
      prefetchedVariantBase: variantBase,
    );
  }
}
