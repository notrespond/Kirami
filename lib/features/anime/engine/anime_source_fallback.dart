import 'package:dio/dio.dart' show CancelToken;

import '../danmaku/anime_danmaku_service.dart' show extractEpisodeNumber;
import '../models/anime_item.dart';
import '../models/anime_source.dart';
import '../models/anime_stream_models.dart';
import 'anime_source_parser.dart' show cleanAnimeTitle;

typedef AnimeFallbackSearch = Future<List<AnimeSearchHit>> Function(
  AnimeSource source,
  String keyword, {
  CancelToken? cancelToken,
});
typedef AnimeFallbackDetail = Future<AnimeDetail> Function(
  AnimeSource source,
  AnimeSearchHit hit, {
  CancelToken? cancelToken,
});

class AnimeFallbackCandidate {
  const AnimeFallbackCandidate({
    required this.source,
    required this.hit,
    required this.detail,
    required this.routeIndex,
    required this.episodeIndex,
  });

  final AnimeSource source;
  final AnimeSearchHit hit;
  final AnimeDetail detail;
  final int routeIndex;
  final int episodeIndex;
}

class AnimeFallbackResult {
  const AnimeFallbackResult({
    this.candidate,
    required this.attemptedSourceIds,
    this.errors = const [],
  });

  final AnimeFallbackCandidate? candidate;

  /// Sources whose search/detail was attempted, so the caller can skip them
  /// on the next click even when no match was found.
  final Set<String> attemptedSourceIds;
  final List<String> errors;
}

/// Finds the next source that carries the same episode.
///
/// The matcher is deliberately conservative: a source only wins when its
/// title matches the catalog title (normalized equality or containment), and
/// an episode wins by number first. Positional matching is allowed only when
/// the candidate route has exactly the same episode count as the current one.
class AnimeSourceFallback {
  AnimeSourceFallback({required this.search, required this.detail});

  final AnimeFallbackSearch search;
  final AnimeFallbackDetail detail;

  static const _searchTimeout = Duration(seconds: 5);
  static const _detailTimeout = Duration(seconds: 8);
  static const _batchConcurrency = 3;

