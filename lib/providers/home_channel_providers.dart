import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/content/bili_home_service.dart';
import '../models/bangumi_channel.dart';
import '../models/home_channel.dart';
import '../models/search_items.dart';
import '../models/video_summary.dart';
import '../utils/memory_probe.dart';
import 'account_provider.dart';
import 'app_providers.dart';
import 'content_providers.dart';

final homeServiceProvider = FutureProvider<HomeService>((ref) async {
  final client = await ref.watch(networkProvider.future);
  return BiliHomeService(client);
});

final homeChannelProvider =
    NotifierProvider<HomeChannelController, HomeChannel>(
      HomeChannelController.new,
    );

class HomeChannelController extends Notifier<HomeChannel> {
  @override
  HomeChannel build() => HomeChannel.recommend;

  void select(HomeChannel value) => state = value;
}

class HomeChannelFeedState {
  const HomeChannelFeedState({
    required this.items,
    required this.nextPage,
    required this.hasMore,
    this.sort = RegionSort.popular,
    this.loadingMore = false,
    this.refreshing = false,
    this.error,
  });

  final List<VideoSummary> items;
  final int nextPage;
  final bool hasMore;
  final RegionSort sort;
  final bool loadingMore;
  final bool refreshing;
  final String? error;

  HomeChannelFeedState copyWith({
    List<VideoSummary>? items,
    int? nextPage,
    bool? hasMore,
    RegionSort? sort,
    bool? loadingMore,
    bool? refreshing,
    String? error,
  }) => HomeChannelFeedState(
    items: items ?? this.items,
    nextPage: nextPage ?? this.nextPage,
    hasMore: hasMore ?? this.hasMore,
    sort: sort ?? this.sort,
    loadingMore: loadingMore ?? this.loadingMore,
    refreshing: refreshing ?? this.refreshing,
    error: error,
  );
}

final homeChannelFeedProvider =
    AsyncNotifierProvider.family<
      HomeChannelFeedController,
      HomeChannelFeedState,
      HomeChannel
    >(HomeChannelFeedController.new);

class HomeChannelFeedController extends AsyncNotifier<HomeChannelFeedState> {
  HomeChannelFeedController(this.channel);

  final HomeChannel channel;
  int _revision = 0;

  @override
  Future<HomeChannelFeedState> build() async {
    MemoryProbe.trackHomeFeed(
      channel.name,
      this,
      (obj) =>
          (obj as HomeChannelFeedController).state.asData?.value.items.length ??
          0,
    );
    final service = await ref.watch(homeServiceProvider.future);
    final page = await _fetch(service, 1, RegionSort.popular);
    return HomeChannelFeedState(
      items: page.items,
      nextPage: 2,
      hasMore: page.hasMore,
    );
  }

  Future<void> setSort(RegionSort value) async {
    final current = state.asData?.value;
    if (current == null || current.sort == value || !channel.isRegion) return;
    final revision = ++_revision;
    state = AsyncData(current.copyWith(refreshing: true, error: null));
    try {
      final service = await ref.read(homeServiceProvider.future);
      final page = await _fetch(service, 1, value);
      if (revision != _revision) return;
      state = AsyncData(
        HomeChannelFeedState(
          items: page.items,
          nextPage: 2,
          hasMore: page.hasMore,
          sort: value,
        ),
      );
    } catch (_) {
      if (revision != _revision) return;
      state = AsyncData(
        current.copyWith(refreshing: false, error: '切换分区内容失败，请重试'),
      );
    }
  }

  Future<void> refresh() async {
    final current = state.asData?.value;
    if (current == null) return;
    final revision = ++_revision;
    state = AsyncData(current.copyWith(refreshing: true, error: null));
    try {
      final service = await ref.read(homeServiceProvider.future);
      // 换一换 advances to the next slice/page and wraps around at the end.
      final requestPage = current.nextPage;
      var page = await _fetch(service, requestPage, current.sort);
      var nextPage = page.hasMore ? requestPage + 1 : 1;
      if (page.items.isEmpty && requestPage > 1) {
        page = await _fetch(service, 1, current.sort);
        nextPage = page.hasMore ? 2 : 1;
      }
      if (revision != _revision) return;
      state = AsyncData(
        HomeChannelFeedState(
          items: page.items,
          nextPage: nextPage,
          hasMore: page.hasMore,
          sort: current.sort,
        ),
      );
    } catch (_) {
      if (revision != _revision) return;
      state = AsyncData(current.copyWith(refreshing: false, error: '刷新失败，请重试'));
    }
  }

