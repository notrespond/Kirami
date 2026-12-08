import 'dart:convert';

import '../../models/comment_item.dart';
import '../../models/search_items.dart';
import '../../models/video_summary.dart';
import '../constants/api_constants.dart';
import '../network/dio_client.dart';
import 'content_text.dart';

abstract interface class ContentService {
  Future<PagedItems<VideoSummary>> homeFeed({int freshIndex = 1});

  Future<PagedItems<VideoSummary>> searchVideos(String keyword, int page);

  Future<PagedItems<BangumiSearchItem>> searchBangumi(String keyword, int page);

  Future<PagedItems<LiveSearchItem>> searchLive(String keyword, int page);

  Future<CommentFeedPage> comments({
    required int aid,
    required int mode,
    String? offset,
  });

  Future<int?> videoTid(String bvid);

  Future<List<VideoSummary>> relatedVideos(String bvid);

  Future<int?> fansCount(int mid);

  Future<CommentRepliesPage> replies({
    required int aid,
    required int root,
    int page = 1,
  });

  /// Posts a video comment or reply and returns the new `rpid`.
  Future<int> sendComment({
    required int aid,
    required String message,
    int root = 0,
    int parent = 0,
  });

  Future<void> likeComment({
    required int aid,
    required int rpid,
    required bool like,
  });

  Future<void> dislikeComment({
    required int aid,
    required int rpid,
    required bool dislike,
  });

  Future<void> reportComment({
    required int aid,
    required int rpid,
    required int reason,
    String content = '',
  });

  Future<List<CommentEmotePackage>> replyEmotePackages();
}

class BiliContentService implements ContentService {
  BiliContentService(this.client);

  final BiliDioClient client;
  final Map<String, int?> _tidCache = {};

  @override
  Future<PagedItems<VideoSummary>> homeFeed({int freshIndex = 1}) async {
    final data = await client.getData(
      ApiConstants.recommendedFeed,
      parameters: {
        'ps': 20,
        'fresh_idx': freshIndex,
        'fresh_type': 4,
        'feed_version': 'V8',
      },
      wbi: true,
    );
    final raw = data['item'];
    final items = <VideoSummary>[];
    if (raw is List) {
      for (final entry in raw) {
        if (entry is Map<String, dynamic>) {
          final item = VideoSummary.fromFeed(entry);
          if (item.isPlayable) items.add(item);
        }
      }
    }
    return PagedItems(
      items: items,
      page: freshIndex,
      hasMore: items.isNotEmpty,
    );
  }

  @override
  Future<PagedItems<VideoSummary>> searchVideos(
    String keyword,
    int page,
  ) async {
    final data = await client.getData(
      ApiConstants.searchAll,
      parameters: {'keyword': keyword, 'page': page},
      wbi: true,
    );
    final groups = data['result'];
    var hasRawGroup = false;
    final items = <VideoSummary>[];
    if (groups is List) {
      for (final group in groups) {
        if (group is! Map || group['result_type'] != 'video') continue;
        final raw = group['data'];
        if (raw is! List) continue;
        if (raw.isNotEmpty) hasRawGroup = true;
        for (final entry in raw) {
          if (entry is Map<String, dynamic>) {
            final item = VideoSummary.fromSearch(entry);
            if (item.isPlayable) items.add(item);
          }
        }
      }
    }
    final totalPages = asInt(data['numPages'], fallback: page);
    return PagedItems(
      items: items,
      page: page,
      hasMore: hasRawGroup && page < totalPages,
    );
  }

  @override
  Future<PagedItems<BangumiSearchItem>> searchBangumi(
    String keyword,
    int page,
  ) async {
    final data = await client.getData(
      ApiConstants.searchType,
      parameters: {
        'search_type': 'media_bangumi',
        'keyword': keyword,
        'page': page,
      },
      wbi: true,
    );
    final raw = data['result'];
    final items = <BangumiSearchItem>[];
    if (raw is List) {
      for (final entry in raw) {
        if (entry is Map<String, dynamic>) {
          final item = BangumiSearchItem.fromJson(entry);
          if (item.seasonId > 0) items.add(item);
        }
      }
    }
    final totalPages = asInt(data['numPages'], fallback: page);
    return PagedItems(
      items: items,
      page: page,
      hasMore: items.isNotEmpty && page < totalPages,
    );
  }

