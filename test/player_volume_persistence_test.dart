import 'package:bilipure/core/player/player_volume_persistence.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('volume writes are debounced, coalesced and flushable', (
    tester,
  ) async {
    final writes = <(double, bool)>[];
    final persistence = PlayerVolumePersistence((volume, muted) async {
      writes.add((volume, muted));
    });
    addTearDown(persistence.dispose);

    persistence.schedule(volume: 40, muted: false);
    await tester.pump(const Duration(milliseconds: 199));
    expect(writes, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(writes, [(40, false)]);

    persistence.schedule(volume: 50, muted: false);
    persistence.schedule(volume: 60, muted: false);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(writes, [(40, false), (60, false)]);

    persistence.schedule(volume: 70, muted: true);
    await persistence.flush();
    await tester.pump();
    expect(writes.last, (70, true));
  });

  testWidgets('immediate volume writes bypass the debounce', (tester) async {
    final writes = <(double, bool)>[];
    final persistence = PlayerVolumePersistence((volume, muted) async {
      writes.add((volume, muted));
    });
    addTearDown(persistence.dispose);

    persistence.schedule(volume: 0, muted: true, immediate: true);
    await tester.pump();
    expect(writes, [(0, true)]);

    persistence.schedule(volume: 80, muted: false, immediate: true);
    await tester.pump();
    expect(writes, [(0, true), (80, false)]);
  });
}
