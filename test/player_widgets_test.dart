import 'package:bilipure/core/widgets/matte_popover.dart';
import 'package:bilipure/ui/widgets/danmaku_waveform.dart';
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
    expect(tester.getSize(hitArea).height, 16);
    final barSize = tester.getSize(find.byType(StealthProgressBar));
    expect(barSize.height, 16);
    await tester.tapAt(tester.getTopLeft(hitArea));
    expect(seeked, closeTo(0.0, 0.01));
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await tester.pump();
    await gesture.moveTo(tester.getCenter(hitArea));
    await tester.pumpAndSettle();
    expect(tester.getSize(hitArea).height, 16);
    expect(tester.getSize(find.byType(StealthProgressBar)), barSize);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'stealth progress bar reserves waveform height only when data exists',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 240,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    StealthProgressBar(
                      key: const Key('compact-bar'),
                      progress: 0.5,
                      onSeek: (_) {},
                    ),
                    StealthProgressBar(
                      key: const Key('wave-bar'),
                      progress: 0.5,
                      onSeek: (_) {},
                      danmakuTimes: const [Duration(seconds: 1)],
                      duration: const Duration(seconds: 60),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      expect(
        tester.getSize(find.byKey(const Key('compact-bar'))).height,
        StealthProgressBar.compactHeight,
      );
      expect(
        tester.getSize(find.byKey(const Key('wave-bar'))).height,
        StealthProgressBar.waveHeight,
      );
      expect(
        tester.getSize(
          find.descendant(
            of: find.byKey(const Key('wave-bar')),
            matching: find.byKey(const Key('player-progress-hit-area')),
          ),
        ).height,
        StealthProgressBar.waveHitHeight,
      );
      expect(find.byType(DanmakuWaveform), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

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
                MattePopoverReveal(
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
    expect(find.text('popover content'), findsOneWidget);
    final reveal = find.byType(MattePopoverReveal);
    expect(reveal, findsOneWidget);
    expect(
      find.descendant(of: reveal, matching: find.byType(FadeTransition)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: reveal, matching: find.byType(ScaleTransition)),
      findsNothing,
    );
    expect(
      find.descendant(of: reveal, matching: find.byType(SlideTransition)),
      findsNothing,
    );
    expect(
      find.descendant(of: reveal, matching: find.byType(SizeTransition)),
      findsNothing,
    );
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('popover content'), findsOneWidget);
    await tester.tap(find.text('toggle'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.text('popover content'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
