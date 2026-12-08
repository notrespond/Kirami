import '../engine/anime_source_parser.dart' show cleanAnimeTitle;
import '../models/anime_item.dart';
import '../models/anime_source.dart';

/// One source's deduplicated search hits, used by the source picker.
class AnimeSearchSourceGroup {
  const AnimeSearchSourceGroup({
    required this.sourceId,
    required this.sourceName,
    required this.latencyMs,
    this.probeError = '',
    this.probeDetail = '',
    required this.typeLabel,
    required this.hits,
  });

  final String sourceId;
  final String sourceName;
  final int latencyMs;
  final String probeError;
  final String probeDetail;
  final String typeLabel;
  final List<AnimeSearchHit> hits;
}

String normalizeSearchDetailUrl(String value) {
  var url = value.trim();
  while (url.endsWith('/')) {
    url = url.substring(0, url.length - 1);
  }
  return url;
}

String normalizeSearchTitle(String value) {
  final cleaned = cleanAnimeTitle(value).toLowerCase();
  return cleaned.replaceAll(
    RegExp(r'''[\s\-_:：·・,，.。!！?？/\\|()（）\[\]【】《》<>「」『』"“”'’~～]'''),
    '',
  );
}

/// Removes whitespace and punctuation without stripping season suffixes.
///
/// Used to spot near-duplicate rows such as `第三季反击篇` and `第三季 反击篇`.
String looseSearchTitle(String value) => value.trim().toLowerCase().replaceAll(
  RegExp(r"""[\s\-—_:：·・,，.。!！?？/\\|()（）\[\]【】《》<>「」『』"“”'’~～、；;+=*&#@$%^]+"""),
  '',
);

/// Removes duplicate hits from the merged search results.
///
/// A hit is a duplicate only when the same source already returned the same
/// normalized detail URL. Titles are deliberately not used as keys: one source
/// often lists multiple seasons/specials that share a normalized title, and
/// collapsing them made the picker look incomplete.
List<AnimeSearchHit> dedupeSearchHits(Iterable<AnimeSearchHit> hits) {
  final urls = <String>{};
  final result = <AnimeSearchHit>[];
  for (final hit in hits) {
    final sourceId = hit.sourceId.trim();
    if (sourceId.isEmpty) continue;
    final urlKey = '$sourceId|${normalizeSearchDetailUrl(hit.detailUrl)}';
    if (!urls.add(urlKey)) continue;
    result.add(hit);
  }
  return result;
}

/// Deduplicates direct-search rows by source + detail URL and by source +
/// loose title (whitespace/punctuation removed).
///
/// When two rows only differ by spacing/punctuation, the richer record (cover,
/// latest episode, summary, tags, ...) is kept.
List<AnimeSearchHit> dedupeNearDuplicateSearchHits(
  Iterable<AnimeSearchHit> hits,
) {
  final urls = <String>{};
  final byTitle = <String, int>{};
  final result = <AnimeSearchHit>[];
  for (final hit in hits) {
    final sourceId = hit.sourceId.trim();
    if (sourceId.isEmpty) continue;
    final urlKey = '$sourceId|${normalizeSearchDetailUrl(hit.detailUrl)}';
    final loose = looseSearchTitle(hit.title);
    final titleKey = loose.isEmpty ? '' : '$sourceId|$loose';
    final existingIndex = titleKey.isEmpty ? null : byTitle[titleKey];
    if (existingIndex != null) {
      if (_hitRichness(hit) > _hitRichness(result[existingIndex])) {
        result[existingIndex] = hit;
        urls.add(urlKey);
      }
      continue;
    }
    if (!urls.add(urlKey)) continue;
    if (titleKey.isNotEmpty) byTitle[titleKey] = result.length;
    result.add(hit);
  }
  return result;
}

