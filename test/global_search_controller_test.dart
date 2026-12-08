import 'dart:async';
import 'dart:io';

import 'package:bilipure/core/content/bili_search_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/search/search_direct.dart';
import 'package:bilipure/core/search/search_history_store.dart';
import 'package:bilipure/features/anime/metadata/anime_metadata_provider.dart';
import 'package:bilipure/features/anime/models/anime_item.dart';
import 'package:bilipure/features/anime/models/anime_subject_detail.dart';
import 'package:bilipure/features/anime/state/anime_providers.dart';
import 'package:bilipure/models/global_search.dart';
import 'package:bilipure/models/search_items.dart' as legacy;
import 'package:bilipure/models/video_summary.dart';
import 'package:bilipure/providers/global_search_provider.dart';
import 'package:bilipure/providers/search_providers.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_content_service.dart';
import 'support/fake_search_service.dart';

const _extraVideo = VideoSummary(
  bvid: 'BV1xx411c7mD',
  title: '更多视频',
  coverUrl: '',
  ownerName: 'UP 主甲',
  durationText: '01:00',
  viewCount: 1,
  danmakuCount: 0,
);

class _FakeSearchService extends BiliSearchService {
  _FakeSearchService()
    : super(BiliDioClient(cookies: CookieService(CookieJar())));

  final calls = <({legacy.SearchRequest request, int page})>[];
  final gatedKeywords = <String>{};
  Completer<void>? gate;

  @override
  Future<legacy.SearchPageData> fetch(
    legacy.SearchRequest request,
    int page, {
    CancelToken? cancelToken,
  }) async {
    calls.add((request: request, page: page));
    if (gate != null && gatedKeywords.contains(request.keyword)) {
      await gate!.future;
    }
    return _pageFor(request, page);
  }

  @override
  Future<legacy.SearchPageData> fetchBangumiOnly(
    legacy.SearchRequest request,
    int page, {
    CancelToken? cancelToken,
  }) async => legacy.SearchPageData(
    tab: legacy.SearchTab.bangumi,
    page: page,
    hasMore: false,
    bangumi: const [sampleBangumi],
  );

  @override
  Future<legacy.SearchPageData> fetchFilmTv(
    legacy.SearchRequest request,
    int page, {
    CancelToken? cancelToken,
  }) async => legacy.SearchPageData(
    tab: legacy.SearchTab.bangumi,
    page: page,
    hasMore: false,
    bangumi: const [sampleBangumi],
    films: const [sampleBangumi],
  );

  @override
  Future<List<legacy.SearchSuggestion>> suggest(
    String term, {
    CancelToken? cancelToken,
  }) async => const [];

  legacy.SearchPageData _pageFor(legacy.SearchRequest request, int page) {
    switch (request.tab) {
      case legacy.SearchTab.all:
        return legacy.SearchPageData(
          tab: legacy.SearchTab.all,
          page: page,
          hasMore: false,
          videos: const [sampleSearchVideo],
          users: const [sampleSearchUser],
          bangumi: const [sampleBangumi],
          films: const [sampleBangumi],
          live: const [sampleLive],
        );
      case legacy.SearchTab.video:
        return legacy.SearchPageData(
          tab: legacy.SearchTab.video,
          page: page,
          hasMore: page == 1,
          videos: page == 2
              ? const [sampleSearchVideo, _extraVideo]
              : const [sampleSearchVideo],
        );
      case legacy.SearchTab.bangumi:
        return legacy.SearchPageData(
          tab: legacy.SearchTab.bangumi,
          page: page,
          hasMore: false,
          bangumi: const [sampleBangumi],
        );
      case legacy.SearchTab.live:
        return legacy.SearchPageData(
          tab: legacy.SearchTab.live,
          page: page,
          hasMore: false,
          live: const [sampleLive],
        );
      case legacy.SearchTab.user:
        return legacy.SearchPageData(
          tab: legacy.SearchTab.user,
          page: page,
          hasMore: false,
          users: const [sampleSearchUser],
        );
    }
  }
}

class _FakeCatalog implements AnimeMetadataProvider {
  @override
  Future<List<AnimeTimelineDay>> fetchTimeline() async => const [];

  @override
  Future<AnimeIndexPage> fetchIndex({int page = 1}) async =>
      const AnimeIndexPage(items: [], page: 1, hasMore: false);

  @override
  Future<List<AnimeItem>> searchCatalog(String keyword, {int page = 1}) async =>
      const [];

  @override
  Future<List<AnimeItem>> searchAnime(String keyword) async => const [
    AnimeItem(key: 'pgc:9', title: '库内番剧', coverUrl: '', seasonId: 9),
  ];

  @override
  Future<AnimeSubjectDetail> fetchDetail(
    AnimeItem item, {
    bool refresh = false,
  }) async => throw UnimplementedError();
}

