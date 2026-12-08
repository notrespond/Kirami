import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/content/bili_content_service.dart';
import '../models/comment_item.dart';
import '../models/search_items.dart';
import '../models/video_summary.dart';
import '../utils/memory_probe.dart';
import 'app_providers.dart';

final contentServiceProvider = FutureProvider<ContentService>((ref) async {
  final client = await ref.watch(networkProvider.future);
  return BiliContentService(client);
});

final relatedVideosProvider = FutureProvider.autoDispose
    .family<List<VideoSummary>, String>((ref, bvid) async {
    final service = await ref.watch(contentServiceProvider.future);
    final result = await service.relatedVideos(bvid);
    MemoryProbe.trackRelatedVideos(
      bvid,
      result,
      (obj) => (obj as List<VideoSummary>).length,
    );
    return result;
  },
);

final ownerFansProvider = FutureProvider.autoDispose.family<int?, int>((
  ref,
  mid,
) async {
  final service = await ref.watch(contentServiceProvider.future);
  return service.fansCount(mid);
});

final replyEmotePackagesProvider =
    FutureProvider.autoDispose<List<CommentEmotePackage>>((ref) async {
      final service = await ref.watch(contentServiceProvider.future);
      try {
        return await service.replyEmotePackages();
      } catch (_) {
        return const [];
      }
    });

class PagedState<T> {
  const PagedState({
    required this.items,
    required this.nextPage,
    required this.hasMore,
    this.loadingMore = false,
    this.error,
  });

  final List<T> items;
  final int nextPage;
  final bool hasMore;
  final bool loadingMore;
  final String? error;

  PagedState<T> copyWith({
    List<T>? items,
    int? nextPage,
    bool? hasMore,
    bool? loadingMore,
    String? error,
  }) => PagedState(
    items: items ?? this.items,
    nextPage: nextPage ?? this.nextPage,
    hasMore: hasMore ?? this.hasMore,
    loadingMore: loadingMore ?? this.loadingMore,
    error: error,
  );
}

abstract class _SearchController<T> extends AsyncNotifier<PagedState<T>> {
  _SearchController(this.keyword);

  final String keyword;

  Future<PagedItems<T>> fetchPage(ContentService service, int page);

  @override
  Future<PagedState<T>> build() async {
    final service = await ref.watch(contentServiceProvider.future);
    final result = await fetchPage(service, 1);
    return PagedState(
      items: result.items,
      nextPage: 2,
      hasMore: result.hasMore,
    );
  }

  Future<void> loadMore() async {
    final current = state.asData?.value;
    if (current == null || !current.hasMore || current.loadingMore) return;
    state = AsyncData(current.copyWith(loadingMore: true));
    try {
      final service = await ref.read(contentServiceProvider.future);
      final result = await fetchPage(service, current.nextPage);
      state = AsyncData(
        PagedState(
          items: [...current.items, ...result.items],
          nextPage: current.nextPage + 1,
          hasMore: result.hasMore,
        ),
      );
    } catch (_) {
      state = AsyncData(
        current.copyWith(loadingMore: false, error: '加载更多失败，请重试'),
      );
    }
  }
}

final videoSearchProvider = AsyncNotifierProvider.autoDispose
    .family<VideoSearchController, PagedState<VideoSummary>, String>(
      VideoSearchController.new,
    );

class VideoSearchController extends _SearchController<VideoSummary> {
  VideoSearchController(super.keyword);

  @override
  Future<PagedItems<VideoSummary>> fetchPage(
    ContentService service,
    int page,
  ) => service.searchVideos(keyword, page);
}

final bangumiSearchProvider = AsyncNotifierProvider.autoDispose
    .family<BangumiSearchController, PagedState<BangumiSearchItem>, String>(
      BangumiSearchController.new,
    );

class BangumiSearchController extends _SearchController<BangumiSearchItem> {
  BangumiSearchController(super.keyword);

  @override
  Future<PagedItems<BangumiSearchItem>> fetchPage(
    ContentService service,
    int page,
  ) => service.searchBangumi(keyword, page);
}

