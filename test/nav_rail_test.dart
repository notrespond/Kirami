import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/ui/widgets/bili_nav_rail_item.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _buildItem({
  required bool selected,
  bool badge = false,
  bool updateBadge = false,
}) {
  return MaterialApp(
    theme: AppTheme.build(Brightness.dark),
    home: Scaffold(
      body: Center(
        child: NavRailPillItem(
          key: const ValueKey('nav-item'),
          type: BiliNavType.home,
          label: '首页',
          isSelected: selected,
          showBadge: badge,
          showUpdateBadge: updateBadge,
          onTap: () {},
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('nav pill eases 42 -> 48 -> 54 and supports badges', (
    tester,
  ) async {
    await tester.pumpWidget(_buildItem(selected: false));
    final pill = find.byKey(const ValueKey('nav-pill-home'));
    expect(tester.getSize(pill).width, 42);
    expect(tester.getSize(pill).height, 30);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byType(NavRailPillItem)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 340));
    expect(tester.getSize(pill).width, closeTo(48, 0.5));

    await mouse.moveTo(const Offset(5, 5));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getSize(pill).width, closeTo(42, 0.5));

    await tester.pumpWidget(_buildItem(selected: true, badge: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.getSize(pill).width, closeTo(54, 0.5));
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Container &&
            widget.decoration is BoxDecoration &&
            (widget.decoration! as BoxDecoration).color ==
                const Color(0xFF2AC869),
      ),
      findsOneWidget,
    );

    final press = await tester.startGesture(
      tester.getCenter(find.byType(NavRailPillItem)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final scale = tester.widget<ScaleTransition>(
      find
          .descendant(
            of: find.byType(NavRailPillItem),
            matching: find.byType(ScaleTransition),
          )
          .first,
    );
    expect(scale.scale.value, lessThan(1));
    await press.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    expect(scale.scale.value, closeTo(1, 0.01));
  });

  testWidgets('history captures the live hover angle before its impulse', (
    tester,
  ) async {
    Widget build(bool selected) => MaterialApp(
      theme: AppTheme.build(Brightness.dark),
      home: Scaffold(
        body: Center(
          child: NavRailPillItem(
            key: const ValueKey('history-item'),
            type: BiliNavType.history,
            label: '历史',
            isSelected: selected,
            onTap: () {},
          ),
        ),
      ),
    );

    await tester.pumpWidget(build(false));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byType(NavRailPillItem)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    await tester.pumpWidget(build(true));
    await tester.pump();
    final icon = tester.widget<BiliHistoryNavIcon>(
      find.byType(BiliHistoryNavIcon),
    );
    expect(icon.selected, isTrue);
    expect(icon.startAngle, closeTo(-10, 0.5));
  });

  testWidgets('all five icon painters fit the 20px canvas', (tester) async {
    for (final type in BiliNavType.values) {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(Brightness.dark),
          home: Scaffold(
            body: Center(
              child: NavRailPillItem(
                type: type,
                label: type.name,
                isSelected: true,
                onTap: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      expect(find.byType(CustomPaint), findsWidgets);
    }
  });

  testWidgets('selected pill uses the primary tint without a leading marker', (
    tester,
  ) async {
    await tester.pumpWidget(_buildItem(selected: true));
    await tester.pumpAndSettle();

    final pill = find.byKey(const ValueKey('nav-pill-home'));
    final cs = Theme.of(tester.element(pill)).colorScheme;
    expect(find.byKey(const ValueKey('nav-indicator-home')), findsNothing);

    final pillDecoration =
        tester
                .widgetList<DecoratedBox>(
                  find.descendant(
                    of: pill,
                    matching: find.byType(DecoratedBox),
                  ),
                )
                .first
                .decoration
            as BoxDecoration;
    expect(pillDecoration.color, cs.primary.withValues(alpha: 0.22));
    final border = pillDecoration.border! as Border;
    expect(border.top.width, 1);
    expect(border.top.color, cs.primary.withValues(alpha: 0.28));
  });
}
