// Real Windows-engine probe for the bottom-bar popovers:
// opens every point-on-demand and live popover through its real Flutter
// render/animation loop, verifies fade-only/no-scale invariants, stable
// first/mid/end geometry, physical-pixel anchors, and saves end-frame
// screenshots for visual inspection. Not part of the offline unit suite.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:bilipure/core/live/bili_live_service.dart';
import 'package:bilipure/core/live/live_session.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/core/widgets/matte_popover.dart';
import 'package:bilipure/models/bili_subtitle.dart';
import 'package:bilipure/models/live_room.dart';
import 'package:bilipure/models/playback_stream.dart';
import 'package:bilipure/models/video_detail.dart';
import 'package:bilipure/ui/pages/live/live_player_page.dart';
import 'package:bilipure/ui/widgets/floating_glass_player_dock.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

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
}

bool _hasNonUnitScale(Transform transform) {
  final m = transform.transform.storage;
  final sx = math.sqrt(m[0] * m[0] + m[1] * m[1]);
  final sy = math.sqrt(m[4] * m[4] + m[5] * m[5]);
  return (sx - 1).abs() > 1e-6 || (sy - 1).abs() > 1e-6;
}

void _expectNoMotionTransforms(WidgetTester tester, Finder scope) {
  for (final type in [
    ScaleTransition,
    AnimatedScale,
    SlideTransition,
    AnimatedSlide,
    SizeTransition,
  ]) {
    expect(
      find.descendant(of: scope, matching: find.byType(type)),
      findsNothing,
      reason: '$type must not be inside the popover',
    );
  }
  for (final transform in tester.widgetList<Transform>(
    find.descendant(of: scope, matching: find.byType(Transform)),
  )) {
    expect(_hasNonUnitScale(transform), isFalse);
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('real Windows bottom-bar popover stability probe', (tester) async {
    final captureKey = GlobalKey();
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    await client.initialize();
    addTearDown(client.close);

    final session = PlayerSession(service: BiliPlaybackService(client));
    addTearDown(session.dispose);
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

    final liveClient = BiliDioClient(cookies: CookieService(CookieJar()));
    await liveClient.initialize();
    addTearDown(liveClient.close);
    final liveSession = _FakeLiveSession(
      service: BiliLiveService(liveClient),
    );
    addTearDown(liveSession.dispose);

    final shotDir = Directory('build/popover_probe');
    shotDir.createSync(recursive: true);

    Future<void> saveShot(String name) async {
      try {
        final boundary =
            captureKey.currentContext?.findRenderObject()
                as RenderRepaintBoundary?;
        if (boundary == null) return;
        final image = await boundary.toImage(pixelRatio: 1);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        if (data != null) {
          File('${shotDir.path}/$name.png').writeAsBytesSync(
            data.buffer.asUint8List(),
          );
        }
      } catch (error) {
        debugPrint('PROBE screenshot $name failed: $error');
      }
    }

    Future<void> verifyPopup({
      required String name,
      required Finder button,
      required Finder panel,
      required bool rightAnchored,
      required double dpr,
      required Future<void> Function() close,
    }) async {
      await tester.tap(button);
      await tester.pump();
      expect(panel, findsOneWidget, reason: '$name opens on first frame');
      final fade = find.ancestor(
        of: panel,
        matching: find.byType(MattePopoverFade),
      );
      if (fade.evaluate().isNotEmpty) {
        _expectNoMotionTransforms(tester, fade);
      } else {
        _expectNoMotionTransforms(tester, panel);
      }
      final firstRect = tester.getRect(panel);
      bool onPixel(double value) {
        final physical = value * dpr;
        return (physical - physical.roundToDouble()).abs() < 1e-5;
      }

      expect(
        onPixel(rightAnchored ? firstRect.right : firstRect.left),
        isTrue,
        reason: '$name horizontal anchor not on physical pixel',
      );
      expect(
        onPixel(firstRect.bottom),
        isTrue,
        reason: '$name bottom anchor not on physical pixel',
      );
      await tester.pump(const Duration(milliseconds: 80));
      expect(tester.getRect(panel), firstRect, reason: '$name mid rect');
      if (name == 'subtitle') await saveShot('subtitle_mid');
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getRect(panel), firstRect, reason: '$name end rect');
      expect(tester.takeException(), isNull, reason: '$name overflow');
      await tester.pump();
      await saveShot(name);
      debugPrint(
        'PROBE $name rect=$firstRect dpr=$dpr '
        'fadeOnly=true sizeStable=true',
      );
      await close();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      expect(panel, findsNothing, reason: '$name closes');
    }

    // 1) Point-on-demand dock.
    await tester.pumpWidget(
      RepaintBoundary(
        key: captureKey,
        child: MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: SizedBox.expand(
              child: FloatingGlassPlayerDock(session: session),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final surfaceDpr = MediaQuery.devicePixelRatioOf(
      tester.element(find.byType(FloatingGlassPlayerDock)),
    );
    for (final (name, buttonKey, type, rightAnchored) in [
      ('subtitle', const Key('player-subtitle'), DockPopoverType.subtitle, false),
      ('quality', const Key('player-quality'), DockPopoverType.quality, false),
      ('speed', const Key('player-speed'), DockPopoverType.speed, false),
      ('shader', const Key('player-shader'), DockPopoverType.shader, true),
      (
        'playbackSettings',
        const Key('player-settings'),
        DockPopoverType.playbackSettings,
        true,
      ),
      (
        'danmaku',
        const Key('player-danmaku-settings'),
        DockPopoverType.danmaku,
        false,
      ),
    ]) {
      final button = find.byKey(buttonKey);
      expect(button, findsOneWidget, reason: '$name trigger');
      await verifyPopup(
        name: name,
        button: button,
        panel: find.byKey(ValueKey(type)),
        rightAnchored: rightAnchored,
        dpr: surfaceDpr,
        close: () async {
          await tester.tap(button);
        },
      );
    }

    // 2) Live dock.
    await tester.pumpWidget(
      RepaintBoundary(
        key: captureKey,
        child: MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: LiveDockTestHost(session: liveSession, isFullscreen: true),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final liveDpr = MediaQuery.devicePixelRatioOf(
      tester.element(find.byType(LiveDockTestHost)),
    );
    for (final (name, buttonKey, panelKey, rightAnchored) in [
      ('liveLine', const Key('live-line'), const Key('live-line-panel'), true),
      (
        'liveQuality',
        const Key('live-quality'),
        const Key('live-quality-panel'),
        true,
      ),
      (
        'liveDanmaku',
        const Key('live-settings'),
        const Key('live-danmaku-settings-panel'),
        false,
      ),
    ]) {
      final button = find.byKey(buttonKey);
      expect(button, findsOneWidget, reason: '$name trigger');
      await verifyPopup(
        name: name,
        button: button,
        panel: find.byKey(panelKey),
        rightAnchored: rightAnchored,
        dpr: liveDpr,
        close: () async {
          await tester.tapAt(const Offset(20, 20));
          await tester.pump(const Duration(milliseconds: 350));
        },
      );
    }
    debugPrint('PROBE all bottom-bar popovers passed (dpr=$surfaceDpr)');
    await tester.pumpWidget(const SizedBox.shrink());
  }, timeout: const Timeout(Duration(minutes: 2)));
}
