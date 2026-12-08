import 'package:bilipure/ui/widgets/morphing_avatar.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host({required bool active}) {
  return MaterialApp(
    home: Scaffold(
      body: Center(
        child: MorphingAvatar(account: null, size: 40, active: active),
      ),
    ),
  );
}

void main() {
  testWidgets('avatar rewards active state with a squircle and ring', (
    tester,
  ) async {
    await tester.pumpWidget(_host(active: false));
    await tester.pumpAndSettle();

    ClipRRect clip() => tester.widget<ClipRRect>(
      find.byKey(const Key('morphing-avatar-clip')),
    );
    expect(
      (clip().borderRadius as BorderRadius).topLeft.x,
      closeTo(20, 0.01),
    );
    expect(
      tester
          .widget<AnimatedOpacity>(
            find.byKey(const Key('morphing-avatar-ring')),
          )
          .opacity,
      0,
    );

    await tester.pumpWidget(_host(active: true));
    await tester.pumpAndSettle();
    expect(
      (clip().borderRadius as BorderRadius).topLeft.x,
      closeTo(12, 0.01),
    );
    expect(
      tester
          .widget<AnimatedOpacity>(
            find.byKey(const Key('morphing-avatar-ring')),
          )
          .opacity,
      1,
    );
  });

  testWidgets('hover also morphs the avatar without an active ring', (
    tester,
  ) async {
    await tester.pumpWidget(_host(active: false));
    await tester.pumpAndSettle();
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await tester.pump();
    await gesture.moveTo(tester.getCenter(find.byType(MorphingAvatar)));
    await tester.pumpAndSettle();

    final clip = tester.widget<ClipRRect>(
      find.byKey(const Key('morphing-avatar-clip')),
    );
    expect(
      (clip.borderRadius as BorderRadius).topLeft.x,
      closeTo(12, 0.01),
    );
    expect(
      tester
          .widget<AnimatedOpacity>(
            find.byKey(const Key('morphing-avatar-ring')),
          )
          .opacity,
      0,
    );
  });
}
