import 'dart:convert';

import 'package:flutter/material.dart';

import '../core/player/video_link.dart';

enum MessageCategory {
  reply('回复我的', Icons.chat_bubble_outline_rounded, Icons.chat_bubble_rounded),
  at('@我的', Icons.alternate_email_rounded, Icons.alternate_email_rounded),
  like('收到的赞', Icons.thumb_up_outlined, Icons.thumb_up_rounded),
  system('系统通知', Icons.notifications_none_rounded, Icons.notifications_rounded),
  whisper('我的私信', Icons.mail_outline_rounded, Icons.mail_rounded);

  const MessageCategory(this.label, this.icon, this.activeIcon);

  final String label;
  final IconData icon;
  final IconData activeIcon;
}

enum MessageReadFilter {
  all('全部'),
  unreadOnly('仅看未读');

  const MessageReadFilter(this.label);
  final String label;
}

class MessageUnreadSummary {
  const MessageUnreadSummary({
    this.reply = 0,
    this.at = 0,
    this.like = 0,
    this.sysMsg = 0,
    this.whisper = 0,
    this.followWhisper = 0,
    this.unfollowWhisper = 0,
    this.bizWhisper = 0,
  });

  final int reply;
  final int at;
  final int like;
  final int sysMsg;
  final int whisper;
  final int followWhisper;
  final int unfollowWhisper;
  final int bizWhisper;

  int get total => reply + at + like + sysMsg + whisper;

  int countFor(MessageCategory category) => switch (category) {
    MessageCategory.reply => reply,
    MessageCategory.at => at,
    MessageCategory.like => like,
    MessageCategory.system => sysMsg,
    MessageCategory.whisper => whisper,
  };

  MessageUnreadSummary copyWith({
    int? reply,
    int? at,
    int? like,
    int? sysMsg,
    int? whisper,
    int? followWhisper,
    int? unfollowWhisper,
    int? bizWhisper,
  }) => MessageUnreadSummary(
    reply: reply ?? this.reply,
    at: at ?? this.at,
    like: like ?? this.like,
    sysMsg: sysMsg ?? this.sysMsg,
    whisper: whisper ?? this.whisper,
    followWhisper: followWhisper ?? this.followWhisper,
    unfollowWhisper: unfollowWhisper ?? this.unfollowWhisper,
    bizWhisper: bizWhisper ?? this.bizWhisper,
  );

  @override
  bool operator ==(Object other) =>
      other is MessageUnreadSummary &&
      other.reply == reply &&
      other.at == at &&
      other.like == like &&
      other.sysMsg == sysMsg &&
      other.whisper == whisper &&
      other.followWhisper == followWhisper &&
      other.unfollowWhisper == unfollowWhisper &&
      other.bizWhisper == bizWhisper;

  @override
  int get hashCode => Object.hash(
    reply,
    at,
    like,
    sysMsg,
    whisper,
    followWhisper,
    unfollowWhisper,
    bizWhisper,
  );
}

class MessageCursor {
  const MessageCursor({this.id = 0, this.time = 0, this.isEnd = false});

  final int id;
  final int time;
  final bool isEnd;

  factory MessageCursor.fromJson(Map<String, dynamic> json) => MessageCursor(
    id: _asInt(json['id']),
    time: _asInt(json['time']),
    isEnd: _asBool(json['is_end']),
  );
}

class PagedMessageResult<T> {
  const PagedMessageResult({
    required this.items,
    required this.cursor,
  });

  final List<T> items;
  final MessageCursor cursor;
}

class MessageUser {
  const MessageUser({
    required this.mid,
    required this.name,
    this.avatarUrl = '',
    this.isFans = false,
  });

  final int mid;
  final String name;
  final String avatarUrl;
  final bool isFans;

  factory MessageUser.fromJson(Map<String, dynamic> json) => MessageUser(
    mid: _asInt(json['mid']),
    name: _firstNonEmpty([
      json['nickname'],
      json['name'],
      json['uname'],
    ], fallback: '哔哩哔哩用户'),
    avatarUrl: _firstNonEmpty([json['avatar'], json['face']]),
    isFans: _asBool(json['fans']),
  );
}

