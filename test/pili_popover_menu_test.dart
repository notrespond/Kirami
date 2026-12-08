import 'package:bilipure/core/widgets/pili_popover_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('opens, selects an item and closes on outside tap', (
    tester,
  ) async {
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: PiliPopoverMenu<String>(
              trigger: const SizedBox(
                width: 120,
                height: 32,
                child: Text('open'),
              ),
              items: const [
                PiliPopoverMenuItem(value: 'a', label: 'Alpha', selected: true),
                PiliPopoverMenuItem(value: 'b', label: 'Beta'),
              ],
              onSelected: (value) => selected = value,
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pili-popover-menu')), findsOneWidget);
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);

    await tester.tap(find.text('Beta'));
    await tester.pumpAndSettle();
    expect(selected, 'b');
    expect(find.byKey(const Key('pili-popover-menu')), findsNothing);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pili-popover-menu')), findsOneWidget);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pili-popover-menu')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('flips above when there is no room below', (tester) async {
    tester.view.physicalSize = const Size(320, 260);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: PiliPopoverMenu<String>(
                trigger: const SizedBox(
                  width: 120,
                  height: 32,
                  child: Text('open'),
                ),
                items: const [
                  PiliPopoverMenuItem(value: 'a', label: 'Alpha'),
                  PiliPopoverMenuItem(value: 'b', label: 'Beta'),
                  PiliPopoverMenuItem(value: 'c', label: 'Gamma'),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final trigger = tester.getRect(find.byType(PiliPopoverMenu<String>));
    final menu = tester.getRect(find.byKey(const Key('pili-popover-menu')));
    expect(menu.bottom, lessThanOrEqualTo(trigger.top));
    expect(tester.takeException(), isNull);
  });

  testWidgets('triggerBuilder tracks open state and uses smooth scaling filter', (
    tester,
  ) async {
    final openStates = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: PiliPopoverMenu<String>(
              triggerBuilder: (context, open) {
                openStates.add(open);
                return SizedBox(
                  width: 120,
                  height: 32,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('导入'),
                      AnimatedRotation(
                        turns: open ? 0.5 : 0,
                        duration: const Duration(milliseconds: 160),
                        child: const Icon(Icons.expand_more_rounded),
                      ),
                    ],
                  ),
                );
              },
              items: const [
                PiliPopoverMenuItem(value: 'clip', label: '从剪贴板导入'),
              ],
            ),
          ),
        ),
      ),
    );

    expect(openStates.last, isFalse);
    expect(
      tester.widget<AnimatedRotation>(find.byType(AnimatedRotation)).turns,
      0.0,
    );

    await tester.tap(find.text('导入'));
    await tester.pump();
    expect(openStates.last, isTrue);
    expect(
      tester.widget<AnimatedRotation>(find.byType(AnimatedRotation)).turns,
      0.5,
    );

    final transformFinder = find.ancestor(
      of: find.byKey(const Key('pili-popover-menu')),
      matching: find.byType(Transform),
    );
    expect(transformFinder, findsWidgets);
    expect(
      tester.widget<Transform>(transformFinder.first).filterQuality,
      FilterQuality.medium,
    );

    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(openStates.last, isFalse);
    expect(
      tester.widget<AnimatedRotation>(find.byType(AnimatedRotation)).turns,
      0.0,
    );
    expect(tester.takeException(), isNull);
  });
}
