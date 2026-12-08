import 'dart:io';

import 'package:bilipure/core/storage/settings_store.dart';
import 'package:bilipure/features/anime/metadata/anime_metadata_provider.dart';
import 'package:bilipure/features/anime/models/anime_item.dart';
import 'package:bilipure/features/anime/models/anime_subject_detail.dart';
import 'package:bilipure/features/anime/models/anime_watch_progress.dart';
import 'package:bilipure/features/anime/state/anime_providers.dart';
import 'package:bilipure/features/anime/models/anime_stream_models.dart';
import 'package:bilipure/features/anime/ui/anime_home_page.dart';
import 'package:bilipure/features/anime/ui/anime_player_page.dart';
import 'package:bilipure/providers/app_settings_provider.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _EmptySources extends AnimeSourcesController {
  @override
  Future<AnimeSourcesState> build() async => const AnimeSourcesState();
}

class _EmptyProgress extends AnimeProgressController {
  @override
  Future<List<AnimeWatchProgress>> build() async => const [];
}

class _FakeCatalog implements AnimeMetadataProvider, AnimeTrendingProvider {
  _FakeCatalog({this.richTimeline = false});

  final bool richTimeline;
  final List<String?> trendingTags = [];

  @override
  Future<List<AnimeTimelineDay>> fetchTimeline() async {
    final today = DateTime.now().weekday;
    final other = today == 1 ? 2 : 1;
    return [
      AnimeTimelineDay(
        weekday: today,
        items: richTimeline
            ? const [
                AnimeItem(
                  key: 'bangumi:10',
                  title: '高分新番',
                  coverUrl: '',
                  score: 9.3,
                  popularityCount: 5000,
                  source: AnimeCatalogSource.bangumi,
                ),
                AnimeItem(
                  key: 'bangumi:11',
                  title: '低分热番',
                  coverUrl: '',
                  score: 7.2,
                  popularityCount: 18000,
                  source: AnimeCatalogSource.bangumi,
                ),
              ]
            : const [
                AnimeItem(
                  key: 'pgc:1',
                  title: '放送中的番剧',
                  coverUrl: '',
                  seasonId: 1,
                  badge: '更新至第 3 话',
                ),
              ],
      ),
      AnimeTimelineDay(
        weekday: other,
        items: [
          AnimeItem(
            key: 'bangumi:20',
            title: '次日在追番',
            coverUrl: '',
            score: richTimeline ? 8.5 : null,
            source: richTimeline
                ? AnimeCatalogSource.bangumi
                : AnimeCatalogSource.pgc,
          ),
        ],
      ),
    ];
  }

  @override
  Future<AnimeIndexPage> fetchIndex({int page = 1}) async => AnimeIndexPage(
    items: const [
      AnimeItem(
        key: 'pgc:2',
        title: '索引番剧',
        coverUrl: '',
        seasonId: 2,
        score: 9.1,
      ),
    ],
    page: 1,
    hasMore: false,
  );

  @override
  Future<AnimeIndexPage> fetchTrending({
    String? tag,
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    trendingTags.add(tag);
    return AnimeIndexPage(
      items: [
        AnimeItem(
          key: 'bangumi:tr:${tag ?? 'all'}',
          title: '趋势-${tag ?? '全部'}',
          coverUrl: '',
          score: 8.9,
          source: AnimeCatalogSource.bangumi,
        ),
      ],
      page: page,
      hasMore: false,
    );
  }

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

class _FollowedProgress extends AnimeProgressController {
  @override
  Future<List<AnimeWatchProgress>> build() async => [
    AnimeWatchProgress(
      key: 'catalog:bangumi:10',
      kind: 'catalog',
      title: '高分新番',
      followed: true,
      updatedAt: DateTime(2026, 12, 3),
    ),
  ];
}

void main() {
  testWidgets('anime home switches four compact tabs without page chrome', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          animeCatalogProvider.overrideWith((ref) async => _FakeCatalog()),
          animeSourcesProvider.overrideWith(_EmptySources.new),
          animeProgressProvider.overrideWith(_EmptyProgress.new),
        ],
        child: const MaterialApp(home: Scaffold(body: AnimeHomePage())),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('放送表'), findsOneWidget);
    expect(find.text('热门趋势'), findsOneWidget);
    expect(find.text('番剧索引'), findsOneWidget);
    expect(find.text('搜番'), findsNothing);
    expect(find.byKey(const Key('anime-direct-search')), findsNothing);
    expect(find.text('追番记录'), findsOneWidget);
    expect(find.text('源管理'), findsOneWidget);
    // Timeline without real score/popularity must hide synthetic sort chips.
    expect(find.text('评分优先'), findsNothing);
    expect(find.text('热度优先'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const Key('anime-source-manager')),
        matching: find.text('0'),
      ),
      findsOneWidget,
    );
    expect(find.text('放送中的番剧'), findsOneWidget);