class ReplyMessageItem {
  const ReplyMessageItem({
    required this.id,
    required this.user,
    required this.replyTime,
    required this.replyContent,
    this.targetContent = '',
    this.sourceTitle = '',
    this.coverUrl = '',
    this.targetUri = '',
    this.bvid,
    this.business = '',
    this.isUnread = false,
    this.counts = 0,
  });

  final int id;
  final MessageUser user;
  final DateTime replyTime;
  final String replyContent;
  final String targetContent;
  final String sourceTitle;
  final String coverUrl;
  final String targetUri;
  final String? bvid;
  final String business;
  final bool isUnread;
  final int counts;

  factory ReplyMessageItem.fromJson(
    Map<String, dynamic> json, {
    int unreadThresholdTime = 0,
  }) {
    final item = _asMap(json['item']);
    final user = MessageUser.fromJson(_asMap(json['user']));
    final ts = _asInt(json['reply_time']);
    final targetUri = _firstNonEmpty([item['uri'], item['native_uri']]);
    final sourceContent = _firstNonEmpty([item['source_content']]);
    final rootContent = _firstNonEmpty([item['root_reply_content']]);
    final targetReply = _firstNonEmpty([item['target_reply_content']]);
    final title = _firstNonEmpty([item['title']]);
    final explicitReply = sourceContent.isNotEmpty
        ? sourceContent
        : '评论了你';
    final quoted = targetReply.isNotEmpty ? targetReply : rootContent;
    final bvid = _resolveBvid(item, targetUri);

    return ReplyMessageItem(
      id: _asInt(json['id']),
      user: user,
      replyTime: _fromUnixSeconds(ts),
      replyContent: explicitReply,
      targetContent: quoted,
      sourceTitle: title,
      coverUrl: _firstNonEmpty([item['image']]),
      targetUri: targetUri,
      bvid: bvid,
      business: _firstNonEmpty([item['business']]),
      isUnread: _asInt(json['is_multi']) >= 0 &&
          unreadThresholdTime > 0 &&
          ts > unreadThresholdTime,
      counts: _asInt(json['counts'], fallback: 1),
    );
  }
}

class AtMessageItem {
  const AtMessageItem({
    required this.id,
    required this.user,
    required this.atTime,
    required this.sourceContent,
    this.sourceTitle = '',
    this.coverUrl = '',
    this.targetUri = '',
    this.bvid,
    this.business = '',
    this.isUnread = false,
  });

  final int id;
  final MessageUser user;
  final DateTime atTime;
  final String sourceContent;
  final String sourceTitle;
  final String coverUrl;
  final String targetUri;
  final String? bvid;
  final String business;
  final bool isUnread;

  factory AtMessageItem.fromJson(
    Map<String, dynamic> json, {
    int unreadThresholdTime = 0,
  }) {
    final item = _asMap(json['item']);
    final ts = _asInt(json['at_time']);
    final targetUri = _firstNonEmpty([item['uri'], item['native_uri']]);
    return AtMessageItem(
      id: _asInt(json['id']),
      user: MessageUser.fromJson(_asMap(json['user'])),
      atTime: _fromUnixSeconds(ts),
      sourceContent: _firstNonEmpty([
        item['source_content'],
        item['title'],
      ], fallback: '在内容中 @了你'),
      sourceTitle: _firstNonEmpty([item['title']]),
      coverUrl: _firstNonEmpty([item['image']]),
      targetUri: targetUri,
      bvid: _resolveBvid(item, targetUri),
      business: _firstNonEmpty([item['business']]),
      isUnread: unreadThresholdTime > 0 && ts > unreadThresholdTime,
    );
  }
}

class LikeMessageItem {
  const LikeMessageItem({
    required this.id,
    required this.users,
    required this.totalCount,
    required this.likeTime,
    this.itemTitle = '',
    this.itemDesc = '',
    this.coverUrl = '',
    this.targetUri = '',
    this.bvid,
    this.business = '',
    this.isUnread = false,
  });

