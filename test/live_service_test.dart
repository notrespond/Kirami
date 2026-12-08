import 'dart:convert';
import 'dart:typed_data';

import 'package:bilipure/core/live/bili_live_service.dart';
import 'package:bilipure/core/network/api_exception.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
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
    expect(fields['color'], '16777215');
    expect(fields['fontsize'], '25');
    expect(fields['mode'], '1');
    expect(fields['bubble'], '0');
    expect(fields['csrf'], 'csrf-token');
    expect(fields['csrf_token'], 'csrf-token');
    expect(int.tryParse(fields['rnd'] ?? ''), isNotNull);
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
