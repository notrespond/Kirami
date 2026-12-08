import 'dart:async';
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
import 'package:bilipure/features/anime/models/anime_watch_progress.dart';
import 'package:bilipure/features/anime/models/vod_search_scope.dart';
import 'package:bilipure/features/anime/state/anime_providers.dart';
import 'package:bilipure/features/anime/ui/anime_aggregated_poster_card.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/global_search.dart';
import 'package:bilipure/models/search_items.dart' as legacy;
import 'package:bilipure/models/video_summary.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/search_providers.dart';
import 'package:bilipure/ui/pages/search/search_page.dart';
import 'package:bilipure/ui/pages/search/widgets/search_cards.dart';
import 'package:bilipure/ui/pages/search/widgets/search_navigation.dart';
import 'package:bilipure/ui/widgets/player_exit_scope.dart';
import 'package:bilipure/ui/widgets/skeleton/bili_skeleton_templates.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'support/fake_content_service.dart';

class _AnonymousAccount extends AccountController {
  @override
  Future<Account?> build() async => null;
}

class _Sources extends AnimeSourcesController {
  _Sources(this.sources);

  final List<AnimeSource> sources;

  @override
  Future<AnimeSourcesState> build() async =>
      AnimeSourcesState(sources: sources, cacheOnly: false);
}

class _Progress extends AnimeProgressController {
  _Progress(this.records);

  final List<AnimeWatchProgress> records;

  @override
  Future<List<AnimeWatchProgress>> build() async => records;
}

class _Catalog implements AnimeMetadataProvider {
  _Catalog(this.items);

  final List<AnimeItem> items;

  @override
  Future<List<AnimeTimelineDay>> fetchTimeline() async => const [];

  @override
  Future<AnimeIndexPage> fetchIndex({int page = 1}) async =>
      const AnimeIndexPage(items: [], page: 1, hasMore: false);

  @override
  Future<List<AnimeItem>> searchCatalog(String keyword, {int page = 1}) async =>
      const [];

  @override
  Future<List<AnimeItem>> searchAnime(String keyword) async => items;

  @override
  Future<AnimeSubjectDetail> fetchDetail(
    AnimeItem item, {
    bool refresh = false,
  }) async => throw UnimplementedError();
}

class _SearchService extends BiliSearchService {
  _SearchService(this.onFetch)
    : super(BiliDioClient(cookies: CookieService(CookieJar())));

  final legacy.SearchPageData Function(
    String keyword,
    legacy.SearchRequest request,
  )
  onFetch;

  @override
  Future<legacy.SearchPageData> fetch(
    legacy.SearchRequest request,
    int page, {
    CancelToken? cancelToken,
  }) async => onFetch(request.keyword, request);

  @override
  Future<legacy.SearchPageData> fetchBangumiOnly(
    legacy.SearchRequest request,
    int page, {
    CancelToken? cancelToken,
  }) async => legacy.SearchPageData(
    tab: legacy.SearchTab.bangumi,
    page: page,
    hasMore: false,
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
  );

  @override
  Future<List<legacy.SearchSuggestion>> suggest(
    String term, {
    CancelToken? cancelToken,
  }) async => const [];
}

class _Parser extends AnimeSourceParser {
  _Parser({
    this.hits = const [],
    this.hitsBySource,
    this.gate,
  }) : super(AnimeHttpClient());

  final List<AnimeSearchHit> hits;
  final Map<String, List<AnimeSearchHit>>? hitsBySource;
  Completer<void>? gate;

  @override
  Future<List<AnimeSearchHit>> search(
    AnimeSource source,
    String keyword, {
    CancelToken? cancelToken,
    VodSearchScope? scope,
  }) async {
    await gate?.future;
    final map = hitsBySource;
    if (map != null) return map[source.id] ?? const [];
    return hits;
  }
}

const _film = legacy.BangumiSearchItem(
  seasonId: 0,
  title: '单挑荒野：水之章',
  coverUrl: '',
  subtitle: '',
  url: 'https://www.bilibili.com/bangumi/play/ss100',
  desc: '荒野求生纪录片。',
  seasonTypeName: '纪录片',
);