  final int id;
  final List<MessageUser> users;
  final int totalCount;
  final DateTime likeTime;
  final String itemTitle;
  final String itemDesc;
  final String coverUrl;
  final String targetUri;
  final String? bvid;
  final String business;
  final bool isUnread;

  factory LikeMessageItem.fromJson(
    Map<String, dynamic> json, {
    bool forceUnread = false,
  }) {
    final usersRaw = json['users'];
    final users = <MessageUser>[];
    if (usersRaw is List) {
      for (final entry in usersRaw) {
        if (entry is Map) {
          users.add(MessageUser.fromJson(Map<String, dynamic>.from(entry)));
        }
      }
    }
    final item = _asMap(json['item']);
    final targetUri = _firstNonEmpty([item['uri'], item['native_uri']]);
    final counts = _asInt(json['counts']);
    return LikeMessageItem(
      id: _asInt(json['id']),
      users: users,
      totalCount: counts > 0 ? counts : users.length,
      likeTime: _fromUnixSeconds(_asInt(json['like_time'])),
      itemTitle: _firstNonEmpty([item['title']]),
      itemDesc: _firstNonEmpty([item['desc'], item['source_content']]),
      coverUrl: _firstNonEmpty([item['image']]),
      targetUri: targetUri,
      bvid: _resolveBvid(item, targetUri),
      business: _firstNonEmpty([item['business']]),
      isUnread: forceUnread || _asInt(json['notice_state']) == 0,
    );
  }
}

class SystemNotifyLink {
  const SystemNotifyLink({required this.label, required this.url});

  final String label;
  final String url;
}

class SystemNotifyItem {
  const SystemNotifyItem({
    required this.id,
    required this.title,
    required this.content,
    required this.plainText,
    required this.notifyTime,
    this.cursor = 0,
    this.links = const [],
  });

  final int id;
  final String title;
  final String content;
  final String plainText;
  final DateTime notifyTime;
  final int cursor;
  final List<SystemNotifyLink> links;

  factory SystemNotifyItem.fromJson(Map<String, dynamic> json) {
    final rawContent = json['content']?.toString() ?? '';
    final parsed = _extractNotifyContentAndLinks(rawContent);
    final timeStr = json['time_at']?.toString() ?? '';
    final parsedTime =
        DateTime.tryParse(timeStr) ??
        _fromUnixSeconds(_asInt(json['timestamp'], fallback: _asInt(json['ctime'])));
    return SystemNotifyItem(
      id: _asInt(json['id']),
      title: _firstNonEmpty([json['title']], fallback: '系统通知'),
      content: rawContent,
      plainText: parsed.text,
      notifyTime: parsedTime,
      cursor: _asInt(json['cursor']),
      links: parsed.links,
    );
  }
}

class WhisperPeerProfile {
  const WhisperPeerProfile({
    required this.mid,
    required this.name,
    this.avatarUrl = '',
    this.sign = '',
  });

  final int mid;
  final String name;
  final String avatarUrl;
  final String sign;

  factory WhisperPeerProfile.fromJson(Map<String, dynamic> json) =>
      WhisperPeerProfile(
        mid: _asInt(json['mid']),
        name: _firstNonEmpty([json['name'], json['uname']], fallback: '未知用户'),
        avatarUrl: _firstNonEmpty([json['face'], json['avatar']]),
        sign: _firstNonEmpty([json['sign']]),
      );
}

class WhisperMessage {
  const WhisperMessage({
    required this.msgKey,
    required this.msgSeqno,
    required this.senderUid,
    required this.receiverId,
    required this.msgType,
    required this.timestamp,
    required this.displayText,
    this.msgStatus = 0,
    this.imageUrl = '',
    this.shareTitle = '',
    this.shareBody = '',
    this.shareAuthor = '',
    this.shareUri = '',
    this.bvid,
    this.isRecalled = false,
    this.isPending = false,
    this.isLocalPending = false,
    this.clientMsgId = '',
    this.localCreatedAt,
    this.localOrder = 0,
  });

