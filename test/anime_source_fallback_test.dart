import 'package:dio/dio.dart';
import 'package:bilipure/features/anime/engine/anime_source_fallback.dart';
import 'package:bilipure/features/anime/models/anime_item.dart';
import 'package:bilipure/features/anime/models/anime_source.dart';
import 'package:bilipure/features/anime/models/anime_stream_models.dart';
import 'package:flutter_test/flutter_test.dart';

AnimeSource _source(String id) => AnimeSource(
  id: id,
  name: '源$id',
  type: AnimeSourceType.maccmsJson,
  apiUrl: 'https://$id.example/api.php/provide/vod/',
);

AnimeSearchHit _hit(String sourceId, String title) => AnimeSearchHit(
  sourceId: sourceId,
  sourceName: '源$sourceId',
  title: title,
  detailUrl: 'https://$sourceId.example/detail',
);

AnimeDetail _detail(String title, List<List<String>> routes) => AnimeDetail(
  title: title,
  detailUrl: 'https://detail.example/$title',
  routes: [
    for (var route = 0; route < routes.length; route++)
      AnimeRoute(
        name: '线路${route + 1}',
        episodes: [
          for (var index = 0; index < routes[route].length; index++)
            AnimeEpisode(
              title: routes[route][index],
              url: 'https://detail.example/$title/$route/$index',
              index: index,
            ),
        ],
      ),
  ],
);