final liveSearchProvider = AsyncNotifierProvider.autoDispose
    .family<LiveSearchController, PagedState<LiveSearchItem>, String>(
      LiveSearchController.new,
    );

class LiveSearchController extends _SearchController<LiveSearchItem> {
  LiveSearchController(super.keyword);

  @override
  Future<PagedItems<LiveSearchItem>> fetchPage(
    ContentService service,
    int page,
  ) => service.searchLive(keyword, page);
}

class CommentFeedState {
  const CommentFeedState({
    required this.comments,
    required this.nextOffset,
    required this.allCount,
    required this.mode,
    this.loadingMore = false,
    this.error,
  });

  final List<CommentItem> comments;
  final String? nextOffset;
  final int allCount;
  final int mode;
  final bool loadingMore;
  final String? error;

  bool get hasMore => nextOffset != null;

  CommentFeedState copyWith({
    List<CommentItem>? comments,
    String? nextOffset,
    int? allCount,
    int? mode,
    bool? loadingMore,
    String? error,
  }) => CommentFeedState(
    comments: comments ?? this.comments,
    nextOffset: nextOffset,
    allCount: allCount ?? this.allCount,
    mode: mode ?? this.mode,
    loadingMore: loadingMore ?? this.loadingMore,
    error: error,
  );
}

final commentFeedProvider = AsyncNotifierProvider.autoDispose
    .family<CommentFeedController, CommentFeedState, int>(
      CommentFeedController.new,
    );

class CommentFeedController extends AsyncNotifier<CommentFeedState> {
  CommentFeedController(this.aid);

  final int aid;
  int _revision = 0;

  @override
  Future<CommentFeedState> build() async {
    ref.onDispose(() => MemoryProbe.untrackCommentFeed(aid, this));
    MemoryProbe.trackCommentFeed(aid, this, (obj) {
      final controller = obj as CommentFeedController;
      if (!controller.ref.mounted) return 0;
      return controller.state.asData?.value.comments.length ?? 0;
    });
    final service = await ref.watch(contentServiceProvider.future);
    final page = await service.comments(aid: aid, mode: 3);
    return CommentFeedState(
      comments: page.comments,
      nextOffset: page.nextOffset,
      allCount: page.allCount,
      mode: 3,
    );
  }

  Future<void> setMode(int mode) async {
    final current = state.asData?.value;
    if (current == null || current.mode == mode) return;
    final revision = ++_revision;
    state = const AsyncLoading<CommentFeedState>();
    try {
      final service = await ref.read(contentServiceProvider.future);
      if (!ref.mounted) return;
      final page = await service.comments(aid: aid, mode: mode);
      if (!ref.mounted || revision != _revision) return;
      state = AsyncData(
        CommentFeedState(
          comments: page.comments,
          nextOffset: page.nextOffset,
          allCount: page.allCount,
          mode: mode,
        ),
      );
    } catch (error) {
      if (!ref.mounted || revision != _revision) return;
      state = AsyncError(error, StackTrace.current);
    }
  }

  /// Inserts a freshly posted comment without waiting for a refetch.
  void addComment(CommentItem comment) {
    if (!ref.mounted) return;
    final current = state.asData?.value;
    if (current == null) return;
    final seen = current.comments.any((item) => item.rpid == comment.rpid);
    if (seen) return;
    state = AsyncData(
      CommentFeedState(
        comments: [comment, ...current.comments],
        nextOffset: current.nextOffset,
        allCount: current.allCount + 1,
        mode: current.mode,
        loadingMore: current.loadingMore,
        error: current.error,
      ),
    );
  }

