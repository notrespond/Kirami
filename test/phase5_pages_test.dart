import 'package:bilipure/core/content/bili_dynamic_service.dart';
import 'package:bilipure/core/live/bili_live_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/comment_item.dart';
import 'package:bilipure/models/dynamic_item.dart';
import 'package:bilipure/models/live_room.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/dynamic_providers.dart';
import 'package:bilipure/providers/live_providers.dart';
import 'package:bilipure/ui/pages/dynamic/dynamic_page.dart';
import 'package:bilipure/ui/pages/live/live_page.dart';
import 'package:bilipure/ui/widgets/live_room_card.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FixtureAccount extends AccountController {
  @override
  Future<Account?> build() async => const Account(
    mid: 1,
    name: '测试用户',
    avatarUrl: '',
    vip: VipInfo(type: 0, status: 0),
  );
}

class _FakeDynamicService extends BiliDynamicService {
  _FakeDynamicService()
    : super(BiliDioClient(cookies: CookieService(CookieJar())));

  final types = <String>[];

  @override
  Future<DynamicFeedPage> feed({
    String type = 'all',
    String offset = '',
  }) async {
    types.add(type);
    return DynamicFeedPage(
      items: [
        DynamicItem(
          id: '1',
          type: 'DYNAMIC_TYPE_AV',
          author: const DynamicAuthor(name: '', face: ''),
          timeText: '刚刚',
          text: '动态正文',
          title: '动态视频',
          coverUrl: '',
          bvid: 'BV1GJ411x7h7',
          roomId: 0,
          areaName: '',
          images: const [],
          originalText: '',
          stats: '',
          commentType: 17,
          commentOid: '1001',
          commentCount: 1,
        ),
      ],
      offset: '1',
      hasMore: false,
    );
  }

  @override
  Future<CommentFeedPage> comments({
    required int type,
    required String oid,
    int mode = 3,
    String? offset,
  }) async => CommentFeedPage(
    comments: [
      CommentItem(
        rpid: 9001,
        root: 9001,
        parent: 0,
        mid: 2,
        uname: '评论用户',
        avatarUrl: '',
        message: '动态评论内容',
        emotes: const [],
        pictures: const [],
        likeCount: 3,
        replyCount: 0,
        createdAt: DateTime(2026, 11, 21),
        previewReplies: const [],
      ),
    ],
    nextOffset: null,
    isEnd: true,
    allCount: 1,
  );
}

class _FakeLiveService extends BiliLiveService {
  _FakeLiveService({this.count = 3})
    : super(BiliDioClient(cookies: CookieService(CookieJar())));

  final int count;

  @override
  Future<LiveRoomPage> rooms({int page = 1, int pageSize = 20}) async {
    return LiveRoomPage(
      rooms: List.generate(
        count,
        (index) => LiveRoom(
          roomId: index + 1,
          uid: index + 1,
          title: '测试直播间$index',
          coverUrl: '',
          ownerName: '主播$index',
          ownerFace: '',
          areaName: '游戏',
          areaId: 1,
          parentAreaId: 1,
          online: 1234 + index,
          live: true,
        ),
      ),
      hasMore: false,
    );
  }

  @override
  Future<List<LiveRoom>> followedRooms({int pageSize = 10}) async => const [];
}

