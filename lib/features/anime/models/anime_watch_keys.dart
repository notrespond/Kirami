import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'anime_watch_progress.dart';

/// `pgc:<seasonId>:<epId>` — one stable key per official episode.
String pgcEpisodeWatchKey(int seasonId, int epId) =>
    'pgc:$seasonId:$epId';

/// `anime:<sourceId>:<bangumiId>:<episodeHash>` — the episode URL is hashed so
/// long signed play URLs do not bloat the local watched set.
String animeEpisodeWatchKey({
  required String sourceId,
  required String bangumiId,
  required int routeIndex,
  required String episodeUrl,
  required int episodeIndex,
  required String episodeTitle,
}) {
  final normalized = normalizeAnimeUrl(episodeUrl);
  final seed = normalized.isNotEmpty
      ? normalized
      : 'r$routeIndex:e$episodeIndex:$episodeTitle';
  final episodeKey = sha256.convert(utf8.encode(seed)).toString();
  final bangumiPart = bangumiId.length > 64
      ? sha256.convert(utf8.encode(bangumiId)).toString().substring(0, 16)
      : bangumiId;
  return 'anime:$sourceId:$bangumiPart:$episodeKey';
}
