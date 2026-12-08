import 'dart:io';

import 'package:bilipure/core/content/watch_keys.dart';
import 'package:bilipure/core/storage/watched_episodes_store.dart';
import 'package:bilipure/features/anime/models/anime_watch_keys.dart';
import 'package:bilipure/providers/watched_episodes_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('episode keys are stable and scoped', () {
    expect(pgcEpisodeWatchKey(1, 8), 'pgc:1:8');
    expect(ugcMediaWatchKey('BV1'), 'ugc:BV1');
    expect(ugcPageWatchKey('BV1', 42), 'ugc:BV1:42');
    final anime = animeEpisodeWatchKey(
      sourceId: 'source-a',
      bangumiId: 'vod-1',
      routeIndex: 0,
      episodeUrl: 'https://cdn.example.com/ep1.m3u8',
      episodeIndex: 0,
      episodeTitle: '第一集',
    );
    expect(anime, startsWith('anime:source-a:vod-1:'));
    expect(anime, isNot(contains('cdn.example.com'))); // hashed episode URL
  });

  test('watched keys persist per media and reload', () async {
    final temp = await Directory.systemTemp.createTemp('kirami-watched-');
    addTearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });
    final store = WatchedEpisodesStore(directory: temp);
    final container = ProviderContainer(
      overrides: [watchedEpisodesStoreProvider.overrideWithValue(store)],
    );
    addTearDown(() async {
      container.dispose();
      await store.flush();
    });
    await container.read(watchedEpisodesProvider.future);
    final controller = container.read(watchedEpisodesProvider.notifier);
    controller.markWatched('pgc:1', 'pgc:1:8');
    await controller.flush();

    final state = container.read(watchedEpisodesProvider).asData!.value;
    expect(state['pgc:1'], contains('pgc:1:8'));
    expect(state['pgc:1'], isNot(contains('pgc:1:7')));

    final reloaded = await WatchedEpisodesStore(directory: temp).load();
    expect(reloaded['pgc:1'], contains('pgc:1:8'));
    expect(reloaded['pgc:1'], isNot(contains('pgc:1:7')));
  });
}
