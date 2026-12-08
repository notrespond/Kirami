import 'dart:ui' as ui;

import 'package:bilipure/ui/widgets/resize_freeze_wrapper.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  void view(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets(
    'native resize freezes layout and MediaQuery until exactly 75ms',
    (tester) async {
      view(tester, const Size(800, 600));
      final layouts = <Size>[];
      final mediaSizes = <Size>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ResizeFreezeWrapper(
            child: LayoutBuilder(
              builder: (context, constraints) {
                layouts.add(constraints.biggest);
                mediaSizes.add(MediaQuery.sizeOf(context));
                return const SizedBox.expand(key: Key('content'));
              },
            ),
          ),
        ),
      );
      expect(layouts, [const Size(800, 600)]);
      tester.view.physicalSize = const Size(1000, 700);
      await tester.pump();
      expect(
        tester.getSize(find.byType(ResizeFreezeWrapper)),
        const Size(1000, 700),
      );
      expect(
        tester.getSize(find.byKey(const Key('content'))),
        const Size(800, 600),
      );
      await tester.pump(const Duration(milliseconds: 74));
      expect(layouts, hasLength(1));
      await tester.pump(const Duration(milliseconds: 1));
      expect(layouts, [const Size(800, 600), const Size(1000, 700)]);
      expect(mediaSizes, layouts);
    },
  );

  testWidgets(
    'continuous resize commits once and preserves input, scroll and hit testing',
    (tester) async {
      view(tester, const Size(900, 700));
      var taps = 0;
      final scroll = ScrollController();
      final layouts = <Size>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ResizeFreezeWrapper(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  layouts.add(constraints.biggest);
                  return ListView(
                    controller: scroll,
                    children: [
                      const TextField(key: Key('input')),
                      TextButton(
                        onPressed: () => taps++,
                        child: const Text('点击'),
                      ),
                      const SizedBox(height: 1500),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.enterText(find.byKey(const Key('input')), '保留文字');
      final inputState = tester.state(find.byType(EditableText));
      final originalCount = layouts.length;
      for (final size in [
        const Size(1000, 710),
        const Size(1100, 720),
        const Size(800, 650),
      ]) {
        tester.view.physicalSize = size;
        await tester.pump(const Duration(milliseconds: 20));
        expect(layouts, hasLength(originalCount));
      }
      await tester.tap(find.text('点击'));
      expect(taps, 1);
      await tester.pump(const Duration(milliseconds: 54));
      expect(layouts, hasLength(originalCount));
      await tester.pump(const Duration(milliseconds: 1));
      expect(layouts.last, const Size(800, 650));
      expect(layouts, hasLength(originalCount + 1));
      expect(tester.state(find.byType(EditableText)), same(inputState));
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        '保留文字',
      );
      scroll.jumpTo(240);
      await tester.pump();
      tester.view.physicalSize = const Size(1000, 750);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(scroll.offset, 240);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      scroll.dispose();
    },
  );

  testWidgets('keyboard insets do not freeze non-window layout changes', (
    tester,
  ) async {
    view(tester, const Size(800, 600));
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ResizeFreezeWrapper(
            child: SizedBox.expand(key: Key('content')),
          ),
        ),
      ),
    );
    tester.view.viewInsets = FakeViewPadding(bottom: 200);
    await tester.pump();
    expect(
      tester.getSize(find.byKey(const Key('content'))),
      const Size(800, 400),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'growing viewport paints surface background outside frozen subtree',
    (tester) async {
      view(tester, const Size(400, 300));
      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          home: RepaintBoundary(
            key: boundaryKey,
            child: const ResizeFreezeWrapper(
              backgroundColor: Color(0xff2468ac),
              child: ColoredBox(color: Color(0xff11aa22)),
            ),
          ),
        ),
      );
      tester.view.physicalSize = const Size(600, 300);
      await tester.pump();
      final boundary =
          boundaryKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        final bytes = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!.buffer.asUint8List();
        final offset = (100 * image.width + 500) * 4;
        expect(bytes.sublist(offset, offset + 4), [0x24, 0x68, 0xac, 0xff]);
        image.dispose();
      });
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
    },
  );
}
