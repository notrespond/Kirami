import 'dart:async';
import 'dart:convert';

import 'package:bilipure/features/anime/engine/anime_http_client.dart';
import 'package:bilipure/features/anime/engine/anime_source_health.dart';
import 'package:bilipure/features/anime/engine/anime_source_parser.dart';
import 'package:bilipure/features/anime/engine/stream_resolver.dart';
import 'package:bilipure/features/anime/models/anime_source.dart';
import 'package:bilipure/features/anime/models/anime_stream_models.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeClient extends AnimeHttpClient {
  _FakeClient(this.handler) : super(dio: Dio());

  final Future<AnimeHttpResponse> Function(String url) handler;
  int gets = 0;
  final List<bool> verifySslValues = [];

  @override
  Future<AnimeHttpResponse> get(
    String url, {
    Map<String, String> headers = const {},
    CancelToken? cancelToken,
    Duration timeout = const Duration(seconds: 10),
    bool allowNotModified = false,
    int retries = 0,
    bool verifySsl = true,
  }) {
    gets++;
    verifySslValues.add(verifySsl);
    return handler(url);
  }
}

class _CountingResolver implements VideoStreamResolver {
  int calls = 0;
  Completer<AnimeResolvedStream>? gate;
  final List<CancelToken?> cancelTokens = [];

  @override
  Future<AnimeResolvedStream> resolve(
    String url,
    AnimeSource source, {
    CancelToken? cancelToken,
  }) {
    calls++;
    cancelTokens.add(cancelToken);
    final pending = gate;
    if (pending != null) return pending.future;
    return Future<AnimeResolvedStream>.value(
      AnimeResolvedStream(url: url, kind: streamKindForUrl(url)),
    );
  }
}

class _HealthSink implements AnimeSourceHealthSink {
  int successes = 0;
  int failures = 0;

  @override
  void recordSuccess(String sourceId) => successes++;

  @override
  void recordFailure(String sourceId) => failures++;
}

const _maccmsSource = AnimeSource(
  id: 'maccms',
  name: 'API 源',
  type: AnimeSourceType.maccmsJson,
  apiUrl: 'https://api.example.com/api.php/provide/vod/',
);

const _htmlSource = AnimeSource(
  id: 'html',
  name: 'HTML 源',
  type: AnimeSourceType.htmlCss,
  baseUrl: 'https://site.example.com',
  search: AnimeSourceSearchConfig(
    url: '/search?wd={keyword}',
    method: 'GET',
    list: '.item',
    title: 'a.title@text',
    detailUrl: 'a.title@href',
  ),
  detail: AnimeSourceDetailConfig(episodeLists: 'ul.list', episodeItem: 'li a'),
);

const _episode = AnimeEpisode(
  title: '第1集',
  url: 'https://cdn.example.com/1.m3u8',
  index: 0,
);

String _searchJson() => jsonEncode({
  'list': [
    {
      'vod_id': '1',
      'vod_name': '测试番',
      'vod_play_from': '线路1',
      'vod_play_url': '第1集\$https://cdn.example.com/1.m3u8',
    },
  ],
});

AnimeHttpResponse _response(String url, String text) =>
    AnimeHttpResponse(text: text, uri: Uri.parse(url), headers: const {});

