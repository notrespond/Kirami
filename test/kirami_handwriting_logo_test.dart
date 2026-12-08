import 'package:bilipure/features/settings/widgets/kirami_handwriting_logo.dart';
import 'package:bilipure/ui/widgets/kirami_wordmark.dart'
    show deriveKiramiAccentDeep;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ThemeData _theme(Color seed, Brightness brightness) => ThemeData(
  colorScheme: ColorScheme.fromSeed(seedColor: seed, brightness: brightness),
);

dynamic _painter(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find.byKey(const Key('kirami-handwriting')),
  );
  return paint.painter;
}

Widget _host({
  Brightness brightness = Brightness.dark,
  bool reducedMotion = false,
}) {
  final content = Scaffold(
    body: Center(
      child: MediaQuery(
        data: MediaQueryData(disableAnimations: reducedMotion),
        child: const KiramiHandwritingLogo(),
      ),
    ),
  );
  return MaterialApp(
    themeAnimationDuration: Duration.zero,
    theme: _theme(const Color(0xFFF49CB5), brightness),
    home: content,
  );
}

void main() {
  testWidgets('writes once, stops its ticker and keeps the 200:56 ratio', (
    tester,
  ) async {
    await tester.pumpWidget(_host());
    await tester.pump();
    expect(
      tester.getSize(find.byType(KiramiHandwritingLogo)),
      const Size(150, 42),
    );
    expect(_painter(tester).animation.value, 0);

    await tester.pump(const Duration(milliseconds: 500));
    final mid = _painter(tester).animation.value as double;
    expect(mid, greaterThan(0));
    expect(mid, lessThan(1));

    await tester.pump(const Duration(milliseconds: 900));
    await tester.pumpAndSettle();
    expect(_painter(tester).animation.value, 1);
    expect(tester.binding.transientCallbackCount, 0);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(
      find.descendant(
        of: find.byType(KiramiHandwritingLogo),
        matching: find.byType(RepaintBoundary),
      ),
      findsWidgets,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('clicking the handwriting replays the animation', (tester) async {
    await tester.pumpWidget(_host());
    await tester.pumpAndSettle();
    expect(_painter(tester).animation.value, 1);

    await tester.tap(find.byType(KiramiHandwritingLogo));
    await tester.pump();
    expect(_painter(tester).animation.value, lessThan(0.2));

    await tester.pump(const Duration(milliseconds: 500));
    expect(_painter(tester).animation.value, greaterThan(0.2));
    await tester.pumpAndSettle();
    expect(_painter(tester).animation.value, 1);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('colours follow a theme change with a 220ms transition', (
    tester,
  ) async {
    final theme = ValueNotifier<ThemeData>(
      _theme(const Color(0xFFF49CB5), Brightness.dark),
    );
    addTearDown(theme.dispose);
    await tester.pumpWidget(
      ValueListenableBuilder<ThemeData>(
        valueListenable: theme,
        builder: (context, data, _) => MaterialApp(
          themeAnimationDuration: Duration.zero,
          theme: data,
          home: const Scaffold(body: Center(child: KiramiHandwritingLogo())),
        ),
      ),
    );
    await tester.pump();
    final firstScheme = theme.value.colorScheme;
    var painter = _painter(tester);
    expect(painter.main, firstScheme.onSurface);
    expect(painter.accent, firstScheme.primary);
    expect(
      painter.accentDeep,
      deriveKiramiAccentDeep(firstScheme.primary, dark: true),
    );

    theme.value = _theme(const Color(0xFF2D9CDB), Brightness.light);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    painter = _painter(tester);
    final nextScheme = theme.value.colorScheme;
    expect(painter.main, isNot(nextScheme.onSurface));
    expect(painter.accent, isNot(nextScheme.primary));

    await tester.pump(const Duration(milliseconds: 140));
    painter = _painter(tester);
    expect(painter.main, nextScheme.onSurface);
    expect(painter.accent, nextScheme.primary);
    expect(
      painter.accentDeep,
      deriveKiramiAccentDeep(nextScheme.primary, dark: false),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion renders the completed state without a ticker', (
    tester,
  ) async {
    await tester.pumpWidget(_host(reducedMotion: true));
    await tester.pump();
    expect(_painter(tester).animation.value, 1);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });
}