  /// Optimistically toggles comment like state and syncs with Bilibili API.
  Future<void> toggleLike(CommentItem target) async {
    if (!ref.mounted) return;
    final current = state.asData?.value;
    if (current == null) return;
    final nextLiked = !target.liked;
    final nextCount = math.max(0, target.likeCount + (nextLiked ? 1 : -1));

    List<CommentItem> patchList(
      List<CommentItem> list, {
      required bool liked,
      required bool disliked,
      required int likeCount,
    }) => [
      for (final item in list)
        if (item.rpid == target.rpid)
          item.copyWith(
            liked: liked,
            disliked: disliked,
            likeCount: likeCount,
          )
        else
          item,
    ];

    state = AsyncData(
      current.copyWith(
        comments: patchList(
          current.comments,
          liked: nextLiked,
          disliked: nextLiked ? false : target.disliked,
          likeCount: nextCount,
        ),
      ),
    );
    try {
      final service = await ref.read(contentServiceProvider.future);
      await service.likeComment(aid: aid, rpid: target.rpid, like: nextLiked);
    } catch (_) {
      if (ref.mounted) {
        final latest = state.asData?.value;
        if (latest != null) {
          state = AsyncData(
            latest.copyWith(
              comments: patchList(
                latest.comments,
                liked: target.liked,
                disliked: target.disliked,
                likeCount: target.likeCount,
              ),
            ),
          );
        }
      }
      rethrow;
    }
  }

  /// Optimistically toggles comment dislike state and syncs with Bilibili API.
  Future<void> toggleDislike(CommentItem target) async {
    if (!ref.mounted) return;
    final current = state.asData?.value;
    if (current == null) return;
    final nextDisliked = !target.disliked;
    final nextLiked = nextDisliked ? false : target.liked;
    final nextCount = (nextDisliked && target.liked)
        ? math.max(0, target.likeCount - 1)
        : target.likeCount;

    List<CommentItem> patchList(
      List<CommentItem> list, {
      required bool liked,
      required bool disliked,
      required int likeCount,
    }) => [
      for (final item in list)
        if (item.rpid == target.rpid)
          item.copyWith(
            liked: liked,
            disliked: disliked,
            likeCount: likeCount,
          )
        else
          item,
    ];

    state = AsyncData(
      current.copyWith(
        comments: patchList(
          current.comments,
          liked: nextLiked,
          disliked: nextDisliked,
          likeCount: nextCount,
        ),
      ),
    );
    try {
      final service = await ref.read(contentServiceProvider.future);
      await service.dislikeComment(
        aid: aid,
        rpid: target.rpid,
        dislike: nextDisliked,
      );
    } catch (_) {
      if (ref.mounted) {
        final latest = state.asData?.value;
        if (latest != null) {
          state = AsyncData(
            latest.copyWith(
              comments: patchList(
                latest.comments,
                liked: target.liked,
                disliked: target.disliked,
                likeCount: target.likeCount,
              ),
            ),
          );
        }
      }
      rethrow;
    }
  }

  /// Records a freshly submitted sub-reply onto the matching root comment.
  void incrementReplyCount(int rootRpid) {
    if (!ref.mounted || rootRpid <= 0) return;
    final current = state.asData?.value;
    if (current == null) return;
    state = AsyncData(
      current.copyWith(
        allCount: current.allCount + 1,
        comments: [
          for (final item in current.comments)
            if (item.rpid == rootRpid)
              item.copyWith(replyCount: item.replyCount + 1)
            else
              item,
        ],
      ),
    );
  }

  Future<void> loadMore() async {
    final current = state.asData?.value;
    if (current == null || !current.hasMore || current.loadingMore) {
      return;
    }
    state = AsyncData(current.copyWith(loadingMore: true));
    final revision = _revision;
    try {
      final service = await ref.read(contentServiceProvider.future);
      if (!ref.mounted) return;
      final page = await service.comments(
        aid: aid,
        mode: current.mode,
        offset: current.nextOffset,
      );
      if (!ref.mounted || revision != _revision) return;
      final seen = current.comments.map((item) => item.rpid).toSet();
      final appended = page.comments
          .where((item) => seen.add(item.rpid))
          .toList();
      final stuckCursor =
          appended.isEmpty && page.nextOffset == current.nextOffset;
      state = AsyncData(
        CommentFeedState(
          comments: [...current.comments, ...appended],
          nextOffset: stuckCursor ? null : page.nextOffset,
          allCount: page.allCount > 0 ? page.allCount : current.allCount,
          mode: current.mode,
        ),
      );
    } catch (_) {
      if (!ref.mounted || revision != _revision) return;
      state = AsyncData(
        current.copyWith(loadingMore: false, error: '加载更多失败，请重试'),
      );
    }
  }
}
