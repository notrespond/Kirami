import 'package:bilipure/features/anime/engine/anime_http_client.dart';
import 'package:bilipure/features/anime/engine/http_stream_resolver.dart';
import 'package:bilipure/features/anime/models/anime_source.dart';
import 'package:bilipure/features/anime/models/anime_stream_models.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeClient extends AnimeHttpClient {
  _FakeClient(this.handler);

  final Future<AnimeHttpResponse> Function(
    String url,
    Map<String, String> headers,
  )
  handler;

  @override
  Future<AnimeHttpResponse> get(
    String url, {
    Map<String, String> headers = const {},
    CancelToken? cancelToken,
    Duration timeout = const Duration(seconds: 10),
    bool allowNotModified = false,
    int retries = 0,
    bool verifySsl = true,
  }) => handler(url, headers);
}

void main() {
  const source = AnimeSource(
    id: 's',
    name: '测试源',
    type: AnimeSourceType.htmlCss,
    baseUrl: 'https://site.example/',
  );

  test('direct media URLs carry the site Referer', () async {
    final resolver = HttpStreamResolver(
      _FakeClient((_, _) async {
        fail('direct media URL must not be fetched');
      }),
    );
    final stream = await resolver.resolve(
      'https://cdn.example/video/a.m3u8',
      source,
    );
    expect(stream.headers['Referer'], 'https://site.example/');
  });

  test('extracted media uses the episode page Referer', () async {
    final client = _FakeClient((url, headers) async {
      expect(headers['Referer'], 'https://site.example/play/1');
      return AnimeHttpResponse(
        text: '<script>var player = {url: "https://cdn.example/a.m3u8"};</script>',
        uri: Uri.parse(url),
        headers: const {},
      );
    });
    final stream = await HttpStreamResolver(client)
        .resolve('https://site.example/play/1', source);
    expect(stream.url, 'https://cdn.example/a.m3u8');
    expect(stream.headers['Referer'], 'https://site.example/play/1');
  });

  test('iframe media keeps the top page Referer', () async {
    final client = _FakeClient((url, headers) async {
      expect(headers['Referer'], 'https://site.example/play/1');
      if (url == 'https://site.example/play/1') {
        return AnimeHttpResponse(
          text: '<iframe src="https://player.example/embed/1"></iframe>',
          uri: Uri.parse(url),
          headers: const {},
        );
      }
      return AnimeHttpResponse(
        text: '<video src="https://cdn.example/a.mp4"></video>',
        uri: Uri.parse(url),
        headers: const {},
      );
    });
    final stream = await HttpStreamResolver(client)
        .resolve('https://site.example/play/1', source);
    expect(stream.url, 'https://cdn.example/a.mp4');
    expect(stream.headers['Referer'], 'https://site.example/play/1');
  });

  test(
    'iframe network errors are surfaced instead of a generic sniff error',
    () async {
      final client = _FakeClient((url, _) async {
        if (url == 'https://site.example/play/1') {
          return AnimeHttpResponse(
            text: '<iframe src="https://player.example/embed/1"></iframe>',
            uri: Uri.parse(url),
            headers: const {},
          );
        }
        throw const AnimeHttpException('站点返回 HTTP 403', statusCode: 403);
      });
      await expectLater(
        HttpStreamResolver(client)
            .resolve('https://site.example/play/1', source),
        throwsA(
          isA<AnimeStreamException>()
              .having((error) => error.message, 'message', contains('403'))
              .having((error) => error.message, 'message', contains('内嵌播放器'))
              .having(
                (error) => error.requiresDynamicSniff,
                'requiresDynamicSniff',
                isFalse,
              ),
        ),
      );
    },
  );

  test('skips an ad poster and picks the real media URL', () async {
    final client = _FakeClient(
      (url, _) async => AnimeHttpResponse(
        text:
            '<video src="https://cdn.example/Play/adposter.mp4"></video>'
            '<video src="https://cdn.example/real/episode.mp4"></video>',
        uri: Uri.parse(url),
        headers: const {},
      ),
    );
    final stream = await HttpStreamResolver(client)
        .resolve('https://site.example/play/1', source);
    expect(stream.url, 'https://cdn.example/real/episode.mp4');
  });

  test('does not hand an ad poster to mpv when it is the only media', () async {
    final client = _FakeClient(
      (url, _) async => AnimeHttpResponse(
        text: '<video src="https://cdn.example/Play/adposter.mp4"></video>',
        uri: Uri.parse(url),
        headers: const {},
      ),
    );
    await expectLater(
      HttpStreamResolver(client).resolve('https://site.example/play/1', source),
      throwsA(
        isA<AnimeStreamException>().having(
          (error) => error.message,
          'message',
          contains('未找到直链'),
        ),
      ),
    );
  });

  test('a page without media or iframes asks for dynamic sniffing', () async {
    final client = _FakeClient(
      (url, _) async => AnimeHttpResponse(
        text: '<html><body>no player here</body></html>',
        uri: Uri.parse(url),
        headers: const {},
      ),
    );
    await expectLater(
      HttpStreamResolver(client).resolve('https://site.example/play/1', source),
      throwsA(
        isA<AnimeStreamException>()
            .having((error) => error.message, 'message', contains('未找到直链'))
            .having(
              (error) => error.requiresDynamicSniff,
              'requiresDynamicSniff',
              isTrue,
            ),
      ),
    );
  });
}
