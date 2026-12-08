import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/search/search_direct.dart';
import '../core/search/search_history_store.dart';
import '../features/anime/engine/anime_http_client.dart';
import '../features/anime/engine/anime_source_parser.dart'
    show AnimeSourceParseException;
import '../features/anime/models/anime_item.dart';
import '../features/anime/models/anime_source.dart';
import '../features/anime/models/vod_search_scope.dart';
import '../features/anime/state/anime_providers.dart';
import '../features/anime/state/anime_search_grouping.dart';
import '../models/global_search.dart';
import '../models/search_items.dart' as legacy;
import '../models/video_summary.dart';
import 'search_providers.dart';

class GlobalSearchState {
  const GlobalSearchState({
    this.keyword = '',
    this.scope = SearchScope.all,
    this.tab = SearchTab.all,
    this.searching = false,
  });

  final String keyword;
  final SearchScope scope;
  final SearchTab tab;
  final bool searching;

  GlobalSearchState copyWith({
    String? keyword,
    SearchScope? scope,
    SearchTab? tab,
    bool? searching,
  }) => GlobalSearchState(
    keyword: keyword ?? this.keyword,
    scope: scope ?? this.scope,
    tab: tab ?? this.tab,
    searching: searching ?? this.searching,
  );
}

class GlobalVideoSearchSlice {
  const GlobalVideoSearchSlice({
    this.items = const [],
    this.page = 0,
    this.hasMore = false,
    this.loading = false,
    this.loadingMore = false,
    this.error,
    this.filters = const legacy.SearchFilters(),
  });

  final List<VideoSummary> items;
  final int page;
  final bool hasMore;
  final bool loading;
  final bool loadingMore;
  final String? error;
  final legacy.SearchFilters filters;

  GlobalVideoSearchSlice copyWith({
    List<VideoSummary>? items,
    int? page,
    bool? hasMore,
    bool? loading,
    bool? loadingMore,
    String? error,
    bool clearError = false,
    legacy.SearchFilters? filters,
  }) => GlobalVideoSearchSlice(
    items: items ?? this.items,
    page: page ?? this.page,
    hasMore: hasMore ?? this.hasMore,
    loading: loading ?? this.loading,
    loadingMore: loadingMore ?? this.loadingMore,
    error: clearError ? null : (error ?? this.error),
    filters: filters ?? this.filters,
  );
}

class GlobalFocusSearchSlice {
  const GlobalFocusSearchSlice({
    this.pgcBangumi = const [],
    this.pgcFilms = const [],
    this.library = const [],
    this.pgcLoading = false,
    this.libraryLoading = false,
    this.pgcResolved = false,
    this.libraryResolved = false,
    this.error,
  });

  final List<legacy.BangumiSearchItem> pgcBangumi;
  final List<legacy.BangumiSearchItem> pgcFilms;
  final List<AnimeItem> library;
  final bool pgcLoading;
  final bool libraryLoading;

  /// Whether the PGC half has completed at least once for this search. The
  /// spotlight uses this to make a one-shot layout decision without waiting
  /// for the slower library search.
  final bool pgcResolved;
  final bool libraryResolved;
  final String? error;

  /// Combined PGC list, kept for small consumers that do not need the split.
  List<legacy.BangumiSearchItem> get pgc => [...pgcBangumi, ...pgcFilms];

  bool get loading => pgcLoading || libraryLoading;

  GlobalFocusSearchSlice copyWith({
    List<legacy.BangumiSearchItem>? pgcBangumi,
    List<legacy.BangumiSearchItem>? pgcFilms,
    List<AnimeItem>? library,
    bool? pgcLoading,
    bool? libraryLoading,
    bool? pgcResolved,
    bool? libraryResolved,
    String? error,
    bool clearError = false,
  }) => GlobalFocusSearchSlice(
    pgcBangumi: pgcBangumi ?? this.pgcBangumi,
    pgcFilms: pgcFilms ?? this.pgcFilms,
    library: library ?? this.library,
    pgcLoading: pgcLoading ?? this.pgcLoading,
    libraryLoading: libraryLoading ?? this.libraryLoading,
    pgcResolved: pgcResolved ?? this.pgcResolved,
    libraryResolved: libraryResolved ?? this.libraryResolved,
    error: clearError ? null : (error ?? this.error),
  );
}

class GlobalUserSearchSlice {
  const GlobalUserSearchSlice({
    this.items = const [],
    this.loading = false,
    this.error,
  });

  final List<legacy.SearchUserItem> items;
  final bool loading;
  final String? error;

