import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';

import '../../models/message_models.dart';
import '../../models/profile_info.dart';
import '../constants/api_constants.dart';
import '../network/dio_client.dart';

/// Bilibili message center & private whisper service.
///
/// Reuses [BiliDioClient] cookies, CSRF (`bili_jct`) and WBI signing without
/// storing credentials separately.
class MessageService {
  MessageService(this.client, {Random? random})
    : _random = random ?? Random.secure();

  final BiliDioClient client;
  final Random _random;

  final _peerCache = <int, WhisperPeerProfile>{};
  final _videoCoverCache = <String, String>{};
  static int _fallbackMsgKeySeq = 0;

  static const _vcHeaders = {
    'Origin': 'https://message.bilibili.com',
    'Referer': 'https://message.bilibili.com/',
  };

  Future<String> _requireCsrf() async {
    final csrf = await client.cookies.read('bili_jct');
    if (csrf == null || csrf.isEmpty) {
      throw StateError('请先登录哔哩哔哩账号');
    }
    return csrf;
  }

  Future<int> _requireSelfMid([int? overrideMid]) async {
    if (overrideMid != null && overrideMid > 0) return overrideMid;
    final raw = await client.cookies.read('DedeUserID');
    final mid = int.tryParse(raw ?? '') ?? 0;
    if (mid <= 0) {
      throw StateError('缺少当前账号 UID，请重新登录');
    }
    return mid;
  }

  /// Fetches total unread counts across interactive feeds, system notifications
  /// and private whisper chats.
  Future<MessageUnreadSummary> fetchUnread({CancelToken? cancelToken}) async {
    final feedFuture = client.getData(
      ApiConstants.msgUnread,
      headers: _vcHeaders,
      cancelToken: cancelToken,
    );
    final whisperFuture = client
        .getData(
          ApiConstants.whisperUnread,
          parameters: const {
            'unread_type': 0,
            'show_unfollow_list': 1,
            'show_dustbin': 0,
            'build': 0,
            'mobi_app': 'web',
          },
          headers: _vcHeaders,
          cancelToken: cancelToken,
        )
        .then<Map<String, dynamic>?>((v) => v, onError: (_) => null);

    final results = await Future.wait<Object?>([feedFuture, whisperFuture]);
    final feed = results[0]! as Map<String, dynamic>;
    final whisperData = results[1] as Map<String, dynamic>?;

    final unfollow = whisperData == null
        ? 0
        : _asInt(whisperData['unfollow_unread']);
    final follow = whisperData == null ? 0 : _asInt(whisperData['follow_unread']);
    final biz = whisperData == null
        ? 0
        : _asInt(whisperData['biz_msg_unfollow_unread']) +
            _asInt(whisperData['biz_msg_follow_unread']);
    // Bilibili's official DM inbox only counts direct follow/unfollow DMs;
    // biz_msg_* counters include legacy/hidden promo pushes absent from get_sessions.
    final whisper = unfollow + follow;

    return MessageUnreadSummary(
      reply: _asInt(feed['reply']),
      at: _asInt(feed['at']),
      like: _asInt(feed['like']),
      sysMsg: _asInt(feed['sys_msg']),
      whisper: whisper,
      followWhisper: follow,
      unfollowWhisper: unfollow,
      bizWhisper: biz,
    );
  }

  Future<PagedMessageResult<ReplyMessageItem>> fetchReplies({
    int? cursorId,
    int? cursorTime,
    CancelToken? cancelToken,
  }) async {
    final params = <String, Object?>{'build': 0, 'mobi_app': 'web'};
    if (cursorId != null && cursorId > 0) params['id'] = cursorId;
    if (cursorTime != null && cursorTime > 0) params['reply_time'] = cursorTime;

    final data = await client.getData(
      ApiConstants.msgReply,
      parameters: params,
      headers: _vcHeaders,
      cancelToken: cancelToken,
    );
    final lastViewAt = _asInt(data['last_view_at']);
    final cursor = _parseCursor(data['cursor']);
    final rawItems = _asMapList(data['items']);
    return PagedMessageResult(
      items: [
        for (final item in rawItems)
          ReplyMessageItem.fromJson(item, unreadThresholdTime: lastViewAt),
      ],
      cursor: cursor,
    );
  }

