import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bilipure/core/constants/api_constants.dart';
import 'package:bilipure/core/message/message_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/message_models.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/app_providers.dart';
import 'package:bilipure/providers/message_provider.dart';
import 'package:bilipure/ui/pages/messages/messages_page.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _StubAccountController extends AccountController {
  _StubAccountController(this._initial);

  final Account? _initial;

  @override
  Future<Account?> build() async => _initial;
}

class _SentWhisperRequest {
  _SentWhisperRequest({
    required this.text,
    required this.timestamp,
    required this.senderUid,
    required this.receiverId,
    required this.msgKey,
    required this.gate,
  });

  final String text;
  final int timestamp;
  final int senderUid;
  final int receiverId;
  final int msgKey;
  final Completer<void> gate;
}

class _WhisperOptimisticAdapter implements HttpClientAdapter {
  final serverMessages = <Map<String, Object?>>[];
  final olderMessages = <Map<String, Object?>>[];
  final sentRequests = <_SentWhisperRequest>[];
  final recalledMsgKeys = <String>[];
  final sentTexts = <String>[];
  bool holdSends = false;
  bool includeSendSeqno = true;
  bool hasMore = false;
  int nextMsgKey = 1000;
  int nextSeqno = 101;
  int sessionFetches = 0;

  void releaseNextSend() {
    for (final request in sentRequests) {
      if (!request.gate.isCompleted) {
        request.gate.complete();
        return;
      }
    }
  }

  void releaseAllSends() {
    for (final request in sentRequests) {
      if (!request.gate.isCompleted) request.gate.complete();
    }
  }

