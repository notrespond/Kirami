import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/models/comment_item.dart';
import 'package:bilipure/models/video_detail.dart';
import 'package:bilipure/providers/content_providers.dart';
import 'package:bilipure/ui/pages/player/player_sidebar.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_content_service.dart';

CommentItem _comment({
  required int rpid,
  required String uname,
  required String message,
  int replyCount = 0,
}) => CommentItem(
  rpid: rpid,
  root: rpid,
  parent: 0,
  mid: 1,
  uname: uname,
  avatarUrl: '',
  message: message,
  emotes: const [],
  pictures: const [],
  likeCount: 0,
  replyCount: replyCount,
  createdAt: DateTime(2026, 11, 10),
  previewReplies: const [],
);

void main() {
  testWidgets(
    'player sidebar switches tabs, expands inline replies, and sends underline comments',
    (tester) async {
      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      final session = PlayerSession(service: BiliPlaybackService(client));
      final detail = VideoDetail(
        aid: 1,
        bvid: 'BV1GJ411x7h7',
        title: '侧栏测试视频',
        tid: 21,
        cid: 100,
        duration: const Duration(minutes: 2),
        pic: '',
        ownerName: 'UP 主',
        ownerFace: '',
        description: '视频简介',
        viewCount: 100,
        danmakuCount: 20,
        pages: const [
          VideoPageEntry(
            cid: 100,
            page: 1,
            part: '第一集',
            duration: Duration(seconds: 60),
          ),
          VideoPageEntry(
            cid: 101,
            page: 2,
            part: '第二集',
            duration: Duration(seconds: 60),
          ),
        ],
      );
      session.video = detail;
      session.currentCid = 100;
      session.currentPage = detail.pages.first;
      final root = _comment(
        rpid: 1,
        uname: '评论用户',
        message: '侧栏评论内容',
        replyCount: 1,
      );
      final reply = _comment(rpid: 2, uname: '回复用户', message: '楼中楼内容');
      final content = FakeContentService(
        commentItems: [root],
        replyItems: [reply],
        relatedItems: [sampleSearchVideo],
      );
      addTearDown(() {
        session.dispose();
        client.close();
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            contentServiceProvider.overrideWith((ref) async => content),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 400,
                height: 760,
                child: PlayerSidebar(session: session),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('评论用户'), findsOneWidget);
      expect(find.text('1 条回复'), findsOneWidget);

      // Expand inline thread right below root comment.
      await tester.tap(find.text('1 条回复'));
      await tester.pumpAndSettle();
      expect(find.text('楼中楼内容'), findsOneWidget);
      await tester.tap(find.text('收起回复'));
      await tester.pumpAndSettle();
      expect(find.text('楼中楼内容'), findsNothing);
      expect(find.text('1 条回复'), findsOneWidget);

      // Focus top underline composer -> action bar expands with +时间点 & 评论.
      await tester.tap(find.byKey(const Key('comment-input')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('comment-insert-timecode')), findsOneWidget);
      await tester.tap(find.byKey(const Key('comment-insert-timecode')));
      await tester.pump();
      final composer = tester.widget<TextField>(
        find.byKey(const Key('comment-input')),
      );
      expect(composer.controller!.text, '00:00 ');

      // Sending a top-level comment goes through the service and lands in the feed.
      await tester.enterText(find.byKey(const Key('comment-input')), '刚发的评论');
      await tester.pump();
      await tester.tap(find.text('评论').last);
      await tester.pumpAndSettle();
      expect(content.sentComments, hasLength(1));
      expect(content.sentComments.single.message, '刚发的评论');
      expect(content.sentComments.single.root, 0);
      expect(content.sentComments.single.parent, 0);
      expect(find.text('刚发的评论'), findsOneWidget);

      // Inline reply composer opens right under target comment and posts reply.
      await tester.tap(find.byKey(const Key('comment-quick-reply')).last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('inline-reply-1')), findsOneWidget);
      final inlineField = find.descendant(
        of: find.byKey(const Key('inline-reply-1')),
        matching: find.byType(TextField),
      );
      await tester.enterText(inlineField, '楼中楼回复');
      await tester.pump();
      final replySubmit = find.descendant(
        of: find.byKey(const Key('inline-reply-1')),
        matching: find.text('回复'),
      );
      await tester.tap(replySubmit);
      await tester.pumpAndSettle();
      expect(content.sentComments, hasLength(2));
      expect(content.sentComments.last.message, '楼中楼回复');
      expect(content.sentComments.last.root, 1);
      expect(content.sentComments.last.parent, 1);
      expect(find.byKey(const Key('inline-reply-1')), findsNothing);

      // Switch to info tab cleanly.
      await tester.tap(find.byKey(const Key('player-tab-info')));
      await tester.pumpAndSettle();
      expect(find.text('选集'), findsOneWidget);
      expect(find.text('第一集'), findsOneWidget);
      expect(find.text('第二集'), findsOneWidget);
      expect(find.text('视频简介'), findsNothing);
      expect(find.byKey(const Key('player-related-list')), findsOneWidget);
      expect(find.text('搜索结果视频'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