  GlobalUserSearchSlice copyWith({
    List<legacy.SearchUserItem>? items,
    bool? loading,
    String? error,
    bool clearError = false,
  }) => GlobalUserSearchSlice(
    items: items ?? this.items,
    loading: loading ?? this.loading,
    error: clearError ? null : (error ?? this.error),
  );
}

class GlobalLiveSearchSlice {
  const GlobalLiveSearchSlice({
    this.items = const [],
    this.loading = false,
    this.error,
  });

  final List<legacy.LiveSearchItem> items;
  final bool loading;
  final String? error;

  GlobalLiveSearchSlice copyWith({
    List<legacy.LiveSearchItem>? items,
    bool? loading,
    String? error,
    bool clearError = false,
  }) => GlobalLiveSearchSlice(
    items: items ?? this.items,
    loading: loading ?? this.loading,
    error: clearError ? null : (error ?? this.error),
  );
}

class GlobalVodSearchSlice {
  const GlobalVodSearchSlice({
    this.items = const [],
    this.errors = const {},
    this.searched = 0,
    this.total = 0,
    this.loading = false,
  });

  final List<AnimeSearchHit> items;
  final Map<String, String> errors;
  final int searched;
  final int total;
  final bool loading;

  GlobalVodSearchSlice copyWith({
    List<AnimeSearchHit>? items,
    Map<String, String>? errors,
    int? searched,
    int? total,
    bool? loading,
  }) => GlobalVodSearchSlice(
    items: items ?? this.items,
    errors: errors ?? this.errors,
    searched: searched ?? this.searched,
    total: total ?? this.total,
    loading: loading ?? this.loading,
  );
}

final globalSearchProvider =
    NotifierProvider<GlobalSearchController, GlobalSearchState>(
      GlobalSearchController.new,
    );

/// Single global source for the unified search.
///
/// Bilibili videos, PGC/library focus hits, UPs, live rooms and third-party
/// VOD results live in separate [ValueNotifier] slices so a slow source never
/// rebuilds the fast video list. Every request carries a session generation
/// and [CancelToken]; stale callbacks are dropped.
class GlobalSearchController extends Notifier<GlobalSearchState> {
  static const suggestDebounce = Duration(milliseconds: 220);

  late TextEditingController textController;
  late FocusNode focusNode;

  late ValueNotifier<GlobalVideoSearchSlice> videoSlice;
  late ValueNotifier<GlobalFocusSearchSlice> focusSlice;
  late ValueNotifier<GlobalUserSearchSlice> userSlice;
  late ValueNotifier<GlobalLiveSearchSlice> liveSlice;
  late ValueNotifier<GlobalVodSearchSlice> vodSlice;
  late ValueNotifier<List<legacy.SearchSuggestion>> suggestions;
  late ValueNotifier<bool> suggestionsLoading;
  late ValueNotifier<List<String>> history;
  late ValueNotifier<SearchDirectTarget?> directTarget;
  late ValueNotifier<Map<String, int>> vodLatency;
  late ValueNotifier<bool> vodLatencyTesting;

  late SearchHistoryStore _historyStore;
  int _sessionId = 0;
  CancelToken? _searchCancel;
  Timer? _suggestTimer;
  CancelToken? _suggestCancel;
  int _suggestGeneration = 0;
  bool _scopeLocked = false;
  bool _historyLoaded = false;

  CancelToken? _vodCancel;
  int _vodSession = 0;
  final Set<SearchTab> _tabsLoading = <SearchTab>{};
  bool _videoLoaded = false;
  bool _bangumiLoaded = false;
  bool _filmLoaded = false;
  bool _libraryLoaded = false;
  bool _userLoaded = false;
  bool _liveLoaded = false;
  bool _vodLoaded = false;

  static const vodLatencyTtl = Duration(minutes: 5);
  static const vodLatencyTimeout = Duration(seconds: 3);
  final Map<String, ({int ms, DateTime at})> _vodLatencyCache = {};
  CancelToken? _latencyCancel;
  int _latencySession = 0;

  String get submittedKeyword => state.keyword;
  bool get scopeLocked => _scopeLocked;

