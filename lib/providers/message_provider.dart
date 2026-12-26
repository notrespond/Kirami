import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/message/message_service.dart';
import '../models/message_models.dart';
import 'account_provider.dart';
import 'app_providers.dart';

final messageServiceProvider = FutureProvider<MessageService>(
  (ref) async => MessageService(await ref.watch(biliClientProvider.future)),
);

final whisperVideoCoverProvider = FutureProvider.autoDispose
    .family<String?, String>((ref, bvid) async {
      final service = await ref.watch(messageServiceProvider.future);
      return service.fetchVideoCover(bvid);
    });

final messageUnreadProvider =
    AsyncNotifierProvider<MessageUnreadController, MessageUnreadSummary>(
      MessageUnreadController.new,
    );

class MessageUnreadController extends AsyncNotifier<MessageUnreadSummary> {
  @override
  Future<MessageUnreadSummary> build() async {
    final account = ref.watch(accountProvider).asData?.value;
    if (account == null) return const MessageUnreadSummary();

    final timer = Timer.periodic(const Duration(seconds: 60), (_) {
      unawaited(refresh());
    });
    ref.onDispose(timer.cancel);

    try {
      final service = await ref.read(messageServiceProvider.future);
      return await service.fetchUnread();
    } catch (_) {
      return state.asData?.value ?? const MessageUnreadSummary();
    }
  }

  Future<void> refresh() async {
    final account = ref.read(accountProvider).asData?.value;
    if (account == null || !ref.mounted) return;
    try {
      final service = await ref.read(messageServiceProvider.future);
      final next = await service.fetchUnread();
      if (ref.mounted) state = AsyncData(next);
    } catch (_) {}
  }

  void clearCategory(MessageCategory category) {
    final current = state.asData?.value;
    if (current == null || !ref.mounted) return;
    final next = switch (category) {
      MessageCategory.reply => current.copyWith(reply: 0),
      MessageCategory.at => current.copyWith(at: 0),
      MessageCategory.like => current.copyWith(like: 0),
      MessageCategory.system => current.copyWith(sysMsg: 0),
      MessageCategory.whisper => current.copyWith(whisper: 0),
    };
    if (next != current) state = AsyncData(next);
  }

  void subtractWhisper(int delta) {
    final current = state.asData?.value;
    if (current == null || delta <= 0 || !ref.mounted) return;
    final nextWhisper = (current.whisper - delta).clamp(0, 999999);
    state = AsyncData(current.copyWith(whisper: nextWhisper));
  }
}

class MessageFeedState {
  const MessageFeedState({
    required this.items,
    required this.cursor,
    this.refreshing = false,
    this.loadingMore = false,
    this.loadMoreError,
  });

  final List<Object> items;
  final MessageCursor cursor;
  final bool refreshing;
  final bool loadingMore;
  final String? loadMoreError;

  bool get hasMore => !cursor.isEnd;

  MessageFeedState copyWith({
    List<Object>? items,
    MessageCursor? cursor,
    bool? refreshing,
    bool? loadingMore,
    String? loadMoreError,
  }) => MessageFeedState(
    items: items ?? this.items,
    cursor: cursor ?? this.cursor,
    refreshing: refreshing ?? this.refreshing,
    loadingMore: loadingMore ?? this.loadingMore,
    loadMoreError: loadMoreError,
  );
}

final messageFeedProvider = AsyncNotifierProvider.autoDispose
    .family<MessageFeedController, MessageFeedState, MessageCategory>(
      MessageFeedController.new,
    );

class MessageFeedController extends AsyncNotifier<MessageFeedState> {
  MessageFeedController(this.category);

  final MessageCategory category;

  @override
  Future<MessageFeedState> build() async {
    final account = ref.watch(accountProvider).asData?.value;
    if (account == null) {
      return const MessageFeedState(
        items: [],
        cursor: MessageCursor(isEnd: true),
      );
    }
    final token = CancelToken();
    ref.onDispose(token.cancel);

    final service = await ref.watch(messageServiceProvider.future);
    final result = await _fetchPage(service, cancelToken: token);
    if (ref.mounted) {
      Future.microtask(() {
        if (ref.mounted) {
          ref.read(messageUnreadProvider.notifier).clearCategory(category);
        }
      });
    }
    return MessageFeedState(items: result.items, cursor: result.cursor);
  }

