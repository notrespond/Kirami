// TEMPORARY REAL-NETWORK PROBE — not part of the default test suite.
//
// Resolves five webview_sniff sources against live sites, records whether the
// new native monitor produced a direct stream, the elapsed time, Content-Type/
// Referer summary and any failure stage. It does NOT start mpv playback.
//
// Run:
//   flutter test integration_test/real_sniff_sources_probe_test.dart -d windows
import 'dart:convert';
import 'dart:io';

import 'package:bilipure/features/anime/engine/anime_http_client.dart';
import 'package:bilipure/features/anime/engine/anime_source_endpoints.dart';
import 'package:bilipure/features/anime/engine/anime_source_parser.dart';
import 'package:bilipure/features/anime/engine/http_stream_resolver.dart';
import 'package:bilipure/features/anime/engine/webview_sniff_resolver.dart';
import 'package:bilipure/features/anime/models/anime_source.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _sourceIds = [
  'www-dcc3-com',
  'www-agedm-io',
  'gugu-fan',
  'www-dudulu-moe',
  'www-7sefun-top',
];
const _keywords = ['海贼王', '火影忍者'];

Future<List<Map<String, dynamic>>> _loadSources() async {
  final local = File('build/kirami-sources.json');
  String? body;
  if (await local.exists()) {
    body = await local.readAsString();
  } else {
    final sourceUrl = AnimeSourceEndpoints.primaryUrl.isNotEmpty
        ? AnimeSourceEndpoints.primaryUrl
        : AnimeSourceEndpoints.fallbackUrl;
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse(sourceUrl));
      final response = await request.close();
      body = await response.transform(utf8.decoder).join();
    } finally {
      client.close(force: true);
    }
  }
  final decoded = jsonDecode(body);
  final list = decoded['sources'];
  if (list is! List) throw StateError('sources.json 缺少 sources');
  return [
    for (final item in list)
      if (item is Map) Map<String, dynamic>.from(item),
  ];
}

String _headersSummary(Map<String, String> headers) {
  final referer = headers['Referer'] ?? headers['referer'];
  return referer == null ? 'Referer=-' : 'Referer=$referer';
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('five live webview_sniff sources', (tester) async {
    final rawSources = await _loadSources();
    final sources = <AnimeSource>{
      for (final raw in rawSources)
        if (_sourceIds.contains(raw['id'])) AnimeSource.fromJson(raw),
    }.toList();
    expect(sources.length, _sourceIds.length);

    final client = AnimeHttpClient();
    final parser = AnimeSourceParser(
      client,
      resolver: TieredStreamResolver(
        http: HttpStreamResolver(client),
        sniff: WebViewSniffResolver(client),
        sniffEnabled: true,
      ),
    );
    addTearDown(() {
      WebViewSniffResolver.disposeSharedEngine();
    });

    for (final source in sources) {
      final cancel = CancelToken();
      final started = DateTime.now();
      String stage = 'search';
      try {
        dynamic hit;
        for (final keyword in _keywords) {
          final hits = await parser
              .search(source, keyword, cancelToken: cancel)
              .timeout(const Duration(seconds: 20));
          if (hits.isNotEmpty) {
            hit = hits.first;
            break;
          }
        }
        if (hit == null) {
          // ignore: avoid_print
          print('[real-sniff] ${source.id} search=miss');
          continue;
        }
        stage = 'detail';
        final detail = await parser
            .detail(source, hit)
            .timeout(const Duration(seconds: 20));
        if (detail.routes.isEmpty || detail.routes.first.episodes.isEmpty) {
          // ignore: avoid_print
          print('[real-sniff] ${source.id} detail=no-episode');
          continue;
        }
        final episode = detail.routes.first.episodes.first;
        stage = 'resolve';
        final stream = await parser
            .resolveStream(source, episode, cancelToken: cancel)
            .timeout(const Duration(seconds: 25));
        final elapsed = DateTime.now().difference(started).inMilliseconds;
        // ignore: avoid_print
        print(
          '[real-sniff] ${source.id} hit=yes ms=$elapsed '
          'kind=${stream.kind.name} url=${stream.url} '
          '${_headersSummary(stream.headers)}',
        );
      } catch (error) {
        final elapsed = DateTime.now().difference(started).inMilliseconds;
        // ignore: avoid_print
        print(
          '[real-sniff] ${source.id} hit=no stage=$stage '
          'ms=$elapsed error=${error.runtimeType}: $error',
        );
      } finally {
        if (!cancel.isCancelled) cancel.cancel('probe done');
      }
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
