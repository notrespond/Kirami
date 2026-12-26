import 'dart:math' as math;

import 'package:bilipure/core/live/bili_live_service.dart';
import 'package:bilipure/core/live/live_session.dart';
import 'package:bilipure/core/live/live_timeshift.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/widgets/matte_popover.dart';
import 'package:bilipure/models/live_room.dart';
import 'package:bilipure/ui/pages/live/live_player_page.dart';
import 'package:bilipure/ui/widgets/floating_glass_player_dock.dart';
import 'package:bilipure/ui/widgets/morphing_play_pause_icon.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeLiveSession extends LiveSession {
  _FakeLiveSession({required super.service}) {
    playing = true;
    volume = 60;
    activeSource = _sources.first;
    info = LivePlayInfo(
      roomId: 1001,
      liveStatus: 1,
      areaId: 9,
      parentAreaId: 9,
      sources: _sources,
      qualities: const [
        LiveQualityOption(qn: 10000, label: '原画'),
        LiveQualityOption(qn: 400, label: '蓝光'),
        LiveQualityOption(qn: 250, label: '超清'),
      ],
      selectedQn: 10000,
    );
  }

  static const _sources = [
    LiveStreamSource(
      url: 'https://live.example.com/main.flv',
      protocol: 'http_stream',
      format: 'flv',
      codec: 'avc',
      qn: 10000,
      quality: '原画',
      lineIndex: 0,
      hostPrefix: 'cn-gotcha04',
      headers: {},
    ),
    LiveStreamSource(
      url: 'https://live.example.com/backup.m3u8',
      protocol: 'http_hls',
      format: 'fmp4',
      codec: 'hevc',
      qn: 10000,
      quality: '原画',
      lineIndex: 1,
      hostPrefix: 'cn-gotcha04b',
      headers: {},
    ),
  ];

  @override
  List<LiveStreamSource> get sources => _sources;

  @override
  List<int> get lineIndexes => const [0, 1];

  @override
  List<String> get formats => const ['flv', 'fmp4'];

  @override
  List<String> get codecs => const ['avc', 'hevc'];

  @override
  Future<void> togglePlay() async {
    playing = !playing;
    notifyListeners();
  }

  void setBufferingForTest(bool value) {
    buffering = value;
    notifyListeners();
  }

  @override
  Future<void> setVolume(double value, {bool immediate = false}) async {
    volume = value.clamp(0, 100).toDouble();
    notifyListeners();
  }

  @override
  Future<bool> toggleMute() async {
    final willMute = volume > 0;
    volume = willMute ? 0 : 60;
    notifyListeners();
    return willMute;
  }

  int returnToLiveEdgeCalls = 0;
  final List<double> seekFractions = [];

  @override
  Future<void> returnToLiveEdge() async {
    returnToLiveEdgeCalls++;
  }

  @override
  Future<bool> seekToTimelineFraction(double fraction) async {
    seekFractions.add(fraction);
    return true;
  }
}