  final int msgKey;
  final int msgSeqno;
  final int senderUid;
  final int receiverId;
  final int msgType;
  final DateTime timestamp;
  final String displayText;
  final int msgStatus;
  final String imageUrl;
  final String shareTitle;
  final String shareBody;
  final String shareAuthor;
  final String shareUri;
  final String? bvid;
  final bool isRecalled;
  final bool isPending;
  final bool isLocalPending;
  final String clientMsgId;
  final DateTime? localCreatedAt;
  final int localOrder;

  WhisperMessage copyWith({
    int? msgKey,
    int? msgSeqno,
    int? senderUid,
    int? receiverId,
    int? msgType,
    DateTime? timestamp,
    String? displayText,
    int? msgStatus,
    String? imageUrl,
    String? shareTitle,
    String? shareBody,
    String? shareAuthor,
    String? shareUri,
    String? bvid,
    bool? isRecalled,
    bool? isPending,
    bool? isLocalPending,
    String? clientMsgId,
    DateTime? localCreatedAt,
    int? localOrder,
  }) => WhisperMessage(
    msgKey: msgKey ?? this.msgKey,
    msgSeqno: msgSeqno ?? this.msgSeqno,
    senderUid: senderUid ?? this.senderUid,
    receiverId: receiverId ?? this.receiverId,
    msgType: msgType ?? this.msgType,
    timestamp: timestamp ?? this.timestamp,
    displayText: displayText ?? this.displayText,
    msgStatus: msgStatus ?? this.msgStatus,
    imageUrl: imageUrl ?? this.imageUrl,
    shareTitle: shareTitle ?? this.shareTitle,
    shareBody: shareBody ?? this.shareBody,
    shareAuthor: shareAuthor ?? this.shareAuthor,
    shareUri: shareUri ?? this.shareUri,
    bvid: bvid ?? this.bvid,
    isRecalled: isRecalled ?? this.isRecalled,
    isPending: isPending ?? this.isPending,
    isLocalPending: isLocalPending ?? this.isLocalPending,
    clientMsgId: clientMsgId ?? this.clientMsgId,
    localCreatedAt: localCreatedAt ?? this.localCreatedAt,
    localOrder: localOrder ?? this.localOrder,
  );

  WhisperMessage asRecalled() => WhisperMessage(
    msgKey: msgKey,
    msgSeqno: msgSeqno,
    senderUid: senderUid,
    receiverId: receiverId,
    msgType: 5,
    timestamp: timestamp,
    displayText: '[该消息已撤回]',
    msgStatus: 1,
    isRecalled: true,
    isPending: isPending,
    isLocalPending: isLocalPending,
    clientMsgId: clientMsgId,
    localCreatedAt: localCreatedAt,
    localOrder: localOrder,
  );

  factory WhisperMessage.fromJson(Map<String, dynamic> json) {
    final msgType = _asInt(json['msg_type'], fallback: 1);
    final status = _asInt(json['msg_status']);
    final rawContent = json['content']?.toString() ?? '';
    final decoded = _decodeWhisperPayload(msgType, status, rawContent);

    return WhisperMessage(
      msgKey: _asInt(json['msg_key']),
      msgSeqno: _asInt(json['msg_seqno']),
      senderUid: _asInt(json['sender_uid']),
      receiverId: _asInt(json['receiver_id']),
      msgType: msgType,
      timestamp: _fromUnixSeconds(_asInt(json['timestamp'])),
      displayText: decoded.displayText,
      msgStatus: status,
      imageUrl: decoded.imageUrl,
      shareTitle: decoded.shareTitle,
      shareBody: decoded.shareBody,
      shareAuthor: decoded.shareAuthor,
      shareUri: decoded.shareUri,
      bvid: decoded.bvid,
      isRecalled: msgType == 5 || status == 1,
    );
  }
}

