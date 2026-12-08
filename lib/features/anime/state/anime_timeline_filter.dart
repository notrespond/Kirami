import '../models/anime_item.dart';
import '../models/anime_watch_progress.dart';

enum TimelineWatchFilter { all, following, hideCompleted }

enum TimelineSortMode { original, scoreDesc, popularityDesc }

/// Returns the sort options backed by real non-null values in [days].
/// `original` is always available; `scoreDesc` and `popularityDesc` are only
/// exposed when at least one item in the active data source provides a valid
/// positive metric, preventing synthetic/placeholder sorting.
List<TimelineSortMode> availableTimelineSortModes(
  List<AnimeTimelineDay> days,
) {
  var hasScore = false;
  var hasPopularity = false;
  for (final day in days) {
    for (final item in day.items) {
      if (!hasScore && item.score != null && item.score! > 0) {
        hasScore = true;
      }
      if (!hasPopularity &&
          item.popularityCount != null &&
          item.popularityCount! > 0) {
        hasPopularity = true;
      }
      if (hasScore && hasPopularity) break;
    }
    if (hasScore && hasPopularity) break;
  }
  return [
    TimelineSortMode.original,
    if (hasScore) TimelineSortMode.scoreDesc,
    if (hasPopularity) TimelineSortMode.popularityDesc,
  ];
}

/// Resolves [preferred] against [available], falling back to
/// [TimelineSortMode.original] when the active source omits that metric.
TimelineSortMode effectiveTimelineSortMode(
  TimelineSortMode preferred,
  List<TimelineSortMode> available,
) => available.contains(preferred) ? preferred : TimelineSortMode.original;

List<AnimeItem> filterAndSortTimelineItems({
  required List<AnimeItem> items,
  required List<AnimeWatchProgress> records,
  required TimelineWatchFilter filter,
  required TimelineSortMode sortMode,
}) {
  final filtered = filter == TimelineWatchFilter.all
      ? items.toList()
      : _applyFilter(items, records, filter);

  if (sortMode == TimelineSortMode.original || filtered.length <= 1) {
    return filtered;
  }

  final indexed = [
    for (var i = 0; i < filtered.length; i++) (index: i, item: filtered[i]),
  ];

  indexed.sort((a, b) {
    final cmp = switch (sortMode) {
      TimelineSortMode.scoreDesc => _compareNullableDesc(
        a.item.score != null && a.item.score! > 0 ? a.item.score : null,
        b.item.score != null && b.item.score! > 0 ? b.item.score : null,
      ),
      TimelineSortMode.popularityDesc => _compareNullableDesc(
        a.item.popularityCount != null && a.item.popularityCount! > 0
            ? a.item.popularityCount
            : null,
        b.item.popularityCount != null && b.item.popularityCount! > 0
            ? b.item.popularityCount
            : null,
      ),
      TimelineSortMode.original => 0,
    };
    if (cmp != 0) return cmp;
    return a.index.compareTo(b.index);
  });
  return [for (final entry in indexed) entry.item];
}

List<AnimeItem> _applyFilter(
  List<AnimeItem> items,
  List<AnimeWatchProgress> records,
  TimelineWatchFilter filter,
) {
  if (records.isEmpty) {
    return filter == TimelineWatchFilter.following ? const [] : items.toList();
  }
  final byKey = <String, AnimeWatchProgress>{};
  final bySeasonId = <int, List<AnimeWatchProgress>>{};
  final byTitle = <String, List<AnimeWatchProgress>>{};
  for (final record in records) {
    if (record.key.isNotEmpty) byKey[record.key] = record;
    if (record.seasonId > 0) {
      bySeasonId.putIfAbsent(record.seasonId, () => []).add(record);
    }
    final normalizedTitle = record.title.trim();
    if (normalizedTitle.isNotEmpty) {
      byTitle.putIfAbsent(normalizedTitle, () => []).add(record);
    }
  }

  List<AnimeWatchProgress> matchesFor(AnimeItem item) {
    final matched = <AnimeWatchProgress>[];
    final seen = <String>{};
    void addRecord(AnimeWatchProgress? r) {
      if (r != null && seen.add(r.key)) matched.add(r);
    }

    addRecord(byKey[item.key]);
    addRecord(byKey['catalog:${item.key}']);
    if (item.seasonId > 0) {
      addRecord(byKey['pgc:${item.seasonId}']);
      addRecord(byKey['catalog:pgc:${item.seasonId}']);
      for (final r in bySeasonId[item.seasonId] ?? const <AnimeWatchProgress>[]) {
        addRecord(r);
      }
    }
    if (item.source == AnimeCatalogSource.bangumi) {
      for (final r in byTitle[item.title.trim()] ?? const <AnimeWatchProgress>[]) {
        addRecord(r);
      }
      final original = item.originalTitle?.trim() ?? '';
      if (original.isNotEmpty) {
        for (final r in byTitle[original] ?? const <AnimeWatchProgress>[]) {
          addRecord(r);
        }
      }
    }
    return matched;
  }

  bool isFollowed(List<AnimeWatchProgress> matched) =>
      matched.any((r) => r.followed);

  bool isCompleted(AnimeItem item, List<AnimeWatchProgress> matched) {
    final total = item.episodeCount;
    for (final r in matched) {
      if (r.completed) return true;
      if (total != null && total > 0 && r.episodeNumber >= total) return true;
    }
    return false;
  }

  return [
    for (final item in items)
      if (switch (filter) {
        TimelineWatchFilter.all => true,
        TimelineWatchFilter.following => isFollowed(matchesFor(item)),
        TimelineWatchFilter.hideCompleted =>
          !isCompleted(item, matchesFor(item)),
      })
        item,
  ];
}

int _compareNullableDesc<T extends Comparable<Object>>(T? a, T? b) {
  if (a == null && b == null) return 0;
  if (a == null) return 1;
  if (b == null) return -1;
  return b.compareTo(a);
}
