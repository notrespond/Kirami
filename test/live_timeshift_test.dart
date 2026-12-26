import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show Rect;

import 'package:bilipure/core/live/bili_live_service.dart';
import 'package:bilipure/core/live/live_cache_monitor.dart';
import 'package:bilipure/core/live/live_session.dart';
import 'package:bilipure/core/live/live_timeshift.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/shader_service.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:bilipure/models/live_room.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/material.dart' show ThemeMode, ValueNotifier;
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class _FakeNativePlayer implements NativePlayer {
  final List<List<String>> commands = [];
  final List<String> getPropertyCalls = [];
  final Map<String, String> properties = {};
  final Map<String, String> readbackFaults = {};
  @override
  final HashMap<String, Future<void> Function(String)> observed = HashMap();
  bool observeSupported = true;

  @override
  final List<Future<void> Function()> release = [];

  @override
  Future<void> command(
    List<String> args, {
    bool waitForInitialization = true,
  }) async {
    commands.add(List<String>.of(args));
    if (args.length >= 3 && args[0] == 'set') {
      properties[args[1]] = args[2];
    }
  }

  @override
  Future<String> getProperty(
    String property, {
    bool waitForInitialization = true,
  }) async {
    getPropertyCalls.add(property);
    return readbackFaults[property] ?? properties[property] ?? '';
  }

  @override
  Future<void> setProperty(
    String property,
    String value, {
    bool waitForInitialization = true,
  }) async {
    properties[property] = value;
  }

  @override
  Future<void> observeProperty(
    String property,
    Future<void> Function(String) listener, {
    bool waitForInitialization = true,
  }) async {
    if (!observeSupported) throw StateError('observe unsupported');
    observed[property] = listener;
  }

  @override
  Future<void> unobserveProperty(
    String property, {
    bool waitForInitialization = true,
  }) async {
    observed.remove(property);
  }

  Future<void> emitObserved(String property, String value) async {
    final listener = observed[property];
    if (listener != null) await listener(value);
  }

  List<List<String>> setCommands() => commands
      .where((command) => command.length >= 3 && command[0] == 'set')
      .toList();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePlayer implements Player {
  _FakePlayer(this._native);

  final _FakeNativePlayer _native;
  final List<String> opens = [];
  final List<Duration> seeks = [];
  final StreamController<bool> _playing = StreamController<bool>.broadcast();
  final StreamController<bool> _completed = StreamController<bool>.broadcast();
  final StreamController<Duration> _position =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> _duration =
      StreamController<Duration>.broadcast();
  final StreamController<double> _volume = StreamController<double>.broadcast();
  final StreamController<bool> _buffering =
      StreamController<bool>.broadcast();
  final StreamController<Duration> _buffer =
      StreamController<Duration>.broadcast();
  final StreamController<VideoParams> _videoParams =
      StreamController<VideoParams>.broadcast();
  final StreamController<PlayerLog> _log =
      StreamController<PlayerLog>.broadcast();
  final StreamController<String> _error = StreamController<String>.broadcast();
  late final PlayerStream _stream = PlayerStream(
    const Stream.empty(),
    _playing.stream,
    _completed.stream,
    _position.stream,
    _duration.stream,
    _volume.stream,
    const Stream.empty(),
    const Stream.empty(),
    _buffering.stream,
    const Stream.empty(),
    _buffer.stream,
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    _videoParams.stream,
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    _log.stream,
    _error.stream,
  );
  int playCalls = 0;
  int pauseCalls = 0;
  int stopCalls = 0;
  int disposeCalls = 0;
  bool disposed = false;

  @override
  PlatformPlayer? get platform => _native;

  @override
  PlayerStream get stream => _stream;

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    opens.add(playable.toString());
    _videoParams.add(const VideoParams(w: 1920, h: 1080, dw: 1920, dh: 1080));
    _playing.add(true);
  }

  @override
  Future<void> play() async {
    playCalls++;
    _playing.add(true);
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
    _playing.add(false);
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> seek(Duration duration) async {
    seeks.add(duration);
  }

  void emitError(String message) => _error.add(message);
  void emitPosition(Duration position) => _position.add(position);

  @override
  Future<void> dispose() async {
    disposeCalls++;
    if (disposed) return;
    disposed = true;
    await _playing.close();
    await _completed.close();
    await _position.close();
    await _duration.close();
    await _volume.close();
    await _buffering.close();
    await _buffer.close();
    await _videoParams.close();
    await _log.close();
    await _error.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubLiveService implements BiliLiveService {
  _StubLiveService(this.client, this._playInfo);

  @override
  final BiliDioClient client;
  final LivePlayInfo Function(int roomId, int qn) _playInfo;
  int playInfoCalls = 0;

  @override
  Future<LivePlayInfo> playInfo(int roomId, {int qn = 10000}) async {
    playInfoCalls++;
    return _playInfo(roomId, qn);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeShaderService extends ShaderService {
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
        tier: tier,
        rtxVsr: false,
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
      ),
    );
  }
}

class _NoopLiveShaderService extends _FakeShaderService {
  @override
  Future<void> applyDecoding(
    Player player, {
    required VideoOutputDriver outputDriver,
    required bool hardwareDecoding,
    bool upscaling = false,
    bool preferZeroCopy = false,
  }) async {}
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

class _SessionExitFlag implements LiveCacheExitFlag {
  @override
  int get address => 0x4100;
  @override
  int value = 0;
  int freeCalls = 0;

  @override
  void free() => freeCalls++;
}

class _SessionWakeupApi implements LiveCacheWakeupApi {
  _SessionWakeupApi(this.flag);

  final _SessionExitFlag flag;
  final List<int> calls = [];

  @override
  void wakeup(int clientHandleAddress) {
    expect(flag.value, 1);
    calls.add(clientHandleAddress);
  }
}

class _SessionConnection implements LiveCacheWorkerConnection {
  final StreamController<LiveDemuxerCacheState> _states =
      StreamController<LiveDemuxerCacheState>.broadcast();
  final StreamController<double> _speeds = StreamController<double>.broadcast();
  final StreamController<void> _shutdowns = StreamController<void>.broadcast();
  final StreamController<Object> _errors = StreamController<Object>.broadcast();
  int closeCalls = 0;
  bool destroyed = false;
  Completer<void>? closeGate;
  final List<String> events;

  _SessionConnection({List<String>? events}) : events = events ?? <String>[];

  @override
  int get clientHandleAddress => 0x4200;

  @override
  Stream<LiveDemuxerCacheState> get states => _states.stream;

  @override
  Stream<double> get speeds => _speeds.stream;

  @override
  Stream<void> get shutdowns => _shutdowns.stream;

  @override
  Stream<Object> get errors => _errors.stream;

  void emitState(LiveDemuxerCacheState state) => _states.add(state);
  void emitSpeed(double speed) => _speeds.add(speed);

  @override
  Future<void> closeWorker() async {
    closeCalls++;
    events.add('monitor_close');
    final gate = closeGate;
    if (gate != null) await gate.future;
    destroyed = true;
  }

  Future<void> disposeControllers() async {
    await _states.close();
    await _speeds.close();
    await _shutdowns.close();
    await _errors.close();
  }
}

class _SessionLauncher implements LiveCacheWorkerLauncher {
  _SessionLauncher({this.connection, this.failure});

  final _SessionConnection? connection;
  final Object? failure;
  int launchCalls = 0;

  @override
  Future<LiveCacheWorkerConnection> launch({
    required String libmpvPath,
    required int parentHandleAddress,
    required int exitFlagAddress,
    required String clientName,
  }) async {
    launchCalls++;
    final error = failure;
    if (error != null) throw error;
    return connection!;
  }
}

class _OrderedFakePlayer extends _FakePlayer {
  _OrderedFakePlayer(super.native, this.events);

  final List<String> events;

  @override
  Future<void> dispose() async {
    events.add('player_dispose');
    await super.dispose();
  }
}

LiveCacheStateMonitor _sessionMonitor({
  required _SessionExitFlag flag,
  required _SessionWakeupApi wakeup,
  required _SessionLauncher launcher,
}) {
  return LiveCacheStateMonitor(
    libmpvPath: 'unused-libmpv',
    parentHandleAddress: 0x4300,
    workerLauncher: launcher,
    wakeupApi: wakeup,
    exitFlagFactory: () => flag,
  );
}

const _room = LiveRoom(
  roomId: 1001,
  uid: 42,
  title: '时移测试直播间',
  coverUrl: 'https://example.invalid/live.jpg',
  ownerName: 'UP',
  ownerFace: '',
  areaName: '测试',
  parentAreaName: '测试',
  areaId: 1,
  parentAreaId: 1,
  online: 100,
  live: true,
);

const _sourceA = LiveStreamSource(
  url: 'https://live.example.com/a.flv',
  protocol: 'http_stream',
  format: 'flv',
  codec: 'avc',
  qn: 10000,
  quality: '原画',
  lineIndex: 0,
  hostPrefix: 'a',
  headers: {},
);

const _sourceB = LiveStreamSource(
  url: 'https://live.example.com/b.flv',
  protocol: 'http_stream',
  format: 'flv',
  codec: 'avc',
  qn: 10000,
  quality: '原画',
  lineIndex: 1,
  hostPrefix: 'b',
  headers: {},
);

const _sourceQn400 = LiveStreamSource(
  url: 'https://live.example.com/qn400.flv',
  protocol: 'http_stream',
  format: 'flv',
  codec: 'avc',
  qn: 400,
  quality: '蓝光',
  lineIndex: 0,
  hostPrefix: 'a',
  headers: {},
);

LivePlayInfo _infoWith(List<LiveStreamSource> sources, {int selectedQn = 10000}) {
  return LivePlayInfo(
    roomId: 1001,
    liveStatus: 1,
    areaId: 1,
    parentAreaId: 1,
    sources: sources,
    selectedQn: selectedQn,
  );
}

String _cacheState({
  required double start,
  required double end,
  bool eof = false,
  bool idle = false,
  List<LiveSeekableRange>? ranges,
}) {
  final effectiveRanges =
      ranges ??
      [LiveSeekableRange(start: start, end: end)];
  return jsonEncode({
    'cache-end': end + 1,
    'cache-duration': end - start + 1,
    'eof': eof,
    'idle': idle,
    'seekable-ranges': [
      for (final range in effectiveRanges)
        {'start': range.start, 'end': range.end},
    ],
  });
}

({LiveSession session, _FakePlayer player, _FakeNativePlayer native, BiliDioClient client})
_createSeededSession({
  LiveTimeshiftCacheTier tier = LiveTimeshiftCacheTier.mb128,
  bool autoCompleteFrames = false,
  LivePlayInfo? info,
  List<LiveStreamSource> sources = const [],
  LiveStreamSource? activeSource,
  _StubLiveService? service,
  LiveMonotonicNow? timeshiftNow,
}) {
  final client = service?.client ?? BiliDioClient(cookies: CookieService(CookieJar()));
  final native = _FakeNativePlayer();
  final player = _FakePlayer(native);
  final session = LiveSession(
    service: service ?? _StubLiveService(client, (_, _) => info ?? _infoWith(const [_sourceA], selectedQn: 10000)),
    shaders: _FakeShaderService(),
    timeshiftMonotonicNow: timeshiftNow ?? () => Duration.zero,
    liveTimeshiftCacheTier: tier,
  )..shaderProfile = UpscaleProfile.off;
  session.seedPlaybackForPipTest(
    player: player,
    room: _room,
    info: info ?? _infoWith(const [_sourceA], selectedQn: 10000),
    sources: sources,
    activeSource: activeSource,
    timeshiftTier: tier,
    autoCompleteFrames: autoCompleteFrames,
  );
  return (session: session, player: player, native: native, client: client);
}

DanmakuController<String> _recordingDanmakuController({
  required void Function() onAdd,
  required void Function() onPause,
  required void Function() onResume,
  required void Function() onClear,
}) {
  return DanmakuController<String>(
    addDanmaku: (_) => onAdd(),
    updateOption: (_) {},
    pause: onPause,
    resume: onResume,
    clear: onClear,
    removeWhere: (_) {},
    syncHighLikeCounts: (_) {},
    getOption: () => const DanmakuOption(fontSize: 25, area: 1),
    isRunning: () => true,
    findDanmaku: (_) => const [],
    findSingleDanmaku: (_) => null,
    getViewWidth: () => 800,
    getViewHeight: () => 450,
    tickListenable: ValueNotifier<int>(0),
    scrollDanmaku: [],
    staticDanmaku: [],
    specialDanmaku: [],
  );
}

void main() {
  group('live timeshift config and policy', () {
    test('tiers expose the required MB labels and default 128 MB', () {
      expect(LiveTimeshiftCacheTier.values.map((tier) => tier.megabytes), [
        0,
        64,
        128,
        256,
        512,
      ]);
      expect(LiveTimeshiftCacheTier.values.map((tier) => tier.label), [
        '关闭',
        '64 MB',
        '128 MB',
        '256 MB',
        '512 MB',
      ]);
      expect(LiveTimeshiftCacheTier.defaultTier, LiveTimeshiftCacheTier.mb128);
      expect(LiveTimeshiftCacheTier.mb64.bytes, 64 * 1024 * 1024);
      expect(LiveTimeshiftCacheTier.mb512.bytes, 512 * 1024 * 1024);
      expect(const AppSettings().liveTimeshiftCacheTier, LiveTimeshiftCacheTier.mb128);
    });

    test('settings JSON round-trips every tier and falls back safely', () {
      for (final tier in LiveTimeshiftCacheTier.values) {
        final settings = AppSettings(liveTimeshiftCacheTier: tier);
        final json = settings.toJson();
        expect(json[LiveTimeshiftCacheTier.settingsKey], tier.megabytes);
        final restored = AppSettings.fromJson(json);
        expect(restored.liveTimeshiftCacheTier, tier);
      }
      expect(
        AppSettings.fromJson({'themeMode': 'dark'}).liveTimeshiftCacheTier,
        LiveTimeshiftCacheTier.mb128,
      );
      for (final invalid in <Object?>[
        null,
        -1,
        96,
        1024,
        '512',
        64.5,
        true,
      ]) {
        final settings = AppSettings.fromJson({
          LiveTimeshiftCacheTier.settingsKey: invalid,
          'themeMode': 'light',
        });
        expect(
          settings.liveTimeshiftCacheTier,
          LiveTimeshiftCacheTier.mb128,
          reason: 'invalid=$invalid',
        );
        expect(settings.themeMode, ThemeMode.light);
      }
    });

    test('policy maps each tier to a single bounded mpv option set', () {
      for (final tier in LiveTimeshiftCacheTier.values) {
        final policy = LiveTimeshiftPolicy.forTier(tier);
        if (tier == LiveTimeshiftCacheTier.off) {
          expect(policy.enabled, isFalse);
          expect(policy.mpvOptions['cache'], 'no');
          expect(policy.mpvOptions['cache-on-disk'], 'no');
          expect(policy.mpvOptions['force-seekable'], 'no');
          expect(policy.mpvOptions['demuxer-max-back-bytes'], '0');
          expect(policy.mpvOptions['demuxer-max-bytes'], '${LiveTimeshiftPolicy.forwardBufferBytes}');
          expect(policy.mpvOptions['demuxer-readahead-secs'], '${LiveTimeshiftPolicy.lowLatencyReadaheadSeconds}');
        } else {
          expect(policy.enabled, isTrue);
          expect(policy.mpvOptions['cache'], 'yes');
          expect(policy.mpvOptions['cache-on-disk'], 'no');
          expect(policy.mpvOptions['force-seekable'], 'yes');
          expect(policy.mpvOptions['demuxer-max-back-bytes'], '${tier.bytes}');
          expect(policy.mpvOptions['demuxer-max-bytes'], '${LiveTimeshiftPolicy.forwardBufferBytes}');
          expect(
            policy.mpvOptions['demuxer-readahead-secs'],
            '${tier.estimatedSeconds + LiveTimeshiftPolicy.readaheadHeadroomSeconds}',
          );
        }
      }
      final lowMemory = LiveTimeshiftPolicy.forTier(
        LiveTimeshiftCacheTier.mb512,
        lowMemory: true,
      );
      expect(lowMemory.enabled, isFalse);
      expect(lowMemory.mpvOptions['cache'], 'no');
      expect(lowMemory.mpvOptions['demuxer-max-back-bytes'], '0');
      expect(lowMemory.mpvOptions['force-seekable'], 'no');
    });

    test('progress bar visibility follows tier and cached window', () {
      LiveTimeshiftSnapshot snap({
        required LiveTimeshiftCacheTier tier,
        required LiveTimeshiftState state,
        required double end,
      }) {
        return LiveTimeshiftSnapshot(
          tier: tier,
          state: state,
          seekableStart: 100,
          seekableEnd: end,
          positionSeconds: end,
        );
      }

      expect(
        snap(
          tier: LiveTimeshiftCacheTier.off,
          state: const LiveTimeshiftAtEdge(),
          end: 200,
        ).showProgressBar,
        isFalse,
      );
      expect(
        snap(
          tier: LiveTimeshiftCacheTier.mb128,
          state: const LiveTimeshiftAtEdge(),
          end: 101.5,
        ).showProgressBar,
        isFalse,
      );
      expect(
        snap(
          tier: LiveTimeshiftCacheTier.mb128,
          state: const LiveTimeshiftAtEdge(),
          end: 102,
        ).showProgressBar,
        isTrue,
      );
      expect(
        snap(
          tier: LiveTimeshiftCacheTier.mb128,
          state: const LiveTimeshiftBehind(10),
          end: 102,
        ).showProgressBar,
        isTrue,
      );
      expect(
        snap(
          tier: LiveTimeshiftCacheTier.mb128,
          state: const LiveTimeshiftSeeking(5),
          end: 102,
        ).showProgressBar,
        isTrue,
      );
      expect(
        snap(
          tier: LiveTimeshiftCacheTier.mb128,
          state: const LiveTimeshiftUnavailable('unsupported'),
          end: 200,
        ).showProgressBar,
        isFalse,
      );
      expect(
        snap(
          tier: LiveTimeshiftCacheTier.mb128,
          state: const LiveTimeshiftDisabled(),
          end: 200,
        ).showProgressBar,
        isFalse,
      );
    });
  });

  group('PTS-relative math and parsing', () {
    test('non-zero PTS window converts progress, behind and seek targets', () {
      const window = LiveTimeshiftWindow(
        seekableStart: 14500,
        seekableEnd: 14620,
        positionSeconds: 14560,
      );
      expect(window.cachedWindowSeconds, 120);
      expect(window.behindLiveSeconds, 60);
      expect(window.progress, closeTo(0.5, 0.0001));
      expect(window.targetForBehind(0), 14620);
      expect(window.targetForBehind(72), 14548);
      expect(window.targetForProgress(0.25), 14530);
      expect(window.behindForProgress(0.25), 90);
      expect(window.behindForTarget(14548), 72);
      expect(
        const LiveTimeshiftWindow(
          seekableStart: 14500,
          seekableEnd: 14620,
          positionSeconds: 14000,
        ).progress,
        0,
      );
      expect(
        const LiveTimeshiftWindow(
          seekableStart: 14500,
          seekableEnd: 14620,
          positionSeconds: 14000,
        ).clampedPosition,
        14500,
      );
    });

    test('negative offsets use tabular-friendly -MM:SS formatting', () {
      expect(formatLiveTimeshiftOffset(0), '-00:00');
      expect(formatLiveTimeshiftOffset(34), '-00:34');
      expect(formatLiveTimeshiftOffset(72), '-01:12');
      expect(formatLiveTimeshiftOffset(34.6), '-00:35');
      expect(formatLiveTimeshiftOffset(3661), '-1:01:01');
      expect(formatLiveTimeshiftOffset(double.nan), '-00:00');
    });

    test('demuxer cache state parses JSON ranges and degrades on malformed input', () {
      final parsed = LiveDemuxerCacheState.tryParse(
        _cacheState(start: 14500, end: 14620, eof: true),
      );
      expect(parsed, isNotNull);
      expect(parsed!.seekableRanges, hasLength(1));
      expect(parsed.seekableRanges.single.start, 14500);
      expect(parsed.seekableRanges.single.end, 14620);
      expect(parsed.eof, isTrue);
      expect(parsed.cacheEnd, 14621);
      expect(LiveDemuxerCacheState.tryParse('{broken'), isNull);
      expect(LiveDemuxerCacheState.tryParse(''), isNull);
      expect(LiveDemuxerCacheState.tryParse('[]'), isNull);
      final filtered = LiveDemuxerCacheState.tryParse(
        jsonEncode({
          'seekable-ranges': [
            {'start': 10, 'end': 9},
            {'start': 3.063667, 'end': 15.030334},
            {'start': 'bad', 'end': 20},
          ],
        }),
      );
      expect(filtered, isNotNull);
      expect(filtered!.seekableRanges, hasLength(1));
      expect(filtered.seekableRanges.single.start, closeTo(3.063667, 1e-6));
      expect(filtered.selectRange(10)!.end, closeTo(15.030334, 1e-6));
    });
  });

  group('LiveSession timeshift lifecycle', () {
    test('runtime tier changes apply mpv options and disabling releases back cache', () async {
      final seeded = _createSeededSession(tier: LiveTimeshiftCacheTier.mb128);
      addTearDown(seeded.session.dispose);
      addTearDown(seeded.client.close);
      final session = seeded.session;
      final native = seeded.native;
      final player = seeded.player;

      await session.setTimeshiftCacheTier(LiveTimeshiftCacheTier.mb256);
      expect(native.properties['cache'], 'yes');
      expect(native.properties['force-seekable'], 'yes');
      expect(
        native.properties['demuxer-max-back-bytes'],
        '${LiveTimeshiftCacheTier.mb256.bytes}',
      );
      expect(
        native.properties['demuxer-readahead-secs'],
        '${LiveTimeshiftCacheTier.mb256.estimatedSeconds + LiveTimeshiftPolicy.readaheadHeadroomSeconds}',
      );

      session.applyDemuxerCacheStateForTest(_cacheState(start: 14500, end: 14620));
      session.applyPositionForTest(const Duration(milliseconds: 14560000));
      expect(session.timeshift.isTimeshifted, isTrue);
      expect(session.timeshift.behindLiveSeconds, closeTo(60, 0.001));

      await session.setTimeshiftCacheTier(LiveTimeshiftCacheTier.off);
      expect(player.seeks, isNotEmpty);
      expect(player.seeks.last.inMilliseconds, closeTo(14620000, 2));
      expect(native.properties['cache'], 'no');
      expect(native.properties['force-seekable'], 'no');
      expect(native.properties['demuxer-max-back-bytes'], '0');
      expect(session.timeshift.state, isA<LiveTimeshiftDisabled>());
      expect(session.timeshift.showProgressBar, isFalse);
      expect(player.stopCalls, 0);

      await session.setTimeshiftCacheTier(LiveTimeshiftCacheTier.mb64);
      expect(native.properties['cache'], 'yes');
      expect(native.properties['force-seekable'], 'yes');
      expect(
        native.properties['demuxer-max-back-bytes'],
        '${LiveTimeshiftCacheTier.mb64.bytes}',
      );
      expect(session.timeshift.state, isA<LiveTimeshiftUnavailable>());
      expect(session.timeshift.showProgressBar, isFalse);
    });

    test('hot-update readback mismatch falls back to releasing back cache', () async {
      final seeded = _createSeededSession(tier: LiveTimeshiftCacheTier.mb128);
      addTearDown(seeded.session.dispose);
      addTearDown(seeded.client.close);
      final session = seeded.session;
      final native = seeded.native;
      native.readbackFaults['demuxer-max-back-bytes'] = '123456';
      session.applyDemuxerCacheStateForTest(_cacheState(start: 0, end: 100));
      session.applyPositionForTest(const Duration(seconds: 100));

      await session.setTimeshiftCacheTier(LiveTimeshiftCacheTier.mb256);
      expect(native.properties['demuxer-max-back-bytes'], '0');
      expect(native.properties['force-seekable'], 'no');
      expect(session.timeshift.state, isA<LiveTimeshiftUnavailable>());
      expect(
        (session.timeshift.state as LiveTimeshiftUnavailable).reason,
        contains('热更新'),
      );
      expect(session.timeshift.showProgressBar, isFalse);
    });

    test('PiP and audio capsule force low-memory policy then restore tier', () async {
      final seeded = _createSeededSession(tier: LiveTimeshiftCacheTier.mb256);
      addTearDown(seeded.session.dispose);
      addTearDown(seeded.client.close);
      final session = seeded.session;
      final native = seeded.native;
      final player = seeded.player;
      session.applyDemuxerCacheStateForTest(_cacheState(start: 0, end: 160));
      session.applyPositionForTest(const Duration(seconds: 100));
      expect(session.timeshift.isTimeshifted, isTrue);

      await session.enterPipMode();
      expect(session.pipActive, isTrue);
      expect(player.seeks, isNotEmpty);
      expect(native.properties['cache'], 'no');
      expect(native.properties['force-seekable'], 'no');
      expect(native.properties['demuxer-max-back-bytes'], '0');
      expect(session.timeshift.state, isA<LiveTimeshiftDisabled>());
      expect(session.timeshift.showProgressBar, isFalse);

      await session.setTimeshiftCacheTier(LiveTimeshiftCacheTier.mb512);
      expect(native.properties['demuxer-max-back-bytes'], '0');
      expect(native.properties['cache'], 'no');

      await session.exitPipMode();
      expect(session.pipActive, isFalse);
      expect(native.properties['cache'], 'yes');
      expect(native.properties['force-seekable'], 'yes');
      expect(
        native.properties['demuxer-max-back-bytes'],
        '${LiveTimeshiftCacheTier.mb512.bytes}',
      );
      expect(session.timeshift.state, isA<LiveTimeshiftUnavailable>());
      expect(session.timeshift.showProgressBar, isFalse);
    });

    test('switching line resets old cache and reapplies tier before next stream', () async {
      final service = _StubLiveService(
        BiliDioClient(cookies: CookieService(CookieJar())),
        (_, _) => _infoWith(const [_sourceA, _sourceB]),
      );
      final seeded = _createSeededSession(
        tier: LiveTimeshiftCacheTier.mb256,
        autoCompleteFrames: true,
        info: _infoWith(const [_sourceA, _sourceB]),
        sources: const [_sourceA, _sourceB],
        activeSource: _sourceA,
        service: service,
      );
      addTearDown(seeded.session.dispose);
      addTearDown(service.client.close);
      final session = seeded.session;
      final native = seeded.native;
      session.applyDemuxerCacheStateForTest(_cacheState(start: 0, end: 120));
      session.applyPositionForTest(const Duration(seconds: 60));
      expect(session.timeshift.isTimeshifted, isTrue);

      final before = native.commands.length;
      await session.switchSource(_sourceB);
      expect(session.activeSource, same(_sourceB));
      expect(session.timeshift.state, isA<LiveTimeshiftUnavailable>());
      expect(session.timeshift.showProgressBar, isFalse);

      final switchSets = native.commands
          .skip(before)
          .where((command) => command.length >= 3 && command[0] == 'set')
          .toList();
      final values = switchSets
          .where((command) => command[1] == 'demuxer-max-back-bytes')
          .map((command) => command[2])
          .toList();
      expect(values.first, '0');
      expect(values.last, '${LiveTimeshiftCacheTier.mb256.bytes}');
      expect(native.properties['demuxer-max-back-bytes'], '${LiveTimeshiftCacheTier.mb256.bytes}');
      expect(native.properties['force-seekable'], 'yes');

      // A fresh stream aligns once to the real live edge when behind threshold
      // without flashing a timeshifted/Seeking badge at normal live startup.
      session.applyDemuxerCacheStateForTest(_cacheState(start: 0, end: 120));
      session.applyPositionForTest(const Duration(seconds: 60));
      await Future<void>.value();
      expect(session.timeshift.state, isA<LiveTimeshiftAtEdge>());
      expect(session.timeshift.progress, 1.0);
      expect(seeded.player.seeks.last.inSeconds, 120);
      session.applyPositionForTest(const Duration(seconds: 120));
      expect(session.timeshift.state, isA<LiveTimeshiftAtEdge>());
    });

    test('switching quality resets old cache and reapplies tier', () async {
      final service = _StubLiveService(
        BiliDioClient(cookies: CookieService(CookieJar())),
        (_, qn) => _infoWith(
          qn == 400 ? const [_sourceQn400] : const [_sourceA],
          selectedQn: qn,
        ),
      );
      final seeded = _createSeededSession(
        tier: LiveTimeshiftCacheTier.mb128,
        autoCompleteFrames: true,
        info: _infoWith(const [_sourceA]),
        sources: const [_sourceA],
        activeSource: _sourceA,
        service: service,
      );
      addTearDown(seeded.session.dispose);
      addTearDown(service.client.close);
      final session = seeded.session;
      final native = seeded.native;
      session.applyDemuxerCacheStateForTest(_cacheState(start: 0, end: 120));
      session.applyPositionForTest(const Duration(seconds: 100));
      expect(session.timeshift.isTimeshifted, isTrue);

      final before = native.commands.length;
      await session.setQuality(400);
      expect(session.activeSource?.qn, 400);
      expect(session.timeshift.state, isA<LiveTimeshiftUnavailable>());
      final switchSets = native.commands
          .skip(before)
          .where((command) => command.length >= 3 && command[0] == 'set')
          .toList();
      final backValues = switchSets
          .where((command) => command[1] == 'demuxer-max-back-bytes')
          .map((command) => command[2])
          .toList();
      expect(backValues.first, '0');
      expect(backValues.last, '${LiveTimeshiftCacheTier.mb128.bytes}');
    });

    test('closeAndRelease resets cache options and disposes player', () async {
      final seeded = _createSeededSession(tier: LiveTimeshiftCacheTier.mb512);
      addTearDown(seeded.client.close);
      final session = seeded.session;
      final native = seeded.native;
      final player = seeded.player;
      session.applyDemuxerCacheStateForTest(_cacheState(start: 0, end: 120));
      session.applyPositionForTest(const Duration(seconds: 100));

      await session.closeAndRelease();
      expect(session.isClosed, isTrue);
      expect(native.properties['cache'], 'no');
      expect(native.properties['force-seekable'], 'no');
      expect(native.properties['demuxer-max-back-bytes'], '0');
      expect(player.stopCalls, greaterThan(0));
      expect(player.disposeCalls, 1);
    });

    test('liveEdge and timeshifted transitions gate realtime danmaku', () async {
      final seeded = _createSeededSession(tier: LiveTimeshiftCacheTier.mb128);
      addTearDown(seeded.session.dispose);
      addTearDown(seeded.client.close);
      final session = seeded.session;
      final player = seeded.player;
      var adds = 0;
      var pauses = 0;
      var resumes = 0;
      var clears = 0;
      final controller = _recordingDanmakuController(
        onAdd: () => adds++,
        onPause: () => pauses++,
        onResume: () => resumes++,
        onClear: () => clears++,
      );
      session.attachDanmakuController(controller);
      expect(resumes, 1);

      session.applyDemuxerCacheStateForTest(_cacheState(start: 14500, end: 14620));
      session.applyPositionForTest(const Duration(milliseconds: 14618000));
      expect(session.timeshift.state, isA<LiveTimeshiftAtEdge>());
      session.ingestDanmakuForTest(
        const LiveDanmakuMessage(text: '实时弹幕', userName: '观众', color: 0xFFFFFF),
      );
      expect(adds, 1);

      session.applyPositionForTest(const Duration(milliseconds: 14560000));
      expect(session.timeshift.state, isA<LiveTimeshiftBehind>());
      expect((session.timeshift.state as LiveTimeshiftBehind).behindSeconds, closeTo(60, 0.001));
      expect(pauses, 1);
      expect(clears, 1);
      final beforeSpoiler = adds;
      final chatBefore = session.chatMessages.length;
      session.ingestDanmakuForTest(
        const LiveDanmakuMessage(text: '未来弹幕', userName: '观众', color: 0xFFFFFF),
      );
      expect(adds, beforeSpoiler);
      expect(session.chatMessages.length, chatBefore + 1);

      final seekFuture = session.returnToLiveEdge();
      await Future<void>.value();
      await seekFuture;
      expect(player.seeks, isNotEmpty);
      expect(session.timeshift.state, isA<LiveTimeshiftAtEdge>());
      expect(session.timeshift.progress, 1.0);
      session.applyPositionForTest(const Duration(milliseconds: 14620000));
      expect(session.timeshift.state, isA<LiveTimeshiftAtEdge>());
      expect(resumes, 2);
      session.ingestDanmakuForTest(
        const LiveDanmakuMessage(text: '回到边缘', userName: '观众', color: 0xFFFFFF),
      );
      expect(adds, beforeSpoiler + 1);

      // Arrow-key style relative seek stays clamped inside the cached range.
      final seekBack = session.seekBySeconds(-5);
      await seekBack;
      expect(player.seeks.last.inMilliseconds, closeTo(14615000, 2));
      session.applyPositionForTest(const Duration(milliseconds: 14615000));
      expect(session.timeshift.isTimeshifted, isTrue);
    });

    test('paused stream disconnect reconnects to latest live source on resume', () async {
      final service = _StubLiveService(
        BiliDioClient(cookies: CookieService(CookieJar())),
        (_, _) => _infoWith(const [_sourceA]),
      );
      final seeded = _createSeededSession(
        tier: LiveTimeshiftCacheTier.mb128,
        autoCompleteFrames: true,
        info: _infoWith(const [_sourceA]),
        sources: const [_sourceA],
        activeSource: _sourceA,
        service: service,
      );
      addTearDown(seeded.session.dispose);
      addTearDown(service.client.close);
      final session = seeded.session;
      final player = seeded.player;
      await session.togglePlay();
      expect(session.playing, isTrue);
      expect(player.pauseCalls, 1);

      session.playing = false;
      session.applyDemuxerCacheStateForTest(
        _cacheState(start: 0, end: 90, eof: true),
      );
      final opensBefore = player.opens.length;
      await session.togglePlay();
      expect(service.playInfoCalls, 1);
      expect(player.opens.length, greaterThan(opensBefore));
      expect(session.reconnecting, isFalse);
      expect(session.reconnectFailed, isFalse);
      expect(session.recoveryNotice, '已恢复直播');
    });

    test('HLS segment-end steps never drop liveEdge or rewind progress', () async {
      final seeded = _createSeededSession(tier: LiveTimeshiftCacheTier.mb128);
      addTearDown(seeded.session.dispose);
      addTearDown(seeded.client.close);
      final session = seeded.session;
      var end = 12.0;
      var position = 5.0;
      session.applyDemuxerCacheStateForTest(_cacheState(start: 0, end: end));
      session.applyPositionForTest(
        Duration(milliseconds: (position * 1000).round()),
      );
      expect(session.timeshift.state, isA<LiveTimeshiftAtEdge>());
      for (var second = 1; second <= 60; second++) {
        if (second % 5 == 0) end += 5;
        position += 1;
        session.applyDemuxerCacheStateForTest(
          _cacheState(start: 0, end: end),
        );
        session.applyPositionForTest(
          Duration(milliseconds: (position * 1000).round()),
        );
        expect(
          session.timeshift.state,
          isA<LiveTimeshiftAtEdge>(),
          reason: 'second=$second end=$end pos=$position',
        );
        expect(session.timeshift.progress, 1.0);
        expect(session.timeshift.badgeLabel, 'LIVE');
        expect(session.timeshift.behindLiveSeconds, 0.0);
      }
    });

    test('non-user stall enters timeshifted only beyond the hysteresis window', () async {
      final seeded = _createSeededSession(tier: LiveTimeshiftCacheTier.mb128);
      addTearDown(seeded.session.dispose);
      addTearDown(seeded.client.close);
      final session = seeded.session;
      session.applyDemuxerCacheStateForTest(
        _cacheState(start: 0, end: 202),
      );
      session.applyPositionForTest(const Duration(seconds: 192));
      // 10s behind is within normal HLS forward-buffer jitter: stay pinned.
      expect(session.timeshift.state, isA<LiveTimeshiftAtEdge>());
      expect(session.timeshift.progress, 1.0);
      // A real non-user stall far beyond the hysteresis window enters behind.
      session.applyDemuxerCacheStateForTest(
        _cacheState(start: 0, end: 208),
      );
      session.applyPositionForTest(const Duration(seconds: 192));
      expect(session.timeshift.state, isA<LiveTimeshiftBehind>());
      expect(session.timeshift.behindLiveSeconds, closeTo(16, 0.001));
      expect(session.timeshift.progress, closeTo(1 - 16 / 208, 0.001));
      expect(session.timeshift.badgeLabel, '-00:16 · 回到直播');
    });

    test('user pause and backward drag enter timeshifted and return restores liveEdge', () async {
      final seeded = _createSeededSession(tier: LiveTimeshiftCacheTier.mb128);
      addTearDown(seeded.session.dispose);
      addTearDown(seeded.client.close);
      final session = seeded.session;
      final player = seeded.player;
      session.applyDemuxerCacheStateForTest(
        _cacheState(start: 0, end: 120),
      );
      session.applyPositionForTest(const Duration(seconds: 118));
      expect(session.timeshift.state, isA<LiveTimeshiftAtEdge>());
      expect(session.timeshift.progress, 1.0);

      // Pausing briefly near edge must not trigger timeshifted by segment noise.
      await session.togglePlay();
      expect(player.pauseCalls, 1);
      expect(session.timeshift.state, isA<LiveTimeshiftAtEdge>());
      // While paused the live edge advances; real lag enters timeshifted.
      session.applyDemuxerCacheStateForTest(
        _cacheState(start: 0, end: 148),
      );
      session.applyPositionForTest(const Duration(seconds: 118));
      expect(session.timeshift.state, isA<LiveTimeshiftBehind>());
      expect(session.timeshift.behindLiveSeconds, closeTo(30, 0.001));
      expect(session.timeshift.progress, closeTo(1 - 30 / 148, 0.001));
      expect(session.timeshift.badgeLabel, '-00:30 · 回到直播');

      // Return to live while paused immediately pins liveEdge/100% and resumes.
      final returnFuture = session.returnToLiveEdge();
      expect(session.timeshift.state, isA<LiveTimeshiftAtEdge>());
      expect(session.timeshift.progress, 1.0);
      expect(session.timeshift.badgeLabel, 'LIVE');
      await returnFuture;
      expect(player.seeks.last.inSeconds, 148);
      expect(player.playCalls, greaterThanOrEqualTo(1));
      session.applyPositionForTest(const Duration(seconds: 148));
      expect(session.timeshift.state, isA<LiveTimeshiftAtEdge>());
      expect(session.timeshift.progress, 1.0);

      // A backward drag enters Seeking with the exact target offset.
      await session.seekToBehindSeconds(30);
      expect(session.timeshift.state, isA<LiveTimeshiftSeeking>());
      expect(
        (session.timeshift.state as LiveTimeshiftSeeking).targetBehindSeconds,
        closeTo(30, 0.001),
      );
      expect(session.timeshift.progress, closeTo(1 - 30 / 148, 0.001));
      expect(session.timeshift.badgeLabel, '-00:30 · 回到直播');
      expect(player.seeks.last.inSeconds, 118);
      session.applyPositionForTest(const Duration(seconds: 118));
      expect(session.timeshift.state, isA<LiveTimeshiftBehind>());
      expect(session.timeshift.behindLiveSeconds, closeTo(30, 0.001));
      expect(session.timeshift.progress, closeTo(1 - 30 / 148, 0.001));

      // Dragging into the right-edge snap zone returns to live immediately.
      final snapFuture = session.seekToTimelineFraction(0.99);
      expect(session.timeshift.state, isA<LiveTimeshiftAtEdge>());
      expect(session.timeshift.progress, 1.0);
      await snapFuture;
      expect(player.seeks.last.inSeconds, 148);
    });

    test(
      'timeshifted HLS segment staircase keeps behind steady and progress monotonic',
      () async {
        var now = Duration.zero;
        final seeded = _createSeededSession(
          tier: LiveTimeshiftCacheTier.mb256,
          timeshiftNow: () => now,
        );
        addTearDown(seeded.session.dispose);
        addTearDown(seeded.client.close);
        final session = seeded.session;
        session.applyDemuxerCacheStateForTest(
          _cacheState(start: 0, end: 120),
        );
        session.applyPositionForTest(const Duration(seconds: 120));
        await session.seekToBehindSeconds(13);
        session.applyPositionForTest(const Duration(seconds: 107));
        expect(session.timeshift.state, isA<LiveTimeshiftBehind>());
        expect(session.timeshift.behindLiveSeconds, closeTo(13, 0.001));

        var end = 120.0;
        var position = 107.0;
        var minBehind = session.timeshift.behindLiveSeconds;
        var maxBehind = minBehind;
        var previousProgress = session.timeshift.progress;
        final badges = <String>{};
        for (var second = 1; second <= 20; second++) {
          now += const Duration(seconds: 1);
          if (second % 5 == 0) end += 5;
          position += 1;
          session.applyDemuxerCacheStateForTest(
            _cacheState(start: 0, end: end),
          );
          session.applyPositionForTest(
            Duration(milliseconds: (position * 1000).round()),
          );
          expect(session.timeshift.state, isA<LiveTimeshiftBehind>());
          final behind = session.timeshift.behindLiveSeconds;
          final progress = session.timeshift.progress;
          minBehind = math.min(minBehind, behind);
          maxBehind = math.max(maxBehind, behind);
          expect(
            behind,
            closeTo(13, 1.0),
            reason: 'second=$second behind=$behind',
          );
          expect(
            progress,
            greaterThanOrEqualTo(previousProgress - 1e-9),
            reason: 'second=$second progress=$progress previous=$previousProgress',
          );
          expect(
            session.timeshift.estimatedLiveEdge,
            closeTo(120.0 + second, 0.01),
          );
          expect(session.timeshift.seekableEnd, end);
          badges.add(session.timeshift.badgeLabel);
          previousProgress = progress;
        }
        expect(maxBehind - minBehind, lessThanOrEqualTo(1.0));
        expect(badges, {'-00:13 · 回到直播'});
      },
    );

    test(
      'full-capacity eviction slides display start smoothly and seek clamps to raw bounds',
      () async {
        var now = Duration.zero;
        final seeded = _createSeededSession(
          tier: LiveTimeshiftCacheTier.mb256,
          timeshiftNow: () => now,
        );
        addTearDown(seeded.session.dispose);
        addTearDown(seeded.client.close);
        final session = seeded.session;
        session.applyDemuxerCacheStateForTest(
          _cacheState(start: 0, end: 120),
        );
        session.applyPositionForTest(const Duration(seconds: 120));
        await session.seekToBehindSeconds(30);
        session.applyPositionForTest(const Duration(seconds: 90));
        expect(session.timeshift.behindLiveSeconds, closeTo(30, 0.001));

        var rawStart = 0.0;
        var rawEnd = 120.0;
        var position = 90.0;
        var minBehind = 30.0;
        var maxBehind = 30.0;
        var previousProgress = session.timeshift.progress;
        var previousDisplayStart = session.timeshift.displayStart;
        for (var second = 1; second <= 30; second++) {
          now += const Duration(seconds: 1);
          if (second % 5 == 0) {
            rawStart += 5;
            rawEnd += 5;
          }
          position += 1;
          session.applyDemuxerCacheStateForTest(
            _cacheState(start: rawStart, end: rawEnd),
          );
          session.applyPositionForTest(
            Duration(milliseconds: (position * 1000).round()),
          );
          final snapshot = session.timeshift;
          expect(snapshot.state, isA<LiveTimeshiftBehind>());
          expect(snapshot.behindLiveSeconds, closeTo(30, 1.0));
          expect(
            snapshot.progress,
            greaterThanOrEqualTo(previousProgress - 1e-9),
            reason: 'second=$second progress=${snapshot.progress}',
          );
          expect(
            snapshot.displayStart,
            greaterThanOrEqualTo(previousDisplayStart - 1e-9),
            reason: 'second=$second displayStart=${snapshot.displayStart}',
          );
          expect(
            snapshot.displayStart,
            lessThanOrEqualTo(snapshot.positionSeconds + 1e-6),
          );
          expect(snapshot.seekableStart, closeTo(rawStart, 0.001));
          expect(snapshot.seekableEnd, closeTo(rawEnd, 0.001));
          expect(snapshot.estimatedLiveEdge, greaterThanOrEqualTo(rawEnd - 0.01));
          minBehind = math.min(minBehind, snapshot.behindLiveSeconds);
          maxBehind = math.max(maxBehind, snapshot.behindLiveSeconds);
          previousProgress = snapshot.progress;
          previousDisplayStart = snapshot.displayStart;
        }
        expect(maxBehind - minBehind, lessThanOrEqualTo(1.0));
        expect(previousDisplayStart, greaterThan(20));
        expect(previousDisplayStart, lessThanOrEqualTo(rawStart));

        // The extrapolated edge is ahead of raw end, but return-to-edge must
        // still clamp the libmpv seek target to the physical raw end.
        now += const Duration(seconds: 3);
        session.applyPositionForTest(
          Duration(milliseconds: (position * 1000).round()),
        );
        expect(session.timeshift.estimatedLiveEdge, closeTo(rawEnd + 3, 0.01));
        await session.seekToBehindSeconds(1);
        expect(seeded.player.seeks.last.inSeconds, rawEnd.round());
        expect(seeded.player.seeks.last.inSeconds, lessThanOrEqualTo(rawEnd));
      },
    );

    test('multi-range cache selection is deterministic and display window does not flicker', () {
      var now = Duration.zero;
      const main = LiveSeekableRange(start: 0, end: 100);
      const transient = LiveSeekableRange(start: 101.5, end: 102);
      const stateA = LiveDemuxerCacheState(
        seekableRanges: [main, transient],
      );
      const stateB = LiveDemuxerCacheState(
        seekableRanges: [transient, main],
      );
      for (final position in [10.0, 50.0, 99.0, 101.0]) {
        expect(stateA.selectRange(position)?.start, 0);
        expect(stateA.selectRange(position)?.end, 100);
        expect(stateB.selectRange(position)?.start, 0);
        expect(stateB.selectRange(position)?.end, 100);
      }

      final timeline = LiveTimeshiftTimeline(now: () => now);
      var frame = timeline.observe(cache: stateA, positionSeconds: 50)!;
      expect(frame.rawWindow.seekableStart, 0);
      expect(frame.rawWindow.seekableEnd, 100);
      expect(frame.estimatedLiveEdge, 100);
      expect(frame.displayStart, 0);

      now += const Duration(seconds: 1);
      frame = timeline.observe(cache: stateB, positionSeconds: 51)!;
      expect(frame.rawWindow.seekableStart, 0);
      expect(frame.rawWindow.seekableEnd, 100);
      expect(frame.estimatedLiveEdge, closeTo(101, 0.001));
      expect(frame.displayStart, 0);

      // A temporary split into two ranges must not move the displayed window.
      now += const Duration(seconds: 1);
      frame = timeline.observe(
        cache: const LiveDemuxerCacheState(
          seekableRanges: [
            LiveSeekableRange(start: 0, end: 60),
            LiveSeekableRange(start: 61, end: 100),
          ],
        ),
        positionSeconds: 70,
      )!;
      expect(frame.rawWindow.seekableStart, 61);
      expect(frame.rawWindow.seekableEnd, 100);
      expect(frame.estimatedLiveEdge, closeTo(102, 0.001));
      expect(frame.displayStart, 0);

      now += const Duration(seconds: 1);
      frame = timeline.observe(cache: stateA, positionSeconds: 71)!;
      expect(frame.rawWindow.seekableStart, 0);
      expect(frame.rawWindow.seekableEnd, 100);
      expect(frame.estimatedLiveEdge, closeTo(103, 0.001));
      expect(frame.displayStart, 0);
    });

    test('stalled upstream and eof stop extrapolation and converge safely', () {
      var now = Duration.zero;
      final timeline = LiveTimeshiftTimeline(now: () => now);
      const cache = LiveDemuxerCacheState(
        seekableRanges: [LiveSeekableRange(start: 0, end: 100)],
      );
      var frame = timeline.observe(cache: cache, positionSeconds: 87)!;
      expect(frame.estimatedLiveEdge, 100);

      now = const Duration(seconds: 5);
      frame = timeline.observe(cache: cache, positionSeconds: 92)!;
      expect(frame.estimatedLiveEdge, closeTo(105, 0.001));
      expect(frame.displayWindow.behindLiveSeconds, closeTo(13, 0.001));

      // Beyond the segment tolerance without new raw data: stop extrapolating.
      now = const Duration(seconds: 9);
      frame = timeline.observe(cache: cache, positionSeconds: 96)!;
      expect(frame.estimatedLiveEdge, 100);
      now = const Duration(seconds: 30);
      frame = timeline.observe(cache: cache, positionSeconds: 96)!;
      expect(frame.estimatedLiveEdge, 100);

      // Explicit eof/idle also converges to the physical raw end.
      now = const Duration(seconds: 31);
      frame = timeline.observe(
        cache: const LiveDemuxerCacheState(
          seekableRanges: [LiveSeekableRange(start: 0, end: 100)],
          eof: true,
        ),
        positionSeconds: 97,
      )!;
      expect(frame.estimatedLiveEdge, 100);

      // New data after the stall calibrates forward again.
      now = const Duration(seconds: 32);
      frame = timeline.observe(
        cache: const LiveDemuxerCacheState(
          seekableRanges: [LiveSeekableRange(start: 0, end: 110)],
        ),
        positionSeconds: 98,
      )!;
      expect(frame.estimatedLiveEdge, 110);
    });

    test('pending seek ignores stale positions and accepts backward overshoot', () async {
      var now = Duration.zero;
      final seeded = _createSeededSession(
        tier: LiveTimeshiftCacheTier.mb256,
        timeshiftNow: () => now,
      );
      addTearDown(seeded.session.dispose);
      addTearDown(seeded.client.close);
      final session = seeded.session;
      session.applyDemuxerCacheStateForTest(
        _cacheState(start: 0, end: 120),
      );
      session.applyPositionForTest(const Duration(seconds: 118));
      await session.seekToBehindSeconds(30);
      expect(session.timeshift.state, isA<LiveTimeshiftSeeking>());
      final targetBehind =
          (session.timeshift.state as LiveTimeshiftSeeking).targetBehindSeconds;
      expect(targetBehind, closeTo(30, 0.001));
      final seekingProgress = session.timeshift.progress;
      expect(seekingProgress, closeTo(1 - 30 / 120, 0.001));

      // Stale pre-seek positions must not clear the pending target or pull the
      // progress bar back to the old position.
      session.applyPositionForTest(const Duration(seconds: 118));
      session.applyPositionForTest(const Duration(seconds: 112));
      expect(session.timeshift.state, isA<LiveTimeshiftSeeking>());
      expect(
        (session.timeshift.state as LiveTimeshiftSeeking).targetBehindSeconds,
        closeTo(30, 0.001),
      );
      expect(session.timeshift.progress, closeTo(seekingProgress, 0.001));
      expect(session.timeshift.positionSeconds, closeTo(118, 0.001));

      // Target lands: state transitions to Behind at the same target offset.
      session.applyPositionForTest(const Duration(seconds: 90));
      expect(session.timeshift.state, isA<LiveTimeshiftBehind>());
      expect(session.timeshift.behindLiveSeconds, closeTo(30, 0.001));
      expect(session.timeshift.progress, closeTo(seekingProgress, 0.001));
      expect(session.timeshift.positionSeconds, closeTo(90, 0.001));

      // Overshooting further backward still completes the pending seek.
      await session.seekToBehindSeconds(40);
      expect(session.timeshift.state, isA<LiveTimeshiftSeeking>());
      session.applyPositionForTest(const Duration(seconds: 79));
      expect(session.timeshift.state, isA<LiveTimeshiftBehind>());
      expect(session.timeshift.positionSeconds, closeTo(79, 0.001));

      // Extrapolated edge advances ahead of raw end, but seek clamping stays
      // inside the physical raw range.
      now += const Duration(seconds: 5);
      session.applyPositionForTest(const Duration(seconds: 79));
      expect(session.timeshift.estimatedLiveEdge, closeTo(125, 0.001));
      await session.seekToBehindSeconds(1);
      expect(seeded.player.seeks.last.inSeconds, 120);
    });

    test('degenerate windows clamp without NaN and keep drag targets valid', () {
      const evicted = LiveTimeshiftWindow(
        seekableStart: 100,
        seekableEnd: 220,
        positionSeconds: 50,
      );
      expect(evicted.progress, 0.0);
      expect(evicted.behindLiveSeconds, 120);
      expect(evicted.targetForProgress(double.nan), 100);
      expect(evicted.targetForProgress(double.infinity), 100);
      expect(evicted.targetForProgress(2.0), 220);
      expect(evicted.targetForBehind(double.nan), 220);
      expect(evicted.targetForBehind(999), 100);
      expect(evicted.behindForProgress(double.nan), 120);
      const broken = LiveTimeshiftWindow(
        seekableStart: 10,
        seekableEnd: 10,
        positionSeconds: 5,
      );
      expect(broken.progress, 1.0);
      expect(broken.behindLiveSeconds, 0);
      expect(broken.targetForBehind(3), 10);
      expect(broken.behindForProgress(0.5), 0);
    });
  });

  group('LiveSession cache monitor integration', () {
    test(
      'monitor failure degrades timeshift without main-thread sync FFI fallback',
      () async {
        final client = BiliDioClient(
          cookies: CookieService(CookieJar()),
        );
        final service = _StubLiveService(
          client,
          (_, _) => _infoWith(const [_sourceA]),
        );
        final native = _FakeNativePlayer();
        final player = _OrderedFakePlayer(native, <String>[]);
        final flag = _SessionExitFlag();
        final connection = _SessionConnection();
        final wakeup = _SessionWakeupApi(flag);
        final launcher = _SessionLauncher(
          connection: connection,
          failure: const LiveCacheStateMonitorException('symbol missing'),
        );
        final monitor = _sessionMonitor(
          flag: flag,
          wakeup: wakeup,
          launcher: launcher,
        );
        final session = LiveSession(
          service: service,
          shaders: _NoopLiveShaderService(),
          releaseIdleEngine: () async {},
          ensureMediaKitReady: () async {},
          createPlayer: () => player,
          createVideoController: _FakeVideoController.new,
          createCacheStateMonitor: (player, native) => monitor,
        );
        addTearDown(() async {
          session.dispose();
          await pumpEventQueue();
          await connection.disposeControllers();
          client.close();
        });

        expect(await session.ensurePlayerForTest(), isTrue);
        expect(launcher.launchCalls, 1);
        expect(flag.freeCalls, 1);
        expect(wakeup.calls, isEmpty);
        expect(session.timeshift.state, isA<LiveTimeshiftUnavailable>());
        expect(
          (session.timeshift.state as LiveTimeshiftUnavailable).reason,
          '当前直播流不支持时移缓存',
        );
        expect(native.observed.containsKey('demuxer-cache-state'), isFalse);
        expect(
          native.getPropertyCalls.where(
            (name) => name == 'demuxer-cache-state',
          ),
          isEmpty,
        );
      },
    );

    test('monitor snapshots flow into timeshift state without sync reads', () async {
      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      final service = _StubLiveService(
        client,
        (_, _) => _infoWith(const [_sourceA]),
      );
      final native = _FakeNativePlayer();
      final player = _OrderedFakePlayer(native, <String>[]);
      final flag = _SessionExitFlag();
      final connection = _SessionConnection();
      final wakeup = _SessionWakeupApi(flag);
      final launcher = _SessionLauncher(connection: connection);
      final monitor = _sessionMonitor(
        flag: flag,
        wakeup: wakeup,
        launcher: launcher,
      );
      final session = LiveSession(
        service: service,
        shaders: _NoopLiveShaderService(),
        releaseIdleEngine: () async {},
        ensureMediaKitReady: () async {},
        createPlayer: () => player,
        createVideoController: _FakeVideoController.new,
        createCacheStateMonitor: (player, native) => monitor,
      );
      addTearDown(() async {
        session.dispose();
        await pumpEventQueue();
        await connection.disposeControllers();
        client.close();
      });

      expect(await session.ensurePlayerForTest(), isTrue);
      session.playing = true;
      connection.emitState(
        const LiveDemuxerCacheState(
          seekableRanges: [LiveSeekableRange(start: 0, end: 120)],
          cacheEnd: 121,
          cacheDuration: 121,
        ),
      );
      await pumpEventQueue();
      session.applyPositionForTest(const Duration(seconds: 60));
      expect(session.timeshift.state, isA<LiveTimeshiftBehind>());
      expect(session.timeshift.behindLiveSeconds, closeTo(60, 0.001));

      connection.emitState(
        const LiveDemuxerCacheState(
          seekableRanges: [LiveSeekableRange(start: 0, end: 90)],
          cacheEnd: 91,
          cacheDuration: 91,
        ),
      );
      connection.emitSpeed(2 * 1024 * 1024);
      await pumpEventQueue();
      expect(session.timeshift.seekableEnd, 90);
      expect(session.cacheSpeedBytesPerSecond, 2 * 1024 * 1024);
      expect(native.observed.containsKey('demuxer-cache-state'), isFalse);
      expect(
        native.getPropertyCalls.where((name) => name == 'demuxer-cache-state'),
        isEmpty,
      );
    });

    test('closeAndRelease joins monitor before player dispose', () async {
      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      final service = _StubLiveService(
        client,
        (_, _) => _infoWith(const [_sourceA]),
      );
      final native = _FakeNativePlayer();
      final events = <String>[];
      final player = _OrderedFakePlayer(native, events);
      final flag = _SessionExitFlag();
      final connection = _SessionConnection(events: events);
      final wakeup = _SessionWakeupApi(flag);
      final launcher = _SessionLauncher(connection: connection);
      final monitor = _sessionMonitor(
        flag: flag,
        wakeup: wakeup,
        launcher: launcher,
      );
      final session = LiveSession(
        service: service,
        shaders: _NoopLiveShaderService(),
        releaseIdleEngine: () async {},
        ensureMediaKitReady: () async {},
        createPlayer: () => player,
        createVideoController: _FakeVideoController.new,
        createCacheStateMonitor: (player, native) => monitor,
      );
      addTearDown(() async {
        await connection.disposeControllers();
        client.close();
      });

      expect(await session.ensurePlayerForTest(), isTrue);
      final gate = Completer<void>();
      connection.closeGate = gate;
      final closing = session.closeAndRelease();
      await pumpEventQueue();
      expect(events, ['monitor_close']);
      expect(session.isClosed, isFalse);
      gate.complete();
      await closing;
      expect(events, ['monitor_close', 'player_dispose']);
      expect(flag.freeCalls, 1);
      expect(wakeup.calls, [connection.clientHandleAddress]);
      expect(player.disposeCalls, 1);
    });

    test('sync dispose does not block main isolate waiting for monitor close', () async {
      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      final service = _StubLiveService(
        client,
        (_, _) => _infoWith(const [_sourceA]),
      );
      final native = _FakeNativePlayer();
      final events = <String>[];
      final player = _OrderedFakePlayer(native, events);
      final flag = _SessionExitFlag();
      final connection = _SessionConnection(events: events);
      final wakeup = _SessionWakeupApi(flag);
      final launcher = _SessionLauncher(connection: connection);
      final monitor = _sessionMonitor(
        flag: flag,
        wakeup: wakeup,
        launcher: launcher,
      );
      final session = LiveSession(
        service: service,
        shaders: _NoopLiveShaderService(),
        releaseIdleEngine: () async {},
        ensureMediaKitReady: () async {},
        createPlayer: () => player,
        createVideoController: _FakeVideoController.new,
        createCacheStateMonitor: (player, native) => monitor,
      );
      addTearDown(() async {
        await connection.disposeControllers();
        client.close();
      });

      expect(await session.ensurePlayerForTest(), isTrue);
      final gate = Completer<void>();
      connection.closeGate = gate;
      session.dispose();
      await pumpEventQueue();
      expect(session.isClosed, isTrue);
      expect(events, ['monitor_close']);
      expect(player.disposeCalls, 0);

      gate.complete();
      await pumpEventQueue();
      expect(events, ['monitor_close', 'player_dispose']);
      expect(flag.freeCalls, 1);
      expect(player.disposeCalls, 1);
    });
  });

  group('eviction safety margin, pending timeout and non-fatal seek errors', () {
    test('bof-cached=false keeps bounded eviction margin inside seekableStart', () async {
      final seeded = _createSeededSession(tier: LiveTimeshiftCacheTier.mb128);
      addTearDown(seeded.session.dispose);
      addTearDown(seeded.client.close);
      final session = seeded.session;

      final evicting = jsonEncode({
        'cache-end': 377,
        'cache-duration': 233,
        'eof': false,
        'idle': false,
        'bof-cached': false,
        'seekable-ranges': [
          {'start': 144.0, 'end': 376.0},
        ],
      });
      final parsed = LiveDemuxerCacheState.tryParse(evicting)!;
      expect(parsed.bofCached, isFalse);

      session.applyDemuxerCacheStateForTest(evicting);
      session.applyPositionForTest(const Duration(seconds: 330));

      // Dragging to 0.0 during ring-buffer eviction must keep the 4s safety
      // margin instead of seeking straight into the advancing GOP cliff.
      await session.seekToTimelineFraction(0.0);
      expect(
        seeded.player.seeks.last.inMilliseconds,
        closeTo(148000, 5),
      );

      // Tiny windows scale margin to 15% rather than collapsing the range.
      const tinyWindow = LiveTimeshiftWindow(
        seekableStart: 50,
        seekableEnd: 60,
        positionSeconds: 58,
      );
      expect(tinyWindow.safeSeekStart(bofCached: false), closeTo(51.5, 0.001));
      expect(tinyWindow.safeSeekStart(bofCached: true), 50.0);
      expect(
        tinyWindow.safeTargetForProgress(0.0, bofCached: false),
        closeTo(51.5, 0.001),
      );
    });

    test('non-fatal linear seek error clears pending seek without reconnecting', () async {
      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      final service = _StubLiveService(
        client,
        (_, _) => _infoWith(const [_sourceA]),
      );
      final native = _FakeNativePlayer();
      final player = _OrderedFakePlayer(native, <String>[]);
      final flag = _SessionExitFlag();
      final connection = _SessionConnection();
      final wakeup = _SessionWakeupApi(flag);
      final launcher = _SessionLauncher(connection: connection);
      final monitor = _sessionMonitor(
        flag: flag,
        wakeup: wakeup,
        launcher: launcher,
      );
      final session = LiveSession(
        service: service,
        shaders: _NoopLiveShaderService(),
        releaseIdleEngine: () async {},
        ensureMediaKitReady: () async {},
        createPlayer: () => player,
        createVideoController: _FakeVideoController.new,
        createCacheStateMonitor: (player, native) => monitor,
      );
      addTearDown(() async {
        session.dispose();
        await pumpEventQueue();
        await connection.disposeControllers();
        client.close();
      });

      expect(await session.ensurePlayerForTest(), isTrue);
      session.ready = true;
      session.playing = true;
      connection.emitState(
        const LiveDemuxerCacheState(
          seekableRanges: [LiveSeekableRange(start: 144, end: 376)],
          cacheEnd: 377,
          cacheDuration: 233,
          bofCached: false,
        ),
      );
      await pumpEventQueue();
      player.emitPosition(const Duration(seconds: 330));
      await pumpEventQueue();

      await session.seekToBehindSeconds(120);
      expect(session.timeshift.state, isA<LiveTimeshiftSeeking>());

      // Simulate libmpv rejecting a seek into an evicted boundary and jumping
      // forward to the live edge.
      player.emitError('curl: Cannot seek backward in linear streams!');
      await pumpEventQueue();
      expect(session.reconnecting, isFalse);
      expect(session.timeshift.state, isNot(isA<LiveTimeshiftSeeking>()));
      expect(session.timeshift.state, isNot(isA<LiveTimeshiftUnavailable>()));
      expect(service.playInfoCalls, 0);

      // Subsequent position updates must no longer be ignored.
      player.emitPosition(const Duration(seconds: 375));
      await pumpEventQueue();
      expect(session.timeshift.positionSeconds, closeTo(375, 0.01));
    });

    test('pending seek timeout resynchronizes to actual position and live edge', () async {
      var now = Duration.zero;
      final seeded = _createSeededSession(
        tier: LiveTimeshiftCacheTier.mb128,
        timeshiftNow: () => now,
      );
      addTearDown(seeded.session.dispose);
      addTearDown(seeded.client.close);
      final session = seeded.session;
      session.applyDemuxerCacheStateForTest(
        _cacheState(start: 144, end: 376),
      );
      session.applyPositionForTest(const Duration(seconds: 330));

      await session.seekToBehindSeconds(120);
      expect(session.timeshift.state, isA<LiveTimeshiftSeeking>());

      // Before timeout, stale/opposite positions stay ignored.
      now += const Duration(seconds: 1);
      session.applyPositionForTest(const Duration(seconds: 375));
      expect(session.timeshift.state, isA<LiveTimeshiftSeeking>());
      expect(session.timeshift.positionSeconds, closeTo(330, 0.01));

      // Once timeout elapses without arrival, accept the real reported position
      // and disengage if playback landed at the live edge.
      now += kLiveSeekPendingTimeout;
      session.applyPositionForTest(const Duration(seconds: 375));
      expect(session.timeshift.state, isA<LiveTimeshiftAtEdge>());
      expect(session.timeshift.positionSeconds, closeTo(375, 0.01));
    });

    test('paused cache idle=true (full forward buffer) resumes without reconnecting', () async {
      final service = _StubLiveService(
        BiliDioClient(cookies: CookieService(CookieJar())),
        (_, _) => _infoWith(const [_sourceA]),
      );
      final seeded = _createSeededSession(
        tier: LiveTimeshiftCacheTier.mb128,
        autoCompleteFrames: true,
        info: _infoWith(const [_sourceA]),
        sources: const [_sourceA],
        activeSource: _sourceA,
        service: service,
      );
      addTearDown(seeded.session.dispose);
      addTearDown(service.client.close);
      final session = seeded.session;
      final player = seeded.player;

      await session.togglePlay();
      expect(player.pauseCalls, 1);
      session.playing = false;
      session.applyDemuxerCacheStateForTest(
        _cacheState(start: 0, end: 180, eof: false, idle: true),
      );
      final opensBefore = player.opens.length;
      await session.togglePlay();
      expect(service.playInfoCalls, 0);
      expect(player.opens.length, opensBefore);
      expect(player.playCalls, 1);
      expect(session.reconnecting, isFalse);
    });
  });
}
