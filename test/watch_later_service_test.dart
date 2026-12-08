import 'dart:convert';
import 'dart:typed_data';

import 'package:bilipure/core/constants/api_constants.dart';
import 'package:bilipure/core/content/watch_later_service.dart';
import 'package:bilipure/core/network/api_exception.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/models/watch_later_item.dart';
import 'package:bilipure/providers/watch_later_provider.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _WatchLaterAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final data = switch (options.path) {
      ApiConstants.watchLater => {
        'list': [
          {
            'aid': 1,
            'bvid': 'BV1xx411c7mD',
            'title': '稍后再看',
            'pic': '//i0.hdslb.com/c.jpg',
            'owner': {'name': 'UP'},
            'duration': 60,
            'progress': 10,
            'stat': {'view': 100},
          },
          {'aid': 2, 'bvid': '', 'title': '不可播放', 'duration': 0},
        ],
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

Future<BiliDioClient> _client({required bool withCsrf}) async {
  final cookies = CookieService(CookieJar());
  if (withCsrf) {
    await cookies.jar.saveFromResponse(Uri.https('api.bilibili.com'), [
      Cookie('bili_jct', 'csrf-token')
        ..domain = '.bilibili.com'
        ..path = '/',
    ]);
  }
  return BiliDioClient(cookies: cookies, adapter: _WatchLaterAdapter());
}

void main() {
  test('lists playable watch later items and sends CSRF writes', () async {
    final client = await _client(withCsrf: true);
    addTearDown(client.close);
    final adapter = client.dio.httpClientAdapter as _WatchLaterAdapter;
    final service = BiliWatchLaterService(client);

    final items = await service.list();
    expect(items, hasLength(1));
    expect(items.single.bvid, 'BV1xx411c7mD');
    expect(adapter.requests.single.path, ApiConstants.watchLater);

    await service.add(1);
    expect(adapter.requests.last.path, ApiConstants.watchLaterAdd);
    expect(adapter.requests.last.method, 'POST');
    expect(adapter.requests.last.data, containsPair('aid', 1));
    expect(adapter.requests.last.data, containsPair('csrf', 'csrf-token'));

    await service.remove(1);
    expect(adapter.requests.last.path, ApiConstants.watchLaterDel);

    await service.clear();
    expect(adapter.requests.last.path, ApiConstants.watchLaterClear);
  });

  test('adds by bvid when the card only carries a BV id', () async {
    final client = await _client(withCsrf: true);
    addTearDown(client.close);
    final adapter = client.dio.httpClientAdapter as _WatchLaterAdapter;
    final service = BiliWatchLaterService(client);

    await service.add(0, bvid: 'BV1GJ411x7h7');
    final request = adapter.requests.single;
    expect(request.path, ApiConstants.watchLaterAdd);
    final data = request.data as Map;
    expect(data['bvid'], 'BV1GJ411x7h7');
    expect(data.containsKey('aid'), isFalse);
    expect(data['csrf'], 'csrf-token');
  });

  test('prefers bvid for add when both ids are available', () async {
    final client = await _client(withCsrf: true);
    addTearDown(client.close);
    final adapter = client.dio.httpClientAdapter as _WatchLaterAdapter;
    final service = BiliWatchLaterService(client);

    await service.add(123, bvid: 'BV1GJ411x7h7');
    final request = adapter.requests.single;
    final data = request.data as Map;
    expect(data['bvid'], 'BV1GJ411x7h7');
    expect(data.containsKey('aid'), isFalse);
    expect(
      request.headers[Headers.contentTypeHeader]?.toString(),
      contains(Headers.formUrlEncodedContentType),
    );
  });

  test('resolves a numeric aid for del when only a BV id is available', () async {
    final client = await _client(withCsrf: true);
    addTearDown(client.close);
    final adapter = client.dio.httpClientAdapter as _WatchLaterAdapter;
    final service = BiliWatchLaterService(client);

    await service.remove(0, bvid: 'BV17x411w7KC');
    final request = adapter.requests.single;
    final data = request.data as Map;
    expect(data['aid'], 170001);
    expect(data.containsKey('bvid'), isFalse);
    expect(data['csrf'], 'csrf-token');
  });

  test('refuses to delete when the BV id cannot be resolved', () async {
    final client = await _client(withCsrf: true);
    addTearDown(client.close);
    final adapter = client.dio.httpClientAdapter as _WatchLaterAdapter;
    final service = BiliWatchLaterService(client);

    expect(
      () => service.remove(0, bvid: 'BV1000000000'),
      throwsA(isA<StateError>()),
    );
    expect(adapter.requests, isEmpty);
  });

  test('writes fail honestly when not signed in', () async {
    final client = BiliDioClient(
      cookies: CookieService(CookieJar()),
      adapter: _WatchLaterAdapter(),
    );
    addTearDown(client.close);
    final service = BiliWatchLaterService(client);
    expect(() => service.add(1), throwsA(isA<StateError>()));
    expect(() => service.add(0), throwsA(isA<StateError>()));
    expect(() => service.clear(), throwsA(isA<StateError>()));
  });

  test('retries transient connection error and falls back from bvid to aid on -400', () async {
    final cookies = CookieService(CookieJar());
    await cookies.jar.saveFromResponse(Uri.https('api.bilibili.com'), [
      Cookie('bili_jct', 'csrf-token')
        ..domain = '.bilibili.com'
        ..path = '/',
    ]);
    final flaky = _FlakyWatchLaterAdapter();
    final client = BiliDioClient(cookies: cookies, adapter: flaky);
    addTearDown(client.close);
    final service = BiliWatchLaterService(client);

    await service.add(170001, bvid: 'BV17x411w7KC');
    expect(flaky.addAttempts, 3);
    expect((flaky.lastData as Map)['aid'], 170001);
    expect((flaky.lastData as Map).containsKey('bvid'), isFalse);
  });

  test('WatchLaterController preserves added video if list refresh fails or lags', () async {
    final fakeService = _LaggingWatchLaterService();
    final container = ProviderContainer(
      overrides: [
        watchLaterServiceProvider.overrideWith((ref) async => fakeService),
      ],
    );
    addTearDown(container.dispose);

    await container.read(watchLaterProvider.future);
    await container
        .read(watchLaterProvider.notifier)
        .add(42, bvid: 'BV1xx411c7mD', title: '测试稍后再看');

    final items = container.read(watchLaterProvider).asData?.value ?? const [];
    expect(items.any((e) => e.bvid == 'BV1xx411c7mD'), isTrue);
    expect(fakeService.addCalls, 1);

    // Also verify friendly message on 90001 full list error.
    fakeService.throwFull = true;
    await expectLater(
      () => container.read(watchLaterProvider.notifier).add(99, bvid: 'BV1FULL00000'),
      throwsA(
        isA<BiliApiException>().having((e) => e.code, 'code', 90001),
      ),
    );
  });
}

class _FlakyWatchLaterAdapter implements HttpClientAdapter {
  int addAttempts = 0;
  Object? lastData;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    addAttempts++;
    lastData = options.data;
    if (addAttempts == 1) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'stale keep-alive reset',
      );
    }
    if (addAttempts == 2) {
      return ResponseBody.fromString(
        jsonEncode({'code': -400, 'message': '请求错误'}),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    }
    return ResponseBody.fromString(
      jsonEncode({'code': 0, 'message': '0', 'data': {}}),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _LaggingWatchLaterService implements WatchLaterService {
  int addCalls = 0;
  bool throwFull = false;

  @override
  Future<void> add(int aid, {String bvid = ''}) async {
    if (throwFull) throw BiliApiException(90001, '稍后再看列表已满（最多 100 个）');
    addCalls++;
  }

  @override
  Future<void> clear() async {}

  @override
  Future<List<WatchLaterItem>> list() async => const [];

  @override
  Future<void> remove(int aid, {String bvid = ''}) async {}
}
