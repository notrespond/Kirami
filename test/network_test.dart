import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bilipure/core/constants/api_constants.dart';
import 'package:bilipure/core/network/api_exception.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class RecordingAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  int apiCode = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final response = switch (options.path) {
      ApiConstants.fingerprint => {
        'code': 0,
        'data': {'b_3': 'test-device-buvid', 'b_4': 'test-device-buvid4'},
      },
      ApiConstants.navigation => {
        'code': -101,
        'data': {
          'wbi_img': {
            'img_url': 'https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png',
            'sub_url': 'https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png',
          },
        },
      },
      _ => {
        'code': apiCode,
        'message': 'test error',
        'data': {'items': []},
      },
    };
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

void main() {
  late Directory directory;
  setUp(
    () async => directory = await Directory.systemTemp.createTemp(
      'bilipure-network-test-',
    ),
  );
  tearDown(() async => directory.delete(recursive: true));

  test(
    'initializes one device and signs parallel requests with anonymous nav',
    () async {
      final cookies = await CookieService.create(directory: directory);
      final adapter = RecordingAdapter();
      final client = BiliDioClient(cookies: cookies, adapter: adapter);
      addTearDown(client.close);
      await Future.wait([client.initialize(), client.initialize()]);
      await client.getData(
        ApiConstants.recommendedFeed,
        parameters: {'ps': 1, 'keyword': 'a b'},
        wbi: true,
      );
      expect(
        adapter.requests.where((r) => r.path == ApiConstants.fingerprint),
        hasLength(1),
      );
      expect(
        adapter.requests.where((r) => r.path == ApiConstants.navigation),
        hasLength(1),
      );
      final request = adapter.requests.last;
      expect(request.headers['Referer'], ApiConstants.referer);
      expect(request.headers['User-Agent'], ApiConstants.userAgent);
      expect(request.headers['cookie'], contains('buvid3=test-device-buvid'));
      expect(request.uri.queryParameters['w_rid'], matches(r'^[a-f0-9]{32}$'));
      expect(request.uri.toString(), contains('keyword=a%20b'));
      final restored = await CookieService.create(directory: directory);
      expect(
        await restored.read('buvid3', uri: Uri.https('passport.bilibili.com')),
        'test-device-buvid',
      );
      expect(await restored.read('buvid4'), 'test-device-buvid4');
      expect(
        await restored.headersFor(Uri.https('unrelated.example')),
        isEmpty,
      );
      expect(
        await client.streamHeaders(Uri.https('video.example')),
        containsPair('Referer', ApiConstants.referer),
      );
    },
  );

  test('propagates business errors without accepting fake success', () async {
    final adapter = RecordingAdapter()..apiCode = -412;
    final client = BiliDioClient(
      cookies: await CookieService.create(directory: directory),
      adapter: adapter,
    );
    addTearDown(client.close);
    await expectLater(
      client.getData('/test'),
      throwsA(isA<BiliApiException>().having((e) => e.code, 'code', -412)),
    );
  });

  test('reuses persisted device cookie after a restart', () async {
    final cookies = await CookieService.create(directory: directory);
    await cookies.saveBuvid3('persisted-device');
    await cookies.saveBuvid4('persisted-device-4');
    final adapter = RecordingAdapter();
    final client = BiliDioClient(
      cookies: await CookieService.create(directory: directory),
      adapter: adapter,
    );
    addTearDown(client.close);
    await client.initialize();
    expect(
      adapter.requests.any((r) => r.path == ApiConstants.fingerprint),
      isFalse,
    );
  });

  test(
    'falls back to a writable directory when the preferred path is denied',
    () async {
      final fallback = Directory('${directory.path}/fallback');
      final cookies = await CookieService.create(
        rootProviders: [
          () async => throw const FileSystemException(
            'Creation failed',
            r'C:\Users\example\AppData\Roaming\com.bilipure',
          ),
          () async => fallback,
        ],
      );
      await cookies.saveBuvid3('fallback-device');
      final restored = await CookieService.create(
        rootProviders: [
          () async => throw const FileSystemException('Creation failed'),
          () async => fallback,
        ],
      );
      expect(await restored.read('buvid3'), 'fallback-device');
      expect(Directory('${fallback.path}/cookies').existsSync(), isTrue);
    },
  );

  test(
    'reports a clear file-system failure only when every root is unusable',
    () async {
      await expectLater(
        CookieService.create(
          rootProviders: [
            () async => throw const FileSystemException('denied-A'),
            () async => throw const FileSystemException('denied-B'),
          ],
        ),
        throwsA(
          isA<FileSystemException>().having(
            (error) => error.message,
            'message',
            contains('无法创建可写的本地数据目录'),
          ),
        ),
      );
    },
  );
}
