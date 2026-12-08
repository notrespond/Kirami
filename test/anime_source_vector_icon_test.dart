import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/features/anime/ui/anime_source_vector_icon.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('renders a sharp 15px vector mark by default', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(Brightness.dark),
        home: const Center(child: AnimeSourceVectorIcon()),
      ),
    );

    final icon = find.byType(AnimeSourceVectorIcon);
    expect(icon, findsOneWidget);
    expect(tester.getSize(icon), const Size(15, 15));

    final paint = find.descendant(of: icon, matching: find.byType(CustomPaint));
    expect(paint, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('accepts an accent fill and a custom size', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: AnimeSourceVectorIcon(
            size: 18,
            color: Colors.white,
            accentFillColor: Colors.blue.withValues(alpha: 0.22),
          ),
        ),
      ),
    );

    final icon = find.byType(AnimeSourceVectorIcon);
    expect(tester.getSize(icon), const Size(18, 18));
    expect(tester.takeException(), isNull);
  });
}
