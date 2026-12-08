import 'dart:io';
import 'dart:ui' as ui;

import 'package:bilipure/core/content/bili_search_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/search/search_history_store.dart';
import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/features/anime/engine/anime_http_client.dart';
import 'package:bilipure/features/anime/engine/anime_source_parser.dart';
import 'package:bilipure/features/anime/metadata/anime_metadata_provider.dart';
import 'package:bilipure/features/anime/models/anime_item.dart';
import 'package:bilipure/features/anime/models/anime_source.dart';
import 'package:bilipure/features/anime/models/anime_subject_detail.dart';
import 'package:bilipure/features/anime/models/anime_watch_progress.dart';
import 'package:bilipure/features/anime/models/vod_search_scope.dart';
import 'package:bilipure/features/anime/state/anime_providers.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/global_search.dart';
import 'package:bilipure/models/search_items.dart' as legacy;
import 'package:bilipure/models/video_summary.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/global_search_provider.dart';
import 'package:bilipure/providers/search_providers.dart';
import 'package:bilipure/ui/pages/search/search_page.dart';
import 'package:bilipure/ui/widgets/global_omnibox.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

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
  @override
  Future<List<AnimeWatchProgress>> build() async => const [];
}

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

class _FastHttpClient extends AnimeHttpClient {
  @override
  Future<AnimeHttpResponse> head(
    String url, {
    Map<String, String> headers = const {},
    CancelToken? cancelToken,
    Duration timeout = const Duration(seconds: 3),
    bool verifySsl = true,
  }) async => AnimeHttpResponse(
    text: '',
    uri: Uri.parse(url),
    headers: const {},
    statusCode: 200,
  );
}

class _Parser extends AnimeSourceParser {
  _Parser() : super(AnimeHttpClient());

  @override
  Future<List<AnimeSearchHit>> search(
    AnimeSource source,
    String keyword, {
    CancelToken? cancelToken,
    VodSearchScope? scope,
  }) async {
    if (keyword == '葬送的芙莉莲') {
      return [
        AnimeSearchHit(
          sourceId: source.id,
          sourceName: source.name,
          title: '葬送的芙莉莲',
          detailUrl: 'https://example.com/frieren',
          latestEpisode: '更新至 28 集',
          year: '2023',
          tags: const ['动画', '奇幻'],
        ),
      ];
    }
    if (keyword == '单挑荒野') {
      return [
        AnimeSearchHit(
          sourceId: source.id,
          sourceName: source.name,
          title: '单挑荒野：水之章',
          detailUrl: 'https://example.com/wild',
          latestEpisode: '全 8 集',
          year: '2025',
          tags: const ['纪录片', '荒野'],
        ),
      ];
    }
    return const [];
  }
}

const _film = legacy.BangumiSearchItem(
  seasonId: 0,
  title: '单挑荒野：水之章',
  coverUrl: '',
  subtitle: '',
  url: 'https://www.bilibili.com/bangumi/play/ss100',
  desc: '荒野求生纪录片，主持人在极端环境中独自生存。',
  seasonTypeName: '纪录片',
  score: 9.7,
  pubtime: 1710000000,
  areas: '英国',
);

const _anime = legacy.BangumiSearchItem(
  seasonId: 400602,
  title: '葬送的芙莉莲',
  coverUrl: '',
  subtitle: '全 28 话',
  desc: '勇者一行击败魔王之后，精灵魔法使芙莉莲踏上理解人类的旅途。',
  seasonTypeName: '番剧',
  score: 9.8,
  pubtime: 1690000000,
  areas: '日本',
);

const _videos = <VideoSummary>[
  VideoSummary(
    bvid: 'BV1GJ411x7h8',
    title: '单挑荒野：水之章 第一集',
    coverUrl: '',
    ownerName: '影视飓风',
    durationText: '12:40',
    viewCount: 1280000,
    danmakuCount: 3200,
  ),
];

const _sources = [
  AnimeSource(
    id: 'omo',
    name: '番茄动漫 二次元的异世界之旅',
    type: AnimeSourceType.maccmsJson,
    latencyMs: 120,
    baseUrl: 'https://omo.example.com',
  ),
  AnimeSource(
    id: 'miku',
    name: '动漫MIKU',
    type: AnimeSourceType.maccmsJson,
    latencyMs: 260,
    apiUrl: 'https://miku.example.com/api.php/provide/vod',
  ),
  AnimeSource(
    id: 'mx',
    name: 'MX动漫',
    type: AnimeSourceType.htmlCss,
    latencyMs: 640,
    baseUrl: 'https://mx.example.com',
  ),
];

legacy.SearchPageData _empty(legacy.SearchTab tab) =>
    legacy.SearchPageData(tab: tab, page: 1, hasMore: false);