  @override
  GlobalSearchState build() {
    // Resources are re-created on every build: Riverpod invokes `onDispose`
    // callbacks of the previous build before rebuilding, so anything created
    // here must be disposable and rebuild-safe.
    textController = TextEditingController()..addListener(_onTextChanged);
    focusNode = FocusNode(debugLabel: 'Global search');
    videoSlice = ValueNotifier<GlobalVideoSearchSlice>(
      const GlobalVideoSearchSlice(),
    );
    focusSlice = ValueNotifier<GlobalFocusSearchSlice>(
      const GlobalFocusSearchSlice(),
    );
    userSlice = ValueNotifier<GlobalUserSearchSlice>(
      const GlobalUserSearchSlice(),
    );
    liveSlice = ValueNotifier<GlobalLiveSearchSlice>(
      const GlobalLiveSearchSlice(),
    );
    vodSlice = ValueNotifier<GlobalVodSearchSlice>(
      const GlobalVodSearchSlice(),
    );
    suggestions = ValueNotifier<List<legacy.SearchSuggestion>>(const []);
    suggestionsLoading = ValueNotifier<bool>(false);
    history = ValueNotifier<List<String>>(const []);
    directTarget = ValueNotifier<SearchDirectTarget?>(null);
    vodLatency = ValueNotifier<Map<String, int>>(const {});
    vodLatencyTesting = ValueNotifier<bool>(false);
    _historyStore = ref.read(searchHistoryStoreProvider);
    ref.onDispose(_dispose);
    unawaited(_loadHistory());
    return const GlobalSearchState();
  }

  void _dispose() {
    _searchCancel?.cancel();
    _searchCancel = null;
    _vodCancel?.cancel();
    _vodCancel = null;
    _latencySession++;
    _latencyCancel?.cancel();
    _latencyCancel = null;
    _suggestCancel?.cancel();
    _suggestCancel = null;
    _suggestTimer?.cancel();
    _suggestTimer = null;
    textController.dispose();
    focusNode.dispose();
    videoSlice.dispose();
    focusSlice.dispose();
    userSlice.dispose();
    liveSlice.dispose();
    vodSlice.dispose();
    suggestions.dispose();
    suggestionsLoading.dispose();
    history.dispose();
    directTarget.dispose();
    vodLatency.dispose();
    vodLatencyTesting.dispose();
    _historyLoaded = false;
    _tabsLoading.clear();
  }

  void _onTextChanged() {
    final term = textController.text.trim();
    _suggestTimer?.cancel();
    _suggestTimer = null;
    _suggestCancel?.cancel();
    _suggestCancel = null;
    final generation = ++_suggestGeneration;
    if (term.isEmpty) {
      suggestionsLoading.value = false;
      suggestions.value = const [];
      return;
    }
    _suggestTimer = Timer(
      suggestDebounce,
      () => unawaited(_fetchSuggestions(term, generation)),
    );
  }

  Future<void> _fetchSuggestions(String term, int generation) async {
    final token = _suggestCancel = CancelToken();
    suggestionsLoading.value = true;
    try {
      final service = await ref.read(searchServiceProvider.future);
      if (!_isSuggestCurrent(generation, token)) return;
      final items = await service.suggest(term, cancelToken: token);
      if (!_isSuggestCurrent(generation, token)) return;
      suggestions.value = items;
    } catch (_) {
      if (!_isSuggestCurrent(generation, token)) return;
      suggestions.value = const [];
    } finally {
      if (ref.mounted && generation == _suggestGeneration) {
        suggestionsLoading.value = false;
      }
    }
  }

  bool _isSuggestCurrent(int generation, CancelToken token) =>
      ref.mounted && generation == _suggestGeneration && !token.isCancelled;

  Future<void> _loadHistory() async {
    final items = await _historyStore.load();
    if (!ref.mounted) return;
    _historyLoaded = true;
    history.value = items;
  }

  Future<void> _ensureHistory() async {
    if (_historyLoaded) return;
    await _loadHistory();
  }

  Future<void> recordHistory(String rawTerm) async {
    final term = rawTerm.trim();
    if (term.isEmpty) return;
    await _ensureHistory();
    if (!ref.mounted) return;
    final next = [
      term,
      ...history.value.where((item) => item != term),
    ].take(SearchHistoryStore.maxItems).toList();
    history.value = next;
    try {
      await _historyStore.save(next);
    } catch (_) {
      // History persistence is best effort.
    }
  }

  Future<void> removeHistory(String term) async {
    await _ensureHistory();
    if (!ref.mounted) return;
    final next = history.value.where((item) => item != term).toList();
    history.value = next;
    try {
      await _historyStore.save(next);
    } catch (_) {}
  }

  Future<void> clearHistory() async {
    await _ensureHistory();
    if (!ref.mounted) return;
    history.value = const [];
    try {
      await _historyStore.save(const []);
    } catch (_) {}
  }

