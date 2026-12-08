import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/content/bili_search_service.dart';
import '../core/content/up_avatar_cache.dart';
import '../core/search/search_history_store.dart';
import '../models/search_items.dart';
import '../models/video_summary.dart';
import 'app_providers.dart';

final searchServiceProvider = FutureProvider<BiliSearchService>((ref) async {
  final client = await ref.watch(networkProvider.future);
  return BiliSearchService(client);
});

final upAvatarCacheProvider = FutureProvider<UpAvatarCache>((ref) async {
  return UpAvatarCache(await ref.watch(searchServiceProvider.future));
});

final upAvatarProvider = FutureProvider.autoDispose.family<String?, int>((
  ref,
  mid,
) async {
  if (mid <= 0) return null;
  final cache = await ref.watch(upAvatarCacheProvider.future);
  return cache.get(mid);
});

final hotWordsProvider = FutureProvider.autoDispose<List<SearchHotWord>>((
  ref,
) async {
  final service = await ref.watch(searchServiceProvider.future);
  return service.hotWords();
});

final suggestProvider = FutureProvider.autoDispose
    .family<List<SearchSuggestion>, String>((ref, term) async {
      final value = term.trim();
      if (value.isEmpty) return const [];
      final service = await ref.watch(searchServiceProvider.future);
      return service.suggest(value);
    });

final searchHistoryStoreProvider = Provider<SearchHistoryStore>(
  (ref) => SearchHistoryStore(),
);

final searchHistoryProvider =
    AsyncNotifierProvider<SearchHistoryController, List<String>>(
      SearchHistoryController.new,
    );

class SearchHistoryController extends AsyncNotifier<List<String>> {
  @override
  Future<List<String>> build() async {
    return ref.watch(searchHistoryStoreProvider).load();
  }

  Future<void> record(String term) async {
    final value = term.trim();
    if (value.isEmpty) return;
    final current = state.asData?.value ?? const <String>[];
    final next = [
      value,
      ...current.where((item) => item != value),
    ].take(SearchHistoryStore.maxItems).toList();
    state = AsyncData(next);
    try {
      await ref.read(searchHistoryStoreProvider).save(next);
    } catch (_) {
      // History persistence is best effort.
    }
  }

  Future<void> remove(String term) async {
    final current = state.asData?.value ?? const <String>[];
    final next = current.where((item) => item != term).toList();
    state = AsyncData(next);
    try {
      await ref.read(searchHistoryStoreProvider).save(next);
    } catch (_) {}
  }

  Future<void> clear() async {
    state = const AsyncData([]);
    try {
      await ref.read(searchHistoryStoreProvider).save(const []);
    } catch (_) {}
  }
}

class SearchState {
  const SearchState({required this.page, this.loadingMore = false, this.error});

  final SearchPageData page;
  final bool loadingMore;
  final String? error;

  SearchState copyWith({
    SearchPageData? page,
    bool? loadingMore,
    String? error,
  }) => SearchState(
    page: page ?? this.page,
    loadingMore: loadingMore ?? this.loadingMore,
    error: error,
  );
}

final searchProvider = AsyncNotifierProvider.autoDispose
    .family<SearchController, SearchState, SearchRequest>(SearchController.new);

class SearchController extends AsyncNotifier<SearchState> {
  SearchController(this.request);

  final SearchRequest request;

  @override
  Future<SearchState> build() async {
    final service = await ref.watch(searchServiceProvider.future);
    return SearchState(page: await service.fetch(request, 1));
  }

  Future<void> loadMore() async {
    final current = state.asData?.value;
    if (current == null || current.loadingMore || !current.page.hasMore) {
      return;
    }
    state = AsyncData(current.copyWith(loadingMore: true, error: null));
    try {
      final service = await ref.read(searchServiceProvider.future);
      final next = await service.fetch(request, current.page.page + 1);
      state = AsyncData(SearchState(page: _merge(current.page, next)));
    } catch (_) {
      state = AsyncData(
        current.copyWith(loadingMore: false, error: '加载更多失败，请重试'),
      );
    }
  }

  Future<void> refresh() async {
    final service = await ref.read(searchServiceProvider.future);
    state = AsyncData(SearchState(page: await service.fetch(request, 1)));
  }

  static SearchPageData _merge(SearchPageData first, SearchPageData next) {
    final videos = <VideoSummary>[];
    final seenVideos = <String>{};
    for (final item in [...first.videos, ...next.videos]) {
      final key = item.bvid.isNotEmpty ? item.bvid : '${item.aid}';
      if (seenVideos.add(key)) videos.add(item);
    }
    final users = <SearchUserItem>[];
    final seenUsers = <int>{};
    for (final item in [...first.users, ...next.users]) {
      if (seenUsers.add(item.mid)) users.add(item);
    }
    final bangumi = <BangumiSearchItem>[];
    final seenBangumi = <int>{};
    for (final item in [...first.bangumi, ...next.bangumi]) {
      if (seenBangumi.add(item.seasonId)) bangumi.add(item);
    }
    final live = <LiveSearchItem>[];
    final seenLive = <int>{};
    for (final item in [...first.live, ...next.live]) {
      if (seenLive.add(item.roomId)) live.add(item);
    }
    return SearchPageData(
      tab: next.tab,
      page: next.page,
      hasMore: next.hasMore,
      videos: videos,
      users: users,
      bangumi: bangumi,
      live: live,
      focus: first.focus ?? next.focus,
    );
  }
}
