import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import '../core/content/bili_dynamic_service.dart';
import '../models/dynamic_item.dart';
import 'account_provider.dart';
import 'app_providers.dart';

final dynamicServiceProvider = FutureProvider<BiliDynamicService>((ref) async {
  final client = await ref.watch(networkProvider.future);
  return BiliDynamicService(client);
});

class DynamicFeedState {
  const DynamicFeedState({
    required this.items,
    required this.offset,
    required this.hasMore,
    this.type = 'all',
    this.loadingMore = false,
    this.refreshing = false,
    this.error,
    this.refreshError,
  });

  final List<DynamicItem> items;
  final String offset;
  final bool hasMore;
  final String type;
  final bool loadingMore;
  final bool refreshing;
  final String? error;
  final String? refreshError;

  DynamicFeedState copyWith({
    List<DynamicItem>? items,
    String? offset,
    bool? hasMore,
    String? type,
    bool? loadingMore,
    bool? refreshing,
    String? error,
    String? refreshError,
  }) => DynamicFeedState(
    items: items ?? this.items,
    offset: offset ?? this.offset,
    hasMore: hasMore ?? this.hasMore,
    type: type ?? this.type,
    loadingMore: loadingMore ?? this.loadingMore,
    refreshing: refreshing ?? this.refreshing,
    error: error,
    refreshError: refreshError,
  );
}

final dynamicUnreadProvider = NotifierProvider<DynamicUnreadController, int>(
  DynamicUnreadController.new,
);

class DynamicUnreadController extends Notifier<int> {
  Timer? _timer;
  ListenerId? _windowListener;
  int _epoch = 0;
  int _mid = 0;
  String _baseline = '';

  @override
  int build() {
    final mid = ref.watch(
      accountProvider.select((value) => value.asData?.value?.mid ?? 0),
    );
    _timer?.cancel();
    final window = ref.read(desktopWindowProvider);
    final previousListener = _windowListener;
    if (previousListener != null) {
      window.removeWindowListener(previousListener);
      _windowListener = null;
    }
    _epoch++;
    if (mid <= 0) {
      _mid = 0;
      _baseline = '';
      return 0;
    }
    if (_mid != mid) {
      _mid = mid;
      _baseline = '';
    }
    unawaited(_load(mid));
    _timer = Timer.periodic(const Duration(minutes: 3), (_) {
      unawaited(_load(mid));
    });
    if (window.enabled) {
      _windowListener = window.addWindowListener((event) {
        if (event is WindowFocusedEvent) unawaited(_load(mid));
      });
    }
    ref.onDispose(() {
      _timer?.cancel();
      final listener = _windowListener;
      if (listener != null) window.removeWindowListener(listener);
    });
    return 0;
  }

  Future<void> _load(int mid) async {
    final epoch = _epoch;
    try {
      final service = await ref.read(dynamicServiceProvider.future);
      final hadBaseline = _baseline.isNotEmpty;
      try {
        final status = await service.updateStatus(baseline: _baseline);
        if (!ref.mounted || epoch != _epoch || mid != _mid) return;
        if (status.baseline.isNotEmpty) _baseline = status.baseline;
        // The first response only seeds the baseline; existing unread items
        // must not light the dot on a cold start.
        state = hadBaseline && _baseline.isNotEmpty && status.updateCount > 0
            ? status.updateCount
            : 0;
        return;
      } catch (error) {
        debugPrint('[dynamic] update check failed mid=$mid: $error');
      }
      // Fallback used if the polymer update endpoint is unavailable.
      final count = await service.unreadCount(mid);
      if (!ref.mounted || epoch != _epoch || mid != _mid) return;
      state = count;
    } catch (error) {
      debugPrint('[dynamic] unread check failed mid=$mid: $error');
    }
  }

  void clear() {
    _epoch++;
    _baseline = '';
    state = 0;
  }
}

final dynamicFeedProvider =
    AsyncNotifierProvider<DynamicFeedController, DynamicFeedState>(
      DynamicFeedController.new,
    );

class DynamicFeedController extends AsyncNotifier<DynamicFeedState> {
  int _revision = 0;

  @override
  Future<DynamicFeedState> build() async {
    final service = await ref.watch(dynamicServiceProvider.future);
    final page = await service.feed();
    return DynamicFeedState(
      items: page.items,
      offset: page.offset,
      hasMore: page.hasMore,
    );
  }

  Future<void> setType(String type) async {
    final current = state.asData?.value;
    if (current == null || current.type == type) return;
    final revision = ++_revision;
    state = const AsyncLoading<DynamicFeedState>();
    try {
      final service = await ref.read(dynamicServiceProvider.future);
      final page = await service.feed(type: type);
      if (revision != _revision) return;
      state = AsyncData(
        DynamicFeedState(
          items: page.items,
          offset: page.offset,
          hasMore: page.hasMore,
          type: type,
        ),
      );
    } catch (error, stack) {
      if (revision != _revision) return;
      state = AsyncError(error, stack);
    }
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
      final service = await ref.read(dynamicServiceProvider.future);
      final page = await service.feed(type: current.type);
      if (revision != _revision) return;
      state = AsyncData(
        DynamicFeedState(
          items: page.items,
          offset: page.offset,
          hasMore: page.hasMore,
          type: current.type,
        ),
      );
    } catch (_) {
      if (revision != _revision) return;
      state = AsyncData(
        current.copyWith(refreshing: false, refreshError: '动态刷新失败，请重试'),
      );
    }
  }

  Future<void> toggleLike(DynamicItem item) async {
    final current = state.asData?.value;
    if (current == null) return;
    final existing = current.items.where((entry) => entry.id == item.id);
    if (existing.isEmpty) return;
    final before = existing.first;
    final nextLiked = !before.liked;
    final nextCount = (before.likeCount + (nextLiked ? 1 : -1))
        .clamp(0, 1 << 31)
        .toInt();
    _replaceItem(
      item.id,
      (value) => value.copyWith(liked: nextLiked, likeCount: nextCount),
    );
    try {
      final service = await ref.read(dynamicServiceProvider.future);
      await service.likeDynamic(dynId: item.id, like: nextLiked);
    } catch (_) {
      _replaceItem(item.id, (_) => before);
      rethrow;
    }
  }

  void setCommentCount(String id, int count) {
    _replaceItem(
      id,
      (value) => value.copyWith(commentCount: count < 0 ? 0 : count),
    );
  }

  void _replaceItem(String id, DynamicItem Function(DynamicItem) update) {
    final current = state.asData?.value;
    if (current == null) return;
    var changed = false;
    final items = <DynamicItem>[];
    for (final item in current.items) {
      if (item.id == id) {
        items.add(update(item));
        changed = true;
      } else {
        items.add(item);
      }
    }
    if (changed) state = AsyncData(current.copyWith(items: items));
  }

  Future<void> loadMore() async {
    final current = state.asData?.value;
    if (current == null || !current.hasMore || current.loadingMore) return;
    final revision = _revision;
    state = AsyncData(current.copyWith(loadingMore: true, error: null));
    try {
      final service = await ref.read(dynamicServiceProvider.future);
      final page = await service.feed(
        type: current.type,
        offset: current.offset,
      );
      if (revision != _revision) return;
      final seen = current.items.map((item) => item.id).toSet();
      state = AsyncData(
        current.copyWith(
          items: [
            ...current.items,
            ...page.items.where((item) => !seen.contains(item.id)),
          ],
          offset: page.offset,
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