bool isLocalPendingWhisper(WhisperMessage message) =>
    message.isLocalPending || message.isPending;

/// Canonical old -> new order shared by the API layer, chat merges and the
/// reversed ListView (which maps the tail of the list to the bottom).
int compareWhisperMessages(WhisperMessage a, WhisperMessage b) {
  final aPending = isLocalPendingWhisper(a);
  final bPending = isLocalPendingWhisper(b);
  if (aPending != bPending) return aPending ? 1 : -1;

  if (aPending && bPending) {
    if (a.localOrder > 0 && b.localOrder > 0) {
      final byOrder = a.localOrder.compareTo(b.localOrder);
      if (byOrder != 0) return byOrder;
    }
    final aCreated = a.localCreatedAt;
    final bCreated = b.localCreatedAt;
    if (aCreated != null && bCreated != null) {
      final byCreated = aCreated.compareTo(bCreated);
      if (byCreated != 0) return byCreated;
    }
    final byTimestamp = a.timestamp.compareTo(b.timestamp);
    if (byTimestamp != 0) return byTimestamp;
    final byClient = a.clientMsgId.compareTo(b.clientMsgId);
    if (byClient != 0) return byClient;
    return 0;
  }

  if (a.msgSeqno > 0 && b.msgSeqno > 0) {
    final bySeq = a.msgSeqno.compareTo(b.msgSeqno);
    if (bySeq != 0) return bySeq;
  }
  final byTimestamp = a.timestamp.compareTo(b.timestamp);
  if (byTimestamp != 0) return byTimestamp;
  final byKey = a.msgKey.compareTo(b.msgKey);
  if (byKey != 0) return byKey;
  final byClient = a.clientMsgId.compareTo(b.clientMsgId);
  if (byClient != 0) return byClient;
  final bySender = a.senderUid.compareTo(b.senderUid);
  if (bySender != 0) return bySender;
  return a.displayText.compareTo(b.displayText);
}

class WhisperSession {
  const WhisperSession({
    required this.talkerId,
    this.sessionType = 1,
    this.unreadCount = 0,
    this.isTop = false,
    this.isDoNotDisturb = false,
    this.lastSeqno = 0,
    this.ackSeqno = 0,
    required this.sessionTimestamp,
    this.lastMsg,
    this.peer,
    this.accountName = '',
    this.accountAvatar = '',
    this.systemMsgType = 0,
  });

  final int talkerId;
  final int sessionType;
  final int unreadCount;
  final bool isTop;
  final bool isDoNotDisturb;
  final int lastSeqno;
  final int ackSeqno;
  final DateTime sessionTimestamp;
  final WhisperMessage? lastMsg;
  final WhisperPeerProfile? peer;
  final String accountName;
  final String accountAvatar;
  final int systemMsgType;

  String get displayTitle {
    final peerName = peer?.name.trim() ?? '';
    if (peerName.isNotEmpty) return peerName;
    if (accountName.trim().isNotEmpty) return accountName.trim();
    return '用户 $talkerId';
  }

  String get displayAvatar {
    final peerAvatar = peer?.avatarUrl.trim() ?? '';
    if (peerAvatar.isNotEmpty) return peerAvatar;
    return accountAvatar;
  }

  String get previewText => lastMsg?.displayText ?? '暂无消息';

  WhisperSession copyWith({
    int? unreadCount,
    int? lastSeqno,
    int? ackSeqno,
    DateTime? sessionTimestamp,
    WhisperMessage? lastMsg,
    WhisperPeerProfile? peer,
  }) => WhisperSession(
    talkerId: talkerId,
    sessionType: sessionType,
    unreadCount: unreadCount ?? this.unreadCount,
    isTop: isTop,
    isDoNotDisturb: isDoNotDisturb,
    lastSeqno: lastSeqno ?? this.lastSeqno,
    ackSeqno: ackSeqno ?? this.ackSeqno,
    sessionTimestamp: sessionTimestamp ?? this.sessionTimestamp,
    lastMsg: lastMsg ?? this.lastMsg,
    peer: peer ?? this.peer,
    accountName: accountName,
    accountAvatar: accountAvatar,
    systemMsgType: systemMsgType,
  );

