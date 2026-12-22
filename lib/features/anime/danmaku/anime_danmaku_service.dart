import 'dart:async';
import 'dart:ui' show Color;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../../core/player/bili_playback_service.dart';
import '../../../models/danmaku_comment.dart';
import '../../../utils/memory_probe.dart';
import '../engine/anime_source_endpoints.dart';
import '../metadata/anime_metadata_provider.dart';
import '../metadata/bili_season_service.dart';
import '../models/anime_item.dart';

class AnimeDanmakuQuery {
  const AnimeDanmakuQuery({
    required this.title,
    required this.episodeTitle,
    required this.episodeIndex,
    required this.routeEpisodeCount,
    this.seasonId = 0,
    this.officialCid = 0,
    this.officialAid = 0,
    this.officialBvid = '',
    this.duration = Duration.zero,
  });

  final String title;
  final String episodeTitle;
  final int episodeIndex;
  final int routeEpisodeCount;
  final int seasonId;

  /// PGC episode CID. When non-zero the service skips catalog/title matching
  /// and uses the official episode directly, even if the current stream is a
  /// third-party M3U8.
  final int officialCid;

  /// PGC episode AID and BVID, forwarded to Bilibili's WBI segment endpoint
  /// and Referer header so official episodes behave like normal video requests.
  final int officialAid;
  final String officialBvid;

  /// Used to fetch all Bilibili danmaku segments; a known duration avoids
  /// requesting segments past the end of the episode.
  final Duration duration;
}

class AnimeDanmakuResult {
  const AnimeDanmakuResult({
    required this.comments,
    required this.providerLabel,
    this.fetchedSegments = 0,
  });

  final List<DanmakuComment> comments;
  final String providerLabel;

  /// Number of 6-minute Bilibili segments requested for this cached result.
  /// `0` means segment count is unknown / not applicable (e.g. DanDanPlay).
  final int fetchedSegments;
}

/// Resolves third-party anime episodes to public danmaku.
///
/// Bilibili is tried first because it needs no credentials and reuses the
/// existing player parser. DanDanPlay is an optional fallback served by the
/// PiliPala proxy; if the proxy is absent or disabled it is skipped silently.
class AnimeDanmakuService {
  AnimeDanmakuService({
    required this.catalog,
    required this.seasons,
    required this.playback,
    this.dandanplay,
  }) {
    MemoryProbe.trackAnimeDanmakuService(this);
  }

  final AnimeMetadataProvider catalog;
  final BiliSeasonService seasons;
  final BiliPlaybackService playback;
  final DandanplayDanmakuProvider? dandanplay;
  final Map<String, AnimeDanmakuResult> _cache = {};
  int _cachedCommentCount = 0;

  static const int _maxCachedEpisodes = 24;
  static const int _maxCachedComments = 30000;

  int get cachedEpisodeCount => _cache.length;
  int get cachedCommentCount => _cachedCommentCount;

  static int _segmentCountFor(Duration duration) {
    if (duration <= Duration.zero) return 1;
    return (duration.inMilliseconds / Duration.millisecondsPerMinute / 6)
        .ceil()
        .clamp(1, 100);
  }

