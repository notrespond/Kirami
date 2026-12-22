import 'package:bilipure/core/live/bili_live_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/live_room.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/live_providers.dart';
import 'package:bilipure/ui/pages/live/live_page.dart';
import 'package:bilipure/ui/widgets/bili_video_card.dart';
import 'package:bilipure/ui/widgets/live_room_card.dart';
import 'package:bilipure/ui/widgets/media_card_hover.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _HoverAccountController extends AccountController {
  @override
  Future<Account?> build() async => const Account(
    mid: 1,
    name: '测试用户',
    avatarUrl: '',
    vip: VipInfo(type: 0, status: 0),
  );
}

class _HoverLiveService extends BiliLiveService {
  _HoverLiveService({required this.mainRooms})
    : super(BiliDioClient(cookies: CookieService(CookieJar())));

  final List<LiveRoom> mainRooms;

  @override
  Future<LiveRoomPage> rooms({int page = 1, int pageSize = 20}) async =>
      LiveRoomPage(rooms: mainRooms, hasMore: false);

  @override
  Future<List<LiveRoom>> followedRooms({int pageSize = 50}) async =>
      const <LiveRoom>[];
}

const _followedRoom = LiveRoom(
  roomId: 200,
  uid: 200,
  title: '关注主播间',
  coverUrl: '',
  ownerName: '关注主播',
  ownerFace: '',
  areaName: 'CS2',
  parentAreaName: '网游',
  areaId: 86,
  parentAreaId: 2,
  online: 1234,
  watchedText: '1.2万',
  live: true,
);

const _recommendedRoom = LiveRoom(
  roomId: 901,
  uid: 901,
  title: '推荐直播房间',
  coverUrl: '',
  ownerName: '推荐主播',
  ownerFace: '',
  areaName: '绝区零',
  parentAreaName: '手游',
  areaId: 2,
  parentAreaId: 3,
  online: 71000,
  watchedText: '7.1万',
  live: true,
);

Widget _host({
  required ThemeData theme,
  required Widget child,
  required _HoverLiveService service,
}) {
  return ProviderScope(
    overrides: [
      accountProvider.overrideWith(_HoverAccountController.new),
      liveServiceProvider.overrideWith((ref) async => service),
      followedLiveProvider.overrideWith((ref) async => const [_followedRoom]),
    ],
    child: MaterialApp(theme: theme, home: Scaffold(body: child)),
  );
}

