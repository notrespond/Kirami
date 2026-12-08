import 'package:bilipure/features/anime/danmaku/anime_danmaku_service.dart';
import 'package:bilipure/features/anime/metadata/bili_season_service.dart';
import 'package:bilipure/features/anime/models/anime_item.dart';
import 'package:flutter_test/flutter_test.dart';

AnimeItem _item(String title, {int seasonId = 1}) => AnimeItem(
  key: 'pgc:$seasonId',
  title: title,
  coverUrl: '',
  seasonId: seasonId,
);

BiliSeasonEpisode _episode(int index, String title, {String show = ''}) =>
    BiliSeasonEpisode(
      index: index,
      cid: 1000 + index,
      title: title,
      showTitle: show,
    );

void main() {
  group('normalizeAnimeTitle', () {
    test('strips tags, width, case, punctuation and spaces', () {
      expect(
        normalizeAnimeTitle('<em>葬送的</em>芙莉莲　ＳＥＡＳＯＮ 2'),
        '葬送的芙莉莲season2',
      );
      expect(
        normalizeAnimeTitle('孤独摇滚！'),
        normalizeAnimeTitle('孤独摇滚'),
      );
    });
  });

  group('extractEpisodeNumber', () {
    test('reads common episode formats', () {
      expect(extractEpisodeNumber('第1035话'), 1035);
      expect(extractEpisodeNumber('第01集'), 1);
      expect(extractEpisodeNumber('EP12'), 12);
      expect(extractEpisodeNumber('E.7'), 7);
      expect(extractEpisodeNumber('12'), 12);
      expect(extractEpisodeNumber('12集'), 12);
    });

    test('ignores non-episode titles', () {
      expect(extractEpisodeNumber('正片'), isNull);
      expect(extractEpisodeNumber('PV1'), isNull);
      expect(extractEpisodeNumber('第1话 预告'), isNull);
      expect(extractEpisodeNumber('The 1080P'), isNull);
    });
  });

  group('bestTitleMatch', () {
    test('prefers an exact normalized match', () {
      final items = [
        _item('葬送的芙莉莲', seasonId: 11),
        _item('葬送的芙莉莲 第二季', seasonId: 22),
      ];
      expect(bestTitleMatch(items, '葬送的芙莉莲')?.seasonId, 11);
      expect(bestTitleMatch(items, '葬送的芙莉莲 第二季')?.seasonId, 22);
    });

    test('never matches a different season', () {
      final items = [_item('孤独摇滚 第二季', seasonId: 2)];
      expect(bestTitleMatch(items, '孤独摇滚'), isNull);
    });

    test('never matches a different special kind', () {
      final items = [_item('某番 剧场版', seasonId: 9)];
      expect(bestTitleMatch(items, '某番'), isNull);
    });

    test('accepts a high-similarity containment match', () {
      final items = [_item('葬送的芙莉莲 第一季', seasonId: 3)];
      expect(bestTitleMatch(items, '葬送的芙莉莲')?.seasonId, 3);
    });

    test('rejects weak partial matches', () {
      final items = [_item('完全不一样的番剧名字', seasonId: 4)];
      expect(bestTitleMatch(items, '番剧'), isNull);
    });
  });

  group('matchBiliEpisodeIndex', () {
    test('matches a numeric episode number', () {
      final episodes = [
        _episode(0, '1034'),
        _episode(1, '1035', show: '第1035话 新的冒险'),
        _episode(2, '1036'),
      ];
      expect(
        matchBiliEpisodeIndex(
          episodes: episodes,
          episodeTitle: '第1035话',
          externalIndex: 4,
          externalCount: 9,
        ),
        1,
      );
    });

    test('falls back to the index only when counts are equal', () {
      final episodes = [_episode(0, '甲'), _episode(1, '乙')];
      expect(
        matchBiliEpisodeIndex(
          episodes: episodes,
          episodeTitle: '正片',
          externalIndex: 1,
          externalCount: 2,
        ),
        1,
      );
      expect(
        matchBiliEpisodeIndex(
          episodes: episodes,
          episodeTitle: '正片',
          externalIndex: 1,
          externalCount: 1180,
        ),
        isNull,
      );
    });

    test('returns null when nothing matches confidently', () {
      final episodes = [_episode(0, '1'), _episode(1, '2')];
      expect(
        matchBiliEpisodeIndex(
          episodes: episodes,
          episodeTitle: '第99话',
          externalIndex: 98,
          externalCount: 100,
        ),
        isNull,
      );
    });
  });

  test('parses DanDanPlay comments and drops unsupported modes', () {
    final comments = parseDandanplayComments({
      'comments': [
        {'cid': 3, 'p': '12.5,1,16777215,abc', 'm': '第二条'},
        {'cid': 1, 'p': '1.0,5,255,def', 'm': '顶部'},
        {'cid': 2, 'p': '3.0,4,65280,ghi', 'm': '底部'},
        {'cid': 4, 'p': '4.0,7,0,jkl', 'm': '高级弹幕'},
        {'cid': 5, 'p': 'bad', 'm': '坏数据'},
        {'cid': 6, 'p': '5.0,1,0,zzz', 'm': '   '},
      ],
    });
    expect(comments.map((comment) => comment.text), ['顶部', '底部', '第二条']);
    expect(comments.last.time, const Duration(milliseconds: 12500));
  });
}