  Future<AnimeDanmakuResult?> load(
    AnimeDanmakuQuery query, {
    CancelToken? cancelToken,
  }) async {
    final cacheKey = query.officialCid > 0
        ? 'official|${query.officialCid}'
        : [
            query.title,
            query.episodeTitle,
            query.episodeIndex,
            query.routeEpisodeCount,
            query.seasonId,
          ].join('|');
    final requestedSegments = _segmentCountFor(query.duration);
    final cached = _cache.remove(cacheKey);
    if (cached != null) {
      final hasEnoughSegments =
          query.duration <= Duration.zero ||
          cached.fetchedSegments == 0 ||
          cached.fetchedSegments >= requestedSegments;
      if (hasEnoughSegments) {
        _cache[cacheKey] = cached;
        return cached;
      }
      _cachedCommentCount -= cached.comments.length;
    }

    Object? biliError;
    try {
      final bili = await _loadBiliOrThrow(query, cancelToken);
      if (cancelToken?.isCancelled ?? false) return null;
      if (bili != null && bili.isNotEmpty) {
        final result = AnimeDanmakuResult(
          comments: bili,
          providerLabel: 'B站',
          fetchedSegments: requestedSegments,
        );
        _remember(cacheKey, result);
        return result;
      }
    } catch (error) {
      if (cancelToken?.isCancelled ?? false) return null;
      biliError = error;
      debugPrint('[anime-danmaku] bili failed: $error');
    }

    final fallback = dandanplay;
    if (fallback != null) {
      final ddp = await fallback.load(query, cancelToken: cancelToken);
      if (ddp != null && ddp.isNotEmpty) {
        final result = AnimeDanmakuResult(
          comments: ddp,
          providerLabel: '弹弹play',
        );
        _remember(cacheKey, result);
        return result;
      }
    }
    if (biliError != null) {
      throw biliError;
    }
    return null;
  }

  void _remember(String key, AnimeDanmakuResult result) {
    final existing = _cache.remove(key);
    if (existing != null) {
      _cachedCommentCount -= existing.comments.length;
    }
    while (_cache.isNotEmpty &&
        (_cache.length >= _maxCachedEpisodes ||
            _cachedCommentCount + result.comments.length >
                _maxCachedComments)) {
      final oldestKey = _cache.keys.first;
      final removed = _cache.remove(oldestKey);
      if (removed != null) {
        _cachedCommentCount -= removed.comments.length;
      }
    }
    _cache[key] = result;
    _cachedCommentCount += result.comments.length;
  }

  void clearCache() {
    _cache.clear();
    _cachedCommentCount = 0;
  }

  Future<List<DanmakuComment>?> _loadBiliOrThrow(
    AnimeDanmakuQuery query,
    CancelToken? cancelToken,
  ) async {
    if (query.officialCid > 0) {
      final official = await playback.fetchDanmaku(
        query.officialCid,
        aid: query.officialAid,
        bvid: query.officialBvid,
        duration: query.duration,
        cancelToken: cancelToken,
      );
      if (official.isEmpty) return null;
      return official;
    }

    var seasonId = query.seasonId;
    if (seasonId <= 0) {
      final items = await catalog.searchCatalog(query.title);
      if (cancelToken != null && cancelToken.isCancelled) return null;
      final match = bestTitleMatch(items, query.title);
      seasonId = match?.seasonId ?? 0;
    }
    if (seasonId <= 0) return null;

    final episodes = await seasons.fetchEpisodes(
      seasonId,
      cancelToken: cancelToken,
    );
    if (episodes.isEmpty) return null;
    final index = matchBiliEpisodeIndex(
      episodes: episodes,
      episodeTitle: query.episodeTitle,
      externalIndex: query.episodeIndex,
      externalCount: query.routeEpisodeCount,
    );
    if (index == null) return null;

    final episode = episodes[index];
    final comments = await playback.fetchDanmaku(
      episode.cid,
      duration: query.duration,
      cancelToken: cancelToken,
    );
    if (comments.isEmpty) return null;
    return [...comments]..sort((a, b) => a.time.compareTo(b.time));
  }
}

/// Public Bilibili danmaku fallback is not implemented here; the orchestrator
/// only tries Bilibili and DanDanPlay.

