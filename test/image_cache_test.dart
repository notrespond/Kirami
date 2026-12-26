import 'dart:convert';
import 'dart:io';

import 'package:bilipure/core/constants/api_constants.dart';
import 'package:bilipure/core/storage/image_cache.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _pixelPng =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8'
    '/x8AAwMCAO+/p9sAAAAASUVORK5CYII=';

void main() {
  late Directory root;
  late HttpServer server;
  late int requests;

  setUp(() async {
    await disposeBiliImageCachesForTesting();
    root = await Directory.systemTemp.createTemp('bilipure-image-cache-');
    requests = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requests++;
      request.response.headers.contentType = ContentType('image', 'png');
      request.response.add(base64Decode(_pixelPng));
      await request.response.close();
    });
    configureBiliImageCache(root);
  });

  tearDown(() async {
    await disposeBiliImageCachesForTesting();
    await server.close(force: true);
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('stores image bytes and metadata under the configured root', () async {
    final url = 'http://127.0.0.1:${server.port}/pixel.png';
    final file = await biliImageCacheManager.getSingleFile(
      url,
      headers: ApiConstants.headers,
    );

    expect(file.path, startsWith(p.join(root.path, biliImageCacheKey)));
    expect(await file.readAsBytes(), isNotEmpty);
    expect(
      File(p.join(root.path, 'image_cache_info.json')).existsSync(),
      isTrue,
    );
    final directory = await biliImageCacheDirectory();
    expect(directory.path, p.join(root.path, biliImageCacheKey));
  });

  test('Bangumi covers use the dedicated 30-day / 2500-entry cache', () async {
    expect(bangumiCoverCacheManager.config.cacheKey, bangumiCoverCacheKey);
    expect(
      bangumiCoverCacheManager.config.stalePeriod,
      const Duration(days: 30),
    );
    expect(bangumiCoverCacheManager.config.maxNrOfCacheObjects, 2500);

    final url = 'http://127.0.0.1:${server.port}/cover.png';
    final file = await bangumiCoverCacheManager.getSingleFile(
      url,
      headers: ApiConstants.headers,
    );
    expect(file.path, startsWith(p.join(root.path, bangumiCoverCacheKey)));
    expect(await file.readAsBytes(), isNotEmpty);
    expect(
      File(p.join(root.path, bangumiCoverCacheInfoFileName)).existsSync(),
      isTrue,
    );
    final directory = await bangumiCoverCacheDirectory();
    expect(directory.path, p.join(root.path, bangumiCoverCacheKey));
  });

  test('Bangumi cover cache survives a manager restart', () async {
    final url = 'http://127.0.0.1:${server.port}/cover-restart.png';
    final first = await bangumiCoverCacheManager.getSingleFile(
      url,
      headers: ApiConstants.headers,
    );
    final firstRequests = requests;
    expect(firstRequests, greaterThanOrEqualTo(1));

    await disposeBiliImageCachesForTesting();
    configureBiliImageCache(root);
    final second = await bangumiCoverCacheManager.getSingleFile(
      url,
      headers: ApiConstants.headers,
    );

    expect(second.path, first.path);
    expect(
      requests,
      firstRequests,
      reason: 'disk cache should answer without HTTP',
    );
  });

  test('retries transient failures with the 50/150/300ms schedule', () async {
    expect(imageCacheRetryDelays, const [
      Duration(milliseconds: 50),
      Duration(milliseconds: 150),
      Duration(milliseconds: 300),
    ]);

    var attempts = 0;
    final result = await retryImageCacheIo(() async {
      attempts++;
      if (attempts < 4) {
        throw const PathAccessException('probe', OSError('denied', 5));
      }
      return 'ok';
    }, delays: const [Duration.zero, Duration.zero, Duration.zero]);

    expect(result, 'ok');
    expect(attempts, 4);
  });

  test(
    'reports the path access error after the retries are exhausted',
    () async {
      var attempts = 0;
      await expectLater(
        retryImageCacheIo(() async {
          attempts++;
          throw const PathAccessException('probe', OSError('denied', 5));
        }, delays: const [Duration.zero, Duration.zero, Duration.zero]),
        throwsA(isA<PathAccessException>()),
      );
      expect(attempts, 4);
    },
  );

  test(
    'fallback cache directory is an app-specific writable subdirectory',
    () async {
      final appRoot = await Directory.systemTemp.createTemp(
        'bilipure-app-root-',
      );
      addTearDown(() async {
        if (await appRoot.exists()) await appRoot.delete(recursive: true);
      });

      final directory = await prepareFallbackImageCacheDirectory(
        providers: [() async => appRoot],
      );

      expect(
        directory.path,
        p.join(appRoot.path, fallbackImageCacheDirectoryName),
      );
      expect(directory.path, isNot(Directory.systemTemp.path));
      expect(await directory.exists(), isTrue);
      final probes = await directory
          .list()
          .where(
            (entity) => p.basename(entity.path).startsWith('.write-probe-'),
          )
          .toList();
      expect(probes, isEmpty);
    },
  );
}