  Map<String, Object?> serverRow({
    required int msgKey,
    required int msgSeqno,
    required String text,
    required int senderUid,
    required int receiverId,
    required int timestampSeconds,
  }) => {
    'msg_key': msgKey,
    'msg_seqno': msgSeqno,
    'sender_uid': senderUid,
    'receiver_id': receiverId,
    'msg_type': 1,
    'timestamp': timestampSeconds,
    'content': jsonEncode({'content': text}),
  };

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) async {
    var bodyText = '';
    if (body != null) {
      final chunks = await body.toList();
      bodyText = utf8.decode(chunks.expand((e) => e).toList());
    }
    final headers = <String, List<String>>{
      Headers.contentTypeHeader: ['application/json'],
    };
    final path = options.uri.path;

    if (path == ApiConstants.fingerprint) {
      return _json({
        'code': 0,
        'data': {'b_3': 'BUVID3', 'b_4': 'BUVID4'},
      }, headers);
    }
    if (path == ApiConstants.navigation) {
      return _json({
        'code': 0,
        'data': {
          'isLogin': true,
          'wbi_img': {
            'img_url':
                'https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png',
            'sub_url':
                'https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png',
          },
        },
      }, headers);
    }
    if (path == ApiConstants.msgUnread) {
      return _json({
        'code': 0,
        'data': {'reply': 0, 'at': 0, 'like': 0, 'sys_msg': 0},
      }, headers);
    }
    if (path == '/session_svr/v1/session_svr/single_unread') {
      return _json({
        'code': 0,
        'data': {'unfollow_unread': 0, 'follow_unread': 0},
      }, headers);
    }
    if (path == '/session_svr/v1/session_svr/get_sessions') {
      final lastMsg = serverMessages.isNotEmpty
          ? serverMessages.last
          : serverRow(
              msgKey: 900,
              msgSeqno: 100,
              text: '03-30',
              senderUid: 888,
              receiverId: 123,
              timestampSeconds: 1700000000,
            );
      return _json({
        'code': 0,
        'data': {
          'has_more': 0,
          'session_list': [
            {
              'talker_id': 888,
              'session_type': 1,
              'unread_count': 0,
              'max_seqno': 100,
              'ack_seqno': 100,
              'session_ts': 1700000500000000,
              'last_msg': lastMsg,
            },
          ],
        },
      }, headers);
    }
    if (path == '/account/v1/user/cards') {
      return _json({
        'code': 0,
        'data': [
          {'mid': 888, 'name': '测试好友', 'face': ''},
        ],
      }, headers);
    }
    if (path == ApiConstants.searchType) {
      return _json({
        'code': 0,
        'data': {'result': []},
      }, headers);
    }
    if (path == '/svr_sync/v1/svr_sync/fetch_session_msgs') {
      sessionFetches++;
      final endSeqno = options.uri.queryParameters['end_seqno'];
      if (endSeqno != null && olderMessages.isNotEmpty) {
        return _json({
          'code': 0,
          'data': {
            'has_more': 0,
            'min_seqno': 50,
            'messages': olderMessages,
          },
        }, headers);
      }
      return _json({
        'code': 0,
        'data': {
          'has_more': hasMore ? 1 : 0,
          'min_seqno': 100,
          'messages': serverMessages,
        },
      }, headers);
    }
    if (path == '/session_svr/v1/session_svr/update_ack') {
      return _json({'code': 0, 'data': {}}, headers);
    }
    if (path == '/session_svr/v1/session_svr/remove_session') {
      return _json({'code': 0, 'data': {}}, headers);
    }
    if (path == '/web_im/v1/web_im/send_msg') {
      final params = Uri.splitQueryString(bodyText);
      if (params['msg[msg_type]'] == '5') {
        recalledMsgKeys.add(params['msg[content]'] ?? '');
        return _json({
          'code': 0,
          'data': {'msg_key': 9000},
        }, headers);
      }
      final payload = jsonDecode(params['msg[content]']!) as Map<String, dynamic>;
      final text = payload['content'] as String;
      final timestamp = int.parse(params['msg[timestamp]']!);
      final senderUid = int.parse(params['msg[sender_uid]']!);
      final receiverId = int.parse(params['msg[receiver_id]']!);
      final msgKey = nextMsgKey++;
      final gate = Completer<void>();
      final request = _SentWhisperRequest(
        text: text,
        timestamp: timestamp,
        senderUid: senderUid,
        receiverId: receiverId,
        msgKey: msgKey,
        gate: gate,
      );
      sentRequests.add(request);
      sentTexts.add(text);
      if (holdSends) await gate.future;
      final data = <String, Object?>{'msg_key': msgKey};
      if (includeSendSeqno) data['msg_seqno'] = nextSeqno++;
      return _json({'code': 0, 'data': data}, headers);
    }
    return _json({'code': 0, 'data': {}}, headers);
  }

  ResponseBody _json(
    Map<String, Object?> data,
    Map<String, List<String>> headers,
  ) => ResponseBody.fromString(jsonEncode(data), 200, headers: headers);

  @override
  void close({bool force = false}) {}
}