class DandanplayDanmakuProvider {
  DandanplayDanmakuProvider({
    Dio? dio,
    this.baseUrl = AnimeSourceEndpoints.danmakuProxyUrl,
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 5),
               receiveTimeout: const Duration(seconds: 8),
               responseType: ResponseType.json,
             ),
           );

  final Dio _dio;
  final String baseUrl;
  bool? _enabled;
  DateTime? _checkedAt;

  Future<List<DanmakuComment>?> load(
    AnimeDanmakuQuery query, {
    CancelToken? cancelToken,
  }) async {
    if (baseUrl.trim().isEmpty) return null;
    if (!await _health(cancelToken: cancelToken)) return null;
    try {
      final number =
          extractEpisodeNumber(query.episodeTitle) ?? (query.episodeIndex + 1);
      final episodes = await _search(query, number, cancelToken);
      if (episodes.isEmpty) return null;
      final episode = _pickEpisode(episodes, number, query.title);
      if (episode == null) return null;
      final comments = await _comment(episode.episodeId, cancelToken);
      if (comments.isEmpty) return null;
      return comments;
    } catch (error) {
      debugPrint('[anime-danmaku] dandanplay failed: $error');
      return null;
    }
  }

  Future<bool> _health({CancelToken? cancelToken}) async {
    final checkedAt = _checkedAt;
    if (_enabled != null &&
        checkedAt != null &&
        DateTime.now().difference(checkedAt) < const Duration(minutes: 10)) {
      return _enabled!;
    }
    try {
      final response = await _dio.get<Object?>(
        '${_trimSlash(baseUrl)}/health',
        cancelToken: cancelToken,
      );
      final data = response.data;
      _enabled = data is Map && data['enabled'] == true;
    } catch (error) {
      debugPrint('[anime-danmaku] proxy health failed: $error');
      _enabled = false;
    }
    _checkedAt = DateTime.now();
    return _enabled ?? false;
  }

  Future<List<_DdpEpisode>> _search(
    AnimeDanmakuQuery query,
    int episodeNumber,
    CancelToken? cancelToken,
  ) async {
    final response = await _dio.get<Object?>(
      '${_trimSlash(baseUrl)}/search',
      queryParameters: {'title': query.title, 'episode': '$episodeNumber'},
      cancelToken: cancelToken,
    );
    final data = response.data;
    if (data is! Map) return const [];
    final animes = data['animes'];
    if (animes is! List) return const [];
    final episodes = <_DdpEpisode>[];
    for (final anime in animes) {
      if (anime is! Map) continue;
      final animeTitle = anime['animeTitle']?.toString() ?? '';
      final raw = anime['episodes'];
      if (raw is! List) continue;
      for (final entry in raw) {
        if (entry is! Map) continue;
        final id = _asInt(entry['episodeId']);
        if (id <= 0) continue;
        episodes.add(
          _DdpEpisode(
            episodeId: id,
            animeTitle: animeTitle,
            episodeTitle: entry['episodeTitle']?.toString() ?? '',
          ),
        );
      }
    }
    return episodes;
  }

  _DdpEpisode? _pickEpisode(
    List<_DdpEpisode> episodes,
    int number,
    String title,
  ) {
    final target = normalizeAnimeTitle(title);
    final relevant = target.isEmpty
        ? episodes
        : episodes.where((episode) {
            final candidate = normalizeAnimeTitle(episode.animeTitle);
            if (candidate.isEmpty) return false;
            if (candidate == target) return true;
            if (!candidate.contains(target) && !target.contains(candidate)) {
              return false;
            }
            final shorter = candidate.length < target.length
                ? candidate.length
                : target.length;
            final longer = candidate.length > target.length
                ? candidate.length
                : target.length;
            return shorter / longer >= 0.62;
          }).toList();
    final pool = relevant.isEmpty ? episodes : relevant;
    for (final episode in pool) {
      if (extractEpisodeNumber(episode.episodeTitle) == number) {
        return episode;
      }
    }
    if (pool.length == 1) return pool.first;
    for (final episode in pool) {
      if (_asInt(RegExp(r'\d+').firstMatch(episode.episodeTitle)?.group(0)) ==
          number) {
        return episode;
      }
    }
    return null;
  }

  Future<List<DanmakuComment>> _comment(
    int episodeId,
    CancelToken? cancelToken,
  ) async {
    final response = await _dio.get<Object?>(
      '${_trimSlash(baseUrl)}/comment/$episodeId',
      cancelToken: cancelToken,
    );
    return parseDandanplayComments(response.data);
  }
}

