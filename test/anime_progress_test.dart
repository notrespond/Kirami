import 'dart:io';

import 'package:bilipure/features/anime/models/anime_watch_progress.dart';
import 'package:bilipure/features/anime/state/anime_progress_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('uses a PGC key for seasons and a stable rule hash otherwise', () {
    expect(animeProgressKey(seasonId: 42), 'pgc:42');
    final first = animeProgressKey(
      ruleId: 'abc',
      detailUrl: 'https://example.com/detail/1',
    );
    final second = animeProgressKey(
      ruleId: 'abc',
      detailUrl: 'https://example.com/detail/1',
    );
    expect(first, startsWith('rule:abc:'));
    expect(first, second);
    expect(
      first,
      isNot(
        animeProgressKey(
          ruleId: 'abc',
          detailUrl: 'https://example.com/detail/2',
        ),
      ),
    );
    expect(
      animeProgressKey(
        ruleId: 'abc',
        detailUrl: 'HTTPS://Example.com/a/?b=2&a=1#fragment',
      ),
      animeProgressKey(
        ruleId: 'abc',
        detailUrl: 'https://example.com/a?a=1&b=2',
      ),
    );
  });

  test('followed defaults to false and round-trips', () async {
    final legacy = AnimeWatchProgress.fromJson({
      'key': 'catalog:pgc:1',
      'title': '旧记录',
      'updatedAt': 0,
    });
    expect(legacy.followed, isFalse);

    final directory = await Directory.systemTemp.createTemp(
      'anime-progress-follow-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final store = AnimeProgressStore(directory: directory);
    await store.save([
      AnimeWatchProgress(
        key: 'catalog:pgc:1',
        title: '追番记录',
        followed: true,
        updatedAt: DateTime(2026, 11, 25),
      ),
    ]);
    final loaded = await store.load();
    expect(loaded.single.followed, isTrue);
  });

  test('store sorts by recency and survives a round trip', () async {
    final directory = await Directory.systemTemp.createTemp('anime-progress-');
    addTearDown(() => directory.delete(recursive: true));
    final store = AnimeProgressStore(directory: directory);
    final older = AnimeWatchProgress(
      key: 'pgc:1',
      title: 'Older',
      updatedAt: DateTime(2026, 1, 1),
      durationMs: 120000,
      positionMs: 30000,
    );
    final newer = AnimeWatchProgress(
      key: 'pgc:2',
      title: 'Newer',
      updatedAt: DateTime(2026, 2, 1),
    );
    await store.save([older, newer]);
    final loaded = await store.load();
    expect(loaded.map((record) => record.title), ['Newer', 'Older']);
    expect(loaded.last.progress, closeTo(0.25, 0.0001));
  });
}