  Future<PagedMessageResult<AtMessageItem>> fetchAts({
    int? cursorId,
    int? cursorTime,
    CancelToken? cancelToken,
  }) async {
    final params = <String, Object?>{'build': 0, 'mobi_app': 'web'};
    if (cursorId != null && cursorId > 0) params['id'] = cursorId;
    if (cursorTime != null && cursorTime > 0) params['at_time'] = cursorTime;

    final data = await client.getData(
      ApiConstants.msgAt,
      parameters: params,
      headers: _vcHeaders,
      cancelToken: cancelToken,
    );
    final lastViewAt = _asInt(data['last_view_at']);
    final cursor = _parseCursor(data['cursor']);
    final rawItems = _asMapList(data['items']);
    return PagedMessageResult(
      items: [
        for (final item in rawItems)
          AtMessageItem.fromJson(item, unreadThresholdTime: lastViewAt),
      ],
      cursor: cursor,
    );
  }

  Future<PagedMessageResult<LikeMessageItem>> fetchLikes({
    int? cursorId,
    int? cursorTime,
    CancelToken? cancelToken,
  }) async {
    final params = <String, Object?>{'build': 0, 'mobi_app': 'web'};
    if (cursorId != null && cursorId > 0) params['id'] = cursorId;
    if (cursorTime != null && cursorTime > 0) params['like_time'] = cursorTime;

    final data = await client.getData(
      ApiConstants.msgLike,
      parameters: params,
      headers: _vcHeaders,
      cancelToken: cancelToken,
    );

    final items = <LikeMessageItem>[];
    final seenIds = <int>{};
    MessageCursor cursor;

    final latest = data['latest'];
    if (latest is Map && (cursorId == null || cursorId == 0)) {
      for (final item in _asMapList(latest['items'])) {
        final parsed = LikeMessageItem.fromJson(item, forceUnread: true);
        if (parsed.id == 0 || seenIds.add(parsed.id)) {
          items.add(parsed);
        }
      }
    }

    final total = data['total'];
    if (total is Map) {
      cursor = _parseCursor(total['cursor']);
      for (final item in _asMapList(total['items'])) {
        final parsed = LikeMessageItem.fromJson(item);
        if (parsed.id == 0 || seenIds.add(parsed.id)) {
          items.add(parsed);
        }
      }
    } else {
      cursor = _parseCursor(data['cursor']);
      for (final item in _asMapList(data['items'])) {
        final parsed = LikeMessageItem.fromJson(item);
        if (parsed.id == 0 || seenIds.add(parsed.id)) {
          items.add(parsed);
        }
      }
    }

    return PagedMessageResult(items: items, cursor: cursor);
  }

  Future<PagedMessageResult<SystemNotifyItem>> fetchSystemNotifies({
    int? cursor,
    CancelToken? cancelToken,
  }) async {
    final csrf = await _requireCsrf();
    final params = <String, Object?>{
      'csrf': csrf,
      'data_type': 1,
      'build': 0,
      'mobi_app': 'web',
      'page_size': 20,
    };
    if (cursor != null && cursor > 0) params['cursor'] = cursor;

    final value = await client.getDataValue(
      ApiConstants.msgSysNotify,
      parameters: params,
      headers: _vcHeaders,
      cancelToken: cancelToken,
    );

    final List<Map<String, dynamic>> rawList;
    if (value is List) {
      rawList = _asMapList(value);
    } else if (value is Map) {
      rawList = _asMapList(
        value['system_notify_list'] ?? value['items'] ?? value['list'],
      );
    } else {
      rawList = const [];
    }

    final items = [for (final row in rawList) SystemNotifyItem.fromJson(row)];
    final lastCursor = items.isNotEmpty ? items.last.cursor : 0;
    return PagedMessageResult(
      items: items,
      cursor: MessageCursor(
        id: lastCursor,
        isEnd: items.length < 20 || lastCursor <= 0,
      ),
    );
  }

