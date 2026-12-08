import 'dart:convert';

import '../constants/api_constants.dart';

import 'package:dio/dio.dart';

import '../network/api_exception.dart';
import '../network/dio_client.dart';
import '../../models/comment_item.dart';
import '../../models/dynamic_item.dart';
import 'content_text.dart';

class DynamicUpdateStatus {
  const DynamicUpdateStatus({
    required this.updateCount,
    required this.baseline,
  });

  final int updateCount;
  final String baseline;
}

class BiliDynamicService {
  BiliDynamicService(this.client);

  final BiliDioClient client;

  Future<DynamicFeedPage> feed({
    String type = 'all',
    String offset = '',
  }) async {
    final signed = await client.signer.sign({
      'type': type,
      'page': 1,
      'offset': offset,
      'features': 'itemOpusStyle',
      'web_location': '333.999',
    });
    final response = await client.dio.get<Map<String, dynamic>>(
      ApiConstants.dynamicFeed,
      queryParameters: signed,
      options: Options(
        headers: {
          'Referer': 'https://t.bilibili.com/',
          'Origin': 'https://t.bilibili.com',
          'Accept': 'application/json, text/plain, */*',
        },
      ),
    );
    final body = response.data;
    if (body == null || body['code'] is! int) {
      throw const FormatException('动态接口响应格式错误');
    }
    if (body['code'] != 0) {
      throw BiliApiException(
        body['code'] as int,
        body['message']?.toString() ?? '动态请求失败',
      );
    }
    final data = body['data'] as Map<String, dynamic>? ?? const {};
    final raw = data['items'];
    final items = <DynamicItem>[];
    if (raw is List) {
      for (final entry in raw) {
        if (entry is Map) {
          final item = DynamicItem.fromJson(Map<String, dynamic>.from(entry));
          if (item.id.isNotEmpty) items.add(item);
        }
      }
    }
    return DynamicFeedPage(
      items: items,
      offset: data['offset']?.toString() ?? '',
      hasMore: data['has_more'] == true,
      updateNum: _int(data['update_num']),
    );
  }

