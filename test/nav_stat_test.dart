import 'dart:convert';
import 'dart:typed_data';

import 'package:bilipure/core/auth/auth_service.dart';
import 'package:bilipure/core/constants/api_constants.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/models/account.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _StatAdapter implements HttpClientAdapter {
  final paths = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    paths.add(path);
    final data = switch (path) {
      ApiConstants.navStat => {
        'following': 543,
        'follower': 25,
        'dynamic_count': 2,
        'fans_effect': 0,
      },
      _ => <String, Object?>{},
    };
    return ResponseBody.fromString(
      jsonEncode({'code': 0, 'message': '0', 'data': data}),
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
  test('nav/stat maps following, follower and dynamic_count', () async {
    final adapter = _StatAdapter();
    final client = BiliDioClient(
      cookies: CookieService(CookieJar()),
      adapter: adapter,
    );
    addTearDown(client.close);
    final stats = await AuthService(client).stats();
    expect(stats.following, 543);
    expect(stats.followers, 25);
    expect(stats.dynamicCount, 2);
    expect(adapter.paths, contains(ApiConstants.navStat));
  });

  test('nav payload exposes the senior-member flag', () {
    final account = Account.fromNavigation({
      'isLogin': true,
      'mid': 444654365,
      'uname': '稀史莱姆',
      'face': '//i0.hdslb.com/face.jpg',
      'money': 18,
      'level_info': {'current_level': 6, 'current_exp': 1, 'next_exp': 2},
      'vip': {'type': 2, 'status': 1},
      'is_senior_member': 1,
      'dynamic_count': 2,
    });
    expect(account, isNotNull);
    expect(account!.isSeniorMember, isTrue);
    expect(account.dynamicCount, 2);
    expect(account.avatarUrl, startsWith('https://'));
  });
}
