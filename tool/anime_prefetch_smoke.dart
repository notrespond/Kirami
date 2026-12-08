import 'dart:convert';
import 'dart:io';

import 'package:bilipure/features/anime/engine/anime_http_client.dart';
import 'package:bilipure/features/anime/engine/anime_source_parser.dart';
import 'package:bilipure/features/anime/engine/hls_ad_filter_proxy.dart';
import 'package:bilipure/features/anime/models/anime_source.dart';
import 'package:bilipure/features/anime/models/anime_stream_models.dart';
import 'package:flutter_test/flutter_test.dart';

const _source = AnimeSource(
  id: 'ffzy',
  name: '非凡资源',
  type: AnimeSourceType.maccmsJson,
  apiUrl: 'https://api.ffzyapi.com/api.php/provide/vod/',
);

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
  test('real source resolve, prefetch and playlist proxy', () async {
    final client = AnimeHttpClient();
    final parser = AnimeSourceParser(client);
    final hits = await parser.search(_source, '葬送的芙莉莲');
    expect(hits, isNotEmpty, reason: 'real source search returned no hits');
    stdout.writeln('search: ${hits.length} hits; first=${hits.first.title}');

    final detail = await parser.detail(_source, hits.first);
    expect(detail.routes, isNotEmpty);
    final route = detail.routes.first;
    expect(route.episodes, isNotEmpty);
    final episode = route.episodes.first;
    stdout.writeln(
      'detail: routes=${detail.routes.length} episodes=${route.episodes.length} '
      'first=${episode.title} url=${episode.url}',
    );

    final stopwatch = Stopwatch()..start();
    final stream = await parser.prefetchStream(_source, episode);
    stopwatch.stop();
    stdout.writeln(
      'prefetch: ${stopwatch.elapsedMilliseconds}ms kind=${stream.kind.name} '
      'snapshot=${parser.playlistSnapshotFor(stream) != null}',
    );
    expect(stream.kind, AnimeStreamKind.hls);
    final snapshot = parser.playlistSnapshotFor(stream);
    expect(snapshot, isNotNull, reason: 'playlist snapshot was not cached');

    // A second resolve should hit the 4-minute stream cache.
    final second = Stopwatch()..start();
    final cached = await parser.resolveStream(_source, episode);
    second.stop();
    stdout.writeln(
      'resolve cache hit: ${second.elapsedMicroseconds}us url=${cached.url}',
    );

    final prepared = await HlsAdFilterProxy.prepare(
      stream: stream,
      client: client,
      enabled: true,
      snapshot: snapshot,
    );
    addTearDown(() => prepared.proxy?.dispose());
    expect(prepared.proxied, isTrue);
    stdout.writeln(
      'prepare: proxied=${prepared.proxied} '
      'known=${prepared.knownDuration.inMilliseconds}ms '
      'skipped=${prepared.skipped.inMilliseconds}ms url=${prepared.url}',
    );

    final master = await _get(prepared.url.toString());
    stdout.writeln(
      'local master: ${master.length} chars; '
      'variants=${RegExp(r'STREAM-INF').allMatches(master).length}',
    );
    final variantUrl = RegExp(r'http://127\.0\.0\.1:\d+/[^/\s]+/v/\d+\.m3u8')
        .firstMatch(master)
        ?.group(0);
    expect(variantUrl, isNotNull, reason: 'no local variant URL');
    final variant = await _get(variantUrl!);
    final segments = RegExp(
      r'^https?://.+\.(?:ts|m4s)(?:\?.*)?$',
      multiLine: true,
    ).allMatches(variant).length;
    stdout.writeln(
      'local variant: ${variant.length} chars; absolute segments=$segments',
    );
    expect(segments, greaterThan(0));
  }, timeout: const Timeout(Duration(seconds: 120)));
}