  @override
  Future<PagedItems<LiveSearchItem>> searchLive(
    String keyword,
    int page,
  ) async {
    final data = await client.getData(
      ApiConstants.searchType,
      parameters: {'search_type': 'live', 'keyword': keyword, 'page': page},
      wbi: true,
    );
    final result = data['result'];
    final raw = result is Map ? result['live_room'] : null;
    final items = <LiveSearchItem>[];
    if (raw is List) {
      for (final entry in raw) {
        if (entry is Map<String, dynamic>) {
          final item = LiveSearchItem.fromJson(entry);
          if (item.roomId > 0) items.add(item);
        }
      }
    }
    final totalPages = asInt(data['numPages'], fallback: page);
    return PagedItems(
      items: items,
      page: page,
      hasMore: items.isNotEmpty && page < totalPages,
    );
  }

  @override
  Future<CommentFeedPage> comments({
    required int aid,
    required int mode,
    String? offset,
  }) async {
    final pagination = jsonEncode({'offset': offset ?? ''});
    final data = await client.getData(
      ApiConstants.replyMain,
      parameters: {
        'oid': aid,
        'type': 1,
        'mode': mode,
        'pagination_str': pagination,
        'plat': 1,
        'seek_rpid': '',
        'web_location': '1315875',
      },
      wbi: true,
    );
    final comments = <CommentItem>[];
    final seen = <int>{};
    void addAll(Object? raw) {
      if (raw is! List) return;
      for (final entry in raw) {
        if (entry is Map<String, dynamic>) {
          final item = CommentItem.fromJson(entry);
          if (item.rpid != 0 && seen.add(item.rpid)) comments.add(item);
        }
      }
    }

    addAll(data['top_replies']);
    addAll(data['replies']);
    final cursor = data['cursor'];
    final isEnd = cursor is Map ? cursor['is_end'] == true : true;
    final allCount = cursor is Map ? asInt(cursor['all_count']) : 0;
    final nextOffset = CommentFeedPage.extractNextOffset(cursor);
    return CommentFeedPage(
      comments: comments,
      nextOffset: nextOffset,
      isEnd: isEnd || nextOffset == null,
      allCount: allCount,
    );
  }

  @override
  Future<int> sendComment({
    required int aid,
    required String message,
    int root = 0,
    int parent = 0,
  }) async {
    final text = message.trim();
    if (aid <= 0) throw StateError('缺少视频 aid');
    if (text.isEmpty) throw StateError('评论内容不能为空');
    if (text.runes.length > 1000) {
      throw StateError('评论内容不能超过 1000 字');
    }
    final csrf = await client.cookies.read('bili_jct') ?? '';
    if (csrf.isEmpty) throw StateError('请先登录后再发表评论');
    final body = await client.postForm(
      ApiConstants.replyAdd,
      parameters: {
        'oid': aid,
        'type': 1,
        'message': text,
        if (root > 0) 'root': root,
        if (parent > 0) 'parent': parent,
        'csrf': csrf,
      },
    );
    final data = body['data'];
    final rpid = data is Map ? asInt(data['rpid']) : 0;
    if (rpid <= 0) {
      throw const FormatException('评论提交成功但接口没有返回 rpid');
    }
    return rpid;
  }

  @override
  Future<int?> videoTid(String bvid) async {
    if (_tidCache.containsKey(bvid)) return _tidCache[bvid];
    final data = await client.getData(
      ApiConstants.videoView,
      parameters: {'bvid': bvid},
    );
    final tid = asInt(data['tid']);
    final value = tid > 0 ? tid : null;
    _tidCache[bvid] = value;
    return value;
  }

