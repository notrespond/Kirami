import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakePlaybackService extends BiliPlaybackService {
  _FakePlaybackService(super.client);
}

PlayerSession _createSession() {
  final client = BiliDioClient(cookies: CookieService(CookieJar()));
  return PlayerSession(service: _FakePlaybackService(client));
}

void main() {
  group('PlayerSession mpv playback error filtering', () {
    test(
      'transient mpv error is suppressed when position advances within confirm delay',
      () async {
        final session = _createSession();
        addTearDown(session.dispose);

        session.firstFrameReady = true;
        session.playing = true;
        session.acceptPositionSample(const Duration(seconds: 5));

        session.handleMpvError(
          'tcp: transient read timeout',
          confirmDelay: const Duration(milliseconds: 60),
        );
        expect(session.playbackError, isNull);

        await Future<void>.delayed(const Duration(milliseconds: 20));
        session.acceptPositionSample(
          const Duration(seconds: 5, milliseconds: 300),
        );

        await Future<void>.delayed(const Duration(milliseconds: 70));
        expect(session.playbackError, isNull);
      },
    );

    test(
      'stalled mpv error sets playbackError and auto-clears once healthy playback resumes',
      () async {
        final session = _createSession();
        addTearDown(session.dispose);

        session.firstFrameReady = true;
        session.playing = true;
        session.buffering = false;
        session.acceptPositionSample(const Duration(seconds: 10));

        session.handleMpvError(
          'ffmpeg demuxer error',
          confirmDelay: const Duration(milliseconds: 40),
        );
        await Future<void>.delayed(const Duration(milliseconds: 70));
        expect(session.playbackError, '播放出错，请重试');

        // Below 250ms delta must not clear prematurely.
        session.acceptPositionSample(
          const Duration(seconds: 10, milliseconds: 150),
        );
        expect(session.playbackError, '播放出错，请重试');

        // Advancing while still buffering must not clear prematurely.
        session.buffering = true;
        session.acceptPositionSample(
          const Duration(seconds: 10, milliseconds: 400),
        );
        expect(session.playbackError, '播放出错，请重试');

        // Advancing >= 250ms while playing and unbuffered clears the banner.
        session.buffering = false;
        session.acceptPositionSample(
          const Duration(seconds: 10, milliseconds: 500),
        );
        expect(session.playbackError, isNull);
      },
    );

    test(
      'repeated mpv errors during stall do not starve confirmation timer',
      () async {
        final session = _createSession();
        addTearDown(session.dispose);

        session.firstFrameReady = true;
        session.playing = true;
        session.acceptPositionSample(const Duration(seconds: 3));

        session.handleMpvError(
          'error 1',
          confirmDelay: const Duration(milliseconds: 60),
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));
        session.handleMpvError(
          'error 2',
          confirmDelay: const Duration(milliseconds: 60),
        );

        // 45ms after the 2nd error (~75ms after 1st) must already be confirmed
        // because the 2nd error did not reset the first timer.
        await Future<void>.delayed(const Duration(milliseconds: 45));
        expect(session.playbackError, '播放出错，请重试');
      },
    );

    test(
      'seeking resets recovery baseline so jump alone does not clear error',
      () async {
        final session = _createSession();
        addTearDown(session.dispose);

        session.firstFrameReady = true;
        session.playing = true;
        session.buffering = false;
        session.duration = const Duration(minutes: 2);
        session.acceptPositionSample(const Duration(seconds: 10));

        session.handleMpvError(
          'stalled segment',
          confirmDelay: const Duration(milliseconds: 30),
        );
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(session.playbackError, '播放出错，请重试');

        // Seek moves position to 30s and updates recovery baseline to 30s.
        session.applySeekPositionForTest(const Duration(seconds: 30));
        session.acceptPositionSample(
          const Duration(seconds: 30, milliseconds: 100),
        );
        expect(session.playbackError, '播放出错，请重试');

        // Only once playback actually progresses >= 250ms past 30s does it clear.
        session.acceptPositionSample(
          const Duration(seconds: 30, milliseconds: 360),
        );
        expect(session.playbackError, isNull);
      },
    );

    test(
      'ignores empty errors, user-paused errors, and preserves non-mpv errors',
      () async {
        final session = _createSession();
        addTearDown(session.dispose);

        session.firstFrameReady = true;
        session.playing = true;
        session.acceptPositionSample(const Duration(seconds: 8));

        // Empty message is ignored.
        session.handleMpvError(
          '   ',
          confirmDelay: const Duration(milliseconds: 20),
        );
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(session.playbackError, isNull);

        // User-paused errors after first frame do not arm the banner.
        session.setUserPausedForTest(true);
        session.playing = false;
        session.handleMpvError(
          'idle http close while paused',
          confirmDelay: const Duration(milliseconds: 20),
        );
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(session.playbackError, isNull);

        // Explicit non-mpv error must stay until retried or cleared explicitly.
        session.setUserPausedForTest(false);
        session.playing = true;
        session.buffering = false;
        session.playbackError = '音频轨道加载失败';
        session.acceptPositionSample(const Duration(seconds: 12));
        expect(session.playbackError, '音频轨道加载失败');
      },
    );
  });
}
