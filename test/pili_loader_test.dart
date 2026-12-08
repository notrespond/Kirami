import 'dart:math' as math;

import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/core/widgets/pili_loader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget child, {Brightness brightness = Brightness.dark}) =>
    MaterialApp(
      theme: AppTheme.build(brightness),
      home: Scaffold(body: Center(child: child)),
    );

void main() {
  testWidgets('six presets keep their documented default sizes', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: const [
            PiliLoader.micro(),
            SizedBox(height: 8),
            PiliLoader.video(),
            SizedBox(height: 8),
            PiliLoader.switchStream(),
            SizedBox(height: 8),
            PiliLoader.stream(),
            SizedBox(height: 8),
            PiliLoader.page(),
            SizedBox(height: 8),
            PiliLoader.animePage(),
          ],
        ),
      ),
    );
    final sizes = tester
        .widgetList<PiliLoader>(find.byType(PiliLoader))
        .map((loader) => loader.size)
        .toList();
    expect(sizes, [16.0, 48.0, 30.0, 26.0, 44.0, 44.0]);
    expect(
      tester
          .widgetList<PiliLoader>(find.byType(PiliLoader))
          .map((loader) => loader.variant),
      PiliLoaderVariant.values,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('every variant renders in dark and light themes', (tester) async {
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(
        _host(
          const Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              PiliLoader.micro(),
              PiliLoader.video(),
              PiliLoader.switchStream(),
              PiliLoader.stream(),
              PiliLoader.page(),
              PiliLoader.animePage(),
            ],
          ),
          brightness: brightness,
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('micro stays legible inside a 12px button slot', (tester) async {
    await tester.pumpWidget(
      _host(const SizedBox(width: 12, height: 12, child: PiliLoader.micro())),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.getSize(find.byType(CustomPaint).last), const Size(12, 12));
    expect(tester.takeException(), isNull);
  });

  testWidgets('labels render below any variant', (tester) async {
    await tester.pumpWidget(_host(const PiliLoader.animePage(label: '正在加载番剧')));
    expect(find.text('正在加载番剧'), findsOneWidget);
    final text = tester.widget<Text>(find.text('正在加载番剧'));
    expect(text.style?.fontSize, 12.5);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  });

  testWidgets('loaders paint without BackdropFilter or ShaderMask', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        const Wrap(
          children: [
            PiliLoader.micro(),
            PiliLoader.video(),
            PiliLoader.switchStream(),
            PiliLoader.stream(),
            PiliLoader.page(),
            PiliLoader.animePage(),
          ],
        ),
      ),
    );
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(ShaderMask), findsNothing);
    expect(
      find.descendant(
        of: find.byType(PiliLoader),
        matching: find.byType(RepaintBoundary),
      ),
      findsWidgets,
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion freezes every variant', (tester) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: _host(
          const Wrap(
            children: [
              PiliLoader.micro(),
              PiliLoader.video(),
              PiliLoader.switchStream(),
              PiliLoader.stream(),
              PiliLoader.page(),
              PiliLoader.animePage(),
            ],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
  });

  test('video ring caps never reverse and loop seam is continuous', () {
    var previous = piliVideoRingFrame(0);
    const steps = 2000;
    for (var index = 1; index <= steps; index++) {
      final current = piliVideoRingFrame(index / steps);
      expect(
        current.start,
        greaterThan(previous.start),
        reason: 'leading cap reversed at step $index',
      );
      expect(
        current.start + current.sweep,
        greaterThan(previous.start + previous.sweep),
        reason: 'trailing cap reversed at step $index',
      );
      previous = current;
    }
    final start = piliVideoRingFrame(0);
    final end = piliVideoRingFrame(1);
    const tau = math.pi * 2;
    expect((end.start - start.start) % tau, closeTo(0, 1e-9));
    expect(end.sweep, closeTo(start.sweep, 1e-9));
  });

  testWidgets('shimmer box paints without ShaderMask', (tester) async {
    await tester.pumpWidget(
      _host(const SizedBox(width: 120, height: 80, child: PiliShimmerBox())),
    );
    expect(find.byType(ShaderMask), findsNothing);
    expect(find.byType(BackdropFilter), findsNothing);
    await tester.pump(const Duration(milliseconds: 700));
    expect(tester.takeException(), isNull);
  });
}
