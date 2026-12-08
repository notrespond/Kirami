import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/models/danmaku_comment.dart';
import 'package:bilipure/ui/widgets/danmaku_pool_tab.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _PoolSession extends PlayerSession {
  _PoolSession(this.testComments)
    : super(
        service: BiliPlaybackService(
          BiliDioClient(cookies: CookieService(CookieJar())),
        ),
      );

  final List<DanmakuComment> testComments;
  Duration? lastSeek;
  String? blockedUser;

  @override
  List<DanmakuComment> get comments => testComments;

  @override
  List<DanmakuComment> get visibleComments => testComments;

  @override
  Future<void> ensureLikeStats(Iterable<DanmakuComment> comments) async {}

  @override
  Future<void> toggleDanmakuLike(DanmakuComment comment) async {}

  @override
  Future<void> seek(Duration target) async => lastSeek = target;

  @override
  void blockUser(String uidHash) => blockedUser = uidHash;
}

DanmakuComment _comment(int index) => DanmakuComment(
  time: Duration(seconds: index * 6),
  mode: DanmakuCommentMode.scroll,
  fontSize: 25,
  color: const Color(0xFFFFFFFF),
  text: '测试弹幕 $index',
  uidHash: 'user-$index',
  dmid: 'dm-$index',
  sentAt: DateTime(2026, 11, 15, 8, index),
);

void main() {
  testWidgets('danmaku pool sorts, seeks and exposes hover actions', (
    tester,
  ) async {
    final session = _PoolSession([_comment(0), _comment(1)]);
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 380,
            height: 240,
            child: DanmakuPoolTab(session: session),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('测试弹幕 1'), findsOneWidget);
    expect(find.text('测试弹幕 0'), findsOneWidget);
    expect(find.byKey(const Key('danmaku-pool-like')), findsNothing);

    await tester.tap(find.text('测试弹幕 1'));
    expect(session.lastSeek, const Duration(seconds: 6));

    final row = find.ancestor(
      of: find.text('测试弹幕 1'),
      matching: find.byType(MouseRegion),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(row.first));
    await tester.pump();
    expect(find.byKey(const Key('danmaku-pool-like')), findsOneWidget);
    expect(find.byKey(const Key('danmaku-pool-block')), findsOneWidget);
    await tester.tap(find.byKey(const Key('danmaku-pool-block')));
    expect(session.blockedUser, 'user-1');
  });
}