  Future<({List<WhisperSession> sessions, bool hasMore, int? nextEndTs})>
  fetchWhisperSessions({
    int? endTs,
    int expectedUnread = 0,
    CancelToken? cancelToken,
  }) async {
    Future<Map<String, dynamic>?> fetchTyped(
      int sessionType, {
      int size = 40,
      int? pageEndTs,
      bool bestEffort = false,
    }) {
      final params = <String, Object?>{
        'session_type': sessionType,
        'group_fold': 0,
        'unfollow_fold': 0,
        'sort_rule': 2,
        'size': size,
        'build': 0,
        'mobi_app': 'web',
      };
      if (pageEndTs != null && pageEndTs > 0) {
        params['end_ts'] = pageEndTs;
      }
      final future = client.getData(
        ApiConstants.whisperSessions,
        parameters: params,
        headers: _vcHeaders,
        cancelToken: cancelToken,
      );
      if (!bestEffort) return future;
      return future.then<Map<String, dynamic>?>((v) => v, onError: (_) => null);
    }

    final Map<String, dynamic> primaryData;
    final List<Map<String, dynamic>> extraPayloads = [];
    if (endTs == null || endTs <= 0) {
      // Query all sessions (4) plus explicit unfollowed (2), group (3), and
      // official/biz notification feeds (7) so unread counts never hide off-page.
      final results = await Future.wait<Map<String, dynamic>?>([
        fetchTyped(4, size: 40),
        fetchTyped(2, size: 30, bestEffort: true),
        fetchTyped(3, size: 20, bestEffort: true),
        fetchTyped(7, size: 30, bestEffort: true),
      ]);
      primaryData = results[0] ?? const {};
      for (final extra in results.skip(1)) {
        if (extra != null) extraPayloads.add(extra);
      }
    } else {
      primaryData = (await fetchTyped(4, size: 40, pageEndTs: endTs)) ?? const {};
    }

    final byTalker = <int, WhisperSession>{};
    void absorb(List<Map<String, dynamic>> rows) {
      for (final row in rows) {
        final s = WhisperSession.fromJson(row);
        if (s.talkerId <= 0) continue;
        final existing = byTalker[s.talkerId];
        if (existing == null ||
            s.unreadCount > existing.unreadCount ||
            s.sessionTimestamp.isAfter(existing.sessionTimestamp)) {
          byTalker[s.talkerId] = s;
        }
      }
    }

    final primaryRaw = _asMapList(primaryData['session_list']);
    absorb(primaryRaw);
    for (final extra in extraPayloads) {
      absorb(_asMapList(extra['session_list']));
    }

    var hasMore =
        _asInt(primaryData['has_more']) == 1 || primaryData['has_more'] == true;
    int? nextEndTs;
    if (primaryRaw.isNotEmpty) {
      final rawTs = _asInt(primaryRaw.last['session_ts']);
      if (rawTs > 0) nextEndTs = rawTs;
    }

    // If the server still reports unread messages not yet visible on page 1,
    // scan up to 2 older pages automatically so historical unread chats surface.
    if ((endTs == null || endTs <= 0) && expectedUnread > 0) {
      for (var extraPage = 0; extraPage < 2; extraPage++) {
        final foundUnread = byTalker.values.fold<int>(
          0,
          (sum, s) => sum + s.unreadCount,
        );
        if (foundUnread >= expectedUnread || !hasMore || nextEndTs == null) {
          break;
        }
        final older = await fetchTyped(
          4,
          size: 40,
          pageEndTs: nextEndTs,
          bestEffort: true,
        );
        if (older == null) break;
        final olderRows = _asMapList(older['session_list']);
        if (olderRows.isEmpty) break;
        absorb(olderRows);
        hasMore = _asInt(older['has_more']) == 1 || older['has_more'] == true;
        final olderTs = _asInt(olderRows.last['session_ts']);
        if (olderTs <= 0 || olderTs == nextEndTs) break;
        nextEndTs = olderTs;
      }
    }

    final sessions = byTalker.values.toList();
    final missingUids = <int>[];
    for (final session in sessions) {
      if (session.talkerId <= 0) continue;
      if (_peerCache.containsKey(session.talkerId)) continue;
      if (session.accountName.isEmpty || session.accountAvatar.isEmpty) {
        missingUids.add(session.talkerId);
      }
    }

    if (missingUids.isNotEmpty) {
      await _hydratePeerCache(missingUids, cancelToken: cancelToken);
    }

    final hydrated = [
      for (final session in sessions)
        if (_peerCache[session.talkerId] case final profile?)
          session.copyWith(peer: profile)
        else
          session,
    ];
    // Keep pinned and unread sessions immediately visible at the top.
    hydrated.sort((a, b) {
      if (a.isTop != b.isTop) return a.isTop ? -1 : 1;
      final aUnread = a.unreadCount > 0;
      final bUnread = b.unreadCount > 0;
      if (aUnread != bUnread) return aUnread ? -1 : 1;
      return b.sessionTimestamp.compareTo(a.sessionTimestamp);
    });

    return (sessions: hydrated, hasMore: hasMore, nextEndTs: nextEndTs);
  }

