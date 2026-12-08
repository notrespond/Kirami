import 'package:bilipure/core/player/shader_service.dart';
import 'package:bilipure/features/anime/state/anime_playback_session.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('shader preferences are deferred until a player exists', () async {
    final session = AnimePlaybackSession();
    addTearDown(session.dispose);

    final applied = await session.applySettings(
      const AppSettings(shaderProfile: UpscaleProfile.anime4k),
    );
    expect(applied, isTrue);
  });

  test('a disposed anime session refuses late shader writes', () async {
    final session = AnimePlaybackSession();
    session.dispose();

    final applied = await session.applySettings(const AppSettings());
    expect(applied, isFalse);
  });
}
