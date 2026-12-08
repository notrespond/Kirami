import 'package:bilipure/ui/widgets/kirami_wordmark.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ThemeData _theme(SeedColor seed, Brightness brightness) => ThemeData(
  colorScheme: ColorScheme.fromSeed(
    seedColor: seed.color,
    brightness: brightness,
  ),
);

enum SeedColor {
  pink(Color(0xFFF49CB5)),
  blue(Color(0xFF2D9CDB));

  const SeedColor(this.color);
  final Color color;
}

dynamic _painterColors(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find.descendant(
      of: find.byType(KiramiWordmark),
      matching: find.byType(CustomPaint),
    ),
  );
  return paint.painter;
}

void main() {
  test('dark accentDeep raises saturation and deepens lightness', () {
    const primary = Color(0xFFF49CB5);
    final source = HSLColor.fromColor(primary);
    final deep = HSLColor.fromColor(
      deriveKiramiAccentDeep(primary, dark: true),
    );
    expect(
      deep.saturation,
      closeTo((source.saturation + 0.08).clamp(0.0, 1.0), 0.01),
    );
    expect(
      deep.lightness,
      closeTo((source.lightness - 0.04).clamp(0.0, 1.0), 0.01),
    );
    expect(deep.hue, closeTo(source.hue, 0.5));
  });

  test('light accentDeep only deepens lightness', () {
    const primary = Color(0xFFE25B84);
    final source = HSLColor.fromColor(primary);
    final deep = HSLColor.fromColor(
      deriveKiramiAccentDeep(primary, dark: false),
    );
    expect(deep.saturation, closeTo(source.saturation, 0.01));
    expect(
      deep.lightness,
      closeTo((source.lightness - 0.08).clamp(0.0, 1.0), 0.01),
    );
  });

  test('pure white and grey primaries fall back to neutral tones', () {
    expect(
      deriveKiramiAccentDeep(Colors.white, dark: true).toARGB32(),
      const Color(0xFFC9C9D1).toARGB32(),
    );
    expect(
      deriveKiramiAccentDeep(Colors.white, dark: false).toARGB32(),
      const Color(0xFF5E5E66).toARGB32(),
    );
    expect(
      deriveKiramiAccentDeep(const Color(0xFF808080), dark: true).toARGB32(),
      const Color(0xFFC9C9D1).toARGB32(),
    );
  });

  test('derived lightness is clamped at both ends', () {
    final almostWhite = HSLColor.fromAHSL(1, 200, 1, 0.99).toColor();
    final dark = HSLColor.fromColor(
      deriveKiramiAccentDeep(almostWhite, dark: true),
    );
    expect(dark.lightness, closeTo(0.95, 0.01));
    final almostBlack = HSLColor.fromAHSL(1, 200, 1, 0.02).toColor();
    final light = HSLColor.fromColor(
      deriveKiramiAccentDeep(almostBlack, dark: false),
    );
    expect(light.lightness, closeTo(0.0, 1e-6));
  });

  testWidgets('wordmark keeps the 164:48 ratio at 24px height', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: _theme(SeedColor.pink, Brightness.dark),
        home: const Scaffold(body: Center(child: KiramiWordmark())),
      ),
    );
    await tester.pump();
    final size = tester.getSize(find.byType(KiramiWordmark));
    expect(size.height, 24);
    expect(size.width, closeTo(82, 0.01));
    expect(tester.takeException(), isNull);
  });

  testWidgets('wordmark follows theme colours with a 220ms transition', (
    tester,
  ) async {
    final theme = ValueNotifier<ThemeData>(
      _theme(SeedColor.pink, Brightness.dark),
    );
    addTearDown(theme.dispose);
    await tester.pumpWidget(
      ValueListenableBuilder<ThemeData>(
        valueListenable: theme,
        builder: (context, data, _) => MaterialApp(
          themeAnimationDuration: Duration.zero,
          theme: data,
          home: const Scaffold(body: Center(child: KiramiWordmark())),
        ),
      ),
    );
    await tester.pump();

    final firstScheme = theme.value.colorScheme;
    var painter = _painterColors(tester);
    expect(painter.main, firstScheme.onSurface);
    expect(painter.accent, firstScheme.primary);
    expect(
      painter.accentDeep,
      deriveKiramiAccentDeep(firstScheme.primary, dark: true),
    );

    theme.value = _theme(SeedColor.blue, Brightness.light);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    painter = _painterColors(tester);
    final nextScheme = theme.value.colorScheme;
    expect(painter.main, isNot(nextScheme.onSurface));
    expect(painter.accent, isNot(nextScheme.primary));

    await tester.pump(const Duration(milliseconds: 140));
    painter = _painterColors(tester);
    expect(painter.main, nextScheme.onSurface);
    expect(painter.accent, nextScheme.primary);
    expect(
      painter.accentDeep,
      deriveKiramiAccentDeep(nextScheme.primary, dark: false),
    );

    // Hover still drives the same wordmark state after the colour swap.
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(gesture.removePointer);
    await gesture.addPointer(
      location: tester.getCenter(find.byType(KiramiWordmark)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(tester.takeException(), isNull);
    painter = _painterColors(tester);
    expect(painter.main, nextScheme.onSurface);
  });
}