  /// Resolves and caches a video cover URL for shared-video whisper cards
  /// whose IM payload did not include a thumbnail field.
  Future<String?> fetchVideoCover(String bvid) async {
    final cached = _videoCoverCache[bvid];
    if (cached != null) return cached.isEmpty ? null : cached;
    try {
      final data = await client.getData(
        ApiConstants.videoView,
        parameters: {'bvid': bvid},
      );
      final pic = data['pic']?.toString().trim() ?? '';
      _videoCoverCache[bvid] = pic;
      return pic.isEmpty ? null : pic;
    } catch (_) {
      return null;
    }
  }

  Future<void> _hydratePeerCache(
    List<int> uids, {
    CancelToken? cancelToken,
  }) async {
    final unique = uids.toSet().toList();
    for (var i = 0; i < unique.length; i += 20) {
      final batch = unique.sublist(i, min(i + 20, unique.length));
      try {
        final value = await client.getDataValue(
          ApiConstants.whisperUserCards,
          parameters: {'uids': batch.join(',')},
          headers: _vcHeaders,
          cancelToken: cancelToken,
        );
        for (final entry in _asMapList(value)) {
          final profile = WhisperPeerProfile.fromJson(entry);
          if (profile.mid > 0) {
            _peerCache[profile.mid] = profile;
          }
        }
      } catch (_) {
        // Best-effort profile hydration; fall back gracefully to UID display.
      }
    }
  }

  /// Resolves profile card details for a single UID before starting a DM.
  Future<WhisperPeerProfile?> fetchWhisperPeer(
    int uid, {
    CancelToken? cancelToken,
  }) async {
    if (uid <= 0) return null;
    final cached = _peerCache[uid];
    if (cached != null) return cached;

    try {
      final value = await client.getDataValue(
        ApiConstants.whisperUserCards,
        parameters: {'uids': '$uid'},
        headers: _vcHeaders,
        cancelToken: cancelToken,
      );
      for (final entry in _asMapList(value)) {
        final profile = WhisperPeerProfile.fromJson(entry);
        if (profile.mid > 0) {
          _peerCache[profile.mid] = profile;
        }
      }
      final hit = _peerCache[uid];
      if (hit != null) return hit;
    } on DioException catch (err) {
      if (CancelToken.isCancel(err)) rethrow;
    } catch (_) {}

    try {
      final data = await client.getData(
        ApiConstants.profileCard,
        parameters: {'mid': uid},
        cancelToken: cancelToken,
      );
      final rawCard = data['card'];
      if (rawCard is Map) {
        final profile = WhisperPeerProfile.fromJson(
          Map<String, dynamic>.from(rawCard),
        );
        if (profile.mid > 0) {
          _peerCache[profile.mid] = profile;
          return profile;
        }
      }
    } on DioException catch (err) {
      if (CancelToken.isCancel(err)) rethrow;
    } catch (_) {}

    return null;
  }

