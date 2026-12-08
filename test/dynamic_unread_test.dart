import 'dart:convert';
import 'dart:typed_data';

import 'package:bilipure/core/constants/api_constants.dart';
import 'package:bilipure/core/content/bili_dynamic_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _UnreadAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      jsonEncode({
        'code': 0,
        'message': '0',
        'data': {'new_num': 7, 'update_num': 2},
      }),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('reads the account-wide dynamic unread count', () async {
    final adapter = _UnreadAdapter();
    final client = BiliDioClient(
      cookies: CookieService(CookieJar()),
      adapter: adapter,
    );
    addTearDown(client.close);
    final service = BiliDynamicService(client);

    expect(await service.unreadCount(42), 7);
    final request = adapter.requests.single;
    expect(request.path, ApiConstants.dynamicUnread);
    expect(request.queryParameters['uid'], 42);
    expect(request.queryParameters['type'], 268435455);
    expect(request.queryParameters['rsp_type'], 1);
    expect(request.headers['Referer'], 'https://t.bilibili.com/');
  });

  test('does not request an unread count without a valid UID', () async {
    final adapter = _UnreadAdapter();
    final client = BiliDioClient(
      cookies: CookieService(CookieJar()),
      adapter: adapter,
    );
    addTearDown(client.close);
    expect(await BiliDynamicService(client).unreadCount(0), 0);
    expect(adapter.requests, isEmpty);
  });
}