void main() {
  test('search results are cached for three minutes', () async {
    var now = DateTime(2026, 11, 27, 12);
    final client = _FakeClient((url) async => _response(url, _searchJson()));
    final parser = AnimeSourceParser(client, clock: () => now);

    final first = await parser.search(_maccmsSource, '测试番');
    final second = await parser.search(_maccmsSource, '测试番');
    expect(client.gets, 1);
    expect(second.single.title, first.single.title);
    expect(parser.debugSearchCacheLength, 1);

    now = now.add(const Duration(minutes: 3, seconds: 1));
    await parser.search(_maccmsSource, '测试番');
    expect(client.gets, 2);
  });

  test('detail results are cached for ten minutes', () async {
    final client = _FakeClient((url) async {
      if (url.contains('/search')) {
        return _response(
          url,
          '<div class="item"><a class="title" href="/detail/1">测试番</a></div>',
        );
      }
      return _response(
        url,
        '<ul class="list"><li><a href="/play/1">第1集</a></li></ul>',
      );
    });
    final parser = AnimeSourceParser(client);
    final hits = await parser.search(_htmlSource, '测试番');
    final hit = hits.single;

    final first = await parser.detail(_htmlSource, hit);
    final second = await parser.detail(_htmlSource, hit);
    expect(client.gets, 2); // search + one detail request
    expect(identical(first, second), isTrue);
    expect(first.routes.single.episodes.single.title, '第1集');
    expect(parser.debugDetailCacheLength, 1);

    parser.invalidateDetail(_htmlSource, hit);
    await parser.detail(_htmlSource, hit);
    expect(client.gets, 3);
  });

  test(
    'stream resolution shares in-flight work and caches the result',
    () async {
      final resolver = _CountingResolver();
      final parser = AnimeSourceParser(
        _FakeClient((url) async => _response(url, '')),
        resolver: resolver,
      );

      final first = parser.resolveStream(_maccmsSource, _episode);
      final second = parser.resolveStream(_maccmsSource, _episode);
      expect(resolver.calls, 1);
      final streams = await Future.wait([first, second]);
      expect(streams[0].url, _episode.url);
      expect(parser.debugStreamCacheLength, 1);
      expect(parser.debugStreamInflightLength, 0);

      await parser.resolveStream(_maccmsSource, _episode);
      expect(resolver.calls, 1);

      parser.invalidateStream(_maccmsSource, _episode);
      await parser.resolveStream(_maccmsSource, _episode);
      expect(resolver.calls, 2);
    },
  );

  test('parser reports source health outcomes to the sink', () async {
    final sink = _HealthSink();
    final parser = AnimeSourceParser(
      _FakeClient((url) async => _response(url, _searchJson())),
      health: sink,
    );
    await parser.search(_maccmsSource, '测试番');
    expect(sink.successes, 1);
    expect(sink.failures, 0);

    final failing = AnimeSourceParser(
      _FakeClient((url) async => throw const AnimeHttpException('boom')),
      health: sink,
    );
    await expectLater(
      failing.search(_maccmsSource, '另一部'),
      throwsA(isA<AnimeSourceParseException>()),
    );
    expect(sink.failures, 1);
  });

  test('prefetch warms the playlist snapshot without segments', () async {
    final resolver = _CountingResolver();
    final client = _FakeClient((url) async {
      if (url.endsWith('/master.m3u8')) {
        return _response(
          url,
          '#EXTM3U\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=900000\n'
          'variant.m3u8\n',
        );
      }
      return _response(
        url,
        '#EXTM3U\n'
        '#EXT-X-PLAYLIST-TYPE:VOD\n'
        '#EXTINF:4.0,\n'
        'seg-0.ts\n'
        '#EXT-X-ENDLIST\n',
      );
    });
    final parser = AnimeSourceParser(client, resolver: resolver);
    const stream = AnimeResolvedStream(
      url: 'https://cdn.example.com/master.m3u8',
      kind: AnimeStreamKind.hls,
    );
    resolver.gate = Completer<AnimeResolvedStream>();
    resolver.gate!.complete(stream);
    // The resolver's returned URL is the episode URL; override it by using an
    // episode that is already the master URL.
    const episode = AnimeEpisode(
      title: '第1集',
      url: 'https://cdn.example.com/master.m3u8',
      index: 0,
    );

    await parser.prefetchStream(_maccmsSource, episode);
    expect(client.gets, 2, reason: 'master + one variant, no segments');
    expect(parser.playlistCache.length, 1);
    final snapshot = parser.playlistSnapshotFor(stream);
    expect(snapshot, isNotNull);
    expect(snapshot!.prefetchedVariantText, contains('seg-0.ts'));
    expect(snapshot.prefetchedVariantIndex, 0);

    parser.invalidateStream(_maccmsSource, episode);
    expect(parser.playlistSnapshotFor(stream), isNull);
  });

  test('parser forwards verifySsl to search and playlist requests', () async {
    const relaxed = AnimeSource(
      id: 'relaxed',
      name: '证书链不完整的源',
      type: AnimeSourceType.maccmsJson,
      apiUrl: 'https://relaxed.example.com/api.php/provide/vod/',
      verifySsl: false,
    );
    final client = _FakeClient((url) async {
      if (url.endsWith('/master.m3u8')) {
        return _response(
          url,
          '#EXTM3U\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=900000\n'
          'variant.m3u8\n',
        );
      }
      if (url.endsWith('/variant.m3u8')) {
        return _response(
          url,
          '#EXTM3U\n'
          '#EXT-X-PLAYLIST-TYPE:VOD\n'
          '#EXTINF:4.0,\n'
          'seg-0.ts\n'
          '#EXT-X-ENDLIST\n',
        );
      }
      return _response(url, _searchJson());
    });
    final resolver = _CountingResolver();
    const stream = AnimeResolvedStream(
      url: 'https://relaxed.example.com/master.m3u8',
      kind: AnimeStreamKind.hls,
      verifySsl: false,
    );
    resolver.gate = Completer<AnimeResolvedStream>()..complete(stream);
    final parser = AnimeSourceParser(client, resolver: resolver);
    const episode = AnimeEpisode(
      title: '第1集',
      url: 'https://relaxed.example.com/master.m3u8',
      index: 0,
    );

    await parser.search(relaxed, '测试番');
    await parser.prefetchStream(relaxed, episode);
    expect(client.verifySslValues, [false, false, false]);
  });

  test('cancelling one caller keeps the shared resolve alive', () async {
    final resolver = _CountingResolver();
    resolver.gate = Completer<AnimeResolvedStream>();
    final parser = AnimeSourceParser(
      _FakeClient((url) async => _response(url, '')),
      resolver: resolver,
    );
    final token = CancelToken();
    final cancelled = parser.resolveStream(
      _maccmsSource,
      _episode,
      cancelToken: token,
    );
    final joined = parser.resolveStream(_maccmsSource, _episode);
    token.cancel('source-switch');
    await expectLater(
      cancelled,
      throwsA(
        isA<AnimeStreamException>().having(
          (error) => error.message,
          'message',
          '请求已取消',
        ),
      ),
    );
    expect(resolver.calls, 1);
    resolver.gate!.complete(
      const AnimeResolvedStream(
        url: 'https://cdn.example.com/1.m3u8',
        kind: AnimeStreamKind.hls,
      ),
    );
    expect((await joined).url, 'https://cdn.example.com/1.m3u8');
    expect(resolver.calls, 1);
  });

  test(
    'cancelling all callers cancels the shared underlying resolve',
    () async {
      final resolver = _CountingResolver();
      resolver.gate = Completer<AnimeResolvedStream>();
      final parser = AnimeSourceParser(
        _FakeClient((url) async => _response(url, '')),
        resolver: resolver,
      );
      final firstToken = CancelToken();
      final secondToken = CancelToken();
      final first = parser.resolveStream(
        _maccmsSource,
        _episode,
        cancelToken: firstToken,
      );
      final second = parser.resolveStream(
        _maccmsSource,
        _episode,
        cancelToken: secondToken,
      );
      expect(resolver.calls, 1);
      expect(parser.debugStreamInflightLength, 1);

      firstToken.cancel('caller-1');
      await expectLater(
        first,
        throwsA(
          isA<AnimeStreamException>().having(
            (error) => error.message,
            'message',
            '请求已取消',
          ),
        ),
      );
      expect(resolver.cancelTokens.single?.isCancelled, isFalse);
      expect(parser.debugStreamInflightLength, 1);

      secondToken.cancel('caller-2');
      await expectLater(
        second,
        throwsA(
          isA<AnimeStreamException>().having(
            (error) => error.message,
            'message',
            '请求已取消',
          ),
        ),
      );
      expect(resolver.cancelTokens.single?.isCancelled, isTrue);
      expect(parser.debugStreamInflightLength, 0);

      resolver.gate!.complete(
        const AnimeResolvedStream(
          url: 'https://cdn.example.com/1.m3u8',
          kind: AnimeStreamKind.hls,
        ),
      );
    },
  );
}