  Future<AnimeFallbackResult> findCandidate({
    required List<AnimeSource> sources,
    required Set<String> excludedSourceIds,
    required String title,
    required int preferredEpisodeIndex,
    required int currentRouteEpisodeCount,
    String episodeTitle = '',
    String year = '',
    int maxSources = 6,
    Duration deadline = const Duration(seconds: 30),
    void Function(String status)? onStatus,
    CancelToken? cancelToken,
  }) async {
    final rawTitle = title.trim();
    final cleanedTitle = cleanAnimeTitle(rawTitle);
    final normalizedTarget = _normalizeTitle(cleanedTitle);
    final started = DateTime.now();
    final attempted = <String>{};
    final errors = <String>[];
    final seen = <String>{};
    final targets = <AnimeSource>[];
    for (final source in sources) {
      if (targets.length >= maxSources) break;
      if (excludedSourceIds.contains(source.id)) continue;
      if (!seen.add(source.id)) continue;
      targets.add(source);
    }

    Duration remaining() {
      final left = deadline - DateTime.now().difference(started);
      return left > Duration.zero ? left : Duration.zero;
    }

    Future<({AnimeFallbackCandidate? candidate, String? error})> probeSource(
      AnimeSource source,
    ) async {
      if ((cancelToken?.isCancelled ?? false) || remaining() <= Duration.zero) {
        return (candidate: null, error: null);
      }
      attempted.add(source.id);
      onStatus?.call('正在搜索 ${source.name}…');
      List<AnimeSearchHit> hits;
      try {
        hits = await search(
          source,
          rawTitle,
          cancelToken: cancelToken,
        ).timeout(_capTimeout(_searchTimeout, remaining()));
        if (cancelToken?.isCancelled ?? false) {
          return (candidate: null, error: null);
        }
        if (hits.isEmpty &&
            cleanedTitle.isNotEmpty &&
            cleanedTitle != rawTitle &&
            remaining() > Duration.zero) {
          onStatus?.call('正在用清洗标题搜索 ${source.name}…');
          hits = await search(
            source,
            cleanedTitle,
            cancelToken: cancelToken,
          ).timeout(_capTimeout(_searchTimeout, remaining()));
          if (cancelToken?.isCancelled ?? false) {
            return (candidate: null, error: null);
          }
        }
      } catch (_) {
        if (cancelToken?.isCancelled ?? false) {
          return (candidate: null, error: null);
        }
        return (candidate: null, error: '${source.name}：搜索失败');
      }

      final hit = _pickHit(hits, normalizedTarget, year);
      if (hit == null) {
        return (candidate: null, error: '${source.name}：没有匹配条目');
      }

      onStatus?.call('正在检查 ${source.name} 的剧集…');
      AnimeDetail candidateDetail;
      try {
        candidateDetail = await detail(
          source,
          hit,
          cancelToken: cancelToken,
        ).timeout(_capTimeout(_detailTimeout, remaining()));
      } catch (_) {
        if (cancelToken?.isCancelled ?? false) {
          return (candidate: null, error: null);
        }
        return (candidate: null, error: '${source.name}：详情加载失败');
      }
      if (cancelToken?.isCancelled ?? false) {
        return (candidate: null, error: null);
      }

      final match = matchFallbackEpisode(
        candidateDetail,
        preferredIndex: preferredEpisodeIndex,
        currentRouteEpisodeCount: currentRouteEpisodeCount,
        episodeTitle: episodeTitle,
      );
      if (match == null) {
        return (candidate: null, error: '${source.name}：未找到同一集');
      }
      return (
        candidate: AnimeFallbackCandidate(
          source: source,
          hit: hit,
          detail: candidateDetail,
          routeIndex: match.routeIndex,
          episodeIndex: match.episodeIndex,
        ),
        error: null,
      );
    }

    for (var offset = 0; offset < targets.length; offset += _batchConcurrency) {
      if (cancelToken?.isCancelled ?? false) break;
      if (remaining() <= Duration.zero) break;
      final end = offset + _batchConcurrency > targets.length
          ? targets.length
          : offset + _batchConcurrency;
      final batch = targets.sublist(offset, end);
      final outcomes = await Future.wait([
        for (final source in batch) probeSource(source),
      ]);
      for (final outcome in outcomes) {
        if (outcome.error != null) errors.add(outcome.error!);
        if (outcome.candidate != null) {
          return AnimeFallbackResult(
            candidate: outcome.candidate,
            attemptedSourceIds: attempted,
            errors: errors,
          );
        }
      }
    }

    return AnimeFallbackResult(attemptedSourceIds: attempted, errors: errors);
  }

  /// Tries one explicitly chosen source, used by the PGC source panel. The
  /// matching rules are identical to [findCandidate], including the cleaned
  /// title retry and the conservative episode check.
  Future<AnimeFallbackResult> findCandidateForSource({
    required AnimeSource source,
    required String title,
    required int preferredEpisodeIndex,
    required int currentRouteEpisodeCount,
    String episodeTitle = '',
    String year = '',
    Duration deadline = const Duration(seconds: 20),
    void Function(String status)? onStatus,
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) {
      return const AnimeFallbackResult(attemptedSourceIds: {});
    }
    final rawTitle = title.trim();
    final cleanedTitle = cleanAnimeTitle(rawTitle);
    final normalizedTarget = _normalizeTitle(cleanedTitle);
    final started = DateTime.now();
    Duration remaining() {
      final left = deadline - DateTime.now().difference(started);
      return left > Duration.zero ? left : Duration.zero;
    }

    List<AnimeSearchHit> hits;
    try {
      hits = await search(
        source,
        rawTitle,
        cancelToken: cancelToken,
      ).timeout(_capTimeout(_searchTimeout, remaining()));
      if (cancelToken?.isCancelled ?? false) {
        return const AnimeFallbackResult(attemptedSourceIds: {});
      }
      if (hits.isEmpty &&
          cleanedTitle.isNotEmpty &&
          cleanedTitle != rawTitle &&
          remaining() > Duration.zero) {
        onStatus?.call('正在用清洗标题搜索 ${source.name}…');
        hits = await search(
          source,
          cleanedTitle,
          cancelToken: cancelToken,
        ).timeout(_capTimeout(_searchTimeout, remaining()));
      }
    } catch (_) {
      return const AnimeFallbackResult(attemptedSourceIds: {});
    }
    if (cancelToken?.isCancelled ?? false) {
      return const AnimeFallbackResult(attemptedSourceIds: {});
    }
    final hit = _pickHit(hits, normalizedTarget, year);
    if (hit == null) {
      return const AnimeFallbackResult(attemptedSourceIds: {});
    }
    onStatus?.call('正在检查 ${source.name} 的剧集…');
    AnimeDetail candidateDetail;
    try {
      candidateDetail = await detail(
        source,
        hit,
        cancelToken: cancelToken,
      ).timeout(_capTimeout(_detailTimeout, remaining()));
    } catch (_) {
      return AnimeFallbackResult(attemptedSourceIds: {source.id});
    }
    if (cancelToken?.isCancelled ?? false) {
      return AnimeFallbackResult(attemptedSourceIds: {source.id});
    }
    final match = matchFallbackEpisode(
      candidateDetail,
      preferredIndex: preferredEpisodeIndex,
      currentRouteEpisodeCount: currentRouteEpisodeCount,
      episodeTitle: episodeTitle,
    );
    if (match == null) {
      return AnimeFallbackResult(attemptedSourceIds: {source.id});
    }
    return AnimeFallbackResult(
      candidate: AnimeFallbackCandidate(
        source: source,
        hit: hit,
        detail: candidateDetail,
        routeIndex: match.routeIndex,
        episodeIndex: match.episodeIndex,
      ),
      attemptedSourceIds: {source.id},
    );
  }

