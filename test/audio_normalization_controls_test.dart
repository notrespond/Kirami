import 'package:bilipure/core/player/audio_loudness_normalizer.dart';
import 'package:bilipure/core/player/player_engine.dart';
import 'package:bilipure/features/anime/engine/anime_http_client.dart';
import 'package:bilipure/features/anime/state/anime_playback_session.dart';
import 'package:bilipure/features/anime/ui/anime_audio_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _menuApp(Widget child) => MaterialApp(
  theme: ThemeData.dark(useMaterial3: true),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  test('PlayerEngine audio dynamics listenable follows reset and fallback', () {
    addTearDown(() => PlayerEngine.resetCapabilitiesForTesting());
    PlayerEngine.resetCapabilitiesForTesting(supportsAudioDynamicsFilter: false);
    var events = <bool>[];
    void listener() =>
        events.add(PlayerEngine.audioDynamicsSupportedListenable.value);
    PlayerEngine.audioDynamicsSupportedListenable.addListener(listener);
    addTearDown(
      () => PlayerEngine.audioDynamicsSupportedListenable.removeListener(
        listener,
      ),
    );

    expect(PlayerEngine.audioDynamicsSupportedListenable.value, isFalse);
    PlayerEngine.resetCapabilitiesForTesting(supportsAudioDynamicsFilter: true);
    expect(PlayerEngine.supportsAudioDynamicsFilter, isTrue);
    expect(PlayerEngine.audioDynamicsSupportedListenable.value, isTrue);
    expect(events, [true]);

    PlayerEngine.disableAudioDynamicsFilter('test fallback');
    expect(PlayerEngine.supportsAudioDynamicsFilter, isFalse);
    expect(PlayerEngine.audioDynamicsSupportedListenable.value, isFalse);
    expect(events, [true, false]);

    PlayerEngine.disableAudioDynamicsFilter('already disabled');
    expect(events, [true, false]);
  });

  test('AnimePlaybackSession reports and persists audio normalization changes', () async {
    PlayerEngine.resetCapabilitiesForTesting(supportsAudioDynamicsFilter: true);
    addTearDown(() => PlayerEngine.resetCapabilitiesForTesting());
    final session = AnimePlaybackSession(httpClient: AnimeHttpClient());
    addTearDown(session.dispose);
    final enabledEvents = <bool>[];
    final targetEvents = <AudioNormalizationTarget>[];
    session.onAudioNormalizationChanged = enabledEvents.add;
    session.onAudioNormalizationTargetChanged = targetEvents.add;

    await session.updateAudioNormalization(
      enabled: true,
      target: AudioNormalizationTarget.gentle,
      notifyCallback: true,
    );
    expect(session.audioNormalizationEnabled, isTrue);
    expect(session.audioNormalizationTarget, AudioNormalizationTarget.gentle);
    expect(session.audioDynamicsFilterActive, isTrue);
    expect(enabledEvents, [true]);
    expect(targetEvents, [AudioNormalizationTarget.gentle]);

    await session.updateAudioNormalization(
      target: AudioNormalizationTarget.loud,
      notifyCallback: false,
    );
    expect(session.audioNormalizationTarget, AudioNormalizationTarget.loud);
    expect(targetEvents, [AudioNormalizationTarget.gentle]);

    PlayerEngine.disableAudioDynamicsFilter('test fallback');
    expect(session.audioDynamicsFilterActive, isFalse);
  });

  testWidgets('AnimeAudioMenu toggles, selects target and closes', (
    tester,
  ) async {
    var enabled = false;
    var target = AudioNormalizationTarget.standard;
    var closed = 0;

    await tester.pumpWidget(
      _menuApp(
        StatefulBuilder(
          builder: (context, setState) => AnimeAudioMenu(
            enabled: enabled,
            target: target,
            statusLabel: enabled ? '动态实时均衡' : '已关闭',
            onEnabledChanged: (value) => setState(() => enabled = value),
            onTargetChanged: (value) => setState(() => target = value),
            onClose: () => closed++,
          ),
        ),
      ),
    );

    expect(find.text('自动音量均衡'), findsOneWidget);
    expect(find.text('已关闭'), findsOneWidget);
    expect(find.text('均衡目标'), findsNothing);

    await tester.tap(find.byKey(const Key('anime-audio-switch')));
    await tester.pump();
    expect(enabled, isTrue);
    expect(find.text('动态实时均衡'), findsOneWidget);
    expect(find.text('均衡目标'), findsOneWidget);
    expect(find.text('柔和'), findsOneWidget);
    expect(find.text('标准'), findsOneWidget);
    expect(find.text('强劲'), findsOneWidget);

    await tester.tap(find.text('强劲'));
    await tester.pump();
    expect(target, AudioNormalizationTarget.loud);

    await tester.tap(find.byTooltip('关闭'));
    await tester.pump();
    expect(closed, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AnimeAudioMenu explains when the dynamics filter is unavailable', (
    tester,
  ) async {
    await tester.pumpWidget(
      _menuApp(
        AnimeAudioMenu(
          enabled: true,
          target: AudioNormalizationTarget.standard,
          statusLabel: '滤镜不可用',
          onEnabledChanged: (_) {},
          onTargetChanged: (_) {},
          onClose: () {},
        ),
      ),
    );
    expect(find.text('滤镜不可用'), findsOneWidget);
    expect(find.byKey(const Key('anime-audio-status')), findsOneWidget);
    expect(find.text('均衡目标'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