  Future<void> loadMore() async {
    final current = state.asData?.value;
    if (current == null ||
        !current.hasMore ||
        current.loadingMore ||
        current.refreshing) {
      return;
    }
    final revision = _revision;
    state = AsyncData(current.copyWith(loadingMore: true, error: null));
    try {
      final service = await ref.read(homeServiceProvider.future);
      final page = await _fetch(service, current.nextPage, current.sort);
      if (revision != _revision) return;
      final seen = current.items.map((item) => item.bvid).toSet();
      state = AsyncData(
        HomeChannelFeedState(
          items: [
            ...current.items,
            ...page.items.where((item) => seen.add(item.bvid)),
          ],
          nextPage: current.nextPage + 1,
          hasMore: page.hasMore,
          sort: current.sort,
        ),
      );
    } catch (_) {
      if (revision != _revision) return;
      state = AsyncData(
        current.copyWith(loadingMore: false, error: '加载更多失败，请重试'),
      );
    }
  }

  Future<PagedItems<VideoSummary>> _fetch(
    HomeService service,
    int page,
    RegionSort sort,
  ) {
    final rid = channel.rid;
    if (channel == HomeChannel.recommend) {
      return service.recommend(freshIndex: page);
    }
    if (channel == HomeChannel.hot) {
      return service.popular(page: page);
    }
    if (rid != null) {
      if (sort == RegionSort.latest) {
        return service.regionLatest(rid, page: page);
      }
      return service.regionPopular(rid, page: page);
    }
    return Future.value(const PagedItems(items: [], page: 1, hasMore: false));
  }
}

class BangumiShelfState {
  const BangumiShelfState({
    required this.items,
    required this.page,
    required this.hasMore,
    required this.filter,
    required this.schedule,
    this.days = const [],
    this.loadingMore = false,
    this.refreshing = false,
    this.error,
  });

  final List<BangumiPosterItem> items;
  final int page;
  final bool hasMore;
  final BangumiFilter filter;
  final BangumiSchedule schedule;
  final List<BangumiTimelineDay> days;
  final bool loadingMore;
  final bool refreshing;
  final String? error;

  BangumiShelfState copyWith({
    List<BangumiPosterItem>? items,
    int? page,
    bool? hasMore,
    BangumiFilter? filter,
    BangumiSchedule? schedule,
    List<BangumiTimelineDay>? days,
    bool? loadingMore,
    bool? refreshing,
    String? error,
  }) => BangumiShelfState(
    items: items ?? this.items,
    page: page ?? this.page,
    hasMore: hasMore ?? this.hasMore,
    filter: filter ?? this.filter,
    schedule: schedule ?? this.schedule,
    days: days ?? this.days,
    loadingMore: loadingMore ?? this.loadingMore,
    refreshing: refreshing ?? this.refreshing,
    error: error,
  );
}

final bangumiShelfProvider =
    AsyncNotifierProvider<BangumiShelfController, BangumiShelfState>(
      BangumiShelfController.new,
    );

class BangumiShelfController extends AsyncNotifier<BangumiShelfState> {
  int _revision = 0;

  @override
  Future<BangumiShelfState> build() async => _load(
    const BangumiShelfState(
      items: [],
      page: 1,
      hasMore: false,
      filter: BangumiFilter.all,
      schedule: BangumiSchedule.all,
    ),
  );

  Future<void> setFilter(BangumiFilter value) async {
    final current = state.asData?.value;
    if (current == null || current.filter == value) return;
    await _reload(current.copyWith(filter: value, schedule: current.schedule));
  }

  Future<void> setSchedule(BangumiSchedule value) async {
    final current = state.asData?.value;
    if (current == null || current.schedule == value) return;
    await _reload(current.copyWith(schedule: value, filter: current.filter));
  }

  Future<void> refresh() async {
    final current = state.asData?.value;
    if (current == null) return;
    await _reload(current);
  }