  Future<void> refresh() async {
    final current = state.asData?.value;
    if (current != null) {
      if (current.refreshing) return;
      state = AsyncData(current.copyWith(refreshing: true, loadMoreError: null));
    } else {
      state = const AsyncLoading();
    }
    final token = CancelToken();
    try {
      final service = await ref.read(messageServiceProvider.future);
      final results = await Future.wait<Object?>([
        _fetchPage(service, cancelToken: token),
        ref.read(messageUnreadProvider.notifier).refresh(),
      ]);
      if (!ref.mounted) return;
      final result = results[0]! as PagedMessageResult<Object>;
      state = AsyncData(
        MessageFeedState(items: result.items, cursor: result.cursor),
      );
      ref.read(messageUnreadProvider.notifier).clearCategory(category);
    } catch (err, st) {
      if (!ref.mounted) return;
      if (current != null) {
        state = AsyncData(current.copyWith(refreshing: false));
      } else {
        state = AsyncError(err, st);
      }
    }
  }

  Future<void> loadMore() async {
    final current = state.asData?.value;
    if (current == null || current.loadingMore || !current.hasMore) return;

    state = AsyncData(current.copyWith(loadingMore: true, loadMoreError: null));
    try {
      final service = await ref.read(messageServiceProvider.future);
      final next = await _fetchPage(
        service,
        cursorId: current.cursor.id,
        cursorTime: current.cursor.time,
      );
      if (!ref.mounted) return;
      state = AsyncData(
        MessageFeedState(
          items: [...current.items, ...next.items],
          cursor: next.cursor,
        ),
      );
    } catch (err) {
      if (!ref.mounted) return;
      state = AsyncData(
        current.copyWith(loadingMore: false, loadMoreError: '加载更多失败，请重试'),
      );
    }
  }

  Future<PagedMessageResult<Object>> _fetchPage(
    MessageService service, {
    int? cursorId,
    int? cursorTime,
    CancelToken? cancelToken,
  }) async {
    return switch (category) {
      MessageCategory.reply => service.fetchReplies(
        cursorId: cursorId,
        cursorTime: cursorTime,
        cancelToken: cancelToken,
      ),
      MessageCategory.at => service.fetchAts(
        cursorId: cursorId,
        cursorTime: cursorTime,
        cancelToken: cancelToken,
      ),
      MessageCategory.like => service.fetchLikes(
        cursorId: cursorId,
        cursorTime: cursorTime,
        cancelToken: cancelToken,
      ),
      MessageCategory.system => service.fetchSystemNotifies(
        cursor: cursorId,
        cancelToken: cancelToken,
      ),
      MessageCategory.whisper => const PagedMessageResult<Object>(
        items: [],
        cursor: MessageCursor(isEnd: true),
      ),
    };
  }
}

class WhisperSessionsState {
  const WhisperSessionsState({
    required this.sessions,
    this.hasMore = false,
    this.nextEndTs,
    this.refreshing = false,
    this.loadingMore = false,
  });

  final List<WhisperSession> sessions;
  final bool hasMore;
  final int? nextEndTs;
  final bool refreshing;
  final bool loadingMore;

  WhisperSessionsState copyWith({
    List<WhisperSession>? sessions,
    bool? hasMore,
    int? nextEndTs,
    bool? refreshing,
    bool? loadingMore,
  }) => WhisperSessionsState(
    sessions: sessions ?? this.sessions,
    hasMore: hasMore ?? this.hasMore,
    nextEndTs: nextEndTs ?? this.nextEndTs,
    refreshing: refreshing ?? this.refreshing,
    loadingMore: loadingMore ?? this.loadingMore,
  );
}

final whisperSessionsProvider =
    AsyncNotifierProvider.autoDispose<WhisperSessionsController, WhisperSessionsState>(
      WhisperSessionsController.new,
    );

class WhisperSessionsController extends AsyncNotifier<WhisperSessionsState> {
  @override
  Future<WhisperSessionsState> build() async {
    final account = ref.watch(accountProvider).asData?.value;
    if (account == null) return const WhisperSessionsState(sessions: []);

    final token = CancelToken();
    ref.onDispose(token.cancel);

    final service = await ref.watch(messageServiceProvider.future);
    final expectedUnread =
        ref.read(messageUnreadProvider).asData?.value.whisper ?? 0;
    final res = await service.fetchWhisperSessions(
      expectedUnread: expectedUnread,
      cancelToken: token,
    );
    return WhisperSessionsState(
      sessions: res.sessions,
      hasMore: res.hasMore,
      nextEndTs: res.nextEndTs,
    );
  }

