import 'package:bilipure/ui/widgets/idle_controls.dart';
import 'package:bilipure/ui/widgets/player_dock_interaction.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('idle controls fade out and return on pointer activity', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: IdleControls(
          timeout: const Duration(milliseconds: 100),
          builder: (context, visible) =>
              Text(visible ? 'controls' : 'hidden'),
        ),
      ),
    );
    expect(find.text('controls'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('hidden'), findsOneWidget);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(10, 10));
    await mouse.moveTo(const Offset(24, 24));
    await tester.pump();

    expect(find.text('controls'), findsOneWidget);
    await mouse.removePointer();
  });

  testWidgets('idle controls never hide while paused or interacting', (
    tester,
  ) async {
    final interaction = PlayerDockInteraction();
    await tester.pumpWidget(
      MaterialApp(
        home: IdleControls(
          playing: false,
          interaction: interaction,
          timeout: const Duration(milliseconds: 100),
          builder: (context, visible) =>
              Text(visible ? 'controls' : 'hidden'),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('controls'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: IdleControls(
          interaction: interaction,
          timeout: const Duration(milliseconds: 100),
          builder: (context, visible) =>
              Text(visible ? 'controls' : 'hidden'),
        ),
      ),
    );
    interaction.setPopoverOpen(true);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('controls'), findsOneWidget);

    interaction.setPopoverOpen(false);
    interaction.setVolumeExpanded(true);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('controls'), findsOneWidget);

    interaction.setVolumeExpanded(false);
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('hidden'), findsOneWidget);
    interaction.dispose();
  });
}
