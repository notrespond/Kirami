import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/core/player/shader_service.dart';
import 'package:bilipure/models/video_detail.dart';
import 'package:bilipure/ui/widgets/bili_vip_badge.dart';
import 'package:bilipure/ui/widgets/floating_glass_player_dock.dart';
import 'package:cookie_jar/cookie_jar.dart';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('player dock fits desktop and narrow docks without overflow', (
    tester,
  ) async {
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    final session = PlayerSession(service: BiliPlaybackService(client));
    session.video = const VideoDetail(
      aid: 1,
      bvid: 'BV1GJ411x7h7',
      title: '播放器测试',
      tid: 21,
      cid: 100,
      duration: Duration(minutes: 1),
      pic: '',
      ownerName: 'UP',
      ownerFace: '',
      description: '',
      viewCount: 1,
      danmakuCount: 1,
      pages: [],
    );
    addTearDown(() {
      session.dispose();
      client.close();
    });
    for (final entry in [
      (1120.0, 657.0),
      (1360.0, 830.0),
      (1536.0, 1000.0),
      (360.0, 292.0),
    ]) {
      final viewport = entry.$1;
      final width = entry.$2;
      tester.view.physicalSize = Size(viewport, 720);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: FloatingGlassPlayerDock(
                  session: session,
                  onStepFrame: (_) {},
                  onStartPip: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'dock width $width');
      final hasInput = width > 440;
      expect(find.byType(TextField), hasInput ? findsOneWidget : findsNothing);
      expect(
        find.byKey(const Key('player-settings')),
        width > 720 ? findsOneWidget : findsNothing,
      );
      expect(
        find.byKey(const Key('player-next')),
        width > 580 ? findsOneWidget : findsNothing,
      );
      expect(
        find.byKey(const Key('player-quality')),
        width > 580 ? findsOneWidget : findsNothing,
      );
      // Membership badges live only inside the quality popover, never on the
      // control bar itself.
      if (width > 580) expect(find.byType(BiliVipBadge), findsNothing);
      expect(
        find.byKey(const Key('player-prev-frame')),
        width >= 780 ? findsOneWidget : findsNothing,
      );
      expect(
        find.byKey(const Key('player-next-frame')),
        width >= 780 ? findsOneWidget : findsNothing,
      );
      expect(
        find.byKey(const Key('player-pip')),
        width >= 780 ? findsOneWidget : findsNothing,
      );
      if (width > 440) {
        final time = tester.widget<Text>(
          find.byKey(const Key('player-position')),
        );
        expect(time.data?.contains(' / ') ?? false, width >= 600);
      } else {
        expect(find.byKey(const Key('player-position')), findsNothing);
      }
      if (hasInput) {
        final field = tester.widget<TextField>(find.byType(TextField));
        expect(field.maxLines, 1);
        expect(field.style?.fontSize, 12);
        expect(field.style?.height, 1.2);
        expect(field.style?.leadingDistribution, TextLeadingDistribution.even);
        expect(field.strutStyle?.forceStrutHeight, isTrue);
        expect(field.decoration, isNull);
        await tester.tap(find.byType(TextField));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.getSize(find.byType(TextField)).width, greaterThan(0));
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        expect(tester.takeException(), isNull, reason: 'dock width $width');
      }
    }
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('wide dock exposes stage controls and volume percentage', (
    tester,
  ) async {
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    final session = PlayerSession(service: BiliPlaybackService(client));
    session.volume = 100;
    session.video = const VideoDetail(
      aid: 1,
      bvid: 'BV1GJ411x7h7',
      title: '播放器测试',
      tid: 21,
      cid: 100,
      duration: Duration(minutes: 1),
      pic: '',
      ownerName: 'UP',
      ownerFace: '',
      description: '',
      viewCount: 1,
      danmakuCount: 1,
      pages: [],
    );
    var frameSteps = 0;
    var pipStarts = 0;
    final feedbackMessages = <String>[];
    addTearDown(() {
      session.dispose();
      client.close();
    });
    tester.view.physicalSize = const Size(1200, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 1200,
              child: FloatingGlassPlayerDock(
                session: session,
                onStepFrame: (_) => frameSteps++,
                onStartPip: () => pipStarts++,
                onFeedback: (msg, _) => feedbackMessages.add(msg),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('player-play-glyph')), findsOneWidget);
    expect(find.byKey(const Key('player-prev-frame')), findsOneWidget);
    expect(find.byKey(const Key('player-next-frame')), findsOneWidget);
    expect(find.byKey(const Key('player-pip')), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const Key('player-volume-slider'))).width,
      0,
    );

    await tester.tap(find.byKey(const Key('player-prev-frame')));
    await tester.tap(find.byKey(const Key('player-pip')));
    expect(frameSteps, 1);
    expect(pipStarts, 1);

    final volumeRegion = tester.widget<MouseRegion>(
      find.byKey(const Key('player-volume-hover')),
    );
    volumeRegion.onEnter!(const PointerEnterEvent(position: Offset.zero));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(
      tester.getSize(find.byKey(const Key('player-volume-slider'))).width,
      closeTo(126, 2),
    );
    expect(find.text('100%'), findsOneWidget);
    // Above 1080px the secondary group never collapses, so both stage
    // controls remain directly hittable while the volume slider expands.
    expect(
      find.byKey(const Key('player-prev-frame')).hitTestable(),
      findsOneWidget,
    );
    expect(find.byKey(const Key('player-pip')).hitTestable(), findsOneWidget);
    final volumeTarget = tester.getCenter(
      find.byKey(const Key('player-volume-control')),
    );
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: volumeTarget,
        scrollDelta: const Offset(0, 1),
      ),
    );
    await tester.pump();
    expect(session.volume, 95);
    await tester.tap(find.byKey(const Key('player-volume')));
    await tester.pump();
    expect(feedbackMessages, isEmpty);

    volumeRegion.onExit!(const PointerExitEvent(position: Offset.zero));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(
      find.byKey(const Key('player-prev-frame')).hitTestable(),
      findsOneWidget,
    );
    expect(find.byKey(const Key('player-pip')).hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('volume hover and secondary group share one layout clock', (
    tester,
  ) async {
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    final session = PlayerSession(service: BiliPlaybackService(client));
    session.video = const VideoDetail(
      aid: 1,
      bvid: 'BV1GJ411x7h7',
      title: '播放器测试',
      tid: 21,
      cid: 100,
      duration: Duration(minutes: 1),
      pic: '',
      ownerName: 'UP',
      ownerFace: '',
      description: '',
      viewCount: 1,
      danmakuCount: 1,
      pages: [],
    );
    addTearDown(() {
      session.dispose();
      client.close();
    });
    tester.view.physicalSize = const Size(1000, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 1000,
            child: FloatingGlassPlayerDock(
              session: session,
              onStepFrame: (_) {},
              onStartPip: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    double rightWidth() =>
        tester.getSize(find.byKey(const Key('dock-right'))).width;
    double inputWidth() =>
        tester.getSize(find.byKey(const Key('danmaku-input'))).width;
    double volumeWidth() =>
        tester.getSize(find.byKey(const Key('player-volume-slider'))).width;

    final collapsedRight = rightWidth();
    final stableInput = inputWidth();
    expect(volumeWidth(), 0);

    final volumeRegion = tester.widget<MouseRegion>(
      find.byKey(const Key('player-volume-hover')),
    );
    volumeRegion.onEnter!(const PointerEnterEvent(position: Offset.zero));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    final midVolume = volumeWidth();
    expect(midVolume, greaterThan(0));
    expect(midVolume, lessThan(126));
    expect(rightWidth(), lessThan(collapsedRight));

    await tester.pump(const Duration(milliseconds: 600));
    expect(volumeWidth(), closeTo(126, 0.5));
    expect(rightWidth(), lessThan(collapsedRight - 60));
    expect(inputWidth(), closeTo(stableInput, 36));

    volumeRegion.onExit!(const PointerExitEvent(position: Offset.zero));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 600));
    expect(volumeWidth(), closeTo(0, 0.5));
    expect(rightWidth(), closeTo(collapsedRight, 0.5));
    expect(inputWidth(), closeTo(stableInput, 0.5));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('player dock exposes fullscreen with a stable capsule', (
    tester,
  ) async {
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    final session = PlayerSession(service: BiliPlaybackService(client));
    session.video = const VideoDetail(
      aid: 1,
      bvid: 'BV1GJ411x7h7',
      title: '播放器测试',
      tid: 21,
      cid: 100,
      duration: Duration(minutes: 1),
      pic: '',
      ownerName: 'UP',
      ownerFace: '',
      description: '',
      viewCount: 1,
      danmakuCount: 1,
      pages: [],
    );
    var fullscreenTaps = 0;
    addTearDown(() {
      session.dispose();
      client.close();
    });
    tester.view.physicalSize = const Size(1200, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 1200,
              child: FloatingGlassPlayerDock(
                session: session,
                onToggleFullscreen: () => fullscreenTaps++,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('player-fullscreen')), findsOneWidget);
    await tester.tap(find.byKey(const Key('player-fullscreen')));
    expect(fullscreenTaps, 1);

    final stableCapsule = tester.getSize(find.byType(AnchoredDanmakuBar)).width;
    final stableInput = tester.getSize(find.byType(TextField)).width;
    expect(stableInput, greaterThan(180));
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(
      tester.getSize(find.byType(AnchoredDanmakuBar)).width,
      closeTo(stableCapsule, 0.5),
    );
    // Focus only reveals the 56px send slot; the capsule itself is stable.
    expect(
      tester.getSize(find.byType(TextField)).width,
      closeTo(stableInput - 56, 1),
    );

    await tester.tapAt(const Offset(5, 5));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(
      tester.getSize(find.byType(AnchoredDanmakuBar)).width,
      closeTo(stableCapsule, 0.5),
    );
    expect(
      tester.getSize(find.byType(TextField)).width,
      closeTo(stableInput, 0.5),
    );

    await tester.tap(find.byType(TextField));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('player-danmaku-settings')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(
      tester.getSize(find.byKey(const Key('danmaku-input'))).width,
      greaterThan(180),
    );

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('dock popovers close without opening another panel', (
    tester,
  ) async {
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    final session = PlayerSession(service: BiliPlaybackService(client));
    session.video = const VideoDetail(
      aid: 1,
      bvid: 'BV1GJ411x7h7',
      title: '播放器测试',
      tid: 21,
      cid: 100,
      duration: Duration(minutes: 1),
      pic: '',
      ownerName: 'UP',
      ownerFace: '',
      description: '',
      viewCount: 1,
      danmakuCount: 1,
      pages: [],
    );
    addTearDown(() {
      session.dispose();
      client.close();
    });
    tester.view.physicalSize = const Size(1200, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 1200,
              height: 600,
              child: FloatingGlassPlayerDock(session: session),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(
      tester.getSize(find.byKey(const Key('player-shader'))),
      const Size(32, 32),
    );
    expect(
      tester.getSize(find.byKey(const Key('player-volume-slider'))).width,
      0,
    );
    final volumeRegion = tester.widget<MouseRegion>(
      find.byKey(const Key('player-volume-hover')),
    );
    volumeRegion.onEnter!(const PointerEnterEvent(position: Offset.zero));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    session.shaderNotice = '当前画质已高于视口分辨率，已跳过放大着色器';
    await tester.tap(find.byKey(const Key('player-shader')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.text('自动匹配 (推荐)'), findsOneWidget);
    expect(find.text('增强挡位'), findsOneWidget);
    expect(find.text('当前画质已高于视口分辨率，已跳过放大着色器'), findsOneWidget);
    await tester.tap(find.text('极致'));
    await tester.pump();
    expect(session.shaderTier, ShaderTier.ultra);
    final menuRect = tester.getRect(
      find.byKey(const ValueKey(DockPopoverType.shader)),
    );
    final dockRect = tester.getRect(find.byKey(const Key('player-dock')));
    expect(menuRect.bottom, lessThanOrEqualTo(dockRect.top - 5.5));
    expect(menuRect.right, closeTo(dockRect.right - 12, 0.5));

    await tester.tapAt(
      tester.getCenter(find.byKey(const Key('player-shader'))),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    // The closing menu is held by _renderedPopover and no neighbouring menu
    // may flash in during the reverse animation.
    expect(find.text('自动匹配 (推荐)'), findsOneWidget);
    expect(find.text('2.0x'), findsNothing);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('自动匹配 (推荐)'), findsNothing);

    await tester.tap(find.byKey(const Key('player-speed')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.text('2.0x'), findsOneWidget);
    await tester.tap(find.text('2.0x'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(session.rate, 2.0);

    await tester.tap(find.byKey(const Key('player-danmaku-settings')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.text('自动匹配 (推荐)'), findsNothing);
    expect(find.text('常规设置'), findsOneWidget);
    final danmakuRect = tester.getRect(
      find.byKey(const ValueKey(DockPopoverType.danmaku)),
    );
    final capsuleRect = tester.getRect(find.byType(AnchoredDanmakuBar));
    expect(danmakuRect.left, closeTo(capsuleRect.left, 0.5));

    await tester.tapAt(const Offset(10, 100));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.text('常规设置'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('dock drops video blur and isolates repaint layers', (
    tester,
  ) async {
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    final session = PlayerSession(service: BiliPlaybackService(client));
    session.video = const VideoDetail(
      aid: 1,
      bvid: 'BV1GJ411x7h7',
      title: '播放器测试',
      tid: 21,
      cid: 100,
      duration: Duration(minutes: 1),
      pic: '',
      ownerName: 'UP',
      ownerFace: '',
      description: '',
      viewCount: 1,
      danmakuCount: 1,
      pages: [],
    );
    addTearDown(() {
      session.dispose();
      client.close();
    });
    tester.view.physicalSize = const Size(1200, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 1200,
              child: FloatingGlassPlayerDock(session: session),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      find.descendant(
        of: find.byType(FloatingGlassPlayerDock),
        matching: find.byType(BackdropFilter),
      ),
      findsNothing,
    );
    expect(
      find.ancestor(
        of: find.byKey(const Key('player-dock')),
        matching: find.byType(RepaintBoundary),
      ),
      findsWidgets,
    );
    expect(
      find.ancestor(
        of: find.byType(StealthProgressBar),
        matching: find.byType(RepaintBoundary),
      ),
      findsWidgets,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('dock springs survive rapid volume and focus reversals', (
    tester,
  ) async {
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    final session = PlayerSession(service: BiliPlaybackService(client));
    session.video = const VideoDetail(
      aid: 1,
      bvid: 'BV1GJ411x7h7',
      title: '播放器测试',
      tid: 21,
      cid: 100,
      duration: Duration(minutes: 1),
      pic: '',
      ownerName: 'UP',
      ownerFace: '',
      description: '',
      viewCount: 1,
      danmakuCount: 1,
      pages: [],
    );
    addTearDown(() {
      session.dispose();
      client.close();
    });
    tester.view.physicalSize = const Size(1000, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 1000,
            child: FloatingGlassPlayerDock(session: session),
          ),
        ),
      ),
    );
    await tester.pump();
    final volumeRegion = tester.widget<MouseRegion>(
      find.byKey(const Key('player-volume-hover')),
    );
    for (var index = 0; index < 5; index++) {
      volumeRegion.onEnter!(const PointerEnterEvent(position: Offset.zero));
      await tester.pump(const Duration(milliseconds: 40));
      volumeRegion.onExit!(const PointerExitEvent(position: Offset.zero));
      await tester.pump(const Duration(milliseconds: 40));
    }
    volumeRegion.onEnter!(const PointerEnterEvent(position: Offset.zero));
    await tester.pump(const Duration(milliseconds: 100));
    volumeRegion.onExit!(const PointerExitEvent(position: Offset.zero));
    await tester.pump(const Duration(milliseconds: 20));
    // Focus the danmaku field while the 120ms volume exit timer is pending.
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1200));
    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.byKey(const Key('player-volume-slider'))).width,
      closeTo(0, 1),
    );

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1200));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('danmaku toggle reveals and hides the input smoothly', (
    tester,
  ) async {
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    final session = PlayerSession(service: BiliPlaybackService(client));
    session.video = const VideoDetail(
      aid: 1,
      bvid: 'BV1GJ411x7h7',
      title: '播放器测试',
      tid: 21,
      cid: 100,
      duration: Duration(minutes: 1),
      pic: '',
      ownerName: 'UP',
      ownerFace: '',
      description: '',
      viewCount: 1,
      danmakuCount: 1,
      pages: [],
    );
    addTearDown(() {
      session.dispose();
      client.close();
    });
    tester.view.physicalSize = const Size(1200, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 1200,
              child: ListenableBuilder(
                listenable: session,
                builder: (context, _) =>
                    FloatingGlassPlayerDock(session: session),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final bar = find.byType(AnchoredDanmakuBar);
    final openWidth = tester.getSize(bar).width;
    expect(openWidth, greaterThan(300));
    expect(find.byType(TextField), findsOneWidget);

    await tester.tap(find.byKey(const Key('player-danmaku-toggle')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final closingWidth = tester.getSize(bar).width;
    expect(closingWidth, greaterThan(82));
    expect(closingWidth, lessThan(openWidth));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getSize(bar).width, closeTo(82, 1));
    expect(find.byType(TextField), findsNothing);

    await tester.tap(find.byKey(const Key('player-danmaku-toggle')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final openingWidth = tester.getSize(bar).width;
    expect(openingWidth, greaterThan(82));
    expect(openingWidth, lessThan(openWidth));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getSize(bar).width, closeTo(openWidth, 0.5));
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('volume button fades icon cleanly without scale jitter on click', (
    tester,
  ) async {
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    final session = PlayerSession(service: BiliPlaybackService(client));
    session.video = const VideoDetail(
      aid: 1,
      bvid: 'BV1GJ411x7h7',
      title: '音量防抖动测试',
      tid: 21,
      cid: 100,
      duration: Duration(minutes: 1),
      pic: '',
      ownerName: 'UP',
      ownerFace: '',
      description: '',
      viewCount: 1,
      danmakuCount: 1,
      pages: [],
    );
    addTearDown(() {
      session.dispose();
      client.close();
    });
    tester.view.physicalSize = const Size(1200, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 1200,
              child: ListenableBuilder(
                listenable: session,
                builder: (context, _) =>
                    FloatingGlassPlayerDock(session: session),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final volumeButton = find.byKey(const Key('player-volume'));
    expect(volumeButton, findsOneWidget);
    expect(
      find.descendant(
        of: volumeButton,
        matching: find.byType(ScaleTransition),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: volumeButton,
        matching: find.byType(AnimatedScale),
      ),
      findsNothing,
    );

    final beforeSize = tester.getSize(volumeButton);
    final gesture = await tester.startGesture(tester.getCenter(volumeButton));
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.getSize(volumeButton), beforeSize);
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(
      find.descendant(
        of: volumeButton,
        matching: find.byType(ScaleTransition),
      ),
      findsNothing,
    );
    expect(session.volume, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
