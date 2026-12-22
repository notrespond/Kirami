import 'package:bilipure/ui/widgets/bili_segmented_control.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('segmented control is compact with a sliding thumb', (
    tester,
  ) async {
    var selected = '热门';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: StatefulBuilder(
              builder: (context, setState) => BiliSegmentedControl<String>(
                values: const ['热门', '最新'],
                selected: selected,
                label: (value) => value,
                onSelected: (value) => setState(() => selected = value),
                scrollable: false,
              ),
            ),
          ),
        ),
      ),
    );

    expect(
      tester.getSize(find.byType(BiliSegmentedControl<String>)).height,
      28,
    );
    final before = tester.getRect(find.byKey(const Key('segmented-indicator')));
    expect(before.height, 20);
    expect(
      before.top,
      tester.getTopLeft(find.byType(BiliSegmentedControl<String>)).dy + 4,
    );

    final popular = tester.widget<Text>(find.text('热门'));
    final latest = tester.widget<Text>(find.text('最新'));
    expect(popular.style?.fontSize, 11.5);
    expect(popular.style?.fontWeight, FontWeight.w500);
    expect(latest.style?.fontSize, 11.5);
    expect(latest.style?.fontWeight, FontWeight.w500);
    final positioned = tester.widget<AnimatedPositioned>(
      find.byType(AnimatedPositioned),
    );
    expect(positioned.duration, const Duration(milliseconds: 180));
    expect(positioned.curve, Curves.easeOutCubic);
    final textStyleAnimation = tester
        .widgetList<AnimatedDefaultTextStyle>(
          find.ancestor(
            of: find.text('热门'),
            matching: find.byType(AnimatedDefaultTextStyle),
          ),
        )
        .firstWhere(
          (widget) => widget.duration == const Duration(milliseconds: 180),
        );
    expect(textStyleAnimation.duration, const Duration(milliseconds: 180));
    expect(textStyleAnimation.curve, Curves.easeOutCubic);

    await tester.tap(find.text('最新'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final mid = tester.getRect(find.byKey(const Key('segmented-indicator')));
    expect(mid.left, greaterThan(before.left));
    expect(mid.left, lessThan(before.left + before.width));
    await tester.pump(const Duration(milliseconds: 120));
    final after = tester.getRect(find.byKey(const Key('segmented-indicator')));
    expect(after.left, closeTo(before.left + before.width, 0.5));
    expect(after.width, before.width);
    expect(tester.takeException(), isNull);
  });

  testWidgets('borderless variant uses the compact matte track', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: BiliSegmentedControl<String>(
              values: const ['热门', '最新'],
              selected: '热门',
              label: (value) => value,
              onSelected: (_) {},
              scrollable: false,
              borderless: true,
            ),
          ),
        ),
      ),
    );
    final control = find.byType(BiliSegmentedControl<String>);
    final context = tester.element(control);
    final cs = Theme.of(context).colorScheme;
    expect(tester.getSize(control).height, 26);
    final container = tester.widget<Container>(
      find
          .descendant(of: control, matching: find.byType(Container))
          .first,
    );
    expect(container.padding, const EdgeInsets.all(2));
    final decoration = container.decoration! as BoxDecoration;
    expect(decoration.color, cs.surfaceContainerHigh);
    expect(decoration.border, isNull);
    expect(decoration.borderRadius, BorderRadius.circular(8));
    final indicator = tester.getRect(
      find.byKey(const Key('segmented-indicator')),
    );
    expect(indicator.height, 22);
    expect(
      indicator.top,
      tester.getTopLeft(control).dy + 2,
    );
    expect(tester.takeException(), isNull);
  });
}
