import 'package:bilipure/features/anime/engine/anime_http_client.dart';
import 'package:bilipure/features/anime/engine/anime_source_parser.dart';
import 'package:bilipure/features/anime/metadata/anime_direct_detail_builder.dart';
import 'package:bilipure/features/anime/metadata/bangumi_detail_parser.dart';
import 'package:bilipure/features/anime/metadata/bili_detail_parser.dart';
import 'package:bilipure/features/anime/models/anime_item.dart';
import 'package:bilipure/features/anime/models/anime_source.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Bili PGC detail', () {
    test('tolerates empty actors and null rating', () {
      final detail = parseBiliDetail(
        const AnimeItem(
          key: 'pgc:324706',
          title: '好奇心俱乐部',
          coverUrl: '',
          seasonId: 324706,
        ),
        {
          'season_id': 324706,
          'season_title': '好奇心俱乐部',
          'title': '好奇心俱乐部',
          'jp_title': 'Question Club',
          'cover': '//i0.hdslb.com/cover.jpg',
          'evaluate': '<p>第一行<br>第二行</p>',
          'styles': ['少儿', '科普'],
          'publish': {'is_finish': 0, 'pub_time_show': '2026-11-22'},
          'new_ep': {'desc': '第23话'},
          'areas': ['日本'],
          'rating': null,
          'actors': '',
          'staff': '导演：张三 / 李四\n音乐：王五',
          'episodes': [{}, {}],
          'seasons': [
            {'season_id': 324706, 'season_title': '当前'},
            {
              'season_id': 324707,
              'season_title': '第二季',
              'cover': '//i0.hdslb.com/season2.jpg',
            },
          ],
        },
      );
      expect(detail.title, '好奇心俱乐部');
      expect(detail.originalTitle, 'Question Club');
      expect(detail.score, isNull);
      expect(detail.characters, isEmpty);
      expect(detail.summary, '第一行\n第二行');
      expect(detail.statusText, '连载中 · 第23话');
      expect(detail.area, '日本');
      expect(detail.tags, ['少儿', '科普']);
      expect(detail.staffGroups.first.role, '导演');
      expect(detail.staffGroups.first.names, ['张三', '李四']);
      expect(detail.relations, hasLength(1));
      expect(detail.relations.single.item.seasonId, 324707);
      expect(detail.coverUrl, 'https://i0.hdslb.com/cover.jpg');
    });

    test('does not repeat the generic ongoing status', () {
      final detail = parseBiliDetail(
        const AnimeItem(key: 'pgc:2', title: '连载番', coverUrl: '', seasonId: 2),
        {
          'season_title': '连载番',
          'publish': {'is_finish': 0},
          'new_ep': {'desc': '连载中'},
        },
      );
      expect(detail.statusText, '连载中');
    });

    test('parses actors and rating when present', () {
      final detail = parseBiliDetail(
        const AnimeItem(key: 'pgc:1', title: '测试番', coverUrl: '', seasonId: 1),
        {
          'season_title': '测试番',
          'rating': {'score': 8.6, 'count': 1234},
          'actors': '角色A：声优A\n角色B: 声优B',
          'episodes': [{}, {}, {}, {}],
          'publish': {'is_finish': 1},
        },
      );
      expect(detail.score, 8.6);
      expect(detail.ratingCount, 1234);
      expect(detail.characters, hasLength(2));
      expect(detail.characters.first.name, '角色A');
      expect(detail.characters.first.cvName, '声优A');
      expect(detail.statusText, '全4话 已完结');
    });
  });

  group('Bangumi detail', () {
    final item = const AnimeItem(
      key: 'bangumi:400602',
      title: '葬送的芙莉莲',
      coverUrl: '',
      source: AnimeCatalogSource.bangumi,
      detailUrl: 'https://bgm.tv/subject/400602',
    );

    test('maps subject, characters, staff and relations', () {
      final detail = parseBangumiDetail(
        item: item,
        subject: {
          'id': 400602,
          'name': '葬送のフリーレン',
          'name_cn': '葬送的芙莉莲',
          'summary': '<p>简介第一段</p><p>第二段</p>',
          'date': '2023-09-29',
          'eps': 28,
          'total_episodes': 28,
          'platform': 'TV',
          'images': {'large': 'https://lain.bgm.tv/pic/cover/l/x.jpg'},
          'rating': {
            'score': 8.5,
            'total': 36996,
            'rank': 43,
            'count': {'1': 1, '8': 8, '9': 9, '10': 10},
          },
          'tags': [
            {'name': '奇幻', 'count': 100},
            {'name': '旅行', 'count': 50},
          ],
        },
        characters: [
          {
            'name': '芙莉莲',
            'relation': '配角',
            'images': {'medium': 'https://lain.bgm.tv/pic/crt/m/f.jpg'},
            'actors': [
              {'name': '种崎敦美'},
            ],
          },
          {'name': '辛美尔', 'relation': '主角', 'images': {}, 'actors': []},
        ],
        persons: [
          {'name': '导演A', 'relation': '导演'},
          {'name': '音乐A', 'relation': '音乐'},
          {'name': '脚本A', 'relation': '脚本'},
        ],
        relations: [
          {
            'id': 1,
            'type': 1,
            'name': '原作漫画',
            'name_cn': '原作漫画',
            'relation': '原作',
            'images': {},
          },
          {
            'id': 2,
            'type': 2,
            'name': '续作',
            'name_cn': '续作',
            'relation': '续集',
            'images': {'common': 'https://lain.bgm.tv/pic/cover/c/x.jpg'},
          },
          {
            // Some deployments return a single `image` string instead of the
            // `images` object.
            'id': 3,
            'type': 2,
            'name': '续作 2',
            'name_cn': '续作 2',
            'relation': '续集',
            'image': 'https://lain.bgm.tv/pic/cover/l/y.jpg',
          },
        ],
        rewriteImage: (url) =>
            url.replaceFirst('https://lain.bgm.tv', 'https://img.example'),
      );
      expect(detail.id, 'bangumi:400602');
      expect(detail.title, '葬送的芙莉莲');
      expect(detail.originalTitle, '葬送のフリーレン');
      expect(detail.summary, '简介第一段 第二段');
      expect(detail.score, 8.5);
      expect(detail.ratingCount, 36996);
      expect(detail.rank, 43);
      expect(detail.scoreBuckets, {1: 1, 8: 8, 9: 9, 10: 10});
      expect(detail.tags, ['奇幻', '旅行']);
      expect(detail.statusText, '全28话');
      expect(detail.coverUrl, 'https://img.example/pic/cover/l/x.jpg');
      expect(detail.characters.first.name, '辛美尔');
      expect(detail.characters.last.cvName, '种崎敦美');
      expect(
        detail.characters.last.avatarUrl,
        'https://img.example/pic/crt/m/f.jpg',
      );
      expect(detail.staffGroups.first.role, '导演');
      expect(detail.staffGroups.map((group) => group.role), ['导演', '脚本', '音乐']);
      expect(detail.relations, hasLength(3));
      expect(detail.relations.first.playable, isTrue);
      expect(detail.relations.last.playable, isFalse);
      expect(
        detail.relations.first.item.coverUrl,
        'https://img.example/pic/cover/c/x.jpg',
      );
      expect(
        detail.relations
            .firstWhere((relation) => relation.item.key == 'bangumi:3')
            .item
            .coverUrl,
        'https://img.example/pic/cover/l/y.jpg',
      );
    });
  });

  group('Direct source detail', () {
    test('builds sections from MacCMS hit metadata', () async {
      final source = const AnimeSource(
        id: 'direct-a',
        name: '源A',
        type: AnimeSourceType.maccmsJson,
        apiUrl: 'https://a.example/api.php/provide/vod/',
      );
      final hit = const AnimeSearchHit(
        sourceId: 'direct-a',
        sourceName: '源A',
        title: '直搜番',
        detailUrl: 'https://a.example/detail/unique-1',
        coverUrl: 'https://a.example/cover.jpg',
        latestEpisode: '更新至第3话',
        summary: '一段简介',
        score: 7.5,
        tags: ['热血', '冒险'],
        actors: '角色A,角色B',
        director: '导演A',
        year: '2024',
      );
      final builder = AnimeDirectDetailBuilder(
        AnimeSourceParser(AnimeHttpClient()),
      );
      final detail = await builder.build(hit: hit, source: source);
      expect(detail.title, '直搜番');
      expect(detail.summary, '一段简介');
      expect(detail.score, 7.5);
      expect(detail.tags, ['热血', '冒险']);
      expect(detail.airDate, '2024');
      expect(detail.statusText, '更新至第3话');
      expect(detail.characters.map((item) => item.name), ['角色A', '角色B']);
      expect(detail.staffGroups.single.role, '导演');
      expect(detail.staffGroups.single.names, ['导演A']);
      expect(detail.metadataSource, 'direct_source');
    });
  });
}