  Future<void> submit(
    String rawKeyword, {
    SearchScope? scope,
    SearchTab? tab,
  }) async {
    final keyword = rawKeyword.trim();
    final nextScope = scope ?? state.scope;
    final nextTab = tab ?? tabForScope(nextScope);
    if (textController.text != keyword) {
      textController.value = TextEditingValue(
        text: keyword,
        selection: TextSelection.collapsed(offset: keyword.length),
      );
    }
    _cancelSearch();
    _suggestTimer?.cancel();
    _suggestTimer = null;
    _suggestCancel?.cancel();
    _suggestCancel = null;
    suggestions.value = const [];
    suggestionsLoading.value = false;
    final session = ++_sessionId;
    final token = _searchCancel = CancelToken();
    directTarget.value = SearchDirectTarget.parse(keyword);
    state = GlobalSearchState(
      keyword: keyword,
      scope: nextScope,
      tab: nextTab,
      searching: keyword.isNotEmpty,
    );
    _resetSlices();
    if (keyword.isEmpty) return;
    unawaited(recordHistory(keyword));
    final pgcEnabled =
        nextScope == SearchScope.all ||
        nextScope == SearchScope.bangumi ||
        nextScope == SearchScope.ft;
    final libraryEnabled =
        nextScope == SearchScope.all || nextScope == SearchScope.bangumi;
    await Future.wait([
      if (pgcEnabled || libraryEnabled)
        _searchFocus(session, keyword, nextScope, token),
      if (nextScope == SearchScope.all) _searchVideos(session, keyword, token),
      if (nextScope == SearchScope.all) _searchUsers(session, keyword, token),
      if (nextScope == SearchScope.all || nextScope == SearchScope.live)
        _searchLive(session, keyword, token),
      if (nextScope != SearchScope.live)
        searchVodForScope(_vodScopeFor(nextScope), keyword: keyword),
    ]);
    if (!_isCurrent(session)) return;
    state = state.copyWith(searching: false);
  }

  /// Loads a result tab that the initial scoped search did not request.
  ///
  /// Already-loaded slices are reused; unrelated slices stay untouched so
  /// switching tabs never clears the page or restarts a completed request.
  Future<void> ensureTab(SearchTab tab) async {
    final keyword = state.keyword;
    if (keyword.isEmpty) return;
    if (_tabsLoading.contains(tab)) return;
    _tabsLoading.add(tab);
    final session = _sessionId;
    final token = _searchCancel ??= CancelToken();
    try {
      switch (tab) {
        case SearchTab.all:
          await Future.wait([
            if (!_bangumiLoaded || !_filmLoaded)
              _searchPgcAll(session, keyword, token),
            if (!_libraryLoaded) _searchLibrary(session, keyword, token),
            if (!_videoLoaded) _searchVideos(session, keyword, token),
            if (!_userLoaded) _searchUsers(session, keyword, token),
            if (!_liveLoaded) _searchLive(session, keyword, token),
            if (!_vodLoaded)
              searchVodForScope(VodSearchScope.all, keyword: keyword),
          ]);
        case SearchTab.video:
          if (!_videoLoaded) await _searchVideos(session, keyword, token);
        case SearchTab.bangumi:
          await Future.wait([
            if (!_bangumiLoaded)
              _searchPgcKind(session, keyword, film: false, token: token),
            if (!_libraryLoaded) _searchLibrary(session, keyword, token),
          ]);
        case SearchTab.ft:
          if (!_filmLoaded) {
            await _searchPgcKind(session, keyword, film: true, token: token);
          }
        case SearchTab.vod:
          if (!_vodLoaded) {
            await searchVodForScope(VodSearchScope.all, keyword: keyword);
          }
        case SearchTab.live:
          if (!_liveLoaded) await _searchLive(session, keyword, token);
        case SearchTab.up:
          if (!_userLoaded) await _searchUsers(session, keyword, token);
      }
    } finally {
      _tabsLoading.remove(tab);
    }
  }

  void clear() {
    _cancelSearch();
    _suggestTimer?.cancel();
    _suggestTimer = null;
    _suggestCancel?.cancel();
    _suggestCancel = null;
    suggestions.value = const [];
    suggestionsLoading.value = false;
    textController.clear();
    directTarget.value = null;
    _scopeLocked = false;
    _resetSlices();
    state = const GlobalSearchState(scope: SearchScope.all);
  }

  /// Changes the range chip without starting a request.
  void selectScope(SearchScope scope, {bool manual = true}) {
    if (manual) _scopeLocked = true;
    if (state.scope == scope) return;
    state = state.copyWith(scope: scope);
  }

  Future<void> setScope(SearchScope scope, {bool manual = true}) async {
    selectScope(scope, manual: manual);
    if (state.keyword.isEmpty) return;
    await submit(state.keyword, scope: scope);
  }

