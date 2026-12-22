import 'package:bilipure/core/live/bili_live_service.dart';
import 'package:bilipure/core/live/live_session.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/player_engine.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/core/player/player_video_output.dart';
import 'package:bilipure/core/player/shader_service.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:bilipure/models/bili_subtitle.dart';
import 'package:bilipure/models/danmaku_comment.dart';
import 'package:bilipure/models/live_room.dart';
import 'package:bilipure/models/playback_stream.dart';
import 'package:bilipure/models/video_detail.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'dart:ui' show Rect, Size;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class _FakeNativePlayer implements NativePlayer {
  _FakeNativePlayer({this.events});

  final List<List<String>> commands = [];
  final List<String>? events;

  @override
  final List<Future<void> Function()> release = [];

  @override
  Future<void> command(
    List<String> args, {
    bool waitForInitialization = true,
  }) async {
    commands.add(List<String>.of(args));
    events?.add('command:${args.join(' ')}');
  }

  @override
  Future<String> getProperty(
    String property, {
    bool waitForInitialization = true,
  }) async {
    if (property == 'container-fps') return '30';
    return '';
  }

  @override
  Future<void> setProperty(
    String property,
    String value, {
    bool waitForInitialization = true,
  }) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePlayer implements Player {
  _FakePlayer(this._native);

  final _FakeNativePlayer _native;
  int volumeCalls = 0;
  int pauseCalls = 0;
  int playCalls = 0;
  int stopCalls = 0;
  int disposeCalls = 0;

  @override
  PlatformPlayer? get platform => _native;

  @override
  Future<void> setVolume(double volume) async {
    volumeCalls++;
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
  }

  @override
  Future<void> play() async {
    playCalls++;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubPlaybackService implements BiliPlaybackService {
  _StubPlaybackService(this.client);

  @override
  final BiliDioClient client;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RejectAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString('', 500);
  }

  @override
  void close({bool force = false}) {}
}

class _FakeShaderService extends ShaderService {
  int applyCalls = 0;
  UpscaleProfile? lastProfile;
  ShaderTier? lastTier;
  bool? lastRtxVsr;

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
    applyCalls++;
    lastProfile = profile;
    lastTier = tier;
    lastRtxVsr = rtxVsr;
    final plan = ShaderService.plan(
      profile: profile,
      tid: tid,
      tier: tier,
      rtxVsr: rtxVsr,
      isBangumi: isBangumi,
      liveParentAreaId: liveParentAreaId,
      sourceWidth: sourceWidth,
      sourceHeight: sourceHeight,
      viewportWidth: viewportWidth,
      viewportHeight: viewportHeight,
      sourceFps: sourceFps,
      forceUpscale: forceUpscale,
      isLive: isLive,
      danmakuVisible: danmakuVisible,
      tierExplicit: tierExplicit,
    );
    return ShaderApplication(files: const [], plan: plan);
  }

  @override
  Future<void> applyDecoding(
    Player player, {
    required VideoOutputDriver outputDriver,
    required bool hardwareDecoding,
    bool upscaling = false,
    bool preferZeroCopy = false,
  }) async {}
}

class _TestVideoController implements VideoController {
  _TestVideoController(this.player);

  @override
  final Player player;

  @override
  final ValueNotifier<int?> id = ValueNotifier<int?>(null);

  @override
  final ValueNotifier<Rect?> rect = ValueNotifier<Rect?>(null);

  @override
  final ValueNotifier<int?> renderedTextureId = ValueNotifier<int?>(null);

