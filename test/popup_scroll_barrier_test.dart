import 'package:bilipure/ui/widgets/popup_scroll_barrier.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('PopupScrollBarrier consumes wheel events over non-scroll areas', (
    tester,
  ) async {
    final outerController = ScrollController();
    addTearDown(outerController.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            controller: outerController,
            children: const [
              SizedBox(height: 400),
              Center(
                child: PopupScrollBarrier(
                  key: Key('barrier'),
                  child: SizedBox(
                    width: 240,
                    height: 220,
                    child: ColoredBox(color: Colors.black),
                  ),
                ),
              ),
              SizedBox(height: 1200),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(outerController.offset, 0);

    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(find.byKey(const Key('barrier'))),
        scrollDelta: const Offset(0, 120),
      ),
    );
    await tester.pump();
    expect(outerController.offset, 0);
  });

  testWidgets(
    'PopupScrollBarrier lets inner scrollables scroll without bubbling to page',
    (tester) async {
      final outerController = ScrollController();
      final innerController = ScrollController();
      addTearDown(outerController.dispose);
      addTearDown(innerController.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              controller: outerController,
              children: [
                const SizedBox(height: 200),
                Center(
                  child: PopupScrollBarrier(
                    child: SizedBox(
                      width: 220,
                      height: 240,
                      child: Column(
                        children: [
                          const SizedBox(
                            key: Key('barrier-header'),
                            height: 60,
                            width: double.infinity,
                            child: ColoredBox(color: Colors.blueGrey),
                          ),
                          Expanded(
                            child: ListView.builder(
                              key: const Key('barrier-inner-list'),
                              controller: innerController,
                              itemCount: 30,
                              itemBuilder: (context, index) => SizedBox(
                                height: 32,
                                child: Text('item $index'),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 1200),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      // Wheel over the non-scrollable header is swallowed at the barrier.
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(find.byKey(const Key('barrier-header'))),
          scrollDelta: const Offset(0, 120),
        ),
      );
      await tester.pump();
      expect(outerController.offset, 0);
      expect(innerController.offset, 0);

      // Wheel over the inner list scrolls only the inner list.
      final listCenter = tester.getCenter(
        find.byKey(const Key('barrier-inner-list')),
      );
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: listCenter,
          scrollDelta: const Offset(0, 200),
        ),
      );
      await tester.pump();
      expect(innerController.offset, greaterThan(0));
      expect(outerController.offset, 0);

      // Scrolling past the inner list end never leaks to the outer page.
      innerController.jumpTo(innerController.position.maxScrollExtent);
      await tester.pump();
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: listCenter,
          scrollDelta: const Offset(0, 400),
        ),
      );
      await tester.pump();
      expect(outerController.offset, 0);
      expect(tester.takeException(), isNull);
    },
  );
}
