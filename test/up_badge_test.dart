import 'package:bilipure/ui/widgets/up_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host({required bool dark}) {
  return MaterialApp(
    theme: ThemeData(brightness: dark ? Brightness.dark : Brightness.light),
    home: const Scaffold(body: Center(child: UpBadge())),
  );
}

void main() {
  testWidgets('up badge keeps fixed crisp metrics in dark theme', (
    tester,
  ) async {
    await tester.pumpWidget(_host(dark: true));
    expect(find.text('UP'), findsOneWidget);
    final badge = find.byKey(const Key('up-badge'));
    expect(tester.getSize(badge).height, UpBadge.height);
    final box = tester.widget<Container>(badge);
    expect(box.padding, const EdgeInsets.symmetric(horizontal: 4));
    final decoration = box.decoration! as BoxDecoration;
    expect(decoration.color, const Color(0xFF2B2B33));
    expect(decoration.borderRadius, BorderRadius.circular(3.5));
    expect((decoration.border! as Border).top.width, 1);
    final text = tester.widget<Text>(find.text('UP'));
    expect(text.style?.fontSize, UpBadge.fontSize);
    expect(text.style?.height, 1);
    expect(text.style?.fontWeight, FontWeight.w500);
    expect(text.style?.letterSpacing, 0.3);
  });

  testWidgets('up badge uses the light theme surface', (tester) async {
    await tester.pumpWidget(_host(dark: false));
    final box = tester.widget<Container>(find.byKey(const Key('up-badge')));
    final decoration = box.decoration! as BoxDecoration;
    final cs = Theme.of(tester.element(find.text('UP'))).colorScheme;
    expect(decoration.color, cs.surfaceContainerHigh);
    expect((decoration.border! as Border).top.color, cs.outlineVariant);
  });
}
