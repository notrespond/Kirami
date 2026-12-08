import 'package:bilipure/core/content/bili_search_service.dart';
import 'package:dio/dio.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/models/search_items.dart';
import 'package:cookie_jar/cookie_jar.dart';

import 'fake_content_service.dart';

/// Offline search service used by shell-wide layout tests. It never touches
/// the network and always resolves to an empty page.
class EmptySearchService extends BiliSearchService {
  EmptySearchService()
    : super(BiliDioClient(cookies: CookieService(CookieJar())));

  @override
  Future<SearchPageData> fetch(
    SearchRequest request,
    int page, {
    CancelToken? cancelToken,
  }) async => SearchPageData(tab: request.tab, page: page, hasMore: false);

  @override
  Future<SearchPageData> fetchBangumiOnly(
    SearchRequest request,
    int page, {
    CancelToken? cancelToken,
  }) async => SearchPageData(tab: request.tab, page: page, hasMore: false);

  @override
  Future<SearchPageData> fetchFilmTv(
    SearchRequest request,
    int page, {
    CancelToken? cancelToken,
  }) async => SearchPageData(tab: request.tab, page: page, hasMore: false);

  @override
  Future<List<SearchSuggestion>> suggest(
    String term, {
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<List<SearchHotWord>> hotWords() async => const [];
}

/// Deterministic search results backed by the shared fake fixtures.
class FakeSearchService extends BiliSearchService {
  FakeSearchService()
    : super(BiliDioClient(cookies: CookieService(CookieJar())));

  @override
  Future<SearchPageData> fetch(
    SearchRequest request,
    int page, {
    CancelToken? cancelToken,
  }) async {
    switch (request.tab) {
      case SearchTab.all:
      case SearchTab.video:
        return SearchPageData(
          tab: request.tab,
          page: page,
          hasMore: false,
          videos: const [sampleSearchVideo],
        );
      case SearchTab.bangumi:
        return SearchPageData(
          tab: request.tab,
          page: page,
          hasMore: false,
          bangumi: const [sampleBangumi],
        );
      case SearchTab.live:
        return SearchPageData(
          tab: request.tab,
          page: page,
          hasMore: false,
          live: const [sampleLive],
        );
      case SearchTab.user:
        return SearchPageData(
          tab: request.tab,
          page: page,
          hasMore: false,
          users: const [sampleSearchUser],
        );
    }
  }

  @override
  Future<SearchPageData> fetchBangumiOnly(
    SearchRequest request,
    int page, {
    CancelToken? cancelToken,
  }) async => SearchPageData(
    tab: request.tab,
    page: page,
    hasMore: false,
    bangumi: const [sampleBangumi],
  );

  @override
  Future<SearchPageData> fetchFilmTv(
    SearchRequest request,
    int page, {
    CancelToken? cancelToken,
  }) async => SearchPageData(
    tab: request.tab,
    page: page,
    hasMore: false,
    films: const [sampleBangumi],
  );

  @override
  Future<List<SearchSuggestion>> suggest(
    String term, {
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<List<SearchHotWord>> hotWords() async => const [];
}

const sampleSearchUser = SearchUserItem(
  mid: 10001,
  name: '搜索UP主',
  faceUrl: '',
  level: 6,
  fans: 1234,
  videoCount: 56,
  sign: '测试签名',
);
