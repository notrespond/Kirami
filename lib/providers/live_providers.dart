import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/live/bili_live_service.dart';
import '../models/live_room.dart';
import 'app_providers.dart';

final liveServiceProvider = FutureProvider<BiliLiveService>((ref) async {
  final client = await ref.watch(networkProvider.future);
  return BiliLiveService(client);
});

class LiveRoomsState {
  const LiveRoomsState({
    required this.rooms,
    required this.nextPage,
    required this.hasMore,
    this.loadingMore = false,
    this.refreshing = false,
    this.error,
    this.refreshError,
  });

  final List<LiveRoom> rooms;
  final int nextPage;
  final bool hasMore;
  final bool loadingMore;
  final bool refreshing;
  final String? error;
  final String? refreshError;

  LiveRoomsState copyWith({
    List<LiveRoom>? rooms,
    int? nextPage,
    bool? hasMore,
    bool? loadingMore,
    bool? refreshing,
    String? error,
    String? refreshError,
  }) => LiveRoomsState(
    rooms: rooms ?? this.rooms,
    nextPage: nextPage ?? this.nextPage,
    hasMore: hasMore ?? this.hasMore,
    loadingMore: loadingMore ?? this.loadingMore,
    refreshing: refreshing ?? this.refreshing,
    error: error,
    refreshError: refreshError,
  );
}

final liveRoomsProvider =
    AsyncNotifierProvider<LiveRoomsController, LiveRoomsState>(
      LiveRoomsController.new,
    );

class LiveRoomsController extends AsyncNotifier<LiveRoomsState> {
  int _revision = 0;

  @override
  Future<LiveRoomsState> build() async {
    final service = await ref.watch(liveServiceProvider.future);
    final page = await service.rooms(page: 1);
    return LiveRoomsState(
      rooms: page.rooms,
      nextPage: 2,
      hasMore: page.hasMore,
    );
  }

  Future<void> refresh() async {
    final current = state.asData?.value;
    if (current == null) {
      ref.invalidateSelf();
      return;
    }
    final revision = ++_revision;
    state = AsyncData(current.copyWith(refreshing: true, refreshError: null));
    try {
      final service = await ref.read(liveServiceProvider.future);
      final page = await service.rooms(page: 1);
      if (revision != _revision) return;
      state = AsyncData(
        LiveRoomsState(rooms: page.rooms, nextPage: 2, hasMore: page.hasMore),
      );
    } catch (_) {
      if (revision != _revision) return;
      state = AsyncData(
        current.copyWith(refreshing: false, refreshError: '直播列表刷新失败，请重试'),
      );
    }
  }

  Future<void> loadMore() async {
    final current = state.asData?.value;
    if (current == null || !current.hasMore || current.loadingMore) return;
    final revision = _revision;
    state = AsyncData(current.copyWith(loadingMore: true, error: null));
    try {
      final service = await ref.read(liveServiceProvider.future);
      final page = await service.rooms(page: current.nextPage);
      if (revision != _revision) return;
      final seen = current.rooms.map((room) => room.roomId).toSet();
      final rooms = [
        ...current.rooms,
        ...page.rooms.where((room) => !seen.contains(room.roomId)),
      ];
      state = AsyncData(
        current.copyWith(
          rooms: rooms,
          nextPage: current.nextPage + 1,
          hasMore: page.hasMore,
          loadingMore: false,
        ),
      );
    } catch (_) {
      if (revision != _revision) return;
      state = AsyncData(current.copyWith(loadingMore: false, error: '加载更多失败'));
    }
  }
}

final followedLiveProvider = FutureProvider.autoDispose<List<LiveRoom>>((
  ref,
) async {
  final service = await ref.watch(liveServiceProvider.future);
  return service.followedRooms();
});
