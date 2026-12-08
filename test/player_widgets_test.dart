import 'package:bilipure/ui/widgets/floating_glass_player_dock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('stealth progress bar reports seek and animates on hover', (
    tester,
  ) async {
    double? seeked;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 240,
              child: StealthProgressBar(
                progress: 0.5,
                onSeek: (value) => seeked = value,
              ),
            ),
          ),
        ),
      ),
    );
    final hitArea = find.byKey(const Key('player-progress-hit-area'));
    expect(tester.getSize(hitArea).height, 20);
    final barSize = tester.getSize(find.byType(StealthProgressBar));
    await tester.tapAt(tester.getTopLeft(hitArea));
    expect(seeked, closeTo(0.0, 0.01));
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await tester.pump();
    await gesture.moveTo(tester.getCenter(hitArea));
    await tester.pumpAndSettle();
    expect(tester.getSize(hitArea).height, 20);
    expect(tester.getSize(find.byType(StealthProgressBar)), barSize);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dock popover animates open and closed', (tester) async {
    var open = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                TextButton(
                  onPressed: () => setState(() => open = !open),
                  child: const Text('toggle'),
                ),
                DockSpringPopover(
                  isOpen: open,
                  child: const Text('popover content'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.text('popover content'), findsNothing);
    await tester.tap(find.text('toggle'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('popover content'), findsOneWidget);
    await tester.tap(find.text('toggle'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.text('popover content'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