  Future<void> refresh() async {
    final current = state.asData?.value;
    if (current != null) {
      if (current.refreshing) return;
      state = AsyncData(current.copyWith(refreshing: true));
    } else {
      state = const AsyncLoading();
    }
    try {
      final service = await ref.read(messageServiceProvider.future);
      await ref.read(messageUnreadProvider.notifier).refresh();
      final expectedUnread =
          ref.read(messageUnreadProvider).asData?.value.whisper ?? 0;
      final res = await service.fetchWhisperSessions(
        expectedUnread: expectedUnread,
      );
      if (!ref.mounted) return;
      state = AsyncData(
        WhisperSessionsState(
          sessions: res.sessions,
          hasMore: res.hasMore,
          nextEndTs: res.nextEndTs,
        ),
      );
    } catch (err, st) {
      if (!ref.mounted) return;
      if (current != null) {
        state = AsyncData(current.copyWith(refreshing: false));
      } else {
        state = AsyncError(err, st);
      }
    }
  }

  Future<void> loadMore() async {
    final current = state.asData?.value;
    if (current == null || current.loadingMore || !current.hasMore) return;
    state = AsyncData(current.copyWith(loadingMore: true));
    try {
      final service = await ref.read(messageServiceProvider.future);
      final next = await service.fetchWhisperSessions(endTs: current.nextEndTs);
      if (!ref.mounted) return;
      final existingIds = {for (final s in current.sessions) s.talkerId};
      final merged = [
        ...current.sessions,
        for (final s in next.sessions)
          if (existingIds.add(s.talkerId)) s,
      ];
      state = AsyncData(
        WhisperSessionsState(
          sessions: merged,
          hasMore: next.hasMore,
          nextEndTs: next.nextEndTs,
        ),
      );
    } catch (_) {
      if (ref.mounted) state = AsyncData(current.copyWith(loadingMore: false));
    }
  }

  Future<void> markSessionRead(int talkerId, {int? seqnoOverride}) async {
    final current = state.asData?.value;
    if (current == null) return;
    final index = current.sessions.indexWhere((s) => s.talkerId == talkerId);
    if (index < 0) return;

    final session = current.sessions[index];
    final unread = session.unreadCount;
    final ackSeq = seqnoOverride ?? session.lastSeqno;
    if (unread <= 0 && ackSeq <= session.ackSeqno) return;

    final updated = [...current.sessions];
    updated[index] = session.copyWith(unreadCount: 0, ackSeqno: ackSeq);
    state = AsyncData(current.copyWith(sessions: updated));
    if (unread > 0) {
      ref.read(messageUnreadProvider.notifier).subtractWhisper(unread);
    }

    try {
      final service = await ref.read(messageServiceProvider.future);
      await service.ackWhisperSession(
        talkerId: talkerId,
        ackSeqno: ackSeq,
        sessionType: session.sessionType,
      );
    } catch (_) {}
  }

  void applySentMessage(
    int talkerId,
    WhisperMessage message, {
    WhisperSession? fallbackSession,
  }) {
    final current = state.asData?.value;
    if (current == null) return;
    final index = current.sessions.indexWhere((s) => s.talkerId == talkerId);
    if (index < 0) {
      if (fallbackSession == null) return;
      final created = fallbackSession.copyWith(
        lastMsg: message,
        lastSeqno: message.msgSeqno > 0
            ? message.msgSeqno
            : fallbackSession.lastSeqno,
        sessionTimestamp: message.timestamp,
        unreadCount: 0,
      );
      state = AsyncData(current.copyWith(sessions: [created, ...current.sessions]));
      return;
    }

    final session = current.sessions[index].copyWith(
      lastMsg: message,
      lastSeqno: message.msgSeqno > 0
          ? message.msgSeqno
          : current.sessions[index].lastSeqno,
      sessionTimestamp: message.timestamp,
      unreadCount: 0,
    );
    final updated = [...current.sessions]..removeAt(index);
    updated.insert(0, session);
    state = AsyncData(current.copyWith(sessions: updated));
  }

