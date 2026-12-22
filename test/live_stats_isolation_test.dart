import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bilipure/core/constants/api_constants.dart';
import 'package:bilipure/core/live/bili_live_service.dart';
import 'package:bilipure/core/live/live_session.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/models/live_room.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _RouterAdapter implements HttpClientAdapter {
  _RouterAdapter(this.handler);

  final FutureOr<Map<String, Object?>> Function(RequestOptions options)
  handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) async {
    final payload = await handler(options);
    return ResponseBody.fromString(
      jsonEncode(payload),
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
    Cookie('SESSDATA', 'sess')
      ..domain = '.bilibili.com'
      ..path = '/',
  ]);
  return CookieService(jar);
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

void main() {
  test(
    'live session isolates online, watched and likes from legacy popularity',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final wsReady = Completer<WebSocket>();
      final sockets = <WebSocket>[];
      addTearDown(() async {
        for (final socket in sockets) {
          await socket.close();
        }
      });
      server.listen((request) async {
        final ws = await WebSocketTransformer.upgrade(request);
        sockets.add(ws);
        ws.listen((raw) {
          final bytes = Uint8List.fromList(raw as List<int>);
          final operation = ByteData.sublistView(bytes).getUint32(8);
          if (operation == 7) {
            ws.add(_encodeFrame(0, 8, utf8.encode(jsonEncode({'code': 0}))));
            if (!wsReady.isCompleted) wsReady.complete(ws);
          }
        });
      });

      final adapter = _RouterAdapter((options) {
        if (options.path.contains(ApiConstants.fingerprint)) {
          return {
            'code': 0,
            'data': {'b_3': 'buvid3', 'b_4': 'buvid4'},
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
        if (options.path.contains('getDanmuInfo')) {
          return {
            'code': 0,
            'data': {
              'token': 'tok',
              'host_list': [
                {'host': '127.0.0.1', 'wss_port': server.port},
              ],
            },
          };
        }
        if (options.path.contains('getInfoByRoom')) {
          return {
            'code': 0,
            'data': {
              'room_info': {
                'room_id': 123,
                'uid': 456,
                'title': '测试',
                'live_status': 1,
                'online': 164000, // legacy popularity, must be ignored
              },
              'watched_show': {'num': 672000, 'text_small': '67.2万'},
              'like_info_v3': {'total_likes': 280000},
            },
          };
        }
        if (options.path.contains('GetEmoticons')) {
          return {'code': 0, 'data': {'data': []}};
        }
        return {'code': 0, 'data': {}};
      });
      final client = BiliDioClient(
        cookies: await _loggedInCookies(),
        adapter: adapter,
      );
      addTearDown(client.close);
      final service = BiliLiveService(client);
      final session = LiveSession(service: service)
        ..socketConnector = (uri, headers) => WebSocket.connect(
          uri.replace(scheme: 'ws').toString(),
          headers: headers,
        );
      addTearDown(session.dispose);

      // Avoid creating a real mpv player during this unit test.
      session.room = const LiveRoom(
        roomId: 123,
        uid: 456,
        title: '测试',
        coverUrl: '',
        ownerName: '主播',
        ownerFace: '',
        areaName: 'CS2',
        parentAreaName: '网游',
        areaId: 86,
        parentAreaId: 2,
        online: 672000,
        onlineLabel: '67.2万',
        live: true,
      );
      // Trigger initial stats + websocket directly via retryDanmaku path and
      // the room-info refresh used on entry.
      session.roomStatsNotifier.value = const LiveRoomStats(
        watchedNum: 672000,
        watchedText: '67.2万',
        live: true,
      );
      await session.retryDanmaku();
      await session.refreshRoomInfoForTest();

      final ws = await wsReady.future.timeout(const Duration(seconds: 2));
      await Future<void>.delayed(const Duration(milliseconds: 120));

      // Initial stats: watched comes from watched_show; online must not use
      // room_info.online and stays hidden until ONLINE_RANK_COUNT arrives.
      final initial = session.roomStatsNotifier.value;
      expect(initial.watchedText, '67.2万');
      expect(initial.hasOnlineCount, isFalse);
      expect(initial.onlineCount, isNull);
      expect(initial.likeCount, 280000);
      expect(session.popularity, 0);

      void command(Map<String, Object?> payload) {
        ws.add(
          _encodeFrame(0, 5, utf8.encode(jsonEncode(payload))),
        );
      }

      command({
        'cmd': 'ONLINE_RANK_COUNT',
        'data': {
          'count': 1084,
          'count_text': '1084',
          'online_count': 20000,
          'online_count_text': '2万+',
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(session.roomStatsNotifier.value.onlineCountText, '2万+');
      expect(session.roomStatsNotifier.value.onlineCount, 20000);
      expect(session.roomStatsNotifier.value.watchedText, '67.2万');

      // High-energy count must not overwrite the existing online value.
      command({
        'cmd': 'ONLINE_RANK_COUNT',
        'data': {'count': 900, 'count_text': '900'},
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(session.roomStatsNotifier.value.onlineCountText, '2万+');

      // WATCHED_CHANGE updates only watchedText.
      command({
        'cmd': 'WATCHED_CHANGE',
        'data': {'num': 680000, 'text_small': '68.0万'},
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(session.roomStatsNotifier.value.watchedText, '68.0万');
      expect(session.roomStatsNotifier.value.onlineCountText, '2万+');

      // LIKE_INFO_V3_UPDATE updates only likeCount.
      command({
        'cmd': 'LIKE_INFO_V3_UPDATE',
        'data': {'click_count': 290000},
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(session.roomStatsNotifier.value.likeCount, 290000);
      expect(session.roomStatsNotifier.value.onlineCountText, '2万+');

      // Heartbeat opcode 3 popularity stays in the debug field only.
      // 0x00028068 = 163944 (decoded as big-endian uint32).
      ws.add(_encodeFrame(1, 3, [0, 2, 0x80, 0x68]));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(session.popularity, 163944);
      expect(session.roomStatsNotifier.value.onlineCountText, '2万+');
      expect(session.roomStatsNotifier.value.watchedText, '68.0万');
    },
  );
}
