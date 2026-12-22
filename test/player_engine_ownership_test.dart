import 'dart:async';
import 'dart:ui' show Color;

import 'package:bilipure/core/content/bili_content_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/player_engine.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:bilipure/features/anime/danmaku/anime_danmaku_controller.dart';
import 'package:bilipure/features/anime/engine/anime_http_client.dart';
import 'package:bilipure/features/anime/state/anime_playback_session.dart';
import 'package:bilipure/models/danmaku_comment.dart';
import 'package:bilipure/models/danmaku_shot.dart';
import 'package:bilipure/models/playback_stream.dart';
import 'package:bilipure/models/video_detail.dart';
import 'package:bilipure/models/video_summary.dart';
import 'package:bilipure/providers/content_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

class _StubContentService implements ContentService {
  int relatedCalls = 0;

  @override
  Future<List<VideoSummary>> relatedVideos(String bvid) async {
    relatedCalls++;
    return const [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubPlaybackService implements BiliPlaybackService {
  @override
  final BiliDioClient client = BiliDioClient(
    cookies: CookieService(CookieJar()),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeEnginePlayer implements Player {
  _FakeEnginePlayer({this.disposeGate});

  final Completer<void>? disposeGate;
  int setVolumeCalls = 0;
  int stopCalls = 0;
  int disposeCalls = 0;

  @override
  PlatformPlayer? get platform => null;

  @override
  Future<void> setVolume(double volume) async {
    setVolumeCalls++;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    if (disposeGate != null) {
      await disposeGate!.future;
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingNativePlayer implements NativePlayer {
  final List<List<String>> commands = [];

  @override
  Future<void> command(
    List<String> args, {
    bool waitForInitialization = true,
  }) async {
    commands.add(List<String>.of(args));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingEnginePlayer implements Player {
  final _RecordingNativePlayer native = _RecordingNativePlayer();
  int setVolumeCalls = 0;
  int stopCalls = 0;
  int disposeCalls = 0;

  @override
  PlatformPlayer? get platform => native;

  @override
  Future<void> setVolume(double volume) async {
    setVolumeCalls++;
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

void main() {
  tearDown(() async {
    PlayerEngine.shaderIdleReleaseDelayOverrideForTesting = null;
    PlayerEngine.defaultIdleReleaseDelayOverrideForTesting = null;
    PlayerEngine.onDisposeForTesting = null;
    await PlayerEngine.release();
  });

  group('PlayerEngine ownership and teardown', () {
    test('suspend clears weak owner synchronously and ignores stale owners', () async {
      final firstOwner = Object();
      final secondOwner = Object();

      PlayerEngine.setOwnerForTesting(firstOwner, hasLoadedStream: true);
      expect(PlayerEngine.hasOwner, isTrue);
      expect(PlayerEngine.isOwnedBy(firstOwner), isTrue);
      expect(PlayerEngine.ownerRuntimeType, 'Object');

      await PlayerEngine.suspend(firstOwner);
      expect(PlayerEngine.hasOwner, isFalse);
      expect(PlayerEngine.isOwnedBy(firstOwner), isFalse);
      expect(PlayerEngine.hasExternalMedia, isFalse);

      PlayerEngine.setOwnerForTesting(secondOwner, hasLoadedStream: true);
      await PlayerEngine.suspend(firstOwner);
      expect(PlayerEngine.hasOwner, isTrue);
      expect(PlayerEngine.isOwnedBy(secondOwner), isTrue);
    });

    test('PlayerSession.dispose clears payloads and callbacks', () {
      final session = PlayerSession(
        service: _StubPlaybackService(),
      );
      var callbackCount = 0;
      session
        ..video = const VideoDetail(
          aid: 1,
          bvid: 'BV1HG1FzPEzJ',
          title: 'test',
          tid: 1,
          cid: 2,
          duration: Duration(seconds: 60),
          pic: '',
          ownerName: 'up',
          ownerFace: '',
          description: '',
          viewCount: 0,
          danmakuCount: 0,
          pages: [],
        )
        ..currentPage = const VideoPageEntry(
          cid: 2,
          page: 1,
          part: 'p1',
          duration: Duration(seconds: 60),
        )
        ..videoShot = const DanmakuVideoShot(
          imageUrls: ['https://example.com/a.jpg'],
          imageBytes: [],
          indexes: [0],
          columns: 10,
          rows: 10,
          frameWidth: 160,
          frameHeight: 90,
        )
        ..onQualityChanged = (_) {
          callbackCount++;
        }
        ..onShaderProfileChanged = (_) {
          callbackCount++;
        }
        ..onShaderTierChanged = (_) {
          callbackCount++;
        }
        ..onForceUpscaleChanged = (_) {
          callbackCount++;
        }
        ..onVolumeUserChanged = (_, _, _) {
          callbackCount++;
        }
        ..onDanmakuOptionChanged = (_) {
          callbackCount++;
        }
        ..onDanmakuSendChanged = (_, _) {
          callbackCount++;
        }
        ..onFilterChanged = (_) {
          callbackCount++;
        };

      session.dispose();

      expect(session.video, isNull);
      expect(session.stream, isNull);
      expect(session.currentPage, isNull);
      expect(session.videoShot, isNull);
      expect(session.onQualityChanged, isNull);
      expect(session.onShaderProfileChanged, isNull);
      expect(session.onShaderTierChanged, isNull);
      expect(session.onForceUpscaleChanged, isNull);
      expect(session.onVolumeUserChanged, isNull);
      expect(session.onDanmakuOptionChanged, isNull);
      expect(session.onDanmakuSendChanged, isNull);
      expect(session.onFilterChanged, isNull);
      expect(callbackCount, 0);
    });

    test('AnimePlaybackSession & AnimeDanmakuController dispose release retained fields', () {
      final session = AnimePlaybackSession(httpClient: AnimeHttpClient());
      session
        ..biliStream = const PlaybackStreamInfo(
          quality: 80,
          qualities: [QualityOption(qn: 80, label: '1080P')],
          videos: [],
          audios: [],
        )
        ..onVolumeUserChanged = (_, _, _) {};

      session.dispose();
      expect(session.biliStream, isNull);
      expect(session.onVolumeUserChanged, isNull);

      final danmaku = AnimeDanmakuController();
      danmaku.setComments(
        [
          const DanmakuComment(
            time: Duration(seconds: 1),
            mode: DanmakuCommentMode.scroll,
            fontSize: 25,
            color: Color(0xFFFFFFFF),
            text: 'hello',
            uidHash: '1',
          ),
        ],
        position: Duration.zero,
        label: 'B站',
      );
      expect(danmaku.hasComments, isTrue);

      danmaku.dispose();
      expect(danmaku.hasComments, isFalse);
      expect(danmaku.count, 0);
      expect(danmaku.providerLabel, isNull);
    });

    test('relatedVideosProvider and commentFeedProvider auto-dispose after page exit', () async {
      final stub = _StubContentService();
      var relatedDisposed = false;
      final container = ProviderContainer(
        overrides: [
          contentServiceProvider.overrideWith((ref) async => stub),
          relatedVideosProvider.overrideWith((ref, bvid) async {
            ref.onDispose(() => relatedDisposed = true);
            return stub.relatedVideos(bvid);
          }),
        ],
      );
      addTearDown(container.dispose);

      final sub = container.listen(
        relatedVideosProvider('BV1HG1FzPEzJ'),
        (_, _) {},
      );
      await container.read(relatedVideosProvider('BV1HG1FzPEzJ').future);
      expect(stub.relatedCalls, 1);
      expect(relatedDisposed, isFalse);

      sub.close();
      await Future<void>.delayed(Duration.zero);
      expect(relatedDisposed, isTrue);
    });

    test('PlayerEngine.loadFileCommand preserves start offset and PlayerSession guards against quality-switch 0:00 reset', () {
      expect(
        PlayerEngine.loadFileCommand(
          'https://example.com/v.m4s',
          const Duration(seconds: 125),
        ),
        ['loadfile', 'https://example.com/v.m4s', 'replace', 'start=125.000'],
      );

      final session = PlayerSession(service: _StubPlaybackService());
      session.position = const Duration(seconds: 95);
      session.positionNotifier.value = const Duration(seconds: 95);
      session.armPositionRestoreGuardForTest(const Duration(seconds: 95));

      // Transient 0:00 emitted during stream reopen must be ignored.
      expect(session.acceptPositionSample(Duration.zero), isFalse);
      expect(session.position, const Duration(seconds: 95));
      expect(session.positionNotifier.value, const Duration(seconds: 95));

      // Once mpv seeks near the target, the guard clears and samples resume normally.
      expect(
        session.acceptPositionSample(const Duration(seconds: 96)),
        isTrue,
      );
      expect(session.position, const Duration(seconds: 96));

      // Normal backward seek afterward is accepted immediately.
      expect(
        session.acceptPositionSample(const Duration(seconds: 10)),
        isTrue,
      );
      expect(session.position, const Duration(seconds: 10));
      session.dispose();
    });

    test(
      'stopAndRelease issues mute, stop and clearShader exactly once',
      () async {
        final owner = Object();
        final player = _RecordingEnginePlayer();
        PlayerEngine.setPlayerForTesting(player);
        PlayerEngine.setOwnerForTesting(owner, hasLoadedStream: true);
        PlayerEngine.shaderChainActive = true;

        await PlayerEngine.stopAndRelease(owner);

        expect(player.setVolumeCalls, 1);
        expect(player.stopCalls, 1);
        expect(player.disposeCalls, 1);
        final clearGlsl = player.native.commands
            .where(
              (command) =>
                  command.length == 4 &&
                  command[0] == 'change-list' &&
                  command[1] == 'glsl-shaders' &&
                  command[2] == 'clr',
            )
            .length;
        final clearVf = player.native.commands
            .where(
              (command) =>
                  command.length == 3 &&
                  command[0] == 'set' &&
                  command[1] == 'vf',
            )
            .length;
        expect(clearGlsl, 1);
        expect(clearVf, 1);
        expect(PlayerEngine.hasPlayer, isFalse);
        expect(PlayerEngine.hasOwner, isFalse);
        expect(PlayerEngine.hasPendingIdleRelease, isFalse);
      },
    );

    test('suspend uses short idle delay after shaders and releases player', () async {
      final owner = Object();
      final player = _FakeEnginePlayer();
      PlayerEngine.shaderIdleReleaseDelayOverrideForTesting =
          const Duration(milliseconds: 25);
      PlayerEngine.defaultIdleReleaseDelayOverrideForTesting =
          const Duration(milliseconds: 250);
      PlayerEngine.setPlayerForTesting(player);
      PlayerEngine.setOwnerForTesting(owner, hasLoadedStream: true);
      PlayerEngine.shaderChainActive = true;

      await PlayerEngine.suspend(owner);
      expect(player.setVolumeCalls, 1);
      expect(player.stopCalls, 1);
      expect(PlayerEngine.shaderChainActive, isFalse);
      expect(PlayerEngine.hasPendingIdleRelease, isTrue);
      expect(PlayerEngine.hasPlayer, isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 70));
      expect(PlayerEngine.hasPendingIdleRelease, isFalse);
      expect(PlayerEngine.hasPlayer, isFalse);
      expect(player.disposeCalls, 1);
    });

    test('suspend uses default idle delay without shaders and release resets latch', () async {
      final owner = Object();
      final firstPlayer = _FakeEnginePlayer();
      PlayerEngine.shaderIdleReleaseDelayOverrideForTesting =
          const Duration(milliseconds: 25);
      PlayerEngine.defaultIdleReleaseDelayOverrideForTesting =
          const Duration(milliseconds: 120);
      PlayerEngine.setPlayerForTesting(firstPlayer);
      PlayerEngine.shaderChainActive = true;
      await PlayerEngine.release();

      final secondPlayer = _FakeEnginePlayer();
      PlayerEngine.setPlayerForTesting(secondPlayer);
      PlayerEngine.setOwnerForTesting(owner, hasLoadedStream: true);
      await PlayerEngine.suspend(owner);
      expect(PlayerEngine.hasPendingIdleRelease, isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 55));
      expect(PlayerEngine.hasPlayer, isTrue);
      expect(secondPlayer.disposeCalls, 0);

      await Future<void>.delayed(const Duration(milliseconds: 110));
      expect(PlayerEngine.hasPlayer, isFalse);
      expect(secondPlayer.disposeCalls, 1);
    });

    test('releaseIfIdle respects active owner, cancels timer, and serializes pending dispose', () async {
      final owner = Object();
      final gate = Completer<void>();
      final player = _FakeEnginePlayer(disposeGate: gate);
      PlayerEngine.defaultIdleReleaseDelayOverrideForTesting =
          const Duration(milliseconds: 80);
      PlayerEngine.setPlayerForTesting(player);
      PlayerEngine.setOwnerForTesting(owner, hasLoadedStream: true);

      // Active owner blocks idle release.
      expect(await PlayerEngine.releaseIfIdle(), isFalse);
      expect(PlayerEngine.hasPlayer, isTrue);

      await PlayerEngine.suspend(owner);
      expect(PlayerEngine.hasPendingIdleRelease, isTrue);

      // Start an idle release that stays blocked inside player.dispose().
      final firstRelease = PlayerEngine.releaseIfIdle();
      expect(PlayerEngine.hasPendingIdleRelease, isFalse);
      expect(PlayerEngine.hasPlayer, isFalse);
      expect(player.disposeCalls, 1);

      // Concurrent releaseIfIdle waits for the in-flight dispose and returns false.
      var secondDone = false;
      final secondRelease = PlayerEngine.releaseIfIdle().then((result) {
        secondDone = true;
        return result;
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(secondDone, isFalse);

      gate.complete();
      expect(await firstRelease, isTrue);
      expect(await secondRelease, isFalse);
      expect(player.disposeCalls, 1);
    });
  });
}
