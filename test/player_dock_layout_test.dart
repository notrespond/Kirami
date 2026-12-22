import 'package:bilipure/core/live/bili_live_service.dart';
import 'package:bilipure/core/live/live_session.dart';
import 'package:bilipure/core/live/live_timeshift.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/models/danmaku_comment.dart';
import 'package:bilipure/models/live_room.dart';
import 'package:bilipure/models/video_detail.dart';
import 'package:bilipure/ui/pages/live/live_player_page.dart';
import 'package:bilipure/ui/widgets/danmaku_waveform.dart';
import 'package:bilipure/ui/widgets/floating_glass_player_dock.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

DanmakuComment _comment(String text, int seconds, {String dmid = ''}) =>
    DanmakuComment(
      time: Duration(seconds: seconds),
      mode: DanmakuCommentMode.scroll,
      fontSize: 25,
      color: const Color(0xFFFFFFFF),
      text: text,
      dmid: dmid,
    );

class _LayoutPlaybackService extends BiliPlaybackService {
  _LayoutPlaybackService(super.client, this.commentsToLoad);

  final List<DanmakuComment> commentsToLoad;

  @override
  Future<List<DanmakuComment>> fetchDanmaku(
    int cid, {
    int aid = 0,
    String bvid = '',
    Duration duration = Duration.zero,
    CancelToken? cancelToken,
  }) async => commentsToLoad;

  @override
  Future<Map<String, DanmakuLikeInfo>> fetchLikeStats({
    required int cid,
    required Iterable<String> dmids,
  }) async => {};
}

class _LayoutLiveSession extends LiveSession {
  _LayoutLiveSession({required super.service}) {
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
  ];

  @override
  List<LiveStreamSource> get sources => _sources;

  @override
  List<int> get lineIndexes => const [0];

  @override
  List<String> get formats => const ['flv'];

  @override
  List<String> get codecs => const ['avc'];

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

  @override
  Future<void> returnToLiveEdge() async {}

  @override
  Future<bool> seekToTimelineFraction(double fraction) async => true;
}

void _useDesktopViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1280, 720);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<PlayerSession> _createVodSession(
  WidgetTester tester,
  BiliDioClient client, {
  required bool withWaveform,
}) async {
  final comments = withWaveform
      ? [
          for (var i = 0; i < 18; i++)
            _comment('高能点 $i', 3 + i * 3, dmid: 'd$i'),
        ]
      : const <DanmakuComment>[];
  final session = PlayerSession(
    service: _LayoutPlaybackService(client, comments),
  )..video = const VideoDetail(
      aid: 1,
      bvid: 'BV1GJ411x7h7',
      title: '播放器测试',
      tid: 21,
      cid: 100,
      duration: Duration(seconds: 60),
      pic: '',
      ownerName: 'UP',
      ownerFace: '',
      description: '',
      viewCount: 1,
      danmakuCount: 18,
      pages: [],
    )..currentCid = 100
    ..duration = const Duration(seconds: 60);
  addTearDown(session.dispose);
  if (withWaveform) {
    await session.retryDanmaku();
  }
  return session;
}

Future<void> _pumpVodDock(WidgetTester tester, PlayerSession session) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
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
}

Future<void> _pumpLiveDock(
  WidgetTester tester,
  _LayoutLiveSession session,
) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      home: Scaffold(
        body: LiveDockTestHost(session: session, isFullscreen: true),
      ),
    ),
  );
  await tester.pump();
}

LiveTimeshiftSnapshot _timeshiftAtEdge() => const LiveTimeshiftSnapshot(
  tier: LiveTimeshiftCacheTier.mb128,
  state: LiveTimeshiftAtEdge(),
  seekableStart: 0,
  seekableEnd: 120,
  positionSeconds: 118,
);