  factory WhisperSession.fromJson(Map<String, dynamic> json) {
    final accountInfo = _asMap(json['account_info']);
    final lastMsgMap = json['last_msg'];
    final lastMsg = lastMsgMap is Map
        ? WhisperMessage.fromJson(Map<String, dynamic>.from(lastMsgMap))
        : null;
    final tsRaw = _asInt(json['session_ts']);
    // session_ts in vc API is often microseconds (16 digits) or seconds (10 digits).
    final tsSeconds = tsRaw > 1000000000000 ? tsRaw ~/ 1000000 : tsRaw;
    return WhisperSession(
      talkerId: _asInt(json['talker_id']),
      sessionType: _asInt(json['session_type'], fallback: 1),
      unreadCount: _asInt(json['unread_count']),
      isTop: _asInt(json['top_ts']) > 0,
      isDoNotDisturb: _asInt(json['is_dnd']) == 1,
      lastSeqno: _asInt(json['max_seqno'], fallback: lastMsg?.msgSeqno ?? 0),
      ackSeqno: _asInt(json['ack_seqno']),
      sessionTimestamp: _fromUnixSeconds(tsSeconds),
      lastMsg: lastMsg,
      accountName: _firstNonEmpty([
        accountInfo['name'],
        accountInfo['uname'],
      ]),
      accountAvatar: _firstNonEmpty([
        accountInfo['pic_url'],
        accountInfo['face'],
      ]),
      systemMsgType: _asInt(json['system_msg_type']),
    );
  }
}

