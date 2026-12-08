import 'dart:convert';
import 'dart:typed_data';

import 'package:bilipure/core/content/bili_search_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/models/search_items.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _TextJsonAdapter implements HttpClientAdapter {
  _TextJsonAdapter(this.responses);

  final Map<String, String> responses;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final body =
        responses[options.uri.path] ??
        responses[options.uri.toString()] ??
        '{}';
    return ResponseBody.fromString(
      body,
      200,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

typedef _GetHandler = Map<String, dynamic> Function(
  String path,
  Map<String, Object?> parameters,
);

class _StubClient extends BiliDioClient {
  _StubClient(this.handler) : super(cookies: CookieService(CookieJar()));

  final _GetHandler handler;
  final calls =
      <
        ({
          String path,
          Map<String, Object?> parameters,
          Map<String, String>? headers,
          bool wbi,
        })
      >[];

  @override
  Future<Map<String, dynamic>> getData(
    String path, {
    Map<String, Object?> parameters = const {},
    bool wbi = false,
    Map<String, String>? headers,
    CancelToken? cancelToken,
  }) async {
    calls.add((path: path, parameters: parameters, headers: headers, wbi: wbi));
    return handler(path, parameters);
  }
}

const _videoJson = {
  'bvid': 'BV1xx411c7mD',
  'title': '测试<em class="keyword">动画</em>视频',
  'author': 'UP',
  'mid': 42,
  'pic': '//i0.hdslb.com/cover.jpg',
  'duration': '12:34',
  'play': 1000,
  'video_review': 20,
};

const _userJson = {
  'mid': 10001,
  'uname': '测试<em class="keyword">UP</em>主',
  'upic': '//i0.hdslb.com/face.jpg',
  'level': 6,
  'fans': 1234,
  'videos': 56,
  'usign': '签名',
  'is_senior_member': 1,
  'official_verify': {'type': 1},
  'res': [
    {
      'bvid': 'BV1xx411c7mE',
      'title': '最近视频',
      'pic': '//i0.hdslb.com/recent.jpg',
      'duration': '1:02',
    },
  ],
};

Map<String, dynamic> _bangumiJson(int seasonId, String title) => {
  'season_id': seasonId,
  'media_id': seasonId * 10,
  'title': '<em class="keyword">$title</em>',
  'cover': '//i0.hdslb.com/bangumi.jpg',
  'index_show': '全 12 话',
  'media_score': {'score': 9.1},
  'season_type_name': '番剧',
  'areas': ['日本'],
  'styles': ['动画', '奇幻'],
  'desc': '简介',
  'pubtime': 123,
  'eps': [
    {
      'id': 1,
      'title': '第 1 话',
      'url': 'https://www.bilibili.com/bangumi/play/ep1',
    },
  ],
};

const _liveJson = {
  'roomid': 8888,
  'title': '测试<em class="keyword">直播</em>',
  'cover': '//i0.hdslb.com/live.jpg',
  'uname': '主播',
  'uface': '//i0.hdslb.com/anchor.jpg',
  'online': 99,
  'area_name': '虚拟主播',
};

void main() {
  test('all search maps every group, focus and pagination', () async {
    final client = _StubClient(
      (path, parameters) => {
        'result': [
          {
            'result_type': 'video',
            'data': [_videoJson],
          },
          {
            'result_type': 'bili_user',
            'data': [_userJson],
          },
          {
            'result_type': 'media_bangumi',
            'data': [_bangumiJson(1, '番剧甲')],
          },
          {
            'result_type': 'media_ft',
            'data': [_bangumiJson(2, '影视乙')],
          },
          {
            'result_type': 'live_room',
            'data': [_liveJson],
          },
        ],
        'numPages': 3,
      },
    );
    final page = await BiliSearchService(client)
        .fetch(const SearchRequest(keyword: '动画', tab: SearchTab.all), 1);
    expect(page.videos.single.bvid, 'BV1xx411c7mD');
    expect(page.videos.single.title, '测试动画视频');
    expect(page.users.single.mid, 10001);
    expect(page.users.single.recentVideos.single.bvid, 'BV1xx411c7mE');
    expect(page.bangumi.map((item) => item.seasonId), [1, 2]);
    expect(page.films.map((item) => item.seasonId), [2]);
    expect(page.bangumi.first.score, 9.1);
    expect(page.bangumi.first.episodes.single.id, 1);
    expect(page.live.single.roomId, 8888);
    expect(page.focus?.user?.mid, 10001);
    expect(page.focus?.bangumi?.seasonId, 1);
    expect(page.hasMore, isTrue);
    expect(client.calls.single.path, '/x/web-interface/wbi/search/all/v2');
    expect(client.calls.single.wbi, isTrue);
    expect(
      client.calls.single.headers?['Referer'],
      'https://search.bilibili.com/',
    );
    expect(client.calls.single.parameters['keyword'], '动画');
  });

  test('video search forwards filters with WBI headers', () async {
    final client = _StubClient(
      (path, parameters) => {
        'result': [_videoJson],
        'numPages': 2,
      },
    );
    final page = await BiliSearchService(client).fetch(
      const SearchRequest(
        keyword: '动画',
        tab: SearchTab.video,
        filters: SearchFilters(
          order: SearchOrder.views,
          duration: SearchDuration.from10To30,
          tid: 1,
        ),
      ),
      2,
    );
    expect(page.videos.single.bvid, 'BV1xx411c7mD');
    final call = client.calls.single;
    expect(call.path, '/x/web-interface/wbi/search/type');
    expect(call.parameters['search_type'], 'video');
    expect(call.parameters['order'], 'click');
    expect(call.parameters['duration'], 2);
    expect(call.parameters['tids'], 1);
    expect(call.parameters['page'], 2);
    expect(call.headers?['Origin'], 'https://search.bilibili.com');
  });

  test('bangumi search merges and dedupes media types', () async {
    final client = _StubClient((path, parameters) {
      final type = parameters['search_type'];
      if (type == 'media_bangumi') {
        return {
          'result': [_bangumiJson(1, '番剧甲'), _bangumiJson(2, '番剧乙')],
        };
      }
      return {
        'result': [_bangumiJson(2, '番剧乙'), _bangumiJson(3, '影视丙')],
      };
    });
    final page = await BiliSearchService(client)
        .fetch(const SearchRequest(keyword: '番', tab: SearchTab.bangumi), 1);
    expect(page.bangumi.map((item) => item.seasonId), [1, 2, 3]);
    expect(page.films.map((item) => item.seasonId), [2, 3]);
    expect(page.hasMore, isFalse);
    expect(client.calls.map((call) => call.parameters['search_type']), [
      'media_bangumi',
      'media_ft',
    ]);
  });

  test('media_ft keeps empty-eps films with a season id or play URL', () async {
    final client = _StubClient((path, parameters) {
      expect(parameters['search_type'], 'media_ft');
      return {
        'result': [
          {'title': '<em>无单集电影</em>', 'season_id': 10, 'eps': null},
          {
            'title': 'SS 影视',
            'season_id': 0,
            'url': 'https://www.bilibili.com/bangumi/play/ss123',
            'eps': [],
          },
          {
            'title': 'EP 影视',
            'season_id': 0,
            'url': 'https://www.bilibili.com/bangumi/play/ep456',
          },
          {
            'title': '没有播放目标',
            'season_id': 0,
            'url': 'https://www.bilibili.com/bangumi/media/md999',
            'eps': null,
          },
        ],
      };
    });
    final page = await BiliSearchService(client).fetchFilmTv(
      const SearchRequest(keyword: '电影', tab: SearchTab.bangumi),
      1,
    );
    expect(page.films.map((item) => item.title), ['无单集电影', 'SS 影视', 'EP 影视']);
    expect(page.films.first.episodes, isEmpty);
    expect(page.films.first.hasPlayableTarget, isTrue);
    expect(page.bangumi, hasLength(3));
  });

  test('fetchBangumiOnly does not mark results as films', () async {
    final client = _StubClient(
      (path, parameters) => {
        'result': [_bangumiJson(7, '番剧丁')],
      },
    );
    final service = BiliSearchService(client);
    final page = await service.fetchBangumiOnly(
      const SearchRequest(keyword: '番', tab: SearchTab.bangumi),
      1,
    );
    expect(page.bangumi.single.seasonId, 7);
    expect(page.films, isEmpty);
    expect(client.calls.single.parameters['search_type'], 'media_bangumi');
  });

  test('live and user search read their nested payloads', () async {
    final client = _StubClient((path, parameters) {
      if (parameters['search_type'] == 'live') {
        return {
          'result': {
            'live_room': [_liveJson],
          },
        };
      }
      return {
        'result': [_userJson],
      };
    });
    final service = BiliSearchService(client);
    final live = await service.fetch(
      const SearchRequest(keyword: '直播', tab: SearchTab.live),
      1,
    );
    expect(live.live.single.roomId, 8888);
    expect(live.live.single.ownerFace, 'https://i0.hdslb.com/anchor.jpg');
    final user = await service.fetch(
      const SearchRequest(keyword: 'UP', tab: SearchTab.user),
      1,
    );
    expect(user.users.single.name, '测试UP主');
    expect(user.users.single.nameHtml, contains('<em'));
    expect(user.users.single.isSeniorMember, isTrue);
    expect(user.users.single.verifyType, 1);
    expect(user.users.single.faceUrl, 'https://i0.hdslb.com/face.jpg');
  });

  test('live search accepts a bare result list', () async {
    final client = _StubClient(
      (path, parameters) => {
        'result': [_liveJson],
        'numPages': 2,
      },
    );
    final page = await BiliSearchService(client)
        .fetch(const SearchRequest(keyword: '直播', tab: SearchTab.live), 1);
    expect(page.live.single.roomId, 8888);
    expect(page.hasMore, isTrue);
    expect(client.calls.single.parameters['search_type'], 'live');
  });

  test('suggest and hot words decode JSON served as text/html', () async {
    final client = _StubClient(
      (path, parameters) => {
        'trending': {'list': []},
      },
    );
    client.dio.httpClientAdapter = _TextJsonAdapter({
      '/main/suggest': jsonEncode({
        'code': 0,
        'result': {
          'tag': [
            {'value': '动画', 'term': '动画'},
            {'value': '动画', 'term': '动画'},
            {'value': '动画电影', 'term': '动画电影'},
          ],
        },
      }),
      '/main/hotword': jsonEncode({
        'code': 0,
        'list': [
          {
            'keyword': '热搜',
            'show_name': '热搜',
            'heat_score': '88',
            'word_type': 8,
          },
        ],
      }),
    });
    final service = BiliSearchService(client);
    final suggestions = await service.suggest('动画');
    expect(suggestions.map((item) => item.term), ['动画', '动画电影']);
    final hot = await service.hotWords();
    expect(hot.single.keyword, '热搜');
    expect(hot.single.isNew, isTrue);
  });

  test('suggestion and hot word factories normalize payloads', () {
    final suggestion = SearchSuggestion.fromJson({
      'value': '动画',
      'name': '动画<em class="keyword">推荐</em>',
    });
    expect(suggestion.term, '动画');
    expect(suggestion.label, contains('推荐'));
    final trending = SearchHotWord.fromTrending({
      'keyword': '热搜词',
      'show_name': '热搜词',
      'heat_score': 100,
      'icon': 'hot',
    });
    expect(trending.isHot, isTrue);
    expect(trending.heatScore, 100);
    final legacy = SearchHotWord.fromHotword({
      'keyword': '旧热搜',
      'show_name': '旧热搜',
      'heat_score': '88.6',
      'word_type': 8,
    });
    expect(legacy.heatScore, 89);
    expect(legacy.isNew, isTrue);
    final fallbackUser = SearchUserItem.fromJson({
      'uid': 7,
      'name': '备用昵称',
      'official_verify': {'type': 127},
    });
    expect(fallbackUser.mid, 7);
    expect(fallbackUser.name, '备用昵称');
    expect(fallbackUser.verifyType, -1);
    expect(fallbackUser.isSeniorMember, isFalse);
  });
}
