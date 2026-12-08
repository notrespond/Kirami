import 'package:bilipure/ui/widgets/player_exit_scope.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('mouse back button calls the exit callback', (tester) async {
    var exits = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerExitMouseListener(
          onExit: () => exits++,
          child: const Scaffold(body: SizedBox.expand()),
        ),
      ),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PlayerExitMouseListener)),
      kind: PointerDeviceKind.mouse,
      buttons: kBackMouseButton,
    );
    await gesture.up();
    await tester.pump();
    expect(exits, 1);
  });

  testWidgets('mouse forward button is ignored', (tester) async {
    var exits = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerExitMouseListener(
          onExit: () => exits++,
          child: const Scaffold(body: SizedBox.expand()),
        ),
      ),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PlayerExitMouseListener)),
      kind: PointerDeviceKind.mouse,
      buttons: kForwardMouseButton,
    );
    await gesture.up();
    await tester.pump();
    expect(exits, 0);
  });

  testWidgets('popPlayerRoute bypasses the player PopScope lock', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (context) => PopScope(
                      canPop: false,
                      child: Center(
                        child: TextButton(
                          onPressed: () => popPlayerRoute(context),
                          child: const Text('退出播放器'),
                        ),
                      ),
                    ),
                  ),
                );
              },
              child: const Text('打开播放器'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开播放器'));
    await tester.pumpAndSettle();
    expect(find.text('退出播放器'), findsOneWidget);

    await tester.tap(find.text('退出播放器'));
    await tester.pumpAndSettle();
    expect(find.text('退出播放器'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('popPlayerRoute is a no-op without a back stack', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => popPlayerRoute(context),
            child: const Text('pop'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('pop'));
    await tester.pump();
    expect(find.text('pop'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
