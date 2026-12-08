import 'package:bilipure/ui/widgets/morphing_play_pause_icon.dart';
import 'package:bilipure/ui/widgets/player_feedback.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('tap ripple appears during its animation and then leaves', (
    tester,
  ) async {
    final controller = AnimationController(
      vsync: const TestVSync(),
      duration: const Duration(milliseconds: 480),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerTapRipple(
            animation: controller,
            color: const Color(0xffa8c7fa),
          ),
        ),
      ),
    );
    controller.forward();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.byKey(const Key('player-tap-ripple')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('player-tap-ripple')), findsNothing);
  });

  testWidgets('center indicator is a transient one-shot and then disappears', (
    tester,
  ) async {
    final key = GlobalKey<PlayerCenterPlaybackIndicatorState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: PlayerCenterPlaybackIndicator(
              key: key,
              accent: const Color(0xffa8c7fa),
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('player-center-indicator')), findsNothing);

    key.currentState!.trigger(false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    expect(find.byKey(const Key('player-center-pause')), findsOneWidget);
    final opacity = tester
        .widget<Opacity>(
          find.descendant(
            of: find.byType(PlayerCenterPlaybackIndicator),
            matching: find.byType(Opacity),
          ),
        )
        .opacity;
    expect(opacity, closeTo(1, 0.01));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.byKey(const Key('player-center-indicator')), findsNothing);

    key.currentState!.trigger(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.byKey(const Key('player-center-play')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.byKey(const Key('player-center-indicator')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('play pause glyph and compact OSD build their vector states', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              PlayPauseGlyph(key: Key('glyph'), playing: true),
              FrameStepGlyph(direction: -1),
              FrameStepGlyph(direction: 1),
              CompactOsdPill(message: '播放', icon: Icons.play_arrow_rounded),
            ],
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('glyph')), findsOneWidget);
    expect(find.byKey(const Key('player-osd-pill')), findsOneWidget);
    expect(find.text('播放'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'center indicator handles rapid 5x triggers without stacking and clears after 460ms',
    (tester) async {
      final key = GlobalKey<PlayerCenterPlaybackIndicatorState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: PlayerCenterPlaybackIndicator(
                key: key,
                accent: const Color(0xffa8c7fa),
              ),
            ),
          ),
        ),
      );

      for (var i = 0; i < 5; i++) {
        key.currentState!.trigger(i.isEven);
        await tester.pump(const Duration(milliseconds: 50));
      }

      // Only one center indicator exists and shows the latest state (play).
      expect(find.byKey(const Key('player-center-indicator')), findsOneWidget);
      expect(find.byKey(const Key('player-center-play')), findsOneWidget);
      expect(find.byKey(const Key('player-center-pause')), findsNothing);

      // Wait past 460ms; center must be completely clear.
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(find.byKey(const Key('player-center-indicator')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('MorphingPlayPauseIcon renders at t=0, 0.5, 1.0 cleanly', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              MorphingPlayPauseIcon(progress: 0.0, size: 24),
              MorphingPlayPauseIcon(progress: 0.5, size: 24),
              MorphingPlayPauseIcon(progress: 1.0, size: 24),
            ],
          ),
        ),
      ),
    );
    expect(find.byType(MorphingPlayPauseIcon), findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });
}