Future<void> _pumpLivePage(
  WidgetTester tester, {
  required _HoverLiveService service,
  bool isDark = false,
}) async {
  tester.view.physicalSize = const Size(1280, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    _host(
      theme: ThemeData(
        brightness: isDark ? Brightness.dark : Brightness.light,
        useMaterial3: true,
      ),
      service: service,
      child: const LivePage(),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<TestGesture> _mouseGesture(WidgetTester tester) async {
  final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await gesture.addPointer(location: Offset.zero);
  addTearDown(gesture.removePointer);
  await tester.pump();
  return gesture;
}

BoxDecoration _frameDecoration(WidgetTester tester, Key key) {
  final container = tester.widget<AnimatedContainer>(find.byKey(key));
  return container.decoration! as BoxDecoration;
}

AnimatedOpacity _opacity(WidgetTester tester, Key key) =>
    tester.widget<AnimatedOpacity>(find.byKey(key));

void main() {
  test('touch pointers never own sticky card hover', () {
    expect(
      acceptsCardHoverPointer(const PointerHoverEvent(kind: PointerDeviceKind.mouse)),
      isTrue,
    );
    expect(
      acceptsCardHoverPointer(const PointerHoverEvent(kind: PointerDeviceKind.trackpad)),
      isTrue,
    );
    expect(
      acceptsCardHoverPointer(const PointerHoverEvent(kind: PointerDeviceKind.touch)),
      isFalse,
    );
    expect(
      acceptsCardHoverPointer(const PointerHoverEvent(kind: PointerDeviceKind.stylus)),
      isFalse,
    );
    expect(
      acceptsCardHoverPointer(const PointerHoverEvent(kind: PointerDeviceKind.touch)),
      isFalse,
    );
  });

  for (final isDark in [false, true]) {
    final mode = isDark ? 'dark' : 'light';

    testWidgets('live cards share home hover tokens in $mode mode', (tester) async {
      final service = _HoverLiveService(mainRooms: const [_recommendedRoom]);
      addTearDown(service.client.close);
      await _pumpLivePage(tester, service: service, isDark: isDark);

      final cs = Theme.of(
        tester.element(find.byType(LiveRoomCard)),
      ).colorScheme;
      final expectedTokens = MediaCardHoverTokens.resolve(
        cs: cs,
        isDark: isDark,
        accentColor: null,
      );
      final gesture = await _mouseGesture(tester);

      // Followed card.
      final followed = find.byKey(const ValueKey('followed-live-card-200'));
      expect(
        find.descendant(of: followed, matching: find.byType(ScaleTransition)),
        findsNothing,
      );
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byKey(const Key('quick-watch-later')), findsNothing);
      expect(find.text('稍后再看'), findsNothing);

      expect(
        _opacity(tester, const Key('followed-live-play-opacity')).opacity,
        0,
      );
      expect(
        _opacity(tester, const Key('followed-live-hover-scrim')).opacity,
        0,
      );
      await gesture.moveTo(tester.getCenter(followed));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(
        _opacity(tester, const Key('followed-live-play-opacity')).opacity,
        1,
      );
      expect(
        _opacity(tester, const Key('followed-live-hover-scrim')).opacity,
        1,
      );
      final followedOpacity = tester.widget<AnimatedOpacity>(
        find.byKey(const Key('followed-live-play-opacity')),
      );
      expect(followedOpacity.duration, kMediaCardPlayDuration);
      expect(followedOpacity.curve, kMediaCardHoverCurve);

      final followedFrame = tester.widget<AnimatedContainer>(
        find.byKey(const Key('followed-live-hover-frame')),
      );
      expect(followedFrame.duration, kMediaCardHoverDuration);
      expect(followedFrame.curve, kMediaCardHoverCurve);
      expect(followedFrame.padding, const EdgeInsets.all(kMediaCardHoverPadding));
      final followedDecoration = _frameDecoration(
        tester,
        const Key('followed-live-hover-frame'),
      );
      expect(
        followedDecoration.borderRadius,
        BorderRadius.circular(kMediaCardOuterRadius),
      );
      final followedBorder = followedDecoration.border! as Border;
      expect(followedBorder.top.color, expectedTokens.hoverBorder);
      expect((followedDecoration.gradient! as LinearGradient).colors.first,
          expectedTokens.hoverBgStart);
      expect(followedDecoration.boxShadow, isNotEmpty);
      final followedTitle = tester.widget<AnimatedDefaultTextStyle>(
        find.byKey(const Key('followed-live-title')),
      );
      expect(followedTitle.duration, kMediaCardTitleDuration);
      expect(followedTitle.style.color, expectedTokens.titleHoverColor);
      expect(find.byKey(const Key('followed-live-play-badge')), findsOneWidget);
      expect(find.byIcon(Icons.play_arrow_rounded), findsWidgets);

      // Recommended live grid card.
      final gridCard = find.byType(LiveRoomCard).first;
      await tester.ensureVisible(gridCard);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: gridCard, matching: find.byType(ScaleTransition)),
        findsNothing,
      );
      expect(
        _opacity(tester, const Key('live-card-play-opacity')).opacity,
        0,
      );
      await gesture.moveTo(tester.getCenter(gridCard));
      await tester.pumpAndSettle();
      expect(
        _opacity(tester, const Key('live-card-play-opacity')).opacity,
        1,
      );
      expect(
        _opacity(tester, const Key('live-card-hover-scrim')).opacity,
        1,
      );
      final gridDecoration = _frameDecoration(
        tester,
        const Key('live-card-hover-frame'),
      );
      expect(
        gridDecoration.borderRadius,
        BorderRadius.circular(kMediaCardOuterRadius),
      );
      expect(
        (gridDecoration.border! as Border).top.color,
        expectedTokens.hoverBorder,
      );
      expect(
        tester
            .widget<AnimatedDefaultTextStyle>(
              find.byKey(const Key('live-card-title')),
            )
            .style
            .color,
        expectedTokens.titleHoverColor,
      );
      // The live metric pill sits above the scrim in the cover stack.
      final coverStack =
          tester
                  .widget<ClipRRect>(
                    find.descendant(
                      of: gridCard,
                      matching: find.byType(ClipRRect),
                    ).first,
                  )
                  .child
              as Stack;
      final overlayIndex = coverStack.children.indexWhere(
        (child) => child is CardCoverHoverOverlay,
      );
      final pillIndex = coverStack.children.indexWhere(
        (child) => child is Positioned,
      );
      expect(overlayIndex, greaterThanOrEqualTo(0));
      expect(pillIndex, greaterThan(overlayIndex));
      expect(find.byKey(const Key('live-card-play-badge')), findsOneWidget);

      // Leaving clears the hover state.
      await gesture.moveTo(const Offset(1, 1));
      await tester.pumpAndSettle();
      expect(
        _opacity(tester, const Key('live-card-play-opacity')).opacity,
        0,
      );
      expect(
        _opacity(tester, const Key('followed-live-play-opacity')).opacity,
        0,
      );
    });
  }

  testWidgets('live hover surface matches home video card hover surface', (
    tester,
  ) async {
    final service = _HoverLiveService(mainRooms: const [_recommendedRoom]);
    addTearDown(service.client.close);
    await _pumpLivePage(tester, service: service);
    final gesture = await _mouseGesture(tester);
    final gridCard = find.byType(LiveRoomCard).first;
    await tester.ensureVisible(gridCard);
    await tester.pumpAndSettle();
    await gesture.moveTo(tester.getCenter(gridCard));
    await tester.pumpAndSettle();
    final liveFrame = tester.widget<AnimatedContainer>(
      find.byKey(const Key('live-card-hover-frame')),
    );
    final liveDecoration = liveFrame.decoration! as BoxDecoration;

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData(brightness: Brightness.light, useMaterial3: true),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                height: BiliVideoCard.estimatedHeight(300),
                child: BiliVideoCard(
                  video: const BiliVideoItemData(
                    id: 'hover-match',
                    bvid: 'BV1GJ411x7h7',
                    title: '视频标题',
                    upName: '作者',
                    viewsText: '1.2万',
                    duration: '01:30',
                    badge: '动画',
                  ),
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final videoCard = find.byType(BiliVideoCard);
    await gesture.moveTo(tester.getCenter(videoCard));
    await tester.pumpAndSettle();
    final videoFrame = tester.widget<AnimatedContainer>(
      find.byKey(const Key('video-card-hover-frame')),
    );
    final videoDecoration = videoFrame.decoration! as BoxDecoration;

    expect(videoFrame.padding, liveFrame.padding);
    expect(videoFrame.duration, liveFrame.duration);
    expect(videoFrame.curve, liveFrame.curve);
    expect(videoDecoration.borderRadius, liveDecoration.borderRadius);
    expect(
      (videoDecoration.border! as Border).top.color,
      (liveDecoration.border! as Border).top.color,
    );
    expect(
      (videoDecoration.gradient! as LinearGradient).colors,
      (liveDecoration.gradient! as LinearGradient).colors,
    );
    expect(
      find.descendant(of: videoCard, matching: find.byType(CardCoverHoverScrim)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: videoCard, matching: find.byType(CardHoverPlayBadge)),
      findsOneWidget,
    );
  });

  testWidgets('touch move/down does not leave a sticky live card hover', (
    tester,
  ) async {
    final service = _HoverLiveService(mainRooms: const [_recommendedRoom]);
    addTearDown(service.client.close);
    await _pumpLivePage(tester, service: service);
    final card = find.byKey(const ValueKey('followed-live-card-200'));
    final center = tester.getCenter(card);
    final touch = await tester.createGesture(kind: PointerDeviceKind.touch);
    await touch.addPointer(location: center);
    await touch.down(center);
    await tester.pump();
    await touch.cancel();
    await touch.removePointer();
    await tester.pumpAndSettle();
    expect(
      _opacity(tester, const Key('followed-live-play-opacity')).opacity,
      0,
    );
    final decoration = _frameDecoration(
      tester,
      const Key('followed-live-hover-frame'),
    );
    expect((decoration.gradient! as LinearGradient).colors.first.a, 0);
  });
}
