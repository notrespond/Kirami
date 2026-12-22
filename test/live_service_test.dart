import 'dart:convert';
import 'dart:typed_data';

import 'package:bilipure/core/content/content_text.dart';
import 'package:bilipure/core/live/bili_live_service.dart';
import 'package:bilipure/core/network/api_exception.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/models/live_room.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _LiveSendAdapter implements HttpClientAdapter {
  _LiveSendAdapter(this.response);

  final Map<String, Object?> response;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      jsonEncode(response),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _RouterLikeAdapter implements HttpClientAdapter {
  _RouterLikeAdapter(this.handler);

  final Map<String, Object?> Function(RequestOptions options) handler;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      jsonEncode(handler(options)),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<CookieService> _loggedInCookies() async {
  final jar = CookieJar();
  await jar.saveFromResponse(Uri.https('api.bilibili.com'), [
    Cookie('bili_jct', 'csrf-token')
      ..domain = '.bilibili.com'
      ..path = '/',
  ]);
  return CookieService(jar);
}

void main() {
  test('live play URLs never contain a duplicate question mark', () {
    expect(
      BiliLiveService.joinLiveUrl(
        'https://cdn.example.com',
        '/live/index.m3u8?',
        'expires=1&qn=250',
      ),
      'https://cdn.example.com/live/index.m3u8?expires=1&qn=250',
    );
    expect(
      BiliLiveService.joinLiveUrl(
        'https://cdn.example.com',
        '/live/index.m3u8?foo=1',
        'expires=1',
      ),
      'https://cdn.example.com/live/index.m3u8?foo=1&expires=1',
    );
    expect(
      BiliLiveService.joinLiveUrl(
        'https://cdn.example.com',
        '/live/index.flv',
        '?expires=1',
      ),
      'https://cdn.example.com/live/index.flv?expires=1',
    );
    expect(BiliLiveService.joinLiveUrl('', '/x', 'y'), '');
  });

  test('live danmaku posts the required form fields and csrf', () async {
    final adapter = _LiveSendAdapter({
      'code': 0,
      'message': '0',
      'data': {'mode_info': {}},
    });
    final client = BiliDioClient(
      cookies: await _loggedInCookies(),
      adapter: adapter,
    );
    addTearDown(client.close);

    await BiliLiveService(client).sendDanmaku(roomId: 12345, message: '测试弹幕');

    final request = adapter.requests.single;
    expect(request.uri.toString(), 'https://api.live.bilibili.com/msg/send');
    expect(request.method, 'POST');
    expect(request.headers[Headers.contentTypeHeader], contains('form'));
    final data = request.data as Map;
    final fields = data.map((key, value) => MapEntry('$key', '$value'));
    expect(fields['roomid'], '12345');
    expect(fields['msg'], '测试弹幕');
    expect(fields['dm_type'], '0');
    expect(fields['color'], '16777215');
    expect(fields['fontsize'], '25');
    expect(fields['mode'], '1');
    expect(fields['bubble'], '0');
    expect(fields['csrf'], 'csrf-token');
    expect(fields['csrf_token'], 'csrf-token');
    final rnd = int.tryParse(fields['rnd'] ?? '');
    expect(rnd, isNotNull);
    expect(rnd!, greaterThan(1000000000));
    expect(rnd, lessThan(100000000000));
  });

  test('live sticker send posts dm_type 1 with emoticon_unique as msg', () async {
    final adapter = _LiveSendAdapter({
      'code': 0,
      'message': '0',
      'data': {'mode_info': {}},
    });
    final client = BiliDioClient(
      cookies: await _loggedInCookies(),
      adapter: adapter,
    );
    addTearDown(client.close);

    final result = await BiliLiveService(client).sendDanmaku(
      roomId: 12345,
      message: 'official_120',
      dmType: 1,
    );

    final request = adapter.requests.single;
    expect(request.uri.toString(), 'https://api.live.bilibili.com/msg/send');
    final data = request.data as Map;
    final fields = data.map((key, value) => MapEntry('$key', '$value'));
    expect(fields['roomid'], '12345');
    expect(fields['msg'], 'official_120');
    expect(fields['dm_type'], '1');
    expect(fields['bubble'], '0');
    expect(fields['color'], '16777215');
    expect(fields['fontsize'], '25');
    expect(fields['mode'], '1');
    expect(fields['csrf'], 'csrf-token');
    expect(fields['csrf_token'], 'csrf-token');
    expect(fields['rnd'], '${result.rnd}');
  });

  test('live emote catalog parses groups, sorts universal/room first and flags locks', () async {
    final adapter = _LiveSendAdapter({
      'code': 0,
      'message': '0',
      'data': {
        'data': [
          {
            'pkg_id': 7,
            'pkg_name': '房间专属表情',
            'pkg_type': 2,
            'current_cover': 'http://i0.hdslb.com/room_cover.png',
            'emoticons': [
              {
                'emoji': '桀桀桀',
                'emoticon_unique': 'room_123_1',
                'url': 'http://i0.hdslb.com/room.png',
                'width': 162,
                'height': 162,
                'perm': 0,
                'unlock_show_text': '粉丝团',
                'unlock_need_level': 1,
                'unlock_need_gift': 31164,
              },
              {
                'emoji': '好耶',
                'emoticon_unique': 'room_123_2',
                'url': 'http://i0.hdslb.com/room2.png',
                'width': 162,
                'height': 162,
                'perm': 1,
              },
            ],
          },
          {
            'pkg_id': 9,
            'pkg_name': '活动表情',
            'pkg_type': 3,
            'current_cover': '',
            'emoticons': [
              {
                'emoji': '冲',
                'emoticon_unique': 'act_1',
                'url': 'http://i0.hdslb.com/act.png',
                'width': 100,
                'height': 100,
                'perm': 1,
              },
            ],
          },
          {
            'pkg_id': 1,
            'pkg_name': '通用表情',
            'pkg_type': 1,
            'current_cover': 'http://i0.hdslb.com/common.png',
            'emoticons': [
              {
                'emoji': '[赞]',
                'emoticon_unique': 'emoji_1',
                'url': 'http://i0.hdslb.com/emoji.png',
                'width': 20,
                'height': 20,
                'perm': 1,
              },
              {
                'emoji': '离谱',
                'emoticon_unique': 'official_120',
                'url': 'http://i0.hdslb.com/official.png',
                'width': 159,
                'height': 60,
                'perm': 1,
              },
            ],
          },
        ],
      },
    });
    final client = BiliDioClient(
      cookies: await _loggedInCookies(),
      adapter: adapter,
    );
    addTearDown(client.close);

    final catalog = await BiliLiveService(client).liveEmotes(123);
    final request = adapter.requests.single;
    expect(
      request.uri.toString(),
      'https://api.live.bilibili.com/xlive/web-ucenter/v2/emoticon/GetEmoticons?platform=pc&room_id=123',
    );
    expect(request.uri.queryParameters['platform'], 'pc');
    expect(request.uri.queryParameters['room_id'], '123');
    expect(request.headers['Referer'], 'https://live.bilibili.com/');

    expect(
      catalog.packages.map((pkg) => pkg.name).toList(),
      ['通用表情', '房间专属表情', '活动表情'],
    );
    final universal = catalog.packages.first;
    expect(universal.coverUrl, 'https://i0.hdslb.com/common.png');
    expect(universal.emotes[0].isInlineEmoji, isTrue);
    expect(universal.emotes[1].isInlineEmoji, isFalse);
    final room = catalog.packages[1];
    expect(room.isRoomExclusive, isTrue);
    expect(room.emotes[0].url, 'https://i0.hdslb.com/room.png');
    expect(room.emotes[0].isLocked, isTrue);
    expect(room.emotes[0].unlockHint, '需粉丝团解锁');
    expect(room.emotes[1].isLocked, isFalse);
    final activity = catalog.packages[2];
    expect(activity.coverUrl, 'https://i0.hdslb.com/act.png');
  });

  test('live room info sync parses getInfoByRoom fields and ignores popularity', () async {
    final adapter = _LiveSendAdapter({
      'code': 0,
      'message': '0',
      'data': {
        'room_info': {
          'room_id': 5440,
          'uid': 9617619,
          'title': '红蓝对抗',
          'live_status': 1,
          'area_name': 'CS2',
          'parent_area_name': '网游',
          'area_id': 86,
          'parent_area_id': 2,
          'cover': '//i0.hdslb.com/cover.jpg',
          // Legacy popularity — must be ignored for visible counters.
          'online': 672000,
        },
        'watched_show': {
          'num': 164000,
          'text_small': '16.4万',
          'text_large': '16.4万人看过',
        },
        'like_info_v3': {'total_likes': 286000},
      },
    });
    final client = BiliDioClient(
      cookies: await _loggedInCookies(),
      adapter: adapter,
    );
    addTearDown(client.close);

    final snapshot = await BiliLiveService(client).roomInfo(5440);
    final request = adapter.requests.first;
    expect(
      request.uri.toString(),
      'https://api.live.bilibili.com/xlive/web-room/v1/index/getInfoByRoom?room_id=5440&web_location=444.8',
    );
    // getInfoByRoom has no real-time viewer count, so getRoomBaseInfo supplies
    // the initial online viewers.
    expect(adapter.requests, hasLength(2));
    expect(adapter.requests[1].path, contains('getRoomBaseInfo'));
    expect(snapshot.roomId, 5440);
    expect(snapshot.uid, 9617619);
    expect(snapshot.title, '红蓝对抗');
    expect(snapshot.areaName, 'CS2');
    expect(snapshot.parentAreaName, '网游');
    expect(snapshot.areaId, 86);
    expect(snapshot.parentAreaId, 2);
    // room_info.online must never become online/watched data.
    expect(snapshot.hasOnline, isFalse);
    expect(snapshot.onlineCount, isNull);
    expect(snapshot.onlineCountText, isEmpty);
    expect(snapshot.watchedNum, 164000);
    expect(snapshot.watchedText, '16.4万');
    expect(snapshot.likeCount, 286000);
    expect(snapshot.live, isTrue);
    expect(snapshot.coverUrl, 'https://i0.hdslb.com/cover.jpg');
  });

  test('live room info reads initial online viewers from getRoomBaseInfo', () async {
    final adapter = _RouterLikeAdapter((options) {
      if (options.path.contains('getInfoByRoom')) {
        return {
          'code': 0,
          'message': '0',
          'data': {
            'room_info': {
              'room_id': 5440,
              'uid': 9617619,
              'title': '红蓝对抗',
              'live_status': 1,
              'online': 672000,
            },
            'watched_show': {'num': 164000, 'text_small': '16.4万'},
          },
        };
      }
      if (options.path.contains('getRoomBaseInfo')) {
        return {
          'code': 0,
          'message': '0',
          'data': {
            'by_room_ids': {
              '5440': {
                'room_id': 5440,
                'uname': '主播',
                'title': '红蓝对抗',
                'live_status': 1,
                'online': 31506,
              },
            },
          },
        };
      }
      return {'code': 0, 'data': {}};
    });
    final client = BiliDioClient(
      cookies: await _loggedInCookies(),
      adapter: adapter,
    );
    addTearDown(client.close);

    final snapshot = await BiliLiveService(client).roomInfo(5440);
    expect(snapshot.onlineCount, 31506);
    expect(snapshot.onlineCountText, formatCount(31506));
    expect(snapshot.watchedText, '16.4万');
    expect(adapter.requests, hasLength(2));
    final baseRequest = adapter.requests[1];
    expect(baseRequest.uri.queryParameters['req_biz'], 'web_room_componet');
    expect(baseRequest.uri.queryParameters['room_ids'], '5440');
  });

  test('live room info prefers explicit online_count from getInfoByRoom', () async {
    final adapter = _LiveSendAdapter({
      'code': 0,
      'message': '0',
      'data': {
        'room_info': {
          'room_id': 5440,
          'uid': 9617619,
          'title': '红蓝对抗',
          'live_status': 1,
          'online': 672000,
          'online_count': 19800,
        },
      },
    });
    final client = BiliDioClient(
      cookies: await _loggedInCookies(),
      adapter: adapter,
    );
    addTearDown(client.close);

    final snapshot = await BiliLiveService(client).roomInfo(5440);
    expect(snapshot.onlineCount, 19800);
    expect(snapshot.onlineCountText, formatCount(19800));
  });

  test('getInfoByRoom snapshot ignores legacy popularity from room_info.online', () {
    final snapshot = LiveRoomInfoSnapshot.fromJson({
      'room_info': {
        'room_id': 5440,
        'uid': 9617619,
        'title': '红蓝对抗',
        'live_status': 1,
        'area_name': 'CS2',
        'parent_area_name': '网游',
        'area_id': 86,
        'parent_area_id': 2,
        'online': 672000,
      },
      'watched_show': {'num': 164000, 'text_small': '16.4万'},
      'like_info_v3': {'total_likes': 286000},
    });
    expect(snapshot.onlineCount, isNull);
    expect(snapshot.onlineCountText, isEmpty);
    expect(snapshot.watchedNum, 164000);
    expect(snapshot.watchedText, '16.4万');
    expect(snapshot.likeCount, 286000);
  });

  test('legacy flat Room/get_info response keeps legacy online out of counters', () {
    final snapshot = LiveRoomInfoSnapshot.fromJson({
      'room_id': 5440,
      'uid': 9617619,
      'title': '红蓝对抗',
      'live_status': 1,
      'online': 672000,
    });
    expect(snapshot.onlineCount, isNull);
    expect(snapshot.onlineCountText, isEmpty);
    expect(snapshot.watchedText, isEmpty);
    expect(snapshot.likeCount, 0);
  });

  test('live danmaku surfaces the API rejection message', () async {
    final adapter = _LiveSendAdapter({
      'code': 10031,
      'message': '发送弹幕频率过快，请稍后再试',
    });
    final client = BiliDioClient(
      cookies: await _loggedInCookies(),
      adapter: adapter,
    );
    addTearDown(client.close);

    await expectLater(
      BiliLiveService(client).sendDanmaku(roomId: 1, message: '太快了'),
      throwsA(
        isA<BiliApiException>()
            .having((error) => error.code, 'code', 10031)
            .having((error) => error.message, 'message', '发送弹幕频率过快，请稍后再试'),
      ),
    );
  });

  test('live danmaku requires a login csrf cookie', () async {
    final adapter = _LiveSendAdapter({'code': 0});
    final client = BiliDioClient(
      cookies: CookieService(CookieJar()),
      adapter: adapter,
    );
    addTearDown(client.close);

    await expectLater(
      BiliLiveService(client).sendDanmaku(roomId: 1, message: '未登录'),
      throwsA(isA<StateError>()),
    );
    expect(adapter.requests, isEmpty);
  });
}
