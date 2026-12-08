import 'package:bilipure/core/live/bili_live_service.dart';
import 'package:bilipure/core/live/live_session.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/models/live_room.dart';
import 'package:bilipure/ui/pages/live/live_player_page.dart';
import 'package:bilipure/ui/widgets/morphing_play_pause_icon.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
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

      // 3. Volume spring expands on hover, shows tabular % label, responds to wheel.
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
}
