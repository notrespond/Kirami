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
}
