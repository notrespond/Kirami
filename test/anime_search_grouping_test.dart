import 'package:bilipure/features/anime/models/anime_item.dart';
import 'package:bilipure/features/anime/models/anime_source.dart';
import 'package:bilipure/features/anime/state/anime_search_grouping.dart';
import 'package:flutter_test/flutter_test.dart';

AnimeSource _source(String id, {int latencyMs = 0, bool maccms = true}) =>
    AnimeSource(
      id: id,
      name: '源$id',
      type: maccms ? AnimeSourceType.maccmsJson : AnimeSourceType.htmlCss,
      latencyMs: latencyMs,
      apiUrl: maccms ? 'https://$id.example/api.php/provide/vod/' : '',
      baseUrl: maccms ? '' : 'https://$id.example',
    );

AnimeSearchHit _hit(String sourceId, String title, String detailUrl) =>
    AnimeSearchHit(
      sourceId: sourceId,
      sourceName: '源$sourceId',
      title: title,
      detailUrl: detailUrl,
    );

void main() {
  test('dedupes the same source and detail URL after trimming slashes', () {
    final hits = dedupeSearchHits([
      _hit('a', '航海王', 'https://a.example/detail/1/'),
      _hit('a', '航海王', ' https://a.example/detail/1 '),
    ]);
    expect(hits, hasLength(1));
  });

  test('keeps distinct seasons that share a normalized title', () {
    final hits = dedupeSearchHits([
      _hit('a', '航海王 第一季', 'https://a.example/detail/1'),
      _hit('a', '航海王 第二季', 'https://a.example/detail/2'),
    ]);
    expect(hits, hasLength(2));
    expect(hits.map((hit) => hit.detailUrl), [
      'https://a.example/detail/1',
      'https://a.example/detail/2',
    ]);
  });

  test('ranks exact and containing titles before weak matches', () {
    final hits = rankSearchHits(
      [
        _hit('a', '完全无关的作品', 'https://a.example/1'),
        _hit('a', '葬送的芙莉莲 第二季', 'https://a.example/2'),
        _hit('a', '葬送的芙莉莲', 'https://a.example/3'),
      ],
      ['葬送的芙莉莲'],
    );
    expect(hits.map((hit) => hit.title), ['葬送的芙莉莲', '葬送的芙莉莲 第二季', '完全无关的作品']);
  });

  test('filters unrelated noise when the same batch has a strong match', () {
    final hits = filterRelevantSearchHits(
      [
        _hit('a', '完全无关的作品', 'https://a.example/1'),
        _hit('a', '葬送的芙莉莲', 'https://a.example/2'),
      ],
      ['葬送的芙莉莲'],
    );
    expect(hits.map((hit) => hit.title), ['葬送的芙莉莲']);
  });

  test(
    'keeps weak but plausible translations when nothing matches strongly',
    () {
      final hits = filterRelevantSearchHits(
        [_hit('a', '航海王', 'https://a.example/1')],
        ['海贼王'],
      );
      expect(hits, hasLength(1));
    },
  );

  test('merges near-identical titles and keeps the richer row', () {
    final hits = dedupeNearDuplicateSearchHits([
      _hit('a', '第三季 反击篇', 'https://a.example/1'),
      const AnimeSearchHit(
        sourceId: 'a',
        sourceName: '源a',
        title: '第三季反击篇',
        detailUrl: 'https://a.example/2',
        coverUrl: 'https://a.example/cover.jpg',
        latestEpisode: '更新至第08集',
      ),
      _hit('a', '另一部番', 'https://a.example/3'),
    ]);
    expect(hits, hasLength(2));
    expect(hits.first.title, '第三季反击篇');
    expect(hits.first.latestEpisode, '更新至第08集');
    expect(hits.last.title, '另一部番');
  });

  test('direct dedupe keeps the same title from different sources', () {
    final hits = dedupeNearDuplicateSearchHits([
      _hit('a', '航海王', 'https://a.example/detail/1'),
      _hit('b', '航海王', 'https://b.example/detail/1'),
    ]);
    expect(hits, hasLength(2));
  });

  test('direct dedupe collapses the same source and URL', () {
    final hits = dedupeNearDuplicateSearchHits([
      _hit('a', '番 A', 'https://a.example/detail/1/'),
      _hit('a', '番 A 别名', 'https://a.example/detail/1'),
    ]);
    expect(hits, hasLength(1));
  });

  test(
    'aggregates the same loose title across sources and borrows a cover',
    () {
      final groups = aggregateSearchHits([
        _hit('a', '第三季反击篇', 'https://a.example/1'),
        const AnimeSearchHit(
          sourceId: 'b',
          sourceName: '源b',
          title: '第三季 反击篇',
          detailUrl: 'https://b.example/2',
          coverUrl: 'https://b.example/cover.jpg',
          latestEpisode: '更新至第08集',
        ),
        _hit('a', '另一部番', 'https://a.example/3'),
      ]);
      expect(groups, hasLength(2));
      final first = groups.first;
      expect(first.title, '第三季 反击篇');
      expect(first.sourceCount, 2);
      expect(first.sourceNames, ['源a', '源b']);
      expect(first.coverUrl, 'https://b.example/cover.jpg');
      expect(first.latestEpisode, '更新至第08集');
      expect(groups.last.title, '另一部番');
      expect(groups.last.sourceCount, 1);
    },
  );

  test('aggregation keeps different seasons in separate groups', () {
    final groups = aggregateSearchHits([
      _hit('a', '测试番 第一季', 'https://a.example/1'),
      _hit('b', '测试番 第二季', 'https://b.example/2'),
    ]);
    expect(groups, hasLength(2));
    expect(groups.map((group) => group.title), ['测试番 第一季', '测试番 第二季']);
  });

  test('keeps the same title from different sources', () {
    final hits = dedupeSearchHits([
      _hit('a', '航海王', 'https://a.example/detail/1'),
      _hit('b', '航海王', 'https://b.example/detail/1'),
    ]);
    expect(hits, hasLength(2));
  });

  test('groups by enabled source order with latency and type labels', () {
    final groups = groupSearchHits(
      [_source('b', latencyMs: 185, maccms: false), _source('a', latencyMs: 0)],
      [
        _hit('a', '番 A', 'https://a.example/1'),
        _hit('a', '另一部番', 'https://a.example/2'),
        _hit('b', '番 B', 'https://b.example/1'),
        _hit('unknown', '番 C', 'https://u.example/1'),
      ],
    );
    expect(groups.map((group) => group.sourceId), ['b', 'a', 'unknown']);
    expect(groups[0].sourceName, '源b');
    expect(groups[0].latencyMs, 185);
    expect(groups[0].typeLabel, 'WEB');
    expect(groups[0].hits, hasLength(1));
    expect(groups[1].latencyMs, 0);
    expect(groups[1].typeLabel, 'API');
    expect(groups[1].hits, hasLength(2));
    expect(groups[2].sourceName, '源unknown');
    expect(groups[2].latencyMs, 0);
  });
}
