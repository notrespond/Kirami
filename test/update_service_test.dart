import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bilipure/core/update/update_service.dart';
import 'package:bilipure/models/update_manifest.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _ManifestAdapter implements HttpClientAdapter {
  _ManifestAdapter(this.payload);

  final Map<String, Object?> payload;
  String? lastPath;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    lastPath = options.uri.toString();
    return ResponseBody.fromString(
      jsonEncode(payload),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _RoutingAdapter implements HttpClientAdapter {
  _RoutingAdapter({
    required this.manifestBodies,
    required this.downloadBytes,
    this.failUrls = const {},
    this.manifestContentType = 'application/json',
  });

  final Map<String, Map<String, Object?>> manifestBodies;
  final Uint8List downloadBytes;
  final Set<String> failUrls;
  final String manifestContentType;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    final url = options.uri.toString();
    if (failUrls.contains(url)) {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
        message: 'mock failure',
      );
    }
    final manifest = manifestBodies[url];
    if (manifest != null) {
      return ResponseBody.fromString(
        jsonEncode(manifest),
        200,
        headers: {
          Headers.contentTypeHeader: [manifestContentType],
        },
      );
    }
    return ResponseBody.fromBytes(
      downloadBytes,
      200,
      headers: {
        Headers.contentTypeHeader: ['application/octet-stream'],
        Headers.contentLengthHeader: ['${downloadBytes.length}'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  Dio dioWith(Map<String, Object?> body) {
    final dio = Dio();
    dio.httpClientAdapter = _ManifestAdapter(body);
    return dio;
  }

  Map<String, Object?> release({
    required String version,
    String channel = 'stable',
    int buildNumber = 0,
  }) => {
    'version': version,
    'date': '2026-11-19',
    'notes': ['更新说明'],
    'downloadUrl': 'https://example.com/PiliPure-$version.exe',
    'sha256':
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    'channel': channel,
    'buildNumber': buildNumber,
  };

  Future<UpdateCheckResult> check(
    UpdateService service, {
    String channel = 'stable',
    String currentVersion = '0.1.0',
    int currentBuildNumber = 1,
  }) => service.check(
    channel: channel,
    currentVersion: currentVersion,
    currentBuildNumber: currentBuildNumber,
  );

  test('unconfigured update source is reported honestly', () async {
    final service = BiliUpdateService(dio: dioWith(const {}));
    expect(service.configured, isFalse);
    expect(() => check(service), throwsA(isA<StateError>()));
  });

  test('non-HTTPS manifest url is not considered configured', () {
    final service = BiliUpdateService(
      dio: dioWith(const {}),
      primaryUrl: 'http://example.com/update.json',
    );
    expect(service.configured, isFalse);
  });

  test('reports an available newer stable release', () async {
    final adapter = _ManifestAdapter({
      'latest': release(version: '9.9.9'),
      'releases': [
        release(version: '9.9.9'),
        release(version: '9.8.0', channel: 'preview'),
      ],
    });
    final dio = Dio()..httpClientAdapter = adapter;
    final service = BiliUpdateService(
      dio: dio,
      primaryUrl: 'https://example.com/update.json',
    );
    expect(service.configured, isTrue);

    final result = await check(service);
    expect(result.available, isTrue);
    expect(result.release.version, '9.9.9');
    expect(result.manifest.releases, hasLength(2));
    expect(adapter.lastPath, 'https://example.com/update.json');
  });

  test('selects the requested channel', () async {
    final service = BiliUpdateService(
      dio: dioWith({
        'latest': release(version: '9.9.9'),
        'releases': [
          release(version: '9.9.9'),
          release(version: '9.8.0', channel: 'preview'),
        ],
      }),
      primaryUrl: 'https://example.com/update.json',
    );
    final result = await check(service, channel: 'preview');
    expect(result.release.channel, 'preview');
    expect(result.release.version, '9.8.0');
    expect(result.available, isTrue);
  });

  test('rejects manifests with an invalid download hash', () async {
    final bad = release(version: '9.9.9');
    bad['sha256'] = 'not-a-hash';
    final service = BiliUpdateService(
      dio: dioWith(bad),
      primaryUrl: 'https://example.com/update.json',
    );
    expect(() => check(service), throwsA(isA<FormatException>()));
  });

  test('rejects unsafe version strings', () async {
    final service = BiliUpdateService(
      dio: dioWith(release(version: '../9.9.9')),
      primaryUrl: 'https://example.com/update.json',
    );
    expect(() => check(service), throwsA(isA<FormatException>()));
  });

  test('rejects plain HTTP download urls for newer builds', () async {
    final bad = release(version: '9.9.9');
    bad['downloadUrl'] = 'http://example.com/app.exe';
    final service = BiliUpdateService(
      dio: dioWith(bad),
      primaryUrl: 'https://example.com/update.json',
    );
    expect(() => check(service), throwsA(isA<FormatException>()));
  });

  test('parses the flat latest.json schema', () {
    final manifest = UpdateManifest.fromJson({
      'version': '1.0.0',
      'buildNumber': 7,
      'releaseDate': '2026-11-30',
      'mandatory': true,
      'changelog': ['第一项', '第二项'],
      'downloadUrl': 'https://example.com/Kirami-Setup-1.0.0-x64.exe',
      'fallbackUrl':
          'https://github.com/owner/repo/releases/download/v1.0.0/x.exe',
      'sha256':
          'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      'fileSize': 123456,
    });
    expect(manifest.releases, hasLength(1));
    expect(manifest.latest.version, '1.0.0');
    expect(manifest.latest.buildNumber, 7);
    expect(manifest.latest.date, '2026-11-30');
    expect(manifest.latest.notes, ['第一项', '第二项']);
    expect(manifest.latest.mandatory, isTrue);
    expect(manifest.latest.fileSize, 123456);
    expect(manifest.latest.fallbackUrl, contains('github.com'));
  });

  test('parses structured sections, channel and release page', () {
    final manifest = UpdateManifest.fromJson({
      'version': '1.2.0',
      'buildNumber': 8,
      'channel': 'preview',
      'releaseDate': '2026-12-01',
      'highlights': '一行亮点',
      'sections': {
        'added': ['新增 A'],
        'improved': ['优化 B'],
        'fixed': ['修复 C'],
      },
      'downloadUrl': 'https://example.com/Kirami-Setup-1.2.0-x64.exe',
      'sha256':
          'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc',
      'releaseNotesUrl':
          'https://github.com/notrespond/pilipala-releases/releases/tag/v1.2.0',
    });
    final release = manifest.latest;
    expect(release.channel, 'preview');
    expect(release.highlights, '一行亮点');
    expect(release.hasSections, isTrue);
    expect(release.addedNotes, ['新增 A']);
    expect(release.improvedNotes, ['优化 B']);
    expect(release.fixedNotes, ['修复 C']);
    expect(release.notes, containsAll(['一行亮点', '新增 A', '优化 B', '修复 C']));
    expect(release.releaseNotesUrl, contains('/releases/tag/v1.2.0'));
  });

  test('compares semantic versions then build numbers', () {
    const release = UpdateRelease(
      version: '1.0.0',
      date: '',
      notes: [],
      downloadUrl: '',
      sha256: '',
      buildNumber: 5,
    );
    expect(
      isNewerRelease(release, currentVersion: '1.0.0', currentBuildNumber: 4),
      isTrue,
    );
    expect(
      isNewerRelease(release, currentVersion: '1.0.0', currentBuildNumber: 5),
      isFalse,
    );
    expect(
      isNewerRelease(release, currentVersion: '0.9.9', currentBuildNumber: 99),
      isTrue,
    );
    expect(
      isNewerRelease(
        const UpdateRelease(
          version: '0.9.9',
          date: '',
          notes: [],
          downloadUrl: '',
          sha256: '',
          buildNumber: 99,
        ),
        currentVersion: '1.0.0',
        currentBuildNumber: 1,
      ),
      isFalse,
    );
  });

  test('falls back to the mirror when the primary manifest fails', () async {
    const primary = 'https://primary.example.com/latest.json';
    const fallback = 'https://fallback.example.com/latest.json';
    final adapter = _RoutingAdapter(
      manifestBodies: {fallback: release(version: '9.9.9')},
      downloadBytes: Uint8List(0),
      failUrls: {primary},
      // GitHub assets are commonly served as octet-stream; the service must
      // decode the JSON bytes explicitly.
      manifestContentType: 'application/octet-stream',
    );
    final service = BiliUpdateService(
      dio: Dio()..httpClientAdapter = adapter,
      primaryUrl: primary,
      fallbackUrl: fallback,
    );
    final result = await check(service);
    expect(result.available, isTrue);
    expect(result.release.version, '9.9.9');
  });

  group('download verification', () {
    final payload = Uint8List.fromList(
      List<int>.generate(4096, (i) => i % 251),
    );
    final digest = sha256.convert(payload).toString();
    const version = '9.9.9';

    tearDown(() async {
      final dir = Directory(
        p.join(Directory.systemTemp.path, 'KiramiUpdate', version),
      );
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    UpdateRelease downloadable({
      String sha = '',
      String? fallbackUrl,
      int? fileSize,
    }) => UpdateRelease(
      version: version,
      date: '2026-11-30',
      notes: const [],
      downloadUrl:
          'https://primary.example.com/Kirami-Setup-$version-x64.exe',
      fallbackUrl:
          fallbackUrl ??
          'https://fallback.example.com/Kirami-Setup-$version-x64.exe',
      sha256: sha.isEmpty ? digest : sha,
      fileSize: fileSize ?? payload.length,
    );

    test('downloads, verifies and returns the installer path', () async {
      final service = BiliUpdateService(
        dio: Dio()
          ..httpClientAdapter = _RoutingAdapter(
            manifestBodies: const {},
            downloadBytes: payload,
          ),
        primaryUrl: 'https://example.com/update.json',
      );
      final progress = <double>[];
      final path = await service.download(
        downloadable(),
        onProgress: progress.add,
      );
      expect(File(path).existsSync(), isTrue);
      expect(await File(path).length(), payload.length);
      expect(progress.last, 1);
    });

    test('rejects a tampered SHA-256 and deletes the file', () async {
      final service = BiliUpdateService(
        dio: Dio()
          ..httpClientAdapter = _RoutingAdapter(
            manifestBodies: const {},
            downloadBytes: payload,
          ),
        primaryUrl: 'https://example.com/update.json',
      );
      final target = p.join(
        Directory.systemTemp.path,
        'KiramiUpdate',
        version,
        'Kirami-Setup-$version-x64.exe',
      );
      await expectLater(
        service.download(downloadable(sha: '0' * 64), onProgress: (_) {}),
        throwsA(isA<StateError>()),
      );
      expect(File(target).existsSync(), isFalse);
      expect(File('$target.part').existsSync(), isFalse);
    });

    test('rejects a truncated download by declared fileSize', () async {
      final service = BiliUpdateService(
        dio: Dio()
          ..httpClientAdapter = _RoutingAdapter(
            manifestBodies: const {},
            downloadBytes: payload,
          ),
        primaryUrl: 'https://example.com/update.json',
      );
      await expectLater(
        service.download(
          downloadable(fileSize: payload.length + 1),
          onProgress: (_) {},
        ),
        throwsA(isA<StateError>()),
      );
    });

    test(
      'retries through fallbackUrl when the primary download fails',
      () async {
        const primaryDownload =
            'https://primary.example.com/Kirami-Setup-$version-x64.exe';
        final service = BiliUpdateService(
          dio: Dio()
            ..httpClientAdapter = _RoutingAdapter(
              manifestBodies: const {},
              downloadBytes: payload,
              failUrls: {primaryDownload},
            ),
          primaryUrl: 'https://example.com/update.json',
        );
        final path = await service.download(downloadable(), onProgress: (_) {});
        expect(File(path).existsSync(), isTrue);
      },
    );

    test('reuses a verified cache and rejects a tampered cache', () async {
      final service = BiliUpdateService(
        dio: Dio()
          ..httpClientAdapter = _RoutingAdapter(
            manifestBodies: const {},
            downloadBytes: payload,
          ),
        primaryUrl: 'https://example.com/update.json',
      );
      final release = downloadable();
      final first = await service.download(release, onProgress: (_) {});
      expect(await service.cachedInstaller(release), first);
      final file = File(first);
      await file.writeAsBytes(payload.sublist(0, payload.length - 1));
      expect(await service.cachedInstaller(release), isNull);
      expect(file.existsSync(), isFalse);
    });

    test('preferFallback uses the mirror first', () async {
      final sources = <String>[];
      final service = BiliUpdateService(
        dio: Dio()
          ..httpClientAdapter = _RoutingAdapter(
            manifestBodies: const {},
            downloadBytes: payload,
          ),
        primaryUrl: 'https://example.com/update.json',
      );
      final path = await service.download(
        downloadable(),
        onProgress: (_) {},
        onSource: sources.add,
        preferFallback: true,
      );
      expect(sources.first, 'fallback');
      expect(File(path).existsSync(), isTrue);
    });

    test('cleans caches that are not newer than the running version', () async {
      final root = Directory(
        p.join(Directory.systemTemp.path, 'KiramiUpdate'),
      );
      final old = Directory(p.join(root.path, '9.9.8'))
        ..createSync(recursive: true);
      final current = Directory(p.join(root.path, '9.9.9'))
        ..createSync(recursive: true);
      final newer = Directory(p.join(root.path, '9.9.10'))
        ..createSync(recursive: true);
      File(p.join(old.path, 'a.txt')).writeAsStringSync('old');
      File(p.join(current.path, 'a.txt')).writeAsStringSync('current');
      File(p.join(newer.path, 'a.txt')).writeAsStringSync('newer');
      final service = BiliUpdateService(
        dio: Dio(),
        primaryUrl: 'https://example.com/update.json',
      );
      await service.cleanupStaleCache(currentVersion: '9.9.9');
      expect(old.existsSync(), isFalse);
      expect(current.existsSync(), isFalse);
      expect(newer.existsSync(), isTrue);
      await newer.delete(recursive: true);
    });

    test('honours a pre-cancelled download token', () async {
      final token = CancelToken()..cancel('test');
      final service = BiliUpdateService(
        dio: Dio()
          ..httpClientAdapter = _RoutingAdapter(
            manifestBodies: const {},
            downloadBytes: payload,
          ),
        primaryUrl: 'https://example.com/update.json',
      );
      await expectLater(
        service.download(
          downloadable(),
          onProgress: (_) {},
          cancelToken: token,
        ),
        throwsA(isA<DioException>()),
      );
    });
  });
}