  AnimeSearchHit? _pickHit(
    List<AnimeSearchHit> hits,
    String target, [
    String year = '',
  ]) {
    if (target.isEmpty) return null;
    final candidates = <AnimeSearchHit>[];
    for (final hit in hits) {
      final normalized = _normalizeTitle(hit.title);
      if (normalized.isEmpty) continue;
      if (normalized == target ||
          normalized.contains(target) ||
          target.contains(normalized)) {
        candidates.add(hit);
      }
    }
    if (candidates.isEmpty) return null;
    candidates.sort(
      (a, b) =>
          _hitScore(b, target, year).compareTo(_hitScore(a, target, year)),
    );
    return candidates.first;
  }

  int _hitScore(AnimeSearchHit hit, String target, String year) {
    final normalized = _normalizeTitle(hit.title);
    var score = normalized == target ? 100 : 60;
    final targetYear = year.trim();
    if (targetYear.isNotEmpty && hit.year.trim() == targetYear) score += 24;
    if (RegExp(
      r'解说|预告|花絮|片段|速看|合集|(?:^|\s)pv\d*',
      caseSensitive: false,
    ).hasMatch(hit.title)) {
      score -= 45;
    }
    return score;
  }
}

/// Matches an episode in another source's detail.
///
/// `episodeTitle` is the current episode title; its number wins. If no number
/// is available, positional matching is allowed only for routes whose episode
/// count equals [currentRouteEpisodeCount].
({int routeIndex, int episodeIndex})? matchFallbackEpisode(
  AnimeDetail detail, {
  required int preferredIndex,
  required int currentRouteEpisodeCount,
  String episodeTitle = '',
}) {
  if (detail.routes.isEmpty) return null;
  final target = extractEpisodeNumber(episodeTitle);
  if (target != null) {
    for (var routeIndex = 0; routeIndex < detail.routes.length; routeIndex++) {
      final episodes = detail.routes[routeIndex].episodes;
      for (var index = 0; index < episodes.length; index++) {
        if (extractEpisodeNumber(episodes[index].title) == target) {
          return (routeIndex: routeIndex, episodeIndex: index);
        }
      }
    }
    return null;
  }
  if (preferredIndex < 0 || currentRouteEpisodeCount <= 0) return null;
  for (var routeIndex = 0; routeIndex < detail.routes.length; routeIndex++) {
    final episodes = detail.routes[routeIndex].episodes;
    if (episodes.length == currentRouteEpisodeCount &&
        preferredIndex < episodes.length) {
      return (routeIndex: routeIndex, episodeIndex: preferredIndex);
    }
  }
  return null;
}

Duration _capTimeout(Duration limit, Duration remaining) =>
    remaining < limit ? remaining : limit;

String _normalizeTitle(String value) {
  final cleaned = cleanAnimeTitle(value).toLowerCase();
  return cleaned.replaceAll(
    RegExp(r'''[\s\-_:：·・,，.。!！?？/\\|()（）\[\]【】《》<>「」『』"“”'’~～]'''),
    '',
  );
}
