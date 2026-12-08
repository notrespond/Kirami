import 'package:bilipure/ui/widgets/player_osd_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('volume OSD fades in, updates in place and hides after 900ms', (
    tester,
  ) async {
    final controller = PlayerOsdController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            fit: StackFit.expand,
            children: [PlayerOsdOverlay(controller: controller)],
          ),
        ),
      ),
    );

    controller.showVolume(65);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.byKey(const Key('player-osd-overlay')), findsOneWidget);
    expect(find.text('65%'), findsOneWidget);
    expect(
      tester
          .widget<AnimatedOpacity>(find.byKey(const Key('player-osd-opacity')))
          .opacity,
      1,
    );

    await tester.pump(const Duration(milliseconds: 800));
    controller.showVolume(30);
    await tester.pump();
    expect(find.byKey(const Key('player-osd-overlay')), findsOneWidget);
    expect(find.text('30%'), findsOneWidget);
    expect(find.text('65%'), findsNothing);

    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pump();
    expect(
      tester
          .widget<AnimatedOpacity>(find.byKey(const Key('player-osd-opacity')))
          .opacity,
      0,
    );
  });

  testWidgets('muted volume and text messages use the same pill', (
    tester,
  ) async {
    final controller = PlayerOsdController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            fit: StackFit.expand,
            children: [PlayerOsdOverlay(controller: controller)],
          ),
        ),
      ),
    );

    controller.showVolume(0, muted: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.text('静音'), findsOneWidget);

    controller.showMessage('下一帧', Icons.skip_next_rounded);
    await tester.pump();
    expect(find.text('下一帧'), findsOneWidget);
    expect(find.text('静音'), findsNothing);
    expect(find.byKey(const Key('player-osd-overlay')), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pump();
  });
}