void main() {
  group('matchFallbackEpisode', () {
    test('prefers the numeric episode across routes', () {
      final detail = _detail('测试番', [
        ['第 1 话', '第 2 话'],
        ['第 1 话', '第 2 话', '第 3 话'],
      ]);
      final match = matchFallbackEpisode(
        detail,
        preferredIndex: 0,
        currentRouteEpisodeCount: 2,
        episodeTitle: '第 3 话',
      );
      expect(match?.routeIndex, 1);
      expect(match?.episodeIndex, 2);
    });

    test('does not guess when the number is missing in the candidate', () {
      final detail = _detail('测试番', [
        ['第 1 话', '第 2 话'],
      ]);
      final match = matchFallbackEpisode(
        detail,
        preferredIndex: 1,
        currentRouteEpisodeCount: 2,
        episodeTitle: '第 9 话',
      );
      expect(match, isNull);
    });

    test('uses position only when the route counts match exactly', () {
      final detail = _detail('测试番', [
        ['第 1 话', '第 2 话', '第 3 话'],
        ['第 1 话', '第 2 话'],
      ]);
      final match = matchFallbackEpisode(
        detail,
        preferredIndex: 1,
        currentRouteEpisodeCount: 2,
        episodeTitle: '第二集',
      );
      expect(match?.routeIndex, 1);
      expect(match?.episodeIndex, 1);
    });

    test('refuses positional matching when no route has the same count', () {
      final detail = _detail('测试番', [
        ['第 1 话', '第 2 话', '第 3 话'],
      ]);
      final match = matchFallbackEpisode(
        detail,
        preferredIndex: 1,
        currentRouteEpisodeCount: 2,
        episodeTitle: '',
      );
      expect(match, isNull);
    });
  });

  group('AnimeSourceFallback', () {
    test(
      'skips excluded sources and returns the first matching candidate',
      () async {
        final searched = <String>[];
        final fallback = AnimeSourceFallback(
          search: (source, keyword, {CancelToken? cancelToken}) async {
            searched.add(source.id);
            return [_hit(source.id, '测试番')];
          },
          detail: (source, hit, {CancelToken? cancelToken}) async =>
              _detail('测试番', [
                ['第 1 话', '第 2 话'],
              ]),
        );
        final result = await fallback.findCandidate(
          sources: [_source('a'), _source('b')],
          excludedSourceIds: {'a'},
          title: '测试番',
          preferredEpisodeIndex: 1,
          currentRouteEpisodeCount: 2,
          episodeTitle: '第 2 话',
        );
        expect(result.candidate?.source.id, 'b');
        expect(result.candidate?.episodeIndex, 1);
        expect(result.attemptedSourceIds, {'b'});
        expect(searched, ['b']);
      },
    );

    test('rejects unrelated hits without loading their detail', () async {
      var detailCalls = 0;
      final fallback = AnimeSourceFallback(
        search: (source, keyword, {CancelToken? cancelToken}) async => [
          _hit(source.id, '完全无关的番'),
        ],
        detail: (source, hit, {CancelToken? cancelToken}) async {
          detailCalls++;
          return _detail('无关', [
            ['第 1 话'],
          ]);
        },
      );
      final result = await fallback.findCandidate(
        sources: [_source('a')],
        excludedSourceIds: const {},
        title: '测试番',
        preferredEpisodeIndex: 0,
        currentRouteEpisodeCount: 1,
        episodeTitle: '第 1 话',
      );
      expect(result.candidate, isNull);
      expect(result.attemptedSourceIds, {'a'});
      expect(detailCalls, 0);
      expect(result.errors.single, contains('没有匹配条目'));
    });

    test(
      'retries with the cleaned title when the raw search is empty',
      () async {
        final keywords = <String>[];
        final fallback = AnimeSourceFallback(
          search: (source, keyword, {CancelToken? cancelToken}) async {
            keywords.add(keyword);
            return keyword == '测试番' ? [_hit(source.id, '测试番')] : [];
          },
          detail: (source, hit, {CancelToken? cancelToken}) async =>
              _detail('测试番', [
                ['第 1 话'],
              ]),
        );
        final result = await fallback.findCandidate(
          sources: [_source('a')],
          excludedSourceIds: const {},
          title: '测试番（港澳台）',
          preferredEpisodeIndex: 0,
          currentRouteEpisodeCount: 1,
          episodeTitle: '第 1 话',
        );
        expect(keywords, ['测试番（港澳台）', '测试番']);
        expect(result.candidate?.source.id, 'a');
      },
    );

    test('continues after search and detail failures', () async {
      final fallback = AnimeSourceFallback(
        search: (source, keyword, {CancelToken? cancelToken}) async {
          if (source.id == 'a') throw StateError('search down');
          return [_hit(source.id, '测试番')];
        },
        detail: (source, hit, {CancelToken? cancelToken}) async {
          if (source.id == 'b') throw StateError('detail down');
          return _detail('测试番', [
            ['第 1 话'],
          ]);
        },
      );
      final result = await fallback.findCandidate(
        sources: [_source('a'), _source('b'), _source('c')],
        excludedSourceIds: const {},
        title: '测试番',
        preferredEpisodeIndex: 0,
        currentRouteEpisodeCount: 1,
        episodeTitle: '第 1 话',
      );
      expect(result.candidate?.source.id, 'c');
      expect(result.attemptedSourceIds, {'a', 'b', 'c'});
      expect(result.errors, hasLength(2));
    });

    test('does not start when the deadline is already exhausted', () async {
      var searched = 0;
      final fallback = AnimeSourceFallback(
        search: (source, keyword, {CancelToken? cancelToken}) async {
          searched++;
          return [_hit(source.id, '测试番')];
        },
        detail: (source, hit, {CancelToken? cancelToken}) async =>
            _detail('测试番', [
              ['第 1 话'],
            ]),
      );
      final result = await fallback.findCandidate(
        sources: [_source('a')],
        excludedSourceIds: const {},
        title: '测试番',
        preferredEpisodeIndex: 0,
        currentRouteEpisodeCount: 1,
        deadline: Duration.zero,
      );
      expect(result.candidate, isNull);
      expect(result.attemptedSourceIds, isEmpty);
      expect(searched, 0);
    });

    test('respects the per-click source limit', () async {
      final searched = <String>[];
      final fallback = AnimeSourceFallback(
        search: (source, keyword, {CancelToken? cancelToken}) async {
          searched.add(source.id);
          return [_hit(source.id, '无关')];
        },
        detail: (source, hit, {CancelToken? cancelToken}) async =>
            _detail('无关', [
              ['第 1 话'],
            ]),
      );
      final result = await fallback.findCandidate(
        sources: [_source('a'), _source('b')],
        excludedSourceIds: const {},
        title: '测试番',
        preferredEpisodeIndex: 0,
        currentRouteEpisodeCount: 1,
        maxSources: 1,
      );
      expect(result.candidate, isNull);
      expect(searched, ['a']);
      expect(result.attemptedSourceIds, {'a'});
    });
    test('stops searching when the page cancel token fires', () async {
      final token = CancelToken();
      final searched = <String>[];
      var detailCalls = 0;
      final fallback = AnimeSourceFallback(
        search: (source, keyword, {CancelToken? cancelToken}) async {
          searched.add(source.id);
          expect(cancelToken, same(token));
          token.cancel('player_exit');
          return [_hit(source.id, '测试番')];
        },
        detail: (source, hit, {CancelToken? cancelToken}) async {
          detailCalls++;
          return _detail('测试番', [
            ['第 1 话'],
          ]);
        },
      );
      final result = await fallback.findCandidate(
        sources: [_source('a'), _source('b')],
        excludedSourceIds: const {},
        title: '测试番',
        preferredEpisodeIndex: 0,
        currentRouteEpisodeCount: 1,
        cancelToken: token,
      );
      expect(result.candidate, isNull);
      expect(searched, ['a']);
      expect(detailCalls, 0);
    });

    test('a pre-cancelled token skips source checks entirely', () async {
      final token = CancelToken()..cancel('player_exit');
      var searched = 0;
      final fallback = AnimeSourceFallback(
        search: (source, keyword, {CancelToken? cancelToken}) async {
          searched++;
          return [_hit(source.id, '测试番')];
        },
        detail: (source, hit, {CancelToken? cancelToken}) async =>
            _detail('测试番', [
              ['第 1 话'],
            ]),
      );
      final result = await fallback.findCandidateForSource(
        source: _source('a'),
        title: '测试番',
        preferredEpisodeIndex: 0,
        currentRouteEpisodeCount: 1,
        cancelToken: token,
      );
      expect(result.candidate, isNull);
      expect(searched, 0);
    });

    test('probes sources concurrently in batches while keeping priority order', () async {
      var active = 0;
      var maxActive = 0;
      final fallback = AnimeSourceFallback(
        search: (source, keyword, {CancelToken? cancelToken}) async {
          active++;
          if (active > maxActive) maxActive = active;
          await Future<void>.delayed(
            Duration(milliseconds: source.id == 'a' ? 60 : 15),
          );
          active--;
          return [_hit(source.id, '测试番')];
        },
        detail: (source, hit, {CancelToken? cancelToken}) async =>
            _detail('测试番', [
              ['第 1 话'],
            ]),
      );
      final result = await fallback.findCandidate(
        sources: [_source('a'), _source('b'), _source('c')],
        excludedSourceIds: const {},
        title: '测试番',
        preferredEpisodeIndex: 0,
        currentRouteEpisodeCount: 1,
        episodeTitle: '第 1 话',
      );
      expect(maxActive, 3);
      expect(result.candidate?.source.id, 'a');
    });
  });
}
