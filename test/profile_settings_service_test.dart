import 'dart:convert';
import 'dart:typed_data';

import 'package:bilipure/core/constants/api_constants.dart';
import 'package:bilipure/core/content/profile_settings_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/models/profile_privacy.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _SettingsAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  bool returnNoChange = true;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    var code = 0;
    String message = 'OK';
    Object? data;
    switch (options.path) {
      case ApiConstants.spacePrivacy:
        data = {
          'fav_video': 1,
          'bangumi': 0,
          'groups': 1,
          'likes_video': 0,
          'coins_video': 1,
          'played_game': 0,
        };
      case ApiConstants.historyShadow:
        data = false;
      case ApiConstants.spacePrivacyModify:
        if (returnNoChange) {
          code = -304;
          message = '木有改动';
        }
      case ApiConstants.historyShadowSet:
      case ApiConstants.signUpdate:
        data = null;
    }
    return ResponseBody.fromString(
      jsonEncode({'code': code, 'message': message, 'data': data}),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<BiliProfileSettingsService> _service(_SettingsAdapter adapter) async {
  final jar = CookieJar();
  await jar.saveFromResponse(Uri.https('api.bilibili.com'), [
    Cookie('bili_jct', 'csrf-token')
      ..domain = '.bilibili.com'
      ..path = '/',
  ]);
  final client = BiliDioClient(cookies: CookieService(jar), adapter: adapter);
  addTearDown(client.close);
  return BiliProfileSettingsService(client);
}

void main() {
  test('parses privacy 1=public / 0=hidden and reads history shadow', () async {
    final adapter = _SettingsAdapter();
    final service = await _service(adapter);

    final privacy = await service.privacy();
    expect(privacy.valueOf(ProfilePrivacyField.favVideo), isTrue);
    expect(privacy.valueOf(ProfilePrivacyField.bangumi), isFalse);
    expect(privacy.valueOf(ProfilePrivacyField.groups), isTrue);
    expect(privacy.valueOf(ProfilePrivacyField.coinsVideo), isTrue);
    expect(privacy.valueOf(ProfilePrivacyField.playedGame), isFalse);

    expect(await service.historyShadow(), isFalse);
  });

  test('updates privacy with CSRF and treats -304 as no-op', () async {
    final adapter = _SettingsAdapter();
    final service = await _service(adapter);

    await service.updatePrivacy(
      field: ProfilePrivacyField.favVideo,
      value: false,
    );

    final request = adapter.requests.singleWhere(
      (item) => item.path == ApiConstants.spacePrivacyModify,
    );
    expect(request.data['field'], 'fav_video');
    expect(request.data['value'], 0);
    expect(request.data['csrf'], 'csrf-token');
  });

  test('sets history shadow and signature with CSRF', () async {
    final adapter = _SettingsAdapter();
    final service = await _service(adapter);

    await service.setHistoryShadow(true);
    await service.updateSignature('新的签名');

    final shadow = adapter.requests.singleWhere(
      (item) => item.path == ApiConstants.historyShadowSet,
    );
    expect(shadow.data['switch'], 'true');
    expect(shadow.data['csrf'], 'csrf-token');
    final sign = adapter.requests.singleWhere(
      (item) => item.path == ApiConstants.signUpdate,
    );
    expect(sign.data['user_sign'], '新的签名');
    expect(sign.data['csrf'], 'csrf-token');
  });

  test('rejects a signature longer than 70 characters', () async {
    final adapter = _SettingsAdapter();
    final service = await _service(adapter);
    await expectLater(
      service.updateSignature('字' * 71),
      throwsA(isA<StateError>()),
    );
    expect(
      adapter.requests.where(
        (item) => item.path == ApiConstants.signUpdate,
      ),
      isEmpty,
    );
  });
}
