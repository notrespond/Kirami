import 'dart:math' as math;

import 'package:bilipure/core/widgets/matte_popover.dart';
import 'package:bilipure/core/widgets/pili_popover_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

bool _hasNonUnitScale(Transform transform) {
  final matrix = transform.transform.storage;
  final scaleX = math.sqrt(matrix[0] * matrix[0] + matrix[1] * matrix[1]);
  final scaleY = math.sqrt(matrix[4] * matrix[4] + matrix[5] * matrix[5]);
  return (scaleX - 1).abs() > 1e-6 || (scaleY - 1).abs() > 1e-6;
}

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

  testWidgets('triggerBuilder tracks open state and uses fade-only reveal', (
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

    final menu = find.byKey(const Key('pili-popover-menu'));
    final popoverFade = find.ancestor(
      of: menu,
      matching: find.byType(MattePopoverFade),
    );
    expect(popoverFade, findsOneWidget);
    expect(
      find.descendant(of: popoverFade, matching: find.byType(FadeTransition)),
      findsWidgets,
    );
    for (final type in [
      ScaleTransition,
      AnimatedScale,
      SlideTransition,
      AnimatedSlide,
      SizeTransition,
    ]) {
      expect(
        find.descendant(of: popoverFade, matching: find.byType(type)),
        findsNothing,
      );
    }
    for (final transform in tester.widgetList<Transform>(
      find.descendant(of: popoverFade, matching: find.byType(Transform)),
    )) {
      expect(_hasNonUnitScale(transform), isFalse);
    }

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

  testWidgets('popover first/mid/end frames stay stable and pixel-aligned', (
    tester,
  ) async {
    const dpr = 1.25;
    tester.view.physicalSize = const Size(1000, 600);
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: PiliPopoverMenu<String>(
              width: 200,
              trigger: const SizedBox(
                width: 120,
                height: 32,
                child: Text('open'),
              ),
              items: const [
                PiliPopoverMenuItem(value: 'a', label: '1080P 60帧'),
                PiliPopoverMenuItem(value: 'b', label: '2.0x'),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    final menu = find.byKey(const Key('pili-popover-menu'));
    expect(menu, findsOneWidget);
    final firstRect = tester.getRect(menu);
    double physical(double value) => value * dpr;
    expect(
      (physical(firstRect.left) - physical(firstRect.left).roundToDouble()).abs(),
      lessThan(1e-6),
    );
    expect(
      (physical(firstRect.top) - physical(firstRect.top).roundToDouble()).abs(),
      lessThan(1e-6),
    );
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.getRect(menu), firstRect);
    await tester.pumpAndSettle();
    expect(tester.getRect(menu), firstRect);
    expect(tester.takeException(), isNull);
  });

  testWidgets('upward-flipped popover snaps top edge and row origin at 125% DPR', (
    tester,
  ) async {
    const dpr = 1.25;
    tester.view.physicalSize = const Size(1000, 400);
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 17.4, bottom: 13.4),
              child: PiliPopoverMenu<String>(
                width: 148,
                trigger: const SizedBox(
                  width: 100,
                  height: 30,
                  child: Text('自动检测'),
                ),
                items: const [
                  PiliPopoverMenuItem(
                    key: Key('item-auto'),
                    value: 'auto',
                    label: '自动检测',
                    selected: true,
                  ),
                  PiliPopoverMenuItem(value: 'zh', label: '中文'),
                  PiliPopoverMenuItem(value: 'en', label: '英文'),
                  PiliPopoverMenuItem(value: 'ja', label: '日语'),
                  PiliPopoverMenuItem(value: 'ko', label: '韩语'),
                  PiliPopoverMenuItem(value: 'yue', label: '粤语'),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('自动检测'));
    await tester.pump();
    final menu = find.byKey(const Key('pili-popover-menu'));
    final firstRow = find.byKey(const Key('item-auto'));
    expect(menu, findsOneWidget);
    final triggerRect = tester.getRect(find.byType(PiliPopoverMenu<String>));
    final firstMenuRect = tester.getRect(menu);
    final firstRowRect = tester.getRect(firstRow);
    expect(firstMenuRect.bottom, lessThanOrEqualTo(triggerRect.top));

    void expectWholePixel(double logical, String label) {
      final px = logical * dpr;
      expect(
        (px - px.roundToDouble()).abs(),
        lessThan(1e-6),
        reason: '$label=$logical (${px}px) is not pixel-aligned at DPR $dpr',
      );
    }

    expectWholePixel(firstMenuRect.left, 'menu.left');
    expectWholePixel(firstMenuRect.top, 'menu.top');
    expectWholePixel(firstRowRect.left, 'row.left');
    expectWholePixel(firstRowRect.top, 'row.top');

    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.getRect(menu), firstMenuRect);
    expect(tester.getRect(firstRow), firstRowRect);
    await tester.pumpAndSettle();
    expect(tester.getRect(menu), firstMenuRect);
    expect(tester.getRect(firstRow), firstRowRect);
    expect(tester.takeException(), isNull);
  });
}
