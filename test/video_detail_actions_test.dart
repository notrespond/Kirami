import 'package:bilipure/core/player/video_action_service.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/video_detail.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/content_providers.dart';
import 'package:bilipure/providers/player_providers.dart';
import 'package:bilipure/ui/widgets/bili_video_card.dart';
import 'package:bilipure/ui/widgets/video_detail_actions.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_content_service.dart';

class _SignedInAccount extends AccountController {
  @override
  Future<Account?> build() async => const Account(
    mid: 9,
    name: '测试用户',
    avatarUrl: '',
    vip: VipInfo(type: 0, status: 0),
    coins: 10,
  );

  @override
  Future<void> refresh() async {}
}

class _AnonymousAccount extends AccountController {
  @override
  Future<Never?> build() async => null;
}

class _FakeVideoActionService implements VideoActionService {
  int likeCalls = 0;
  int tripleCalls = 0;
  int coinCalls = 0;
  int lastCoinCount = 0;
  bool lastSelectLike = false;
  int favoriteCalls = 0;
  List<int> lastAddIds = const [];
  int followCalls = 0;
  int dynamicCalls = 0;
  bool following = false;
  bool favorited = false;

  @override
  Future<VideoRelationState> relationState(int aid) async =>
      const VideoRelationState(
        liked: false,
        coinCount: 0,
        favorited: false,
        following: false,
      );

  @override
  Future<void> like({required int aid, required bool liked}) async {
    likeCalls++;
  }

  @override
  Future<void> triple(int aid) async {
    tripleCalls++;
  }

  @override
  Future<void> coin({
    required int aid,
    required int count,
    required bool selectLike,
  }) async {
    coinCalls++;
    lastCoinCount = count;
    lastSelectLike = selectLike;
  }

  @override
  Future<List<FavoriteFolder>> folders(int mid, {int rid = 0}) async => const [
    FavoriteFolder(id: 42, title: '默认收藏夹', count: 7, selected: false),
  ];

  @override
  Future<void> favorite({
    required int aid,
    required List<int> addIds,
    required List<int> delIds,
  }) async {
    favoriteCalls++;
    lastAddIds = addIds;
  }

  @override
  Future<FavoriteFolder> createFolder({
    required String title,
    String intro = '',
    required bool isPrivate,
  }) async => FavoriteFolder(
    id: 77,
    title: title,
    count: 0,
    selected: true,
    attr: isPrivate ? 3 : 2,
    intro: intro,
  );

  @override
  Future<FavoriteFolder?> folderInfo(int mediaId) async => null;

  @override
  Future<void> editFolder({
    required int mediaId,
    required String title,
    String intro = '',
    required bool isPrivate,
  }) async {}

  @override
  Future<void> deleteFolder(int mediaId) async {}

  @override
  Future<void> removeFromFolder({
    required int mediaId,
    required List<int> aids,
  }) async {}

  @override
  Future<void> cleanInvalid(int mediaId) async {}

  @override
  Future<void> follow({required int mid, required bool follow}) async {
    followCalls++;
    following = follow;
  }

  @override
  Future<void> createDynamic(String text) async {
    dynamicCalls++;
  }
}

VideoDetail _video({int ownerMid = 55, String ownerName = 'UP 主'}) => VideoDetail(
  aid: 123,
  bvid: 'BV1GJ411x7h7',
  title: '互动测试视频',
  tid: 21,
  cid: 100,
  duration: const Duration(minutes: 10),
  pic: '',
  ownerName: ownerName,
  ownerFace: '',
  description: '测试简介',
  viewCount: 10000,
  danmakuCount: 200,
  pages: const [],
  likeCount: 100,
  coinCount: 20,
  favoriteCount: 30,
  shareCount: 40,
  ownerMid: ownerMid,
);