  Future<CommentFeedPage> comments({
    required int type,
    required String oid,
    int mode = 3,
    String? offset,
  }) async {
    if (oid.isEmpty) throw const FormatException('动态评论 OID 为空');
    final data = await client.getData(
      ApiConstants.replyMain,
      parameters: {
        'oid': oid,
        'type': type,
        'mode': mode,
        'pagination_str': jsonEncode({'offset': offset ?? ''}),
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
    final nextOffset = CommentFeedPage.extractNextOffset(cursor);
    return CommentFeedPage(
      comments: comments,
      nextOffset: nextOffset,
      isEnd: isEnd || nextOffset == null,
      allCount: cursor is Map ? asInt(cursor['all_count']) : 0,
    );
  }

  Future<CommentRepliesPage> replies({
    required int type,
    required String oid,
    required int root,
    int page = 1,
  }) async {
    final data = await client.getData(
      ApiConstants.replyReply,
      parameters: {
        'oid': oid,
        'type': type,
        'root': root,
        'pn': page,
        'ps': 20,
      },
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
    final size = pageInfo is Map ? asInt(pageInfo['size'], fallback: 20) : 20;
    return CommentRepliesPage(
      replies: replies,
      page: page,
      size: size,
      count: count,
    );
  }

  Future<CommentItem> addComment({
    required int type,
    required String oid,
    required String message,
    int root = 0,
    int parent = 0,
  }) async {
    final csrf = await _csrf();
    final body = await client.postForm(
      ApiConstants.replyAdd,
      parameters: {
        'oid': oid,
        'type': type,
        'message': message,
        if (root > 0) 'root': root,
        if (parent > 0) 'parent': parent,
        'csrf': csrf,
      },
    );
    final data = body['data'];
    final reply = data is Map ? data['reply'] : null;
    if (reply is! Map) {
      throw const FormatException('评论已提交，但响应缺少内容');
    }
    return CommentItem.fromJson(Map<String, dynamic>.from(reply));
  }

  Future<void> likeComment({
    required int type,
    required String oid,
    required int rpid,
    required bool like,
  }) async {
    final csrf = await _csrf();
    await client.postForm(
      ApiConstants.replyAction,
      parameters: {
        'oid': oid,
        'type': type,
        'rpid': rpid,
        'action': like ? 1 : 0,
        'csrf': csrf,
      },
    );
  }

  Future<void> dislikeComment({
    required int type,
    required String oid,
    required int rpid,
    required bool dislike,
  }) async {
    final csrf = await _csrf();
    await client.postForm(
      ApiConstants.replyHate,
      parameters: {
        'oid': oid,
        'type': type,
        'rpid': rpid,
        'action': dislike ? 1 : 0,
        'csrf': csrf,
      },
    );
  }

  Future<void> reportComment({
    required int type,
    required String oid,
    required int rpid,
    required int reason,
    String content = '',
  }) async {
    final csrf = await _csrf();
    final trimmed = content.trim();
    await client.postForm(
      ApiConstants.replyReport,
      parameters: {
        'oid': oid,
        'type': type,
        'rpid': rpid,
        'reason': reason,
        if (trimmed.isNotEmpty) 'content': trimmed,
        'csrf': csrf,
      },
    );
  }

  Future<List<CommentEmotePackage>> replyEmotePackages() async {
    final data = await client.getData(
      ApiConstants.emotePanel,
      parameters: {'business': 'reply'},
    );
    return CommentEmotePackage.listFromPanelData(data);
  }

  Future<void> likeDynamic({required String dynId, required bool like}) async {
    final csrf = await _csrf();
    final response = await client.dio.post<Map<String, dynamic>>(
      ApiConstants.dynamicLike,
      queryParameters: {'csrf': csrf},
      data: {
        'dyn_id_str': dynId,
        'up': like ? 1 : 2,
        'spmid': '333.1369.0.0',
        'from_spmid': '333.999.0.0',
      },
      options: Options(contentType: Headers.jsonContentType),
    );
    final body = response.data;
    if (body == null || body['code'] is! int) {
      throw const FormatException('动态点赞响应格式错误');
    }
    if (body['code'] != 0) {
      throw BiliApiException(
        body['code'] as int,
        body['message']?.toString() ?? '动态点赞失败',
      );
    }
  }

  Future<String> _csrf() async {
    final value = await client.cookies.read('bili_jct');
    if (value == null || value.isEmpty) {
      throw StateError('请先登录后再操作动态');
    }
    return value;
  }

  /// Queries the web update endpoint with the last seen baseline. The first
  /// call (empty baseline) only seeds the baseline and reports zero updates.
  Future<DynamicUpdateStatus> updateStatus({required String baseline}) async {
    final signed = await client.signer.sign({
      'type': 'all',
      if (baseline.isNotEmpty) 'update_baseline': baseline,
      'web_location': '333.999',
    });
    final response = await client.dio.get<Map<String, dynamic>>(
      ApiConstants.dynamicUpdate,
      queryParameters: signed,
      options: Options(
        headers: {
          'Referer': 'https://t.bilibili.com/',
          'Origin': 'https://t.bilibili.com',
          'Accept': 'application/json, text/plain, */*',
        },
      ),
    );
    final body = response.data;
    if (body == null || body['code'] is! int) {
      throw const FormatException('动态更新接口响应格式错误');
    }
    if (body['code'] != 0) {
      throw BiliApiException(
        body['code'] as int,
        body['message']?.toString() ?? '动态更新检查失败',
      );
    }
    final data = body['data'];
    if (data is! Map) {
      return const DynamicUpdateStatus(updateCount: 0, baseline: '');
    }
    return DynamicUpdateStatus(
      updateCount: _int(data['update_num']),
      baseline: data['update_baseline']?.toString() ?? '',
    );
  }

  /// Returns the account-wide unread dynamic count used by the web badge.
  Future<int> unreadCount(int mid) async {
    if (mid <= 0) return 0;
    final response = await client.dio.get<Map<String, dynamic>>(
      ApiConstants.dynamicUnread,
      queryParameters: {'uid': mid, 'type': 268435455, 'rsp_type': 1},
      options: Options(
        headers: {
          'Referer': 'https://t.bilibili.com/',
          'Origin': 'https://t.bilibili.com',
          'Accept': 'application/json, text/plain, */*',
        },
      ),
    );
    final body = response.data;
    if (body == null || body['code'] is! int) {
      throw const FormatException('动态未读接口响应格式错误');
    }
    if (body['code'] != 0) {
      throw BiliApiException(
        body['code'] as int,
        body['message']?.toString() ?? '动态未读请求失败',
      );
    }
    final data = body['data'];
    if (data is! Map) return 0;
    final newNum = _int(data['new_num']);
    final updateNum = _int(data['update_num']);
    return newNum > updateNum ? newNum : updateNum;
  }

  static int _int(Object? value, [int fallback = 0]) => switch (value) {
    int v => v,
    num v => v.toInt(),
    String v => int.tryParse(v) ?? fallback,
    _ => fallback,
  };
}
