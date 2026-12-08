import 'dart:async';

import 'package:bilipure/features/anime/metadata/anime_metadata_provider.dart';
import 'package:bilipure/features/anime/models/anime_item.dart';
import 'package:bilipure/features/anime/models/anime_subject_detail.dart';
import 'package:bilipure/features/anime/state/anime_providers.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _ControlledTrendingCatalog
    implements AnimeMetadataProvider, AnimeTrendingProvider {
  final calls = <(String?, int, CancelToken?)>[];
  final pending = <String, Completer<AnimeIndexPage>>{};
  bool failNext = false;

  @override
  Future<AnimeIndexPage> fetchTrending({
    String? tag,
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    calls.add((tag, page, cancelToken));
    if (failNext) {
      throw const AnimeMetadataException('bangumi proxy error');
    }
    final key = '${tag ?? '全部'}:$page';
    final completer = pending[key];
    if (completer != null) {
      return completer.future;
    }
    return AnimeIndexPage(
      items: [
        AnimeItem(
          key: 'bangumi:$page:${tag ?? 'all'}',
          title: '${tag ?? '全部'}-P$page',
          coverUrl: '',
          score: 8.8,
          source: AnimeCatalogSource.bangumi,
        ),
      ],
      page: page,
      hasMore: page < 2,
    );
  }

  @override
  Future<AnimeSubjectDetail> fetchDetail(
    AnimeItem item, {
    bool refresh = false,
  }) => throw UnimplementedError();

  @override
  Future<AnimeIndexPage> fetchIndex({int page = 1}) => throw UnimplementedError();

  @override
  Future<List<AnimeItem>> searchAnime(String keyword) =>
      throw UnimplementedError();

  @override
  Future<List<AnimeItem>> searchCatalog(String keyword, {int page = 1}) =>
      throw UnimplementedError();

  @override
  Future<List<AnimeTimelineDay>> fetchTimeline() => throw UnimplementedError();
}

class _FallbackBiliCatalog
    implements AnimeMetadataProvider, AnimeTrendingProvider {
  int trendingCalls = 0;

  @override
  Future<AnimeIndexPage> fetchTrending({
    String? tag,
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    trendingCalls++;
    return AnimeIndexPage(
      items: [
        AnimeItem(
          key: 'pgc:900',
          title: 'B站兜底番剧-${tag ?? '全部'}',
          coverUrl: '',
          seasonId: 900,
          score: 9.1,
        ),
      ],
      page: page,
      hasMore: false,
    );
  }

  @override
  Future<AnimeSubjectDetail> fetchDetail(
    AnimeItem item, {
    bool refresh = false,
  }) => throw UnimplementedError();

  @override
  Future<AnimeIndexPage> fetchIndex({int page = 1}) => throw UnimplementedError();

  @override
  Future<List<AnimeItem>> searchAnime(String keyword) =>
      throw UnimplementedError();

  @override
  Future<List<AnimeItem>> searchCatalog(String keyword, {int page = 1}) =>
      throw UnimplementedError();

  @override
  Future<List<AnimeTimelineDay>> fetchTimeline() => throw UnimplementedError();
}

void main() {
  test(
    'AnimeTrendingController cancels stale tag request and deduplicates pages',
    () async {
      final bangumi = _ControlledTrendingCatalog();
      final bili = _FallbackBiliCatalog();
      final container = ProviderContainer(
        overrides: [
          bangumiAnimeCatalogProvider.overrideWith((ref) async => bangumi),
          biliAnimeCatalogProvider.overrideWith((ref) async => bili),
        ],
      );
      addTearDown(container.dispose);

      // Keep autoDispose alive during async steps.
      final sub = container.listen(animeTrendingProvider, (_, _) {});
      addTearDown(sub.close);

      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(container.read(animeTrendingProvider).items.single.title, '全部-P1');

      // Switch to 奇幻 with a slow pending response, then quickly switch to 日常.
      final slowFantasy = Completer<AnimeIndexPage>();
      bangumi.pending['奇幻:1'] = slowFantasy;
      container.read(animeTrendingProvider.notifier).selectTag('奇幻');
      await Future<void>.delayed(const Duration(milliseconds: 160));
      expect(bangumi.calls.last.$1, '奇幻');
      final fantasyToken = bangumi.calls.last.$3!;

      container.read(animeTrendingProvider.notifier).selectTag('日常');
      expect(fantasyToken.isCancelled, isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 160));
      // Complete stale 奇幻 response AFTER switching to 日常: must be ignored.
      slowFantasy.complete(
        const AnimeIndexPage(
          items: [
            AnimeItem(
              key: 'bangumi:stale',
              title: '过期奇幻结果',
              coverUrl: '',
              source: AnimeCatalogSource.bangumi,
            ),
          ],
          page: 1,
          hasMore: false,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final stateAfterRace = container.read(animeTrendingProvider);
      expect(stateAfterRace.selectedTag, '日常');
      expect(stateAfterRace.items.map((e) => e.title), ['日常-P1']);

      // Pagination merges unique items and guards concurrent loadMore.
      await Future.wait([
        container.read(animeTrendingProvider.notifier).loadMore(),
        container.read(animeTrendingProvider.notifier).loadMore(),
      ]);
      final pagedState = container.read(animeTrendingProvider);
      expect(pagedState.page, 2);
      expect(pagedState.items.map((e) => e.title), ['日常-P1', '日常-P2']);
      expect(pagedState.hasMore, isFalse);
    },
  );

  test(
    'AnimeTrendingController falls back to BiliPgc index when Bangumi fails',
    () async {
      final bangumi = _ControlledTrendingCatalog()..failNext = true;
      final bili = _FallbackBiliCatalog();
      final container = ProviderContainer(
        overrides: [
          bangumiAnimeCatalogProvider.overrideWith((ref) async => bangumi),
          biliAnimeCatalogProvider.overrideWith((ref) async => bili),
        ],
      );
      addTearDown(container.dispose);

      final sub = container.listen(animeTrendingProvider, (_, _) {});
      addTearDown(sub.close);

      await Future<void>.delayed(const Duration(milliseconds: 30));
      final state = container.read(animeTrendingProvider);
      expect(state.usingFallback, isTrue);
      expect(state.items.single.title, 'B站兜底番剧-全部');
      expect(bili.trendingCalls, 1);
    },
  );
}