int _hitRichness(AnimeSearchHit hit) =>
    hit.title.length +
    (hit.coverUrl.trim().isNotEmpty ? 20 : 0) +
    (hit.latestEpisode?.trim().isNotEmpty == true ? 12 : 0) +
    (hit.summary.trim().isNotEmpty ? 16 : 0) +
    (hit.tags.isNotEmpty ? 8 : 0) +
    (hit.score != null ? 5 : 0) +
    (hit.vodId.isNotEmpty ? 4 : 0) +
    (hit.playUrl.isNotEmpty ? 6 : 0);

/// Sorts hits by how closely their title matches any of [keywords]. No rows are
/// removed, so valid alternate translations from different sources survive.
List<AnimeSearchHit> rankSearchHits(
  Iterable<AnimeSearchHit> hits,
  Iterable<String> keywords,
) {
  final entries = _scoreEntries(hits, keywords);
  entries.sort((a, b) {
    final byScore = b.score.compareTo(a.score);
    if (byScore != 0) return byScore;
    // Shorter titles win ties: the base season ranks above its longer
    // "第二季 / 剧场版" siblings that normalize to the same key.
    final byLength = a.hit.title.length.compareTo(b.hit.title.length);
    if (byLength != 0) return byLength;
    return a.index.compareTo(b.index);
  });
  return [for (final entry in entries) entry.hit];
}

/// Removes obviously unrelated rows from a **single source's** result batch.
///
/// The filter only runs when that batch contains a strong match (the keyword
/// appears in the title). If every row is a weak match — common for alternate
/// spellings or translations — the whole batch is kept so valid results are
/// never hidden.
List<AnimeSearchHit> filterRelevantSearchHits(
  Iterable<AnimeSearchHit> hits,
  Iterable<String> keywords,
) {
  final entries = _scoreEntries(hits, keywords);
  final hasStrongMatch = entries.any((entry) => entry.score >= 2);
  return [
    for (final entry in entries)
      if (!hasStrongMatch || entry.score > 0) entry.hit,
  ];
}

List<({int score, int index, AnimeSearchHit hit})> _scoreEntries(
  Iterable<AnimeSearchHit> hits,
  Iterable<String> keywords,
) {
  final normalizedKeywords = <String>[];
  for (final keyword in keywords) {
    final value = normalizeSearchTitle(keyword);
    if (value.isNotEmpty && !normalizedKeywords.contains(value)) {
      normalizedKeywords.add(value);
    }
  }
  final entries = <({int score, int index, AnimeSearchHit hit})>[];
  var index = 0;
  for (final hit in hits) {
    final title = normalizeSearchTitle(hit.title);
    entries.add((
      score: _bestTitleScore(title, normalizedKeywords),
      index: index++,
      hit: hit,
    ));
  }
  return entries;
}

int _bestTitleScore(String title, List<String> keywords) {
  if (title.isEmpty || keywords.isEmpty) return 0;
  var best = 0;
  for (final keyword in keywords) {
    final score = _titleScore(title, keyword);
    if (score > best) best = score;
  }
  return best;
}

int _titleScore(String title, String keyword) {
  if (title == keyword) return 4;
  if (title.startsWith(keyword)) return 3;
  if (title.contains(keyword) || keyword.contains(title)) return 2;
  return _sharesBigram(title, keyword) ? 1 : 0;
}

bool _sharesBigram(String a, String b) {
  if (a.length <= 1 || b.length <= 1) return a.contains(b) || b.contains(a);
  final grams = <String>{
    for (var index = 0; index < a.length - 1; index++)
      a.substring(index, index + 2),
  };
  for (var index = 0; index < b.length - 1; index++) {
    if (grams.contains(b.substring(index, index + 2))) return true;
  }
  return false;
}

/// One poster-level group of hits that refer to the same anime across sources.
class AnimeAggregatedSearchGroup {
  const AnimeAggregatedSearchGroup({
    required this.key,
    required this.title,
    required this.hits,
    required this.coverUrl,
    required this.latestEpisode,
    required this.sourceNames,
  });

  final String key;
  final String title;
  final List<AnimeSearchHit> hits;

  /// Best non-empty cover found in the group (cross-source fallback).
  final String coverUrl;
  final String latestEpisode;
  final List<String> sourceNames;

