import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/ui/pages/search/widgets/search_cards.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('connected pair morphs 4 -> 8 -> 12 inside fixed outer 18', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(Brightness.dark),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 420,
              child: SearchActionPair(
                primaryLabel: '立即播放',
                onPrimary: () {},
                secondaryLabel: '加入追番',
                onSecondary: () {},
              ),
            ),
          ),
        ),
      ),
    );
    BorderRadius radius(String key) {
      final box = tester.widget<AnimatedContainer>(find.byKey(ValueKey(key)));
      return (box.decoration! as BoxDecoration).borderRadius! as BorderRadius;
    }

    expect(radius('search-action-primary').topLeft, const Radius.circular(18));
    expect(radius('search-action-primary').topRight, const Radius.circular(4));
    expect(
      radius('search-action-secondary').bottomLeft,
      const Radius.circular(4),
    );
    expect(
      radius('search-action-secondary').topRight,
      const Radius.circular(18),
    );

    final center = tester.getCenter(
      find.byKey(const ValueKey('search-action-primary')),
    );
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: center);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(center);
    await tester.pump(const Duration(milliseconds: 220));
    expect(radius('search-action-primary').topRight, const Radius.circular(8));
    expect(radius('search-action-secondary').topLeft, const Radius.circular(4));

    await gesture.down(center);
    await tester.pump(const Duration(milliseconds: 220));
    expect(radius('search-action-primary').topRight, const Radius.circular(12));
    await gesture.up();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