  /// Updates the recommended scope from the current shell location while the
  /// user has not explicitly picked one.
  void syncContext(String location) {
    // Changing the chip while results from another scope are visible would
    // mislabel them; the context only seeds the next empty search.
    if (_scopeLocked || state.keyword.isNotEmpty) return;
    final recommended = defaultSearchScopeFor(location);
    if (state.scope != recommended) {
      state = state.copyWith(scope: recommended);
    }
  }

  void setTab(SearchTab tab) {
    if (state.tab == tab) return;
    state = state.copyWith(tab: tab);
  }

  Future<void> setVideoFilters(legacy.SearchFilters filters) async {
    videoSlice.value = videoSlice.value.copyWith(filters: filters);
    if (state.keyword.isEmpty) return;
    final session = _sessionId;
    final token = _searchCancel ??= CancelToken();
    await _searchVideos(session, state.keyword, token);
  }

  Future<void> loadMoreVideos() async {
    final current = videoSlice.value;
    final keyword = state.keyword;
    if (keyword.isEmpty ||
        current.loading ||
        current.loadingMore ||
        !current.hasMore) {
      return;
    }
    final session = _sessionId;
    final token = _searchCancel ??= CancelToken();
    videoSlice.value = current.copyWith(loadingMore: true, clearError: true);
    try {
      final service = await ref.read(searchServiceProvider.future);
      final page = await service.fetch(
        legacy.SearchRequest(
          keyword: keyword,
          tab: legacy.SearchTab.video,
          filters: current.filters,
        ),
        current.page + 1,
        cancelToken: token,
      );
      if (!_isCurrent(session) || token.isCancelled) return;
      final items = <VideoSummary>[];
      final seen = <String>{};
      for (final item in [...current.items, ...page.videos]) {
        final key = item.bvid.isNotEmpty ? item.bvid : '${item.aid}';
        if (seen.add(key)) items.add(item);
      }
      videoSlice.value = GlobalVideoSearchSlice(
        items: items,
        page: page.page,
        hasMore: page.hasMore,
        filters: current.filters,
      );
    } catch (error) {
      if (!_isCurrent(session) || token.isCancelled) return;
      videoSlice.value = current.copyWith(loadingMore: false, error: '$error');
    }
  }

  Future<void> searchVideoTab() async {
    if (state.keyword.isEmpty) return;
    final session = _sessionId;
    final token = _searchCancel ??= CancelToken();
    await _searchVideos(session, state.keyword, token);
  }

  Future<void> _searchVideos(
    int session,
    String keyword,
    CancelToken token,
  ) async {
    final filters = videoSlice.value.filters;
    videoSlice.value = GlobalVideoSearchSlice(loading: true, filters: filters);
    try {
      final service = await ref.read(searchServiceProvider.future);
      final page = await service.fetch(
        legacy.SearchRequest(
          keyword: keyword,
          tab: legacy.SearchTab.video,
          filters: filters,
        ),
        1,
        cancelToken: token,
      );
      if (!_isCurrent(session) || token.isCancelled) return;
      videoSlice.value = GlobalVideoSearchSlice(
        items: page.videos,
        page: page.page,
        hasMore: page.hasMore,
        filters: filters,
      );
      _videoLoaded = true;
    } catch (error) {
      if (!_isCurrent(session) || token.isCancelled) return;
      videoSlice.value = GlobalVideoSearchSlice(
        filters: filters,
        error: '$error',
      );
      _videoLoaded = true;
    }
  }

  Future<void> _searchFocus(
    int session,
    String keyword,
    SearchScope scope,
    CancelToken token,
  ) async {
    final pgcEnabled =
        scope == SearchScope.all ||
        scope == SearchScope.bangumi ||
        scope == SearchScope.ft;
    final libraryEnabled =
        scope == SearchScope.all || scope == SearchScope.bangumi;
    focusSlice.value = GlobalFocusSearchSlice(
      pgcLoading: pgcEnabled,
      libraryLoading: libraryEnabled,
      pgcResolved: !pgcEnabled,
      libraryResolved: !libraryEnabled,
    );
    final pgcFuture = switch (scope) {
      SearchScope.all => _searchPgcAll(session, keyword, token),
      SearchScope.bangumi => _searchPgcKind(
        session,
        keyword,
        film: false,
        token: token,
      ),
      SearchScope.ft => _searchPgcKind(
        session,
        keyword,
        film: true,
        token: token,
      ),
      _ => Future<void>.value(),
    };
    final libraryFuture = libraryEnabled
        ? _searchLibrary(session, keyword, token)
        : Future<void>.value();
    await pgcFuture;
    await libraryFuture;
  }

  static String _mediaKey(legacy.BangumiSearchItem item) =>
      item.seasonId > 0 ? 'season:${item.seasonId}' : 'url:${item.url.trim()}';

