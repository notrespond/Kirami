import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/player_engine.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/features/anime/state/anime_playback_session.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('PlayerEngine keeps scaletempo2 resident around loudness filters', () {
    expect(PlayerEngine.audioPipelineOptions['audio-pitch-correction'], 'yes');
    expect(PlayerEngine.audioPipelineOptions['audio-buffer'], '0.1');
    expect(PlayerEngine.audioPipelineOptions['video-sync'], 'audio');
    expect(PlayerEngine.audioPipelineOptions['af'], 'scaletempo2');
    expect(PlayerEngine.residentAudioFilter, 'scaletempo2');
    expect(PlayerEngine.composeSharedAudioFilter(''), 'scaletempo2');
    expect(
      PlayerEngine.composeSharedAudioFilter('lavfi=[dynaudnorm]'),
      'lavfi=[dynaudnorm],scaletempo2',
    );
    expect(PlayerEngine.composeSharedAudioFilter('scaletempo2'), 'scaletempo2');
    expect(
      PlayerEngine.composeSharedAudioFilter('lavfi=[x],scaletempo2'),
      'lavfi=[x],scaletempo2',
    );
    expect(
      PlayerEngine.composeSharedAudioFilter('scaletempo2,lavfi=[x]'),
      'lavfi=[x],scaletempo2',
    );
  });

  test(
    'PlayerSession.setRate is optimistic, idempotent and skips page notify',
    () async {
      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      final session = PlayerSession(service: BiliPlaybackService(client));
      addTearDown(() {
        session.dispose();
        client.close();
      });
      var pageNotifies = 0;
      var rateNotifies = 0;
      session.addListener(() => pageNotifies++);
      session.rateNotifier.addListener(() => rateNotifies++);

      await session.setRate(1.5);
      expect(session.rate, 1.5);
      expect(session.rateNotifier.value, 1.5);
      expect(session.danmakuOption.rate, 1.5);
      expect(session.danmakuOption.duration, 10);
      expect(session.danmakuOption.staticDuration, 5);
      expect(pageNotifies, 0);
      expect(rateNotifies, 1);

      // Sub-0.001x target is ignored without re-notifying.
      await session.setRate(1.5005);
      expect(session.rate, 1.5);
      expect(rateNotifies, 1);

      await session.setRate(2.0);
      expect(session.rate, 2.0);
      expect(rateNotifies, 2);
      expect(pageNotifies, 0);

      // Style updates keep the session-owned rate.
      session.updateDanmakuOption(const DanmakuOption(fontSize: 20));
      expect(session.danmakuOption.fontSize, 20);
      expect(session.danmakuOption.rate, 2.0);
    },
  );

  test('AnimePlaybackSession.setRate is optimistic and idempotent', () async {
    final session = AnimePlaybackSession();
    addTearDown(session.dispose);
    var pageNotifies = 0;
    var rateNotifies = 0;
    session.addListener(() => pageNotifies++);
    session.rateNotifier.addListener(() => rateNotifies++);

    await session.setRate(1.25);
    expect(session.rate, 1.25);
    expect(session.rateNotifier.value, 1.25);
    expect(rateNotifies, 1);
    expect(pageNotifies, 0);

    await session.setRate(1.2505);
    expect(rateNotifies, 1);
    expect(session.rate, 1.25);

    await session.setRate(4.5);
    expect(session.rate, 3.0);
    expect(rateNotifies, 2);
    expect(pageNotifies, 0);
  });

  test('DanmakuOption rate copy preserves base durations', () {
    const base = DanmakuOption();
    final next = base.copyWith(rate: 2.0);
    expect(next.rate, 2.0);
    expect(next.duration, base.duration);
    expect(next.staticDuration, base.staticDuration);
    expect(next.durationInMilliseconds, 10000);
    expect(next.staticDurationInMilliseconds, 5000);
  });
}