class _DdpEpisode {
  const _DdpEpisode({
    required this.episodeId,
    required this.animeTitle,
    required this.episodeTitle,
  });

  final int episodeId;
  final String animeTitle;
  final String episodeTitle;
}

/// Parses the DanDanPlay `{cid, p, m}` comment shape also used by Bilibili.
List<DanmakuComment> parseDandanplayComments(Object? data) {
  if (data is! Map) return const [];
  final raw = data['comments'];
  if (raw is! List) return const [];
  final comments = <DanmakuComment>[];
  for (final entry in raw) {
    if (entry is! Map) continue;
    final text = entry['m']?.toString().trim() ?? '';
    final p = entry['p']?.toString() ?? '';
    if (text.isEmpty || p.isEmpty) continue;
    final fields = p.split(',');
    if (fields.length < 4) continue;
    final seconds = double.tryParse(fields[0]);
    final mode = int.tryParse(fields[1]);
    final color = int.tryParse(fields[3]);
    if (seconds == null || seconds < 0 || mode == null) continue;
    final type = switch (mode) {
      1 || 2 || 3 => DanmakuCommentMode.scroll,
      4 => DanmakuCommentMode.bottom,
      5 => DanmakuCommentMode.top,
      _ => null,
    };
    if (type == null) continue;
    comments.add(
      DanmakuComment(
        time: Duration(milliseconds: (seconds * 1000).round()),
        mode: type,
        fontSize: 25,
        color: Color(0xFF000000 | ((color ?? 0xFFFFFF) & 0xFFFFFF)),
        text: text,
        uidHash: fields.length > 3 ? fields[3] : '',
        dmid: entry['cid']?.toString() ?? '',
      ),
    );
  }
  comments.sort((a, b) => a.time.compareTo(b.time));
  return comments;
}

String _trimSlash(String value) =>
    value.endsWith('/') ? value.substring(0, value.length - 1) : value;

int _asInt(Object? value) => switch (value) {
  int() => value,
  num() => value.toInt(),
  String() => int.tryParse(value) ?? 0,
  _ => 0,
};

/// Lower-cases, strips HTML and removes punctuation/whitespace so search
/// results and third-party titles can be compared.
String normalizeAnimeTitle(String value) {
  final withoutTags = value.replaceAll(RegExp(r'<[^>]*>'), '');
  final buffer = StringBuffer();
  for (final rune in withoutTags.runes) {
    var char = rune == 0x3000 ? 0x20 : rune;
    if (char >= 0xFF01 && char <= 0xFF5E) {
      char -= 0xFEE0;
    }
    buffer.writeCharCode(char);
  }
  return buffer.toString().toLowerCase().replaceAll(_titleNoise, '');
}

final _titleNoise = RegExp(
  r'''[\s\-_:：·・,，.。!！?？/\\|()（）\[\]【】《》<>「」『』"“”'’~～]''',
);

final _episodePatterns = <RegExp>[
  RegExp(r'第\s*(\d{1,4})\s*[话話集期]'),
  RegExp(
    r'(?:^|[^a-z])(?:episode|ep|e)\s*[.\-]?\s*(\d{1,4})',
    caseSensitive: false,
  ),
  RegExp(r'(\d{1,4})\s*[话話集期]'),
  RegExp(r'^\s*(\d{1,4})\s*$'),
];

final _nonEpisodeMarker = RegExp(
  r'预告|花絮|特典|剧场版|总集篇|\b(?:pv|op|ed|sp)\s*\d*\b',
  caseSensitive: false,
);