  int get sourceCount {
    final ids = {
      for (final hit in hits)
        if (hit.sourceId.trim().isNotEmpty) hit.sourceId.trim(),
    };
    return ids.isEmpty ? sourceNames.length : ids.length;
  }

  AnimeSearchHit get primary => hits.first;
}

/// Merges direct-search hits from different sources into one entry per
/// normalized title (whitespace/punctuation/case-insensitive).
List<AnimeAggregatedSearchGroup> aggregateSearchHits(
  Iterable<AnimeSearchHit> hits,
) {
  final grouped = <String, List<AnimeSearchHit>>{};
  final order = <String>[];
  for (final hit in dedupeNearDuplicateSearchHits(hits)) {
    final normalized = looseSearchTitle(hit.title);
    final key = normalized.isEmpty
        ? '${hit.sourceId}|${normalizeSearchDetailUrl(hit.detailUrl)}'
        : normalized;
    final existing = grouped[key];
    if (existing == null) {
      grouped[key] = [hit];
      order.add(key);
    } else {
      existing.add(hit);
    }
  }
  return [
    for (final key in order)
      if (grouped[key]!.isNotEmpty) _buildAggregatedGroup(key, grouped[key]!),
  ];
}

AnimeAggregatedSearchGroup _buildAggregatedGroup(
  String key,
  List<AnimeSearchHit> hits,
) {
  var representative = hits.first;
  for (final hit in hits.skip(1)) {
    if (hit.title.trim().length > representative.title.trim().length) {
      representative = hit;
    }
  }
  final cover = hits
      .map((hit) => hit.coverUrl.trim())
      .firstWhere((value) => value.isNotEmpty, orElse: () => '');
  final latest = hits
      .map((hit) => hit.latestEpisode?.trim() ?? '')
      .firstWhere((value) => value.isNotEmpty, orElse: () => '');
  final sourceNames = <String>[];
  for (final hit in hits) {
    final name = hit.sourceName.trim().isEmpty
        ? hit.sourceId.trim()
        : hit.sourceName.trim();
    if (name.isNotEmpty && !sourceNames.contains(name)) sourceNames.add(name);
  }
  return AnimeAggregatedSearchGroup(
    key: key,
    title: representative.title.trim().isEmpty
        ? representative.sourceName
        : representative.title.trim(),
    hits: List.unmodifiable(hits),
    coverUrl: cover,
    latestEpisode: latest,
    sourceNames: List.unmodifiable(sourceNames),
  );
}

/// Groups hits by their enabled source, preserving [sources] order.
List<AnimeSearchSourceGroup> groupSearchHits(
  List<AnimeSource> sources,
  Iterable<AnimeSearchHit> hits,
) {
  final bySource = <String, List<AnimeSearchHit>>{};
  for (final hit in dedupeSearchHits(hits)) {
    bySource.putIfAbsent(hit.sourceId, () => []).add(hit);
  }
  final groups = <AnimeSearchSourceGroup>[];
  final seen = <String>{};
  for (final source in sources) {
    final sourceHits = bySource[source.id];
    if (sourceHits == null || sourceHits.isEmpty) continue;
    seen.add(source.id);
    groups.add(
      AnimeSearchSourceGroup(
        sourceId: source.id,
        sourceName: source.name,
        latencyMs: source.latencyMs,
        probeError: source.probeError,
        probeDetail: source.probeDetail,
        typeLabel: source.isMaccms ? 'API' : 'WEB',
        hits: List.unmodifiable(sourceHits),
      ),
    );
  }
  for (final entry in bySource.entries) {
    if (seen.contains(entry.key)) continue;
    final first = entry.value.first;
    groups.add(
      AnimeSearchSourceGroup(
        sourceId: entry.key,
        sourceName: first.sourceName.isEmpty ? entry.key : first.sourceName,
        latencyMs: 0,
        typeLabel: '',
        hits: List.unmodifiable(entry.value),
      ),
    );
  }
  return groups;
}
