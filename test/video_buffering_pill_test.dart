import 'dart:math' as math;

import 'package:bilipure/ui/widgets/video_buffering_pill.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _ArcSample {
  const _ArcSample(this.start, this.sweep);
  final double start;
  final double sweep;
}

class _RecordingCanvas implements Canvas {
  final arcs = <_ArcSample>[];

  @override
  void drawArc(
    Rect rect,
    double startAngle,
    double sweepAngle,
    bool useCenter,
    Paint paint,
  ) {
    arcs.add(_ArcSample(startAngle, sweepAngle));
  }

  @override
  void drawCircle(Offset c, double radius, Paint paint) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

double _positiveAngleDiff(double from, double to) {
  const tau = 2 * math.pi;
  var delta = (to - from) % tau;
  if (delta < 0) delta += tau;
  return delta;
}

void main() {
  testWidgets('ElasticArcLoader rotates continuously without seam jump', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: ElasticArcLoader(
              size: 40,
              strokeWidth: 3,
              color: Colors.white,
            ),
          ),
        ),
      ),
    );

    CustomPaint loaderPaint() => tester.widget<CustomPaint>(
      find.descendant(
        of: find.byType(ElasticArcLoader),
        matching: find.byType(CustomPaint),
      ),
    );

    final samples = <_ArcSample>[];
    // Sample every 5ms across 1720ms (> 1 full 1650ms cycle) to cover seam wrap.
    for (var elapsed = 0; elapsed <= 1720; elapsed += 5) {
      final canvas = _RecordingCanvas();
      loaderPaint().painter!.paint(canvas, const Size(40, 40));
      final activeArc = canvas.arcs.firstWhere(
        (arc) => arc.sweep < 2 * math.pi - 0.1,
      );
      samples.add(activeArc);
      await tester.pump(const Duration(milliseconds: 5));
    }

    for (var i = 1; i < samples.length; i++) {
      final prev = samples[i - 1];
      final curr = samples[i];
      final tailStep = _positiveAngleDiff(prev.start, curr.start);
      final headStep = _positiveAngleDiff(
        prev.start + prev.sweep,
        curr.start + curr.sweep,
      );
      // Forward angular advance per 5ms step must remain smooth (< ~5 deg).
      expect(
        tailStep,
        inInclusiveRange(0.0, 0.10),
        reason: 'tail angle jumped at step $i ($tailStep rad)',
      );
      expect(
        headStep,
        inInclusiveRange(0.0, 0.10),
        reason: 'head angle jumped at step $i ($headStep rad)',
      );
    }
    expect(tester.takeException(), isNull);
  });
}
