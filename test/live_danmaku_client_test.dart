import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bilipure/core/constants/api_constants.dart';
import 'package:bilipure/core/live/bili_live_service.dart';
import 'package:bilipure/core/live/live_danmaku_client.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/models/live_room.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _RouterAdapter implements HttpClientAdapter {
  _RouterAdapter(this.handler);

  final Map<String, Object?> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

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

Uint8List _encodeFrame(int version, int operation, List<int> body) {
  final header = ByteData(16);
  header.setUint32(0, 16 + body.length);
  header.setUint16(4, 16);
  header.setUint16(6, version);
  header.setUint32(8, operation);
  header.setUint32(12, 1);
  return Uint8List.fromList([...header.buffer.asUint8List(0, 16), ...body]);
}

({int operation, int version, String body}) _decodeFrame(Uint8List raw) {
  final header = ByteData.sublistView(raw, 0, 16);
  final plen = header.getUint32(0);
  final hlen = header.getUint16(4);
  final ver = header.getUint16(6);
  final op = header.getUint32(8);
  final body = utf8.decode(raw.sublist(hlen, plen));
  return (operation: op, version: ver, body: body);
}

void main() {
  test('BiliLiveService.playInfo resolves top-level room_id and falls back to room_info', () async {
    final adapter = _RouterAdapter((options) {
      final requested = options.queryParameters['room_id'];
      if (requested == 6) {
        return {
          'code': 0,
          'data': {'room_id': 7734200, 'short_id': 6, 'live_status': 1},
        };
      }
      return {
        'code': 0,
        'data': {
          'live_status': 1,
          'room_info': {'room_id': 889900},
        },
      };
    });
    final client = BiliDioClient(
      cookies: CookieService(CookieJar()),
      adapter: adapter,
    );
    addTearDown(client.close);
    final service = BiliLiveService(client);

    final shortResolved = await service.playInfo(6);
    expect(shortResolved.roomId, 7734200);

    final nestedResolved = await service.playInfo(99);
    expect(nestedResolved.roomId, 889900);
  });

  test('BiliLiveService.danmakuInfo initializes client cookies/WBI and deduplicates hosts', () async {
    final jar = CookieJar();
    final adapter = _RouterAdapter((options) {
      if (options.path.contains(ApiConstants.fingerprint)) {
        return {
          'code': 0,
          'data': {'b_3': 'fresh-buvid3', 'b_4': 'fresh-buvid4'},
        };
      }
      if (options.path.contains(ApiConstants.navigation)) {
        return {
          'code': 0,
          'data': {
            'wbi_img': {
              'img_url':
                  'https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png',
              'sub_url':
                  'https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png',
            },
          },
        };
      }
      return {
        'code': 0,
        'data': {
          'token': 'dm-token',
          'host_list': [
            {'host': 'a.chat.bilibili.com', 'wss_port': 443},
            {'host': 'a.chat.bilibili.com', 'wss_port': 443},
            {'host': 'b.chat.bilibili.com', 'wss_port': 2245},
            {'host': 'a.chat.bilibili.com', 'wss_port': 2245},
          ],
        },
      };
    });
    final cookies = CookieService(jar);
    final client = BiliDioClient(cookies: cookies, adapter: adapter);
    addTearDown(client.close);

    final info = await BiliLiveService(client).danmakuInfo(7734200);
    expect(await cookies.read('buvid3'), 'fresh-buvid3');
    expect(info.token, 'dm-token');
    expect(info.hosts.map((h) => '${h.host}:${h.wssPort}').toList(), [
      'a.chat.bilibili.com:443',
      'b.chat.bilibili.com:2245',
      'a.chat.bilibili.com:2245',
    ]);
  });

  test('LiveDanmakuClient auth body uses standard web fields and parses multi-frame zlib batches', () {
    final received = <LiveDanmakuMessage>[];
    final client = LiveDanmakuClient(
      roomId: 7734200,
      info: const LiveDanmakuInfo(token: 'tok-1', hosts: []),
      buvid: '',
      uid: 42,
      onMessage: received.add,
      onState: (_) {},
      onError: (_) {},
    );

    final noBuvidAuth = client.authBodyForTest();
    expect(noBuvidAuth, {
      'uid': 42,
      'roomid': 7734200,
      'protover': 2,
      'platform': 'web',
      'type': 2,
      'key': 'tok-1',
    });
    expect(noBuvidAuth.containsKey('buvid'), isFalse);
    expect(noBuvidAuth.containsKey('buvid3'), isFalse);
    expect(noBuvidAuth.containsKey('web_location'), isFalse);

    final withBuvid = LiveDanmakuClient(
      roomId: 7734200,
      info: const LiveDanmakuInfo(token: 'tok-2', hosts: []),
      buvid: 'buvid-val',
      uid: 99,
      onMessage: (_) {},
      onState: (_) {},
      onError: (_) {},
    );
    expect(withBuvid.authBodyForTest()['buvid'], 'buvid-val');
    expect(withBuvid.authBodyForTest(overrideUid: 0)['uid'], 0);

    final frame1 = _encodeFrame(
      0,
      5,
      utf8.encode(
        jsonEncode({
          'cmd': 'DANMU_MSG',
          'info': [
            [0, 1, 25, 0x112233],
            '第一条弹幕',
            [101, '观众A', 1],
            [12, '粉丝牌', '主播', 7734200, 0x445566],
            [],
            [],
            [],
            3,
          ],
        }),
      ),
    );
    final frame2 = _encodeFrame(
      0,
      5,
      utf8.encode(
        jsonEncode({
          'cmd': 'DANMU_MSG:4:0:2:2:2:0',
          'info': [
            [0, 1, 25, 16777215],
            '第二条弹幕',
            [202, '观众B', 0],
            [],
          ],
        }),
      ),
    );
    final compressed = zlib.encode([...frame1, ...frame2]);
    client.parseFramesForTest(_encodeFrame(2, 5, compressed));

    expect(received, hasLength(2));
    expect(received[0].text, '第一条弹幕');
    expect(received[0].userName, '观众A');
    expect(received[0].uid, 101);
    expect(received[0].isRoomAdmin, isTrue);
    expect(received[0].color, 0x112233);
    expect(received[0].fanName, '粉丝牌');
    expect(received[0].fanLevel, 12);
    expect(received[0].medalColor, 0x445566);
    expect(received[0].guardLevel, 3);

    expect(received[1].text, '第二条弹幕');
    expect(received[1].userName, '观众B');
    expect(received[1].uid, 202);
    expect(received[1].isRoomAdmin, isFalse);
    expect(received[1].color, 0xFFFFFF);
  });

  test('LiveDanmakuClient parses inline emots and whole-danmaku emoticon', () {
    final received = <LiveDanmakuMessage>[];
    final client = LiveDanmakuClient(
      roomId: 7734200,
      info: const LiveDanmakuInfo(token: 'tok', hosts: []),
      buvid: '',
      uid: 0,
      onMessage: received.add,
      onState: (_) {},
      onError: (_) {},
    );
    final frame = _encodeFrame(
      0,
      5,
      utf8.encode(
        jsonEncode({
          'cmd': 'DANMU_MSG',
          'info': [
            [
              0,
              1,
              25,
              0xFFFFFF,
              0,
              0,
              0,
              '',
              0,
              0,
              0,
              '',
              1,
              {
                'bulge_display': 0,
                'emoticon_unique': 'official_120',
                'height': 160,
                'in_player_area': 1,
                'is_dynamic': 1,
                'url': 'http://i0.hdslb.com/bfs/live/a.png',
                'width': 160,
              },
              '{}',
              {
                'mode': 0,
                'extra': jsonEncode({
                  'send_from_me': true,
                  'emoticon_unique': 'official_120',
                  'content': '离谱[捂脸]',
                  'emots': {
                    '[捂脸]': {
                      'count': 1,
                      'descript': '[捂脸]',
                      'emoji': '[捂脸]',
                      'height': 20,
                      'url': 'http://i0.hdslb.com/bfs/live/b.png',
                      'width': 20,
                    },
                  },
                }),
              },
            ],
            '离谱[捂脸]',
            [123, '观众', 0],
          ],
        }),
      ),
    );
    client.parseFramesForTest(frame);
    expect(received, hasLength(1));
    final message = received.single;
    expect(message.text, '离谱[捂脸]');
    expect(message.primaryEmote?.url, 'https://i0.hdslb.com/bfs/live/a.png');
    expect(message.primaryEmote?.width, 160);
    expect(message.primaryEmote?.height, 160);
    expect(message.emotes['[捂脸]']?.url, 'https://i0.hdslb.com/bfs/live/b.png');
    expect(message.emotes['[捂脸]']?.width, 20);
    expect(message.sentFromMe, isTrue);
    expect(message.emoticonUnique, 'official_120');
    expect(message.rnd, '0');
  });

  test('LiveDanmakuClient parses room events and heartbeat popularity', () {
    final watched = <LiveWatchedChange>[];
    final online = <LiveOnlineRankCount>[];
    final likes = <int>[];
    final roomChanges = <LiveRoomChange>[];
    final liveStatus = <bool>[];
    final popularity = <int>[];
    final client = LiveDanmakuClient(
      roomId: 7734200,
      info: const LiveDanmakuInfo(token: 'tok', hosts: []),
      buvid: '',
      uid: 0,
      onMessage: (_) {},
      onState: (_) {},
      onError: (_) {},
      onWatchedChange: watched.add,
      onOnlineRankCount: online.add,
      onLikeCount: likes.add,
      onRoomChange: roomChanges.add,
      onLiveStatus: liveStatus.add,
      onPopularity: popularity.add,
    );

    void sendCommand(Map<String, Object?> payload) {
      client.parseFramesForTest(
        _encodeFrame(0, 5, utf8.encode(jsonEncode(payload))),
      );
    }

    sendCommand({
      'cmd': 'WATCHED_CHANGE',
      'data': {'num': 672000, 'text_small': '67.2万'},
    });
    sendCommand({
      'cmd': 'ONLINE_RANK_COUNT',
      'data': {
        'count': 1084,
        'count_text': '1084',
        'online_count': 20000,
        'online_count_text': '2万+',
      },
    });
    sendCommand({
      'cmd': 'ONLINE_RANK_COUNT',
      'data': {'count': 12345, 'count_text': '1.2万'},
    });
    sendCommand({
      'cmd': 'ONLINE_RANK_COUNT',
      'data': {'online_count': 999},
    });
    sendCommand({
      'cmd': 'LIKE_INFO_V3_UPDATE',
      'data': {'click_count': 286000},
    });
    sendCommand({
      'cmd': 'ROOM_CHANGE',
      'data': {
        'title': '新的标题',
        'parent_area_name': '网游',
        'area_name': 'CS2',
        'area_id': 86,
        'parent_area_id': 2,
      },
    });
    sendCommand({'cmd': 'LIVE', 'data': {}});
    sendCommand({'cmd': 'PREPARING', 'data': {}});
    client.parseFramesForTest(
      _encodeFrame(1, 3, [0, 0, 0x9a, 0x2a]),
    );

    expect(watched, hasLength(1));
    expect(watched.single.num, 672000);
    expect(watched.single.textSmall, '67.2万');

    expect(online, hasLength(3));
    expect(online[0].onlineCountText, '2万+');
    expect(online[0].onlineCount, 20000);
    expect(online[0].highEnergyCount, 1084);
    expect(online[0].hasOnline, isTrue);
    expect(online[1].hasOnline, isFalse);
    expect(online[1].highEnergyCount, 12345);
    expect(online[1].highEnergyText, '1.2万');
    expect(online[2].onlineCount, 999);
    expect(online[2].onlineCountText, isEmpty);

    expect(likes, [286000]);
    expect(roomChanges, hasLength(1));
    expect(roomChanges.single.title, '新的标题');
    expect(roomChanges.single.parentAreaName, '网游');
    expect(roomChanges.single.areaName, 'CS2');
    expect(roomChanges.single.areaId, 86);
    expect(roomChanges.single.parentAreaId, 2);
    expect(liveStatus, [true, false]);
    expect(popularity, [39466]);
  });

  test('LiveDanmakuClient falls back to uid=0 and sends immediate heartbeat', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    final seenUids = <int>[];
    final heartbeats = <String>[];
    final secondConnectedDone = Completer<void>();

    server.listen((request) async {
      expect(request.headers.value('Origin'), 'https://live.bilibili.com');
      final ws = await WebSocketTransformer.upgrade(request);
      ws.listen((raw) async {
        final frame = _decodeFrame(Uint8List.fromList(raw as List<int>));
        if (frame.operation == 7) {
          final auth = jsonDecode(frame.body) as Map<String, dynamic>;
          final uid = auth['uid'] as int;
          seenUids.add(uid);
          if (uid > 0) {
            ws.add(_encodeFrame(0, 8, utf8.encode(jsonEncode({'code': -400}))));
            await ws.close();
          } else {
            ws.add(_encodeFrame(0, 8, utf8.encode(jsonEncode({'code': 0}))));
          }
        } else if (frame.operation == 2) {
          heartbeats.add(frame.body);
          final danmu = _encodeFrame(
            0,
            5,
            utf8.encode(
              jsonEncode({
                'cmd': 'DANMU_MSG',
                'info': [
                  [0, 1, 25, 16777215],
                  '回环测试弹幕',
                  [1, '测试员', 0],
                ],
              }),
            ),
          );
          ws.add(_encodeFrame(2, 5, zlib.encode(danmu)));
          if (!secondConnectedDone.isCompleted) {
            secondConnectedDone.complete();
          }
        }
      });
    });

    final messages = <LiveDanmakuMessage>[];
    final states = <bool>[];
    final errors = <String>[];
    final client = LiveDanmakuClient(
      roomId: 7734200,
      info: LiveDanmakuInfo(
        token: 'tok',
        hosts: [
          LiveDanmakuHost(host: '127.0.0.1', wssPort: server.port),
          LiveDanmakuHost(host: '127.0.0.1', wssPort: server.port),
        ],
      ),
      buvid: 'buvid-3',
      uid: 555666,
      onMessage: messages.add,
      onState: states.add,
      onError: errors.add,
      socketConnector: (uri, headers) => WebSocket.connect(
        uri.replace(scheme: 'ws').toString(),
        headers: headers,
      ),
    );
    addTearDown(client.close);

    await client.connect();
    await secondConnectedDone.future.timeout(const Duration(seconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(seenUids, [555666, 0]);
    expect(heartbeats, ['[object Object]']);
    expect(states, contains(true));
    expect(errors, isEmpty);
    expect(messages.map((m) => m.text), ['回环测试弹幕']);
  });

  testWidgets('DanmakuScreen preserves queued comments until non-zero layout', (
    tester,
  ) async {
    late DanmakuController<String> controller;
    var size = Size.zero;
    late StateSetter setBoxState;

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            setBoxState = setState;
            return Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: size.width,
                height: size.height,
                child: DanmakuScreen<String>(
                  option: const DanmakuOption(fontSize: 18, area: 0.85),
                  createdController: (value) => controller = value,
                ),
              ),
            );
          },
        ),
      ),
    );
    await tester.pump();

    controller.addDanmaku(DanmakuContentItem('布局前弹幕'));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    expect(controller.scrollDanmaku, isEmpty);

    setBoxState(() => size = const Size(480, 270));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));

    expect(controller.scrollDanmaku.map((e) => e.content.text), ['布局前弹幕']);
    expect(tester.takeException(), isNull);
  });
}