  Future<void> _reload(BangumiShelfState current) async {
    final revision = ++_revision;
    state = AsyncData(current.copyWith(refreshing: true, error: null));
    try {
      final next = await _load(current);
      if (revision != _revision) return;
      state = AsyncData(next.copyWith(refreshing: false));
    } catch (_) {
      if (revision != _revision) return;
      state = AsyncData(
        current.copyWith(refreshing: false, error: '加载番剧频道失败，请重试'),
      );
    }
  }

  Future<void> loadMore() async {
    final current = state.asData?.value;
    if (current == null ||
        current.schedule != BangumiSchedule.all ||
        !current.hasMore ||
        current.loadingMore ||
        current.refreshing) {
      return;
    }
    final revision = _revision;
    state = AsyncData(current.copyWith(loadingMore: true));
    try {
      final service = await ref.read(homeServiceProvider.future);
      final page = await service.bangumiSeason(
        current.filter,
        page: current.page + 1,
      );
      if (revision != _revision) return;
      final seen = current.items.map((item) => item.seasonId).toSet();
      state = AsyncData(
        current.copyWith(
          items: [
            ...current.items,
            ...page.items.where((item) => seen.add(item.seasonId)),
          ],
          page: current.page + 1,
          hasMore: page.hasMore,
          loadingMore: false,
        ),
      );
    } catch (_) {
      if (revision != _revision) return;
      state = AsyncData(
        current.copyWith(loadingMore: false, error: '加载番剧失败，请重试'),
      );
    }
  }

  Future<BangumiShelfState> _load(BangumiShelfState current) async {
    final service = await ref.read(homeServiceProvider.future);
    if (current.schedule == BangumiSchedule.all) {
      final page = await service.bangumiSeason(current.filter, page: 1);
      return current.copyWith(
        items: page.items,
        page: 1,
        hasMore: page.hasMore,
        days: const [],
        refreshing: false,
        error: null,
      );
    }
    final days = await service.bangumiTimeline(current.filter);
    BangumiTimelineDay? day;
    for (final item in days) {
      if (item.dayOfWeek == current.schedule.dayOfWeek) {
        day = item;
        break;
      }
    }
    return current.copyWith(
      items: day?.items ?? const [],
      page: 1,
      hasMore: false,
      days: days,
      refreshing: false,
      error: null,
    );
  }
}

final bangumiFollowProvider =
    AsyncNotifierProvider<BangumiFollowController, PagedState<FollowedBangumi>>(
      BangumiFollowController.new,
    );

class BangumiFollowController
    extends AsyncNotifier<PagedState<FollowedBangumi>> {
  int _revision = 0;

  @override
  Future<PagedState<FollowedBangumi>> build() async {
    _revision++;
    final account = await ref.watch(accountProvider.future);
    if (account == null) {
      return const PagedState(items: [], nextPage: 1, hasMore: false);
    }
    final service = await ref.watch(homeServiceProvider.future);
    final page = await service.followedBangumi(mid: account.mid);
    return PagedState(items: page.items, nextPage: 2, hasMore: page.hasMore);
  }

  Future<void> refresh() async {
    _revision++;
    ref.invalidateSelf();
  }

  Future<void> loadMore() async {
    final current = state.asData?.value;
    if (current == null || !current.hasMore || current.loadingMore) return;
    final account = await ref.read(accountProvider.future);
    if (account == null) return;
    final revision = ++_revision;
    state = AsyncData(current.copyWith(loadingMore: true));
    try {
      final service = await ref.read(homeServiceProvider.future);
      final page = await service.followedBangumi(
        mid: account.mid,
        page: current.nextPage,
      );
      if (revision != _revision) return;
      final seen = current.items.map((item) => item.seasonId).toSet();
      state = AsyncData(
        PagedState(
          items: [
            ...current.items,
            ...page.items.where((item) => seen.add(item.seasonId)),
          ],
          nextPage: current.nextPage + 1,
          hasMore: page.hasMore,
        ),
      );
    } catch (_) {
      if (revision != _revision) return;
      state = AsyncData(
        current.copyWith(loadingMore: false, error: '加载追番失败，请重试'),
      );
    }
  }
}