({
  String displayText,
  String imageUrl,
  String shareTitle,
  String shareBody,
  String shareAuthor,
  String shareUri,
  String? bvid,
})
_decodeWhisperPayload(int msgType, int status, String rawContent) {
  if (msgType == 5 || status == 1) {
    return (
      displayText: '[该消息已撤回]',
      imageUrl: '',
      shareTitle: '',
      shareBody: '',
      shareAuthor: '',
      shareUri: '',
      bvid: null,
    );
  }
  Map<String, dynamic>? payload;
  if (rawContent.trim().startsWith('{')) {
    try {
      final decoded = jsonDecode(rawContent);
      if (decoded is Map) {
        payload = Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}
  }

  switch (msgType) {
    case 1:
      final text = payload?['content']?.toString() ?? rawContent;
      return (
        displayText: text,
        imageUrl: '',
        shareTitle: '',
        shareBody: '',
        shareAuthor: '',
        shareUri: '',
        bvid: extractBvid(text),
      );
    case 2:
      final url = _firstNonEmpty([payload?['url']]);
      return (
        displayText: '[图片]',
        imageUrl: url,
        shareTitle: '',
        shareBody: '',
        shareAuthor: '',
        shareUri: url,
        bvid: null,
      );
    case 6:
      return (
        displayText: '[表情]',
        imageUrl: _firstNonEmpty([payload?['url']]),
        shareTitle: '',
        shareBody: '',
        shareAuthor: '',
        shareUri: '',
        bvid: null,
      );
    case 7:
    case 11:
    case 12:
      final title = _firstNonEmpty([
        payload?['title'],
        payload?['headline'],
      ], fallback: '分享内容');
      final uri = _firstNonEmpty([payload?['url'], payload?['bvid']]);
      final bvid = _resolveBvid(payload ?? const {}, uri);
      final cover = _firstNonEmpty([
        payload?['thumb'],
        payload?['cover'],
        payload?['pic'],
        payload?['img'],
        payload?['cover_url'],
      ]);
      final author = _firstNonEmpty([
        payload?['author'],
        payload?['uname'],
        payload?['up_name'],
      ]);
      final body = _firstNonEmpty([
        payload?['desc'],
        payload?['summary'],
        payload?['text'],
      ]);
      return (
        displayText: '[分享] $title',
        imageUrl: cover,
        shareTitle: title,
        shareBody: body,
        shareAuthor: author,
        shareUri: uri,
        bvid: bvid,
      );
    case 10:
    case 13:
    case 16:
      final title = _firstNonEmpty([payload?['title']], fallback: '通知卡片');
      var bodyText = _firstNonEmpty([
        payload?['text'],
        payload?['summary'],
        payload?['sub_title'],
        payload?['desc'],
        payload?['content'],
      ]);
      if (bodyText.isEmpty && payload?['modules'] is List) {
        final parts = <String>[];
        for (final mod in payload!['modules'] as List) {
          if (mod is! Map) continue;
          final partTitle = mod['title']?.toString().trim() ?? '';
          final detail = mod['detail']?.toString().trim() ?? '';
          if (partTitle.isNotEmpty && detail.isNotEmpty) {
            parts.add('$partTitle：$detail');
          } else if (detail.isNotEmpty) {
            parts.add(detail);
          } else if (partTitle.isNotEmpty) {
            parts.add(partTitle);
          }
        }
        bodyText = parts.join('\n');
      }
      final parsedBody = bodyText.isNotEmpty
          ? _extractNotifyContentAndLinks(bodyText)
          : (text: '', links: const <SystemNotifyLink>[]);
      final cleanedBody = parsedBody.text;
      final uri = _firstNonEmpty([
        payload?['jump_uri'],
        payload?['jump_url'],
        payload?['url'],
        if (parsedBody.links.isNotEmpty) parsedBody.links.first.url,
      ]);
      return (
        displayText: cleanedBody.isNotEmpty ? '$title：$cleanedBody' : title,
        imageUrl: _firstNonEmpty([
          payload?['thumb'],
          payload?['cover'],
          payload?['pic'],
        ]),
        shareTitle: title,
        shareBody: cleanedBody,
        shareAuthor: '',
        shareUri: uri,
        bvid: extractBvid(uri),
      );
    default:
      final fallback = _firstNonEmpty([
        payload?['content'],
        payload?['title'],
        payload?['text'],
      ], fallback: '[暂不支持的消息类型 #$msgType]');
      return (
        displayText: fallback,
        imageUrl: '',
        shareTitle: '',
        shareBody: '',
        shareAuthor: '',
        shareUri: '',
        bvid: null,
      );
  }
}

({String text, List<SystemNotifyLink> links}) _extractNotifyContentAndLinks(
  String raw,
) {
  final links = <SystemNotifyLink>[];
  // Parse JSON-encoded system notify payloads, Bilibili `#{label}{"url"}`
  // tags, or markdown `# [label](url)#` links.
  var text = raw.trim();
  if (text.startsWith('{')) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) {
        final msg = _firstNonEmpty([
          decoded['web'],
          decoded['text'],
          decoded['content'],
        ]);
        if (msg.isNotEmpty) text = msg;
      }
    } catch (_) {}
  }

  String cleanLinkLabel(String rawLabel) =>
      rawLabel.trim().replaceFirst(RegExp(r'\s*>+$'), '');

  void addLinkIfHttp(String rawLabel, String rawUrl) {
    final normalizedUrl = rawUrl.trim().replaceAll(r'\/', '/');
    final uri = Uri.tryParse(normalizedUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return;
    }
    if (links.any((l) => l.url == normalizedUrl)) return;
    final cleanLabel = cleanLinkLabel(rawLabel);
    links.add(
      SystemNotifyLink(
        label: cleanLabel.isNotEmpty ? cleanLabel : '打开链接',
        url: normalizedUrl,
      ),
    );
  }

  final braceLinkRegex = RegExp(
    r'''#\{([^}]*)\}\s*\{\s*["']?([^"'\s}]+)["']?\s*\}''',
  );
  final mdLinkRegex = RegExp(r'#?\[([^\]]+)\]\((https?://[^\s)]+)\)#?');

  final matches = <({int start, int end, String label, String url})>[];
  for (final m in braceLinkRegex.allMatches(text)) {
    matches.add((
      start: m.start,
      end: m.end,
      label: cleanLinkLabel(m.group(1) ?? ''),
      url: m.group(2)?.trim() ?? '',
    ));
  }
  for (final m in mdLinkRegex.allMatches(text)) {
    final overlaps = matches.any(
      (existing) => m.start < existing.end && m.end > existing.start,
    );
    if (!overlaps) {
      matches.add((
        start: m.start,
        end: m.end,
        label: cleanLinkLabel(m.group(1) ?? '查看详情'),
        url: m.group(2)?.trim() ?? '',
      ));
    }
  }
  matches.sort((a, b) => a.start.compareTo(b.start));

  for (final m in matches) {
    if (m.url.isNotEmpty) {
      addLinkIfHttp(m.label, m.url);
    }
  }

  if (matches.isNotEmpty) {
    final allLabels = <String>[];
    final buffer = StringBuffer();
    var cursor = 0;

    bool hasOnlyLinksAndSpaceBetween(int from, int to) {
      var pos = from;
      for (final m in matches) {
        if (m.end <= from || m.start >= to) continue;
        if (text.substring(pos, m.start).trim().isNotEmpty) return false;
        pos = m.end;
      }
      return text.substring(pos, to).trim().isEmpty;
    }

    for (var i = 0; i < matches.length; i++) {
      final m = matches[i];
      buffer.write(text.substring(cursor, m.start));
      if (m.label.isNotEmpty) {
        allLabels.add(m.label);
      }

      final lineStart = m.start == 0
          ? 0
          : text.lastIndexOf('\n', m.start - 1) + 1;
      final nextNewline = text.indexOf('\n', m.end);
      final lineEnd = nextNewline < 0 ? text.length : nextNewline;
      final standaloneLine = hasOnlyLinksAndSpaceBetween(lineStart, lineEnd);

      final tailOnlyLinks = hasOnlyLinksAndSpaceBetween(m.end, text.length);
      final prefixTrimmed = buffer.toString().trimRight();
      final afterSentenceEnd =
          prefixTrimmed.isEmpty ||
          RegExp(r'[。！？!?；;\n~～…]$').hasMatch(prefixTrimmed);

      final shouldOmitInline =
          standaloneLine || (tailOnlyLinks && afterSentenceEnd);
      if (!shouldOmitInline) {
        buffer.write(m.label);
      }
      cursor = m.end;
    }
    buffer.write(text.substring(cursor));

    var cleaned = buffer
        .toString()
        .replaceAll(RegExp(r'[ \t]+\n'), '\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
    if (cleaned.isEmpty && allLabels.isNotEmpty) {
      cleaned = allLabels.join(' · ');
    }
    text = cleaned;
  }

  final bareUrlRegex = RegExp(r'''https?://[^\s<>"'\)\]}]+''');
  for (final match in bareUrlRegex.allMatches(text)) {
    final url = match.group(0) ?? '';
    if (url.isNotEmpty) {
      addLinkIfHttp('打开链接', url);
    }
  }
  return (text: text.trim(), links: links);
}

String? _resolveBvid(Map<String, dynamic> item, String uri) {
  final direct = _firstNonEmpty([item['bvid']]);
  if (direct.isNotEmpty) return extractBvid(direct) ?? direct;
  return extractBvid(uri);
}

DateTime _fromUnixSeconds(int seconds) => seconds <= 0
    ? DateTime.fromMillisecondsSinceEpoch(0)
    : DateTime.fromMillisecondsSinceEpoch(seconds * 1000);

Map<String, dynamic> _asMap(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : const <String, dynamic>{};

int _asInt(Object? value, {int fallback = 0}) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}

bool _asBool(Object? value) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  return false;
}

String _firstNonEmpty(List<Object?> candidates, {String fallback = ''}) {
  for (final candidate in candidates) {
    final text = candidate?.toString().trim() ?? '';
    if (text.isNotEmpty) return text;
  }
  return fallback;
}