  /// Searches sitewide Bilibili users for initiating new whisper chats.
  Future<List<ProfileUserSearchItem>> searchUsers(
    String keyword, {
    int limit = 8,
    CancelToken? cancelToken,
  }) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) return const [];
    final data = await client.getData(
      ApiConstants.searchType,
      parameters: {
        'search_type': 'bili_user',
        'keyword': trimmed,
        'page': 1,
      },
      wbi: true,
      cancelToken: cancelToken,
    );
    final raw = data['result'];
    if (raw is! List) return const [];
    final users = <ProfileUserSearchItem>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      final item = ProfileUserSearchItem.fromJson(
        Map<String, dynamic>.from(entry),
      );
      if (item.mid > 0) {
        users.add(item);
        if (users.length >= limit) break;
      }
    }
    return users;
  }

  Future<({List<WhisperMessage> messages, bool hasMore, int minSeqno})>
  fetchSessionMessages({
    required int talkerId,
    int sessionType = 1,
    int? endSeqno,
    int size = 30,
    CancelToken? cancelToken,
  }) async {
    final params = <String, Object?>{
      'talker_id': talkerId,
      'session_type': sessionType,
      'size': size,
      'sender_device_id': 1,
      'build': 0,
      'mobi_app': 'web',
    };
    if (endSeqno != null && endSeqno > 0) {
      params['end_seqno'] = endSeqno;
    }

    final data = await client.getData(
      ApiConstants.whisperFetchMsgs,
      parameters: params,
      headers: _vcHeaders,
      cancelToken: cancelToken,
    );
    final messages = [
      for (final row in _asMapList(data['messages']))
        WhisperMessage.fromJson(row),
    ];
    // Fetch returns newest-first; sort ascending with the shared chat order.
    messages.sort(compareWhisperMessages);
    final hasMore = _asInt(data['has_more']) == 1 || data['has_more'] == true;
    final minSeqno = _asInt(
      data['min_seqno'],
      fallback: messages.isNotEmpty ? messages.first.msgSeqno : 0,
    );
    return (messages: messages, hasMore: hasMore, minSeqno: minSeqno);
  }

  Future<void> ackWhisperSession({
    required int talkerId,
    required int ackSeqno,
    int sessionType = 1,
    CancelToken? cancelToken,
  }) async {
    if (ackSeqno <= 0) return;
    final csrf = await _requireCsrf();
    await client.postForm(
      ApiConstants.whisperUpdateAck,
      parameters: {
        'talker_id': talkerId,
        'session_type': sessionType,
        'ack_seqno': ackSeqno,
        'build': 0,
        'mobi_app': 'web',
        'csrf_token': csrf,
        'csrf': csrf,
      },
      headers: _vcHeaders,
      cancelToken: cancelToken,
    );
  }

  Future<void> removeWhisperSession({
    required int talkerId,
    int sessionType = 1,
    CancelToken? cancelToken,
  }) async {
    if (talkerId <= 0) {
      throw ArgumentError('缺少会话对象 UID');
    }
    final csrf = await _requireCsrf();
    await client.postForm(
      ApiConstants.whisperRemoveSession,
      parameters: {
        'talker_id': talkerId,
        'session_type': sessionType,
        'build': 0,
        'mobi_app': 'web',
        'csrf_token': csrf,
        'csrf': csrf,
      },
      headers: _vcHeaders,
      cancelToken: cancelToken,
    );
  }

  Future<void> recallWhisperMessage({
    required int talkerId,
    required int targetMsgKey,
    int? senderUid,
    int sessionType = 1,
    CancelToken? cancelToken,
  }) async {
    if (targetMsgKey <= 0) {
      throw ArgumentError('缺少目标消息标识');
    }
    final csrf = await _requireCsrf();
    final selfMid = await _requireSelfMid(senderUid);
    final timestamp = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final devId = _generateUuidV4();

    await client.postForm(
      ApiConstants.whisperSendMsg,
      parameters: {
        'msg[sender_uid]': selfMid,
        'msg[receiver_id]': talkerId,
        'msg[receiver_type]': sessionType,
        'msg[msg_type]': 5,
        'msg[msg_status]': 0,
        'msg[content]': '$targetMsgKey',
        'msg[timestamp]': timestamp,
        'msg[new_face_version]': 0,
        'msg[dev_id]': devId,
        'from_firework': 0,
        'build': 0,
        'mobi_app': 'web',
        'csrf_token': csrf,
        'csrf': csrf,
      },
      wbi: true,
      headers: _vcHeaders,
      cancelToken: cancelToken,
    );
  }

  Future<WhisperMessage> sendWhisperText({
    required int talkerId,
    required String text,
    int? senderUid,
    int sessionType = 1,
    CancelToken? cancelToken,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('消息内容不能为空');
    }
    final csrf = await _requireCsrf();
    final selfMid = await _requireSelfMid(senderUid);
    final timestamp = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final devId = _generateUuidV4();

    final body = await client.postForm(
      ApiConstants.whisperSendMsg,
      parameters: {
        'msg[sender_uid]': selfMid,
        'msg[receiver_id]': talkerId,
        'msg[receiver_type]': sessionType,
        'msg[msg_type]': 1,
        'msg[msg_status]': 0,
        'msg[content]': jsonEncode({'content': trimmed}),
        'msg[timestamp]': timestamp,
        'msg[new_face_version]': 0,
        'msg[dev_id]': devId,
        'from_firework': 0,
        'build': 0,
        'mobi_app': 'web',
        'csrf_token': csrf,
        'csrf': csrf,
      },
      wbi: true,
      headers: _vcHeaders,
      cancelToken: cancelToken,
    );

    final data = body['data'];
    final dataMap = data is Map ? Map<String, dynamic>.from(data) : const {};
    final msgKey = _asInt(dataMap['msg_key']);
    final msgSeqno = _asInt(dataMap['msg_seqno']);
    final fallbackKey = -(timestamp * 1000 + (++_fallbackMsgKeySeq % 1000));
    return WhisperMessage(
      msgKey: msgKey > 0 ? msgKey : fallbackKey,
      // send_msg may omit msg_seqno or return 0; keep it unset so the message
      // is ordered by timestamp until fetch_session_msgs supplies the sequence.
      msgSeqno: msgSeqno > 0 ? msgSeqno : 0,
      senderUid: selfMid,
      receiverId: talkerId,
      msgType: 1,
      timestamp: DateTime.fromMillisecondsSinceEpoch(timestamp * 1000),
      displayText: trimmed,
    );
  }

  String _generateUuidV4() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hex(int b) => b.toRadixString(16).padLeft(2, '0');
    return '${hex(bytes[0])}${hex(bytes[1])}${hex(bytes[2])}${hex(bytes[3])}-'
        '${hex(bytes[4])}${hex(bytes[5])}-'
        '${hex(bytes[6])}${hex(bytes[7])}-'
        '${hex(bytes[8])}${hex(bytes[9])}-'
        '${hex(bytes[10])}${hex(bytes[11])}${hex(bytes[12])}${hex(bytes[13])}${hex(bytes[14])}${hex(bytes[15])}';
  }
}

MessageCursor _parseCursor(Object? value) => value is Map
    ? MessageCursor.fromJson(Map<String, dynamic>.from(value))
    : const MessageCursor(isEnd: true);

List<Map<String, dynamic>> _asMapList(Object? value) {
  if (value is! List) return const [];
  return [
    for (final entry in value)
      if (entry is Map) Map<String, dynamic>.from(entry),
  ];
}

int _asInt(Object? value, {int fallback = 0}) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}