  void applyRecalledMessage(int talkerId, WhisperMessage recalled) {
    final current = state.asData?.value;
    if (current == null) return;
    final index = current.sessions.indexWhere((s) => s.talkerId == talkerId);
    if (index < 0) return;
    final session = current.sessions[index];
    if (session.lastMsg?.msgKey != recalled.msgKey) return;
    final updated = [...current.sessions];
    updated[index] = session.copyWith(lastMsg: recalled);
    state = AsyncData(current.copyWith(sessions: updated));
  }

  Future<void> removeSession(WhisperSession session) async {
    final service = await ref.read(messageServiceProvider.future);
    await service.removeWhisperSession(
      talkerId: session.talkerId,
      sessionType: session.sessionType,
    );
    if (!ref.mounted) return;
    final current = state.asData?.value;
    if (current == null) return;
    final remaining = [
      for (final item in current.sessions)
        if (!(item.talkerId == session.talkerId &&
            item.sessionType == session.sessionType))
          item,
    ];
    state = AsyncData(current.copyWith(sessions: remaining));
    if (session.unreadCount > 0) {
      ref.read(messageUnreadProvider.notifier).subtractWhisper(session.unreadCount);
    }
  }
}

typedef WhisperChatKey = ({int talkerId, int sessionType});

class WhisperChatState {
  const WhisperChatState({
    required this.messages,
    this.hasMore = false,
    this.minSeqno = 0,
    this.loadingOlder = false,
    this.sending = false,
    this.sendError,
  });

  final List<WhisperMessage> messages;
  final bool hasMore;
  final int minSeqno;
  final bool loadingOlder;
  final bool sending;
  final String? sendError;

  WhisperChatState copyWith({
    List<WhisperMessage>? messages,
    bool? hasMore,
    int? minSeqno,
    bool? loadingOlder,
    bool? sending,
    String? sendError,
  }) => WhisperChatState(
    messages: messages ?? this.messages,
    hasMore: hasMore ?? this.hasMore,
    minSeqno: minSeqno ?? this.minSeqno,
    loadingOlder: loadingOlder ?? this.loadingOlder,
    sending: sending ?? this.sending,
    sendError: sendError,
  );
}

final whisperChatProvider = AsyncNotifierProvider.autoDispose
    .family<WhisperChatController, WhisperChatState, WhisperChatKey>(
      WhisperChatController.new,
    );

class WhisperChatController extends AsyncNotifier<WhisperChatState> {
  WhisperChatController(this.chatKey);

  final WhisperChatKey chatKey;
  int _localOrderCounter = 0;
  int _localClientCounter = 0;
  int _inFlightSends = 0;

  @override
  Future<WhisperChatState> build() async {
    // Rebuild and dispose active polls/streams whenever the signed-in account changes.
    ref.watch(accountProvider.select((v) => v.asData?.value?.mid));
    final token = CancelToken();
    var disposed = false;
    ref.onDispose(() {
      disposed = true;
      token.cancel();
    });

    final timer = Timer.periodic(const Duration(seconds: 9), (_) {
      if (!disposed) unawaited(pollLatest());
    });
    ref.onDispose(timer.cancel);

    final service = await ref.watch(messageServiceProvider.future);
    final res = await service.fetchSessionMessages(
      talkerId: chatKey.talkerId,
      sessionType: chatKey.sessionType,
      cancelToken: token,
    );
    final messages = _mergeMessages(const [], res.messages);

    if (messages.isNotEmpty) {
      final lastSeq = _lastConfirmedSeqno(messages);
      if (lastSeq > 0) {
        Future.microtask(() {
          if (ref.mounted) {
            unawaited(
              ref
                  .read(whisperSessionsProvider.notifier)
                  .markSessionRead(
                    chatKey.talkerId,
                    seqnoOverride: lastSeq,
                  ),
            );
          }
        });
      }
    }

    return WhisperChatState(
      messages: messages,
      hasMore: res.hasMore,
      minSeqno: res.minSeqno,
    );
  }

  Future<void> pollLatest() async {
    final current = state.asData?.value;
    if (current == null || !ref.mounted) return;
    try {
      final service = await ref.read(messageServiceProvider.future);
      final latest = await service.fetchSessionMessages(
        talkerId: chatKey.talkerId,
        sessionType: chatKey.sessionType,
      );
      if (!ref.mounted) return;
      final now = state.asData?.value;
      if (now == null) return;
      final merged = _mergeMessages(now.messages, latest.messages);
      if (!_sameWhisperMessages(now.messages, merged)) {
        state = AsyncData(now.copyWith(messages: merged));
        final lastSeq = _lastConfirmedSeqno(merged);
        if (lastSeq > 0) {
          unawaited(
            ref
                .read(whisperSessionsProvider.notifier)
                .markSessionRead(
                  chatKey.talkerId,
                  seqnoOverride: lastSeq,
                ),
          );
        }
      }
    } catch (_) {}
  }

