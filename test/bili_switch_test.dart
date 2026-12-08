import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/ui/widgets/bili_switch.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('BiliSwitch is a 44x24 spring thumb in both states', (
    tester,
  ) async {
    var value = false;
    final theme = AppTheme.build(Brightness.dark);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Center(
            child: StatefulBuilder(
              builder: (context, setState) => BiliSwitch(
                value: value,
                onChanged: (next) => setState(() => value = next),
              ),
            ),
          ),
        ),
      ),
    );
    final finder = find.byType(BiliSwitch);
    expect(tester.getSize(finder), const Size(44, 24));
    final container = tester.widget<AnimatedContainer>(
      find
          .descendant(of: finder, matching: find.byType(AnimatedContainer))
          .first,
    );
    final off = container.decoration! as BoxDecoration;
    expect(off.color, theme.colorScheme.surfaceContainerHighest);
    expect(
      off.border,
      Border.all(color: theme.colorScheme.outline, width: 1.5),
    );
    expect(off.borderRadius, BorderRadius.circular(999));

    await tester.tap(finder);
    await tester.pumpAndSettle();
    expect(value, isTrue);
    final on =
        (tester
                .widget<AnimatedContainer>(
                  find
                      .descendant(
                        of: finder,
                        matching: find.byType(AnimatedContainer),
                      )
                      .first,
                )
                .decoration!)
            as BoxDecoration;
    expect(on.color, theme.colorScheme.primary);
    final align = tester.widget<AnimatedAlign>(
      find.descendant(of: finder, matching: find.byType(AnimatedAlign)),
    );
    expect(align.alignment, Alignment.centerRight);

    await tester.tap(finder);
    await tester.pumpAndSettle();
    expect(value, isFalse);
  });
}
