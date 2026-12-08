import 'dart:io';

import 'package:bilipure/core/content/bili_search_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/search/search_history_store.dart';
import 'package:bilipure/features/anime/engine/anime_http_client.dart';
import 'package:bilipure/features/anime/engine/anime_source_parser.dart';
import 'package:bilipure/features/anime/metadata/anime_metadata_provider.dart';
import 'package:bilipure/features/anime/models/anime_item.dart';
import 'package:bilipure/features/anime/models/anime_source.dart';
import 'package:bilipure/features/anime/models/anime_subject_detail.dart';
import 'package:bilipure/features/anime/models/vod_search_scope.dart';
import 'package:bilipure/features/anime/state/anime_providers.dart';
import 'package:bilipure/models/search_items.dart' as legacy;
import 'package:bilipure/providers/global_search_provider.dart';
import 'package:bilipure/providers/search_providers.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Catalog implements AnimeMetadataProvider {
  @override
  Future<List<AnimeTimelineDay>> fetchTimeline() async => const [];
  @override
  Future<AnimeIndexPage> fetchIndex({int page = 1}) async =>
      const AnimeIndexPage(items: [], page: 1, hasMore: false);
  @override
  Future<List<AnimeItem>> searchCatalog(String keyword, {int page = 1}) async =>
      const [];
  @override
  Future<List<AnimeItem>> searchAnime(String keyword) async => const [];
  @override
  Future<AnimeSubjectDetail> fetchDetail(
    AnimeItem item, {
    bool refresh = false,
  }) async => throw UnimplementedError();
}

class _SearchService extends BiliSearchService {
  _SearchService() : super(BiliDioClient(cookies: CookieService(CookieJar())));

  @override
  Future<legacy.SearchPageData> fetch(
    legacy.SearchRequest request,
    int page, {
    CancelToken? cancelToken,
  }) async =>
      legacy.SearchPageData(tab: request.tab, page: page, hasMore: false);

  @override
  Future<List<legacy.SearchSuggestion>> suggest(
    String term, {
    CancelToken? cancelToken,
  }) async => const [];
}

class _Parser extends AnimeSourceParser {
  _Parser() : super(AnimeHttpClient());

  @override
  Future<List<AnimeSearchHit>> search(
    AnimeSource source,
    String keyword, {
    CancelToken? cancelToken,
    VodSearchScope? scope,
  }) async => source.id == 'c'
      ? const []
      : [
          AnimeSearchHit(
            sourceId: source.id,
            sourceName: source.name,
            title: '葬送的芙莉莲',
            detailUrl: 'https://example.com/${source.id}',
          ),
        ];
}

class _HeadClient extends AnimeHttpClient {
  final calls = <String>[];

  @override
  Future<AnimeHttpResponse> head(
    String url, {
    Map<String, String> headers = const {},
    CancelToken? cancelToken,
    Duration timeout = const Duration(seconds: 3),
    bool verifySsl = true,
  }) async {
    calls.add(url);
    return AnimeHttpResponse(
      text: '',
      uri: Uri.parse(url),
      headers: const {},
      statusCode: 200,
    );
  }
}

const _sources = [
  AnimeSource(
    id: 'a',
    name: '动漫MIKU',
    type: AnimeSourceType.maccmsJson,
    baseUrl: 'https://a.example.com',
  ),
  AnimeSource(
    id: 'b',
    name: '番茄动漫',
    type: AnimeSourceType.maccmsJson,
    baseUrl: 'https://b.example.com',
  ),
  AnimeSource(
    id: 'c',
    name: '未命中源',
    type: AnimeSourceType.maccmsJson,
    baseUrl: 'https://c.example.com',
  ),
];

void main() {
  test(
    'latency measures only hit sources and caches for five minutes',
    () async {
      final directory = Directory.systemTemp.createTempSync('latency-test-');
      final client = _HeadClient();
      final container = ProviderContainer(
        overrides: [
          searchServiceProvider.overrideWith((ref) async => _SearchService()),
          searchHistoryStoreProvider.overrideWithValue(
            SearchHistoryStore(directory: directory),
          ),
          animeCatalogProvider.overrideWith((ref) async => _Catalog()),
          animeRankedSourcesProvider.overrideWith((ref) => _sources),
          animeSourceParserProvider.overrideWith((ref) => _Parser()),
          animeHttpClientProvider.overrideWith((ref) => client),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(() {
        try {
          directory.deleteSync(recursive: true);
        } catch (_) {}
      });
      final controller = container.read(globalSearchProvider.notifier);
      await controller.submit('葬送的芙莉莲');
      for (var i = 0; i < 30 && controller.vodLatencyTesting.value; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await controller.measureVodSources();
      expect(controller.vodLatency.value.keys, containsAll(['a', 'b']));
      expect(controller.vodLatency.value.keys, isNot(contains('c')));
      expect(client.calls, hasLength(2));
      expect(
        client.calls.every((url) => !url.contains('c.example.com')),
        isTrue,
      );

      final before = client.calls.length;
      await controller.measureVodSources();
      expect(client.calls.length, before);

      await controller.measureVodSources(force: true);
      expect(client.calls.length, before + 2);
    },
  );
}