  Future<void> _searchPgcAll(
    int session,
    String keyword,
    CancelToken token,
  ) async {
    try {
      final service = await ref.read(searchServiceProvider.future);
      final page = await service.fetch(
        legacy.SearchRequest(keyword: keyword, tab: legacy.SearchTab.bangumi),
        1,
        cancelToken: token,
      );
      if (!_isCurrent(session) || token.isCancelled) return;
      final filmKeys = page.films.map(_mediaKey).toSet();
      final bangumi = page.bangumi
          .where((item) => !filmKeys.contains(_mediaKey(item)))
          .toList(growable: false);
      focusSlice.value = focusSlice.value.copyWith(
        pgcBangumi: bangumi,
        pgcFilms: page.films,
        pgcLoading: false,
        pgcResolved: true,
        clearError: true,
      );
      _bangumiLoaded = true;
      _filmLoaded = true;
    } catch (error) {
      if (!_isCurrent(session) || token.isCancelled) return;
      focusSlice.value = focusSlice.value.copyWith(
        pgcLoading: false,
        pgcResolved: true,
        error: '$error',
      );
      _bangumiLoaded = true;
      _filmLoaded = true;
    }
  }

  Future<void> _searchPgcKind(
    int session,
    String keyword, {
    required bool film,
    required CancelToken token,
  }) async {
    focusSlice.value = focusSlice.value.copyWith(
      pgcLoading: true,
      clearError: true,
    );
    try {
      final service = await ref.read(searchServiceProvider.future);
      final request = legacy.SearchRequest(
        keyword: keyword,
        tab: legacy.SearchTab.bangumi,
      );
      final page = film
          ? await service.fetchFilmTv(request, 1, cancelToken: token)
          : await service.fetchBangumiOnly(request, 1, cancelToken: token);
      if (!_isCurrent(session) || token.isCancelled) return;
      focusSlice.value = film
          ? focusSlice.value.copyWith(
              pgcFilms: page.films,
              pgcLoading: false,
              pgcResolved: true,
            )
          : focusSlice.value.copyWith(
              pgcBangumi: page.bangumi,
              pgcLoading: false,
              pgcResolved: true,
            );
      if (film) {
        _filmLoaded = true;
      } else {
        _bangumiLoaded = true;
      }
    } catch (error) {
      if (!_isCurrent(session) || token.isCancelled) return;
      focusSlice.value = focusSlice.value.copyWith(
        pgcLoading: false,
        pgcResolved: true,
        error: '$error',
      );
      if (film) {
        _filmLoaded = true;
      } else {
        _bangumiLoaded = true;
      }
    }
  }

  Future<void> _searchLibrary(
    int session,
    String keyword,
    CancelToken token,
  ) async {
    focusSlice.value = focusSlice.value.copyWith(
      libraryLoading: true,
      clearError: true,
    );
    try {
      final catalog = await ref.read(animeCatalogProvider.future);
      final items = await catalog
          .searchAnime(keyword)
          .timeout(const Duration(seconds: 15));
      if (!_isCurrent(session) || token.isCancelled) return;
      focusSlice.value = focusSlice.value.copyWith(
        library: items,
        libraryLoading: false,
        libraryResolved: true,
      );
      _libraryLoaded = true;
    } catch (error) {
      if (!_isCurrent(session) || token.isCancelled) return;
      focusSlice.value = focusSlice.value.copyWith(
        libraryLoading: false,
        libraryResolved: true,
        error: focusSlice.value.error ?? '$error',
      );
      _libraryLoaded = true;
    }
  }

  Future<void> _searchUsers(
    int session,
    String keyword,
    CancelToken token,
  ) async {
    userSlice.value = userSlice.value.copyWith(loading: true, clearError: true);
    try {
      final service = await ref.read(searchServiceProvider.future);
      final page = await service.fetch(
        legacy.SearchRequest(keyword: keyword, tab: legacy.SearchTab.user),
        1,
        cancelToken: token,
      );
      if (!_isCurrent(session) || token.isCancelled) return;
      userSlice.value = GlobalUserSearchSlice(items: page.users);
      _userLoaded = true;
    } catch (error) {
      if (!_isCurrent(session) || token.isCancelled) return;
      userSlice.value = GlobalUserSearchSlice(error: '$error');
      _userLoaded = true;
    }
  }

