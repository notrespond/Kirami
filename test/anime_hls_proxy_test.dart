import 'dart:convert';
import 'dart:io';

import 'package:bilipure/features/anime/engine/anime_http_client.dart';
import 'package:bilipure/features/anime/engine/anime_playlist_snapshot.dart';
import 'package:bilipure/features/anime/engine/hls_ad_filter_proxy.dart';
import 'package:bilipure/features/anime/models/anime_stream_models.dart';
import 'package:flutter_test/flutter_test.dart';

String _legacyPlaylist() => [
  '#EXTM3U',
  '#EXT-X-VERSION:3',
  '#EXT-X-TARGETDURATION:8',
  '#EXTINF:4.0,',
  'a.ts',
  '#EXTINF:5.5,',
  'b.ts',
  '',
].join('\n');

String _mediaPlaylist({required bool ad}) {
  final buffer = StringBuffer()
    ..writeln('#EXTM3U')
    ..writeln('#EXT-X-VERSION:3')
    ..writeln('#EXT-X-PLAYLIST-TYPE:VOD')
    ..writeln('#EXT-X-TARGETDURATION:8');
  for (var index = 0; index < 3; index++) {
    buffer
      ..writeln('#EXTINF:4.0,')
      ..writeln('main-a-$index.ts');
  }
  if (ad) {
    buffer.writeln('#EXT-X-DISCONTINUITY');
    for (var index = 0; index < 5; index++) {
      buffer
        ..writeln('#EXTINF:3.926,')
        ..writeln('ad-$index.ts');
    }
  }
  buffer.writeln('#EXT-X-DISCONTINUITY');
  for (var index = 0; index < 2; index++) {
    buffer
      ..writeln('#EXTINF:5.0,')
      ..writeln('main-b-$index.ts');
  }
  buffer.writeln('#EXT-X-ENDLIST');
  return buffer.toString();
}

Future<String> _get(String url) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(Uri.parse(url));
    final response = await request.close();
    return await response.transform(utf8.decoder).join();
  } finally {
    client.close(force: true);
  }
}

