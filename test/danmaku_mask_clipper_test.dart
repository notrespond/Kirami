import 'package:bilipure/core/player/danmaku_mask_parser.dart';
import 'package:bilipure/ui/widgets/danmaku_mask_clipper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const String _svg = '''
<svg viewBox="0 0 180 320" width="180" height="320">
<g transform="translate(0,320) scale(0.1,-0.1)">
<path d="M0 0 l1800 0 0 3200 -1800 0 0 -3200z m600 1000 l600 0 0 1200 -600 0 0 -1200z"/>
</g>
</svg>
''';

class _ProbeChild extends StatefulWidget {
  const _ProbeChild({super.key});

  @override
  State<_ProbeChild> createState() => _ProbeChildState();
}

class _ProbeChildState extends State<_ProbeChild> {
  @override
  Widget build(BuildContext context) =>
      const ColoredBox(color: Color(0xFFFF0000));
}

void main() {
  testWidgets(
    'mask layer keeps the child mounted across active/frame/feather toggles',
    (tester) async {
      final frame = WebmaskParser.parseSvgMask(_svg, ptsMs: 0)!;
      final notifier = ValueNotifier<DanmakuMaskFrame?>(frame);
      addTearDown(notifier.dispose);
      final childKey = GlobalKey<_ProbeChildState>();

      Widget build({required bool enabled, required bool feather}) {
        return Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: DanmakuMaskClipLayer(
              enabled: enabled,
              feather: feather,
              frameListenable: notifier,
              sourceWidth: 1080,
              sourceHeight: 1920,
              child: SizedBox(
                width: 180,
                height: 320,
                child: _ProbeChild(key: childKey),
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(build(enabled: false, feather: false));
      final state = childKey.currentState;
      expect(state, isNotNull);

      await tester.pumpWidget(build(enabled: true, feather: false));
      await tester.pump();
      expect(identical(state, childKey.currentState), isTrue);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(build(enabled: true, feather: true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(identical(state, childKey.currentState), isTrue);
      expect(tester.takeException(), isNull);

      // A new mask frame updates the cached mask without recreating the child.
      notifier.value = WebmaskParser.parseSvgMask(_svg, ptsMs: 33);
      await tester.pump();
      expect(identical(state, childKey.currentState), isTrue);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(build(enabled: true, feather: false));
      await tester.pump();
      expect(identical(state, childKey.currentState), isTrue);

      await tester.pumpWidget(build(enabled: true, feather: true));
      await tester.pump();
      expect(identical(state, childKey.currentState), isTrue);

      // Unmount while feathering is active: pending mask images are released.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
    },
  );
}
