import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/features/settings/widgets/pili_about_hero.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host({Brightness brightness = Brightness.dark}) => MaterialApp(
  theme: AppTheme.build(brightness),
  home: Scaffold(
    body: Center(
      child: SizedBox(
        width: 780,
        child: PiliAboutHero(version: '0.1.0', outputDriver: 'gpu'),
      ),
    ),
  ),
);

double _logoScale(WidgetTester tester) {
  final transform = tester.widget<Transform>(
    find.byKey(const Key('pili-about-logo-scale')),
  );
  return transform.transform.entry(0, 0);
}

void main() {
  setUp(PiliAboutHero.resetIntroForTests);

  testWidgets('first entry plays the intro and then settles', (tester) async {
    await tester.pumpWidget(_host());
    await tester.pump();
    final initial = _logoScale(tester);
    expect(initial, lessThan(0.9));

    await tester.pump(const Duration(milliseconds: 500));
    expect(_logoScale(tester), greaterThan(initial));

    await tester.pumpAndSettle();
    expect(_logoScale(tester), closeTo(1, 0.01));
    expect(find.byKey(const Key('kirami-handwriting')), findsOneWidget);
    expect(find.text('v0.1.0'), findsOneWidget);
    expect(find.text('纯净、轻量的桌面端二次元影音客户端'), findsOneWidget);
    expect(find.textContaining('Flutter · libmpv · Anime4K'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('switching away and back keeps the completed state', (
    tester,
  ) async {
    final show = ValueNotifier(true);
    addTearDown(show.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(Brightness.dark),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 780,
              child: ValueListenableBuilder<bool>(
                valueListenable: show,
                builder: (context, visible, _) => visible
                    ? const PiliAboutHero(version: '0.1.0', outputDriver: 'gpu')
                    : const Text('hidden'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_logoScale(tester), closeTo(1, 0.01));

    show.value = false;
    await tester.pump();
    expect(find.byKey(const Key('pili-about-hero')), findsNothing);

    show.value = true;
    await tester.pump();
    await tester.pumpAndSettle();
    expect(_logoScale(tester), closeTo(1, 0.01));
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping the logo replays the intro', (tester) async {
    await tester.pumpWidget(_host());
    await tester.pumpAndSettle();
    expect(_logoScale(tester), closeTo(1, 0.01));

    await tester.tap(find.byKey(const Key('pili-about-logo')));
    await tester.pump();
    expect(_logoScale(tester), lessThan(0.95));

    await tester.pump(const Duration(milliseconds: 500));
    expect(_logoScale(tester), greaterThan(0.8));
    await tester.pumpAndSettle();
    expect(_logoScale(tester), closeTo(1, 0.01));
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion shows the completed state', (tester) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: _host(),
      ),
    );
    await tester.pump();
    expect(_logoScale(tester), closeTo(1, 0.01));
    expect(find.text('v0.1.0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