const _anime = legacy.BangumiSearchItem(
  seasonId: 400602,
  title: '葬送的芙莉莲',
  coverUrl: '',
  subtitle: '全 28 话',
  desc: '精灵魔法使的旅途。',
  seasonTypeName: '番剧',
);

const _liveActionFilm = legacy.BangumiSearchItem(
  seasonId: 500,
  title: '某真人电影',
  coverUrl: '',
  subtitle: '',
  desc: '真人影视。',
  seasonTypeName: '电影',
);

const _source = AnimeSource(
  id: 'omo',
  name: 'OmoFun动漫视频网',
  type: AnimeSourceType.maccmsJson,
  latencyMs: 120,
);

final _vodHit = AnimeSearchHit(
  sourceId: 'omo',
  sourceName: 'OmoFun动漫视频网',
  title: '葬送的芙莉莲',
  detailUrl: 'https://example.com/1',
  latestEpisode: '更新至 28 集',
  year: '2023',
);

legacy.SearchPageData _emptyPage(legacy.SearchTab tab) =>
    legacy.SearchPageData(tab: tab, page: 1, hasMore: false);

Future<void> _pumpSearch(
  WidgetTester tester, {
  required String keyword,
  required SearchScope scope,
  required _SearchService service,
  _Parser? parser,
  List<AnimeSource> sources = const [],
  List<AnimeItem> library = const [],
  List<AnimeWatchProgress> records = const [],
}) async {
  final directory = Directory.systemTemp.createTempSync('search-page-');
  addTearDown(() {
    try {
      directory.deleteSync(recursive: true);
    } catch (_) {}
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        accountProvider.overrideWith(_AnonymousAccount.new),
        searchServiceProvider.overrideWith((ref) async => service),
        searchHistoryStoreProvider.overrideWithValue(
          SearchHistoryStore(directory: directory),
        ),
        animeCatalogProvider.overrideWith((ref) async => _Catalog(library)),
        animeSourcesProvider.overrideWith(() => _Sources(sources)),
        animeRankedSourcesProvider.overrideWith((ref) => sources),
        animeProgressProvider.overrideWith(() => _Progress(records)),
        animeSourceParserProvider.overrideWith((ref) => parser ?? _Parser()),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: SearchPage(keyword: keyword, scope: scope),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 80));
  await tester.pump(const Duration(milliseconds: 320));
}