int? extractEpisodeNumber(String value) {
  final text = value.replaceAll(RegExp(r'<[^>]*>'), '').trim();
  if (text.isEmpty) return null;
  if (_nonEpisodeMarker.hasMatch(text)) return null;
  for (final pattern in _episodePatterns) {
    final match = pattern.firstMatch(text);
    final number = int.tryParse(match?.group(1) ?? '');
    if (number != null && number > 0) return number;
  }
  return null;
}

int? _seasonNumber(String value) {
  final text = normalizeAnimeTitle(value);
  final chinese = RegExp(r'第([一二三四五六七八九十\d]+)季').firstMatch(text);
  if (chinese != null) {
    final raw = chinese.group(1)!;
    final direct = int.tryParse(raw);
    if (direct != null) return direct;
    final map = {
      '一': 1,
      '二': 2,
      '三': 3,
      '四': 4,
      '五': 5,
      '六': 6,
      '七': 7,
      '八': 8,
      '九': 9,
      '十': 10,
    };
    return map[raw];
  }
  final latin = RegExp(r'(?:season|s)(\d{1,2})').firstMatch(text);
  final number = int.tryParse(latin?.group(1) ?? '');
  return number != null && number > 0 ? number : null;
}

bool _specialKind(String value) =>
    RegExp(r'(剧场版|ova|oad|特别篇|总集篇)', caseSensitive: false).hasMatch(value);

/// A missing season marker is treated as season 1; explicit different seasons
/// never match.
bool _seasonsCompatible(String left, String right) {
  final leftSeason = _seasonNumber(left);
  final rightSeason = _seasonNumber(right);
  if (leftSeason == null && rightSeason == null) return true;
  if (leftSeason == null) return rightSeason == 1;
  if (rightSeason == null) return leftSeason == 1;
  return leftSeason == rightSeason;
}

/// Returns the Bilibili search result whose title confidently matches the
/// third-party title, or null. Season/special markers must agree on both sides.
AnimeItem? bestTitleMatch(List<AnimeItem> items, String title) {
  final target = normalizeAnimeTitle(title);
  if (target.isEmpty) return null;
  final targetSpecial = _specialKind(title);

  for (final item in items) {
    final candidate = normalizeAnimeTitle(item.title);
    if (candidate.isEmpty) continue;
    if (candidate != target) continue;
    if (!_seasonsCompatible(item.title, title)) continue;
    if (_specialKind(item.title) != targetSpecial) continue;
    return item;
  }

  AnimeItem? best;
  var bestScore = 0.0;
  for (final item in items) {
    final candidate = normalizeAnimeTitle(item.title);
    if (candidate.isEmpty) continue;
    if (!candidate.contains(target) && !target.contains(candidate)) continue;
    if (!_seasonsCompatible(item.title, title)) continue;
    if (_specialKind(item.title) != targetSpecial) continue;
    final shorter = candidate.length < target.length
        ? candidate.length
        : target.length;
    final longer = candidate.length > target.length
        ? candidate.length
        : target.length;
    final score = shorter / longer;
    if (score >= 0.62 && score > bestScore) {
      best = item;
      bestScore = score;
    }
  }
  return best;
}

/// Matches a third-party episode to a Bilibili season episode. A numeric match
/// is always preferred; positional matching is only allowed when the route and
/// the season have exactly the same episode count. Anything else is a miss.
int? matchBiliEpisodeIndex({
  required List<BiliSeasonEpisode> episodes,
  required String episodeTitle,
  required int externalIndex,
  required int externalCount,
}) {
  if (episodes.isEmpty) return null;
  final number = extractEpisodeNumber(episodeTitle);
  if (number != null) {
    for (var index = 0; index < episodes.length; index++) {
      final episode = episodes[index];
      if (extractEpisodeNumber(episode.title) == number ||
          extractEpisodeNumber(episode.showTitle) == number) {
        return index;
      }
      if (int.tryParse(episode.title.trim()) == number) return index;
    }
  }
  if (externalCount == episodes.length &&
      externalIndex >= 0 &&
      externalIndex < episodes.length) {
    return externalIndex;
  }
  return null;
}