Future<void> _pump(
  WidgetTester tester,
  _FakeVideoActionService service, {
  required bool loggedIn,
  double width = 1000,
  String ownerName = 'UP 主',
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        videoActionServiceProvider.overrideWith((ref) async => service),
        contentServiceProvider.overrideWith(
          (ref) async => FakeContentService(followerCount: 12345),
        ),
        accountProvider.overrideWith(
          loggedIn ? _SignedInAccount.new : _AnonymousAccount.new,
        ),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: width,
            child: SingleChildScrollView(
              child: VideoDetailActions(
                video: _video(ownerName: ownerName),
                position: const Duration(minutes: 2, seconds: 18),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('video actions like, triple, coin, favorite and follow', (
    tester,
  ) async {
    final service = _FakeVideoActionService();
    await _pump(tester, service, loggedIn: true);

    expect(find.byKey(const Key('video-triple')), findsNothing);
    expect(
      tester.getCenter(find.byKey(const Key('video-cache'))).dy,
      closeTo(tester.getCenter(find.byKey(const Key('video-like'))).dy, 0.5),
    );

    await tester.tap(find.byKey(const Key('video-like')));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(service.likeCalls, 1);
    expect(find.text('101'), findsOneWidget);

    await tester.longPress(find.byKey(const Key('video-like')));
    await tester.pumpAndSettle();
    expect(service.tripleCalls, 1);

    await tester.tap(find.byKey(const Key('video-coin')));
    await tester.pumpAndSettle();
    expect(find.text('硬币余额 10'), findsOneWidget);
    await tester.tap(find.byKey(const Key('coin-confirm')));
    await tester.pumpAndSettle();
    expect(service.coinCalls, 1);
    expect(service.lastCoinCount, 1);
    expect(service.lastSelectLike, isTrue);

    await tester.tap(find.byKey(const Key('video-favorite')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('favorite-folder-42')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('favorite-confirm')));
    await tester.pumpAndSettle();
    expect(service.favoriteCalls, 1);
    expect(service.lastAddIds, [42]);

    await tester.tap(find.byKey(const Key('video-follow')));
    await tester.pumpAndSettle();
    expect(service.followCalls, 1);
    expect(service.following, isTrue);
  });

  testWidgets('favorite dialog creates a folder and selects it', (tester) async {
    final service = _FakeVideoActionService();
    await _pump(tester, service, loggedIn: true);

    await tester.tap(find.byKey(const Key('video-favorite')));
    await tester.pumpAndSettle();
    expect(find.text('收藏到收藏夹'), findsOneWidget);
    expect(find.text('默认收藏夹'), findsOneWidget);
    expect(find.text('7 个内容'), findsOneWidget);

    await tester.tap(find.byKey(const Key('favorite-create-toggle')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('favorite-create-title')),
      '新建夹',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('favorite-create-submit')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('favorite-folder-77')), findsOneWidget);
    await tester.tap(find.byKey(const Key('favorite-confirm')));
    await tester.pumpAndSettle();
    expect(service.favoriteCalls, 1);
    expect(service.lastAddIds, [77]);
  });

  testWidgets('actions stay on one row and collapse cache at narrow widths', (
    tester,
  ) async {
    final service = _FakeVideoActionService();
    for (final width in [320.0, 350.0]) {
      await _pump(tester, service, loggedIn: false, width: width);
      expect(find.byKey(const Key('video-triple')), findsNothing);
      expect(find.text('缓存'), findsNothing);
      expect(
        tester.getCenter(find.byKey(const Key('video-cache'))).dy,
        closeTo(tester.getCenter(find.byKey(const Key('video-like'))).dy, 0.5),
      );
      expect(tester.takeException(), isNull);
    }
    await _pump(tester, service, loggedIn: false, width: 380);
    expect(find.text('缓存'), findsOneWidget);
    expect(
      tester.getCenter(find.byKey(const Key('video-cache'))).dy,
      closeTo(tester.getCenter(find.byKey(const Key('video-like'))).dy, 0.5),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('share modal includes the current timestamp', (tester) async {
    final service = _FakeVideoActionService();
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          final data = call.arguments as Map?;
          copied = data?['text'] as String?;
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
    await _pump(tester, service, loggedIn: true);

    await tester.tap(find.byKey(const Key('video-share')));
    await tester.pumpAndSettle();
    final text = tester
        .widget<SelectableText>(find.byType(SelectableText))
        .data;
    expect(text, contains('?t=138'));
    await tester.tap(find.byKey(const Key('share-copy-link')));
    await tester.pumpAndSettle();
    expect(copied, contains('?t=138'));
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
  });

  testWidgets('anonymous action shows a login prompt without a request', (
    tester,
  ) async {
    final service = _FakeVideoActionService();
    await _pump(tester, service, loggedIn: false);
    await tester.tap(find.byKey(const Key('video-like')));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.text('请先登录后再操作'), findsOneWidget);
    expect(service.likeCalls, 0);
  });

  testWidgets('owner profile row and follow pill show M3E hover highlight', (
    tester,
  ) async {
    final service = _FakeVideoActionService();
    await _pump(tester, service, loggedIn: false);

    final ownerHoverFinder = find.byKey(const Key('owner-profile-hover'));
    final ownerAvatarFinder = find.byKey(const Key('owner-profile-avatar'));
    final followPillFinder = find.descendant(
      of: find.byKey(const Key('video-follow')),
      matching: find.byType(AnimatedContainer),
    );

    BoxDecoration ownerDeco() =>
        tester.widget<AnimatedContainer>(ownerHoverFinder).decoration!
            as BoxDecoration;
    BoxDecoration avatarForeground() =>
        tester.widget<AnimatedContainer>(ownerAvatarFinder).foregroundDecoration!
            as BoxDecoration;
    BoxDecoration followDeco() =>
        tester.widget<AnimatedContainer>(followPillFinder).decoration!
            as BoxDecoration;

    expect(ownerDeco().color, Colors.transparent);
    expect(avatarForeground().border?.top.color, Colors.transparent);
    final idleFollowColor = followDeco().color;

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);

    await mouse.moveTo(tester.getCenter(ownerHoverFinder));
    await tester.pumpAndSettle();
    expect(ownerDeco().color, isNot(Colors.transparent));
    expect(avatarForeground().border?.top.color, isNot(Colors.transparent));

    await mouse.moveTo(tester.getCenter(find.byKey(const Key('video-follow'))));
    await tester.pumpAndSettle();
    expect(ownerDeco().color, Colors.transparent);
    expect(followDeco().color, isNot(idleFollowColor));
  });

  testWidgets('redundant profile, follow and labeled cache tooltips are omitted', (
    tester,
  ) async {
    final service = _FakeVideoActionService();
    await _pump(tester, service, loggedIn: true, ownerName: '测试UP');

    expect(find.byTooltip('进入 测试UP 主页'), findsNothing);
    expect(find.byTooltip('关注'), findsNothing);
    expect(find.byTooltip('取消关注'), findsNothing);
    expect(find.byTooltip('缓存'), findsNothing);
    expect(find.byTooltip('点赞 · 双击或长按三连'), findsOneWidget);
    expect(find.byTooltip('投币'), findsOneWidget);
    expect(find.byTooltip('收藏'), findsOneWidget);
    expect(find.byTooltip('分享'), findsOneWidget);
  });

  testWidgets('BiliVideoCard omits owner profile hover tooltip', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: BiliVideoCard.estimatedHeight(300),
              child: BiliVideoCard(
                video: const BiliVideoItemData(
                  id: 'card-tooltip-check',
                  bvid: 'BV1GJ411x7h7',
                  ownerMid: 55,
                  title: '视频卡片标题',
                  upName: '测试UP',
                  viewsText: '4.5万',
                  duration: '03:20',
                  badge: '',
                ),
                onTap: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byTooltip('进入 测试UP 主页'), findsNothing);
  });
}
