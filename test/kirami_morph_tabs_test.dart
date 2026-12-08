import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/ui/widgets/kirami_morph_tabs.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('hover and selection use one smooth tonal layer', (tester) async {
    var selected = 'a';
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(Brightness.dark),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Center(
              child: KiramiMorphTabs<String>(
                values: const ['a', 'b'],
                selected: selected,
                label: (value) => value == 'a' ? '综合' : '视频',
                onSelected: (value) => setState(() => selected = value),
              ),
            ),
          ),
        ),
      ),
    );
    final cs = Theme.of(tester.element(find.byType(KiramiMorphTabs<String>)))
        .colorScheme;
    AnimatedContainer tab(String value) =>
        tester.widget<AnimatedContainer>(find.byKey(ValueKey<String>(value)));

    var first = tab('a');
    expect(
      (first.decoration! as BoxDecoration).borderRadius,
      BorderRadius.circular(10),
    );
    expect(
      (first.decoration! as BoxDecoration).color,
      cs.primary.withValues(alpha: 0.15),
    );

    final secondCenter = tester.getCenter(
      find.byKey(const ValueKey<String>('b')),
    );
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: secondCenter);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(secondCenter);
    await tester.pump(const Duration(milliseconds: 200));
    final hovered = tab('b');
    expect(
      (hovered.decoration! as BoxDecoration).color,
      cs.onSurface.withValues(alpha: 0.06),
    );
    expect(
      (hovered.decoration! as BoxDecoration).borderRadius,
      BorderRadius.circular(16),
    );

    await tester.tap(find.byKey(const ValueKey<String>('b')));
    await tester.pump(const Duration(milliseconds: 200));
    final selectedTab = tab('b');
    expect(
      (selectedTab.decoration! as BoxDecoration).color,
      cs.primary.withValues(alpha: 0.15),
    );
    expect(
      (selectedTab.decoration! as BoxDecoration).borderRadius,
      BorderRadius.circular(10),
    );
    expect(tester.takeException(), isNull);
  });
}