void main() {
  testWidgets(
    'live dock syncs animations, hides super-res, removes popover subtitles, and highlights hover',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      final session = _FakeLiveSession(service: BiliLiveService(client));
      addTearDown(() {
        session.dispose();
        client.close();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: LiveDockTestHost(session: session, isFullscreen: true),
          ),
        ),
      );
      await tester.pump();

      // 1. No live super-res button or BackdropFilter anywhere.
      expect(find.byKey(const Key('live-shader')), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);

      // 2. Morphing play/pause button inside 36x36 rounded tile (11 <-> 18).
      final morphIcon = find.byType(MorphingPlayPauseIcon);
      expect(morphIcon, findsOneWidget);
      AnimatedContainer playTile() => tester.widget<AnimatedContainer>(
        find.ancestor(of: morphIcon, matching: find.byType(AnimatedContainer)),
      );
      expect(
        (playTile().decoration! as BoxDecoration).borderRadius,
        BorderRadius.circular(11),
      );
      await tester.tap(morphIcon);
      await tester.pump(const Duration(milliseconds: 350));
      expect(session.playing, isFalse);
      expect(
        (playTile().decoration! as BoxDecoration).borderRadius,
        BorderRadius.circular(18),
      );

      // 3. Volume hover opens the vertical popup, shows tabular % label and responds to wheel.
      final volumeIcon = find.byIcon(Icons.volume_up_rounded);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(volumeIcon));
      addTearDown(mouse.removePointer);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('60%'), findsOneWidget);
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(volumeIcon),
          scrollDelta: const Offset(0, -120),
        ),
      );
      await tester.pump();
      expect(session.volume, 65);
      expect(find.text('65%'), findsOneWidget);
      await mouse.moveTo(Offset.zero);
      await tester.pump(const Duration(milliseconds: 350));

      // 4. Line popover removes host small text and highlights rows/chips on hover.
      await tester.tap(find.byKey(const Key('live-line')));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('线路与协议'), findsOneWidget);
      expect(find.text('主线 (默认)'), findsOneWidget);
      expect(find.text('备线 1'), findsOneWidget);
      expect(find.textContaining('cn-gotcha'), findsNothing);

      final backupRowFinder = find.ancestor(
        of: find.text('备线 1'),
        matching: find.byType(AnimatedContainer),
      );
      final beforeHoverColor =
          (tester.widget<AnimatedContainer>(backupRowFinder).decoration!
                  as BoxDecoration)
              .color;
      expect(beforeHoverColor, Colors.transparent);

      await mouse.moveTo(tester.getCenter(find.text('备线 1')));
      await tester.pump(const Duration(milliseconds: 200));
      final duringHoverColor =
          (tester.widget<AnimatedContainer>(backupRowFinder).decoration!
                  as BoxDecoration)
              .color;
      expect(duringHoverColor, isNot(Colors.transparent));

      final fmp4ChoiceFinder = find.ancestor(
        of: find.text('fmp4'),
        matching: find.byType(AnimatedContainer),
      );
      final chipBefore =
          (tester.widget<AnimatedContainer>(fmp4ChoiceFinder).decoration!
                  as BoxDecoration)
              .color;
      await mouse.moveTo(tester.getCenter(find.text('fmp4')));
      await tester.pump(const Duration(milliseconds: 200));
      final chipHovered =
          (tester.widget<AnimatedContainer>(fmp4ChoiceFinder).decoration!
                  as BoxDecoration)
              .color;
      expect(chipHovered, isNot(chipBefore));

      // Tap outside area to close before opening quality panel.
      await tester.tapAt(const Offset(20, 20));
      await tester.pump(const Duration(milliseconds: 350));

      // 5. Quality popover removes 'qn ...' small text.
      await tester.tap(find.byKey(const Key('live-quality')));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('清晰度'), findsOneWidget);
      expect(find.text('原画'), findsWidgets);
      expect(find.textContaining('qn '), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'live play/pause toggle keeps fixed geometry and has no icon rebound',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      final session = _FakeLiveSession(service: BiliLiveService(client));
      addTearDown(() {
        session.dispose();
        client.close();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: LiveDockTestHost(session: session, isFullscreen: true),
          ),
        ),
      );
      await tester.pump();

      final playButton = find.byKey(const Key('live-play-toggle'));
      final refreshButton = find.byKey(const Key('live-refresh-button'));
      final volumeButton = find.byKey(const Key('live-volume-button'));
      final controls = find.byKey(const Key('live-controls'));
      final danmakuBar = find.byType(AnchoredLiveDanmakuBar);
      expect(playButton, findsOneWidget);
      expect(refreshButton, findsOneWidget);
      expect(volumeButton, findsOneWidget);
      expect(controls, findsOneWidget);
      expect(danmakuBar, findsOneWidget);

      Map<String, Rect> geometry() => {
        'play': tester.getRect(playButton),
        'refresh': tester.getRect(refreshButton),
        'volume': tester.getRect(volumeButton),
        'controls': tester.getRect(controls),
        'danmaku': tester.getRect(danmakuBar),
      };
      Rect playRect() => tester.getRect(playButton);
      Offset playCenter() => tester.getCenter(playButton);
      double morphProgress() => tester
          .widget<MorphingPlayPauseIcon>(
            find.byKey(const Key('live-play-glyph')),
          )
          .progress;

      final initial = geometry();
      expect(playRect().width, 36);
      expect(playRect().height, greaterThan(0));
      expect(playRect().center, playCenter());
      expect(
        find.descendant(of: playButton, matching: find.byType(AnimatedScale)),
        findsNothing,
      );
      expect(
        find.descendant(of: playButton, matching: find.byType(ScaleTransition)),
        findsNothing,
      );
      expect(
        find.descendant(of: playButton, matching: find.byType(Transform)),
        findsNothing,
      );

      // Buffering only changes status overlays, never the dock geometry.
      session.setBufferingForTest(true);
      await tester.pump();
      expect(geometry(), initial);
      session.setBufferingForTest(false);
      await tester.pump(const Duration(milliseconds: 80));
      expect(geometry(), initial);

      // Hover keeps the button and every neighboring control byte-stable.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(playCenter());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      expect(geometry(), initial);

      // Press (pointer down) uses color feedback only, no scale transform.
      final press = await tester.startGesture(playCenter());
      await tester.pump(const Duration(milliseconds: 80));
      expect(geometry(), initial);
      expect(
        find.descendant(of: playButton, matching: find.byType(AnimatedScale)),
        findsNothing,
      );
      await press.up();
      await tester.pump();
      expect(session.playing, isFalse);
      expect(geometry(), initial);

      // Buffering while paused also keeps every dock rect identical.
      session.setBufferingForTest(true);
      await tester.pump();
      expect(geometry(), initial);
      session.setBufferingForTest(false);
      await tester.pump();
      expect(geometry(), initial);

      // Pause morphs monotonically 1 -> 0 and never rebounds.
      final pauseProgress = <double>[];
      for (var frame = 0; frame < 14; frame++) {
        await tester.pump(const Duration(milliseconds: 20));
        pauseProgress.add(morphProgress());
        expect(geometry(), initial);
      }
      expect(pauseProgress.last, closeTo(0, 0.001));
      for (var index = 1; index < pauseProgress.length; index++) {
        expect(
          pauseProgress[index],
          lessThanOrEqualTo(pauseProgress[index - 1] + 0.0001),
        );
      }

      // Focused + resumed state also stays on the exact same rect.
      final focusWidget = tester.widget<Focus>(
        find.descendant(of: playButton, matching: find.byType(Focus)).first,
      );
      focusWidget.focusNode?.requestFocus();
      await tester.pump(const Duration(milliseconds: 80));
      expect(geometry(), initial);

      await tester.tap(playButton);
      await tester.pump();
      expect(session.playing, isTrue);
      expect(geometry(), initial);
      final resumeProgress = <double>[];
      for (var frame = 0; frame < 14; frame++) {
        await tester.pump(const Duration(milliseconds: 20));
        resumeProgress.add(morphProgress());
        expect(geometry(), initial);
      }
      expect(resumeProgress.last, closeTo(1, 0.001));
      for (var index = 1; index < resumeProgress.length; index++) {
        expect(
          resumeProgress[index],
          greaterThanOrEqualTo(resumeProgress[index - 1] - 0.0001),
        );
      }
      final controlsRow = find.descendant(
        of: controls,
        matching: find.byType(Row),
      );
      expect(controlsRow, findsWidgets);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump(const Duration(milliseconds: 80));
      expect(geometry(), initial);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'live danmaku send capsule fades in without clipping or dock jitter',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      final session = _FakeLiveSession(service: BiliLiveService(client));
      addTearDown(() {
        session.dispose();
        client.close();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: LiveDockTestHost(session: session, isFullscreen: true),
          ),
        ),
      );
      await tester.pump();

      final bar = find.byType(AnchoredLiveDanmakuBar);
      final input = find.byKey(const Key('live-danmaku-input'));
      final toggle = find.byKey(const Key('live-danmaku-toggle'));
      final tune = find.byKey(const Key('live-settings'));
      final play = find.byKey(const Key('live-play-toggle'));
      final quality = find.byKey(const Key('live-quality'));
      expect(bar, findsOneWidget);
      expect(input, findsOneWidget);
      expect(find.text('发送'), findsNothing);

      final barBefore = tester.getRect(bar);
      final toggleBefore = tester.getRect(toggle);
      final tuneBefore = tester.getRect(tune);
      final playBefore = tester.getRect(play);
      final qualityBefore = tester.getRect(quality);
      final inputWidthBefore = tester.getSize(input).width;

      await tester.enterText(input, '直播弹幕');
      await tester.pump();
      final send = find.byKey(const Key('danmaku-send-button'));
      for (var frame = 0; frame < 10; frame++) {
        await tester.pump(const Duration(milliseconds: 20));
        expect(tester.takeException(), isNull);
        if (send.evaluate().isNotEmpty) {
          final size = tester.getSize(send);
          expect(size.width, closeTo(44, 0.01));
          expect(size.height, closeTo(22, 0.01));
          expect(
            find.ancestor(of: send, matching: find.byType(ClipRect)),
            findsNothing,
          );
          expect(
            find.ancestor(of: send, matching: find.byType(ScaleTransition)),
            findsNothing,
          );
          expect(
            find.ancestor(of: send, matching: find.byType(AnimatedScale)),
            findsNothing,
          );
          for (final transform in tester.widgetList<Transform>(
            find.ancestor(of: send, matching: find.byType(Transform)),
          )) {
            expect(transform.transform.getMaxScaleOnAxis(), closeTo(1, 0.001));
          }
        }
      }
      // LivePulseDot repeats forever, so drive fixed frames instead of
      // pumpAndSettle here.
      await tester.pump(const Duration(milliseconds: 400));
      expect(send, findsOneWidget);
      expect(tester.getSize(send).width, closeTo(44, 0.01));
      expect(tester.getSize(send).height, closeTo(22, 0.01));
      expect(tester.getRect(bar), barBefore);
      expect(tester.getRect(toggle), toggleBefore);
      expect(tester.getRect(tune), tuneBefore);
      expect(tester.getRect(play), playBefore);
      expect(tester.getRect(quality), qualityBefore);
      expect(tester.getSize(input).width, closeTo(inputWidthBefore - 56, 0.5));
      expect(tester.takeException(), isNull);

      await tester.enterText(input, '');
      await tester.pump(const Duration(milliseconds: 250));
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('发送'), findsNothing);
      expect(tester.getRect(bar), barBefore);
      expect(tester.getRect(toggle), toggleBefore);
      expect(tester.getRect(tune), tuneBefore);
      expect(tester.getRect(play), playBefore);
      expect(tester.getRect(quality), qualityBefore);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'live timeshift bar previews negative offset and badge switches with zero jitter',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      final session = _FakeLiveSession(service: BiliLiveService(client));
      addTearDown(() {
        session.dispose();
        client.close();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: LiveDockTestHost(session: session, isFullscreen: true),
          ),
        ),
      );
      await tester.pump();

      final controls = find.byKey(const Key('live-controls'));
      final surface = find.byKey(const Key('live-dock-surface'));
      final play = find.byKey(const Key('live-play-toggle'));
      final refresh = find.byKey(const Key('live-refresh-button'));
      final volume = find.byKey(const Key('live-volume-button'));
      final quality = find.byKey(const Key('live-quality'));
      final danmaku = find.byType(AnchoredLiveDanmakuBar);
      expect(find.byType(PlayerDockSurface), findsOneWidget);
      expect(find.byKey(const Key('live-badge-live')), findsOneWidget);
      expect(find.byKey(const Key('live-timeshift-badge')), findsNothing);
      expect(find.byType(StealthProgressBar), findsNothing);
      expect(find.descendant(of: surface, matching: controls), findsOneWidget);
      expect(
        find.descendant(of: controls, matching: find.byType(ScaleTransition)),
        findsNothing,
      );

      Map<String, Rect> geometry() => {
        'controls': tester.getRect(controls),
        'play': tester.getRect(play),
        'refresh': tester.getRect(refresh),
        'volume': tester.getRect(volume),
        'quality': tester.getRect(quality),
        'danmaku': tester.getRect(danmaku),
      };
      final initial = geometry();
      final compactHeight = tester.getSize(surface).height;

      session.seedTimeshiftSnapshotForTest(
        const LiveTimeshiftSnapshot(
          tier: LiveTimeshiftCacheTier.mb128,
          state: LiveTimeshiftAtEdge(),
          seekableStart: 0,
          seekableEnd: 120,
          positionSeconds: 118,
        ),
      );
      await tester.pump();
      final progress = find.byType(StealthProgressBar);
      expect(progress, findsOneWidget);
      expect(find.descendant(of: surface, matching: progress), findsOneWidget);
      final progressRect = tester.getRect(progress);
      final controlsRect = tester.getRect(controls);
      expect(progressRect.left, closeTo(controlsRect.left, 0.01));
      expect(progressRect.right, closeTo(controlsRect.right, 0.01));
      expect(tester.getSize(surface).height, greaterThan(compactHeight));
      expect(find.byKey(const Key('live-badge-live')), findsOneWidget);
      expect(geometry(), initial);
      expect(tester.takeException(), isNull);

      final hitArea = find.byKey(const Key('player-progress-hit-area'));
      final hitRect = tester.getRect(hitArea);
      final gesture = await tester.startGesture(hitRect.center);
      await gesture.moveBy(Offset(-hitRect.width * 0.25, 0));
      await tester.pump();
      await gesture.moveBy(Offset(-hitRect.width * 0.1, 0));
      await tester.pump();
      expect(find.byKey(const Key('live-timeshift-preview')), findsOneWidget);
      final previewText = tester.widget<Text>(
        find.byKey(const Key('live-timeshift-preview')),
      );
      expect(previewText.data, matches(RegExp(r'^-\d{2}:\d{2}$')));
      // Scrubbing live timeshift only previews during drag; a single coalesced
      // seek commits when the pointer releases.
      expect(session.seekFractions, isEmpty);
      await gesture.up();
      await tester.pump();
      expect(session.seekFractions, hasLength(1));
      expect(find.byKey(const Key('live-timeshift-preview')), findsNothing);
      expect(geometry(), initial);

      session.seedTimeshiftSnapshotForTest(
        const LiveTimeshiftSnapshot(
          tier: LiveTimeshiftCacheTier.mb128,
          state: LiveTimeshiftBehind(34),
          seekableStart: 0,
          seekableEnd: 100,
          positionSeconds: 66,
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('live-badge-live')), findsNothing);
      expect(find.byKey(const Key('live-timeshift-badge')), findsOneWidget);
      final badgeText = find.text('-00:34 · 回到直播');
      expect(badgeText, findsOneWidget);
      expect(
        tester.widget<Text>(badgeText).style?.fontFeatures,
        contains(const FontFeature.tabularFigures()),
      );
      expect(geometry(), initial);
      expect(find.byType(StealthProgressBar), findsOneWidget);

      await tester.tap(find.byKey(const Key('live-timeshift-badge')));
      await tester.pump();
      expect(session.returnToLiveEdgeCalls, 1);
      expect(tester.takeException(), isNull);

      session.seedTimeshiftSnapshotForTest(
        LiveTimeshiftSnapshot.disabled(LiveTimeshiftCacheTier.off),
      );
      await tester.pump();
      expect(find.byType(StealthProgressBar), findsNothing);
      expect(find.byKey(const Key('live-badge-live')), findsOneWidget);
      expect(tester.getSize(surface).height, closeTo(compactHeight, 0.01));
      expect(geometry(), initial);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'live dock unifies progress/control surface and long return badge never clips',
    (tester) async {
      const dpr = 1.25;
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = dpr;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      final session = _FakeLiveSession(service: BiliLiveService(client));
      addTearDown(() {
        session.dispose();
        client.close();
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: LiveDockTestHost(session: session, isFullscreen: true),
          ),
        ),
      );
      await tester.pump();

      session.seedTimeshiftSnapshotForTest(
        const LiveTimeshiftSnapshot(
          tier: LiveTimeshiftCacheTier.mb128,
          state: LiveTimeshiftBehind(754),
          seekableStart: 0,
          seekableEnd: 1200,
          positionSeconds: 446,
        ),
      );
      await tester.pump();

      final surface = find.byKey(const Key('live-dock-surface'));
      final controls = find.byKey(const Key('live-controls'));
      final progress = find.byType(StealthProgressBar);
      expect(find.byType(PlayerDockSurface), findsOneWidget);
      expect(find.descendant(of: surface, matching: controls), findsOneWidget);
      expect(find.descendant(of: surface, matching: progress), findsOneWidget);
      final surfaceRect = tester.getRect(surface);
      final controlsRect = tester.getRect(controls);
      final progressRect = tester.getRect(progress);
      expect(progressRect.left, closeTo(controlsRect.left, 0.01));
      expect(progressRect.right, closeTo(controlsRect.right, 0.01));
      expect(controlsRect.left, greaterThan(surfaceRect.left));
      expect(controlsRect.right, lessThan(surfaceRect.right));

      final badgeLabel = find.text('-12:34 · 回到直播');
      expect(badgeLabel, findsOneWidget);
      final textWidget = tester.widget<Text>(badgeLabel);
      expect(
        textWidget.style?.fontFeatures,
        contains(const FontFeature.tabularFigures()),
      );
      final element = tester.element(badgeLabel);
      final painter = TextPainter(
        text: TextSpan(
          text: textWidget.data,
          style: DefaultTextStyle.of(element).style.merge(textWidget.style),
        ),
        maxLines: 1,
        textDirection: Directionality.of(element),
        textScaler: MediaQuery.textScalerOf(element),
        locale: Localizations.maybeLocaleOf(element),
      )..layout();
      final intrinsicWidth = painter.width;
      painter.dispose();
      expect(
        tester.getSize(badgeLabel).width,
        greaterThanOrEqualTo(intrinsicWidth - 0.5),
        reason: 'the trailing 播 glyph must not be clipped',
      );
      final badge = find.byKey(const Key('live-timeshift-badge'));
      expect(
        tester.getSize(badge).width,
        greaterThanOrEqualTo(intrinsicWidth + 16 - 0.5),
      );
      expect(tester.getRect(badge).right, lessThanOrEqualTo(surfaceRect.right));
      expect(find.byType(BackdropFilter), findsNothing);
      expect(
        find.descendant(of: controls, matching: find.byType(ScaleTransition)),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'live danmaku settings omits audio normalization and anchors to its trigger',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      final session = _FakeLiveSession(service: BiliLiveService(client));
      addTearDown(() {
        session.dispose();
        client.close();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: LiveDockTestHost(session: session, isFullscreen: true),
          ),
        ),
      );
      await tester.pump();
      final tune = find.byKey(const Key('live-settings'));
      final panel = find.byKey(const Key('live-danmaku-settings-panel'));
      Color? tuneColor() => tester
          .widget<Icon>(
            find.descendant(of: tune, matching: find.byIcon(Icons.tune_rounded)),
          )
          .color;
      final primary = Theme.of(tester.element(tune)).colorScheme.primary;
      expect(panel, findsNothing);
      expect(tuneColor(), Colors.white70);

      await tester.tap(tune);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));

      expect(panel, findsOneWidget);
      expect(tuneColor(), primary);
      expect(find.byKey(const Key('live-audio-section')), findsNothing);
      expect(find.text('自动音量均衡'), findsNothing);
      expect(find.text('均衡目标'), findsNothing);
      expect(find.text('弹幕设置'), findsOneWidget);
      expect(find.text('不透明度'), findsOneWidget);
      expect(find.text('显示区域'), findsOneWidget);
      expect(find.text('字号'), findsOneWidget);

      final triggerRect = tester.getRect(tune);
      final panelRect = tester.getRect(panel);
      expect(
        panelRect.center.dx,
        closeTo(triggerRect.center.dx, 1.0),
        reason: 'danmaku settings popover centers on the tune trigger',
      );
      expect(panelRect.left, greaterThanOrEqualTo(12));
      expect(panelRect.right, lessThanOrEqualTo(1280 - 12));

      await tester.tap(find.byKey(const Key('live-settings-close')));
      await tester.pump();
      expect(tuneColor(), Colors.white70);
      await tester.pump(const Duration(milliseconds: 220));
      expect(panel, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'live danmaku active state follows popover across fullscreen and external closes',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      final session = _FakeLiveSession(service: BiliLiveService(client));
      addTearDown(() {
        session.dispose();
        client.close();
      });
      var fullscreen = true;
      late StateSetter setHostState;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                setHostState = setState;
                return LiveDockTestHost(
                  session: session,
                  isFullscreen: fullscreen,
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();
      final tune = find.byKey(const Key('live-settings'));
      final panel = find.byKey(const Key('live-danmaku-settings-panel'));
      Color? tuneColor() => tester
          .widget<Icon>(
            find.descendant(of: tune, matching: find.byIcon(Icons.tune_rounded)),
          )
          .color;
      final primary = Theme.of(tester.element(tune)).colorScheme.primary;

      // Open in fullscreen.
      await tester.tap(tune);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      expect(panel, findsOneWidget);
      expect(tuneColor(), primary);

      // Toggling fullscreen closes and resets the highlight immediately.
      setHostState(() => fullscreen = false);
      await tester.pump();
      expect(tuneColor(), Colors.white70);
      await tester.pump(const Duration(milliseconds: 220));
      expect(panel, findsNothing);

      setHostState(() => fullscreen = true);
      await tester.pump();
      expect(panel, findsNothing);
      expect(tuneColor(), Colors.white70);

      // Reopen in fullscreen, then close through the outside mask.
      await tester.tap(tune);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      expect(panel, findsOneWidget);
      expect(tuneColor(), primary);
      await tester.tapAt(const Offset(20, 20));
      await tester.pump();
      expect(tuneColor(), Colors.white70);
      await tester.pump(const Duration(milliseconds: 220));
      expect(panel, findsNothing);

      // Clicking the trigger again while open closes it without leaving a
      // stale highlight behind; reopening remains immediately possible.
      await tester.tap(tune);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      expect(panel, findsOneWidget);
      await tester.tapAt(tester.getCenter(tune));
      await tester.pump();
      expect(tuneColor(), Colors.white70);
      await tester.pump(const Duration(milliseconds: 220));
      expect(panel, findsNothing);
      await tester.tap(tune);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      expect(panel, findsOneWidget);
      expect(tuneColor(), primary);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'live dock centers the danmaku bar and stays stable across badge and narrow widths',
    (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      final session = _FakeLiveSession(service: BiliLiveService(client));
      addTearDown(() {
        session.dispose();
        client.close();
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: LiveDockTestHost(session: session, isFullscreen: true),
          ),
        ),
      );
      await tester.pump();

      final controls = find.byKey(const Key('live-controls'));
      final bar = find.byType(AnchoredLiveDanmakuBar);
      final input = find.byKey(const Key('live-danmaku-input'));
      final quality = find.byKey(const Key('live-quality'));
      final fullscreen = find.byIcon(Icons.fullscreen_exit_rounded);
      expect(input, findsOneWidget);
      final controlsRect = tester.getRect(controls);
      final barBefore = tester.getRect(bar);
      final inputBefore = tester.getRect(input);
      final qualityBefore = tester.getRect(quality);
      final fullscreenBefore = tester.getRect(fullscreen);
      expect(
        barBefore.center.dx,
        closeTo(controlsRect.center.dx, 0.5),
        reason: 'wide-screen live danmaku capsule must be centered in its row',
      );
      expect(
        inputBefore.width,
        greaterThanOrEqualTo(240),
        reason: 'wide-screen live input must not be needlessly squeezed',
      );
      final surface = find.byKey(const Key('live-dock-surface'));
      expect(tester.getRect(surface).height, closeTo(52, 0.5));

      session.seedTimeshiftSnapshotForTest(
        const LiveTimeshiftSnapshot(
          tier: LiveTimeshiftCacheTier.mb128,
          state: LiveTimeshiftBehind(52),
          seekableStart: 0,
          seekableEnd: 1200,
          positionSeconds: 446,
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('live-timeshift-badge')), findsOneWidget);
      expect(find.text('-00:52 · 回到直播'), findsOneWidget);
      expect(tester.getRect(bar), barBefore);
      expect(tester.getRect(input), inputBefore);
      expect(tester.getRect(quality), qualityBefore);
      expect(tester.getRect(fullscreen), fullscreenBefore);
      expect(tester.takeException(), isNull);

      for (final width in [720.0, 640.0, 480.0, 360.0]) {
        tester.view.physicalSize = Size(width, 640);
        await tester.pump();
        expect(tester.takeException(), isNull, reason: 'width=$width overflow');
        expect(tester.getRect(surface).height, closeTo(72, 0.5));
        expect(find.byKey(const Key('live-settings')), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'live volume popup is vertical and never shifts controls in either badge state',
    (tester) async {
      tester.view.physicalSize = const Size(1120, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      final session = _FakeLiveSession(service: BiliLiveService(client));
      addTearDown(() {
        session.dispose();
        client.close();
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: LiveDockTestHost(session: session, isFullscreen: true),
          ),
        ),
      );
      await tester.pump();

      final bar = find.byType(AnchoredLiveDanmakuBar);
      final input = find.byKey(const Key('live-danmaku-input'));
      final surface = find.byType(PlayerDockSurface);
      final volumeButton = find.byKey(const Key('live-volume-button'));
      final popup = find.byKey(const Key('player-volume-popup'));
      final slider = find.byKey(const Key('player-volume-slider'));
      final liveBadge = find.byKey(const Key('live-badge-live'));
      final quality = find.byKey(const Key('live-quality'));
      final line = find.byKey(const Key('live-line'));
      final fullscreen = find.byIcon(Icons.fullscreen_exit_rounded);
      final barBefore = tester.getRect(bar);
      final inputBefore = tester.getRect(input);
      final badgeBefore = tester.getRect(liveBadge);
      final qualityBefore = tester.getRect(quality);
      final lineBefore = tester.getRect(line);
      final fullscreenBefore = tester.getRect(fullscreen);
      final volumeBefore = tester.getRect(volumeButton);
      final surfaceBefore = tester.getRect(surface);
      expect(inputBefore.width, greaterThanOrEqualTo(240));
      expect(popup, findsNothing);
      expect(find.byKey(const Key('player-volume-bridge')), findsNothing);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(volumeButton));
      addTearDown(mouse.removePointer);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      expect(popup, findsOneWidget);
      expect(slider, findsOneWidget);
      expect(find.text('60%'), findsOneWidget);
      expect(find.byTooltip('静音'), findsNothing);
      final popupRect = tester.getRect(popup);
      final sliderRect = tester.getRect(slider);
      expect(popupRect.width, inInclusiveRange(44, 48));
      expect(popupRect.height, inInclusiveRange(136, 150));
      expect(sliderRect.height, inInclusiveRange(84, 96));
      expect(sliderRect.height, greaterThan(sliderRect.width));
      expect(popupRect.bottom, lessThan(surfaceBefore.top));
      expect(surfaceBefore.top - popupRect.bottom, closeTo(7, 0.01));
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
      // Hovering the vertical volume overlay must not move or resize anything
      // in the dock row.
      expect(tester.getRect(bar), barBefore);
      expect(tester.getRect(input), inputBefore);
      expect(tester.getRect(liveBadge), badgeBefore);
      expect(tester.getRect(quality), qualityBefore);
      expect(tester.getRect(line), lineBefore);
      expect(tester.getRect(fullscreen), fullscreenBefore);
      expect(tester.getRect(volumeButton), volumeBefore);

      final iconCenter = tester.getCenter(volumeButton);
      await mouse.moveTo(bridgeRect.center);
      await tester.pump();
      expect(popup, findsOneWidget, reason: 'bridge center must stay open');
      for (final y in [
        iconCenter.dy - 8,
        iconCenter.dy - 18,
        popupRect.center.dy,
      ]) {
        await mouse.moveTo(Offset(iconCenter.dx, y));
        await tester.pump();
        expect(popup, findsOneWidget, reason: 'bridge y=$y must stay open');
      }
      final sliderCenter = tester.getCenter(slider);
      await mouse.moveTo(sliderCenter);
      await mouse.down(sliderCenter);
      await mouse.moveTo(sliderCenter.translate(0, -40));
      await tester.pump();
      await mouse.up();
      await tester.pump();
      expect(session.volume, greaterThan(60));
      expect(find.text('${session.volume.round()}%'), findsOneWidget);
      expect(tester.getRect(bar), barBefore);
      expect(tester.getRect(input), inputBefore);

      await mouse.moveTo(iconCenter);
      await tester.pump();
      await tester.tapAt(iconCenter);
      await tester.pump();
      expect(session.volume, 0);
      await mouse.moveTo(const Offset(20, 20));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      expect(popup, findsNothing);
      expect(find.byKey(const Key('player-volume-bridge')), findsNothing);
      expect(tester.getRect(bar), barBefore);
      expect(tester.getRect(input), inputBefore);
      expect(tester.getRect(liveBadge), badgeBefore);
      expect(tester.getRect(quality), qualityBefore);
      expect(tester.getRect(line), lineBefore);
      expect(tester.getRect(fullscreen), fullscreenBefore);

      // Switch the left badge to the long timeshift label and verify the
      // input keeps its stable width and horizontal position, then repeat the
      // hover invariance check.
      session.seedTimeshiftSnapshotForTest(
        const LiveTimeshiftSnapshot(
          tier: LiveTimeshiftCacheTier.mb128,
          state: LiveTimeshiftBehind(52),
          seekableStart: 0,
          seekableEnd: 1200,
          positionSeconds: 446,
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('live-timeshift-badge')), findsOneWidget);
      expect(find.byType(StealthProgressBar), findsOneWidget);
      final progressRect = tester.getRect(find.byType(StealthProgressBar));
      final timeshiftSurfaceBefore = tester.getRect(surface);
      expect(tester.getRect(input), inputBefore);
      expect(tester.getRect(bar), barBefore);
      final timeshiftBadge = find.byKey(const Key('live-timeshift-badge'));
      final timeshiftBarBefore = tester.getRect(bar);
      final timeshiftInputBefore = tester.getRect(input);
      final timeshiftBadgeBefore = tester.getRect(timeshiftBadge);
      final timeshiftQualityBefore = tester.getRect(quality);
      final timeshiftLineBefore = tester.getRect(line);
      final timeshiftFullscreenBefore = tester.getRect(fullscreen);
      final volumeAfter = tester.getRect(volumeButton);
      // Volume was muted above; restore to a non-zero value for the slider.
      await session.setVolume(60);
      await tester.pump();
      await mouse.moveTo(tester.getCenter(volumeButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      expect(popup, findsOneWidget);
      final timeshiftPopupRect = tester.getRect(popup);
      expect(timeshiftPopupRect.width, inInclusiveRange(44, 48));
      expect(timeshiftPopupRect.height, inInclusiveRange(136, 150));
      expect(timeshiftPopupRect.bottom, lessThan(progressRect.top));
      expect(timeshiftPopupRect.bottom, lessThan(timeshiftSurfaceBefore.top));
      expect(
        timeshiftSurfaceBefore.top - timeshiftPopupRect.bottom,
        closeTo(7, 0.01),
      );
      final timeshiftBridge = tester.getRect(
        find.byKey(const Key('player-volume-bridge')),
      );
      expect(timeshiftBridge.top, closeTo(timeshiftPopupRect.bottom, 0.01));
      expect(timeshiftBridge.bottom, closeTo(volumeAfter.top + 4, 0.01));
      expect(tester.getRect(bar), timeshiftBarBefore);
      expect(tester.getRect(input), timeshiftInputBefore);
      expect(tester.getRect(timeshiftBadge), timeshiftBadgeBefore);
      expect(tester.getRect(quality), timeshiftQualityBefore);
      expect(tester.getRect(line), timeshiftLineBefore);
      expect(tester.getRect(fullscreen), timeshiftFullscreenBefore);
      expect(tester.getRect(volumeButton), volumeAfter);
      await mouse.moveTo(const Offset(20, 20));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      expect(popup, findsNothing);
      expect(find.byKey(const Key('player-volume-bridge')), findsNothing);

      // Closed popup leaves the timeshift progress bar hover/click intact.
      final hitArea = find.byKey(const Key('player-progress-hit-area'));
      expect(hitArea.hitTestable(), findsOneWidget);
      final hitCenter = tester.getCenter(hitArea);
      await mouse.moveTo(hitCenter);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      expect(find.byKey(const Key('live-timeshift-preview')), findsOneWidget);
      final seekCountBefore = session.seekFractions.length;
      await tester.tapAt(hitCenter);
      await tester.pump();
      expect(session.seekFractions.length, greaterThan(seekCountBefore));
      await mouse.moveTo(const Offset(20, 20));
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'live line, quality and danmaku popovers are fade-only, stable and pixel-aligned',
    (tester) async {
      const dpr = 1.25;
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = dpr;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      final session = _FakeLiveSession(service: BiliLiveService(client));
      addTearDown(() {
        session.dispose();
        client.close();
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: LiveDockTestHost(session: session, isFullscreen: true),
          ),
        ),
      );
      await tester.pump();

      bool onPhysicalPixel(double value) {
        final physical = value * dpr;
        return (physical - physical.roundToDouble()).abs() < 1e-6;
      }

      for (final (buttonKey, panelKey, rightAnchored) in [
        (const Key('live-line'), const Key('live-line-panel'), true),
        (const Key('live-quality'), const Key('live-quality-panel'), true),
        (
          const Key('live-settings'),
          const Key('live-danmaku-settings-panel'),
          false,
        ),
      ]) {
        final button = find.byKey(buttonKey);
        expect(button, findsOneWidget);
        await tester.tap(button);
        await tester.pump();
        final panel = find.byKey(panelKey);
        expect(panel, findsOneWidget, reason: '$panelKey opens on first frame');

        final popoverFade = find.ancestor(
          of: panel,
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
            find.descendant(of: panel, matching: find.byType(type)),
            findsNothing,
            reason: '${type.toString()} inside $panelKey',
          );
        }
        for (final transform in tester.widgetList<Transform>(
          find.descendant(of: panel, matching: find.byType(Transform)),
        )) {
          final m = transform.transform.storage;
          final sx = math.sqrt(m[0] * m[0] + m[1] * m[1]);
          final sy = math.sqrt(m[4] * m[4] + m[5] * m[5]);
          expect((sx - 1).abs() > 1e-6 || (sy - 1).abs() > 1e-6, isFalse);
        }

        final firstRect = tester.getRect(panel);
        expect(
          onPhysicalPixel(rightAnchored ? firstRect.right : firstRect.left),
          isTrue,
          reason: '$panelKey horizontal anchor',
        );
        expect(
          onPhysicalPixel(firstRect.bottom),
          isTrue,
          reason: '$panelKey bottom anchor',
        );
        await tester.pump(const Duration(milliseconds: 80));
        expect(tester.getRect(panel), firstRect);
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.getRect(panel), firstRect);
        expect(tester.takeException(), isNull, reason: '$panelKey overflow');

        await tester.tapAt(const Offset(20, 20));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(panel, findsNothing, reason: '$panelKey closes');
      }
      await tester.pumpWidget(const SizedBox());
    },
  );
}
