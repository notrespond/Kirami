import 'package:bilipure/ui/widgets/kirami_refresh_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host({required bool loading, VoidCallback? onPressed}) {
  return MaterialApp(
    home: Scaffold(
      body: Center(
        child: KiramiRefreshButton(
          loading: loading,
          onPressed: onPressed ?? () {},
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('refresh turns forward and never reverses on stop', (
    tester,
  ) async {
    await tester.pumpWidget(_host(loading: true));
    await tester.pump(const Duration(milliseconds: 250));
    final rotation = find.descendant(
      of: find.byType(KiramiRefreshButton),
      matching: find.byType(RotationTransition),
    );
    final beforeStop = tester
        .widget<RotationTransition>(rotation)
        .turns
        .value;
    expect(beforeStop, greaterThan(0));

    await tester.pumpWidget(_host(loading: false));
    await tester.pump(const Duration(milliseconds: 16));
    final afterStop = tester
        .widget<RotationTransition>(rotation)
        .turns
        .value;
    expect(afterStop, greaterThanOrEqualTo(beforeStop));

    await tester.pumpAndSettle();
    expect(tester.widget<RotationTransition>(rotation).turns.value, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('loading stays readable and blocks repeated taps', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(_host(loading: false, onPressed: () => taps++));
    final cs = Theme.of(
      tester.element(find.byType(KiramiRefreshButton)),
    ).colorScheme;
    final surface = tester.widget<AnimatedContainer>(
      find.byKey(const Key('kirami-refresh-surface')),
    );
    expect(
      (surface.decoration! as BoxDecoration).color,
      cs.onSurface.withValues(alpha: 0.06),
    );
    expect(find.text('换一换'), findsOneWidget);

    await tester.pumpWidget(_host(loading: true, onPressed: () => taps++));
    await tester.pump(const Duration(milliseconds: 16));
    final loadingSurface = tester.widget<AnimatedContainer>(
      find.byKey(const Key('kirami-refresh-surface')),
    );
    expect(
      (loadingSurface.decoration! as BoxDecoration).color,
      cs.primary.withValues(alpha: 0.12),
    );
    expect(
      tester.widget<Text>(find.text('换一换')).style?.color,
      cs.onSurface.withValues(alpha: 0.85),
    );
    expect(
      tester.widget<Icon>(find.byIcon(Icons.refresh_rounded)).color,
      cs.primary,
    );

    await tester.tap(find.byType(KiramiRefreshButton));
    await tester.pump();
    expect(taps, 0);
    expect(tester.takeException(), isNull);
  });
}