void main() {
  testWidgets(
    'empty-eps film keeps a 196 spotlight and late VOD does not resize it',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gate = Completer<void>();
      final parser = _Parser(gate: gate);
      final service = _SearchService((keyword, request) {
        if (request.tab == legacy.SearchTab.bangumi) {
          return legacy.SearchPageData(
            tab: legacy.SearchTab.bangumi,
            page: 1,
            hasMore: false,
            bangumi: const [_film],
            films: const [_film],
          );
        }
        return _emptyPage(request.tab);
      });
      await _pumpSearch(
        tester,
        keyword: '单挑荒野',
        scope: SearchScope.all,
        service: service,
        parser: parser,
        sources: const [_source],
      );
      expect(find.byKey(const Key('spotlight-row')), findsOneWidget);
      expect(find.text('单挑荒野：水之章'), findsWidgets);
      final before = tester.getSize(find.byKey(const Key('spotlight-row')));
      expect(before.height, 196);

      gate.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        tester.getSize(find.byKey(const Key('spotlight-row'))).height,
        196,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('bangumi tab never mixes media_ft films', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = _SearchService((keyword, request) {
      if (request.tab == legacy.SearchTab.bangumi) {
        return legacy.SearchPageData(
          tab: legacy.SearchTab.bangumi,
          page: 1,
          hasMore: false,
          bangumi: const [_anime, _liveActionFilm],
          films: const [_liveActionFilm],
        );
      }
      return _emptyPage(request.tab);
    });
    await _pumpSearch(
      tester,
      keyword: '葬送的芙莉莲',
      scope: SearchScope.all,
      service: service,
    );
    await tester.tap(find.text('番剧').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('葬送的芙莉莲'), findsWidgets);
    expect(find.text('某真人电影'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pure UGC hides the spotlight and keeps only videos', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = _SearchService((keyword, request) {
      if (request.tab == legacy.SearchTab.video) {
        return legacy.SearchPageData(
          tab: legacy.SearchTab.video,
          page: 1,
          hasMore: false,
          videos: const [sampleSearchVideo],
        );
      }
      return _emptyPage(request.tab);
    });
    await _pumpSearch(
      tester,
      keyword: '钢铁雄心4',
      scope: SearchScope.all,
      service: service,
    );
    expect(find.byKey(const Key('spotlight-row')), findsNothing);
    expect(find.text('搜索结果视频'), findsOneWidget);
    expect(find.text('B 站相关视频'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('VOD tab shows cleaned source names and can erase the old UI', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = _SearchService(
      (keyword, request) => _emptyPage(request.tab),
    );
    await _pumpSearch(
      tester,
      keyword: '葬送的芙莉莲',
      scope: SearchScope.all,
      service: service,
      parser: _Parser(hits: [_vodHit]),
      sources: const [_source],
    );
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(SearchSkeletonView), findsNothing);
    await tester.tap(find.text('片源直搜').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const Key('search-latency-button')), findsOneWidget);
    expect(find.byType(AnimeAggregatedPosterCard), findsOneWidget);
    expect(find.byType(SearchVodCard), findsNothing);
    expect(find.text('1 源'), findsOneWidget);
    expect(find.text('OmoFun'), findsOneWidget);
    expect(find.text('葬送的芙莉莲'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'VOD and FT tabs aggregate multi-source hits into 3:4 poster grid with source filters and picker',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.physicalSize = const Size(1280, 900);

      const sakura = AnimeSource(
        id: 'sakura',
        name: '樱花动漫',
        type: AnimeSourceType.maccmsJson,
        latencyMs: 80,
      );
      const mx = AnimeSource(
        id: 'mx',
        name: 'MX动漫',
        type: AnimeSourceType.maccmsJson,
        latencyMs: 140,
      );
      final sakuraHits = [
        const AnimeSearchHit(
          sourceId: 'sakura',
          sourceName: '樱花动漫',
          title: '魔法少女育成计划restart',
          detailUrl: 'https://sakura.example.com/1',
          latestEpisode: '第12集',
        ),
        const AnimeSearchHit(
          sourceId: 'sakura',
          sourceName: '樱花动漫',
          title: 'Dreamland',
          detailUrl: 'https://sakura.example.com/2',
        ),
      ];
      final mxHits = [
        const AnimeSearchHit(
          sourceId: 'mx',
          sourceName: 'MX动漫',
          title: '魔法少女育成计划restart',
          detailUrl: 'https://mx.example.com/1',
          latestEpisode: '更新至12集',
        ),
      ];

      final service = _SearchService(
        (keyword, request) => _emptyPage(request.tab),
      );
      await _pumpSearch(
        tester,
        keyword: 're',
        scope: SearchScope.all,
        service: service,
        parser: _Parser(
          hitsBySource: {'sakura': sakuraHits, 'mx': mxHits},
        ),
        sources: const [sakura, mx],
      );

      // 1. Film/TV tab ('影视 -> 内置片源') also renders 3:4 aggregated posters.
      await tester.tap(find.text('影视').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('内置片源'), findsWidgets);
      expect(find.byType(AnimeAggregatedPosterCard), findsNWidgets(2));
      expect(find.byType(SearchVodCard), findsNothing);

      // 2. VOD tab merges same-title works and exposes source filter chips.
      await tester.tap(find.text('片源直搜').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(AnimeAggregatedPosterCard), findsNWidgets(2));
      expect(find.byType(SearchVodCard), findsNothing);
      expect(find.text('2 源'), findsOneWidget);
      expect(find.text('1 源'), findsOneWidget);
      expect(find.text('樱花动漫 · MX动漫'), findsOneWidget);
      expect(find.text('全部源 (2)'), findsOneWidget);
      expect(find.text('樱花动漫 (2)'), findsOneWidget);
      expect(find.text('MX动漫 (1)'), findsOneWidget);

      // Verify 3:4 portrait aspect ratio & multi-width responsiveness without overflow.
      final aspect = tester.widget<AspectRatio>(
        find
            .descendant(
              of: find.byType(AnimeAggregatedPosterCard).first,
              matching: find.byType(AspectRatio),
            )
            .first,
      );
      expect(aspect.aspectRatio, closeTo(0.75, 0.001));
      for (final width in [1280.0, 960.0, 720.0, 500.0, 360.0]) {
        tester.view.physicalSize = Size(width, 900);
        await tester.pump();
        expect(tester.takeException(), isNull, reason: 'width $width');
      }
      tester.view.physicalSize = const Size(1280, 900);
      await tester.pump();

      // 3. Filtering to single source isolates only that source's results.
      await tester.tap(find.byKey(const ValueKey('vod-source-chip-mx')));
      await tester.pump();
      expect(find.byType(AnimeAggregatedPosterCard), findsOneWidget);
      expect(find.text('魔法少女育成计划restart'), findsOneWidget);
      expect(find.text('Dreamland'), findsNothing);

      // 4. Switching back to all sources restores aggregated group and opens picker on tap.
      await tester.tap(find.byKey(const Key('vod-source-chip-all')));
      await tester.pump();
      expect(find.byType(AnimeAggregatedPosterCard), findsNWidgets(2));

      await tester.tap(find.text('魔法少女育成计划restart'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      // Source picker opens pre-populated with both source groups.
      expect(find.byKey(const ValueKey('entrance:sakura')), findsOneWidget);
      expect(find.byKey(const ValueKey('entrance:mx')), findsOneWidget);
      expect(find.text('第12集'), findsWidgets);
      expect(find.text('更新至12集'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'openSearchVideo and openSearchUser push routes so returning goes back to search instead of home',
    (tester) async {
      const sampleVideo = VideoSummary(
        aid: 99,
        bvid: 'BV1xx411c7mD',
        title: '搜索视频条目',
        ownerName: '搜索作者',
        ownerMid: 888,
        coverUrl: '',
        viewCount: 100,
        danmakuCount: 5,
        durationText: '02:00',
      );
      const sampleUser = legacy.SearchUserItem(
        mid: 888,
        name: '搜索作者',
        faceUrl: '',
        level: 6,
        sign: '',
        fans: 10,
        videoCount: 2,
      );

      final router = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(
            path: '/',
            builder: (context, _) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => context.go('/search?q=flutter'),
                  child: const Text('去搜索'),
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/search',
            builder: (context, state) => Scaffold(
              body: Column(
                children: [
                  Text('SEARCH:${state.uri.queryParameters['q']}'),
                  TextButton(
                    onPressed: () => openSearchVideo(context, sampleVideo),
                    child: const Text('打开搜索视频'),
                  ),
                  TextButton(
                    onPressed: () => openSearchUser(context, sampleUser),
                    child: const Text('打开搜索UP'),
                  ),
                ],
              ),
            ),
          ),
          GoRoute(
            path: '/player',
            builder: (context, state) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => popPlayerRoute(context),
                  child: Text('PLAYER:${state.uri.queryParameters['bvid']}'),
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/profile',
            builder: (context, state) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => context.pop(),
                  child: Text('PROFILE:${state.uri.queryParameters['mid']}'),
                ),
              ),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      await tester.tap(find.text('去搜索'));
      await tester.pumpAndSettle();
      expect(find.text('SEARCH:flutter'), findsOneWidget);

      await tester.tap(find.text('打开搜索视频'));
      await tester.pumpAndSettle();
      expect(find.text('PLAYER:BV1xx411c7mD'), findsOneWidget);

      await tester.tap(find.text('PLAYER:BV1xx411c7mD'));
      await tester.pumpAndSettle();
      expect(find.text('SEARCH:flutter'), findsOneWidget);

      await tester.tap(find.text('打开搜索UP'));
      await tester.pumpAndSettle();
      expect(find.text('PROFILE:888'), findsOneWidget);

      await tester.tap(find.text('PROFILE:888'));
      await tester.pumpAndSettle();
      expect(find.text('SEARCH:flutter'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
