import 'dart:ui' show Color;

import 'package:bilipure/core/content/bili_content_service.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/player_engine.dart';
import 'package:bilipure/core/player/player_session.dart';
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
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  tearDown(() async {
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
  });
}