legacy.SearchPageData _fetch(String keyword, legacy.SearchRequest request) {
  if (request.tab == legacy.SearchTab.bangumi) {
    if (keyword == '单挑荒野') {
      return legacy.SearchPageData(
        tab: legacy.SearchTab.bangumi,
        page: 1,
        hasMore: false,
        bangumi: const [_film],
        films: const [_film],
      );
    }
    if (keyword == '葬送的芙莉莲') {
      return legacy.SearchPageData(
        tab: legacy.SearchTab.bangumi,
        page: 1,
        hasMore: false,
        bangumi: const [_anime],
        films: const [],
      );
    }
    return _empty(legacy.SearchTab.bangumi);
  }
  if (request.tab == legacy.SearchTab.video) {
    if (keyword == '钢铁雄心4') {
      return legacy.SearchPageData(
        tab: legacy.SearchTab.video,
        page: 1,
        hasMore: false,
        videos: const <VideoSummary>[
          VideoSummary(
            bvid: 'BV1xx411c7mD',
            title: '钢铁雄心4 新手入门全流程',
            coverUrl: '',
            ownerName: '游戏区UP',
            durationText: '35:20',
            viewCount: 258000,
            danmakuCount: 1280,
          ),
          VideoSummary(
            bvid: 'BV1GJ411x7h7',
            title: '钢铁雄心4 德国速通实况',
            coverUrl: '',
            ownerName: '策略游戏研究所',
            durationText: '48:02',
            viewCount: 96000,
            danmakuCount: 460,
          ),
        ],
      );
    }
    return legacy.SearchPageData(
      tab: legacy.SearchTab.video,
      page: 1,
      hasMore: false,
      videos: request.keyword == '单挑荒野' ? _videos : const [],
    );
  }
  return _empty(request.tab);
}

class _Probe extends StatelessWidget {
  const _Probe({required this.keyword, required this.brightness});

  final String keyword;
  final Brightness brightness;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.build(brightness),
      home: Builder(
        builder: (context) => Scaffold(
          body: SafeArea(
            child: Column(
              children: [
                Container(
                  height: 56,
                  color: Theme.of(context).colorScheme.surface,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Expanded(
                        child: Align(
                          alignment: Alignment.center,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 640),
                            child: GlobalOmnibox(
                              compact: false,
                              onSearch: (_) {},
                              onDirect: (_) {},
                              onVodSearch: (_) {},
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: SearchPage(keyword: keyword, scope: SearchScope.all),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('global search phase2 visual probe', (tester) async {
    tester.view.physicalSize = const Size(1200, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final directory = await Directory.systemTemp.createTemp('phase2-ui-');
    final service = _SearchService(_fetch);
    final screenshotKey = GlobalKey();

    Future<void> capture(String name) async {
      const path = String.fromEnvironment('BILIPURE_CAPTURE_DIR');
      if (path.isEmpty) return;
      await Directory(path).create(recursive: true);
      final boundary =
          screenshotKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$path/$name.png').writeAsBytes(data!.buffer.asUint8List());
      image.dispose();
    }

    Future<void> pumpProbe(
      String keyword,
      Brightness brightness,
      Size size,
    ) async {
      tester.view.physicalSize = size;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accountProvider.overrideWith(_AnonymousAccount.new),
            searchServiceProvider.overrideWith((ref) async => service),
            searchHistoryStoreProvider.overrideWithValue(
              SearchHistoryStore(directory: directory),
            ),
            animeCatalogProvider.overrideWith((ref) async => _Catalog()),
            animeSourcesProvider.overrideWith(() => _Sources(_sources)),
            animeRankedSourcesProvider.overrideWith((ref) => _sources),
            animeProgressProvider.overrideWith(_Progress.new),
            animeSourceParserProvider.overrideWith((ref) => _Parser()),
            animeHttpClientProvider.overrideWith((ref) => _FastHttpClient()),
          ],
          child: RepaintBoundary(
            key: screenshotKey,
            child: _Probe(keyword: keyword, brightness: brightness),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
    }

    await pumpProbe('单挑荒野', Brightness.dark, const Size(1200, 820));
    await capture('film-dark-1200');
    final container = ProviderScope.containerOf(
      tester.element(find.byType(GlobalOmnibox)),
    );
    container.read(globalSearchProvider.notifier).history.value = const [
      '葬送的芙莉莲',
      '单挑荒野',
    ];
    await tester.tap(find.byKey(const Key('global-search')));
    await tester.pump(const Duration(milliseconds: 350));
    await capture('omnibox-dark-1200');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await pumpProbe('葬送的芙莉莲', Brightness.light, const Size(1200, 820));
    await capture('bangumi-light-1200');
    await tester.tap(find.text('番剧').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await capture('bangumi-tab-light-1200');
    await tester.tap(find.text('片源直搜').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await capture('vod-tab-light-1200');
    await pumpProbe('钢铁雄心4', Brightness.dark, const Size(600, 820));
    await capture('ugc-dark-600');
    await pumpProbe('单挑荒野', Brightness.light, const Size(600, 820));
    await capture('film-light-600');
    await pumpProbe('单挑荒野', Brightness.dark, const Size(360, 820));
    await capture('film-dark-360');

    try {
      directory.deleteSync(recursive: true);
    } catch (_) {}
  });
}
