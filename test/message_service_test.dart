import 'dart:convert';
import 'dart:typed_data';

import 'package:bilipure/core/constants/api_constants.dart';
import 'package:bilipure/core/message/message_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/models/message_models.dart';
import 'package:bilipure/ui/pages/messages/widgets/whisper_split_view.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _MessageFakeAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  final bodyTexts = <String>[];
  bool failWhisperUnread = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) async {
    requests.add(options);
    var bodyText = '';
    if (body != null) {
      final chunks = await body.toList();
      bodyText = utf8.decode(chunks.expand((e) => e).toList());
    }
    bodyTexts.add(bodyText);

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
        'data': {'reply': 3, 'at': 1, 'like': 5, 'sys_msg': 2},
      }, headers);
    }
    if (path == '/session_svr/v1/session_svr/single_unread') {
      if (failWhisperUnread) {
        return _json({'code': -500, 'message': 'server error'}, headers);
      }
      return _json({
        'code': 0,
        'data': {
          'unfollow_unread': 2,
          'follow_unread': 4,
          'biz_msg_unfollow_unread': 1,
          'biz_msg_follow_unread': 0,
        },
      }, headers);
    }
    if (path == ApiConstants.msgReply) {
      return _json({
        'code': 0,
        'data': {
          'last_view_at': 1700000100,
          'cursor': {'id': 9001, 'time': 1700000050, 'is_end': false},
          'items': [
            {
              'id': 9002,
              'reply_time': 1700000200,
              'user': {'mid': 222, 'nickname': '路人甲', 'avatar': 'https://a.jpg'},
              'item': {
                'title': '测试视频标题',
                'source_content': '写得太好了！',
                'target_reply_content': '我的原评论',
                'uri': 'https://www.bilibili.com/video/BV1xx411c7mD',
                'business': '评论',
                'image': 'https://cover.jpg',
              },
            },
            {
              'id': 9001,
              'reply_time': 1700000050,
              'user': {'mid': 333, 'nickname': '路人乙', 'avatar': ''},
              'item': {
                'title': '旧视频',
                'source_content': '旧回复',
                'uri': '',
              },
            },
          ],
        },
      }, headers);
    }
    if (path == ApiConstants.msgAt) {
      return _json({
        'code': 0,
        'data': {
          'last_view_at': 1700000000,
          'cursor': {'id': 1, 'time': 1700000100, 'is_end': true},
          'items': [
            {
              'id': 77,
              'at_time': 1700000300,
              'user': {'mid': 444, 'nickname': '艾特我的人'},
              'item': {
                'source_content': '快来看 @我',
                'title': '合集视频',
                'bvid': 'BV1AB411c7mD',
              },
            },
          ],
        },
      }, headers);
    }
    if (path == ApiConstants.msgLike) {
      return _json({
        'code': 0,
        'data': {
          'latest': {
            'items': [
              {
                'id': 501,
                'like_time': 1700000400,
                'counts': 12,
                'notice_state': 0,
                'users': [
                  {'mid': 1, 'nickname': '点赞A'},
                  {'mid': 2, 'nickname': '点赞B'},
                ],
                'item': {
                  'title': '我的动态',
                  'desc': '刚发布的视频',
                  'uri': 'https://www.bilibili.com/video/BV1xx411c7mD',
                },
              },
            ],
          },
          'total': {
            'cursor': {'id': 500, 'time': 1700000000, 'is_end': true},
            'items': [
              {
                'id': 501,
                'like_time': 1700000400,
                'counts': 12,
                'notice_state': 0,
                'users': [
                  {'mid': 1, 'nickname': '点赞A'},
                ],
                'item': {'title': '我的动态'},
              },
              {
                'id': 500,
                'like_time': 1699999000,
                'counts': 1,
                'notice_state': 1,
                'users': [
                  {'mid': 3, 'nickname': '点赞C'},
                ],
                'item': {'title': '较早评论'},
              },
            ],
          },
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
            'content': '请前往 #[活动中心](https://www.bilibili.com/blackboard/test.html)# 查看详情',
            'time_at': '2026-12-01 12:00:00',
          },
        ],
      }, headers);
    }
    if (path == '/session_svr/v1/session_svr/get_sessions') {
      return _json({
        'code': 0,
        'data': {
          'has_more': 0,
          'session_list': [
            {
              'talker_id': 888,
              'session_type': 1,
              'unread_count': 2,
              'max_seqno': 50,
              'ack_seqno': 48,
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
          ],
        },
      }, headers);
    }
    if (path == '/account/v1/user/cards') {
      final uids = options.uri.queryParameters['uids'] ?? '';
      if (uids == '9999') {
        return _json({'code': 0, 'data': []}, headers);
      }
      return _json({
        'code': 0,
        'data': [
          {
            'mid': 888,
            'name': '客服小助手',
            'face': 'https://i0.hdslb.com/888.png',
            'sign': '测试签名',
          },
        ],
      }, headers);
    }
    if (path == ApiConstants.profileCard) {
      return _json({
        'code': 0,
        'data': {
          'card': {
            'mid': '9999',
            'name': '卡片兜底用户',
            'face': 'https://i0.hdslb.com/9999.png',
            'sign': 'card fallback',
          },
        },
      }, headers);
    }
    if (path == ApiConstants.searchType) {
      return _json({
        'code': 0,
        'data': {
          'result': List.generate(
            10,
            (i) => {
              'mid': 5000 + i,
              'uname': '<em class="keyword">测试</em>用户$i',
              'upic': '//i0.hdslb.com/user_$i.jpg',
              'usign': '签名$i',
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
          'min_seqno': 47,
          'messages': [
            {
              'msg_key': 1004,
              'msg_seqno': 51,
              'sender_uid': 888,
              'receiver_id': 123,
              'msg_type': 7,
              'timestamp': 1700000510,
              'content': jsonEncode({
                'title': '测试视频分享标题',
                'pic': 'https://i0.hdslb.com/bfs/archive/share_cover.jpg',
                'bvid': 'BV1DzeD67Edk',
                'author': '分享UP主',
              }),
            },
            {
              'msg_key': 1003,
              'msg_seqno': 50,
              'sender_uid': 888,
              'receiver_id': 123,
              'msg_type': 1,
              'timestamp': 1700000500,
              'content': '{"content":"第三条"}',
            },
            {
              'msg_key': 1002,
              'msg_seqno': 49,
              'sender_uid': 123,
              'receiver_id': 888,
              'msg_type': 2,
              'timestamp': 1700000490,
              'content': '{"url":"https://i0.hdslb.com/pic.png"}',
            },
            {
              'msg_key': 1001,
              'msg_seqno': 48,
              'sender_uid': 888,
              'receiver_id': 123,
              'msg_type': 5,
              'timestamp': 1700000480,
              'content': '""',
            },
          ],
        },
      }, headers);
    }
    if (path == ApiConstants.videoView) {
      return _json({
        'code': 0,
        'data': {
          'bvid': 'BV1NoCover123',
          'pic': 'https://i0.hdslb.com/bfs/archive/fetched_cover.jpg',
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
      return _json({
        'code': 0,
        'data': {'msg_key': 1004, 'msg_seqno': 51},
      }, headers);
    }

    throw StateError('Unexpected path: $path');
  }

  ResponseBody _json(
    Map<String, Object?> data,
    Map<String, List<String>> headers,
  ) => ResponseBody.fromString(jsonEncode(data), 200, headers: headers);

  @override
  void close({bool force = false}) {}
}

void main() {
  late _MessageFakeAdapter adapter;
  late CookieJar jar;
  late BiliDioClient client;
  late MessageService service;

  setUp(() async {
    adapter = _MessageFakeAdapter();
    jar = CookieJar();
    await jar.saveFromResponse(Uri.https('api.bilibili.com'), [
      Cookie('SESSDATA', 'sess_1')..domain = '.bilibili.com',
      Cookie('bili_jct', 'csrf_1')..domain = '.bilibili.com',
      Cookie('DedeUserID', '123')..domain = '.bilibili.com',
    ]);
    client = BiliDioClient(cookies: CookieService(jar), adapter: adapter);
    service = MessageService(client);
  });

  tearDown(() => client.close());

  test('fetchUnread aggregates msgfeed and single_unread totals', () async {
    final summary = await service.fetchUnread();
    expect(summary.reply, 3);
    expect(summary.at, 1);
    expect(summary.like, 5);
    expect(summary.sysMsg, 2);
    expect(summary.whisper, 6);
    expect(summary.followWhisper, 4);
    expect(summary.unfollowWhisper, 2);
    expect(summary.bizWhisper, 1);
    expect(summary.total, 17);

    adapter.failWhisperUnread = true;
    final degraded = await service.fetchUnread();
    expect(degraded.whisper, 0);
    expect(degraded.total, 11);
  });

  test('fetchReplies marks unread using last_view_at and resolves bvid', () async {
    final page = await service.fetchReplies();
    expect(page.items, hasLength(2));
    expect(page.items.first.isUnread, isTrue);
    expect(page.items.first.bvid, 'BV1xx411c7mD');
    expect(page.items.first.replyContent, '写得太好了！');
    expect(page.items.first.targetContent, '我的原评论');
    expect(page.items[1].isUnread, isFalse);
    expect(page.cursor.isEnd, isFalse);
    expect(page.cursor.id, 9001);
  });

  test('fetchAts and fetchLikes deduplicate items and parse system links', () async {
    final ats = await service.fetchAts();
    expect(ats.items.single.bvid, 'BV1AB411c7mD');
    expect(ats.items.single.isUnread, isTrue);

    final likes = await service.fetchLikes();
    expect(likes.items, hasLength(2));
    expect(likes.items.first.id, 501);
    expect(likes.items.first.totalCount, 12);
    expect(likes.items.first.isUnread, isTrue);
    expect(likes.items[1].isUnread, isFalse);

    final notifies = await service.fetchSystemNotifies();
    expect(notifies.items, hasLength(1));
    expect(notifies.items.single.title, '功能更新公告');
    expect(notifies.items.single.links.single.label, '活动中心');
    expect(
      notifies.items.single.links.single.url,
      'https://www.bilibili.com/blackboard/test.html',
    );
  });

  test('whisper sessions hydrate peers and decode multi-type messages chronologically', () async {
    final res = await service.fetchWhisperSessions();
    final sessionReq = adapter.requests.firstWhere(
      (r) => r.uri.path == '/session_svr/v1/session_svr/get_sessions',
    );
    expect(sessionReq.uri.queryParameters['session_type'], '4');
    expect(sessionReq.uri.queryParameters['group_fold'], '0');
    expect(sessionReq.uri.queryParameters['unfollow_fold'], '0');
    expect(
      adapter.requests.any(
        (r) =>
            r.uri.path == '/session_svr/v1/session_svr/get_sessions' &&
            r.uri.queryParameters['session_type'] == '2',
      ),
      isTrue,
    );
    expect(
      adapter.requests.any(
        (r) =>
            r.uri.path == '/session_svr/v1/session_svr/get_sessions' &&
            r.uri.queryParameters['session_type'] == '7',
      ),
      isTrue,
    );
    expect(res.sessions, hasLength(1));
    final session = res.sessions.single;
    expect(session.displayTitle, '客服小助手');
    expect(session.displayAvatar, 'https://i0.hdslb.com/888.png');
    expect(session.unreadCount, 2);
    expect(session.previewText, '你好，在吗？');

    final msgs = await service.fetchSessionMessages(talkerId: 888);
    expect(msgs.messages, hasLength(4));
    expect(msgs.messages[0].isRecalled, isTrue);
    expect(msgs.messages[0].displayText, '[该消息已撤回]');
    expect(msgs.messages[1].msgType, 2);
    expect(msgs.messages[1].imageUrl, 'https://i0.hdslb.com/pic.png');
    expect(msgs.messages[2].displayText, '第三条');
    expect(msgs.messages[3].msgType, 7);
    expect(msgs.messages[3].shareTitle, '测试视频分享标题');
    expect(msgs.messages[3].shareAuthor, '分享UP主');
    expect(
      msgs.messages[3].imageUrl,
      'https://i0.hdslb.com/bfs/archive/share_cover.jpg',
    );

    final fallbackCover = await service.fetchVideoCover('BV1NoCover123');
    expect(fallbackCover, 'https://i0.hdslb.com/bfs/archive/fetched_cover.jpg');
  });

  test('sendWhisperText signs WBI, includes CSRF/Origin headers and UUID dev_id', () async {
    final sent = await service.sendWhisperText(
      talkerId: 888,
      text: '测试私信内容',
    );
    expect(sent.msgKey, 1004);
    expect(sent.msgSeqno, 51);
    expect(sent.senderUid, 123);
    expect(sent.displayText, '测试私信内容');

    final postIndex = adapter.requests.indexWhere(
      (r) => r.uri.path == '/web_im/v1/web_im/send_msg',
    );
    expect(postIndex, greaterThanOrEqualTo(0));
    final req = adapter.requests[postIndex];
    expect(req.uri.queryParameters['w_rid'], isNotEmpty);
    expect(req.uri.queryParameters['wts'], isNotEmpty);
    expect(req.headers['Origin'], 'https://message.bilibili.com');

    final params = Uri.splitQueryString(adapter.bodyTexts[postIndex]);
    expect(params['csrf'], 'csrf_1');
    expect(params['msg[sender_uid]'], '123');
    expect(params['msg[receiver_id]'], '888');
    expect(jsonDecode(params['msg[content]']!), {'content': '测试私信内容'});
    expect(
      RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      ).hasMatch(params['msg[dev_id]']!),
      isTrue,
    );

    await service.ackWhisperSession(talkerId: 888, ackSeqno: 51);
    expect(
      adapter.requests.any(
        (r) => r.uri.path == '/session_svr/v1/session_svr/update_ack',
      ),
      isTrue,
    );
  });

  test('recallWhisperMessage posts msg_type 5 with target msgKey and removeWhisperSession posts talker_id', () async {
    await service.recallWhisperMessage(talkerId: 888, targetMsgKey: 1004);
    final recallIndex = adapter.requests.lastIndexWhere(
      (r) => r.uri.path == '/web_im/v1/web_im/send_msg',
    );
    expect(recallIndex, greaterThanOrEqualTo(0));
    final recallParams = Uri.splitQueryString(adapter.bodyTexts[recallIndex]);
    expect(recallParams['msg[msg_type]'], '5');
    expect(recallParams['msg[content]'], '1004');
    expect(recallParams['msg[sender_uid]'], '123');
    expect(recallParams['msg[receiver_id]'], '888');
    expect(recallParams['csrf'], 'csrf_1');

    await service.removeWhisperSession(talkerId: 888, sessionType: 1);
    final removeIndex = adapter.requests.lastIndexWhere(
      (r) => r.uri.path == '/session_svr/v1/session_svr/remove_session',
    );
    expect(removeIndex, greaterThanOrEqualTo(0));
    final removeParams = Uri.splitQueryString(adapter.bodyTexts[removeIndex]);
    expect(removeParams['talker_id'], '888');
    expect(removeParams['session_type'], '1');
    expect(removeParams['csrf'], 'csrf_1');
  });

  test('filterWhisperSessions matches nickname, UID and preview case-insensitively', () {
    final sessions = [
      WhisperSession(
        talkerId: 888,
        sessionType: 1,
        sessionTimestamp: DateTime(2026, 12, 4, 10, 0),
        accountName: 'Alpha助手',
        lastMsg: WhisperMessage(
          msgKey: 1,
          msgSeqno: 1,
          senderUid: 888,
          receiverId: 123,
          msgType: 1,
          timestamp: DateTime(2026, 12, 4, 10, 0),
          displayText: 'Hello Kirami',
        ),
      ),
      WhisperSession(
        talkerId: 77421,
        sessionType: 1,
        sessionTimestamp: DateTime(2026, 12, 4, 9, 0),
        peer: const WhisperPeerProfile(mid: 77421, name: '测试UP主'),
        lastMsg: WhisperMessage(
          msgKey: 2,
          msgSeqno: 2,
          senderUid: 77421,
          receiverId: 123,
          msgType: 1,
          timestamp: DateTime(2026, 12, 4, 9, 0),
          displayText: '明天开播记得来看',
        ),
      ),
    ];

    expect(filterWhisperSessions(sessions, '  ').length, 2);
    expect(filterWhisperSessions(sessions, 'alpha').single.talkerId, 888);
    expect(filterWhisperSessions(sessions, '7742').single.talkerId, 77421);
    expect(filterWhisperSessions(sessions, 'kirami').single.talkerId, 888);
    expect(filterWhisperSessions(sessions, '开播').single.talkerId, 77421);
    expect(filterWhisperSessions(sessions, 'notfound'), isEmpty);
  });

  test('resolveWhisperSearchEscape clears text before closing and parseDirectWhisperUid requires 4+ digits', () {
    expect(
      resolveWhisperSearchEscape(searchOpen: false, query: 'abc'),
      WhisperEscOutcome.ignored,
    );
    expect(
      resolveWhisperSearchEscape(searchOpen: true, query: 'abc'),
      WhisperEscOutcome.clearedText,
    );
    expect(
      resolveWhisperSearchEscape(searchOpen: true, query: ''),
      WhisperEscOutcome.closedSearch,
    );

    expect(parseDirectWhisperUid('123'), isNull);
    expect(parseDirectWhisperUid('1234a'), isNull);
    expect(parseDirectWhisperUid('0000'), isNull);
    expect(parseDirectWhisperUid(' 9999 '), 9999);
  });

  test('fetchWhisperPeer falls back to profileCard and searchUsers caps at 8 results', () async {
    final cached = await service.fetchWhisperPeer(888);
    expect(cached?.name, '客服小助手');

    final fallback = await service.fetchWhisperPeer(9999);
    expect(fallback?.mid, 9999);
    expect(fallback?.name, '卡片兜底用户');

    final users = await service.searchUsers('测试');
    expect(users, hasLength(8));
    expect(users.first.mid, 5000);
    expect(users.first.name, '测试用户0');
    expect(users.first.face, 'https://i0.hdslb.com/user_0.jpg');
  });

  test('SystemNotifyItem parses Bilibili #{label}{"url"} links cleanly without leaking raw syntax', () {
    final liveNotice = SystemNotifyItem.fromJson({
      'id': 1,
      'title': '你订阅的比赛开播了～',
      'content':
          'IEM北京中,你订阅的赛程【2026-11-02 17:30:00 MOUZ VS TYLOO】已开播，快前去观看比赛吧! #{点击前往直播间}{"https://live.bilibili.com/21622808"}',
      'timestamp': 1700000000,
    });
    expect(
      liveNotice.plainText,
      'IEM北京中,你订阅的赛程【2026-11-02 17:30:00 MOUZ VS TYLOO】已开播，快前去观看比赛吧!',
    );
    expect(liveNotice.plainText, isNot(contains('#{')));
    expect(liveNotice.plainText, isNot(contains('https://')));
    expect(liveNotice.links, hasLength(1));
    expect(liveNotice.links.single.label, '点击前往直播间');
    expect(liveNotice.links.single.url, 'https://live.bilibili.com/21622808');

    final multiNotice = SystemNotifyItem.fromJson({
      'id': 2,
      'title': '恭喜您，获得30天风纪委员资格',
      'content': jsonEncode({
        'web':
            '众议时请务必遵守《风纪委规范》，否则您的风纪委员资格将被取消。\n\n#{风纪委员会}{"https://www.bilibili.com/judgement"}\n#{ 《风纪委规范》 }{"https://www.bilibili.com/blackboard/activity-hSQ96feVfy.html"}',
      }),
      'timestamp': 1700000001,
    });
    expect(
      multiNotice.plainText,
      '众议时请务必遵守《风纪委规范》，否则您的风纪委员资格将被取消。',
    );
    expect(multiNotice.links.map((l) => l.label).toList(), [
      '风纪委员会',
      '《风纪委规范》',
    ]);
    expect(multiNotice.links.map((l) => l.url).toList(), [
      'https://www.bilibili.com/judgement',
      'https://www.bilibili.com/blackboard/activity-hSQ96feVfy.html',
    ]);

    final lv6Notice = SystemNotifyItem.fromJson({
      'id': 3,
      'title': '您已通过LV6试炼',
      'content':
          '恭喜，您已通过LV6试炼，解锁特殊的LV6标识、“硬核会员”称号和趣味彩蛋。#{点击查看试炼结果>>}{https://www.bilibili.com/h5/senior-newbie/result}',
      'timestamp': 1700000002,
    });
    expect(
      lv6Notice.plainText,
      '恭喜，您已通过LV6试炼，解锁特殊的LV6标识、“硬核会员”称号和趣味彩蛋。',
    );
    expect(lv6Notice.links.single.label, '点击查看试炼结果');
    expect(
      lv6Notice.links.single.url,
      'https://www.bilibili.com/h5/senior-newbie/result',
    );
  });
}
