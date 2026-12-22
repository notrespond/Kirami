import 'dart:async';
import 'dart:convert';

import 'package:bilipure/core/constants/api_constants.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/message_models.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/app_providers.dart';
import 'package:bilipure/ui/pages/messages/messages_page.dart';
import 'package:bilipure/ui/shell/window_title_bar.dart';
import 'package:bilipure/ui/widgets/bili_network_image.dart';
import 'package:bilipure/ui/widgets/kirami_refresh_button.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _StubAccountController extends AccountController {
  _StubAccountController(this._initial);

  final Account? _initial;

  @override
  Future<Account?> build() async => _initial;
}

class _UiMessageAdapter implements HttpClientAdapter {
  final sentTexts = <String>[];
  final recalledMsgKeys = <String>[];
  final removedTalkerIds = <String>[];
  final searchedKeywords = <String>[];
  int replyFetches = 0;
  int sessionFetches = 0;
  bool includeSearchFixtureSessions = false;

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
        'data': {'reply': 2, 'at': 1, 'like': 0, 'sys_msg': 1},
      }, headers);
    }
    if (path == '/session_svr/v1/session_svr/single_unread') {
      return _json({
        'code': 0,
        'data': {'unfollow_unread': 1, 'follow_unread': 2},
      }, headers);
    }
    if (path == ApiConstants.msgReply) {
      replyFetches++;
      return _json({
        'code': 0,
        'data': {
          'last_view_at': 1700000100,
          'cursor': {'id': 9001, 'time': 1700000050, 'is_end': true},
          'items': [
            {
              'id': 9002,
              'reply_time': 1700000200,
              'user': {'mid': 222, 'nickname': '路人甲'},
              'item': {
                'title': '测试视频标题',
                'source_content': '未读的新评论',
                'target_reply_content': '我的原评论',
                'uri': 'https://www.bilibili.com/video/BV1xx411c7mD',
              },
            },
            {
              'id': 9001,
              'reply_time': 1700000050,
              'user': {'mid': 333, 'nickname': '路人乙'},
              'item': {
                'title': '旧视频',
                'source_content': '已读的旧评论',
              },
            },
          ],
        },
      }, headers);
    }
    if (path == '/x/sys-msg/query_user_notify') {
      return _json({
        'code': 0,
        'data': [
          {
            'id': 11,
            'cursor': 1011,
            'title': '功能更新公告',
            'content':
                '查看 #[活动中心](https://www.bilibili.com/blackboard/test.html)#',
            'time_at': '2026-12-01 12:00:00',
          },
        ],
      }, headers);
    }
    if (path == '/session_svr/v1/session_svr/get_sessions') {
      sessionFetches++;
      return _json({
        'code': 0,
        'data': {
          'has_more': 0,
          'session_list': [
            {
              'talker_id': 888,
              'session_type': 1,
              'unread_count': 3,
              'max_seqno': 50,
              'ack_seqno': 47,
              'session_ts': 1700000500000000,
              'last_msg': {
                'msg_key': 1001,
                'msg_seqno': 50,
                'sender_uid': 888,
                'receiver_id': 123,
                'msg_type': 1,
                'timestamp': 1700000500,
                'content': '{"content":"你好，在吗？"}',
              },
            },
            if (includeSearchFixtureSessions)
              {
                'talker_id': 7742,
                'session_type': 1,
                'unread_count': 0,
                'max_seqno': 12,
                'ack_seqno': 12,
                'session_ts': 1700000400000000,
                'last_msg': {
                  'msg_key': 1010,
                  'msg_seqno': 12,
                  'sender_uid': 7742,
                  'receiver_id': 123,
                  'msg_type': 1,
                  'timestamp': 1700000400,
                  'content': '{"content":"Beta Preview Message"}',
                },
              },
          ],
        },
      }, headers);
    }
    if (path == '/account/v1/user/cards') {
      final uids = options.uri.queryParameters['uids'] ?? '';
      final list = <Map<String, Object?>>[
        {'mid': 888, 'name': '客服小助手', 'face': ''},
        if (includeSearchFixtureSessions)
          {'mid': 7742, 'name': 'Alpha好友', 'face': ''},
        if (uids == '9999') {'mid': 9999, 'name': 'UID直达新朋友', 'face': ''},
      ];
      return _json({'code': 0, 'data': list}, headers);
    }
    if (path == ApiConstants.searchType) {
      final kw = options.uri.queryParameters['keyword'] ?? '';
      searchedKeywords.add(kw);
      if (kw == '无结果词') {
        return _json({'code': 0, 'data': {'result': []}}, headers);
      }
      return _json({
        'code': 0,
        'data': {
          'result': List.generate(
            10,
            (i) => {
              'mid': 6000 + i,
              'uname': '$kw成员$i',
              'upic': '',
              'usign': '全站用户签名$i',
            },
          ),
        },
      }, headers);
    }
    if (path == '/svr_sync/v1/svr_sync/fetch_session_msgs') {
      return _json({
        'code': 0,
        'data': {
          'has_more': 0,
          'min_seqno': 50,
          'messages': [
            {
              'msg_key': 1002,
              'msg_seqno': 51,
              'sender_uid': 888,
              'receiver_id': 123,
              'msg_type': 7,
              'timestamp': 1700000510,
              'content': jsonEncode({
                'title': '封面测试视频',
                'pic': 'https://i0.hdslb.com/bfs/archive/share_cover.jpg',
                'bvid': 'BV1DzeD67Edk',
              }),
            },
            {
              'msg_key': 1003,
              'msg_seqno': 49,
              'sender_uid': 888,
              'receiver_id': 123,
              'msg_type': 10,
              'timestamp': 1700000495,
              'content': jsonEncode({
                'title': '登录操作通知',
                'text': '你的账号在新设备完成了登录，如非本人操作请及时核查。',
              }),
            },
            {
              'msg_key': 1001,
              'msg_seqno': 50,
              'sender_uid': 888,
              'receiver_id': 123,
              'msg_type': 1,
              'timestamp': 1700000500,
              'content': '{"content":"历史私信内容"}',
            },
          ],
        },
      }, headers);
    }
    if (path == '/session_svr/v1/session_svr/update_ack') {
      return _json({'code': 0, 'data': {}}, headers);
    }
    if (path == '/session_svr/v1/session_svr/remove_session') {
      final params = Uri.splitQueryString(bodyText);
      removedTalkerIds.add(params['talker_id'] ?? '');
      return _json({'code': 0, 'data': {}}, headers);
    }
    if (path == '/web_im/v1/web_im/send_msg') {
      final params = Uri.splitQueryString(bodyText);
      if (params['msg[msg_type]'] == '5') {
        recalledMsgKeys.add(params['msg[content]'] ?? '');
        return _json({'code': 0, 'data': {'msg_key': 1005}}, headers);
      }
      final payload = jsonDecode(params['msg[content]']!) as Map<String, dynamic>;
      sentTexts.add(payload['content'] as String);
      return _json({
        'code': 0,
        'data': {'msg_key': 1004, 'msg_seqno': 53},
      }, headers);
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

  late _UiMessageAdapter adapter;
  late CookieJar jar;
  late BiliDioClient client;

  setUp(() async {
    adapter = _UiMessageAdapter();
    jar = CookieJar();
    await jar.saveFromResponse(Uri.https('api.bilibili.com'), [
      Cookie('SESSDATA', 'sess_1')..domain = '.bilibili.com',
      Cookie('bili_jct', 'csrf_1')..domain = '.bilibili.com',
      Cookie('DedeUserID', '123')..domain = '.bilibili.com',
    ]);
    client = BiliDioClient(cookies: CookieService(jar), adapter: adapter);
  });

  tearDown(() => client.close());

  testWidgets('unauthenticated MessagesPage shows sign-in prompt', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          biliClientProvider.overrideWith((ref) async => client),
          accountProvider.overrideWith(() => _StubAccountController(null)),
        ],
        child: const MaterialApp(home: Scaffold(body: MessagesPage())),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('登录后查看消息与私信'), findsOneWidget);
    expect(find.text('立即登录'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'desktop MessagesPage filters replies, shows system notify, and sends whisper',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            biliClientProvider.overrideWith((ref) async => client),
            accountProvider.overrideWith(
              () => _StubAccountController(testAccount),
            ),
          ],
          child: const MaterialApp(home: Scaffold(body: MessagesPage())),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // Desktop sidebar categories + no decorative Fluent · M3 watermark
      expect(find.text('Fluent · M3'), findsNothing);
      expect(find.text('回复我的'), findsWidgets);
      expect(find.text('@我的'), findsOneWidget);
      expect(find.text('收到的赞'), findsOneWidget);
      expect(find.text('系统通知'), findsOneWidget);
      expect(find.text('我的私信'), findsOneWidget);
      expect(find.text('未读的新评论'), findsOneWidget);
      expect(find.text('已读的旧评论'), findsOneWidget);

      // Refresh button actually triggers reload while preserving list
      final beforeReplyFetches = adapter.replyFetches;
      await tester.tap(find.byType(KiramiRefreshButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(adapter.replyFetches, greaterThan(beforeReplyFetches));

      // Unread filter hides already-read reply
      await tester.tap(find.text('仅看未读'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('未读的新评论'), findsOneWidget);
      expect(find.text('已读的旧评论'), findsNothing);

      // Header height stays locked at 56px across feeds and system notifies
      expect(
        tester.getSize(find.byKey(const Key('message-feed-header'))).height,
        56,
      );

      // System notifications render links and keep exact 56px header height
      await tester.tap(find.text('系统通知'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('功能更新公告'), findsOneWidget);
      expect(find.text('活动中心'), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const Key('message-feed-header'))).height,
        56,
      );

      // Switch to 3-pane whisper split view, verify header heights + refresh + video cover + send
      await tester.tap(find.text('我的私信'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        tester.getSize(find.byKey(const Key('whisper-sessions-header'))).height,
        56,
      );
      expect(
        tester.getSize(find.byKey(const Key('whisper-chat-header'))).height,
        56,
      );
      expect(find.text('客服小助手'), findsWidgets);
      expect(find.text('历史私信内容'), findsOneWidget);
      expect(find.text('登录操作通知'), findsOneWidget);
      expect(
        find.text('你的账号在新设备完成了登录，如非本人操作请及时核查。'),
        findsOneWidget,
      );
      expect(find.text('封面测试视频'), findsOneWidget);
      expect(find.byType(BiliNetworkImage), findsWidgets);

      // Newest message must sit visually below older messages at bottom of chat
      final olderY = tester.getCenter(find.text('历史私信内容')).dy;
      final newestY = tester.getCenter(find.text('封面测试视频')).dy;
      expect(newestY, greaterThan(olderY));

      final beforeSessionFetches = adapter.sessionFetches;
      await tester.tap(find.byType(KiramiRefreshButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(adapter.sessionFetches, greaterThan(beforeSessionFetches));

      final composer = find.byKey(const Key('whisper-composer-input'));
      final hint = find.textContaining('输入私信内容');
      expect(hint, findsOneWidget);
      final inputRectBeforeFocus = tester.getRect(composer);
      final hintTopLeftBeforeFocus = tester.getTopLeft(hint);
      await tester.tap(composer);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      expect(tester.getRect(composer), inputRectBeforeFocus);
      expect(tester.getTopLeft(hint), hintTopLeftBeforeFocus);

      await tester.enterText(composer, '你好呀 Kirami');
      await tester.pump();
      await tester.tap(find.byKey(const Key('whisper-send-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(adapter.sentTexts, ['你好呀 Kirami']);
      expect(find.text('你好呀 Kirami'), findsWidgets);

      // Copy an existing message via right-click context menu.
      String? copiedText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.tap(find.text('历史私信内容'), buttons: kSecondaryButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('复制消息'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(copiedText, '历史私信内容');

      // Recall our own freshly sent message via right-click context menu.
      await tester.tap(
        find.text('你好呀 Kirami').last,
        buttons: kSecondaryButton,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('撤回消息'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(adapter.recalledMsgKeys, ['1004']);
      expect(find.text('[该消息已撤回]'), findsWidgets);

      // Remove the whisper session queue via right-click context menu.
      await tester.tap(find.text('客服小助手').first, buttons: kSecondaryButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('删除会话'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.widgetWithText(FilledButton, '删除'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(adapter.removedTalkerIds, ['888']);
      expect(find.text('暂无私信会话'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('narrow MessagesPage folds nav and uses back button in whisper', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          biliClientProvider.overrideWith((ref) async => client),
          accountProvider.overrideWith(
            () => _StubAccountController(testAccount),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: MessagesPage())),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    await tester.tap(find.text('我的私信'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('客服小助手'), findsOneWidget);
    expect(find.byTooltip('返回会话列表'), findsNothing);

    await tester.tap(find.text('客服小助手'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(find.byTooltip('返回会话列表'), findsOneWidget);
    expect(find.text('历史私信内容'), findsOneWidget);

    await tester.tap(find.byTooltip('返回会话列表'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byTooltip('返回会话列表'), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('WindowTitleBar displays messages segment and unread badge', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          biliClientProvider.overrideWith((ref) async => client),
          accountProvider.overrideWith(
            () => _StubAccountController(testAccount),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: WindowTitleBar(
              compact: false,
              messagesActive: true,
              onSearch: (_) {},
              onDirect: (_) {},
              onVodSearch: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.byKey(const Key('top-messages')), findsOneWidget);
    expect(tester.getSize(find.byKey(const Key('top-messages'))).height, 34);
    expect(find.byKey(const Key('messages-unread-badge')), findsOneWidget);
    expect(find.text('7'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('MessagesPage opens direct UP DM conversation natively', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          biliClientProvider.overrideWith((ref) async => client),
          accountProvider.overrideWith(
            () => _StubAccountController(testAccount),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: MessagesPage(
              initialCategory: MessageCategory.whisper,
              initialTalkerId: 777,
              initialTalkerName: '直接私信UP主',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();

    expect(find.text('直接私信UP主'), findsOneWidget);
    expect(find.byKey(const Key('whisper-composer-input')), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'desktop whisper middle pane supports in-place search, keyboard flow, local filter and UID/remote lookup',
    (tester) async {
      adapter.includeSearchFixtureSessions = true;
      tester.view.physicalSize = const Size(1200, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            biliClientProvider.overrideWith((ref) async => client),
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

      final normalHeaderRect = tester.getRect(
        find.byKey(const Key('whisper-sessions-header')),
      );
      final chatHeaderRect = tester.getRect(
        find.byKey(const Key('whisper-chat-header')),
      );
      expect(normalHeaderRect.height, 56);
      expect(chatHeaderRect.height, 56);
      expect(normalHeaderRect.bottom, chatHeaderRect.bottom);

      // M3E connected icon group: search button (32x32) + 3px gap + refresh (32x32)
      final searchBtnRect = tester.getRect(
        find.byKey(const Key('whisper-search-toggle')),
      );
      final refreshBtnRect = tester.getRect(find.byType(KiramiRefreshButton));
      expect(searchBtnRect.size, const Size(32, 32));
      expect(refreshBtnRect.size, const Size(32, 32));
      expect(refreshBtnRect.left - searchBtnRect.right, 3);

      // Expand search via click: top header height & placeholder offset remain locked
      await tester.tap(find.byKey(const Key('whisper-search-toggle')));
      await tester.pump();
      final hintBefore = tester.getTopLeft(
        find.byKey(const Key('whisper-search-hint')),
      );
      await tester.pump(const Duration(milliseconds: 220));
      final hintAfter = tester.getTopLeft(
        find.byKey(const Key('whisper-search-hint')),
      );
      expect(hintAfter.dx, closeTo(hintBefore.dx, 0.01));
      expect(hintAfter.dy, closeTo(hintBefore.dy, 0.01));
      expect(find.byKey(const Key('whisper-search-input')), findsOneWidget);
      final searchHeaderRect = tester.getRect(
        find.byKey(const Key('whisper-sessions-header')),
      );
      expect(searchHeaderRect.height, 56);
      expect(
        searchHeaderRect.bottom,
        tester.getRect(find.byKey(const Key('whisper-chat-header'))).bottom,
      );

      // Two-stage Esc: clears non-empty text first, closes when empty
      final middlePane = find.byKey(const Key('whisper-sessions-pane'));
      await tester.enterText(
        find.byKey(const Key('whisper-search-input')),
        'alpha',
      );
      await tester.pump();
      expect(
        find.descendant(of: middlePane, matching: find.textContaining('Alpha')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: middlePane,
          matching: find.textContaining('客服小助手'),
        ),
        findsNothing,
      );
      final highlightedText = tester.widget<Text>(
        find.descendant(of: middlePane, matching: find.textContaining('Alpha')),
      );
      final matchedSpan = (highlightedText.textSpan! as TextSpan).children!
          .whereType<TextSpan>()
          .firstWhere((s) => s.text == 'Alpha');
      expect(matchedSpan.style?.fontWeight, FontWeight.w500);
      expect(
        matchedSpan.style?.color,
        Theme.of(tester.element(middlePane)).colorScheme.primary,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byKey(const Key('whisper-search-input')), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('whisper-search-input')))
            .controller!
            .text,
        isEmpty,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      expect(find.byKey(const Key('whisper-search-input')), findsNothing);
      expect(find.byKey(const Key('whisper-search-toggle')), findsOneWidget);

      // Re-open via Ctrl + F
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      expect(find.byKey(const Key('whisper-search-input')), findsOneWidget);

      // Filter by preview text case-insensitively and open with Down + Enter
      await tester.enterText(
        find.byKey(const Key('whisper-search-input')),
        'beta',
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        find.descendant(
          of: find.byKey(const Key('whisper-chat-header')),
          matching: find.text('Alpha好友'),
        ),
        findsOneWidget,
      );

      // Pure numeric UID not in local sessions -> UID direct item -> opens right pane
      await tester.enterText(
        find.byKey(const Key('whisper-search-input')),
        '9999',
      );
      await tester.pump();
      expect(find.text('向 UID 9999 发起私信'), findsOneWidget);
      await tester.tap(find.byKey(const Key('whisper-uid-direct-9999')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(const Key('whisper-chat-header')),
          matching: find.text('UID直达新朋友'),
        ),
        findsOneWidget,
      );

      // 350ms debounced sitewide user search (caps at 8 rows)
      await tester.enterText(
        find.byKey(const Key('whisper-search-input')),
        '远方',
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(adapter.searchedKeywords, isEmpty);
      await tester.pump(const Duration(milliseconds: 180));
      await tester.pump();
      expect(adapter.searchedKeywords, ['远方']);
      expect(find.text('全站用户'), findsOneWidget);
      expect(find.text('远方成员0'), findsOneWidget);
      expect(find.text('远方成员7'), findsOneWidget);
      expect(find.text('远方成员8'), findsNothing);

      // Empty remote result shows quiet centered hint
      await tester.enterText(
        find.byKey(const Key('whisper-search-input')),
        '无结果词',
      );
      await tester.pump(const Duration(milliseconds: 380));
      await tester.pump();
      expect(find.text('未找到相关会话或用户'), findsOneWidget);

      // Switching away from 我的私信 and coming back resets search state
      await tester.tap(find.text('回复我的'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('我的私信'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const Key('whisper-search-input')), findsNothing);
      expect(find.byKey(const Key('whisper-search-toggle')), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 50));
    },
  );
}