  Future<void> _searchLive(
    int session,
    String keyword,
    CancelToken token,
  ) async {
    liveSlice.value = liveSlice.value.copyWith(loading: true, clearError: true);
    try {
      final service = await ref.read(searchServiceProvider.future);
      final page = await service.fetch(
        legacy.SearchRequest(keyword: keyword, tab: legacy.SearchTab.live),
        1,
        cancelToken: token,
      );
      if (!_isCurrent(session) || token.isCancelled) return;
      liveSlice.value = GlobalLiveSearchSlice(items: page.live);
      _liveLoaded = true;
    } catch (error) {
      if (!_isCurrent(session) || token.isCancelled) return;
      liveSlice.value = GlobalLiveSearchSlice(error: '$error');
      _liveLoaded = true;
    }
  }

  VodSearchScope _vodScopeFor(SearchScope scope) => switch (scope) {
    SearchScope.bangumi => VodSearchScope.animeOnly,
    SearchScope.ft => VodSearchScope.filmTvOnly,
    _ => VodSearchScope.all,
  };

  /// Re-runs only the third-party VOD half with a category scope.
  ///
  /// This has its own generation and token so switching 全部/仅动漫/仅影视 does
  /// not cancel the Bilibili or live searches.
  Future<void> searchVodForScope(
    VodSearchScope scope, {
    String? keyword,
  }) async {
    final term = (keyword ?? state.keyword).trim();
    _resetVodLatencyState();
    _vodCancel?.cancel();
    final vodSession = ++_vodSession;
    final token = _vodCancel = CancelToken();
    bool current() =>
        ref.mounted && vodSession == _vodSession && !token.isCancelled;
    if (term.isEmpty || vodEffectiveKeywordLength(term) < 2) {
      vodSlice.value = const GlobalVodSearchSlice();
      _vodLoaded = true;
      return;
    }
    final sources = ref.read(animeRankedSourcesProvider);
    vodSlice.value = GlobalVodSearchSlice(total: sources.length);
    _vodLoaded = true;
    if (sources.isEmpty) return;
    final parser = ref.read(animeSourceParserProvider);
    final queue = [...sources];
    final hits = <AnimeSearchHit>[];
    final errors = <String, String>{};
    var searched = 0;

    Future<void> worker() async {
      while (queue.isNotEmpty) {
        if (!current()) return;
        final source = queue.removeAt(0);
        try {
          final result = await parser
              .search(source, term, cancelToken: token, scope: scope)
              .timeout(const Duration(seconds: 14));
          if (!current()) return;
          final merged = dedupeNearDuplicateSearchHits([...hits, ...result]);
          hits
            ..clear()
            ..addAll(merged);
          if (hits.length > 200) hits.removeRange(200, hits.length);
        } on TimeoutException {
          if (!current()) return;
          errors[source.name] = '搜索超时';
        } on AnimeSourceParseException catch (error) {
          if (!current()) return;
          errors[source.name] = error.message;
        } catch (error) {
          if (!current()) return;
          errors[source.name] = '$error';
        }
        if (!current()) return;
        searched += 1;
        vodSlice.value = GlobalVodSearchSlice(
          items: List.unmodifiable(hits),
          errors: Map.unmodifiable(errors),
          searched: searched,
          total: sources.length,
          loading: true,
        );
        _seedLatency(hits);
      }
    }

    await Future.wait([for (var index = 0; index < 4; index++) worker()]);
    if (!current()) return;
    vodSlice.value = GlobalVodSearchSlice(
      items: List.unmodifiable(hits),
      errors: Map.unmodifiable(errors),
      searched: sources.length,
      total: sources.length,
    );
    _seedLatency(hits);
    unawaited(measureVodSources());
  }

  /// Fills the visible latency map from the in-memory 5-minute cache and the
  /// persisted source-manager latency, so a fetched result never starts as a
  /// wall of 「未测速」.
  void _seedLatency(List<AnimeSearchHit> hits) {
    if (hits.isEmpty) return;
    final sources = {
      for (final source in ref.read(animeRankedSourcesProvider))
        source.id: source,
    };
    final now = DateTime.now();
    final next = <String, int>{...vodLatency.value};
    final seen = <String>{};
    for (final hit in hits) {
      if (!seen.add(hit.sourceId)) continue;
      final cached = _vodLatencyCache[hit.sourceId];
      if (cached != null && now.difference(cached.at) < vodLatencyTtl) {
        next[hit.sourceId] = cached.ms;
        continue;
      }
      final persisted = sources[hit.sourceId]?.latencyMs ?? 0;
      if (persisted > 0) next[hit.sourceId] = persisted;
    }
    vodLatency.value = Map.unmodifiable(next);
  }

  int latencyFor(String sourceId) {
    final cached = _vodLatencyCache[sourceId];
    if (cached != null &&
        DateTime.now().difference(cached.at) < vodLatencyTtl) {
      return cached.ms;
    }
    for (final source in ref.read(animeRankedSourcesProvider)) {
      if (source.id == sourceId) return source.latencyMs;
    }
    return 0;
  }

