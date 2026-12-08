import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/ui/widgets/bili_level_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host() => MaterialApp(
  theme: AppTheme.build(Brightness.dark),
  home: Scaffold(
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var level = 0; level <= 6; level++)
            BiliLevelBadge(key: Key('lv$level'), level: level),
          const BiliLevelBadge(
            key: Key('senior'),
            level: 6,
            isSeniorMember: true,
          ),
        ],
      ),
    ),
  ),
);

void main() {
  testWidgets('LV0-LV6 use the flat official colour ramp', (tester) async {
    await tester.pumpWidget(_host());
    const colors = {
      0: Color(0xFF9A9A9A),
      1: Color(0xFF9A9A9A),
      2: Color(0xFF7AC79B),
      3: Color(0xFF6BC0DB),
      4: Color(0xFFF3A060),
      5: Color(0xFFEE6A24),
      6: Color(0xFFE53E3E),
    };
    for (final entry in colors.entries) {
      final badge = find.byKey(Key('lv${entry.key}'));
      final container = tester.widget<Container>(
        find.descendant(of: badge, matching: find.byType(Container)),
      );
      final decoration = container.decoration! as BoxDecoration;
      expect(decoration.color, entry.value, reason: 'LV${entry.key}');
      expect(decoration.borderRadius, BorderRadius.circular(3));
      expect(decoration.border, isNull);
      expect(decoration.boxShadow, isNull);
      expect(tester.getSize(badge).height, 15);

      final text = tester.widget<Text>(
        find.descendant(of: badge, matching: find.text('LV${entry.key}')),
      );
      final span = text.textSpan! as TextSpan;
      final children = span.children!.cast<TextSpan>();
      expect(children, hasLength(2));
      expect(children[0].text, 'LV');
      expect(children[0].style!.fontSize, 8);
      expect(children[0].style!.fontWeight, FontWeight.w500);
      expect(children[0].style!.height, 1);
      expect(children[0].style!.fontStyle, isNot(FontStyle.italic));
      expect(children[0].style!.color, Colors.white.withValues(alpha: 0.92));
      expect(children[1].text, '${entry.key}');
      expect(children[1].style!.fontSize, 10);
      expect(children[1].style!.fontWeight, FontWeight.w500);
      expect(children[1].style!.height, 1);
      expect(children[1].style!.fontStyle, isNot(FontStyle.italic));
      expect(children[1].style!.color, Colors.white);
    }
  });

  testWidgets('LV6 senior is a flat red gradient with a thin white bolt', (
    tester,
  ) async {
    await tester.pumpWidget(_host());
    final senior = find.byKey(const Key('senior'));
    final container = tester.widget<Container>(
      find.descendant(of: senior, matching: find.byType(Container)),
    );
    final decoration = container.decoration! as BoxDecoration;
    expect(decoration.color, isNull);
    final gradient = decoration.gradient! as LinearGradient;
    expect(gradient.colors, const [Color(0xFFE53935), Color(0xFFFF5252)]);
    expect(decoration.border, isNull);
    expect(decoration.boxShadow, isNull);
    expect(decoration.borderRadius, BorderRadius.circular(3));
    expect(find.byTooltip('硬核会员 LV6'), findsOneWidget);
    final bolt = find.descendant(
      of: senior,
      matching: find.byType(CustomPaint),
    );
    expect(bolt, findsOneWidget);
    expect(tester.getSize(bolt), const Size(5.5, 9.5));
  });
}
