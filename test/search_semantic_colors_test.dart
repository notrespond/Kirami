import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/ui/widgets/search_semantic_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<List<Color>> _colorsFor(
  WidgetTester tester,
  Brightness brightness,
) async {
  late List<Color> colors;
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(brightness),
      themeAnimationDuration: Duration.zero,
      home: Builder(
        builder: (context) {
          colors = [
            SearchSemanticColors.score(context),
            SearchSemanticColors.vod(context),
            SearchSemanticColors.bili(context),
            SearchSemanticColors.latency(context, 100),
            SearchSemanticColors.latency(context, 500),
            SearchSemanticColors.latency(context, 900),
            SearchSemanticColors.latency(context, -1),
          ];
          return const SizedBox();
        },
      ),
    ),
  );
  return colors;
}

void main() {
  testWidgets('light and dark semantic colors stay distinct', (tester) async {
    final light = await _colorsFor(tester, Brightness.light);
    expect(light[0], const Color(0xFFB45309));
    expect(light[1], const Color(0xFF1D5FD6));
    expect(light[2], const Color(0xFFC93362));
    expect(light[3], const Color(0xFF15803D));
    expect(light[4], const Color(0xFFB45309));
    expect(light[5], const Color(0xFFDC2626));
    expect(light[6], const Color(0xFFDC2626));

    final dark = await _colorsFor(tester, Brightness.dark);
    expect(dark[0], const Color(0xFFFBBF24));
    expect(dark[1], const Color(0xFF9EB8FF));
    expect(dark[2], const Color(0xFFFB7299));
    expect(dark[3], const Color(0xFF68C77A));
    expect(dark[4], const Color(0xFFE1B85B));
    expect(dark[5], const Color(0xFFE58A86));
    expect(dark[6], const Color(0xFFE58A86));
  });
}
