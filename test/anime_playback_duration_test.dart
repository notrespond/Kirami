import 'package:bilipure/features/anime/state/anime_playback_session.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('measured M3U8 duration wins over growing mpv duration', () {
    final session = AnimePlaybackSession();
    addTearDown(session.dispose);

    session.duration = const Duration(minutes: 18, seconds: 46);
    expect(session.effectiveDuration, const Duration(minutes: 18, seconds: 46));

    session.knownDuration = const Duration(minutes: 23, seconds: 45);
    expect(session.effectiveDuration, const Duration(minutes: 23, seconds: 45));

    // mpv keeps reporting a larger cache-driven duration; it must be ignored.
    session.duration = const Duration(minutes: 28);
    expect(session.effectiveDuration, const Duration(minutes: 23, seconds: 45));
  });

  test('only a position beyond the measured end raises the cap', () {
    final session = AnimePlaybackSession();
    addTearDown(session.dispose);

    session.knownDuration = const Duration(minutes: 23, seconds: 45);
    session.position = const Duration(minutes: 23, seconds: 30);
    expect(session.effectiveDuration, const Duration(minutes: 23, seconds: 45));

    session.position = const Duration(minutes: 23, seconds: 50);
    expect(session.effectiveDuration, const Duration(minutes: 23, seconds: 50));
  });
}
