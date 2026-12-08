import 'dart:ui' show Color;

import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/features/anime/danmaku/anime_danmaku_service.dart';
import 'package:bilipure/features/anime/metadata/anime_metadata_provider.dart';
import 'package:bilipure/features/anime/metadata/bili_season_service.dart';
import 'package:bilipure/models/danmaku_comment.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _StubCatalog implements AnimeMetadataProvider {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubSeasons implements BiliSeasonService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubPlayback implements BiliPlaybackService {
  final Map<int, int> countsByCid;
  int fetchCalls = 0;

  _StubPlayback(this.countsByCid);

  @override
  Future<List<DanmakuComment>> fetchDanmaku(
    int cid, {
    int aid = 0,
    String bvid = '',
    Duration duration = Duration.zero,
    CancelToken? cancelToken,
  }) async {
    fetchCalls++;
    final n = countsByCid[cid] ?? 0;
    return List.generate(
      n,
      (i) => DanmakuComment(
        time: Duration(milliseconds: i * 10),
        mode: DanmakuCommentMode.scroll,
        fontSize: 25,
        color: const Color(0xFFFFFFFF),
        text: 'c$cid-$i',
        uidHash: '1',
      ),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

AnimeDanmakuQuery _query(int cid) => AnimeDanmakuQuery(
  title: 'TestAnime',
  episodeTitle: 'EP$cid',
  episodeIndex: cid,
  routeEpisodeCount: 12,
  officialCid: cid,
);

void main() {
  test('AnimeDanmakuService enforces total comment LRU budget while keeping hot episodes', () async {
    final playback = _StubPlayback({1: 18000, 2: 18000, 3: 40000});
    final service = AnimeDanmakuService(
      catalog: _StubCatalog(),
      seasons: _StubSeasons(),
      playback: playback,
    );

    final r1 = await service.load(_query(1));
    expect(r1?.comments.length, 18000);
    expect(service.cachedEpisodeCount, 1);
    expect(service.cachedCommentCount, 18000);

    // Loading a second 18k episode exceeds 30k total, so EP1 is evicted.
    final r2 = await service.load(_query(2));
    expect(r2?.comments.length, 18000);
    expect(service.cachedEpisodeCount, 1);
    expect(service.cachedCommentCount, 18000);

    // Reloading a small episode that fits keeps both in cache and refreshes LRU.
    final smallPlayback = _StubPlayback({10: 5000, 11: 5000, 12: 22000});
    final smallService = AnimeDanmakuService(
      catalog: _StubCatalog(),
      seasons: _StubSeasons(),
      playback: smallPlayback,
    );
    await smallService.load(_query(10));
    await smallService.load(_query(11));
    expect(smallService.cachedEpisodeCount, 2);
    expect(smallService.cachedCommentCount, 10000);
    // Touch EP10 so EP11 becomes oldest.
    await smallService.load(_query(10));
    expect(smallPlayback.fetchCalls, 2);
    // Adding 22k (10k + 22k > 30k) evicts EP11, keeps EP10 + EP12 = 27k.
    await smallService.load(_query(12));
    expect(smallService.cachedEpisodeCount, 2);
    expect(smallService.cachedCommentCount, 27000);
    // Hit on EP10 needs no refetch.
    await smallService.load(_query(10));
    expect(smallPlayback.fetchCalls, 3);

    // Single dense >30k episode still caches itself (1 episode) after evicting prior entries.
    final r3 = await service.load(_query(3));
    expect(r3?.comments.length, 40000);
    expect(service.cachedEpisodeCount, 1);
    expect(service.cachedCommentCount, 40000);

    service.clearCache();
    expect(service.cachedEpisodeCount, 0);
    expect(service.cachedCommentCount, 0);
  });
}
