import 'package:bilipure/core/router/kirami_page_transitions.dart';
import 'package:bilipure/core/router/pili_player_route.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'player transition uses pure desktop fade durations on desktop',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      final route = PiliPlayerPageRoute<void>(
        builder: (context) => const SizedBox.shrink(),
      );
    expect(
      route.transitionDuration,
      KiramiDesktopFadeTransitionBuilder.enterDuration,
    );
    expect(
      route.reverseTransitionDuration,
      KiramiDesktopFadeTransitionBuilder.exitDuration,
    );
    expect(
      PiliPlayerTransition.enterDurationFor(TargetPlatform.windows),
      const Duration(milliseconds: 150),
    );
    expect(
      PiliPlayerTransition.exitDurationFor(TargetPlatform.windows),
      const Duration(milliseconds: 110),
    );
    expect(
      PiliPlayerTransition.enterDurationFor(TargetPlatform.android),
      const Duration(milliseconds: 220),
    );
    expect(
      PiliPlayerTransition.exitDurationFor(TargetPlatform.android),
      const Duration(milliseconds: 200),
    );
  });

  testWidgets('player transition fades cleanly on desktop without scale or slide', (
    tester,
  ) async {
    final animation = AnimationController(
      vsync: tester,
      duration: const Duration(milliseconds: 150),
    );
    addTearDown(animation.dispose);
    const key = Key('transition-probe');
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.windows),
        home: Builder(
          builder: (context) => RepaintBoundary(
            key: key,
            child: PiliPlayerTransition.build(
              context,
              animation,
              const AlwaysStoppedAnimation(0),
              const Text('player'),
            ),
          ),
        ),
      ),
    );
    expect(find.text('player'), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(key), matching: find.byType(FadeTransition)),
      findsWidgets,
    );
    expect(
      find.descendant(of: find.byKey(key), matching: find.byType(ScaleTransition)),
      findsNothing,
    );
    expect(
      find.descendant(of: find.byKey(key), matching: find.byType(SlideTransition)),
      findsNothing,
    );
    expect(
      find.descendant(of: find.byKey(key), matching: find.byType(BackdropFilter)),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('player transition preserves horizontal parallax on mobile', (
    tester,
  ) async {
    final animation = AnimationController(
      vsync: tester,
      duration: const Duration(milliseconds: 220),
    );
    addTearDown(animation.dispose);
    const key = Key('transition-probe-mobile');
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android),
        home: Builder(
          builder: (context) => RepaintBoundary(
            key: key,
            child: PiliPlayerTransition.build(
              context,
              animation,
              const AlwaysStoppedAnimation(0),
              const Text('player'),
            ),
          ),
        ),
      ),
    );
    expect(
      find.descendant(
        of: find.byKey(key),
        matching: find.byType(CupertinoPageTransition),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byKey(key), matching: find.byType(ScaleTransition)),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion skips the transition layers', (tester) async {
    final animation = AnimationController(
      vsync: tester,
      duration: const Duration(milliseconds: 150),
    );
    addTearDown(animation.dispose);
    const key = Key('transition-probe');
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: MaterialApp(
          theme: ThemeData(platform: TargetPlatform.windows),
          home: Builder(
            builder: (context) => RepaintBoundary(
              key: key,
              child: PiliPlayerTransition.build(
                context,
                animation,
                const AlwaysStoppedAnimation(0),
                const Text('player'),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('player'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(key),
        matching: find.byType(FadeTransition),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byKey(key),
        matching: find.byType(ScaleTransition),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });
}
