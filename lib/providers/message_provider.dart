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
        lastSeqno: message.msgSeqno,
        sessionTimestamp: message.timestamp,
        unreadCount: 0,
      );
      state = AsyncData(current.copyWith(sessions: [created, ...current.sessions]));
      return;
    }

    final session = current.sessions[index].copyWith(
      lastMsg: message,
      lastSeqno: message.msgSeqno,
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

  @override
  Future<WhisperChatState> build() async {
    final token = CancelToken();
    ref.onDispose(token.cancel);

    final timer = Timer.periodic(const Duration(seconds: 9), (_) {
      unawaited(pollLatest());
    });
    ref.onDispose(timer.cancel);

    final service = await ref.watch(messageServiceProvider.future);
    final res = await service.fetchSessionMessages(
      talkerId: chatKey.talkerId,
      sessionType: chatKey.sessionType,
      cancelToken: token,
    );

    if (res.messages.isNotEmpty) {
      final lastSeq = res.messages.last.msgSeqno;
      Future.microtask(() {
        if (ref.mounted) {
          unawaited(
            ref
                .read(whisperSessionsProvider.notifier)
                .markSessionRead(chatKey.talkerId, seqnoOverride: lastSeq),
          );
        }
      });
    }

    return WhisperChatState(
      messages: res.messages,
      hasMore: res.hasMore,
      minSeqno: res.minSeqno,
    );
  }

  Future<void> pollLatest() async {
    final current = state.asData?.value;
    if (current == null || current.sending || !ref.mounted) return;
    try {
      final service = await ref.read(messageServiceProvider.future);
      final latest = await service.fetchSessionMessages(
        talkerId: chatKey.talkerId,
        sessionType: chatKey.sessionType,
      );
      if (!ref.mounted) return;
      final merged = _mergeMessages(current.messages, latest.messages);
      if (!_sameWhisperMessages(current.messages, merged)) {
        state = AsyncData(current.copyWith(messages: merged));
        if (merged.isNotEmpty) {
          unawaited(
            ref
                .read(whisperSessionsProvider.notifier)
                .markSessionRead(
                  chatKey.talkerId,
                  seqnoOverride: merged.last.msgSeqno,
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
      state = AsyncData(
        current.copyWith(
          messages: _mergeMessages(older.messages, current.messages),
          hasMore: older.hasMore,
          minSeqno: older.minSeqno,
          loadingOlder: false,
        ),
      );
    } catch (_) {
      if (ref.mounted) state = AsyncData(current.copyWith(loadingOlder: false));
    }
  }

  Future<bool> sendText(
    String text, {
    int? senderUid,
    WhisperSession? fallbackSession,
  }) async {
    final trimmed = text.trim();
    final current = state.asData?.value;
    if (trimmed.isEmpty || current == null || current.sending) return false;

    state = AsyncData(current.copyWith(sending: true, sendError: null));
    try {
      final service = await ref.read(messageServiceProvider.future);
      final sent = await service.sendWhisperText(
        talkerId: chatKey.talkerId,
        text: trimmed,
        senderUid: senderUid,
        sessionType: chatKey.sessionType,
      );
      if (!ref.mounted) return true;
      final nextMessages = _mergeMessages(current.messages, [sent]);
      state = AsyncData(current.copyWith(messages: nextMessages, sending: false));
      ref
          .read(whisperSessionsProvider.notifier)
          .applySentMessage(
            chatKey.talkerId,
            sent,
            fallbackSession: fallbackSession,
          );
      return true;
    } catch (err) {
      if (!ref.mounted) return false;
      state = AsyncData(
        current.copyWith(
          sending: false,
          sendError: '发送失败：${err.toString()}',
        ),
      );
      return false;
    }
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
    final recalled = message.asRecalled();
    final updated = [
      for (final item in current.messages)
        if (item.msgKey == message.msgKey) recalled else item,
    ];
    state = AsyncData(current.copyWith(messages: updated));
    ref
        .read(whisperSessionsProvider.notifier)
        .applyRecalledMessage(chatKey.talkerId, recalled);
  }
}

List<WhisperMessage> _mergeMessages(
  List<WhisperMessage> a,
  List<WhisperMessage> b,
) {
  final byKey = <int, WhisperMessage>{};
  for (final msg in a) {
    byKey[msg.msgKey > 0 ? msg.msgKey : msg.msgSeqno] = msg;
  }
  for (final msg in b) {
    byKey[msg.msgKey > 0 ? msg.msgKey : msg.msgSeqno] = msg;
  }
  final merged = byKey.values.toList();
  merged.sort((x, y) {
    final bySeq = x.msgSeqno.compareTo(y.msgSeqno);
    if (bySeq != 0) return bySeq;
    return x.timestamp.compareTo(y.timestamp);
  });
  return merged;
}

bool _sameWhisperMessages(List<WhisperMessage> a, List<WhisperMessage> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].msgKey != b[i].msgKey ||
        a[i].msgSeqno != b[i].msgSeqno ||
        a[i].isRecalled != b[i].isRecalled ||
        a[i].msgStatus != b[i].msgStatus) {
      return false;
    }
  }
  return true;
}