class _Harness {
  _Harness(this.container, this.controller);

  final ProviderContainer container;
  final GlobalSearchController controller;
}

_Harness _create(_FakeSearchService service) {
  final directory = Directory.systemTemp.createTempSync('global_search_');
  final container = ProviderContainer(
    overrides: [
      searchServiceProvider.overrideWith((ref) async => service),
      animeCatalogProvider.overrideWith((ref) async => _FakeCatalog()),
      animeRankedSourcesProvider.overrideWith((ref) => const []),
      searchHistoryStoreProvider.overrideWithValue(
        SearchHistoryStore(directory: directory),
      ),
    ],
  );
  addTearDown(() {
    try {
      directory.deleteSync(recursive: true);
    } catch (_) {}
  });
  addTearDown(container.dispose);
  return _Harness(container, container.read(globalSearchProvider.notifier));
}

void main() {
  test('submit fills independent slices', () async {
    final service = _FakeSearchService();
    final controller = _create(service).controller;
    await controller.submit('动画');

    expect(controller.state.keyword, '动画');
    expect(controller.state.searching, isFalse);
    expect(
      controller.videoSlice.value.items.single.bvid,
      sampleSearchVideo.bvid,
    );
    expect(
      controller.focusSlice.value.pgc.single.seasonId,
      sampleBangumi.seasonId,
    );
    expect(controller.focusSlice.value.library.single.seasonId, 9);
    expect(controller.userSlice.value.items.single.mid, sampleSearchUser.mid);
    expect(controller.liveSlice.value.items.single.roomId, sampleLive.roomId);
    expect(controller.vodSlice.value.total, 0);
    expect(controller.vodSlice.value.loading, isFalse);
    expect(controller.textController.text, '动画');

    await pumpEventQueue();
    expect(controller.history.value, contains('动画'));
  });

  test('direct targets are parsed and the text field follows submit', () async {
    final service = _FakeSearchService();
    final controller = _create(service).controller;
    await controller.submit('  BV1xx411c7mD  ');

    expect(controller.state.keyword, 'BV1xx411c7mD');
    expect(controller.textController.text, 'BV1xx411c7mD');
    expect(controller.directTarget.value?.kind, SearchDirectKind.video);
    expect(controller.directTarget.value?.value, 'BV1xx411c7mD');
  });

  test('scope follows context until the user locks it', () async {
    final service = _FakeSearchService();
    final controller = _create(service).controller;
    controller.syncContext('/anime/123');
    expect(controller.state.scope, SearchScope.bangumi);
    controller.syncContext('/live/1');
    expect(controller.state.scope, SearchScope.live);
    controller.syncContext('/');
    expect(controller.state.scope, SearchScope.all);

    await controller.setScope(SearchScope.ft);
    expect(controller.state.scope, SearchScope.ft);
    expect(controller.scopeLocked, isTrue);
    controller.syncContext('/anime');
    expect(controller.state.scope, SearchScope.ft);
  });

  test('a slow stale session cannot overwrite newer results', () async {
    final service = _FakeSearchService()
      ..gatedKeywords.add('旧')
      ..gate = Completer<void>();
    final controller = _create(service).controller;

    final stale = controller.submit('旧');
    await controller.submit('新');
    expect(
      controller.videoSlice.value.items.single.bvid,
      sampleSearchVideo.bvid,
    );

    service.gate!.complete();
    await stale;
    expect(
      controller.videoSlice.value.items.single.bvid,
      sampleSearchVideo.bvid,
    );
    expect(
      controller.focusSlice.value.pgc.single.seasonId,
      sampleBangumi.seasonId,
    );
  });

  test('load more merges and dedupes video results', () async {
    final service = _FakeSearchService();
    final controller = _create(service).controller;
    await controller.submit('视频');
    expect(controller.videoSlice.value.items, hasLength(1));
    expect(controller.videoSlice.value.hasMore, isTrue);

    await controller.loadMoreVideos();
    expect(controller.videoSlice.value.items.map((item) => item.bvid), [
      sampleSearchVideo.bvid,
      _extraVideo.bvid,
    ]);
    expect(controller.videoSlice.value.page, 2);
    expect(controller.videoSlice.value.hasMore, isFalse);
    expect(controller.videoSlice.value.loadingMore, isFalse);
  });

  test('dispose cancels an in-flight search safely', () async {
    final service = _FakeSearchService()
      ..gatedKeywords.add('旧')
      ..gate = Completer<void>();
    final harness = _create(service);
    final controller = harness.controller;
    final pending = controller.submit('旧');
    await pumpEventQueue();

    harness.container.dispose();
    service.gate!.complete();
    await pending;
    await pumpEventQueue();
  });
}
