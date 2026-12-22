import 'dart:async';

import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/models/playback_stream.dart';
import 'package:bilipure/models/video_detail.dart';
import 'package:bilipure/providers/preview_playback_provider.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class _FakePlayerStream implements PlayerStream {
  final StreamController<String> _errorController =
      StreamController<String>.broadcast();

  @override
  Stream<String> get error => _errorController.stream;

  Future<void> close() => _errorController.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeNativePlayer implements NativePlayer {
  final List<List<String>> commands = [];

  @override
  Future<void> command(
    List<String> args, {
    bool waitForInitialization = true,
  }) async {
    commands.add(args);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePlayer implements Player {
  _FakePlayer(
    this.id, {
    this.disposeGate,
    this.fakePlatform,
    this.throwOnOpen = false,
  });

  final int id;
  final Completer<void>? disposeGate;
  final PlatformPlayer? fakePlatform;
  final bool throwOnOpen;
  final _FakePlayerStream _stream = _FakePlayerStream();
  bool disposed = false;
  bool played = false;
  double? volume;

  @override
  PlatformPlayer? get platform => fakePlatform;

  @override
  PlayerStream get stream => _stream;

  @override
  Future<void> setVolume(double volume) async {
    this.volume = volume;
    await Future<void>.delayed(Duration.zero);
  }

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    await Future<void>.delayed(Duration.zero);
    if (throwOnOpen) {
      throw StateError('open failed');
    }
  }

  @override
  Future<void> setPlaylistMode(PlaylistMode playlistMode) async {
    await Future<void>.delayed(Duration.zero);
  }

  @override
  Future<void> play() async {
    played = true;
    await Future<void>.delayed(Duration.zero);
  }

  @override
  Future<void> dispose() async {
    if (disposeGate != null) {
      await disposeGate!.future;
    }
    disposed = true;
    await _stream.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeVideoController implements VideoController {
  _FakeVideoController(this.player);

  @override
  final Player player;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePlaybackService implements BiliPlaybackService {
  Completer<void>? fetchGate;

  @override
  Future<VideoDetail> fetchVideo(String bvid, {CancelToken? cancelToken}) async {
    if (fetchGate != null) {
      await fetchGate!.future;
    }
    if (cancelToken?.isCancelled ?? false) {
      throw DioException.requestCancelled(
        requestOptions: RequestOptions(path: '/view'),
        reason: 'cancelled',
      );
    }
    return VideoDetail(
      aid: 1,
      bvid: bvid,
      title: 'Video $bvid',
      tid: 1,
      cid: 100,
      duration: const Duration(seconds: 60),
      pic: '',
      ownerName: 'up',
      ownerFace: '',
      description: '',
      viewCount: 0,
      danmakuCount: 0,
      pages: const [],
    );
  }

  @override
  Future<PlaybackStreamInfo> fetchPlayback(
    VideoDetail video, {
    int? cid,
    int qn = 120,
    CancelToken? cancelToken,
  }) async {
    return const PlaybackStreamInfo(
      quality: 80,
      qualities: [QualityOption(qn: 80, label: '1080P')],
      videos: [
        DashVideoStream(
          id: 80,
          baseUrl: 'https://cdn.example/video.m4s',
          backupUrls: [],
          bandwidth: 1000,
          codecs: 'hev1',
          width: 1920,
          height: 1080,
          frameRate: '30',
        ),
      ],
      audios: [],
    );
  }

  @override
  Future<Map<String, String>> streamHeaders(Uri uri) async => const {};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('cancel during init never creates Player or VideoController', () async {
    final created = <_FakePlayer>[];
    final service = _FakePlaybackService()..fetchGate = Completer<void>();
    final controller = PreviewPlaybackController(
      ensureMediaKitReady: () async {},
      createPlayer: () {
        final p = _FakePlayer(created.length + 1);
        created.add(p);
        return p;
      },
      createVideoController: _FakeVideoController.new,
    );
    addTearDown(controller.dispose);

    final opening = controller.open(service, 'BV1A');
    controller.stop('BV1A');
    service.fetchGate!.complete();
    await opening;
    await controller.waitForPendingDisposals();

    expect(created, isEmpty);
    expect(PreviewPlaybackController.activePlayerCount, 0);
    expect(controller.bvid, isNull);
    expect(controller.videoController, isNull);
  });

  test('rapid hover A -> B -> C -> stop disposes all cleanly without touching newer player', () async {
    final created = <_FakePlayer>[];
    final slowDisposeGate = Completer<void>();
    final service = _FakePlaybackService();
    final controller = PreviewPlaybackController(
      ensureMediaKitReady: () async {},
      createPlayer: () {
        final id = created.length + 1;
        final p = _FakePlayer(
          id,
          disposeGate: id == 1 ? slowDisposeGate : null,
        );
        created.add(p);
        return p;
      },
      createVideoController: _FakeVideoController.new,
    );
    addTearDown(controller.dispose);

    await controller.open(service, 'BV1A');
    expect(created.length, 1);
    expect(controller.bvid, 'BV1A');
    expect(controller.ready, isTrue);

    // Stop A (blocked on slowDisposeGate) and immediately start B -> C -> enter(stop C).
    controller.stop('BV1A');
    expect(controller.bvid, isNull);
    final openB = controller.open(service, 'BV1B');
    await Future<void>.delayed(Duration.zero);
    controller.stop('BV1B');
    final openC = controller.open(service, 'BV1C');

    // Unblock A's async dispose while C is starting.
    slowDisposeGate.complete();
    await openB;
    await openC;
    expect(controller.bvid, 'BV1C');
    expect(controller.ready, isTrue);

    controller.stop('BV1C');
    await controller.waitForPendingDisposals();

    expect(created.every((p) => p.disposed), isTrue);
    expect(PreviewPlaybackController.activePlayerCount, 0);
    expect(controller.videoController, isNull);
  });

  test('non-forced stop preserves pinned mini-PiP and force=true disposes it', () async {
    final created = <_FakePlayer>[];
    final service = _FakePlaybackService();
    final controller = PreviewPlaybackController(
      ensureMediaKitReady: () async {},
      createPlayer: () {
        final p = _FakePlayer(created.length + 1);
        created.add(p);
        return p;
      },
      createVideoController: _FakeVideoController.new,
    );
    addTearDown(controller.dispose);

    await controller.open(service, 'BV1PIN', pin: true);
    expect(controller.pinned, isTrue);
    expect(controller.ready, isTrue);

    controller.stop('BV1PIN');
    expect(controller.bvid, 'BV1PIN');
    expect(controller.ready, isTrue);
    expect(PreviewPlaybackController.activePlayerCount, 1);

    controller.stop('BV1PIN', force: true);
    await controller.waitForPendingDisposals();
    expect(controller.bvid, isNull);
    expect(created.single.disposed, isTrue);
    expect(PreviewPlaybackController.activePlayerCount, 0);
  });

  test('applies bounded preview buffer and demuxer network options', () async {
    expect(PreviewPlaybackController.bufferSizeBytes, 16 * 1024 * 1024);
    expect(PreviewPlaybackController.networkOptions, const {
      'cache': 'yes',
      'demuxer-max-bytes': '16777216',
      'demuxer-max-back-bytes': '8388608',
      'demuxer-readahead-secs': '8',
    });

    final native = _FakeNativePlayer();
    final service = _FakePlaybackService();
    final controller = PreviewPlaybackController(
      ensureMediaKitReady: () async {},
      createPlayer: () => _FakePlayer(1, fakePlatform: native),
      createVideoController: _FakeVideoController.new,
    );
    addTearDown(controller.dispose);

    await controller.open(service, 'BV1BUF');
    expect(
      native.commands,
      [
        ['set', 'cache', 'yes'],
        ['set', 'demuxer-max-bytes', '16777216'],
        ['set', 'demuxer-max-back-bytes', '8388608'],
        ['set', 'demuxer-readahead-secs', '8'],
      ],
    );
    controller.stop('BV1BUF', force: true);
    await controller.waitForPendingDisposals();
    expect(PreviewPlaybackController.activePlayerCount, 0);
  });

  test('open failure after player creation disposes player and stopAll clears active preview', () async {
    final created = <_FakePlayer>[];
    final service = _FakePlaybackService();
    final controller = PreviewPlaybackController(
      ensureMediaKitReady: () async {},
      createPlayer: () {
        final p = _FakePlayer(created.length + 1, throwOnOpen: created.isEmpty);
        created.add(p);
        return p;
      },
      createVideoController: _FakeVideoController.new,
    );

    // Failed open must immediately dispose the created Player (no orphan).
    await controller.open(service, 'BV1FAIL');
    await controller.waitForPendingDisposals();
    expect(created.length, 1);
    expect(created.single.disposed, isTrue);
    expect(controller.videoController, isNull);
    expect(PreviewPlaybackController.activePlayerCount, 0);

    // Active preview is torn down by stopAll() when leaving home route.
    await controller.open(service, 'BV1OK');
    expect(controller.ready, isTrue);
    expect(PreviewPlaybackController.activePlayerCount, 1);
    controller.stopAll();
    await controller.waitForPendingDisposals();
    expect(created.last.disposed, isTrue);
    expect(controller.bvid, isNull);
    expect(controller.videoController, isNull);
    expect(PreviewPlaybackController.activePlayerCount, 0);

    // Calling stop/stopAll after dispose must be a safe no-op.
    controller.dispose();
    expect(() => controller.stop('BV1OK'), returnsNormally);
    expect(() => controller.stopAll(), returnsNormally);
  });
}