void main() {
  const testAccount = Account(
    mid: 123,
    name: '测试用户',
    avatarUrl: '',
    vip: VipInfo(type: 2, status: 1),
  );
  const chatKey = (talkerId: 888, sessionType: 1);

  late _WhisperOptimisticAdapter adapter;
  late BiliDioClient client;
  late MessageService service;

  setUp(() async {
    adapter = _WhisperOptimisticAdapter();
    final jar = CookieJar();
    await jar.saveFromResponse(Uri.https('api.bilibili.com'), [
      Cookie('SESSDATA', 'sess_1')..domain = '.bilibili.com',
      Cookie('bili_jct', 'csrf_1')..domain = '.bilibili.com',
      Cookie('DedeUserID', '123')..domain = '.bilibili.com',
    ]);
    client = BiliDioClient(cookies: CookieService(jar), adapter: adapter);
    service = MessageService(client);
  });

  tearDown(() => client.close());

  Future<void> waitForSentRequests(int count) async {
    for (var i = 0; i < 200 && adapter.sentRequests.length < count; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    expect(adapter.sentRequests.length, greaterThanOrEqualTo(count));
  }

  test('shared comparator puts pending after history and orders by localOrder', () {
    final base = DateTime.fromMillisecondsSinceEpoch(1700000000 * 1000);
    final old = WhisperMessage(
      msgKey: 1,
      msgSeqno: 999,
      senderUid: 888,
      receiverId: 123,
      msgType: 1,
      timestamp: base,
      displayText: 'history',
    );
    final pending1 = WhisperMessage(
      msgKey: 0,
      msgSeqno: 1000,
      senderUid: 123,
      receiverId: 888,
      msgType: 1,
      timestamp: base.add(const Duration(seconds: 1)),
      displayText: 'pending1',
      isPending: true,
      isLocalPending: true,
      clientMsgId: 'local-1',
      localCreatedAt: base.add(const Duration(milliseconds: 1)),
      localOrder: 1,
    );
    final pending2 = pending1.copyWith(
      displayText: 'pending2',
      clientMsgId: 'local-2',
      localCreatedAt: base.add(const Duration(milliseconds: 2)),
      localOrder: 2,
    );
    final sorted = [pending2, old, pending1]..sort(compareWhisperMessages);
    expect(
      sorted.map((m) => m.displayText),
      ['history', 'pending1', 'pending2'],
    );
  });

  ProviderContainer createContainer() {
    final container = ProviderContainer(
      overrides: [
        biliClientProvider.overrideWith((ref) async => client),
        messageServiceProvider.overrideWith((ref) async => service),
        accountProvider.overrideWith(
          () => _StubAccountController(testAccount),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  test(
    'optimistic sends stay at tail and replace in place after response and sync',
    () async {
      final nowSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      adapter.serverMessages.add(
        adapter.serverRow(
          msgKey: 900,
          msgSeqno: 100,
          text: '03-30',
          senderUid: 888,
          receiverId: 123,
          timestampSeconds: nowSeconds - 300,
        ),
      );
      final container = createContainer();
      final provider = whisperChatProvider(chatKey);
      final keepAlive = container.listen(provider, (_, _) {});
      addTearDown(keepAlive.close);
      await container.read(provider.future);
      final controller = container.read(provider.notifier);

      adapter
        ..holdSends = true
        ..includeSendSeqno = false;
      final first = controller.sendText('临时消息1', senderUid: 123);
      var messages = container.read(provider).requireValue.messages;
      expect(messages.map((m) => m.displayText), ['03-30', '临时消息1']);
      final pending1 = messages[1];
      expect(pending1.isLocalPending, isTrue);
      expect(pending1.isPending, isTrue);
      expect(pending1.clientMsgId, isNotEmpty);
      expect(pending1.msgSeqno, greaterThan(100));
      expect(pending1.timestamp.millisecondsSinceEpoch % 1000, 0);
      expect(pending1.localOrder, greaterThan(0));

      final second = controller.sendText('临时消息2', senderUid: 123);
      messages = container.read(provider).requireValue.messages;
      expect(
        messages.map((m) => m.displayText),
        ['03-30', '临时消息1', '临时消息2'],
      );
      final pending2 = messages[2];
      expect(pending2.clientMsgId, isNot(pending1.clientMsgId));
      expect(pending2.msgSeqno, greaterThan(pending1.msgSeqno));
      expect(pending2.localOrder, greaterThan(pending1.localOrder));

      await waitForSentRequests(2);
      adapter.releaseNextSend();
      await first;
      messages = container.read(provider).requireValue.messages;
      expect(
        messages.map((m) => m.displayText),
        ['03-30', '临时消息1', '临时消息2'],
      );
      expect(messages[1].isLocalPending, isFalse);
      expect(messages[1].clientMsgId, pending1.clientMsgId);
      expect(messages[1].msgKey, adapter.sentRequests[0].msgKey);
      expect(messages[2].isLocalPending, isTrue);

      adapter.releaseNextSend();
      await second;
      messages = container.read(provider).requireValue.messages;
      expect(
        messages.map((m) => m.displayText),
        ['03-30', '临时消息1', '临时消息2'],
      );
      expect(messages.every((m) => !m.isLocalPending), isTrue);
      expect(messages[1].clientMsgId, pending1.clientMsgId);
      expect(messages[2].clientMsgId, pending2.clientMsgId);
      expect(messages[1].msgKey, adapter.sentRequests[0].msgKey);
      expect(messages[2].msgKey, adapter.sentRequests[1].msgKey);

      // Poll sync returns the authoritative rows without clientMsgId and with
      // the full server seqnos; existing entries must be updated in place.
      adapter.serverMessages
        ..clear()
        ..addAll([
          adapter.serverRow(
            msgKey: 900,
            msgSeqno: 100,
            text: '03-30',
            senderUid: 888,
            receiverId: 123,
            timestampSeconds: nowSeconds - 300,
          ),
          adapter.serverRow(
            msgKey: adapter.sentRequests[0].msgKey,
            msgSeqno: 101,
            text: '临时消息1',
            senderUid: 123,
            receiverId: 888,
            timestampSeconds: adapter.sentRequests[0].timestamp,
          ),
          adapter.serverRow(
            msgKey: adapter.sentRequests[1].msgKey,
            msgSeqno: 102,
            text: '临时消息2',
            senderUid: 123,
            receiverId: 888,
            timestampSeconds: adapter.sentRequests[1].timestamp,
          ),
        ]);
      await controller.pollLatest();
      messages = container.read(provider).requireValue.messages;
      expect(messages.length, 3);
      expect(
        messages.map((m) => m.displayText),
        ['03-30', '临时消息1', '临时消息2'],
      );
      expect(messages[1].clientMsgId, pending1.clientMsgId);
      expect(messages[2].clientMsgId, pending2.clientMsgId);
      expect(messages[1].msgSeqno, 101);
      expect(messages[2].msgSeqno, 102);
    },
  );

  test(
    'polling replaces matching local pending before send response without duplicates',
    () async {
      final nowSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      adapter.serverMessages.add(
        adapter.serverRow(
          msgKey: 900,
          msgSeqno: 100,
          text: '03-30',
          senderUid: 888,
          receiverId: 123,
          timestampSeconds: nowSeconds - 300,
        ),
      );
      final container = createContainer();
      final provider = whisperChatProvider(chatKey);
      final keepAlive = container.listen(provider, (_, _) {});
      addTearDown(keepAlive.close);
      await container.read(provider.future);
      final controller = container.read(provider.notifier);

      adapter
        ..holdSends = true
        ..includeSendSeqno = false
        ..nextMsgKey = 2001;
      final sendFuture = controller.sendText('轮询去重', senderUid: 123);
      final pending = container.read(provider).requireValue.messages.last;
      expect(pending.isLocalPending, isTrue);
      expect(pending.clientMsgId, isNotEmpty);
      await waitForSentRequests(1);
      final request = adapter.sentRequests.single;

      // Poll pulls the persisted echo before send_msg returns.
      adapter.serverMessages.add(
        adapter.serverRow(
          msgKey: request.msgKey,
          msgSeqno: 101,
          text: request.text,
          senderUid: request.senderUid,
          receiverId: request.receiverId,
          timestampSeconds: request.timestamp,
        ),
      );
      await controller.pollLatest();
      var messages = container.read(provider).requireValue.messages;
      expect(messages.map((m) => m.displayText), ['03-30', '轮询去重']);
      expect(messages.last.isLocalPending, isFalse);
      expect(messages.last.msgKey, request.msgKey);
      expect(messages.last.msgSeqno, 101);
      expect(messages.last.clientMsgId, pending.clientMsgId);

      adapter.releaseNextSend();
      await sendFuture;
      messages = container.read(provider).requireValue.messages;
      expect(messages.length, 2);
      expect(messages.map((m) => m.displayText), ['03-30', '轮询去重']);
      expect(messages.last.clientMsgId, pending.clientMsgId);

      await controller.pollLatest();
      messages = container.read(provider).requireValue.messages;
      expect(messages.length, 2);
      expect(messages.map((m) => m.displayText), ['03-30', '轮询去重']);
    },
  );

  test('loading older history keeps the canonical ascending order', () async {
    final nowSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    adapter
      ..hasMore = true
      ..serverMessages.add(
        adapter.serverRow(
          msgKey: 900,
          msgSeqno: 100,
          text: '03-30',
          senderUid: 888,
          receiverId: 123,
          timestampSeconds: nowSeconds - 300,
        ),
      )
      ..olderMessages.add(
        adapter.serverRow(
          msgKey: 800,
          msgSeqno: 50,
          text: '更早消息',
          senderUid: 888,
          receiverId: 123,
          timestampSeconds: nowSeconds - 900,
        ),
      );
    final container = createContainer();
    final provider = whisperChatProvider(chatKey);
    final keepAlive = container.listen(provider, (_, _) {});
    addTearDown(keepAlive.close);
    await container.read(provider.future);
    await container.read(provider.notifier).loadOlder();
    final messages = container.read(provider).requireValue.messages;
    expect(messages.map((m) => m.displayText), ['更早消息', '03-30']);
  });

  testWidgets(
    'widget test: consecutive optimistic sends stay at bottom and recall cleanly',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final nowSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      for (var i = 0; i < 11; i++) {
        adapter.serverMessages.add(
          adapter.serverRow(
            msgKey: 800 + i,
            msgSeqno: 89 + i,
            text: '旧消息 $i',
            senderUid: 888,
            receiverId: 123,
            timestampSeconds: nowSeconds - 900 + i * 10,
          ),
        );
      }
      adapter.serverMessages.add(
        adapter.serverRow(
          msgKey: 900,
          msgSeqno: 100,
          text: '03-30',
          senderUid: 888,
          receiverId: 123,
          timestampSeconds: nowSeconds - 300,
        ),
      );
      adapter.holdSends = true;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            biliClientProvider.overrideWith((ref) async => client),
            messageServiceProvider.overrideWith((ref) async => service),
            accountProvider.overrideWith(
              () => _StubAccountController(testAccount),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: MessagesPage(initialCategory: MessageCategory.whisper),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final listFinder = find.byKey(const Key('whisper-message-list'));
      expect(listFinder, findsOneWidget);
      final scrollable = tester.state<ScrollableState>(
        find
            .descendant(of: listFinder, matching: find.byType(Scrollable))
            .first,
      );
      // Scroll away from the live tail to verify sending snaps back smoothly.
      await tester.drag(listFinder, const Offset(0, 240));
      await tester.pump();
      expect(scrollable.position.pixels, greaterThan(0));

      Finder bubbleText(String text) => find.descendant(
        of: listFinder,
        matching: find.text(text),
      );
      final composer = find.byKey(const Key('whisper-composer-input'));
      final sendButton = find.byKey(const Key('whisper-send-button'));
      await tester.enterText(composer, '连续一');
      await tester.pump();
      await tester.tap(sendButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      await tester.pump(const Duration(milliseconds: 220));
      expect(scrollable.position.pixels, closeTo(0, 0.5));

      await tester.enterText(composer, '连续二');
      await tester.pump();
      await tester.tap(sendButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      await tester.pump(const Duration(milliseconds: 220));

      expect(scrollable.position.pixels, closeTo(0, 0.5));
      expect(bubbleText('连续一'), findsOneWidget);
      expect(bubbleText('连续二'), findsOneWidget);
      final oldY = tester.getCenter(bubbleText('03-30')).dy;
      final firstY = tester.getCenter(bubbleText('连续一')).dy;
      final secondY = tester.getCenter(bubbleText('连续二')).dy;
      expect(firstY, greaterThan(oldY));
      expect(secondY, greaterThan(firstY));

      for (var i = 0; i < 50 && adapter.sentRequests.length < 2; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(adapter.sentRequests.length, 2);
      adapter.releaseAllSends();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(bubbleText('连续一'), findsOneWidget);
      expect(bubbleText('连续二'), findsOneWidget);
      expect(bubbleText('03-30'), findsOneWidget);
      expect(
        tester.getCenter(bubbleText('连续一')).dy,
        greaterThan(tester.getCenter(bubbleText('03-30')).dy),
      );
      expect(
        tester.getCenter(bubbleText('连续二')).dy,
        greaterThan(tester.getCenter(bubbleText('连续一')).dy),
      );

      // Recall both freshly confirmed messages through the real context menu.
      for (final text in ['连续一', '连续二']) {
        await tester.tap(bubbleText(text), buttons: kSecondaryButton);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        await tester.tap(find.text('撤回消息'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));
      }
      expect(adapter.recalledMsgKeys.length, 2);
      expect(bubbleText('[该消息已撤回]'), findsNWidgets(2));

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 50));
    },
  );
}