  Future<void> loadOlder() async {
    final current = state.asData?.value;
    if (current == null || current.loadingOlder || !current.hasMore) return;
    state = AsyncData(current.copyWith(loadingOlder: true));
    try {
      final service = await ref.read(messageServiceProvider.future);
      final older = await service.fetchSessionMessages(
        talkerId: chatKey.talkerId,
        sessionType: chatKey.sessionType,
        endSeqno: current.minSeqno,
      );
      if (!ref.mounted) return;
      final latest = state.asData?.value;
      if (latest == null) return;
      state = AsyncData(
        latest.copyWith(
          messages: _mergeMessages(older.messages, latest.messages),
          hasMore: older.hasMore,
          minSeqno: older.minSeqno,
          loadingOlder: false,
        ),
      );
    } catch (_) {
      if (ref.mounted) {
        final latest = state.asData?.value;
        if (latest != null) {
          state = AsyncData(latest.copyWith(loadingOlder: false));
        }
      }
    }
  }

  Future<bool> sendText(
    String text, {
    int? senderUid,
    WhisperSession? fallbackSession,
  }) async {
    final trimmed = text.trim();
    final current = state.asData?.value;
    if (trimmed.isEmpty || current == null) return false;

    final effectiveSenderUid =
        senderUid ?? ref.read(accountProvider).asData?.value?.mid ?? 0;
    final pending = _createPendingMessage(
      current.messages,
      text: trimmed,
      senderUid: effectiveSenderUid,
    );
    _inFlightSends++;
    state = AsyncData(
      current.copyWith(
        messages: _mergeMessages(current.messages, [pending]),
        sending: true,
        sendError: null,
      ),
    );
    try {
      final service = await ref.read(messageServiceProvider.future);
      final sent = await service.sendWhisperText(
        talkerId: chatKey.talkerId,
        text: trimmed,
        senderUid: senderUid ?? (effectiveSenderUid > 0 ? effectiveSenderUid : null),
        sessionType: chatKey.sessionType,
      );
      if (!ref.mounted) {
        _settleSend();
        return true;
      }
      final remainingSends = _settleSend();
      final latest = state.asData?.value ?? current;
      final nextMessages = _mergeMessages(
        latest.messages,
        [sent],
        replacingClientMsgId: pending.clientMsgId,
      );
      state = AsyncData(
        latest.copyWith(
          messages: nextMessages,
          sending: remainingSends > 0,
          sendError: null,
        ),
      );
      final confirmed = nextMessages.lastWhere(
        (m) =>
            !_isLocalPendingMessage(m) &&
            ((sent.msgKey > 0 && m.msgKey == sent.msgKey) ||
                m.clientMsgId == pending.clientMsgId),
        orElse: () => sent,
      );
      ref
          .read(whisperSessionsProvider.notifier)
          .applySentMessage(
            chatKey.talkerId,
            confirmed,
            fallbackSession: fallbackSession,
          );
      return true;
    } catch (err) {
      final remainingSends = _settleSend();
      if (!ref.mounted) return false;
      final latest = state.asData?.value ?? current;
      final nextMessages = [
        for (final item in latest.messages)
          if (!(_isLocalPendingMessage(item) &&
              item.clientMsgId == pending.clientMsgId))
            item,
      ];
      state = AsyncData(
        latest.copyWith(
          messages: nextMessages,
          sending: remainingSends > 0,
          sendError: '发送失败：${err.toString()}',
        ),
      );
      return false;
    }
  }

  int _settleSend() {
    if (_inFlightSends > 0) _inFlightSends--;
    return _inFlightSends;
  }

