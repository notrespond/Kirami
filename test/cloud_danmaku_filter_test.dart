import 'dart:convert';
import 'dart:typed_data';

import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _FilterAdapter implements HttpClientAdapter {
  _FilterAdapter({this.payload, this.code = 0});

  final Map<String, dynamic>? payload;
  final int code;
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
        'code': code,
        'message': code == 0 ? '0' : '未登录',
        'data': payload ?? const {},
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
  Future<BiliPlaybackService> serviceFor(_FilterAdapter adapter) async {
    final client = BiliDioClient(
      cookies: CookieService(CookieJar()),
      adapter: adapter,
    );
    addTearDown(client.close);
    return BiliPlaybackService(client);
  }

  test('reads the singular rule array and maps all three types', () async {
    final adapter = _FilterAdapter(
      payload: {
        'rule': [
          {'id': 1, 'type': 0, 'filter': '剧透'},
          {'id': 2, 'type': 1, 'filter': r'^\d{3,}$'},
          {'id': 3, 'type': 2, 'filter': 'hash123'},
        ],
      },
    );
    final rules = await (await serviceFor(adapter)).fetchCloudFilterRules();
    expect(rules, hasLength(3));
    expect(rules[0].type, 0);
    expect(rules[0].value, '剧透');
    expect(rules[1].type, 1);
    expect(rules[2].type, 2);
    expect(rules[2].value, 'hash123');
  });

  test('falls back to legacy rules/list keys', () async {
    final legacy = _FilterAdapter(
      payload: {
        'rules': [
          {'id': 1, 'type': 0, 'filter': 'old'},
        ],
      },
    );
    expect(
      await (await serviceFor(legacy)).fetchCloudFilterRules(),
      hasLength(1),
    );
    final list = _FilterAdapter(
      payload: {
        'list': [
          {'id': 1, 'type': 1, 'filter': 'x'},
        ],
      },
    );
    expect(
      await (await serviceFor(list)).fetchCloudFilterRules(),
      hasLength(1),
    );
  });

  test('surfaces -101 instead of pretending the cloud list is empty', () async {
    final adapter = _FilterAdapter(code: -101);
    await expectLater(
      (await serviceFor(adapter)).fetchCloudFilterRules(),
      throwsA(isA<Object>()),
    );
  });

  test('returns an empty list only for a real empty rule array', () async {
    final adapter = _FilterAdapter(payload: {'rule': []});
    expect(await (await serviceFor(adapter)).fetchCloudFilterRules(), isEmpty);
    expect(adapter.requests.single.path, '/x/dm/filter/user');
  });
}
