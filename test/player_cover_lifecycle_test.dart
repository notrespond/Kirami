import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/player_engine.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/core/router/app_route_observer.dart';
import 'package:bilipure/models/playback_stream.dart';
import 'package:bilipure/models/video_detail.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:media_kit/media_kit.dart';

class _StubPlaybackService implements BiliPlaybackService {
  @override
  final BiliDioClient client = BiliDioClient(
    cookies: CookieService(CookieJar()),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeEnginePlayer implements Player {
  int playCalls = 0;
  int pauseCalls = 0;

  @override
  PlatformPlayer? get platform => null;

  @override
  Future<void> play() async {
    playCalls++;
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}

  @override
  Future<void> setVolume(double volume) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _detail = VideoDetail(
  aid: 1,
  bvid: 'BV1GJ411x7h7',
  title: '测试视频',
  tid: 1,
  cid: 2,
  duration: Duration(seconds: 120),
  pic: '',
  ownerName: 'UP',
  ownerFace: '',
  description: '',
  viewCount: 0,
  danmakuCount: 0,
  pages: [],
);

const _stream = PlaybackStreamInfo(
  quality: 80,
  qualities: [QualityOption(qn: 80, label: '1080P')],
  videos: [],
  audios: [],
);

void main() {
  setUp(() {
    PlayerEngine.setPlayerForTesting(_FakeEnginePlayer());
    PlayerEngine.setOwnerForTesting(null);
  });

  tearDown(() async {
    PlayerEngine.setOwnerForTesting(null);
    await PlayerEngine.release();
  });

  test(
    'suspendForCover pauses and resumeAfterCover replays when owning',
    () async {
      final player = _FakeEnginePlayer();
      PlayerEngine.setPlayerForTesting(player);
      final session = PlayerSession(service: _StubPlaybackService());
      addTearDown(session.dispose);
      PlayerEngine.setOwnerForTesting(session, hasLoadedStream: true);
      session.seedPlaybackForCoverTest(
        player: player,
        detail: _detail,
        info: _stream,
        cid: 2,
        at: const Duration(seconds: 42),
        isPlaying: true,
      );

      session.suspendForCover();
      await Future<void>.delayed(Duration.zero);

      expect(session.isCovered, isTrue);
      expect(player.pauseCalls, 1);
      expect(session.playing, isFalse);
      expect(session.position, const Duration(seconds: 42));

      await session.resumeAfterCover();

      expect(session.isCovered, isFalse);
      expect(player.playCalls, 1);
      expect(session.position, const Duration(seconds: 42));
    },
  );

  test('resumeAfterCover keeps a manually paused video paused', () async {
    final player = _FakeEnginePlayer();
    PlayerEngine.setPlayerForTesting(player);
    final session = PlayerSession(service: _StubPlaybackService());
    addTearDown(session.dispose);
    PlayerEngine.setOwnerForTesting(session, hasLoadedStream: true);
    session.seedPlaybackForCoverTest(
      player: player,
      detail: _detail,
      info: _stream,
      cid: 2,
      at: const Duration(seconds: 12),
      isPlaying: false,
    );

    session.suspendForCover();
    await Future<void>.delayed(Duration.zero);
    await session.resumeAfterCover();

    expect(session.isCovered, isFalse);
    expect(player.pauseCalls, 1);
    expect(player.playCalls, 0);
  });

  test(
    'resumeAfterCover recovers when another session stole the engine',
    () async {
      final player = _FakeEnginePlayer();
      PlayerEngine.setPlayerForTesting(player);
      final session = PlayerSession(service: _StubPlaybackService());
      addTearDown(session.dispose);
      PlayerEngine.setOwnerForTesting(session, hasLoadedStream: true);
      session.seedPlaybackForCoverTest(
        player: player,
        detail: _detail,
        info: _stream,
        cid: 2,
        at: const Duration(seconds: 30),
        isPlaying: true,
      );

      session.suspendForCover();
      await Future<void>.delayed(Duration.zero);
      final other = Object();
      PlayerEngine.setOwnerForTesting(other, hasLoadedStream: true);

      await session.resumeAfterCover();

      // Stub playback service cannot fetch a stream, so recovery surfaces an
      // error instead of trying to play the dead stream of the old owner.
      expect(session.isCovered, isFalse);
      expect(player.playCalls, 0);
      expect(session.ready, isFalse);
      expect(session.loading, isFalse);
    },
  );

  testWidgets(
    'route observer pauses a shell player while search and another player cover it',
    (tester) async {
      final events = <String>[];
      final router = GoRouter(
        observers: [appRouteObserver],
        initialLocation: '/player',
        routes: [
          ShellRoute(
            builder: (context, state, child) => child,
            routes: [
              GoRoute(
                path: '/player',
                builder: (context, _) => _CoverProbe(
                  label: 'A',
                  events: events,
                  onPushSearch: () => context.push('/search?q=test'),
                ),
              ),
              GoRoute(
                path: '/search',
                builder: (context, _) => Scaffold(
                  body: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('SEARCH'),
                        TextButton(
                          onPressed: () => context.push('/other'),
                          child: const Text('OPEN_OTHER'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              GoRoute(
                path: '/other',
                builder: (context, _) => Scaffold(
                  body: Center(
                    child: TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('POP_OTHER'),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      expect(events, ['push']);

      await tester.tap(find.text('OPEN_SEARCH'));
      await tester.pumpAndSettle();
      expect(find.text('SEARCH'), findsOneWidget);
      expect(events, ['push', 'covered']);

      await tester.tap(find.text('OPEN_OTHER'));
      await tester.pumpAndSettle();
      expect(find.text('POP_OTHER'), findsOneWidget);
      await tester.tap(find.text('POP_OTHER'));
      await tester.pumpAndSettle();
      expect(find.text('SEARCH'), findsOneWidget);
      // Returning to search must not resume the buried player yet.
      expect(events, ['push', 'covered']);

      Navigator.of(tester.element(find.text('SEARCH'))).pop();
      await tester.pumpAndSettle();
      expect(find.text('OPEN_SEARCH'), findsOneWidget);
      expect(events, ['push', 'covered', 'visible']);
    },
  );
}

class _CoverProbe extends StatefulWidget {
  const _CoverProbe({
    required this.label,
    required this.events,
    required this.onPushSearch,
  });

  final String label;
  final List<String> events;
  final VoidCallback onPushSearch;

  @override
  State<_CoverProbe> createState() => _CoverProbeState();
}

class _CoverProbeState extends State<_CoverProbe> with RouteAware {
  PageRoute<dynamic>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute<dynamic> && !identical(route, _route)) {
      if (_route != null) appRouteObserver.unsubscribe(this);
      _route = route;
      appRouteObserver.subscribe(this, route);
    }
  }

  @override
  void dispose() {
    appRouteObserver.unsubscribe(this);
    super.dispose();
  }

  @override
  void didPush() => widget.events.add('push');

  @override
  void didPushNext() => widget.events.add('covered');

  @override
  void didPopNext() => widget.events.add('visible');

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: TextButton(
          onPressed: widget.onPushSearch,
          child: const Text('OPEN_SEARCH'),
        ),
      ),
    );
  }
}
