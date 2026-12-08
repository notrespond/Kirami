import 'dart:io';

import 'package:bilipure/features/anime/engine/anime_http_client.dart';
import 'package:bilipure/features/anime/engine/anime_source_parser.dart';
import 'package:bilipure/features/anime/models/anime_source.dart';
import 'package:flutter_test/flutter_test.dart';

/// Diagnostic smoke for AGE动漫's measured `verifySsl=false` flag.
/// Run explicitly: flutter test tool/anime_verify_ssl_smoke.dart
void main() {
  test('AGE search/detail work with the source verifySsl flag', () async {
    final source = AnimeSource.fromJson({
      'id': 'www-agedm-io',
      'name': 'AGE动漫',
      'type': 'html_css',
      'baseUrl': 'https://www.agedm.io/',
      'headers': {
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
            'AppleWebKit/537.36 (KHTML, like Gecko) '
            'Chrome/120.0.0.0 Safari/537.36',
      },
      'verifySsl': false,
      'search': {
        'url': 'https://www.agedm.io/search?query={keyword}',
        'method': 'GET',
        'list': 'div.card.cata_video_item.py-4',
        'title': '.card-title@text',
        'detailUrl': 'a@href',
        'cover': 'img@data-src|data-original|src',
      },
      'detail': {
        'roadTabs': 'button.nav-link@text',
        'episodeLists': 'ul.video_detail_episode',
        'episodeItem': 'a',
        'episodeTitle': '@text',
        'episodeUrl': '@href',
      },
      'stream': {'strategy': 'webview_sniff'},
    });
    expect(source.verifySsl, isFalse);

    final stopwatch = Stopwatch()..start();
    final parser = AnimeSourceParser(AnimeHttpClient());
    final hits = await parser.search(source, '葬送的芙莉莲');
    stopwatch.stop();
    stdout.writeln(
      'AGE search: ${hits.length} hits in ${stopwatch.elapsedMilliseconds}ms; '
      'first=${hits.isEmpty ? '-' : hits.first.title}',
    );
    expect(hits, isNotEmpty);

    final detailWatch = Stopwatch()..start();
    final detail = await parser.detail(source, hits.first);
    detailWatch.stop();
    final routeCounts = [
      for (final route in detail.routes)
        '${route.name}:${route.episodes.length}',
    ];
    stdout.writeln(
      'AGE detail: ${detail.routes.length} routes in '
      '${detailWatch.elapsedMilliseconds}ms; ${routeCounts.join(', ')}',
    );
    expect(detail.routes, isNotEmpty);
  }, timeout: const Timeout(Duration(seconds: 60)));
}
