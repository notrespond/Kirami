import 'package:bilipure/core/widgets/pili_context_menu.dart';
import 'package:bilipure/core/widgets/pili_popover_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('context menu clamps to the window and reports selection', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (value) {
            context = value;
            return const Scaffold(body: SizedBox.expand());
          },
        ),
      ),
    );

    final selected = showPiliContextMenu<String>(
      context: context,
      globalPosition: const Offset(790, 590),
      items: const [
        PiliPopoverMenuItem(
          value: 'stats',
          label: '详细统计信息',
          icon: Icons.monitor_heart_outlined,
        ),
      ],
    );
    await tester.pump();

    final menu = find.byKey(const Key('pili-context-menu'));
    expect(menu, findsOneWidget);
    final rect = tester.getRect(menu);
    expect(rect.left, greaterThanOrEqualTo(8));
    expect(rect.top, greaterThanOrEqualTo(8));
    expect(rect.right, lessThanOrEqualTo(800 - 8));
    expect(rect.bottom, lessThanOrEqualTo(600 - 8));

    await tester.tap(find.text('详细统计信息'));
    await tester.pump();
    expect(await selected, 'stats');
    expect(menu, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping the barrier dismisses the context menu', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (value) {
            context = value;
            return const Scaffold(body: SizedBox.expand());
          },
        ),
      ),
    );

    final selected = showPiliContextMenu<String>(
      context: context,
      globalPosition: const Offset(120, 100),
      items: const [PiliPopoverMenuItem(value: 'link', label: '复制链接')],
    );
    await tester.pump();
    await tester.tapAt(const Offset(10, 450));
    await tester.pump();

    expect(await selected, isNull);
    expect(find.byKey(const Key('pili-context-menu')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('context menu anchor is snapped to physical pixels', (
    tester,
  ) async {
    const dpr = 1.25;
    tester.view.physicalSize = const Size(1000, 750);
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (value) {
            context = value;
            return const Scaffold(body: SizedBox.expand());
          },
        ),
      ),
    );

    final selected = showPiliContextMenu<String>(
      context: context,
      globalPosition: const Offset(120.3, 100.7),
      items: const [PiliPopoverMenuItem(value: 'link', label: '复制链接')],
    );
    await tester.pump();
    final rect = tester.getRect(find.byKey(const Key('pili-context-menu')));
    expect(((rect.left * dpr) - (rect.left * dpr).round()).abs(), lessThan(1e-6));
    expect(((rect.top * dpr) - (rect.top * dpr).round()).abs(), lessThan(1e-6));
    await tester.tapAt(const Offset(10, 450));
    await tester.pump();
    expect(await selected, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('context menu owns Escape and dismisses itself', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (value) {
            context = value;
            return const Scaffold(body: SizedBox.expand());
          },
        ),
      ),
    );

    final selected = showPiliContextMenu<String>(
      context: context,
      globalPosition: const Offset(120, 100),
      items: const [PiliPopoverMenuItem(value: 'link', label: '复制链接')],
    );
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();

    expect(await selected, isNull);
    expect(find.byKey(const Key('pili-context-menu')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