  WhisperMessage _createPendingMessage(
    List<WhisperMessage> messages, {
    required String text,
    required int senderUid,
  }) {
    var maxSeqno = 0;
    var maxLocalOrder = 0;
    for (final message in messages) {
      if (message.msgSeqno > maxSeqno) maxSeqno = message.msgSeqno;
      if (message.localOrder > maxLocalOrder) {
        maxLocalOrder = message.localOrder;
      }
    }
    if (_localOrderCounter < maxLocalOrder) {
      _localOrderCounter = maxLocalOrder;
    }
    final localOrder = ++_localOrderCounter;
    final now = DateTime.now();
    final unixSeconds = now.millisecondsSinceEpoch ~/ 1000;
    final clientMsgId =
        'local-${now.microsecondsSinceEpoch}-${++_localClientCounter}';
    return WhisperMessage(
      msgKey: 0,
      msgSeqno: maxSeqno + 1,
      senderUid: senderUid,
      receiverId: chatKey.talkerId,
      msgType: 1,
      timestamp: DateTime.fromMillisecondsSinceEpoch(unixSeconds * 1000),
      displayText: text,
      isPending: true,
      isLocalPending: true,
      clientMsgId: clientMsgId,
      localCreatedAt: now,
      localOrder: localOrder,
    );
  }

  Future<void> recallMessage(WhisperMessage message, {int? senderUid}) async {
    final current = state.asData?.value;
    if (current == null || message.isRecalled || message.msgKey <= 0) return;
    final service = await ref.read(messageServiceProvider.future);
    await service.recallWhisperMessage(
      talkerId: chatKey.talkerId,
      targetMsgKey: message.msgKey,
      senderUid: senderUid,
      sessionType: chatKey.sessionType,
    );
    if (!ref.mounted) return;
    final latest = state.asData?.value ?? current;
    final recalled = message.asRecalled();
    final updated = [
      for (final item in latest.messages)
        if (item.msgKey == message.msgKey) recalled else item,
    ]..sort(_compareMessage);
    state = AsyncData(latest.copyWith(messages: updated));
    ref
        .read(whisperSessionsProvider.notifier)
        .applyRecalledMessage(chatKey.talkerId, recalled);
  }
}

bool _isLocalPendingMessage(WhisperMessage message) =>
    isLocalPendingWhisper(message);

/// Canonical old -> new message order shared by initial load, optimistic
/// insertion, polling, older-page merge and send confirmation.
int _compareMessage(WhisperMessage a, WhisperMessage b) =>
    compareWhisperMessages(a, b);

bool _contentMatchesServer(WhisperMessage local, WhisperMessage server) {
  if (_isLocalPendingMessage(server)) return false;
  if (local.msgType != server.msgType ||
      local.displayText != server.displayText) {
    return false;
  }
  if (local.senderUid > 0 &&
      server.senderUid > 0 &&
      local.senderUid != server.senderUid) {
    return false;
  }
  return local.timestamp.difference(server.timestamp).abs() <=
      const Duration(seconds: 10);
}

bool _pendingMatchesServer(WhisperMessage pending, WhisperMessage server) {
  if (!_isLocalPendingMessage(pending)) return false;
  return _contentMatchesServer(pending, server);
}

