import 'package:bilipure/features/anime/engine/stream_resolver.dart';
import 'package:bilipure/features/anime/engine/webview_sniff_resolver.dart';
import 'package:bilipure/features/anime/models/anime_source.dart';
import 'package:bilipure/features/anime/models/anime_stream_models.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeResolver implements VideoStreamResolver {
  _FakeResolver(this.callback);

  final Future<AnimeResolvedStream> Function(String url, AnimeSource source)
  callback;
  int calls = 0;

  @override
  Future<AnimeResolvedStream> resolve(
    String episodePageUrl,
    AnimeSource source, {
    CancelToken? cancelToken,
  }) {
    calls++;
    return callback(episodePageUrl, source);
  }
}

void main() {
  group('pickSniffedMediaUrl', () {
    test('prefers m3u8 over mp4 and deduplicates', () {
      expect(
        pickSniffedMediaUrl([
          'https://x/a.mp4',
          'https://x/b.m3u8',
          'https://x/b.m3u8',
        ]),
        'https://x/b.m3u8',
      );
    });

    test('ignores blob, data, html and empty values', () {
      expect(
        pickSniffedMediaUrl([
          'blob:https://x/1',
          'data:video/mp4;base64,xx',
          'https://x/page.html',
          '',
        ]),
        isNull,
      );
    });

    test('returns mp4 when no m3u8 is available', () {
      expect(
        pickSniffedMediaUrl(['https://x/a.mp4?token=1']),
        'https://x/a.mp4?token=1',
      );
    });
  });

  group('parseSniffMessage', () {
    test('accepts a matching token with a media URL', () {
      expect(
        parseSniffMessage({
          'token': 't',
          'url': 'https://x/a.m3u8',
        }, token: 't'),
        'https://x/a.m3u8',
      );
    });

    test('rejects mismatched tokens, blob URLs and malformed input', () {
      expect(
        parseSniffMessage({
          'token': 'x',
          'url': 'https://x/a.m3u8',
        }, token: 't'),
        isNull,
      );
      expect(
        parseSniffMessage({
          'token': 't',
          'url': 'blob:https://x/1',
        }, token: 't'),
        isNull,
      );
      expect(parseSniffMessage(null, token: 't'), isNull);
      expect(parseSniffMessage('not json', token: 't'), isNull);
    });

    test('accepts a JSON string message', () {
      expect(
        parseSniffMessage('{"token":"t","url":"https://x/a.mp4"}', token: 't'),
        'https://x/a.mp4',
      );
    });
  });

  group('parseSniffCandidate', () {
    test('accepts an extensionless URL from a video element', () {
      final candidate = parseSniffCandidate({
        'token': 't',
        'url': 'https://cdn.example.com/video/token/',
        'via': 'dom',
        'frame': 'https://player.example.com/',
      }, token: 't');
      expect(candidate, isNotNull);
      expect(candidate!.url, 'https://cdn.example.com/video/token/');
      expect(candidate.fromMediaElement, isTrue);
      expect(candidate.frame, 'https://player.example.com/');
    });

    test('rejects an extensionless fetch/XHR URL', () {
      expect(
        parseSniffCandidate({
          'token': 't',
          'url': 'https://cdn.example.com/api/play',
          'via': 'fetch',
        }, token: 't'),
        isNull,
      );
    });

    test('accepts a normal HLS URL from fetch', () {
      expect(
        parseSniffCandidate({
          'token': 't',
          'url': 'https://cdn.example.com/a.m3u8?token=1',
          'via': 'fetch',
        }, token: 't')?.url,
        'https://cdn.example.com/a.m3u8?token=1',
      );
    });
  });

  group('pickSniffedCandidate', () {
    test('prefers HLS, then MP4, then extensionless media elements', () {
      const extensionless = SniffCandidate(
        url: 'https://cdn.example.com/video/',
        via: 'dom',
        frame: 'https://player.example.com/',
      );
      const mp4 = SniffCandidate(
        url: 'https://cdn.example.com/a.mp4',
        via: 'dom',
        frame: 'https://player.example.com/',
      );
      const hls = SniffCandidate(
        url: 'https://cdn.example.com/a.m3u8',
        via: 'fetch',
        frame: 'https://player.example.com/',
      );
      expect(
        pickSniffedCandidate([extensionless, mp4, hls]),
        'https://cdn.example.com/a.m3u8',
      );
      expect(
        pickSniffedCandidate([extensionless, mp4]),
        'https://cdn.example.com/a.mp4',
      );
      expect(
        pickSniffedCandidate([extensionless]),
        'https://cdn.example.com/video/',
      );
    });
  });

  group('TieredStreamResolver', () {
    final source = AnimeSource(
      id: 's',
      name: '源',
      type: AnimeSourceType.maccmsJson,
      apiUrl: 'https://s.example/api.php/provide/vod/',
    );
    const stream = AnimeResolvedStream(
      url: 'https://x/a.m3u8',
      kind: AnimeStreamKind.hls,
    );

    test('returns the static result without sniffing', () async {
      final http = _FakeResolver((_, _) async => stream);
      final sniff = _FakeResolver((_, _) async => stream);
      final tiered = TieredStreamResolver(
        http: http,
        sniff: sniff,
        sniffEnabled: true,
      );
      expect(await tiered.resolve('https://page', source), same(stream));
      expect(sniff.calls, 0);
    });

    test('sniffs only for dynamic-marked errors when enabled', () async {
      final http = _FakeResolver(
        (_, _) async => throw const AnimeStreamException(
          'static',
          requiresDynamicSniff: true,
        ),
      );
      final sniff = _FakeResolver((_, _) async => stream);
      final tiered = TieredStreamResolver(
        http: http,
        sniff: sniff,
        sniffEnabled: true,
      );
      expect((await tiered.resolve('https://page', source)).url, stream.url);
      expect(sniff.calls, 1);
    });

    test('surfaces an actionable sniff-setting error when disabled', () async {
      final http = _FakeResolver(
        (_, _) async => throw const AnimeStreamException(
          'static',
          requiresDynamicSniff: true,
        ),
      );
      final sniff = _FakeResolver((_, _) async => stream);
      final tiered = TieredStreamResolver(
        http: http,
        sniff: sniff,
        sniffEnabled: false,
      );
      await expectLater(
        tiered.resolve('https://page', source),
        throwsA(
          isA<AnimeStreamException>()
              .having(
                (error) => error.message,
                'message',
                allOf(contains('static'), contains('未开启动态嗅探')),
              )
              .having(
                (error) => error.requiresDynamicSniff,
                'requiresDynamicSniff',
                isTrue,
              )
              .having(
                (error) => error.sniffSettingRequired,
                'sniffSettingRequired',
                isTrue,
              ),
        ),
      );
      expect(sniff.calls, 0);
    });

    test('does not sniff for non-dynamic errors', () async {
      final http = _FakeResolver(
        (_, _) async => throw const AnimeStreamException('static'),
      );
      final sniff = _FakeResolver((_, _) async => stream);
      final tiered = TieredStreamResolver(
        http: http,
        sniff: sniff,
        sniffEnabled: true,
      );
      await expectLater(
        tiered.resolve('https://page', source),
        throwsA(isA<AnimeStreamException>()),
      );
      expect(sniff.calls, 0);
    });

    test('aggregates static and sniff failures', () async {
      final http = _FakeResolver(
        (_, _) async => throw const AnimeStreamException(
          'static',
          requiresDynamicSniff: true,
        ),
      );
      final sniff = _FakeResolver(
        (_, _) async => throw const AnimeStreamException('dynamic'),
      );
      final tiered = TieredStreamResolver(
        http: http,
        sniff: sniff,
        sniffEnabled: true,
      );
      await expectLater(
        tiered.resolve('https://page', source),
        throwsA(
          isA<AnimeStreamException>().having(
            (error) => error.message,
            'message',
            allOf(contains('static'), contains('dynamic')),
          ),
        ),
      );
    });

    test(
      'skips static HTTP resolution when strategy is webview_sniff and enabled',
      () async {
        final sniffSource = AnimeSource(
          id: 'sniff-only',
          name: '嗅探源',
          type: AnimeSourceType.htmlCss,
          baseUrl: 'https://sniff.example/',
          stream: const AnimeSourceStreamConfig(strategy: 'webview_sniff'),
        );
        final http = _FakeResolver((_, _) async => stream);
        final sniff = _FakeResolver((_, _) async => stream);
        final tiered = TieredStreamResolver(
          http: http,
          sniff: sniff,
          sniffEnabled: true,
        );
        expect(
          await tiered.resolve('https://sniff.example/play/1', sniffSource),
          same(stream),
        );
        expect(http.calls, 0);
        expect(sniff.calls, 1);
      },
    );

    test(
      'keeps static fast-path for direct media URLs even on webview_sniff',
      () async {
        final sniffSource = AnimeSource(
          id: 'sniff-direct',
          name: '嗅探源',
          type: AnimeSourceType.htmlCss,
          baseUrl: 'https://sniff.example/',
          stream: const AnimeSourceStreamConfig(strategy: 'webview_sniff'),
        );
        final http = _FakeResolver((_, _) async => stream);
        final sniff = _FakeResolver((_, _) async => stream);
        final tiered = TieredStreamResolver(
          http: http,
          sniff: sniff,
          sniffEnabled: true,
        );
        expect(
          await tiered.resolve('https://cdn.example/video.m3u8', sniffSource),
          same(stream),
        );
        expect(http.calls, 1);
        expect(sniff.calls, 0);
      },
    );
  });
}
