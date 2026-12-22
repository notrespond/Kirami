import 'dart:math' as math;

import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/audio_loudness_normalizer.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/player_engine.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/core/player/shader_service.dart';
import 'package:bilipure/core/widgets/matte_popover.dart';
import 'package:bilipure/models/bili_subtitle.dart';
import 'package:bilipure/models/playback_stream.dart';
import 'package:bilipure/models/video_detail.dart';
import 'package:bilipure/ui/widgets/bili_vip_badge.dart';
import 'package:bilipure/ui/widgets/floating_glass_player_dock.dart';
import 'package:bilipure/ui/widgets/popup_scroll_barrier.dart';
import 'package:cookie_jar/cookie_jar.dart';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

bool _hasNonUnitScale(Transform transform) {
  final matrix = transform.transform.storage;
  final scaleX = math.sqrt(matrix[0] * matrix[0] + matrix[1] * matrix[1]);
  final scaleY = math.sqrt(matrix[4] * matrix[4] + matrix[5] * matrix[5]);
  return (scaleX - 1).abs() > 1e-6 || (scaleY - 1).abs() > 1e-6;
}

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
    expect(find.byKey(const Key('player-volume-slider')), findsNothing);

    await tester.tap(find.byKey(const Key('player-prev-frame')));
    await tester.tap(find.byKey(const Key('player-pip')));
    expect(frameSteps, 1);
    expect(pipStarts, 1);

    final volumeRegion = tester.widget<MouseRegion>(
      find.byKey(const Key('player-volume-hover')),
    );
    volumeRegion.onEnter!(const PointerEnterEvent(position: Offset.zero));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    final popup = find.byKey(const Key('player-volume-popup'));
    final slider = find.byKey(const Key('player-volume-slider'));
    expect(popup, findsOneWidget);
    expect(slider, findsOneWidget);
    expect(find.text('100%'), findsOneWidget);
    expect(find.byTooltip('静音'), findsNothing);
    final sliderRect = tester.getRect(slider);
    expect(
      sliderRect.height,
      greaterThan(sliderRect.width),
      reason: 'volume slider must be vertical',
    );
    // Vertical popup never changes the left group width or secondary controls.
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
    await tester.pump(const Duration(milliseconds: 240));
    expect(popup, findsNothing);
    expect(
      find.byKey(const Key('player-prev-frame')).hitTestable(),
      findsOneWidget,
    );
    expect(find.byKey(const Key('player-pip')).hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('VOD volume popup is vertical and keeps all dock rects fixed', (
    tester,
  ) async {
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    final session = PlayerSession(service: BiliPlaybackService(client));
    session.volume = 60;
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

    final bar = find.byType(AnchoredDanmakuBar);
    final input = find.byKey(const Key('danmaku-input'));
    final timeText = find.byKey(const Key('player-position'));
    final quality = find.byKey(const Key('player-quality'));
    final volumeButton = find.byKey(const Key('player-volume'));
    final popup = find.byKey(const Key('player-volume-popup'));
    final slider = find.byKey(const Key('player-volume-slider'));
    final dockSurface = find.byType(PlayerDockSurface);
    final progress = find.byType(StealthProgressBar);
    expect(dockSurface, findsOneWidget);
    expect(progress, findsOneWidget);
    final barBefore = tester.getRect(bar);
    final inputBefore = tester.getRect(input);
    final timeBefore = tester.getRect(timeText);
    final qualityBefore = tester.getRect(quality);
    final volumeBefore = tester.getRect(volumeButton);
    final surfaceBefore = tester.getRect(dockSurface);
    final progressBefore = tester.getRect(progress);
    expect(popup, findsNothing);
    expect(slider, findsNothing);
    expect(find.byKey(const Key('player-volume-bridge')), findsNothing);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(volumeButton));
    addTearDown(mouse.removePointer);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    expect(popup, findsOneWidget);
    expect(find.byKey(const Key('player-volume-percent')), findsOneWidget);
    expect(slider, findsOneWidget);
    expect(tester.getRect(bar), barBefore);
    expect(tester.getRect(input), inputBefore);
    expect(tester.getRect(timeText), timeBefore);
    expect(tester.getRect(quality), qualityBefore);
    expect(tester.getRect(volumeButton), volumeBefore);
    final popupRect = tester.getRect(popup);
    expect(popupRect.width, inInclusiveRange(44, 48));
    expect(popupRect.height, inInclusiveRange(136, 150));
    expect(popupRect.bottom, lessThan(progressBefore.top));
    expect(popupRect.bottom, lessThan(surfaceBefore.top));
    expect(surfaceBefore.top - popupRect.bottom, closeTo(7, 0.01));
    final sliderRect = tester.getRect(slider);
    expect(sliderRect.height, inInclusiveRange(84, 96));
    expect(sliderRect.height, greaterThan(sliderRect.width));
    final bridge = find.byKey(const Key('player-volume-bridge'));
    expect(bridge, findsOneWidget);
    final bridgeRect = tester.getRect(bridge);
    expect(bridgeRect.top, closeTo(popupRect.bottom, 0.01));
    expect(bridgeRect.bottom, closeTo(volumeBefore.top + 4, 0.01));
    expect(bridgeRect.width, closeTo(popupRect.width, 0.01));
    expect(
      find.descendant(of: bridge, matching: find.byType(DecoratedBox)),
      findsNothing,
    );
    expect(tester.widget<SizedBox>(bridge).child, isNull);

    // Moving from the icon upward through the transparent bridge into the
    // popup keeps it open until the pointer leaves both.
    final iconCenter = tester.getCenter(volumeButton);
    await mouse.moveTo(bridgeRect.center);
    await tester.pump();
    expect(popup, findsOneWidget, reason: 'bridge center must keep popup open');
    for (final y in [
      iconCenter.dy - 8,
      iconCenter.dy - 18,
      popupRect.center.dy,
    ]) {
      await mouse.moveTo(Offset(iconCenter.dx, y));
      await tester.pump();
      expect(popup, findsOneWidget, reason: 'bridge y=$y must keep popup open');
    }

    // Drag the vertical slider upward to raise the volume.
    final sliderCenter = tester.getCenter(slider);
    await mouse.moveTo(sliderCenter);
    await mouse.down(sliderCenter);
    await mouse.moveTo(sliderCenter.translate(0, -40));
    await tester.pump();
    await mouse.up();
    await tester.pump();
    expect(session.volume, greaterThan(60));
    expect(
      find.text('${session.volume.round()}%'),
      findsOneWidget,
    );
    expect(tester.getRect(bar), barBefore);
    expect(tester.getRect(input), inputBefore);
    expect(tester.getRect(timeText), timeBefore);
    expect(tester.getRect(quality), qualityBefore);

    // Clicking the icon toggles mute while the popup remains anchored.
    await mouse.moveTo(iconCenter);
    await tester.pump();
    await tester.tapAt(iconCenter);
    await tester.pump();
    expect(session.volume, 0);
    expect(tester.getRect(bar), barBefore);
    expect(tester.getRect(input), inputBefore);

    await mouse.moveTo(const Offset(20, 20));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(popup, findsNothing);
    expect(slider, findsNothing);
    expect(find.byKey(const Key('player-volume-bridge')), findsNothing);
    expect(tester.getRect(bar), barBefore);
    expect(tester.getRect(input), inputBefore);
    expect(tester.getRect(timeText), timeBefore);
    expect(tester.getRect(quality), qualityBefore);

    // Closed popup leaves no phantom overlay over the progress bar.
    final hitArea = find.byKey(const Key('player-progress-hit-area'));
    expect(hitArea.hitTestable(), findsOneWidget);
    final hitCenter = tester.getCenter(hitArea);
    await mouse.moveTo(hitCenter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(
      tester.getSize(find.byKey(const Key('player-progress-track'))).height,
      greaterThan(3.0),
    );
    await tester.tapAt(hitCenter);
    await tester.pump();
    await mouse.moveTo(const Offset(20, 20));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'volume popup is fade-only, pixel-aligned and tabular at fractional dpr',
    (tester) async {
      const dpr = 1.25;
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = dpr;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      final session = PlayerSession(service: BiliPlaybackService(client));
      session.volume = 80;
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
      final region = tester.widget<MouseRegion>(
        find.byKey(const Key('player-volume-hover')),
      );
      region.onEnter!(const PointerEnterEvent(position: Offset.zero));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      final popup = find.byKey(const Key('player-volume-popup'));
      expect(popup, findsOneWidget);
      bool onPhysicalPixel(double logical) {
        final physical = logical * dpr;
        return (physical - physical.roundToDouble()).abs() < 1e-5;
      }

      final rect = tester.getRect(popup);
      expect(rect.width, inInclusiveRange(44, 48));
      expect(rect.height, inInclusiveRange(136, 150));
      expect(onPhysicalPixel(rect.left), isTrue);
      expect(onPhysicalPixel(rect.bottom), isTrue);
      final surfaceTop = tester.getRect(find.byType(PlayerDockSurface)).top;
      expect(rect.bottom, lessThan(surfaceTop));
      expect(surfaceTop - rect.bottom, inInclusiveRange(6.0, 8.0));
      final sliderRect = tester.getRect(
        find.byKey(const Key('player-volume-slider')),
      );
      expect(sliderRect.height, inInclusiveRange(84, 96));
      for (final type in [
        ScaleTransition,
        AnimatedScale,
        BackdropFilter,
      ]) {
        expect(
          find.descendant(of: popup, matching: find.byType(type)),
          findsNothing,
        );
      }
      final percent = tester.widget<Text>(
        find.byKey(const Key('player-volume-percent')),
      );
      expect(percent.data, '80%');
      expect(
        percent.style?.fontFeatures,
        contains(const FontFeature.tabularFigures()),
      );
      expect(
        find.byKey(const Key('player-volume-slider')),
        findsOneWidget,
      );
      expect(find.byTooltip('静音'), findsNothing);
      region.onExit!(const PointerExitEvent(position: Offset.zero));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
      expect(popup, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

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

    final barFinder = find.byType(AnchoredDanmakuBar);
    final stableCapsule = tester.getSize(barFinder).width;
    final stableCapsuleRect = tester.getRect(barFinder);
    final dockRight = find.byKey(const Key('dock-right'));
    final dockRightRect = tester.getRect(dockRight);
    final toggle = find.byKey(const Key('player-danmaku-toggle'));
    final toggleRect = tester.getRect(toggle);
    final tune = find.byKey(const Key('player-danmaku-settings'));
    final tuneRect = tester.getRect(tune);
    final stableInput = tester.getSize(find.byType(TextField)).width;
    expect(stableInput, greaterThan(180));
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.getSize(barFinder).width, closeTo(stableCapsule, 0.5));
    expect(tester.getRect(barFinder), stableCapsuleRect);
    expect(tester.getRect(dockRight), dockRightRect);
    expect(tester.getRect(toggle), toggleRect);
    expect(tester.getRect(tune), tuneRect);
    // Focus only reveals the 56px send slot; the capsule itself is stable.
    expect(
      tester.getSize(find.byType(TextField)).width,
      closeTo(stableInput - 56, 1),
    );
    expect(find.byKey(const Key('danmaku-send-button')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tapAt(const Offset(5, 5));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.getSize(barFinder).width, closeTo(stableCapsule, 0.5));
    expect(tester.getRect(barFinder), stableCapsuleRect);
    expect(tester.getRect(dockRight), dockRightRect);
    expect(tester.getRect(toggle), toggleRect);
    expect(tester.getRect(tune), tuneRect);
    expect(
      tester.getSize(find.byType(TextField)).width,
      closeTo(stableInput, 0.5),
    );
    expect(find.byKey(const Key('danmaku-send-button')), findsNothing);
    expect(tester.takeException(), isNull);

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
    expect(find.byKey(const Key('player-volume-slider')), findsNothing);
    session.shaderNotice = '当前画质已高于视口分辨率，已跳过放大着色器';
    await tester.tap(find.byKey(const Key('player-shader')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.byKey(const ValueKey('shader-option-auto')), findsOneWidget);
    expect(find.text('自动'), findsOneWidget);
    expect(find.text('档位'), findsOneWidget);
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
    expect(find.byKey(const ValueKey('shader-option-auto')), findsOneWidget);
    expect(find.text('2.0x'), findsNothing);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey('shader-option-auto')), findsNothing);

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
    expect(find.byKey(const ValueKey('shader-option-auto')), findsNothing);
    expect(find.text('常规设置'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey(DockPopoverType.danmaku)),
        matching: find.byType(PopupScrollBarrier),
      ),
      findsOneWidget,
    );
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

  testWidgets(
    'shader menu is compact, single-line and reveals controls on demand',
    (tester) async {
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
      session.shaderProfile = UpscaleProfile.off;
      session.preferredShaderProfile = UpscaleProfile.anime4k;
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
      await tester.tap(find.byKey(const Key('player-shader')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));

      final menu = find.byKey(const ValueKey(DockPopoverType.shader));
      expect(menu, findsOneWidget);
      expect(tester.getSize(menu).width, inInclusiveRange(236, 256));

      for (final name in const [
        '自动',
        'Anime4K',
        'FSR + CAS',
        'FSRCNNX',
        '关闭',
      ]) {
        expect(find.text(name), findsOneWidget);
      }
      for (final removed in const [
        '自动匹配 (推荐)',
        '关闭 (原画直出)',
        '按视频分区自动选择',
        '动画线稿重建',
        'AMD 空间自适应锐化',
        '神经网络超分',
        '增强挡位',
        '本次会话默认关闭',
        '上次偏好',
      ]) {
        expect(find.textContaining(removed), findsNothing);
      }

      Finder row(String profile) =>
          find.byKey(ValueKey('shader-option-$profile'));
      for (final profile in const [
        'auto',
        'anime4k',
        'videoFsr',
        'videoCnn',
        'off',
      ]) {
        expect(
          tester.getSize(row(profile)).height,
          inInclusiveRange(36, 38),
          reason: 'row $profile height',
        );
      }
      expect(
        find.descendant(of: row('auto'), matching: find.text('推荐')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row('anime4k'), matching: find.text('动漫')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row('videoFsr'), matching: find.text('锐化')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row('videoCnn'), matching: find.text('通用')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row('auto'), matching: find.text('上次')),
        findsNothing,
      );
      expect(
        find.descendant(of: row('anime4k'), matching: find.text('上次')),
        findsOneWidget,
      );
      expect(find.text('上次'), findsOneWidget);

      // Off state hides tier/force controls and the old bottom preference hint.
      expect(find.text('档位'), findsNothing);
      expect(find.text('强制超分'), findsNothing);
      expect(find.byKey(const Key('force-upscale-switch')), findsNothing);
      expect(find.textContaining('主超分开启后生效'), findsNothing);
      final offRect = tester.getRect(menu);
      final offHeight = offRect.height;
      expect(offHeight, lessThan(240));

      // Popover opens with the shared fade-only reveal (no slide/scale/size
      // transition) and is protected by the scroll barrier.
      expect(
        find.descendant(of: menu, matching: find.byType(PopupScrollBarrier)),
        findsOneWidget,
      );
      final popoverFade = find.ancestor(
        of: menu,
        matching: find.byType(MattePopoverFade),
      );
      expect(popoverFade, findsOneWidget);
      expect(
        find.descendant(
          of: popoverFade,
          matching: find.byType(FadeTransition),
        ),
        findsWidgets,
      );
      for (final type in [
        ScaleTransition,
        AnimatedScale,
        SlideTransition,
        AnimatedSlide,
        SizeTransition,
      ]) {
        expect(
          find.descendant(of: popoverFade, matching: find.byType(type)),
          findsNothing,
          reason: '${type.toString()} in shader popover',
        );
      }
      for (final transform in tester.widgetList<Transform>(
        find.descendant(of: menu, matching: find.byType(Transform)),
      )) {
        expect(_hasNonUnitScale(transform), isFalse);
      }
      final extensionSize = tester.widget<AnimatedSize>(
        find.descendant(of: menu, matching: find.byType(AnimatedSize)),
      );
      expect(extensionSize.duration, const Duration(milliseconds: 200));
      expect(extensionSize.curve, Curves.easeOutCubic);
      expect(extensionSize.alignment, Alignment.topCenter);
      expect(extensionSize.clipBehavior, Clip.hardEdge);
      final extensionOpacity = tester.widget<AnimatedOpacity>(
        find.descendant(of: menu, matching: find.byType(AnimatedOpacity)),
      );
      expect(extensionOpacity.duration, const Duration(milliseconds: 160));
      expect(extensionOpacity.curve, Curves.easeOut);
      final rowContainer = tester.widget<AnimatedContainer>(
        find.descendant(of: row('auto'), matching: find.byType(AnimatedContainer)),
      );
      expect(rowContainer.duration, const Duration(milliseconds: 160));
      expect(rowContainer.curve, Curves.easeOutCubic);
      final rowText = tester.widget<AnimatedDefaultTextStyle>(
        find.descendant(
          of: row('auto'),
          matching: find.byType(AnimatedDefaultTextStyle),
        ),
      );
      expect(rowText.duration, const Duration(milliseconds: 160));
      expect(rowText.curve, Curves.easeOutCubic);

      // No BackdropFilter, no InkWell double-hover, and no weight above w600.
      expect(
        find.descendant(of: menu, matching: find.byType(BackdropFilter)),
        findsNothing,
      );
      expect(
        find.descendant(of: menu, matching: find.byType(InkWell)),
        findsNothing,
      );
      for (final text in tester.widgetList<Text>(
        find.descendant(of: menu, matching: find.byType(Text)),
      )) {
        final weight = text.style?.fontWeight;
        if (weight != null) {
          expect(weight.value, lessThanOrEqualTo(FontWeight.w600.value));
        }
      }

      await tester.tap(row('anime4k'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      final midExpandRect = tester.getRect(menu);
      expect(midExpandRect.bottom, closeTo(offRect.bottom, 0.5));
      expect(midExpandRect.top, lessThan(offRect.top - 1));
      await tester.pumpAndSettle();
      final expandedRect = tester.getRect(menu);
      expect(expandedRect.bottom, closeTo(offRect.bottom, 0.5));
      expect(expandedRect.height, greaterThan(offHeight));
      expect(session.shaderProfile, UpscaleProfile.anime4k);
      expect(menu, findsOneWidget);
      expect(find.text('档位'), findsOneWidget);
      expect(find.text('强制超分'), findsOneWidget);
      expect(find.byKey(const Key('force-upscale-switch')), findsOneWidget);
      expect(find.text('上次'), findsNothing);
      expect(
        find.descendant(
          of: row('anime4k'),
          matching: find.byIcon(Icons.check_rounded),
        ),
        findsOneWidget,
      );
      final tooltip = tester.widget<Tooltip>(
        find.descendant(of: menu, matching: find.byType(Tooltip)),
      );
      expect(tooltip.message, '高分辨率或高帧率下仍强制超分');
      expect(tooltip.triggerMode, TooltipTriggerMode.tap);
      final onHeight = tester.getSize(menu).height;
      expect(onHeight, greaterThan(offHeight));
      expect(onHeight, lessThan(320));

      await tester.tap(find.text('极致'));
      await tester.pump();
      expect(session.shaderTier, ShaderTier.ultra);
      await tester.tap(find.byKey(const Key('force-upscale-switch')));
      await tester.pump();
      expect(session.forceUpscale, isTrue);

      await tester.tap(row('auto'));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(session.shaderProfile, UpscaleProfile.auto);
      expect(find.text('档位'), findsOneWidget);
      final beforeCollapseRect = tester.getRect(menu);

      await tester.tap(row('off'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(session.shaderProfile, UpscaleProfile.off);
      expect(find.text('档位'), findsNothing);
      expect(find.text('强制超分'), findsNothing);
      final midCollapseRect = tester.getRect(menu);
      expect(midCollapseRect.bottom, closeTo(offRect.bottom, 0.5));
      expect(midCollapseRect.top, greaterThan(beforeCollapseRect.top + 1));
      await tester.pumpAndSettle();
      final collapsedRect = tester.getRect(menu);
      expect(collapsedRect.bottom, closeTo(offRect.bottom, 0.5));
      expect(collapsedRect.height, closeTo(offHeight, 0.5));
      expect(
        find.descendant(of: row('auto'), matching: find.text('上次')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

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

  testWidgets('volume popup survives rapid hover reversals and focus changes', (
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
    expect(find.byKey(const Key('player-volume-popup')), findsOneWidget);
    volumeRegion.onExit!(const PointerExitEvent(position: Offset.zero));
    await tester.pump(const Duration(milliseconds: 20));
    // Focus the danmaku field while the volume popup is fading out.
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1200));
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('player-volume-popup')), findsNothing);
    expect(find.byKey(const Key('player-volume-slider')), findsNothing);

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

  testWidgets(
    'speed selection closes popover, updates rate notifier and skips page notify',
    (tester) async {
      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      final session = PlayerSession(service: BiliPlaybackService(client));
      addTearDown(() {
        session.dispose();
        client.close();
      });
      tester.view.physicalSize = const Size(1200, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var sessionNotifies = 0;
      session.addListener(() => sessionNotifies++);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 1200,
              height: 560,
              child: Stack(
                fit: StackFit.expand,
                children: [FloatingGlassPlayerDock(session: session)],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byKey(const Key('player-speed')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
      expect(find.text('1.5x'), findsOneWidget);
      await tester.tap(find.text('1.5x'));
      await tester.pump();
      expect(session.rate, 1.5);
      expect(session.rateNotifier.value, 1.5);
      expect(sessionNotifies, 0);
      await tester.pump(const Duration(milliseconds: 220));
      // Popover is gone; the dock button shows the new rate.
      expect(find.text('1.5x'), findsOneWidget);
      expect(find.text('0.5x'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('playback settings popover removes read-only rows and more button', (
    tester,
  ) async {
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    final session = PlayerSession(service: BiliPlaybackService(client));
    addTearDown(() {
      session.dispose();
      client.close();
    });
    bool? hwdecChanged;
    AudioNormalizationTarget? targetChanged;
    session.onHardwareDecodingChanged = (value) => hwdecChanged = value;
    session.onAudioNormalizationTargetChanged = (value) =>
        targetChanged = value;

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: SizedBox(
            width: 1000,
            height: 560,
            child: Stack(
              fit: StackFit.expand,
              children: [FloatingGlassPlayerDock(session: session)],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('player-settings')));
    await tester.pumpAndSettle();

    // Removed "更多设置" button and read-only duplicate rows.
    expect(find.byKey(const Key('player-settings-more')), findsNothing);
    expect(find.text('更多设置'), findsNothing);
    expect(find.text('画质增强'), findsNothing);
    expect(find.text('播放速度'), findsNothing);
    expect(find.text('弹幕'), findsNothing);

    // Real controls work and persist via callbacks.
    expect(session.hardwareDecoding, isTrue);
    await tester.tap(find.byKey(const Key('dock-hwdec-switch')));
    await tester.pumpAndSettle();
    expect(session.hardwareDecoding, isFalse);
    expect(hwdecChanged, isFalse);

    expect(find.text('均衡目标'), findsNothing);
    await tester.tap(find.byKey(const Key('dock-audio-norm-switch')));
    await tester.pumpAndSettle();
    expect(session.audioNormalizationEnabled, isTrue);
    expect(find.text('均衡目标'), findsOneWidget);

    await tester.tap(find.text('强劲'));
    await tester.pumpAndSettle();
    expect(session.audioNormalizationTarget, AudioNormalizationTarget.loud);
    expect(targetChanged, AudioNormalizationTarget.loud);
    expect(tester.takeException(), isNull);
  });

  testWidgets('playback settings status follows audio capability notifications', (
    tester,
  ) async {
    PlayerEngine.resetCapabilitiesForTesting(supportsAudioDynamicsFilter: false);
    addTearDown(() => PlayerEngine.resetCapabilitiesForTesting());
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    final session = PlayerSession(service: BiliPlaybackService(client));
    addTearDown(() {
      session.dispose();
      client.close();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: SizedBox(
            width: 1000,
            height: 560,
            child: Stack(
              fit: StackFit.expand,
              children: [FloatingGlassPlayerDock(session: session)],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('player-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dock-audio-norm-switch')));
    await tester.pumpAndSettle();

    // Dynamic filter capability has not been probed yet.
    expect(find.text('无响度数据'), findsOneWidget);
    PlayerEngine.resetCapabilitiesForTesting(supportsAudioDynamicsFilter: true);
    await tester.pump();
    expect(find.text('动态实时均衡'), findsOneWidget);

    PlayerEngine.disableAudioDynamicsFilter('test fallback');
    await tester.pump();
    expect(find.text('无响度数据'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'all dock popovers stay fade-only, pixel-aligned and layout-stable',
    (tester) async {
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
      session.stream = PlaybackStreamInfo(
        quality: 80,
        qualities: const [
          QualityOption(qn: 126, label: '杜比视界'),
          QualityOption(qn: 116, label: '1080P'),
          QualityOption(qn: 80, label: '1080P'),
        ],
        videos: [
          for (final qn in const [126, 116, 80])
            DashVideoStream(
              id: qn,
              baseUrl: 'https://example.com/$qn.m4s',
              backupUrls: const [],
              bandwidth: 6000000,
              width: 1920,
              height: 1080,
              frameRate: '60',
              codecs: 'avc1.640028',
            ),
        ],
        audios: const [
          DashAudioStream(
            id: 30280,
            baseUrl: 'https://example.com/a.m4s',
            backupUrls: [],
            bandwidth: 128000,
            codecs: 'mp4a.40.2',
          ),
        ],
      );
      session.selectedQuality = 80;
      session.subtitles.setTracks(
        const [
          BiliSubtitleTrack(
            id: 1,
            lan: 'ai-zh',
            lanDoc: '中文（AI）',
            subtitleUrl: 'https://example.com/ai-zh.json',
            isAi: true,
          ),
          BiliSubtitleTrack(
            id: 2,
            lan: 'en-US',
            lanDoc: 'English',
            subtitleUrl: 'https://example.com/en.json',
          ),
        ],
        loginRequiredForAi: false,
      );
      addTearDown(() {
        session.dispose();
        client.close();
      });

      const dpr = 1.25;
      tester.view.physicalSize = const Size(1500, 900);
      tester.view.devicePixelRatio = dpr;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 1200,
                height: 640,
                child: FloatingGlassPlayerDock(session: session),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      bool onPhysicalPixel(double value) {
        final physical = value * dpr;
        return (physical - physical.roundToDouble()).abs() < 1e-6;
      }

      void expectFadeOnly(Finder menu) {
        final popoverFade = find.ancestor(
          of: menu,
          matching: find.byType(MattePopoverFade),
        );
        expect(popoverFade, findsOneWidget);
        expect(
          find.descendant(
            of: popoverFade,
            matching: find.byType(FadeTransition),
          ),
          findsWidgets,
        );
        for (final type in [
          ScaleTransition,
          AnimatedScale,
          SlideTransition,
          AnimatedSlide,
          SizeTransition,
        ]) {
          expect(
            find.descendant(of: popoverFade, matching: find.byType(type)),
            findsNothing,
            reason: '${type.toString()} inside $menu',
          );
        }
        for (final transform in tester.widgetList<Transform>(
          find.descendant(of: menu, matching: find.byType(Transform)),
        )) {
          expect(_hasNonUnitScale(transform), isFalse);
        }
      }

      final popovers = <(DockPopoverType, Key, String)>[
        (DockPopoverType.subtitle, const Key('player-subtitle'), '字幕轨道'),
        (DockPopoverType.quality, const Key('player-quality'), '杜比视界'),
        (DockPopoverType.speed, const Key('player-speed'), '2.0x'),
        (DockPopoverType.shader, const Key('player-shader'), 'Anime4K'),
        (
          DockPopoverType.playbackSettings,
          const Key('player-settings'),
          '播放设置',
        ),
        (
          DockPopoverType.danmaku,
          const Key('player-danmaku-settings'),
          '常规设置',
        ),
      ];

      for (final (type, buttonKey, expectedText) in popovers) {
        final button = find.byKey(buttonKey);
        expect(button, findsOneWidget);
        await tester.tap(button);
        await tester.pump();
        final menu = find.byKey(ValueKey(type));
        expect(menu, findsOneWidget, reason: '$type opens on first frame');
        expect(find.text(expectedText), findsWidgets);
        if (type == DockPopoverType.subtitle) {
          expect(find.text('AI'), findsWidgets);
          expect(find.text('显示样式'), findsOneWidget);
        }
        if (type == DockPopoverType.quality) {
          expect(find.text('大会员'), findsOneWidget);
          expect(find.text('杜比'), findsOneWidget);
          final qualityText = tester.widget<Text>(
            find.descendant(of: menu, matching: find.text('1080P (60帧)')),
          );
          expect(
            qualityText.style?.fontFeatures,
            contains(const FontFeature.tabularFigures()),
          );
        }
        if (type == DockPopoverType.speed) {
          final rateText = tester.widget<Text>(
            find.descendant(of: menu, matching: find.text('2.0x')),
          );
          expect(
            rateText.style?.fontFeatures,
            contains(const FontFeature.tabularFigures()),
          );
        }

        final firstRect = tester.getRect(menu);
        expect(onPhysicalPixel(firstRect.left), isTrue, reason: '$type left');
        expect(onPhysicalPixel(firstRect.bottom), isTrue, reason: '$type bottom');
        expectFadeOnly(menu);

        await tester.pump(const Duration(milliseconds: 80));
        expect(
          tester.getRect(menu),
          firstRect,
          reason: '$type mid-frame rect changed',
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          tester.getRect(menu),
          firstRect,
          reason: '$type end-frame rect changed',
        );
        expect(tester.takeException(), isNull, reason: '$type overflow');

        await tester.tap(button);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(menu, findsNothing, reason: '$type closes');
      }
      await tester.pumpWidget(const SizedBox());
    },
  );
}
