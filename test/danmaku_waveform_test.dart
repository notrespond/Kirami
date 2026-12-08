import 'package:bilipure/ui/widgets/danmaku_waveform.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('danmakuDensityAt matches a linear scan around the window', () {
    final times = [
      for (var i = 0; i < 1000; i++) Duration(milliseconds: i * 10),
    ];
    const duration = Duration(seconds: 10);
    final window = duration.inMilliseconds / 160;
    for (final position in [
      Duration.zero,
      const Duration(seconds: 5),
      const Duration(milliseconds: 9990),
    ]) {
      final expected = times
          .where(
            (time) =>
                (time.inMilliseconds - position.inMilliseconds).abs() <= window,
          )
          .length;
      expect(
        danmakuDensityAt(times, duration, position),
        expected.toDouble(),
        reason: 'position=$position',
      );
    }
  });

  test('danmakuDensityAt handles empty input and invalid duration', () {
    expect(
      danmakuDensityAt(const [], const Duration(seconds: 10), Duration.zero),
      0,
    );
    expect(
      danmakuDensityAt(
        const [Duration(seconds: 1)],
        Duration.zero,
        const Duration(seconds: 1),
      ),
      0,
    );
  });

  testWidgets('DanmakuWaveform separates static waveform RepaintBoundary and playhead cleanly', (
    tester,
  ) async {
    final times = [
      for (var i = 0; i < 400; i++) Duration(milliseconds: i * 25),
    ];
    Widget buildWave(double progress) => MaterialApp(
      home: SizedBox(
        width: 320,
        height: 20,
        child: DanmakuWaveform(
          times: times,
          duration: const Duration(seconds: 10),
          progress: progress,
          color: Colors.tealAccent,
        ),
      ),
    );

    await tester.pumpWidget(buildWave(0.15));
    await tester.pump();
    expect(find.byType(RepaintBoundary), findsWidgets);

    await tester.pumpWidget(buildWave(0.65));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
