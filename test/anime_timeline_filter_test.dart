import 'package:bilipure/features/anime/models/anime_item.dart';
import 'package:bilipure/features/anime/models/anime_watch_progress.dart';
import 'package:bilipure/features/anime/state/anime_timeline_filter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('availableTimelineSortModes & fallback', () {
    test('exposes only original when no item has real score or popularity', () {
      const days = [
        AnimeTimelineDay(
          weekday: 1,
          items: [
            AnimeItem(key: 'pgc:1', title: 'A', coverUrl: '', seasonId: 1),
            AnimeItem(
              key: 'pgc:2',
              title: 'B',
              coverUrl: '',
              seasonId: 2,
              score: 0,
              popularityCount: 0,
            ),
          ],
        ),
      ];
      final available = availableTimelineSortModes(days);
      expect(available, [TimelineSortMode.original]);
      expect(
        effectiveTimelineSortMode(TimelineSortMode.scoreDesc, available),
        TimelineSortMode.original,
      );
      expect(
        effectiveTimelineSortMode(TimelineSortMode.popularityDesc, available),
        TimelineSortMode.original,
      );
    });

    test('exposes scoreDesc and popularityDesc when real values exist', () {
      const days = [
        AnimeTimelineDay(
          weekday: 5,
          items: [
            AnimeItem(
              key: 'bangumi:1',
              title: 'Frieren',
              coverUrl: '',
              score: 9.2,
              popularityCount: 12000,
              source: AnimeCatalogSource.bangumi,
            ),
          ],
        ),
      ];
      final available = availableTimelineSortModes(days);
      expect(available, [
        TimelineSortMode.original,
        TimelineSortMode.scoreDesc,
        TimelineSortMode.popularityDesc,
      ]);
      expect(
        effectiveTimelineSortMode(TimelineSortMode.scoreDesc, available),
        TimelineSortMode.scoreDesc,
      );
    });
  });

  group('filterAndSortTimelineItems', () {
    final now = DateTime(2026, 12, 3);
    const items = [
      AnimeItem(
        key: 'pgc:101',
        title: '未评分在追番',
        coverUrl: '',
        seasonId: 101,
        episodeCount: 12,
      ),
      AnimeItem(
        key: 'bangumi:202',
        title: '高分已看完',
        coverUrl: '',
        score: 9.4,
        popularityCount: 8000,
        episodeCount: 24,
        source: AnimeCatalogSource.bangumi,
      ),
      AnimeItem(
        key: 'bangumi:203',
        title: '中等热度在追番',
        coverUrl: '',
        score: 8.1,
        popularityCount: 15000,
        episodeCount: 12,
        source: AnimeCatalogSource.bangumi,
      ),
    ];

    final records = [
      AnimeWatchProgress(
        key: 'catalog:pgc:101',
        kind: 'catalog',
        title: '未评分在追番',
        seasonId: 101,
        followed: true,
        updatedAt: now,
      ),
      AnimeWatchProgress(
        key: 'bangumi:202',
        title: '高分已看完',
        episodeNumber: 24,
        completed: false,
        updatedAt: now,
      ),
      AnimeWatchProgress(
        key: 'catalog:bangumi:203',
        kind: 'catalog',
        title: '中等热度在追番',
        followed: true,
        updatedAt: now,
      ),
    ];

    test('filters following items matching catalog:{key} records', () {
      final result = filterAndSortTimelineItems(
        items: items,
        records: records,
        filter: TimelineWatchFilter.following,
        sortMode: TimelineSortMode.original,
      );
      expect(result.map((e) => e.key), ['pgc:101', 'bangumi:203']);
    });

    test('hides items completed by flag or episodeNumber >= episodeCount', () {
      final result = filterAndSortTimelineItems(
        items: items,
        records: records,
        filter: TimelineWatchFilter.hideCompleted,
        sortMode: TimelineSortMode.original,
      );
      expect(result.map((e) => e.key), ['pgc:101', 'bangumi:203']);
    });

    test('sorts by score descending and sinks items without valid score', () {
      final result = filterAndSortTimelineItems(
        items: items,
        records: records,
        filter: TimelineWatchFilter.all,
        sortMode: TimelineSortMode.scoreDesc,
      );
      expect(result.map((e) => e.key), [
        'bangumi:202',
        'bangumi:203',
        'pgc:101',
      ]);
    });

    test(
      'sorts by popularity descending and sinks items without valid count',
      () {
        final result = filterAndSortTimelineItems(
          items: items,
          records: records,
          filter: TimelineWatchFilter.all,
          sortMode: TimelineSortMode.popularityDesc,
        );
        expect(result.map((e) => e.key), [
          'bangumi:203',
          'bangumi:202',
          'pgc:101',
        ]);
      },
    );
  });
}