    await tester.tap(find.text('番剧索引'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('索引番剧'), findsOneWidget);

    await tester.tap(find.text('追番记录'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('还没有观看记录'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'anime player reports a missing source without touching playback',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            animeSourcesProvider.overrideWith(_EmptySources.new),
            animeProgressProvider.overrideWith(_EmptyProgress.new),
          ],
          child: MaterialApp(
            home: AnimePlayerPage(
              request: const AnimePlaybackRequest(
                hit: AnimeSearchHit(
                  sourceId: 'missing',
                  sourceName: 'missing',
                  title: '测试番剧',
                  detailUrl: 'https://example.com/detail',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('该源已不存在或已停用，请重新选择番源'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'timeline shows real-metric sorts, persists filter across weekdays, and trending switches tags',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = Directory.systemTemp.createTempSync('kirami_anime_home_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final catalog = _FakeCatalog(richTimeline: true);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsStoreProvider.overrideWithValue(SettingsStore(directory: dir)),
            animeCatalogProvider.overrideWith((ref) async => catalog),
            bangumiAnimeCatalogProvider.overrideWith((ref) async => catalog),
            biliAnimeCatalogProvider.overrideWith((ref) async => catalog),
            animeSourcesProvider.overrideWith(_EmptySources.new),
            animeProgressProvider.overrideWith(_FollowedProgress.new),
          ],
          child: const MaterialApp(home: Scaffold(body: AnimeHomePage())),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('评分优先'), findsOneWidget);
      expect(find.text('热度优先'), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const Key('timeline-filter-all'))).width,
        lessThan(120),
      );
      expect(
        tester.getTopLeft(find.byKey(const Key('timeline-filter-following'))).dy,
        tester.getTopLeft(find.byKey(const Key('timeline-filter-all'))).dy,
      );
      expect(find.text('高分新番'), findsOneWidget);
      expect(find.text('低分热番'), findsOneWidget);

      await tester.tap(find.byKey(const Key('timeline-filter-following')));
      await tester.pump(const Duration(milliseconds: 180));
      expect(find.text('高分新番'), findsOneWidget);
      expect(find.text('低分热番'), findsNothing);

      // Switch to another weekday where nothing is followed -> empty state + reset button.
      final otherLabel = DateTime.now().weekday == 1 ? '周二' : '周一';
      await tester.tap(find.text(otherLabel));
      await tester.pump(const Duration(milliseconds: 180));
      expect(find.byKey(const Key('timeline-reset-filter')), findsOneWidget);
      await tester.tap(find.byKey(const Key('timeline-reset-filter')));
      await tester.pump(const Duration(milliseconds: 180));
      expect(find.text('次日在追番'), findsOneWidget);

      // Switch to 热门趋势 and pick 奇幻 tag.
      await tester.tap(find.text('热门趋势'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      expect(find.text('趋势-全部'), findsOneWidget);

      await tester.tap(find.byKey(const Key('trending-tag-奇幻')));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('趋势-奇幻'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
