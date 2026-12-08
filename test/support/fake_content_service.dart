import 'package:bilipure/core/content/bili_content_service.dart';
import 'package:bilipure/models/comment_item.dart';
import 'package:bilipure/models/search_items.dart';
import 'package:bilipure/models/video_summary.dart';

class FakeContentService implements ContentService {
  FakeContentService({
    List<VideoSummary>? feedItems,
    List<VideoSummary>? videoItems,
    List<BangumiSearchItem>? bangumiItems,
    List<LiveSearchItem>? liveItems,
    List<CommentItem>? commentItems,
    List<CommentItem>? replyItems,
    Map<String, int>? tids,
    List<VideoSummary>? relatedItems,
    List<CommentEmotePackage>? emotePackages,
    this.followerCount = 12345,
    this.failFeed = false,
  }) : feedItems = feedItems ?? [sampleFeedVideo],
       videoItems = videoItems ?? [sampleSearchVideo],
       bangumiItems = bangumiItems ?? [sampleBangumi],
       liveItems = liveItems ?? [sampleLive],
       commentItems = commentItems ?? const [],
       replyItems = replyItems ?? const [],
       tids = tids ?? const {},
       relatedItems = relatedItems ?? const [],
       emotePackages = emotePackages ?? const [];

  final List<VideoSummary> feedItems;
  final List<VideoSummary> videoItems;
  final List<BangumiSearchItem> bangumiItems;
  final List<LiveSearchItem> liveItems;
  final List<CommentItem> commentItems;
  final List<CommentItem> replyItems;
  final Map<String, int> tids;
  final List<VideoSummary> relatedItems;
  final List<CommentEmotePackage> emotePackages;
  final int? followerCount;
  final bool failFeed;

  /// Every posted comment/reply, in call order, for send-flow assertions.
  final sentComments = <({int aid, String message, int root, int parent})>[];
  final likedComments = <({int aid, int rpid, bool like})>[];
  final dislikedComments = <({int aid, int rpid, bool dislike})>[];
  final reportedComments =
      <({int aid, int rpid, int reason, String content})>[];
  int _nextRpid = 9000;

  @override
  Future<PagedItems<VideoSummary>> homeFeed({int freshIndex = 1}) async {
    if (failFeed) throw StateError('feed failed');
    return PagedItems(items: feedItems, page: freshIndex, hasMore: false);
  }

  @override
  Future<PagedItems<VideoSummary>> searchVideos(
    String keyword,
    int page,
  ) async => PagedItems(items: videoItems, page: page, hasMore: false);

  @override
  Future<PagedItems<BangumiSearchItem>> searchBangumi(
    String keyword,
    int page,
  ) async => PagedItems(items: bangumiItems, page: page, hasMore: false);

  @override
  Future<PagedItems<LiveSearchItem>> searchLive(
    String keyword,
    int page,
  ) async => PagedItems(items: liveItems, page: page, hasMore: false);

  @override
  Future<CommentFeedPage> comments({
    required int aid,
    required int mode,
    String? offset,
  }) async => CommentFeedPage(
    comments: commentItems,
    nextOffset: null,
    isEnd: true,
    allCount: commentItems.length,
  );

  @override
  Future<int?> videoTid(String bvid) async => tids[bvid];

  @override
  Future<List<VideoSummary>> relatedVideos(String bvid) async => relatedItems;

  @override
  Future<int?> fansCount(int mid) async => followerCount;

  @override
  Future<CommentRepliesPage> replies({
    required int aid,
    required int root,
    int page = 1,
  }) async => CommentRepliesPage(
    replies: replyItems,
    page: page,
    size: 10,
    count: replyItems.length,
  );

  @override
  Future<int> sendComment({
    required int aid,
    required String message,
    int root = 0,
    int parent = 0,
  }) async {
    sentComments.add((aid: aid, message: message, root: root, parent: parent));
    return _nextRpid++;
  }

  @override
  Future<void> likeComment({
    required int aid,
    required int rpid,
    required bool like,
  }) async {
    likedComments.add((aid: aid, rpid: rpid, like: like));
  }

  @override
  Future<void> dislikeComment({
    required int aid,
    required int rpid,
    required bool dislike,
  }) async {
    dislikedComments.add((aid: aid, rpid: rpid, dislike: dislike));
  }

  @override
  Future<void> reportComment({
    required int aid,
    required int rpid,
    required int reason,
    String content = '',
  }) async {
    reportedComments.add((
      aid: aid,
      rpid: rpid,
      reason: reason,
      content: content,
    ));
  }

  @override
  Future<List<CommentEmotePackage>> replyEmotePackages() async => emotePackages;
}

const sampleFeedVideo = VideoSummary(
  bvid: 'BV1GJ411x7h7',
  title: '城市夜景实录',
  coverUrl: '',
  ownerName: 'UP 主甲',
  durationText: '03:20',
  viewCount: 12345,
  danmakuCount: 678,
);

const sampleSearchVideo = VideoSummary(
  bvid: 'BV1GJ411x7h8',
  title: '搜索结果视频',
  coverUrl: '',
  ownerName: 'UP 主乙',
  durationText: '05:12',
  viewCount: 8765,
  danmakuCount: 321,
);

const sampleBangumi = BangumiSearchItem(
  seasonId: 123,
  title: '搜索番剧',
  coverUrl: '',
  subtitle: '全 12 话',
  score: 9.1,
);

const sampleLive = LiveSearchItem(
  roomId: 456,
  title: '搜索直播',
  coverUrl: '',
  ownerName: '主播丙',
  online: 4321,
  areaName: '虚拟主播',
);