/// Merges message batches into the canonical old -> new order. Server messages
/// replace local pending entries in place (matching by msg_key first, then by
/// sender/content/time proximity), and later syncs keep the original
/// clientMsgId so the list key and bubble element remain stable.
List<WhisperMessage> _mergeMessages(
  List<WhisperMessage> existing,
  List<WhisperMessage> incoming, {
  String? replacingClientMsgId,
}) {
  final result = List<WhisperMessage>.from(existing);
  for (final raw in incoming) {
    if (_isLocalPendingMessage(raw)) {
      var pendingIndex = -1;
      if (raw.clientMsgId.isNotEmpty) {
        pendingIndex = result.indexWhere(
          (m) =>
              _isLocalPendingMessage(m) && m.clientMsgId == raw.clientMsgId,
        );
      } else if (raw.localOrder > 0) {
        pendingIndex = result.indexWhere(
          (m) => _isLocalPendingMessage(m) && m.localOrder == raw.localOrder,
        );
      }
      if (pendingIndex >= 0) {
        result[pendingIndex] = raw;
      } else {
        result.add(raw);
      }
      continue;
    }

    var serverIndex = -1;
    if (raw.msgKey > 0) {
      serverIndex = result.indexWhere(
        (m) => !_isLocalPendingMessage(m) && m.msgKey == raw.msgKey,
      );
    } else if (raw.msgSeqno > 0) {
      serverIndex = result.indexWhere(
        (m) =>
            !_isLocalPendingMessage(m) &&
            m.msgKey <= 0 &&
            m.msgSeqno == raw.msgSeqno &&
            m.senderUid == raw.senderUid &&
            m.displayText == raw.displayText,
      );
    }
    if (serverIndex < 0 &&
        replacingClientMsgId != null &&
        replacingClientMsgId.isNotEmpty) {
      serverIndex = result.indexWhere(
        (m) =>
            !_isLocalPendingMessage(m) &&
            m.clientMsgId == replacingClientMsgId,
      );
    }

    var pendingIndex = -1;
    if (replacingClientMsgId != null && replacingClientMsgId.isNotEmpty) {
      pendingIndex = result.indexWhere(
        (m) =>
            _isLocalPendingMessage(m) &&
            m.clientMsgId == replacingClientMsgId,
      );
    } else if (serverIndex < 0) {
      pendingIndex = result.indexWhere(
        (m) => _isLocalPendingMessage(m) && _pendingMatchesServer(m, raw),
      );
    }

    if (serverIndex < 0 && pendingIndex < 0) {
      if (raw.msgKey <= 0 && raw.msgSeqno <= 0) {
        serverIndex = result.indexWhere(
          (m) =>
              !_isLocalPendingMessage(m) &&
              m.msgKey <= 0 &&
              m.msgSeqno <= 0 &&
              _contentMatchesServer(m, raw),
        );
      } else if (replacingClientMsgId == null ||
          replacingClientMsgId.isEmpty) {
        // A provisional send response may have used a fallback msgKey while
        // the fetched row carries the authoritative key/seqno. Merge by
        // content/time only when there is no local pending entry to consume.
        serverIndex = result.indexWhere(
          (m) =>
              !_isLocalPendingMessage(m) &&
              m.clientMsgId.isNotEmpty &&
              _contentMatchesServer(m, raw),
        );
      }
    }

    final existingServer = serverIndex >= 0 ? result[serverIndex] : null;
    final existingPending = pendingIndex >= 0 ? result[pendingIndex] : null;
    final preservedClientMsgId =
        existingPending?.clientMsgId.isNotEmpty == true
        ? existingPending!.clientMsgId
        : existingServer != null && existingServer.clientMsgId.isNotEmpty
        ? existingServer.clientMsgId
        : raw.clientMsgId;
    final preservedOrder =
        existingPending?.localOrder ?? existingServer?.localOrder ?? raw.localOrder;
    final preservedCreatedAt =
        existingPending?.localCreatedAt ??
        existingServer?.localCreatedAt ??
        raw.localCreatedAt;

    final confirmed = raw.copyWith(
      msgKey: raw.msgKey > 0 ? raw.msgKey : (existingServer?.msgKey ?? raw.msgKey),
      msgSeqno: raw.msgSeqno > 0
          ? raw.msgSeqno
          : (existingServer?.msgSeqno ?? raw.msgSeqno),
      clientMsgId: preservedClientMsgId,
      localOrder: preservedOrder,
      localCreatedAt: preservedCreatedAt,
      isPending: false,
      isLocalPending: false,
    );

    if (pendingIndex >= 0 && pendingIndex != serverIndex) {
      result.removeAt(pendingIndex);
      if (serverIndex >= 0 && pendingIndex < serverIndex) serverIndex--;
    }
    if (serverIndex >= 0) {
      result[serverIndex] = confirmed;
    } else {
      result.add(confirmed);
    }
  }
  result.sort(_compareMessage);
  return result;
}

int _lastConfirmedSeqno(List<WhisperMessage> messages) {
  for (var i = messages.length - 1; i >= 0; i--) {
    final message = messages[i];
    if (!_isLocalPendingMessage(message) && message.msgSeqno > 0) {
      return message.msgSeqno;
    }
  }
  return 0;
}

bool _sameWhisperMessages(List<WhisperMessage> a, List<WhisperMessage> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].msgKey != b[i].msgKey ||
        a[i].msgSeqno != b[i].msgSeqno ||
        a[i].isRecalled != b[i].isRecalled ||
        a[i].msgStatus != b[i].msgStatus ||
        a[i].isPending != b[i].isPending ||
        a[i].isLocalPending != b[i].isLocalPending ||
        a[i].clientMsgId != b[i].clientMsgId ||
        a[i].displayText != b[i].displayText ||
        a[i].timestamp != b[i].timestamp) {
      return false;
    }
  }
  return true;
}