  @override
  Future<List<VideoSummary>> relatedVideos(String bvid) async {
    final data = await client.getDataValue(
      ApiConstants.relatedVideos,
      parameters: {'bvid': bvid},
    );
    final items = <VideoSummary>[];
    final seen = <String>{};
    if (data is List) {
      for (final entry in data) {
        if (entry is! Map<String, dynamic>) continue;
        final item = VideoSummary.fromFeed(entry);
        if (!item.isPlayable || item.bvid == bvid) continue;
        if (seen.add(item.bvid)) items.add(item);
      }
    }
    return items;
  }

  @override
  Future<int?> fansCount(int mid) async {
    if (mid <= 0) return null;
    final data = await client.getData(
      ApiConstants.relationStat,
      parameters: {'vmid': mid},
    );
    final follower = asInt(data['follower']);
    return follower > 0 ? follower : null;
  }

  @override
  Future<CommentRepliesPage> replies({
    required int aid,
    required int root,
    int page = 1,
  }) async {
    final data = await client.getData(
      ApiConstants.replyReply,
      parameters: {'oid': aid, 'type': 1, 'root': root, 'ps': 20, 'pn': page},
    );
    final raw = data['replies'];
    final replies = <CommentItem>[];
    if (raw is List) {
      for (final entry in raw) {
        if (entry is Map<String, dynamic>) {
          replies.add(CommentItem.fromJson(entry));
        }
      }
    }
    final pageInfo = data['page'];
    final count = pageInfo is Map ? asInt(pageInfo['count']) : replies.length;
    final size = pageInfo is Map ? asInt(pageInfo['size'], fallback: 10) : 10;
    return CommentRepliesPage(
      replies: replies,
      page: page,
      size: size,
      count: count,
    );
  }

  @override
  Future<void> likeComment({
    required int aid,
    required int rpid,
    required bool like,
  }) async {
    if (aid <= 0 || rpid <= 0) throw StateError('缺少评论参数');
    final csrf = await client.cookies.read('bili_jct') ?? '';
    if (csrf.isEmpty) throw StateError('请先登录后再点赞');
    await client.postForm(
      ApiConstants.replyAction,
      parameters: {
        'oid': aid,
        'type': 1,
        'rpid': rpid,
        'action': like ? 1 : 0,
        'csrf': csrf,
      },
    );
  }

  @override
  Future<void> dislikeComment({
    required int aid,
    required int rpid,
    required bool dislike,
  }) async {
    if (aid <= 0 || rpid <= 0) throw StateError('缺少评论参数');
    final csrf = await client.cookies.read('bili_jct') ?? '';
    if (csrf.isEmpty) throw StateError('请先登录后再操作');
    await client.postForm(
      ApiConstants.replyHate,
      parameters: {
        'oid': aid,
        'type': 1,
        'rpid': rpid,
        'action': dislike ? 1 : 0,
        'csrf': csrf,
      },
    );
  }

  @override
  Future<void> reportComment({
    required int aid,
    required int rpid,
    required int reason,
    String content = '',
  }) async {
    if (aid <= 0 || rpid <= 0) throw StateError('缺少评论参数');
    final csrf = await client.cookies.read('bili_jct') ?? '';
    if (csrf.isEmpty) throw StateError('请先登录后再举报');
    final trimmed = content.trim();
    await client.postForm(
      ApiConstants.replyReport,
      parameters: {
        'oid': aid,
        'type': 1,
        'rpid': rpid,
        'reason': reason,
        if (trimmed.isNotEmpty) 'content': trimmed,
        'csrf': csrf,
      },
    );
  }

  @override
  Future<List<CommentEmotePackage>> replyEmotePackages() async {
    final data = await client.getData(
      ApiConstants.emotePanel,
      parameters: {'business': 'reply'},
    );
    return CommentEmotePackage.listFromPanelData(data);
  }
}
