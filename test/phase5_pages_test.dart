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
  _FakeLiveService({this.count = 3, this.customRooms})
    : super(BiliDioClient(cookies: CookieService(CookieJar())));

  final int count;
  final List<LiveRoom>? customRooms;

  @override
  Future<LiveRoomPage> rooms({int page = 1, int pageSize = 20}) async {
    final list =
        customRooms ??
        List.generate(
          count,
          (index) => LiveRoom(
            roomId: index + 1,
            uid: index + 1,
            title: '测试直播间$index',
            coverUrl: '',
            ownerName: '主播$index',
            ownerFace: '',
            areaName: index.isEven ? 'CS2' : '虚拟主播',
            parentAreaName: index.isEven ? '网游' : '虚拟主播',
            areaId: index.isEven ? 86 : 371,
            parentAreaId: index.isEven ? 2 : 9,
            online: 1234 + index,
            live: true,
          ),
        );
    return LiveRoomPage(rooms: list, hasMore: false);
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

  testWidgets('live page uses sticky header, frameless followed cards, and expands on overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = _FakeLiveService(count: 8);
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
        areaName: index == 0 ? 'CS2' : '虚拟主播',
        parentAreaName: index == 0 ? '网游' : '虚拟主播',
        areaId: index == 0 ? 86 : 371,
        parentAreaId: index == 0 ? 2 : 9,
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

    // Sticky top header + area capsules sit at the very top; 1+4 Bento wall is gone.
    expect(find.text('直播中心'), findsOneWidget);
    expect(find.byKey(const Key('live-sticky-header')), findsOneWidget);
    expect(find.byKey(const Key('live-area-all')), findsOneWidget);
    expect(find.byKey(const Key('live-area-online')), findsOneWidget);
    expect(find.byKey(const Key('live-hero-stage')), findsNothing);
    expect(find.byType(BackdropFilter), findsNothing);

    // Followed strip is frameless, shows count badge & real secondary area name.
    expect(find.text('关注在播'), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
    expect(find.text('关注主播0 · CS2'), findsOneWidget);
    expect(find.textContaining('手游直播'), findsNothing);
    expect(find.byKey(const Key('followed-live-prev')), findsOneWidget);
    expect(find.byKey(const Key('followed-live-next')), findsOneWidget);
    expect(find.byKey(const Key('followed-live-expand')), findsOneWidget);

    final cards = <Finder>[
      for (var index = 0; index < 12; index++)
        find.byKey(ValueKey('followed-live-card-${100 + index}')),
    ];
    for (final card in cards) {
      expect(card, findsOneWidget);
    }
    final collapsedTops = {
      for (final card in cards) tester.getTopLeft(card).dy.round(),
    };
    expect(collapsedTops.length, 1, reason: 'collapsed cards must share one row');

    // Expand toggles into multi-row grid while anchoring the first row.
    final topBeforeExpand = tester.getTopLeft(cards.first).dy;
    await tester.tap(find.byKey(const Key('followed-live-expand')));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('收起'), findsOneWidget);
    final topAfterExpand = tester.getTopLeft(cards.first).dy;
    expect(topAfterExpand, closeTo(topBeforeExpand, 0.5));
    final expandedTops = {
      for (final card in cards) tester.getTopLeft(card).dy.round(),
    };
    expect(expandedTops.length, greaterThan(1));

    // Main header stays pinned during scroll into the main live grid.
    final headerTopBefore = tester
        .getTopLeft(find.byKey(const Key('live-sticky-header')))
        .dy;
    await tester.scrollUntilVisible(
      find.byType(LiveRoomCard).first,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    final headerTopAfter = tester
        .getTopLeft(find.byKey(const Key('live-sticky-header')))
        .dy;
    final scrollOffset = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position
        .pixels;
    expect(scrollOffset, greaterThan(100));
    expect(headerTopAfter, closeTo(headerTopBefore, 0.5));
    expect(find.byType(LiveRoomCard), findsAtLeastNWidgets(1));
    expect(tester.takeException(), isNull);

    // Narrow mobile width renders without overflow.
    tester.view.physicalSize = const Size(360, 800);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
  });

  testWidgets('live page hides followed arrows when cards fit and deduplicates rooms', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final followed = List.generate(
      4,
      (index) => LiveRoom(
        roomId: 200 + index,
        uid: 200 + index,
        title: '关注房间$index',
        coverUrl: '',
        ownerName: '关注UP$index',
        ownerFace: '',
        areaName: index == 0 ? 'CS2' : '英雄联盟',
        parentAreaName: '网游',
        areaId: 86,
        parentAreaId: 2,
        online: 5000 + index,
        live: true,
      ),
    );
    final mainRooms = [
      // Duplicate of followed[0] (must be excluded on "全部")
      followed.first,
      // Duplicate roomId within main list itself (must appear only once)
      const LiveRoom(
        roomId: 901,
        uid: 901,
        title: '热门网游房间',
        coverUrl: '',
        ownerName: '主播A',
        ownerFace: '',
        areaName: 'CS2',
        parentAreaName: '网游',
        areaId: 86,
        parentAreaId: 2,
        online: 71000,
        live: true,
      ),
      const LiveRoom(
        roomId: 901,
        uid: 901,
        title: '热门网游房间',
        coverUrl: '',
        ownerName: '主播A',
        ownerFace: '',
        areaName: 'CS2',
        parentAreaName: '网游',
        areaId: 86,
        parentAreaId: 2,
        online: 71000,
        live: true,
      ),
      const LiveRoom(
        roomId: 902,
        uid: 902,
        title: '虚拟主播房间',
        coverUrl: '',
        ownerName: '主播B',
        ownerFace: '',
        areaName: '虚拟主播',
        parentAreaName: '虚拟主播',
        areaId: 371,
        parentAreaId: 9,
        online: 155,
        live: true,
      ),
    ];
    final service = _FakeLiveService(customRooms: mainRooms);
    addTearDown(service.client.close);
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

    // All 4 followed cards fit cleanly in one row on 1440px -> no arrows/expand.
    expect(find.byKey(const Key('followed-live-prev')), findsNothing);
    expect(find.byKey(const Key('followed-live-next')), findsNothing);
    expect(find.byKey(const Key('followed-live-expand')), findsNothing);

    // Room 200 appears once in followed strip and NOT duplicated in main grid.
    expect(find.text('关注房间0'), findsOneWidget);
    // Room 901 appears strictly once despite being duplicated in feed response.
    expect(find.text('热门网游房间'), findsOneWidget);
    // Without watched_show data, the card pill labels legacy online as 人气,
    // never as real-time online viewers or cumulative watched people.
    expect(find.text('7.1万 人气'), findsOneWidget);
    expect(find.text('155 人气'), findsOneWidget);
    expect(find.text('LIVE'), findsNWidgets(2));
    expect(find.byKey(const Key('live-hero-stage')), findsNothing);

    // Switching area keeps sticky header top fixed and filters out non-matching rooms.
    final headerRectBefore = tester.getRect(
      find.byKey(const Key('live-sticky-header')),
    );
    await tester.tap(find.byKey(const Key('live-area-online')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final headerRectAfter = tester.getRect(
      find.byKey(const Key('live-sticky-header')),
    );
    expect(headerRectAfter, headerRectBefore);
    expect(find.text('热门网游房间'), findsOneWidget);
    expect(find.text('虚拟主播房间'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
