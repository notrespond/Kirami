import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/ui/widgets/bili_filter_chip.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host({required bool selected, VoidCallback? onTap}) => MaterialApp(
  theme: AppTheme.build(Brightness.dark),
  home: Scaffold(
    body: Center(
      child: BiliFilterChip(
        label: '网游',
        selected: selected,
        onTap: onTap ?? () {},
      ),
    ),
  ),
);

Color? _background(WidgetTester tester) {
  final container = tester.widget<AnimatedContainer>(
    find.descendant(
      of: find.byType(BiliFilterChip),
      matching: find.byType(AnimatedContainer),
    ),
  );
  return (container.decoration as BoxDecoration).color;
}

TextStyle _labelStyle(WidgetTester tester) =>
    tester.widget<Text>(find.text('网游')).style!;

void main() {
  testWidgets('idle chip is transparent and muted', (tester) async {
    await tester.pumpWidget(_host(selected: false));
    final cs = Theme.of(tester.element(find.byType(BiliFilterChip)))
        .colorScheme;
    expect(_background(tester)!.a, 0);
    expect(_labelStyle(tester).color, cs.onSurfaceVariant);
    expect(_labelStyle(tester).fontSize, 12.5);
    expect(_labelStyle(tester).fontWeight, FontWeight.w500);
    final size = tester.getSize(find.byType(BiliFilterChip));
    expect(size.height, closeTo(27, 0.1)); // 12.5 * 1.2 + 12 vertical padding
  });

  testWidgets('hover fades in the container colour without black', (
    tester,
  ) async {
    await tester.pumpWidget(_host(selected: false));
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await tester.pump();
    await gesture.moveTo(tester.getCenter(find.byType(BiliFilterChip)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final cs = Theme.of(tester.element(find.byType(BiliFilterChip)))
        .colorScheme;
    final expected = Color.alphaBlend(
      Colors.white.withValues(alpha: 0.08),
      cs.surfaceContainerHigh,
    );
    expect(_background(tester), expected);
    expect(_labelStyle(tester).color, cs.onSurface);

    await gesture.moveTo(const Offset(400, 400));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(_background(tester)!.a, 0);
  });

  testWidgets('selected chip uses primaryContainer and semibold text', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(_host(selected: true, onTap: () => taps++));
    final cs = Theme.of(tester.element(find.byType(BiliFilterChip)))
        .colorScheme;
    expect(_background(tester), cs.primaryContainer);
    expect(_labelStyle(tester).color, cs.onPrimaryContainer);
    expect(_labelStyle(tester).fontWeight, FontWeight.w500);

    await tester.tap(find.byType(BiliFilterChip));
    expect(taps, 1);
  });
}
