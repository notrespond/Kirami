import 'dart:async';
import 'dart:ui' show Rect;

import 'package:bilipure/core/live/bili_live_service.dart';
import 'package:bilipure/core/live/live_session.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/playback_session_controller.dart';
import 'package:bilipure/core/player/player_engine.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/core/player/shader_service.dart';
import 'package:bilipure/core/storage/mini_pip_preferences_store.dart';
import 'package:bilipure/core/window/desktop_window.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:bilipure/models/live_room.dart';
import 'package:bilipure/models/playback_stream.dart';
import 'package:bilipure/models/video_detail.dart';
import 'package:bilipure/providers/app_providers.dart';
import 'package:bilipure/providers/app_settings_provider.dart';
import 'package:bilipure/providers/mini_pip_provider.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class _MemoryMiniPipStore extends MiniPipPreferencesStore {
  @override
  Future<double?> loadWidth() async => null;

  @override
  Future<void> saveWidth(double width) async {}
}

class _StubPlaybackService implements BiliPlaybackService {
  _StubPlaybackService(this.client);

  @override
  final BiliDioClient client;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubLiveService implements BiliLiveService {
  _StubLiveService(this.client);

  @override
  final BiliDioClient client;

  final Completer<LivePlayInfo> playInfoCompleter =
      Completer<LivePlayInfo>();

  @override
  Future<LivePlayInfo> playInfo(int roomId, {int qn = 10000}) =>
      playInfoCompleter.future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopShaderService extends ShaderService {
  @override
  Future<void> applyDecoding(
    Player player, {
    required VideoOutputDriver outputDriver,
    required bool hardwareDecoding,
    bool upscaling = false,
    bool preferZeroCopy = false,
  }) async {}

  @override
  Future<ShaderApplication> apply(
    Player player, {
    required UpscaleProfile profile,
    required int tid,
    ShaderTier tier = ShaderTier.balanced,
    bool rtxVsr = false,
    bool hardwareDecoding = true,
    bool isBangumi = false,
    int? liveParentAreaId,
    int sourceWidth = 0,
    int sourceHeight = 0,
    int viewportWidth = 0,
    int viewportHeight = 0,
    double sourceFps = 0,
    bool preferZeroCopy = false,
    bool forceUpscale = false,
    bool isLive = false,
    bool danmakuVisible = false,
    bool tierExplicit = true,
  }) async {
    return ShaderApplication(
      files: const [],
      plan: ShaderService.plan(
        profile: UpscaleProfile.off,
        tid: tid,
        tier: ShaderTier.balanced,
      ),
    );
  }
}

class _FakePlayerStream implements PlayerStream {
  final StreamController<bool> playingController =
      StreamController<bool>.broadcast();

  @override
  Stream<bool> get playing => playingController.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => Stream<Never>.empty();
}

class _FakeLivePlayer implements Player {
  _FakeLivePlayer(this.events, {this.onCreated}) {
    onCreated?.call();
  }

  final List<String> events;
  final void Function()? onCreated;
  final _FakePlayerStream _stream = _FakePlayerStream();
  bool disposed = false;
  int disposeCalls = 0;
  int playCalls = 0;
  int pauseCalls = 0;
  int playOrPauseCalls = 0;

  @override
  PlatformPlayer? get platform => null;

  @override
  PlayerStream get stream => _stream;

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> play() async {
    playCalls++;
    events.add('live_player_play');
    _stream.playingController.add(true);
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
    events.add('live_player_pause');
    _stream.playingController.add(false);
  }

  @override
  Future<void> playOrPause() async {
    playOrPauseCalls++;
    events.add('live_player_play_or_pause');
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {
    disposed = true;
    disposeCalls++;
    events.add('live_player_dispose');
    await _stream.playingController.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeVideoController implements VideoController {
  _FakeVideoController(this.player);

  @override
  final Player player;

  @override
  final ValueNotifier<Rect?> rect = ValueNotifier<Rect?>(null);

  @override
  final ValueNotifier<int?> id = ValueNotifier<int?>(null);

  @override
  final ValueNotifier<int?> renderedTextureId = ValueNotifier<int?>(null);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _GatedEnginePlayer implements Player {
  _GatedEnginePlayer(this.events);

  final List<String> events;
  final Completer<void> disposeStarted = Completer<void>();
  final Completer<void> disposeGate = Completer<void>();
  int setVolumeCalls = 0;
  int stopCalls = 0;
  int disposeCalls = 0;

  @override
  PlatformPlayer? get platform => null;

  @override
  Future<void> setVolume(double volume) async {
    setVolumeCalls++;
    events.add('old_player_mute');
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    events.add('old_player_stop');
  }

  @override
  Future<void> pause() async {}

  @override
  Future<void> dispose() async {
    disposeCalls++;
    events.add('old_player_dispose_start');
    if (!disposeStarted.isCompleted) disposeStarted.complete();
    await disposeGate.future;
    events.add('old_player_dispose_done');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _BlockingLiveSession extends LiveSession {
  _BlockingLiveSession(BiliLiveService service, this.events)
    : super(service: service);

  final List<String> events;
  final Completer<void> closeStarted = Completer<void>();
  final Completer<void> closeGate = Completer<void>();
  int closeCalls = 0;

  @override
  Future<void> closeAndRelease() async {
    closeCalls++;
    events.add('old_live_close_start');
    if (!closeStarted.isCompleted) closeStarted.complete();
    await closeGate.future;
    events.add('old_live_close_done');
  }
}

const _detail = VideoDetail(
  aid: 1,
  bvid: 'BV1SERIAL0001',
  title: 'Serialization Test',
  tid: 21,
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

class _Harness {
  _Harness(this.client, this.playback, this.events, this.oldSession, this.oldPlayer);

  final BiliDioClient client;
  final PlaybackSessionController playback;
  final List<String> events;
  final PlayerSession oldSession;
  final _GatedEnginePlayer oldPlayer;
}

Future<_Harness> _seedOldVideoSession({required String bvid}) async {
  final client = BiliDioClient(cookies: CookieService(CookieJar()));
  addTearDown(client.close);
  final container = ProviderContainer(
    overrides: [
      desktopWindowProvider.overrideWithValue(const DesktopWindow.disabled()),
      miniPipPreferencesStoreProvider.overrideWithValue(
        _MemoryMiniPipStore(),
      ),
      initialSettingsProvider.overrideWithValue(const AppSettings()),
    ],
  );
  addTearDown(container.dispose);
  final playback = container.read(playbackSessionProvider);
  final events = <String>[];
  final nativePlayer = _GatedEnginePlayer(events);
  PlayerEngine.setPlayerForTesting(nativePlayer);
  final oldSession = PlayerSession(
    service: _StubPlaybackService(client),
    shaders: _NoopShaderService(),
  );
  PlayerEngine.setOwnerForTesting(oldSession, hasLoadedStream: true);
  oldSession.seedPlaybackForCoverTest(
    player: nativePlayer,
    detail: _detail,
    info: _stream,
    cid: 2,
    at: const Duration(seconds: 1),
    isPlaying: true,
  );
  // Keep teardown focused on engine release; skip history persistence side effects.
  oldSession.ready = false;
  playback.registerVideoSession(
    oldSession,
    bvid: bvid,
    cid: 2,
    title: _detail.title,
  );
  return _Harness(
    client,
    playback,
    events,
    oldSession,
    nativePlayer,
  );
}

LiveSession _newLiveSession({
  required BiliLiveService service,
  required List<String> events,
  required Completer<void> playerCreated,
  required List<_FakeLivePlayer> createdPlayers,
}) {
  return LiveSession(
    service: service,
    shaders: _NoopShaderService(),
    releaseIdleEngine: () async => events.add('release_idle_engine'),
    ensureMediaKitReady: () async => events.add('ensure_mediakit_ready'),
    createPlayer: () {
      events.add('create_live_player');
      final player = _FakeLivePlayer(
        events,
        onCreated: () {
          if (!playerCreated.isCompleted) playerCreated.complete();
        },
      );
      createdPlayers.add(player);
      return player;
    },
    createVideoController: _FakeVideoController.new,
  );
}

void main() {
  tearDown(() async {
    PlayerEngine.onDisposeForTesting = null;
    PlayerEngine.shaderChainActive = false;
    PlayerEngine.setOwnerForTesting(null);
    await PlayerEngine.release();
  });

  test(
    'live togglePlay sends explicit play/pause from the session playing state',
    () async {
      final liveClient = BiliDioClient(cookies: CookieService(CookieJar()));
      addTearDown(liveClient.close);
      final service = _StubLiveService(liveClient);
      final events = <String>[];
      final createdPlayers = <_FakeLivePlayer>[];
      final playerCreated = Completer<void>();
      final session = _newLiveSession(
        service: service,
        events: events,
        playerCreated: playerCreated,
        createdPlayers: createdPlayers,
      );
      addTearDown(session.dispose);

      unawaited(session.load(1001));
      await playerCreated.future;
      await pumpEventQueue();
      final player = createdPlayers.single;

      session.playing = true;
      await session.togglePlay();
      expect(player.pauseCalls, 1);
      expect(player.playCalls, 0);
      expect(player.playOrPauseCalls, 0);
      await pumpEventQueue();
      expect(session.playing, isFalse);

      await session.togglePlay();
      expect(player.pauseCalls, 1);
      expect(player.playCalls, 1);
      expect(player.playOrPauseCalls, 0);
      await pumpEventQueue();
      expect(session.playing, isTrue);

      service.playInfoCompleter.completeError(StateError('test end'));
      await pumpEventQueue();
    },
  );

  test(
    'old video closeAndRelease completes strictly before the new live Player is created',
    () async {
      final harness = await _seedOldVideoSession(bvid: 'BV1OLD1');
      final liveClient = BiliDioClient(cookies: CookieService(CookieJar()));
      addTearDown(liveClient.close);
      final service = _StubLiveService(liveClient);
      final createdPlayers = <_FakeLivePlayer>[];
      final playerCreated = Completer<void>();
      final session = _newLiveSession(
        service: service,
        events: harness.events,
        playerCreated: playerCreated,
        createdPlayers: createdPlayers,
      );
      addTearDown(session.dispose);

      final gate = harness.playback.prepareForNewLive(1001);
      final epoch = harness.playback.transitionEpoch;
      session.bindPlaybackTransition(
        gate: gate,
        isCurrent: () => harness.playback.isTransitionCurrent(epoch),
      );
      unawaited(session.load(1001));

      await harness.oldPlayer.disposeStarted.future;
      await pumpEventQueue();
      // Teardown is still in flight: the new live player must not exist yet.
      expect(createdPlayers, isEmpty);
      expect(harness.events, isNot(contains('create_live_player')));
      expect(PlayerEngine.hasOwner, isFalse);

      harness.oldPlayer.disposeGate.complete();
      expect(await gate, isTrue);
      await playerCreated.future;

      expect(createdPlayers, hasLength(1));
      expect(harness.oldPlayer.disposeCalls, 1);
      expect(PlayerEngine.hasPlayer, isFalse);
      expect(PlayerEngine.hasOwner, isFalse);
      final closeIndex = harness.events.indexOf('old_player_dispose_done');
      final createIndex = harness.events.indexOf('create_live_player');
      expect(closeIndex, greaterThanOrEqualTo(0));
      expect(createIndex, greaterThan(closeIndex));
      expect(
        harness.events.indexOf('release_idle_engine'),
        greaterThan(closeIndex),
      );
      expect(
        harness.events.indexOf('ensure_mediakit_ready'),
        greaterThan(closeIndex),
      );

      service.playInfoCompleter.completeError(StateError('test end'));
      await pumpEventQueue();
    },
  );

  test(
    'disposing the live page while teardown is pending never creates a live Player',
    () async {
      final harness = await _seedOldVideoSession(bvid: 'BV1OLD2');
      final liveClient = BiliDioClient(cookies: CookieService(CookieJar()));
      addTearDown(liveClient.close);
      final service = _StubLiveService(liveClient);
      final createdPlayers = <_FakeLivePlayer>[];
      final playerCreated = Completer<void>();
      final session = _newLiveSession(
        service: service,
        events: harness.events,
        playerCreated: playerCreated,
        createdPlayers: createdPlayers,
      );

      final gate = harness.playback.prepareForNewLive(1001);
      final epoch = harness.playback.transitionEpoch;
      session.bindPlaybackTransition(
        gate: gate,
        isCurrent: () => harness.playback.isTransitionCurrent(epoch),
      );
      unawaited(session.load(1001));

      await harness.oldPlayer.disposeStarted.future;
      session.dispose();
      harness.oldPlayer.disposeGate.complete();
      expect(await gate, isTrue);
      await pumpEventQueue();

      expect(createdPlayers, isEmpty);
      expect(harness.events, isNot(contains('create_live_player')));
      expect(harness.events, contains('old_player_dispose_done'));

      service.playInfoCompleter.completeError(StateError('disposed'));
      await pumpEventQueue();
    },
  );

  test(
    'switching rooms while teardown is pending aborts the stale live Player',
    () async {
      final harness = await _seedOldVideoSession(bvid: 'BV1OLD3');
      final liveClientA = BiliDioClient(cookies: CookieService(CookieJar()));
      final liveClientB = BiliDioClient(cookies: CookieService(CookieJar()));
      addTearDown(liveClientA.close);
      addTearDown(liveClientB.close);
      final serviceA = _StubLiveService(liveClientA);
      final serviceB = _StubLiveService(liveClientB);
      final createdA = <_FakeLivePlayer>[];
      final createdB = <_FakeLivePlayer>[];
      final createdGateA = Completer<void>();
      final createdGateB = Completer<void>();
      final sessionA = _newLiveSession(
        service: serviceA,
        events: harness.events,
        playerCreated: createdGateA,
        createdPlayers: createdA,
      );
      final sessionB = _newLiveSession(
        service: serviceB,
        events: harness.events,
        playerCreated: createdGateB,
        createdPlayers: createdB,
      );
      addTearDown(sessionA.dispose);
      addTearDown(sessionB.dispose);

      final gateA = harness.playback.prepareForNewLive(1001);
      final epochA = harness.playback.transitionEpoch;
      sessionA.bindPlaybackTransition(
        gate: gateA,
        isCurrent: () => harness.playback.isTransitionCurrent(epochA),
      );
      unawaited(sessionA.load(1001));
      await harness.oldPlayer.disposeStarted.future;

      final gateB = harness.playback.prepareForNewLive(1002);
      final epochB = harness.playback.transitionEpoch;
      expect(epochB, greaterThan(epochA));
      expect(harness.playback.isTransitionCurrent(epochA), isFalse);
      sessionB.bindPlaybackTransition(
        gate: gateB,
        isCurrent: () => harness.playback.isTransitionCurrent(epochB),
      );
      unawaited(sessionB.load(1002));

      harness.oldPlayer.disposeGate.complete();
      expect(await gateA, isFalse);
      expect(await gateB, isTrue);
      await createdGateB.future;
      await pumpEventQueue();

      expect(createdA, isEmpty);
      expect(createdB, hasLength(1));
      final closeIndex = harness.events.indexOf('old_player_dispose_done');
      expect(
        harness.events.indexOf('create_live_player'),
        greaterThan(closeIndex),
      );

      serviceA.playInfoCompleter.completeError(StateError('test end'));
      serviceB.playInfoCompleter.completeError(StateError('test end'));
      await pumpEventQueue();
    },
  );

  test('prepareForNewVideo serializes teardown of an existing live session', () async {
    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    addTearDown(client.close);
    final container = ProviderContainer(
      overrides: [
        desktopWindowProvider.overrideWithValue(const DesktopWindow.disabled()),
        miniPipPreferencesStoreProvider.overrideWithValue(
          _MemoryMiniPipStore(),
        ),
        initialSettingsProvider.overrideWithValue(const AppSettings()),
      ],
    );
    addTearDown(container.dispose);
    final playback = container.read(playbackSessionProvider);
    final events = <String>[];
    final oldLive = _BlockingLiveSession(
      _StubLiveService(client),
      events,
    );
    addTearDown(oldLive.dispose);
    playback.registerLiveSession(oldLive, roomId: 1001);

    final gate = playback.prepareForNewVideo('BV1NEW', 5);
    await oldLive.closeStarted.future;
    await pumpEventQueue();
    expect(oldLive.closeCalls, 1);
    oldLive.closeGate.complete();
    expect(await gate, isTrue);
    expect(events, ['old_live_close_start', 'old_live_close_done']);
    expect(playback.hasSession, isFalse);
  });
}
