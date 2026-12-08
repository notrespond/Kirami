import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/content/watch_later_service.dart';
import '../models/watch_later_item.dart';
import 'account_provider.dart';
import 'app_providers.dart';

final watchLaterServiceProvider = FutureProvider<WatchLaterService>((
  ref,
) async {
  final client = await ref.watch(networkProvider.future);
  return BiliWatchLaterService(client);
});

final watchLaterProvider =
    AsyncNotifierProvider<WatchLaterController, List<WatchLaterItem>>(
      WatchLaterController.new,
    );

class WatchLaterQueueState {
  const WatchLaterQueueState({this.bvids = const [], this.index = -1});

  final List<String> bvids;
  final int index;

  bool get active => index >= 0 && index < bvids.length;
  String? get current => active ? bvids[index] : null;
}

final watchLaterQueueProvider =
    NotifierProvider<WatchLaterQueueController, WatchLaterQueueState>(
      WatchLaterQueueController.new,
    );

class WatchLaterQueueController extends Notifier<WatchLaterQueueState> {
  @override
  WatchLaterQueueState build() => const WatchLaterQueueState();

  String? start(List<WatchLaterItem> items) {
    final bvids = [
      for (final item in items)
        if (item.isPlayable) item.bvid,
    ];
    if (bvids.isEmpty) return null;
    state = WatchLaterQueueState(bvids: bvids, index: 0);
    return bvids.first;
  }

  String? next() {
    final nextIndex = state.index + 1;
    if (nextIndex >= state.bvids.length) {
      stop();
      return null;
    }
    state = WatchLaterQueueState(bvids: state.bvids, index: nextIndex);
    return state.current;
  }

  void stop() => state = const WatchLaterQueueState();
}

class WatchLaterController extends AsyncNotifier<List<WatchLaterItem>> {
  Future<void> _mutationQueue = Future.value();

  Future<T> _serialized<T>(Future<T> Function() action) {
    final next = _mutationQueue.catchError((Object _) {}).then((_) => action());
    _mutationQueue = next.then((_) {}, onError: (Object _) {});
    return next;
  }

  @override
  Future<List<WatchLaterItem>> build() async {
    final account = ref.watch(accountProvider).asData?.value;
    if (account == null) return const [];
    return (await _service()).list();
  }

  Future<WatchLaterService> _service() =>
      ref.read(watchLaterServiceProvider.future);

  bool contains(int aid) =>
      state.asData?.value.any((item) => item.aid == aid) ?? false;

  bool containsVideo(int aid, String bvid) =>
      state.asData?.value.any(
        (item) =>
            (aid > 0 && item.aid == aid) ||
            (bvid.isNotEmpty && item.bvid == bvid),
      ) ??
      false;

  Future<void> toggle(WatchLaterItem item) async {
    if (containsVideo(item.aid, item.bvid)) {
      await remove(item.aid, bvid: item.bvid);
    } else {
      await add(
        item.aid,
        bvid: item.bvid,
        title: item.title,
        coverUrl: item.coverUrl,
        ownerName: item.ownerName,
        duration: item.duration,
        viewCount: item.viewCount,
      );
    }
  }

  Future<void> add(
    int aid, {
    String bvid = '',
    String title = '',
    String coverUrl = '',
    String ownerName = '',
    Duration duration = Duration.zero,
    int viewCount = 0,
  }) => _serialized(() async {
    final service = await _service();
    final before = state.asData?.value;
    final optimistic = WatchLaterItem(
      aid: aid,
      bvid: bvid,
      title: title,
      coverUrl: coverUrl,
      ownerName: ownerName,
      duration: duration,
      progress: Duration.zero,
      viewCount: viewCount,
    );
    if (!containsVideo(aid, bvid)) {
      state = AsyncData([...?before, optimistic]);
    }
    try {
      await service.add(aid, bvid: bvid);
    } catch (error) {
      if (before != null) state = AsyncData(before);
      rethrow;
    }
    try {
      final latest = await service.list();
      final merged = latest.any(
        (item) =>
            (aid > 0 && item.aid == aid) ||
            (bvid.isNotEmpty && item.bvid == bvid),
      )
          ? latest
          : [
              ...latest,
              if (optimistic.bvid.isNotEmpty) optimistic,
            ];
      state = AsyncData(merged);
    } catch (error) {
      debugPrint('[watchlater] queue refresh failed: $error');
    }
  });

  Future<void> remove(int aid, {String bvid = ''}) => _serialized(() async {
    final service = await _service();
    await service.remove(aid, bvid: bvid);
    final current = state.asData?.value;
    if (current != null) {
      state = AsyncData([
        for (final item in current)
          if (!((aid > 0 && item.aid == aid) ||
              (bvid.isNotEmpty && item.bvid == bvid)))
            item,
      ]);
    }
  });

  Future<void> clear() => _serialized(() async {
    final service = await _service();
    await service.clear();
    state = const AsyncData([]);
  });

  Future<void> refresh() async {
    state = AsyncData(await (await _service()).list());
  }
}