  @override
  Future<void> setSize({int? width, int? height}) async {
    if (width != null && height != null) {
      rect.value = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _detail = VideoDetail(
  aid: 1,
  bvid: 'BV1PIP000001',
  title: 'PiP Test',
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
  videos: [
    DashVideoStream(
      id: 80,
      baseUrl: 'https://cdn.example/video.m4s',
      backupUrls: [],
      bandwidth: 1000,
      codecs: 'avc1',
      width: 1920,
      height: 1080,
      frameRate: '30',
    ),
  ],
  audios: [],
);

const _maskMeta = BiliDanmakuMaskMeta(
  cid: 2,
  plat: 0,
  fps: 30,
  time: 10,
  maskUrl: 'https://example.invalid/mask.webmask',
);

const _room = LiveRoom(
  roomId: 1001,
  uid: 42,
  title: 'Live PiP',
  coverUrl: '',
  ownerName: 'UP',
  ownerFace: '',
  areaName: '测试',
  parentAreaName: '测试',
  areaId: 1,
  parentAreaId: 1,
  online: 100,
  live: true,
);

void main() {
  tearDown(() async {
    PlayerEngine.onDisposeForTesting = null;
    PlayerEngine.shaderIdleReleaseDelayOverrideForTesting = null;
    PlayerEngine.defaultIdleReleaseDelayOverrideForTesting = null;
    await PlayerEngine.release();
  });

  test(
    'PlayerSession PiP clears shaders/mask/danmaku and restores them',
    () async {
      final client = BiliDioClient(
        cookies: CookieService(CookieJar()),
        adapter: _RejectAdapter(),
      );
      addTearDown(client.close);
      final shaders = _FakeShaderService();
      final session = PlayerSession(
        service: _StubPlaybackService(client),
        shaders: shaders,
      );
      final native = _FakeNativePlayer();
      final player = _FakePlayer(native);
      PlayerEngine.setPlayerForTesting(player);
      PlayerEngine.setOwnerForTesting(session, hasLoadedStream: true);
      session.seedPlaybackForCoverTest(
        player: player,
        detail: _detail,
        info: _stream,
        cid: 2,
        at: const Duration(seconds: 42),
        isPlaying: true,
      );
      session
        ..shaderProfile = UpscaleProfile.anime4k
        ..shaderTier = ShaderTier.fast
        ..dmMaskMeta = _maskMeta;
      session.danmakuMask.setMetadata(_maskMeta);
      session.setDanmakuSmartMask(true, notifyCallback: false);
      expect(session.danmakuMask.enabled, isTrue);

      var pauseCalls = 0;
      var clearCalls = 0;
      final controller = DanmakuController<DanmakuComment>(
        addDanmaku: (_) {},
        updateOption: (_) {},
        pause: () => pauseCalls++,
        resume: () {},
        clear: () => clearCalls++,
        removeWhere: (_) {},
        syncHighLikeCounts: (_) {},
        getOption: () => const DanmakuOption(fontSize: 25, area: 1),
        isRunning: () => true,
        findDanmaku: (_) => const [],
        findSingleDanmaku: (_) => null,
        getViewWidth: () => 640,
        getViewHeight: () => 360,
        tickListenable: ValueNotifier<int>(0),
        scrollDanmaku: [],
        staticDanmaku: [],
        specialDanmaku: [],
      );
      session.attachDanmakuController(controller);

      await session.enterPipMode();
      expect(session.pipActive, isTrue);
      expect(session.danmakuMask.enabled, isFalse);
      expect(session.danmakuMask.currentFrame.value, isNull);
      expect(PlayerEngine.shaderChainActive, isFalse);
      expect(pauseCalls, 1);
      expect(clearCalls, 1);
      expect(
        native.commands,
        containsAll([
          ['change-list', 'glsl-shaders', 'clr', ''],
          ['set', 'vf', ''],
        ]),
      );
      // The persisted/session shader profile is remembered, not reset.
      expect(session.shaderProfile, UpscaleProfile.anime4k);
      expect(shaders.applyCalls, 0);

      await session.setAudioOnly(true);
      expect(session.audioOnly, isTrue);
      expect(native.commands.last, ['set', 'vid', 'no']);
      await session.setAudioOnly(false);
      expect(session.audioOnly, isFalse);
      expect(native.commands.last, ['set', 'vid', 'auto']);

      await session.exitPipMode();
      expect(session.pipActive, isFalse);
      expect(session.danmakuMask.enabled, isTrue);
      expect(shaders.applyCalls, 1);
      expect(shaders.lastProfile, UpscaleProfile.anime4k);
      expect(shaders.lastTier, ShaderTier.fast);
      expect(session.shaderProfile, UpscaleProfile.anime4k);

      await session.closeAndRelease();
      expect(session.isClosed, isTrue);
      expect(player.stopCalls, greaterThan(0));
      expect(player.disposeCalls, 1);
      expect(PlayerEngine.hasPlayer, isFalse);
      expect(PlayerEngine.hasOwner, isFalse);
    },
  );

  test(
    'PlayerSession enterPipMode does not touch the persisted shader callback',
    () async {
      final client = BiliDioClient(
        cookies: CookieService(CookieJar()),
        adapter: _RejectAdapter(),
      );
      addTearDown(client.close);
      final shaders = _FakeShaderService();
      final session = PlayerSession(
        service: _StubPlaybackService(client),
        shaders: shaders,
      );
      final player = _FakePlayer(_FakeNativePlayer());
      PlayerEngine.setPlayerForTesting(player);
      PlayerEngine.setOwnerForTesting(session, hasLoadedStream: true);
      session.seedPlaybackForCoverTest(
        player: player,
        detail: _detail,
        info: _stream,
        cid: 2,
        at: const Duration(seconds: 5),
        isPlaying: false,
      );
      session
        ..shaderProfile = UpscaleProfile.videoFsr
        ..onShaderProfileChanged = (_) =>
            fail('preference callback must not fire');
      await session.enterPipMode();
      expect(session.shaderProfile, UpscaleProfile.videoFsr);
      await session.exitPipMode();
      expect(session.shaderProfile, UpscaleProfile.videoFsr);
      expect(shaders.lastProfile, UpscaleProfile.videoFsr);
      session.dispose();
    },
  );

  test(
    'LiveSession PiP clears shaders, toggles audio-only and releases on close',
    () async {
      final client = BiliDioClient(
        cookies: CookieService(CookieJar()),
        adapter: _RejectAdapter(),
      );
      addTearDown(client.close);
      final shaders = _FakeShaderService();
      final session = LiveSession(
        service: BiliLiveService(client),
        shaders: shaders,
      );
      final native = _FakeNativePlayer();
      final player = _FakePlayer(native);
      const info = LivePlayInfo(
        roomId: 1001,
        liveStatus: 1,
        areaId: 1,
        parentAreaId: 1,
        sources: [],
      );
      session
        ..shaderProfile = UpscaleProfile.anime4k
        ..shaderTier = ShaderTier.fast
        ..seedPlaybackForPipTest(player: player, room: _room, info: info);

      await session.enterPipMode();
      expect(session.pipActive, isTrue);
      expect(
        native.commands,
        containsAll([
          ['change-list', 'glsl-shaders', 'clr', ''],
          ['set', 'vf', ''],
        ]),
      );
      expect(session.shaderProfile, UpscaleProfile.anime4k);

      await session.setAudioOnly(true);
      expect(session.audioOnly, isTrue);
      expect(native.commands.last, ['set', 'vid', 'no']);
      await session.setAudioOnly(false);
      expect(native.commands.last, ['set', 'vid', 'auto']);

      await session.exitPipMode();
      expect(session.pipActive, isFalse);
      expect(shaders.applyCalls, 1);
      expect(shaders.lastProfile, UpscaleProfile.anime4k);

      await session.closeAndRelease();
      expect(session.isClosed, isTrue);
      expect(player.stopCalls, greaterThan(0));
      expect(player.disposeCalls, 1);
    },
  );

  test('PlayerSession closeAndRelease clears the engine without leaving an idle buffer', () async {
    final client = BiliDioClient(
      cookies: CookieService(CookieJar()),
      adapter: _RejectAdapter(),
    );
    addTearDown(client.close);
    final shaders = _FakeShaderService();
    final session = PlayerSession(
      service: _StubPlaybackService(client),
      shaders: shaders,
    );
    final native = _FakeNativePlayer();
    final player = _FakePlayer(native);
    PlayerEngine.setPlayerForTesting(player);
    PlayerEngine.setOwnerForTesting(session, hasLoadedStream: true);
    session.seedPlaybackForCoverTest(
      player: player,
      detail: _detail,
      info: _stream,
      cid: 2,
      at: const Duration(seconds: 10),
      isPlaying: true,
    );
    await session.closeAndRelease();
    expect(session.isClosed, isTrue);
    expect(PlayerEngine.hasPlayer, isFalse);
    expect(PlayerEngine.hasPendingIdleRelease, isFalse);
    expect(
      native.commands,
      containsAll([
        ['change-list', 'glsl-shaders', 'clr', ''],
        ['set', 'vf', ''],
      ]),
    );
  });

  test(
    'PlayerSession audio capsule rebuilds PiP output before reselecting vid',
    () async {
      final client = BiliDioClient(
        cookies: CookieService(CookieJar()),
        adapter: _RejectAdapter(),
      );
      addTearDown(client.close);
      final events = <String>[];
      final native = _FakeNativePlayer(events: events);
      final player = _FakePlayer(native);
      final session = PlayerSession(
        service: _StubPlaybackService(client),
        shaders: _FakeShaderService(),
      );
      final created = <_TestVideoController>[];
      final output = PlayerVideoOutput(
        player,
        controllerFactory: (p, configuration) {
          events.add('attach:${configuration.width}x${configuration.height}');
          final controller = _TestVideoController(p);
          created.add(controller);
          return controller;
        },
        captureCallbacks: (p, controller, before) async {
          Future<void> detach() async {
            events.add('detach');
          }

          p.platform?.release.add(detach);
          return [detach];
        },
      );
      output.attach(width: 304, height: 170);
      PlayerEngine.setPlayerForTesting(player);
      PlayerEngine.setOwnerForTesting(session, hasLoadedStream: true);
      PlayerEngine.setVideoOutputForTesting(output);
      session.seedPlaybackForCoverTest(
        player: player,
        detail: _detail,
        info: _stream,
        cid: 2,
        at: const Duration(seconds: 10),
        isPlaying: true,
      );

      await session.enterPipMode();
      await session.setPipTextureSize(const Size(304, 171), 1.0);
      expect(session.videoController, isNotNull);
      expect(created, hasLength(2));
      final pipAttach = events.indexOf('attach:304x170');
      final pipNo = events.indexOf('command:set vid no');
      final pipAuto = events.indexOf('command:set vid auto');
      expect(pipAttach, greaterThanOrEqualTo(0));
      expect(pipNo, greaterThan(pipAttach));
      expect(pipAuto, greaterThan(pipNo));

      await session.setAudioOnly(true);
      expect(session.videoController, isNull);
      events.clear();

      await session.setAudioOnly(false);
      final attachIndex = events.indexOf('attach:304x170');
      final noIndex = events.indexOf('command:set vid no');
      final autoIndex = events.indexOf('command:set vid auto');
      expect(attachIndex, greaterThanOrEqualTo(0));
      expect(noIndex, greaterThan(attachIndex));
      expect(autoIndex, greaterThan(noIndex));
      expect(session.videoController, isNotNull);
      expect(created, hasLength(3));

      await session.closeAndRelease();
    },
  );

  test(
    'LiveSession audio capsule rebuilds PiP output before reselecting vid',
    () async {
      final client = BiliDioClient(
        cookies: CookieService(CookieJar()),
        adapter: _RejectAdapter(),
      );
      addTearDown(client.close);
      final events = <String>[];
      final native = _FakeNativePlayer(events: events);
      final player = _FakePlayer(native);
      final session = LiveSession(
        service: BiliLiveService(client),
        shaders: _FakeShaderService(),
      );
      const info = LivePlayInfo(
        roomId: 1001,
        liveStatus: 1,
        areaId: 1,
        parentAreaId: 1,
        sources: [],
      );
      final created = <_TestVideoController>[];
      final output = PlayerVideoOutput(
        player,
        controllerFactory: (p, configuration) {
          events.add('attach:${configuration.width}x${configuration.height}');
          final controller = _TestVideoController(p);
          created.add(controller);
          return controller;
        },
        captureCallbacks: (p, controller, before) async {
          Future<void> detach() async {
            events.add('detach');
          }

          p.platform?.release.add(detach);
          return [detach];
        },
      );
      output.attach(width: 304, height: 170);
      session.seedPlaybackForPipTest(
        player: player,
        room: _room,
        info: info,
        videoOutput: output,
      );

      await session.enterPipMode();
      await session.setPipTextureSize(const Size(304, 171), 1.0);
      expect(session.videoController, isNotNull);
      // Live keeps its existing render context while entering PiP so the live
      // FLV decoder does not have to wait for the next keyframe.
      expect(created, hasLength(1));
      expect(events.where((event) => event.startsWith('attach:')), hasLength(1));

      await session.setAudioOnly(true);
      expect(session.videoController, isNull);
      expect(created, hasLength(1));
      events.clear();

      await session.setAudioOnly(false);
      final attachIndex = events.indexOf('attach:304x170');
      final hwdecIndex = events.indexOf('command:set hwdec auto-copy');
      final noIndex = events.indexOf('command:set vid no');
      final autoIndex = events.indexOf('command:set vid auto');
      expect(attachIndex, greaterThanOrEqualTo(0));
      expect(hwdecIndex, greaterThan(attachIndex));
      expect(noIndex, greaterThan(hwdecIndex));
      expect(autoIndex, greaterThan(noIndex));
      expect(session.videoController, isNotNull);
      expect(created, hasLength(2));

      session.dispose();
    },
  );
}