  /// Lightweight HEAD latency for only the sources in the current VOD result.
  ///
  /// Four workers, 3s per request and a 5-minute in-memory cache. The request
  /// is independent from the VOD search token so measuring never cancels the
  /// result list.
  Future<void> measureVodSources({bool force = false}) async {
    if (vodLatencyTesting.value) return;
    final hits = vodSlice.value.items;
    if (hits.isEmpty) return;
    final sources = {
      for (final source in ref.read(animeRankedSourcesProvider))
        source.id: source,
    };
    final ids = <String>[];
    final seen = <String>{};
    for (final hit in hits) {
      if (seen.add(hit.sourceId) && sources.containsKey(hit.sourceId)) {
        ids.add(hit.sourceId);
      }
    }
    if (ids.isEmpty) return;
    final now = DateTime.now();
    final targets = <AnimeSource>[];
    for (final id in ids) {
      final cached = _vodLatencyCache[id];
      if (!force &&
          cached != null &&
          now.difference(cached.at) < vodLatencyTtl) {
        continue;
      }
      targets.add(sources[id]!);
    }
    if (targets.isEmpty) {
      _seedLatency(hits);
      return;
    }

    final session = ++_latencySession;
    _latencyCancel?.cancel();
    final token = _latencyCancel = CancelToken();
    final client = ref.read(animeHttpClientProvider);
    vodLatencyTesting.value = true;
    final queue = [...targets];

    bool current() => ref.mounted && session == _latencySession;

    Future<void> worker() async {
      while (queue.isNotEmpty) {
        if (!current() || token.isCancelled) return;
        final source = queue.removeAt(0);
        final latency = await _probeVodLatency(client, source, token);
        if (!current() || token.isCancelled) return;
        _vodLatencyCache[source.id] = (ms: latency, at: DateTime.now());
        vodLatency.value = Map.unmodifiable({
          ...vodLatency.value,
          source.id: latency,
        });
      }
    }

    try {
      await Future.wait([for (var index = 0; index < 4; index++) worker()]);
    } finally {
      if (current()) vodLatencyTesting.value = false;
    }
    if (current()) _seedLatency(hits);
  }

  Future<int> _probeVodLatency(
    AnimeHttpClient client,
    AnimeSource source,
    CancelToken token,
  ) async {
    final base = source.baseUrl.trim().isNotEmpty
        ? source.baseUrl.trim()
        : source.apiUrl.trim();
    final uri = Uri.tryParse(base);
    if (uri == null || uri.host.isEmpty) return AnimeSource.latencyTimeout;
    final candidates = <String>{
      if (uri.hasScheme) '${uri.origin}/',
      if (source.apiUrl.trim().isNotEmpty) source.apiUrl.trim(),
      if (base.isNotEmpty) base,
    };
    for (final url in candidates) {
      final stopwatch = Stopwatch()..start();
      try {
        await client.head(
          url,
          headers: source.headers,
          cancelToken: token,
          timeout: vodLatencyTimeout,
          verifySsl: source.verifySsl,
        );
        stopwatch.stop();
        final elapsed = stopwatch.elapsedMilliseconds;
        return elapsed <= 0 ? 1 : elapsed;
      } catch (_) {
        stopwatch.stop();
        if (token.isCancelled) return AnimeSource.latencyTimeout;
      }
    }
    return AnimeSource.latencyTimeout;
  }

  void _resetVodLatencyState() {
    _latencySession++;
    _latencyCancel?.cancel();
    _latencyCancel = null;
    vodLatencyTesting.value = false;
    vodLatency.value = const {};
  }

  void _resetSlices() {
    final filters = videoSlice.value.filters;
    videoSlice.value = GlobalVideoSearchSlice(filters: filters);
    focusSlice.value = const GlobalFocusSearchSlice();
    userSlice.value = const GlobalUserSearchSlice();
    liveSlice.value = const GlobalLiveSearchSlice();
    vodSlice.value = const GlobalVodSearchSlice();
    _videoLoaded = false;
    _bangumiLoaded = false;
    _filmLoaded = false;
    _libraryLoaded = false;
    _userLoaded = false;
    _liveLoaded = false;
    _vodLoaded = false;
    _resetVodLatencyState();
  }

  void _cancelSearch() {
    _sessionId++;
    _searchCancel?.cancel();
    _searchCancel = null;
    _vodCancel?.cancel();
    _vodCancel = null;
    _vodSession++;
    _tabsLoading.clear();
  }

  bool _isCurrent(int session) => ref.mounted && session == _sessionId;
}