void main() {
  late HttpServer server;
  late String origin;
  late String masterUrl;
  late Map<String, int> hits;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    origin = 'http://127.0.0.1:${server.port}';
    masterUrl = '$origin/index.m3u8';
    hits = <String, int>{};
    server.listen((request) async {
      final path = request.uri.path;
      hits[path] = (hits[path] ?? 0) + 1;
      if (path == '/index.m3u8') {
        request.response.write(
          '#EXTM3U\n'
          '#EXT-X-STREAM-INF:PROGRAM-ID=1,BANDWIDTH=800000,RESOLUTION=1080x608\n'
          'v.m3u8\n',
        );
      } else if (path == '/clean-master.m3u8') {
        request.response.write(
          '#EXTM3U\n'
          '#EXT-X-STREAM-INF:PROGRAM-ID=1,BANDWIDTH=900000,RESOLUTION=1080x608\n'
          'clean.m3u8\n',
        );
      } else if (path == '/v.m3u8') {
        request.response.write(_mediaPlaylist(ad: true));
      } else if (path == '/clean.m3u8') {
        request.response.write(_mediaPlaylist(ad: false));
      } else if (path == '/enc.m3u8') {
        request.response.write(
          '#EXTM3U\n'
          '#EXT-X-VERSION:3\n'
          '#EXT-X-PLAYLIST-TYPE:VOD\n'
          '#EXT-X-TARGETDURATION:8\n'
          '#EXT-X-KEY:METHOD=AES-128,URI="key.bin"\n'
          '#EXTINF:4.0,\n'
          'main-0.ts\n'
          '#EXT-X-ENDLIST\n',
        );
      } else if (path == '/legacy.m3u8') {
        request.response.write(_legacyPlaylist());
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
      await request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
  });

  AnimeResolvedStream stream(String url) => AnimeResolvedStream(
    url: url,
    kind: AnimeStreamKind.hls,
    headers: const {'User-Agent': 'test'},
  );

  test('serves a filtered master and variant through loopback', () async {
    final result = await HlsAdFilterProxy.prepare(
      stream: stream(masterUrl),
      client: AnimeHttpClient(),
      enabled: true,
    );
    addTearDown(() => result.proxy?.dispose());

    expect(result.proxied, isTrue);
    expect(result.skipped, const Duration(milliseconds: 19630));
    expect(result.knownDuration, const Duration(seconds: 22));

    final master = await _get(result.url);
    final variant = RegExp(r'http://127\.0\.0\.1:\d+/[^/]+/v/0\.m3u8')
        .firstMatch(master)
        ?.group(0);
    expect(variant, isNotNull);

    final filtered = await _get(variant!);
    expect(filtered, contains('main-a-0.ts'));
    expect(filtered, contains('main-b-1.ts'));
    expect(filtered, isNot(contains('ad-0.ts')));
    expect(filtered, contains('$origin/main-a-0.ts'));
    expect(filtered, contains('$origin/main-b-1.ts'));
  });

  test('still serves the playlist when ad filtering is off', () async {
    final result = await HlsAdFilterProxy.prepare(
      stream: stream(masterUrl),
      client: AnimeHttpClient(),
      enabled: false,
    );
    addTearDown(() => result.proxy?.dispose());

    expect(result.proxied, isTrue);
    expect(result.skipped, Duration.zero);
    // Ad filtering is off, so the delivered playlist (and its duration)
    // still contains the ad block.
    expect(result.knownDuration, const Duration(milliseconds: 41630));

    final master = await _get(result.url);
    final variant = RegExp(r'http://127\.0\.0\.1:\d+/[^/]+/v/0\.m3u8')
        .firstMatch(master)
        ?.group(0);
    expect(variant, isNotNull);
    final delivered = await _get(variant!);
    expect(delivered, contains('ad-0.ts'));
    expect(delivered, contains('$origin/ad-0.ts'));
  });

  test('serves a clean VOD playlist locally without a redirect', () async {
    final result = await HlsAdFilterProxy.prepare(
      stream: stream('$origin/clean-master.m3u8'),
      client: AnimeHttpClient(),
      enabled: true,
    );
    addTearDown(() => result.proxy?.dispose());

    expect(result.proxied, isTrue);
    expect(result.knownDuration, const Duration(seconds: 22));
    // prepare() already probed the variant once.
    expect(hits['/clean.m3u8'], 1);

    final master = await _get(result.url);
    final variant = RegExp(r'http://127\.0\.0\.1:\d+/[^/]+/v/0\.m3u8')
        .firstMatch(master)
        ?.group(0);
    expect(variant, isNotNull);
    final delivered = await _get(variant!);
    expect(hits['/clean.m3u8'], 1, reason: 'clean variant is served locally');
    expect(delivered, contains('#EXT-X-PLAYLIST-TYPE:VOD'));
    expect(delivered, contains('$origin/main-a-0.ts'));
  });

  test('prefetched playlist snapshot skips the first CDN requests', () async {
    final source = stream(masterUrl);
    final snapshot = await AnimePlaylistPrefetcher.fetch(
      stream: source,
      client: AnimeHttpClient(),
    );
    expect(snapshot, isNotNull);
    hits.clear();

    final result = await HlsAdFilterProxy.prepare(
      stream: source,
      client: AnimeHttpClient(),
      enabled: true,
      snapshot: snapshot,
    );
    addTearDown(() => result.proxy?.dispose());
    expect(result.proxied, isTrue);
    expect(hits['/index.m3u8'], isNull);
    expect(hits['/v.m3u8'], isNull);

    final master = await _get(result.url);
    final variant = RegExp(r'http://127\.0\.0\.1:\d+/[^/]+/v/0\.m3u8')
        .firstMatch(master)
        ?.group(0);
    expect(variant, isNotNull);
    final delivered = await _get(variant!);
    expect(delivered, contains('main-a-0.ts'));
    expect(delivered, isNot(contains('ad-0.ts')));
    expect(hits['/v.m3u8'], isNull);
  });

  test('turns a relative AES-128 key URI into an absolute URL', () async {
    final result = await HlsAdFilterProxy.prepare(
      stream: stream('$origin/enc.m3u8'),
      client: AnimeHttpClient(),
      enabled: true,
    );
    addTearDown(() => result.proxy?.dispose());

    expect(result.proxied, isTrue);
    final delivered = await _get(result.url);
    expect(delivered, contains('URI="$origin/key.bin"'));
    expect(delivered, contains('$origin/main-0.ts'));
  });

  test('completes VOD tags even when ad filtering is disabled', () async {
    final result = await HlsAdFilterProxy.prepare(
      stream: stream('$origin/legacy.m3u8'),
      client: AnimeHttpClient(),
      enabled: false,
    );
    addTearDown(() => result.proxy?.dispose());

    expect(result.proxied, isTrue);
    expect(result.knownDuration, const Duration(milliseconds: 9500));

    final filtered = await _get(result.url);
    expect(filtered, contains('#EXT-X-PLAYLIST-TYPE:VOD'));
    expect(filtered, contains('#EXT-X-ENDLIST'));
    expect(filtered, contains('$origin/a.ts'));
    expect(filtered, contains('$origin/b.ts'));
  });

  test('handles a media playlist without a master', () async {
    final result = await HlsAdFilterProxy.prepare(
      stream: stream('$origin/v.m3u8'),
      client: AnimeHttpClient(),
      enabled: true,
    );
    addTearDown(() => result.proxy?.dispose());
    expect(result.proxied, isTrue);
    expect(result.knownDuration, const Duration(seconds: 22));

    final filtered = await _get(result.url);
    expect(filtered, isNot(contains('ad-0.ts')));
    expect(filtered, contains('$origin/main-a-0.ts'));
  });
}
