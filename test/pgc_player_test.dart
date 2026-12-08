import 'package:dio/dio.dart';
import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/features/anime/danmaku/anime_danmaku_controller.dart';
import 'package:bilipure/features/anime/engine/anime_source_fallback.dart';
import 'package:bilipure/features/anime/models/anime_item.dart';
import 'package:bilipure/features/anime/models/anime_source.dart';
import 'package:bilipure/features/anime/models/anime_stream_models.dart';
import 'package:bilipure/features/anime/models/pgc_models.dart';
import 'package:bilipure/features/anime/pgc_navigation.dart';
import 'package:bilipure/features/anime/ui/anime_player_page.dart';
import 'package:bilipure/models/history_entry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses ss and ep PGC targets', () {
    final ss = parsePgcTarget(
      'https://www.bilibili.com/bangumi/play/ss324706?from=search',
    );
    expect(ss?.seasonId, 324706);
    expect(ss?.epId, 0);

    final ep = parsePgcTarget('直达 ep7332806');
    expect(ep?.epId, 7332806);
    expect(ep?.seasonId, 0);
    expect(parsePgcTarget('BV1xx411c7mD'), isNull);
  });

  testWidgets('movie PGC panel hides the episode grid and shows sources', (
    tester,
  ) async {
    final season = _season(isMovie: true);
    var official = 0;
    var next = 0;
    AnimeSource? chosen;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(Brightness.dark),
        home: Scaffold(
          body: SizedBox(
            width: 300,
            height: 640,
            child: AnimePgcPanel(
              season: season,
              currentEpisodeIndex: 0,
              officialActive: true,
              currentSourceId: 'bili_pgc',
              sourceLabel: 'B站官源',
              officialRestricted: true,
              sources: const [_source],
              notice: '该集仅试看',
              onOfficial: () => official++,
              onSource: (source) => chosen = source,
              onNextSource: () => next++,
              onEpisode: (_) {},
              onSearchAgain: () {},
            ),
          ),
        ),
      ),
    );

    expect(find.text('播放源'), findsOneWidget);
    expect(find.text('B站官源'), findsOneWidget);
    expect(find.text('B站官源（受限）'), findsOneWidget);
    expect(find.text('共2源'), findsOneWidget);
    expect(find.text('示例源'), findsNothing);
    expect(find.text('该集仅试看'), findsOneWidget);
    expect(find.textContaining('选集'), findsNothing);
    expect(find.textContaining('2024'), findsOneWidget);
    expect(find.text('电影 · 共 1 集'), findsOneWidget);

    await tester.tap(find.byKey(const Key('pgc-source-selector')));
    await tester.pumpAndSettle();
    expect(find.text('示例源'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pgc-source-official')));
    await tester.pumpAndSettle();
    expect(official, 1);

    await tester.tap(find.byKey(const Key('pgc-source-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pgc-source-demo')));
    await tester.pumpAndSettle();
    expect(chosen?.id, 'demo');

    await tester.tap(find.byKey(const Key('pgc-next-source')));
    expect(next, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PGC source menu pins official, sorts latency and groups slow', (
    tester,
  ) async {
    const sources = [
      AnimeSource(
        id: 'slow',
        name: '慢源官网 (slow.example)',
        type: AnimeSourceType.maccmsJson,
        apiUrl: 'https://example/slow',
        latencyMs: 3200,
      ),
      AnimeSource(
        id: 'timeout',
        name: '超时源',
        type: AnimeSourceType.maccmsJson,
        apiUrl: 'https://example/timeout',
        latencyMs: -1,
      ),
      AnimeSource(
        id: 'fast',
        name: '快速源官网 (fast.example)',
        type: AnimeSourceType.maccmsJson,
        apiUrl: 'https://example/fast',
        latencyMs: 120,
      ),
      AnimeSource(
        id: 'medium',
        name: '中速源',
        type: AnimeSourceType.maccmsJson,
        apiUrl: 'https://example/medium',
        latencyMs: 900,
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(Brightness.dark),
        home: Scaffold(
          body: SizedBox(
            width: 340,
            height: 640,
            child: AnimePgcPanel(
              season: _season(isMovie: true),
              currentEpisodeIndex: 0,
              officialActive: false,
              currentSourceId: 'fast',
              sourceLabel: '快速源官网 (fast.example)',
              officialRestricted: false,
              sources: sources,
              notice: '',
              onOfficial: () {},
              onSource: (_) {},
              onNextSource: () {},
              onEpisode: (_) {},
              onSearchAgain: () {},
            ),
          ),
        ),
      ),
    );

    final selector = find.byKey(const Key('pgc-source-selector'));
    expect(
      find.descendant(of: selector, matching: find.text('快速源')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: selector, matching: find.text('120ms')),
      findsOneWidget,
    );
    expect(find.text('共5源'), findsOneWidget);

    await tester.tap(selector);
    await tester.pumpAndSettle();
    expect(find.text('较慢 / 备用源'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('pgc-source-slow')),
        matching: find.text('慢源'),
      ),
      findsOneWidget,
    );

    double top(String key) => tester.getTopLeft(find.byKey(ValueKey(key))).dy;
    expect(top('pgc-source-official'), lessThan(top('pgc-source-fast')));
    expect(top('pgc-source-fast'), lessThan(top('pgc-source-medium')));
    expect(top('pgc-source-medium'), lessThan(top('pgc-source-slow-header')));
    expect(top('pgc-source-slow-header'), lessThan(top('pgc-source-slow')));
    expect(top('pgc-source-slow'), lessThan(top('pgc-source-timeout')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('episodic PGC panel renders official episode grid', (
    tester,
  ) async {
    final season = _season();
    PgcEpisode? selected;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(Brightness.dark),
        home: Scaffold(
          body: SizedBox(
            width: 300,
            height: 640,
            child: AnimePgcPanel(
              season: season,
              currentEpisodeIndex: 1,
              officialActive: false,
              currentSourceId: 'demo',
              sourceLabel: '示例源',
              officialRestricted: false,
              sources: const [_source],
              notice: '',
              onOfficial: () {},
              onSource: (_) {},
              onNextSource: () {},
              onEpisode: (episode) => selected = episode,
              onSearchAgain: () {},
            ),
          ),
        ),
      ),
    );

    expect(find.text('选集 (2)'), findsOneWidget);
    expect(find.text('共 2 集'), findsOneWidget);
    expect(find.text('第1话 开端'), findsOneWidget);
    expect(find.text('第2话 继续'), findsOneWidget);
    await tester.tap(find.text('第1话 开端'));
    expect(selected?.epId, 1001);
    expect(tester.takeException(), isNull);
  });

  test('PGC history round-trips season and episode ids', () {
    final entry = HistoryEntry(
      bvid: 'BV1pgc',
      aid: 1,
      title: 'PGC',
      coverUrl: '',
      ownerName: 'B站番剧',
      kind: 'pgc',
      seasonId: 324706,
      epId: 7332806,
      duration: const Duration(minutes: 20),
      position: const Duration(minutes: 2),
      qualityLabel: 'B站官源',
      updatedAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
      completed: false,
    );
    final restored = HistoryEntry.fromJson(entry.toJson());
    expect(restored.kind, 'pgc');
    expect(restored.seasonId, 324706);
    expect(restored.epId, 7332806);
  });

  test('danmaku offset is clamped and resettable', () {
    final controller = AnimeDanmakuController();
    addTearDown(controller.dispose);
    controller.setOffset(const Duration(seconds: 20));
    expect(controller.offset, const Duration(seconds: 10));
    controller.setOffset(const Duration(seconds: -20));
    expect(controller.offset, const Duration(seconds: -10));
    controller.setOffset(Duration.zero);
    expect(controller.offset, Duration.zero);
  });

  test('PGC search prefers the matching release year', () async {
    String? selectedYear;
    final fallback = AnimeSourceFallback(
      search: (source, keyword, {CancelToken? cancelToken}) async => const [
        AnimeSearchHit(
          sourceId: 'demo',
          sourceName: '示例源',
          title: '同名电影',
          detailUrl: 'https://example/old',
          year: '2019',
        ),
        AnimeSearchHit(
          sourceId: 'demo',
          sourceName: '示例源',
          title: '同名电影',
          detailUrl: 'https://example/new',
          year: '2024',
        ),
      ],
      detail: (source, hit, {CancelToken? cancelToken}) async {
        selectedYear = hit.year;
        return const AnimeDetail(
          title: '同名电影',
          detailUrl: 'https://example/new',
          routes: [
            AnimeRoute(
              name: '线路',
              episodes: [
                AnimeEpisode(
                  title: '正片',
                  url: 'https://example/movie.m3u8',
                  index: 0,
                ),
              ],
            ),
          ],
        );
      },
    );

    final result = await fallback.findCandidate(
      sources: const [_source],
      excludedSourceIds: const {},
      title: '同名电影',
      preferredEpisodeIndex: 0,
      currentRouteEpisodeCount: 1,
      year: '2024',
    );
    expect(result.candidate, isNotNull);
    expect(selectedYear, '2024');
  });

  test('explicit PGC source search aligns the same episode number', () async {
    final fallback = AnimeSourceFallback(
      search: (source, keyword, {CancelToken? cancelToken}) async => [
        const AnimeSearchHit(
          sourceId: 'demo',
          sourceName: '示例源',
          title: '测试番剧',
          detailUrl: 'https://example/detail',
        ),
      ],
      detail: (source, hit, {CancelToken? cancelToken}) async =>
          const AnimeDetail(
            title: '测试番剧',
            detailUrl: 'https://example/detail',
            routes: [
              AnimeRoute(
                name: '线路',
                episodes: [
                  AnimeEpisode(
                    title: '第1集',
                    url: 'https://example/1.m3u8',
                    index: 0,
                  ),
                  AnimeEpisode(
                    title: '第2集',
                    url: 'https://example/2.m3u8',
                    index: 1,
                  ),
                ],
              ),
            ],
          ),
    );

    final result = await fallback.findCandidateForSource(
      source: _source,
      title: '测试番剧（仅限港澳台地区）',
      preferredEpisodeIndex: 1,
      currentRouteEpisodeCount: 2,
      episodeTitle: '第2话 继续',
    );
    expect(result.candidate, isNotNull);
    expect(result.candidate!.episodeIndex, 1);
    expect(
      result.candidate!.detail.routes.first.episodes[1].url,
      contains('2'),
    );
  });

  testWidgets('episode panel shows source/route/count and locates current', (
    tester,
  ) async {
    final detail = AnimeDetail(
      title: '长番',
      detailUrl: '',
      routes: [
        AnimeRoute(
          name: '线路A',
          episodes: [
            for (var index = 0; index < 60; index++)
              AnimeEpisode(
                title: '第${index + 1}集',
                url: 'https://example/$index.m3u8',
                index: index,
              ),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(Brightness.dark),
        home: Scaffold(
          body: SizedBox(
            width: 300,
            height: 500,
            child: AnimeEpisodePanel(
              detail: detail,
              routeIndex: 0,
              episodeIndex: 55,
              sourceName: '示例源',
              onSwitchSource: () {},
              onRoute: (_) {},
              onEpisode: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('示例源'), findsOneWidget);
    expect(find.text('线路A · 共 60 集'), findsOneWidget);
    expect(find.text('第56集'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

const _source = AnimeSource(
  id: 'demo',
  name: '示例源',
  type: AnimeSourceType.maccmsJson,
  apiUrl: 'https://example/api',
);

PgcSeason _season({bool isMovie = false}) => PgcSeason(
  seasonId: 324706,
  seasonType: isMovie ? 2 : 1,
  title: isMovie ? '示例电影' : '示例番剧',
  coverUrl: '',
  summary: '简介',
  year: '2024',
  score: 8.6,
  episodes: [
    const PgcEpisode(
      seasonId: 324706,
      epId: 1001,
      aid: 1,
      cid: 3001,
      bvid: 'BV1a',
      index: 0,
      title: '1',
      showTitle: '第1话 开端',
      duration: Duration(minutes: 20),
    ),
    if (!isMovie)
      const PgcEpisode(
        seasonId: 324706,
        epId: 1002,
        aid: 2,
        cid: 3002,
        bvid: 'BV1b',
        index: 1,
        title: '2',
        showTitle: '第2话 继续',
        duration: Duration(minutes: 20),
      ),
  ],
);