void main() {
  testWidgets('dynamic page renders authenticated feed and filter', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = _FakeDynamicService();
    addTearDown(service.client.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountProvider.overrideWith(_FixtureAccount.new),
          dynamicServiceProvider.overrideWith((ref) async => service),
          followedLiveProvider.overrideWith((ref) async => const <LiveRoom>[]),
        ],
        child: const MaterialApp(home: Scaffold(body: DynamicPage())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('关注动态'), findsOneWidget);
    expect(find.text('动态正文'), findsOneWidget);
    expect(find.text('动态视频'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('投稿视频'));
    await tester.pumpAndSettle();
    expect(service.types, contains('video'));
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('dynamic-comment-1')));
    await tester.pumpAndSettle();
    expect(find.text('动态评论内容'), findsOneWidget);
    expect(find.byTooltip('关闭评论'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('动态评论内容'), findsNothing);

    await tester.tap(find.byKey(const Key('dynamic-comment-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('关闭评论'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('动态评论内容'), findsNothing);

    tester.view.physicalSize = const Size(360, 800);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
  });

  testWidgets('wide dynamic comments keep the feed layout while closing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = _FakeDynamicService();
    addTearDown(service.client.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountProvider.overrideWith(_FixtureAccount.new),
          dynamicServiceProvider.overrideWith((ref) async => service),
          followedLiveProvider.overrideWith((ref) async => const <LiveRoom>[]),
        ],
        child: const MaterialApp(home: Scaffold(body: DynamicPage())),
      ),
    );
    await tester.pumpAndSettle();
    final feed = find.byType(CustomScrollView).first;
    final before = tester.getSize(feed);

    await tester.tap(find.byKey(const Key('dynamic-comment-1')));
    await tester.pumpAndSettle();
    expect(tester.getSize(feed), before);

    await tester.tap(find.byTooltip('关闭评论'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getSize(feed), before);
    await tester.pumpAndSettle();
    expect(tester.getSize(feed), before);
    expect(tester.takeException(), isNull);
  });

  testWidgets('live grid renders real-shaped rooms without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = _FakeLiveService();
    addTearDown(service.client.close);
    final followed = List.generate(
      12,
      (index) => LiveRoom(
        roomId: 100 + index,
        uid: 100 + index,
        title: '关注直播间$index',
        coverUrl: '',
        ownerName: '关注主播$index',
        ownerFace: '',
        areaName: '虚拟主播',
        parentAreaName: '虚拟主播',
        areaId: 9,
        parentAreaId: 9,
        online: 100 + index,
        live: true,
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          liveServiceProvider.overrideWith((ref) async => service),
          accountProvider.overrideWith(_FixtureAccount.new),
          followedLiveProvider.overrideWith((ref) async => followed),
        ],
        child: const MaterialApp(home: Scaffold(body: LivePage())),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('直播中心'), findsOneWidget);
    // The followed strip sits above the hero and lists every live follow.
    expect(find.text('正在直播的关注主播 (12)'), findsOneWidget);
    expect(find.text('展开全部 (12)'), findsOneWidget);
    // The controls sit on the card's outer padding and the collapsed chips
    // get a 32px row with a right-edge fade.
    final strip = find.byKey(const Key('followed-live-strip'));
    final stripRect = tester.getRect(strip);
    final expandRect = tester.getRect(
      find.byKey(const Key('followed-live-expand')),
    );
    expect(expandRect.right, closeTo(stripRect.right - 14, 0.5));
    expect(
      tester
          .getSize(
            find.descendant(of: strip, matching: find.byType(ShaderMask)),
          )
          .height,
      32,
    );
    // The hero stage is capped at 360px even on a wide viewport.
    final hero = tester.getSize(find.byKey(const Key('live-hero-stage')));
    expect(hero.height, lessThanOrEqualTo(360));
    // Expanded mode wraps every followed chip instead of truncating.
    await tester.tap(find.text('展开全部 (12)'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('收起'), findsOneWidget);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -620));
    await tester.pump();
    expect(find.byType(LiveRoomCard), findsAtLeastNWidgets(1));
    expect(find.text('测试直播间0'), findsWidgets);
    expect(tester.takeException(), isNull);

    tester.view.physicalSize = const Size(360, 800);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
  });

  testWidgets('live hero fills a 2x2 focus grid on wide layouts', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = _FakeLiveService(count: 4);
    addTearDown(service.client.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          liveServiceProvider.overrideWith((ref) async => service),
          accountProvider.overrideWith(_FixtureAccount.new),
          followedLiveProvider.overrideWith((ref) async => const <LiveRoom>[]),
        ],
        child: const MaterialApp(home: Scaffold(body: LivePage())),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // No extra title row above the focus wall.
    expect(find.text('焦点直播'), findsNothing);
    for (var roomId = 1; roomId <= 4; roomId++) {
      expect(find.byKey(Key('live-hero-grid-$roomId')), findsOneWidget);
    }
    expect(find.byKey(const Key('live-hero-focus-rail')), findsNothing);

    final stage = tester.getRect(find.byKey(const Key('live-hero-stage')));
    expect(stage.height, closeTo(352, 0.01));
    // The 2x2 wall is flush with the main preview at top and bottom.
    expect(
      tester.getRect(find.byKey(const Key('live-hero-grid-4'))).bottom,
      closeTo(stage.bottom, 0.01),
    );
    expect(tester.takeException(), isNull);

    // Narrow layouts lock the right rail to 272px instead of expanding it.
    tester.view.physicalSize = const Size(900, 800);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final rail = find.byKey(const Key('live-hero-focus-rail'));
    expect(rail, findsOneWidget);
    expect(tester.getSize(rail).width, 272);
    expect(tester.takeException(), isNull);
  });
}
