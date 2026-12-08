import 'dart:io';

import 'package:bilipure/features/anime/engine/anime_http_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer server;
  late String url;
  late int requests;
  late int responseStatus;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    url = 'http://127.0.0.1:${server.port}/page';
    requests = 0;
    responseStatus = 200;
    server.listen((request) async {
      requests++;
      final status = requests == 1 ? responseStatus : 200;
      request.response.statusCode = status;
      request.response.write(status == 200 ? 'ok' : 'error');
      await request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
  });

  test('retries once on HTTP 500', () async {
    responseStatus = 500;
    final response = await AnimeHttpClient().get(
      url,
      retries: 1,
      timeout: const Duration(seconds: 3),
    );
    expect(response.text, 'ok');
    expect(requests, 2);
  });

  test('retries once on HTTP 429', () async {
    responseStatus = 429;
    final response = await AnimeHttpClient().get(
      url,
      retries: 1,
      timeout: const Duration(seconds: 3),
    );
    expect(response.text, 'ok');
    expect(requests, 2);
  });

  test('does not retry HTTP 403', () async {
    responseStatus = 403;
    await expectLater(
      AnimeHttpClient().get(
        url,
        retries: 1,
        timeout: const Duration(seconds: 3),
      ),
      throwsA(
        isA<AnimeHttpException>()
            .having((error) => error.statusCode, 'statusCode', 403)
            .having((error) => error.retryable, 'retryable', isFalse)
            .having((error) => error.kind, 'kind', AnimeHttpErrorKind.httpStatus),
      ),
    );
    expect(requests, 1);
  });

  test('classifies request timeout as timeout kind', () async {
    final slowServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => slowServer.close(force: true));
    slowServer.listen((request) async {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      request.response.statusCode = 200;
      await request.response.close();
    });
    await expectLater(
      AnimeHttpClient().get(
        'http://127.0.0.1:${slowServer.port}/slow',
        timeout: const Duration(milliseconds: 80),
      ),
      throwsA(
        isA<AnimeHttpException>()
            .having((error) => error.kind, 'kind', AnimeHttpErrorKind.timeout)
            .having((error) => error.retryable, 'retryable', isTrue),
      ),
    );
  });
}
