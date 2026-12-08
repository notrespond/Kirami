import 'dart:io';

import 'package:bilipure/features/anime/engine/anime_http_client.dart';
import 'package:bilipure/features/anime/engine/anime_source_store.dart';
import 'package:bilipure/features/anime/models/anime_source.dart';
import 'package:bilipure/features/anime/state/anime_providers.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoSyncAnimeSourceStore extends AnimeSourceStore {
  _NoSyncAnimeSourceStore({super.directory});

  @override
  Future<AnimeSourceSyncResult> sync({
    required String primaryUrl,
    required String fallbackUrl,
    required AnimeSourceCache current,
  }) async => AnimeSourceSyncResult(
    notModified: true,
    fromFallback: false,
    sources: current.sources,
    etag: current.etag,
    updatedAt: current.updatedAt,
    checkedAt: DateTime.now(),
  );
}

class _FakeAnimeHttpClient extends AnimeHttpClient {
  _FakeAnimeHttpClient(this._handler);

  final Future<AnimeHttpResponse> Function(String url, int attempt) _handler;
  final Map<String, int> calls = {};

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
    final attempt = (calls[url] ?? 0) + 1;
    calls[url] = attempt;
    return _handler(url, attempt);
  }
}

void main() {
  test('testLatency warms connection and retries fast transient failures', () async {
    final tempDir = Directory.systemTemp.createTempSync('kirami_latency_test_');
    addTearDown(() => tempDir.deleteSync(recursive: true));

    final store = _NoSyncAnimeSourceStore(directory: tempDir);
    await store.saveCache(
      AnimeSourceCache(
        sources: const [
          AnimeSource(
            id: 'cold-then-warm',
            name: 'ColdThenWarm',
            type: AnimeSourceType.maccmsJson,
            apiUrl: 'https://cold.example/',
          ),
          AnimeSource(
            id: 'flaky-then-ok',
            name: 'FlakyThenOk',
            type: AnimeSourceType.maccmsJson,
            apiUrl: 'https://flaky.example/',
          ),
          AnimeSource(
            id: 'blocked-444',
            name: 'Blocked444',
            type: AnimeSourceType.maccmsJson,
            apiUrl: 'https://blocked.example/',
          ),
          AnimeSource(
            id: 'tls-fail',
            name: 'TlsFail',
            type: AnimeSourceType.htmlCss,
            baseUrl: 'https://tls.example/',
            search: AnimeSourceSearchConfig(
              url: 'https://tls.example/s?wd={keyword}',
              method: 'GET',
              list: '.item',
              title: 'a@text',
              detailUrl: 'a@href',
            ),
            detail: AnimeSourceDetailConfig(
              episodeLists: '.list',
              episodeItem: 'a',
            ),
          ),
        ],
        etag: '',
        updatedAt: null,
        lastCheckedAt: null,
      ),
    );

    final client = _FakeAnimeHttpClient((url, attempt) async {
      if (url == 'https://cold.example/') {
        if (attempt == 1) {
          await Future<void>.delayed(const Duration(milliseconds: 160));
        } else {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        return AnimeHttpResponse(
          text: 'ok',
          uri: Uri.parse(url),
          headers: const {},
        );
      }
      if (url == 'https://flaky.example/') {
        if (attempt == 1) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          throw const AnimeHttpException(
            '网络请求失败',
            retryable: true,
            kind: AnimeHttpErrorKind.network,
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 15));
        return AnimeHttpResponse(
          text: 'ok',
          uri: Uri.parse(url),
          headers: const {},
        );
      }
      if (url == 'https://tls.example/') {
        throw const AnimeHttpException(
          'TLS 握手/证书失败',
          retryable: false,
          kind: AnimeHttpErrorKind.tls,
        );
      }
      throw const AnimeHttpException(
        '站点返回 HTTP 444',
        statusCode: 444,
        retryable: false,
        kind: AnimeHttpErrorKind.httpStatus,
      );
    });

    final container = ProviderContainer(
      overrides: [
        animeSourceStoreProvider.overrideWithValue(store),
        animeHttpClientProvider.overrideWithValue(client),
      ],
    );
    addTearDown(container.dispose);
    container.listen(animeSourcesProvider, (_, _) {});

    await container.read(animeSourcesProvider.future);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await container.read(animeSourcesProvider.notifier).testLatency();

    final state = container.read(animeSourcesProvider).requireValue;
    final byId = {for (final s in state.sources) s.id: s};

    expect(
      byId.keys,
      containsAll(['cold-then-warm', 'flaky-then-ok', 'blocked-444', 'tls-fail']),
    );
    // Cold spike (~160ms) is replaced by warm keep-alive probe (~10ms).
    expect(client.calls['https://cold.example/'], 2);
    expect(byId['cold-then-warm']!.latencyMs, inInclusiveRange(1, 90));
    expect(byId['cold-then-warm']!.probeError, isEmpty);

    // Fast transient failure recovers on retry, then runs warm probe.
    expect(client.calls['https://flaky.example/'], 3);
    expect(byId['flaky-then-ok']!.latencyMs, inInclusiveRange(1, 90));
    expect(byId['flaky-then-ok']!.probeError, isEmpty);

    // Non-retryable HTTP 444 fails immediately with 1 call and preserves reason.
    expect(client.calls['https://blocked.example/'], 1);
    expect(byId['blocked-444']!.latencyMs, AnimeSource.latencyTimeout);
    expect(byId['blocked-444']!.probeError, 'http_444');
    expect(byId['blocked-444']!.probeDetail, '站点返回 HTTP 444');

    expect(client.calls['https://tls.example/'], 1);
    expect(byId['tls-fail']!.latencyMs, AnimeSource.latencyTimeout);
    expect(byId['tls-fail']!.probeError, 'tls');
    expect(
      formatAnimeLatencyLabel(
        byId['tls-fail']!.latencyMs,
        probeError: byId['tls-fail']!.probeError,
      ),
      'TLS 失败',
    );
  });
}
