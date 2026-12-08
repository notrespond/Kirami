import 'dart:convert';
import 'dart:typed_data';

import 'package:bilipure/core/content/bili_content_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _ReplyAdapter implements HttpClientAdapter {
  _ReplyAdapter(this.response);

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

Future<CookieService> _cookies({bool loggedIn = true}) async {
  final jar = CookieJar();
  if (loggedIn) {
    await jar.saveFromResponse(Uri.https('api.bilibili.com'), [
      Cookie('bili_jct', 'csrf-token')
        ..domain = '.bilibili.com'
        ..path = '/',
    ]);
  }
  return CookieService(jar);
}

void main() {
  test('sendComment posts oid, type, text and csrf', () async {
    final adapter = _ReplyAdapter({
      'code': 0,
      'data': {'rpid': 123456},
    });
    final client = BiliDioClient(cookies: await _cookies(), adapter: adapter);
    addTearDown(client.close);

    final rpid = await BiliContentService(client)
        .sendComment(aid: 42, message: '  新评论  ');

    expect(rpid, 123456);
    final request = adapter.requests.single;
    expect(request.uri.path, '/x/v2/reply/add');
    expect(request.method, 'POST');
    final fields = (request.data as Map).map(
      (key, value) => MapEntry('$key', '$value'),
    );
    expect(fields['oid'], '42');
    expect(fields['type'], '1');
    expect(fields['message'], '新评论');
    expect(fields['csrf'], 'csrf-token');
    expect(fields.containsKey('root'), isFalse);
    expect(fields.containsKey('parent'), isFalse);
  });

  test('sendComment carries root and parent for a reply', () async {
    final adapter = _ReplyAdapter({
      'code': 0,
      'data': {'rpid': 99},
    });
    final client = BiliDioClient(cookies: await _cookies(), adapter: adapter);
    addTearDown(client.close);

    await BiliContentService(client)
        .sendComment(aid: 7, message: '楼中楼', root: 11, parent: 22);

    final fields = (adapter.requests.single.data as Map).map(
      (key, value) => MapEntry('$key', '$value'),
    );
    expect(fields['root'], '11');
    expect(fields['parent'], '22');
  });

  test('sendComment rejects missing login and overlong text', () async {
    final adapter = _ReplyAdapter({
      'code': 0,
      'data': {'rpid': 1},
    });
    final client = BiliDioClient(
      cookies: await _cookies(loggedIn: false),
      adapter: adapter,
    );
    addTearDown(client.close);
    final service = BiliContentService(client);

    await expectLater(
      service.sendComment(aid: 1, message: '未登录'),
      throwsA(isA<StateError>()),
    );
    expect(adapter.requests, isEmpty);

    final longText = '弹' * 1001;
    await expectLater(
      service.sendComment(aid: 1, message: longText),
      throwsA(isA<StateError>()),
    );
    expect(adapter.requests, isEmpty);
  });
}
