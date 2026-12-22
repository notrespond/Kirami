import 'dart:convert';
import 'dart:typed_data';

import 'package:bilipure/core/constants/api_constants.dart';
import 'package:bilipure/core/content/profile_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _RelationAdapter implements HttpClientAdapter {
  _RelationAdapter({
    this.overrideTagPayload = false,
    this.tagPayload,
    this.followAddCode = 0,
    this.followAddMessage = 'OK',
  });

  final bool overrideTagPayload;
  final Object? tagPayload;
  final int followAddCode;
  final String followAddMessage;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    Object? data;
    switch (options.path) {
      case ApiConstants.relationFollowings:
        data = {
          'total': 544,
          'list': [
            {
              'mid': 5,
              'uname': 'UP A',
              'face': 'https://i0.hdslb.com/face-a.jpg',
              'sign': 'A 的签名',
              'attribute': 2,
              'special': 0,
              'official_verify': {'type': 0, 'desc': '个人认证'},
              'vip': {'vipStatus': 1, 'vipType': 2},
            },
          ],
        };
      case ApiConstants.relationFollowingsSearch:
        data = {
          'total': 12,
          'list': [
            {
              'mid': 9,
              'uname': 'Search UP',
              'face': 'https://i0.hdslb.com/face-search.jpg',
              'sign': '搜索签名',
              'attribute': 2,
              'special': 1,
              'tag': [123],
              'official_verify': {'type': 0, 'desc': '个人认证'},
              'vip': {'vipStatus': 1, 'vipType': 2},
            },
          ],
        };
      case ApiConstants.relationFans:
        data = {
          'total': 25,
          'list': [
            {'mid': 6, 'uname': '粉丝 A', 'face': '', 'sign': '', 'attribute': 6},
            {'mid': 7, 'uname': '粉丝 B', 'face': '', 'sign': '', 'attribute': 0},
          ],
        };
      case ApiConstants.relationTags:
        data = [
          {'tagid': -10, 'name': '特别关注', 'count': 20},
          {'tagid': 0, 'name': '默认分组', 'count': 524},
        ];
      case ApiConstants.relationTagAddUsers:
        data = null;
      case ApiConstants.relationTag:
        // The live endpoint returns the array directly, not a Map envelope.
        data = overrideTagPayload
            ? tagPayload
            : [
                {
                  'mid': 8,
                  'uname': '分组 UP',
                  'face': '',
                  'sign': '',
                  'attribute': 2,
                },
              ];
      case ApiConstants.bangumiFollow:
        data = {
          'total': 135,
          'pn': 1,
          'ps': 24,
          'list': [
            {
              'season_id': 112827,
              'season_type': 1,
              'season_type_name': '番剧',
              'title': '测试番剧',
              'subtitle': '测试别名',
              'cover': '//i0.hdslb.com/cover.jpg',
              'follow_status': 2,
              'progress': '看到第5话 0:11',
              'total_count': 13,
              'is_finish': 0,
              'new_ep': {'id': 9001, 'index_show': '更新至第5话'},
            },
          ],
        };
      case ApiConstants.bangumiFollowAdd:
        return ResponseBody.fromString(
          jsonEncode({
            'code': followAddCode,
            'message': followAddMessage,
            'data': null,
          }),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      case ApiConstants.bangumiFollowStatusUpdate:
        data = null;
      case ApiConstants.bangumiFollowDel:
        data = null;
    }
    return ResponseBody.fromString(
      jsonEncode({'code': 0, 'message': 'OK', 'data': data}),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<(BiliProfileService, _RelationAdapter)> _service({
  bool overrideTagPayload = false,
  Object? tagPayload,
  int followAddCode = 0,
  String followAddMessage = 'OK',
}) async {
  final adapter = _RelationAdapter(
    overrideTagPayload: overrideTagPayload,
    tagPayload: tagPayload,
    followAddCode: followAddCode,
    followAddMessage: followAddMessage,
  );
  final jar = CookieJar();
  await jar.saveFromResponse(Uri.https('api.bilibili.com'), [
    Cookie('bili_jct', 'csrf-token')
      ..domain = '.bilibili.com'
      ..path = '/',
    Cookie('SESSDATA', 'sess-cookie')
      ..domain = '.bilibili.com'
      ..path = '/',
  ]);
  final client = BiliDioClient(cookies: CookieService(jar), adapter: adapter);
  addTearDown(client.close);
  return (BiliProfileService(client), adapter);
}

void main() {
  test('followings parse total, VIP, verification and order params', () async {
    final (service, adapter) = await _service();
    final page = await service.followings(vmid: 2, orderType: 'attention');

    expect(page.total, 544);
    expect(page.hasMore, isTrue);
    final user = page.items.single;
    expect(user.mid, 5);
    expect(user.name, 'UP A');
    expect(user.isFollowing, isTrue);
    expect(user.isVip, isTrue);
    expect(user.isVerified, isTrue);
    final request = adapter.requests.singleWhere(
      (item) => item.path == ApiConstants.relationFollowings,
    );
    expect(request.uri.queryParameters['vmid'], '2');
    expect(request.uri.queryParameters['ps'], '30');
    expect(request.uri.queryParameters['order'], 'desc');
    expect(request.uri.queryParameters['order_type'], 'attention');
  });

  test('followings search trims keyword, sends headers and parses fields', () async {
    final (service, adapter) = await _service();
    final page = await service.followingsSearch(
      vmid: 2,
      name: '  UP  ',
      page: 2,
      pageSize: 50,
      orderType: 'attention',
    );
    expect(page.total, 12);
    expect(page.hasMore, isFalse);
    final user = page.items.single;
    expect(user.mid, 9);
    expect(user.name, 'Search UP');
    expect(user.sign, '搜索签名');
    expect(user.special, isTrue);
    expect(user.tag, '123');
    expect(user.hasTag(123), isTrue);
    expect(user.isVerified, isTrue);
    expect(user.officialDesc, '个人认证');
    expect(user.isVip, isTrue);

    final request = adapter.requests.singleWhere(
      (item) => item.path == ApiConstants.relationFollowingsSearch,
    );
    expect(request.method, 'GET');
    expect(request.uri.queryParameters['vmid'], '2');
    expect(request.uri.queryParameters['name'], 'UP');
    expect(request.uri.queryParameters['pn'], '2');
    expect(request.uri.queryParameters['ps'], '50');
    expect(request.uri.queryParameters['order'], 'desc');
    expect(request.uri.queryParameters['order_type'], 'attention');
    expect(
      request.headers['Referer'],
      'https://space.bilibili.com/2/fans/follow',
    );
    expect(request.headers['Origin'], 'https://space.bilibili.com');
    expect(request.headers['User-Agent'], contains('Mozilla/5.0'));
    final cookie = request.headers['cookie'] ?? request.headers['Cookie'];
    expect(cookie, contains('SESSDATA=sess-cookie'));
  });

  test('followings search skips request for empty keyword', () async {
    final (service, adapter) = await _service();
    final page = await service.followingsSearch(vmid: 2, name: '   ');
    expect(page.items, isEmpty);
    expect(page.total, 0);
    expect(
      adapter.requests.where(
        (item) => item.path == ApiConstants.relationFollowingsSearch,
      ),
      isEmpty,
    );
  });

  test('updateRelationTags posts fids, tagids and csrf', () async {
    final (service, adapter) = await _service();
    await service.updateRelationTags(mid: 7, tagIds: const [-10, 123, 123]);
    final request = adapter.requests.singleWhere(
      (item) => item.path == ApiConstants.relationTagAddUsers,
    );
    expect(request.method, 'POST');
    expect(request.data['fids'], '7');
    expect(request.data['tagids'], '-10,123');
    expect(request.data['csrf'], 'csrf-token');

    await service.updateRelationTags(mid: 8, tagIds: const [0]);
    expect(adapter.requests.last.data['tagids'], '0');
  });

  test('fans parse mutual state and total', () async {
    final (service, _) = await _service();
    final page = await service.fans(vmid: 2);
    expect(page.total, 25);
    expect(page.items, hasLength(2));
    expect(page.items.first.isMutual, isTrue);
    expect(page.items.last.isMutual, isFalse);
  });

  test('tags and tag-filtered followings use the group endpoint', () async {
    final (service, adapter) = await _service();
    final tags = await service.relationTags();
    expect(tags, hasLength(2));
    expect(tags.first.tagId, -10);
    expect(tags.first.name, '特别关注');

    final page = await service.followings(vmid: 2, tagId: 0);
    expect(page.items.single.mid, 8);
    expect(page.total, 0);
    expect(page.hasMore, isFalse);
    final request = adapter.requests.singleWhere(
      (item) => item.path == ApiConstants.relationTag,
    );
    expect(request.uri.queryParameters['mid'], '2');
    expect(request.uri.queryParameters['tagid'], '0');
    expect(request.uri.queryParameters['pn'], '1');
    expect(request.uri.queryParameters['ps'], '30');
  });

  test('null or empty tag data is an empty page, not a parse error', () async {
    for (final payload in <Object?>[null, <Object?>[]]) {
      final (service, _) = await _service(
        overrideTagPayload: true,
        tagPayload: payload,
      );
      final page = await service.followings(vmid: 2, tagId: 0);
      expect(page.items, isEmpty);
      expect(page.hasMore, isFalse);
    }
  });

  test('bangumi follow list parses status, progress and new episode', () async {
    final (service, adapter) = await _service();
    final page = await service.bangumi(2, type: 1, followStatus: 0);
    expect(page.total, 135);
    expect(page.hasMore, isTrue);
    final item = page.items.single;
    expect(item.seasonId, 112827);
    expect(item.followStatus, 2);
    expect(item.rawProgress, '看到第5话 0:11');
    expect(item.watchText, '看到第5话 0:11');
    expect(item.updateText, '更新至第5话');
    expect(item.latestEpId, 9001);
    expect(item.statusLabel, '在看');
    expect(item.subtitle, '测试别名');
    final request = adapter.requests.singleWhere(
      (item) => item.path == ApiConstants.bangumiFollow,
    );
    expect(request.uri.queryParameters['type'], '1');
    expect(request.uri.queryParameters['follow_status'], '0');
    expect(request.uri.queryParameters['ps'], '24');
  });

  test('relation and bangumi writes carry CSRF and expected actions', () async {
    final (service, adapter) = await _service();
    await service.modifyRelation(mid: 7, act: 1);
    await service.followBangumi(112827);
    await service.setBangumiStatus(seasonId: 112827, status: 3);
    await service.unfollowBangumi(112827);

    final relation = adapter.requests.singleWhere(
      (item) => item.path == ApiConstants.relationModify,
    );
    expect(relation.data['fid'], 7);
    expect(relation.data['act'], 1);
    expect(relation.data['re_src'], 11);
    expect(relation.data['csrf'], 'csrf-token');

    final followAdd = adapter.requests.singleWhere(
      (item) => item.path == ApiConstants.bangumiFollowAdd,
    );
    expect(followAdd.data['season_id'], 112827);
    expect(followAdd.data['csrf'], 'csrf-token');

    final status = adapter.requests.singleWhere(
      (item) => item.path == ApiConstants.bangumiFollowStatusUpdate,
    );
    expect(status.data['season_id'], 112827);
    expect(status.data['status'], 3);
    expect(status.data['csrf'], 'csrf-token');

    final del = adapter.requests.singleWhere(
      (item) => item.path == ApiConstants.bangumiFollowDel,
    );
    expect(del.data['season_id'], 112827);
    expect(del.data['csrf'], 'csrf-token');
  });

  test('followBangumi treats -304 as idempotent success', () async {
    final (service, adapter) = await _service(
      followAddCode: -304,
      followAddMessage: '木有改动',
    );
    await service.followBangumi(112827);
    expect(
      adapter.requests.where((item) => item.path == ApiConstants.bangumiFollowAdd),
      hasLength(1),
    );
  });
}