void main() {
  testWidgets(
    'live timeshift dock removes waveform placeholder and tightens top rhythm',
    (tester) async {
      _useDesktopViewport(tester);
      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      addTearDown(client.close);

      final vod = await _createVodSession(
        tester,
        client,
        withWaveform: true,
      );
      expect(vod.visibleDanmakuTimes, isNotEmpty);
      await _pumpVodDock(tester, vod);
      expect(find.byType(DanmakuWaveform), findsOneWidget);
      final vodProgressHeight = tester
          .getSize(find.byType(StealthProgressBar))
          .height;
      final vodSurfaceHeight = tester
          .getSize(find.byType(PlayerDockSurface))
          .height;
      expect(vodProgressHeight, StealthProgressBar.waveHeight);

      final live = _LayoutLiveSession(service: BiliLiveService(client));
      addTearDown(live.dispose);
      live.seedTimeshiftSnapshotForTest(_timeshiftAtEdge());
      await _pumpLiveDock(tester, live);

      final surface = find.byKey(const Key('live-dock-surface'));
      final progress = find.byType(StealthProgressBar);
      final hitArea = find.byKey(const Key('player-progress-hit-area'));
      final track = find.byKey(const Key('player-progress-track'));
      final controls = find.byKey(const Key('live-controls'));
      expect(find.descendant(of: surface, matching: progress), findsOneWidget);
      expect(find.byType(DanmakuWaveform), findsNothing);

      final surfaceRect = tester.getRect(surface);
      final progressRect = tester.getRect(progress);
      final controlsRect = tester.getRect(controls);
      final trackRect = tester.getRect(track);
      expect(progressRect.height, StealthProgressBar.compactHeight);
      expect(progressRect.height, lessThan(vodProgressHeight));
      expect(
        tester.getSize(surface).height,
        lessThan(vodSurfaceHeight - 12),
        reason: 'live dock must drop the 20px waveform reservation',
      );
      expect(tester.getSize(hitArea).height, inInclusiveRange(14, 16));
      expect(
        trackRect.height,
        inInclusiveRange(3.0, 4.0),
        reason: 'compact track stays thin at rest',
      );
      final trackCenterFromSurfaceTop = trackRect.center.dy - surfaceRect.top;
      expect(trackCenterFromSurfaceTop, greaterThanOrEqualTo(12.0));
      expect(
        trackCenterFromSurfaceTop,
        lessThan(24.0),
        reason: 'no 30px+ empty top above the progress track',
      );
      expect(
        progressRect.top - surfaceRect.top,
        inInclusiveRange(8.0, 10.0),
      );
      expect(
        controlsRect.top - progressRect.bottom,
        inInclusiveRange(4.0, 6.0),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'live timeshift preview floats above the dock without growing it',
    (tester) async {
      _useDesktopViewport(tester);
      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      addTearDown(client.close);
      final live = _LayoutLiveSession(service: BiliLiveService(client));
      addTearDown(live.dispose);
      live.seedTimeshiftSnapshotForTest(_timeshiftAtEdge());
      await _pumpLiveDock(tester, live);

      final surface = find.byKey(const Key('live-dock-surface'));
      final controls = find.byKey(const Key('live-controls'));
      final surfaceRect = tester.getRect(surface);
      final controlsRect = tester.getRect(controls);
      final surfaceHeight = surfaceRect.height;

      final hitRect = tester.getRect(
        find.byKey(const Key('player-progress-hit-area')),
      );
      final gesture = await tester.startGesture(hitRect.center);
      await gesture.moveBy(Offset(-hitRect.width * 0.25, 0));
      await tester.pump();
      expect(find.byKey(const Key('live-timeshift-preview')), findsOneWidget);
      final bubbleRect = tester.getRect(
        find.byKey(const Key('live-timeshift-preview-bubble')),
      );
      expect(
        bubbleRect.bottom,
        lessThanOrEqualTo(surfaceRect.top),
        reason: 'the time bubble must render outside the dark dock surface',
      );
      expect(surfaceRect.top - bubbleRect.bottom, closeTo(6.0, 0.1));
      expect(tester.getRect(surface), surfaceRect);
      expect(tester.getRect(controls), controlsRect);
      expect(tester.getSize(surface).height, surfaceHeight);
      await gesture.up();
      await tester.pump();
      expect(find.byKey(const Key('live-timeshift-preview')), findsNothing);
      expect(tester.getSize(surface).height, surfaceHeight);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await tester.pump();
      await mouse.moveTo(hitRect.center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const Key('live-timeshift-preview')), findsOneWidget);
      final hoveredTrackHeight = tester
          .getSize(find.byKey(const Key('player-progress-track')))
          .height;
      expect(hoveredTrackHeight, greaterThan(3.0));
      expect(hoveredTrackHeight, lessThanOrEqualTo(4.5));
      expect(tester.getSize(surface).height, surfaceHeight);
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const Key('live-timeshift-preview')), findsNothing);
      expect(tester.getSize(surface).height, surfaceHeight);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'live dock without timeshift progress keeps symmetric padding and no overflow',
    (tester) async {
      _useDesktopViewport(tester);
      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      addTearDown(client.close);
      final live = _LayoutLiveSession(service: BiliLiveService(client));
      addTearDown(live.dispose);
      await _pumpLiveDock(tester, live);

      final surface = find.byKey(const Key('live-dock-surface'));
      final controls = find.byKey(const Key('live-controls'));
      expect(find.byType(StealthProgressBar), findsNothing);
      final surfaceRect = tester.getRect(surface);
      final controlsRect = tester.getRect(controls);
      final topPadding = controlsRect.top - surfaceRect.top;
      final bottomPadding = surfaceRect.bottom - controlsRect.bottom;
      expect(topPadding, closeTo(8.0, 0.01));
      expect(bottomPadding, closeTo(topPadding, 0.01));
      expect(
        surfaceRect.height,
        closeTo(controlsRect.height + topPadding + bottomPadding, 0.01),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('VOD dock compacts when no waveform data is available', (
    tester,
  ) async {
    _useDesktopViewport(tester);
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    addTearDown(client.close);

    final withWave = await _createVodSession(
      tester,
      client,
      withWaveform: true,
    );
    await _pumpVodDock(tester, withWave);
    final waveSurfaceHeight = tester
        .getSize(find.byType(PlayerDockSurface))
        .height;
    final waveProgressHeight = tester
        .getSize(find.byType(StealthProgressBar))
        .height;

    final withoutWave = await _createVodSession(
      tester,
      client,
      withWaveform: false,
    );
    await _pumpVodDock(tester, withoutWave);
    expect(find.byType(DanmakuWaveform), findsNothing);
    final compactProgressHeight = tester
        .getSize(find.byType(StealthProgressBar))
        .height;
    final compactSurfaceHeight = tester
        .getSize(find.byType(PlayerDockSurface))
        .height;
    expect(compactProgressHeight, StealthProgressBar.compactHeight);
    expect(
      waveProgressHeight - compactProgressHeight,
      StealthProgressBar.waveHeight - StealthProgressBar.compactHeight,
    );
    expect(waveSurfaceHeight - compactSurfaceHeight, closeTo(20.0, 0.01));
    expect(tester.takeException(), isNull);
  });
}
