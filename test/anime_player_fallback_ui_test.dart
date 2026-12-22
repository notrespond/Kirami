import 'dart:async';

import 'package:bilipure/core/storage/watched_episodes_store.dart';
import 'package:bilipure/core/widgets/pili_loader.dart';
import 'package:bilipure/core/widgets/pili_toast.dart';
import 'package:bilipure/features/anime/engine/anime_http_client.dart';
import 'package:bilipure/features/anime/engine/anime_source_parser.dart';
import 'package:bilipure/features/anime/models/anime_item.dart';
import 'package:bilipure/features/anime/models/anime_source.dart';
import 'package:bilipure/features/anime/models/anime_stream_models.dart';
import 'package:bilipure/features/anime/models/anime_watch_progress.dart';
import 'package:bilipure/features/anime/models/vod_search_scope.dart';
import 'package:bilipure/features/anime/state/anime_progress_store.dart';
import 'package:bilipure/features/anime/state/anime_providers.dart';
import 'package:bilipure/features/anime/ui/anime_player_page.dart';
import 'package:bilipure/providers/watched_episodes_provider.dart';
import 'package:bilipure/ui/widgets/video_buffering_pill.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _EmptyAnimeSources extends AnimeSourcesController {
  @override
  Future<AnimeSourcesState> build() async => const AnimeSourcesState();
}

class _TwoAnimeSources extends AnimeSourcesController {
  @override
  Future<AnimeSourcesState> build() async => const AnimeSourcesState(
    sources: [_primarySource, _backupSource],
  );
}

class _EmptyAnimeProgress extends AnimeProgressController {
  @override
  Future<List<AnimeWatchProgress>> build() async => const [];
}

class _MemoryProgressStore extends AnimeProgressStore {
  @override
  Future<List<AnimeWatchProgress>> load() async => const [];

  @override
  Future<void> save(List<AnimeWatchProgress> records) async {}
}

class _MemoryWatchedStore extends WatchedEpisodesStore {
  @override
  Future<Map<String, Set<String>>> load() async => const {};

  @override
  Future<void> save(Map<String, Set<String>> data) async {}
}

const _primarySource = AnimeSource(
  id: 'src_1',
  name: '源一',
  type: AnimeSourceType.maccmsJson,
  apiUrl: 'https://src1.example/api.php/provide/vod/',
);

const _backupSource = AnimeSource(
  id: 'src_2',
  name: '源二',
  type: AnimeSourceType.maccmsJson,
  apiUrl: 'https://src2.example/api.php/provide/vod/',
);

class _FallbackTestParser extends AnimeSourceParser {
  _FallbackTestParser({
    required this.onSearch,
    required this.resolveStreamError,
  }) : super(AnimeHttpClient(dio: Dio()));

  final Future<List<AnimeSearchHit>> Function(
    AnimeSource source,
    String keyword,
    CancelToken? cancelToken,
  )
  onSearch;
  final Object resolveStreamError;
  int detailCalls = 0;

  @override
  Future<AnimeDetail> detail(
    AnimeSource source,
    AnimeSearchHit hit, {
    CancelToken? cancelToken,
  }) async {
    detailCalls++;
    return AnimeDetail(
      title: hit.title,
      detailUrl: hit.detailUrl,
      coverUrl: '',
      routes: const [
        AnimeRoute(
          name: '默认线路',
          episodes: [
            AnimeEpisode(
              title: '第1集',
              url: 'https://src1.example/play/1',
              index: 0,
            ),
          ],
        ),
      ],
    );
  }

  @override
  Future<List<AnimeSearchHit>> search(
    AnimeSource source,
    String keyword, {
    CancelToken? cancelToken,
    VodSearchScope? scope,
  }) => onSearch(source, keyword, cancelToken);

  @override
  Future<AnimeResolvedStream> resolveStream(
    AnimeSource source,
    AnimeEpisode episode, {
    CancelToken? cancelToken,
  }) => Future<AnimeResolvedStream>.error(resolveStreamError);
}

void main() {
  testWidgets('detail failure exposes retry and next-source actions', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        animeSourcesProvider.overrideWith(_EmptyAnimeSources.new),
        animeProgressStoreProvider.overrideWithValue(_MemoryProgressStore()),
        animeProgressProvider.overrideWith(_EmptyAnimeProgress.new),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: AnimePlayerPage(
            request: const AnimePlaybackRequest(
              hit: AnimeSearchHit(
                sourceId: 'missing',
                sourceName: '缺失源',
                title: '测试番',
                detailUrl: 'https://missing.example/detail',
              ),
              title: '测试番',
              progressKey: 'rule:missing:test',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('该源已不存在或已停用，请重新选择番源'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('切换下一源'), findsOneWidget);
    expect(find.text('返回'), findsOneWidget);
    expect(tester.takeException(), isNull);

    PiliToast.dismiss();
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets(
    'switching to next source on timeout is single-flight with non-overlapping loader',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var searchCalls = 0;
      final searchGate = Completer<List<AnimeSearchHit>>();
      final parser = _FallbackTestParser(
        resolveStreamError: TimeoutException('加载超时'),
        onSearch: (source, keyword, cancelToken) {
          searchCalls++;
          return searchGate.future;
        },
      );

      final container = ProviderContainer(
        overrides: [
          animeSourcesProvider.overrideWith(_TwoAnimeSources.new),
          animeSourceParserProvider.overrideWithValue(parser),
          animeProgressStoreProvider.overrideWithValue(_MemoryProgressStore()),
          animeProgressProvider.overrideWith(_EmptyAnimeProgress.new),
          watchedEpisodesStoreProvider.overrideWithValue(_MemoryWatchedStore()),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: AnimePlayerPage(
              request: const AnimePlaybackRequest(
                hit: AnimeSearchHit(
                  sourceId: 'src_1',
                  sourceName: '源一',
                  title: '测试番',
                  detailUrl: 'https://src1.example/detail/1',
                ),
                title: '测试番',
                progressKey: 'rule:src_1:test',
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pumpAndSettle();

      // Both centered error card and failure toast show "切换下一源".
      final switchButtons = find.text('切换下一源');
      expect(switchButtons, findsNWidgets(2));
      expect(find.byType(PiliLoader), findsNothing);

      // Tapping both rapidly must start only one fallback search.
      await tester.tap(switchButtons.first);
      await tester.pump();
      await tester.tap(find.text('切换下一源').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(searchCalls, 1);
      expect(find.byType(VideoBufferingPill), findsOneWidget);
      expect(find.byType(PiliLoader), findsNothing);
      expect(find.text('重试'), findsNothing);
      expect(find.text('切换下一源'), findsNothing);

      searchGate.complete(const []);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('没有找到其他可用番源'), findsWidgets);
      expect(find.text('重试'), findsWidgets);
      expect(find.text('切换下一源'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await container.read(animeProgressProvider.notifier).flush();
      PiliToast.dismiss();
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );
}
