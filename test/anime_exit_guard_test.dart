import 'dart:async';

import 'package:bilipure/core/player/player_engine.dart';
import 'package:bilipure/features/anime/engine/anime_http_client.dart';
import 'package:bilipure/features/anime/models/anime_stream_models.dart';
import 'package:bilipure/features/anime/state/anime_playback_session.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// Holds the first playlist request until the test releases or cancels it.
class _GatedHttpClient extends AnimeHttpClient {
  final started = Completer<void>();
  final gate = Completer<AnimeHttpResponse>();

  @override
  Future<AnimeHttpResponse> get(
    String url, {
    Map<String, String> headers = const {},
    CancelToken? cancelToken,
    Duration timeout = const Duration(seconds: 10),
    bool allowNotModified = false,
    int retries = 0,
    bool verifySsl = true,
  }) {
    if (!started.isCompleted) started.complete();
    cancelToken?.whenCancel.then((_) {
      if (!gate.isCompleted) {
        gate.completeError(const AnimeHttpException('请求已取消'));
      }
    });
    return gate.future;
  }
}

void main() {
  const stream = AnimeResolvedStream(
    url: 'https://cdn.example/master.m3u8',
    kind: AnimeStreamKind.hls,
  );

  test(
    'exit during playlist prepare never creates mpv or persists volume',
    () async {
      expect(PlayerEngine.player, isNull);
      final client = _GatedHttpClient();
      final session = AnimePlaybackSession(httpClient: client);
      addTearDown(session.dispose);
      var persisted = 0;
      session
        ..volume = 73
        ..lastNonZeroVolume = 73
        ..muted = false
        ..onVolumeUserChanged = (volume, muted, immediate) => persisted++;

      final loading = session.load(stream, settings: const AppSettings());
      await client.started.future;
      session.requestExit();
      await loading;

      expect(session.isExiting, isTrue);
      expect(persisted, 0);
      expect(session.volume, 73);
      expect(session.lastNonZeroVolume, 73);
      expect(session.muted, isFalse);
      // The playlist response arrived after the exit; the session must have
      // discarded it before `initialize()` could acquire libmpv.
      expect(PlayerEngine.player, isNull);
    },
  );

  test('a load started after requestExit is ignored synchronously', () async {
    final session = AnimePlaybackSession(httpClient: _GatedHttpClient());
    addTearDown(session.dispose);
    session.requestExit();

    await session.load(stream, settings: const AppSettings());

    expect(session.isExiting, isTrue);
    expect(PlayerEngine.player, isNull);
  });

  test(
    'cancelLoad aborts in-flight playlist prepare and clears loading state',
    () async {
      expect(PlayerEngine.player, isNull);
      final client = _GatedHttpClient();
      final session = AnimePlaybackSession(httpClient: client);
      addTearDown(session.dispose);

      final loading = session.load(stream, settings: const AppSettings());
      await client.started.future;
      expect(session.loading, isTrue);

      session.cancelLoad();
      expect(session.loading, isFalse);
      await loading;

      expect(session.isExiting, isFalse);
      expect(PlayerEngine.player, isNull);
    },
  );
}
