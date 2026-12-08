import 'dart:ui' as ui;

import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:canvas_danmaku/scroll_danmaku_painter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<DanmakuController<String>> _pumpScreen(
  WidgetTester tester, {
  DanmakuOption? option,
}) async {
  late DanmakuController<String> controller;
  await tester.pumpWidget(
    MaterialApp(
      home: SizedBox(
        width: 320,
        height: 180,
        child: DanmakuScreen<String>(
          option:
              option ??
              const DanmakuOption(
                fontSize: 18,
                area: 1,
                safeArea: true,
                opacity: 0.85,
              ),
          createdController: (value) => controller = value,
        ),
      ),
    ),
  );
  await tester.pump();
  return controller;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('danmaku added before the first layout does not throw', (
    tester,
  ) async {
    late DanmakuController<String> controller;
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 320,
          height: 180,
          child: DanmakuScreen<String>(
            option: const DanmakuOption(fontSize: 18, area: 0.85),
            createdController: (value) {
              controller = value;
              // This mirrors LiveSession replaying a pre-mount backlog inside
              // DanmakuScreen.initState: the tracks are not calculated yet.
              controller.addDanmaku(DanmakuContentItem('early'));
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    controller.addDanmaku(DanmakuContentItem('after layout'));
    await tester.pump();
    expect(controller.scrollDanmaku, isNotEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('area shrink prunes in-flight items outside the new track', (
    tester,
  ) async {
    var option = const DanmakuOption(
      fontSize: 18,
      area: 1,
      safeArea: true,
      opacity: 0.85,
    );
    final controller = await _pumpScreen(tester, option: option);
    for (var i = 0; i < 12; i++) {
      controller.addDanmaku(DanmakuContentItem('弹幕$i'));
    }
    await tester.pump(const Duration(milliseconds: 16));
    expect(controller.scrollDanmaku.length, greaterThan(1));

    option = option.copyWith(area: 0.25);
    controller.updateOption(option);
    await tester.pump();
    expect(controller.scrollDanmaku, isNotEmpty);
    expect(
      controller.scrollDanmaku.every(
        (item) => item.yPosition < controller.viewHeight * 0.25,
      ),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('safe area keeps bottom danmaku above 82% and scroll in 82%', (
    tester,
  ) async {
    final controller = await _pumpScreen(tester);
    controller.addDanmaku(
      DanmakuContentItem('底部', type: DanmakuItemType.bottom),
    );
    controller.addDanmaku(DanmakuContentItem('滚动'));
    await tester.pump(const Duration(milliseconds: 16));
    final bottom = controller.staticDanmaku.single;
    expect(
      bottom.yPosition,
      greaterThanOrEqualTo(controller.viewHeight * 0.18 - 0.01),
    );
    final scroll = controller.scrollDanmaku.single;
    expect(scroll.yPosition, lessThan(controller.viewHeight * 0.82));
    expect(tester.takeException(), isNull);
  });

  testWidgets('font size change invalidates the cached bitmap and resizes', (
    tester,
  ) async {
    var option = const DanmakuOption(
      fontSize: 18,
      area: 1,
      safeArea: true,
      opacity: 0.85,
    );
    final controller = await _pumpScreen(tester, option: option);
    controller.addDanmaku(DanmakuContentItem('字号'));
    await tester.pump(const Duration(milliseconds: 16));
    final item = controller.scrollDanmaku.single;
    final originalWidth = item.width;
    expect(item.image, isNotNull);

    option = option.copyWith(fontSize: 22);
    controller.updateOption(option);
    await tester.pump(const Duration(milliseconds: 16));
    expect(item.width, greaterThan(originalWidth));
    expect(tester.takeException(), isNull);
  });

  testWidgets('opacity change updates the existing layer immediately', (
    tester,
  ) async {
    var option = const DanmakuOption(
      fontSize: 18,
      area: 1,
      safeArea: true,
      opacity: 0.85,
    );
    final controller = await _pumpScreen(tester, option: option);
    controller.addDanmaku(DanmakuContentItem('透明度'));
    await tester.pump(const Duration(milliseconds: 16));

    option = option.copyWith(opacity: 0.2);
    controller.updateOption(option);
    await tester.pump();
    final paint = tester.widget<CustomPaint>(
      find
          .byWidgetPredicate(
            (widget) =>
                widget is CustomPaint && widget.painter is ScrollDanmakuPainter,
          )
          .first,
    );
    final painter = paint.painter! as ScrollDanmakuPainter;
    expect(painter.opacity, closeTo(0.2, 0.001));
    expect(tester.takeException(), isNull);
  });

  testWidgets('removeWhere removes matching in-flight items immediately', (
    tester,
  ) async {
    final controller = await _pumpScreen(tester);
    controller.addDanmaku(DanmakuContentItem('保留'));
    controller.addDanmaku(DanmakuContentItem('屏蔽'));
    await tester.pump(const Duration(milliseconds: 16));
    expect(controller.scrollDanmaku.length, 2);

    controller.removeWhere((content) => content.text == '屏蔽');
    await tester.pump();
    expect(controller.scrollDanmaku.length, 1);
    expect(controller.scrollDanmaku.single.content.text, '保留');
    expect(tester.takeException(), isNull);
  });

  testWidgets('turning safe area on moves existing bottom danmaku upwards', (
    tester,
  ) async {
    var option = const DanmakuOption(
      fontSize: 18,
      area: 1,
      safeArea: false,
      opacity: 0.85,
    );
    final controller = await _pumpScreen(tester, option: option);
    controller.addDanmaku(
      DanmakuContentItem('底部', type: DanmakuItemType.bottom),
    );
    await tester.pump(const Duration(milliseconds: 16));
    final bottom = controller.staticDanmaku.single;
    final before = bottom.yPosition;

    option = option.copyWith(safeArea: true);
    controller.updateOption(option);
    await tester.pump();
    expect(bottom.yPosition, greaterThan(before));
    expect(
      bottom.yPosition,
      greaterThanOrEqualTo(controller.viewHeight * 0.18 - 0.01),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('screen caps simultaneous comments at 80', (tester) async {
    const option = DanmakuOption(
      fontSize: 18,
      area: 1,
      safeArea: true,
      opacity: 0.85,
      massiveMode: true,
    );
    final controller = await _pumpScreen(tester, option: option);
    for (var i = 0; i < 200; i++) {
      controller.addDanmaku(DanmakuContentItem('弹幕$i'));
    }
    // The engine rasterizes at most three new comments per frame.
    for (var frame = 0; frame < 40; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final total =
        controller.scrollDanmaku.length +
        controller.staticDanmaku.length +
        controller.specialDanmaku.length;
    expect(total, 80);
    expect(tester.takeException(), isNull);
  });

  test('scroll painter clamps a stalled frame to 50ms', () async {
    final item = DanmakuItem<String>(
      content: DanmakuContentItem('位移'),
      width: 100,
      height: 20,
      xPosition: 320,
    );
    final recorder = ui.PictureRecorder();
    final sourceCanvas = Canvas(recorder);
    sourceCanvas.drawRect(
      const Rect.fromLTWH(0, 0, 1, 1),
      Paint()..color = Colors.white,
    );
    final sourcePicture = recorder.endRecording();
    final image = await sourcePicture.toImage(1, 1);
    sourcePicture.dispose();
    item.image = image;

    ScrollDanmakuPainter painterAt(int tick) => ScrollDanmakuPainter(
      length: 1,
      danmakuItems: [item],
      durationInMilliseconds: 10000,
      fontSize: 18,
      fontWeight: 4,
      strokeWidth: 1.5,
      devicePixelRatio: 1,
      running: true,
      tick: tick,
    );

    void paintAt(int tick) {
      final pictureRecorder = ui.PictureRecorder();
      final canvas = Canvas(pictureRecorder);
      painterAt(tick).paint(canvas, const Size(320, 180));
      pictureRecorder.endRecording().dispose();
    }

    paintAt(0);
    final start = item.xPosition;
    paintAt(1000);
    final moved = start - item.xPosition;
    expect(moved, closeTo(50 / 10000 * 420, 0.01));
    image.dispose();
  });

  testWidgets('DanmakuImageDisposer schedules frames and drains queued images while paused/cleared', (
    tester,
  ) async {
    final controller = await _pumpScreen(tester);
    for (var i = 0; i < 8; i++) {
      controller.addDanmaku(DanmakuContentItem('清理弹幕$i'));
    }
    for (var frame = 0; frame < 5; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    controller.pause();
    final baselineDisposed = DanmakuImageDisposer.totalDisposed;
    final baselineEnqueued = DanmakuImageDisposer.totalEnqueued;
    controller.clear();

    expect(DanmakuImageDisposer.totalEnqueued, greaterThan(baselineEnqueued));
    // Two scheduled post-frame callbacks must drain without needing an external ticker.
    await tester.pump();
    await tester.pump();
    expect(DanmakuImageDisposer.pendingCount, 0);
    expect(DanmakuImageDisposer.inFlightCount, 0);
    expect(DanmakuImageDisposer.totalDisposed, greaterThan(baselineDisposed));
    expect(tester.takeException(), isNull);
  });

  testWidgets('saturated non-massive scroll tracks fast-reject without starving selfSend', (
    tester,
  ) async {
    const option = DanmakuOption(
      fontSize: 18,
      area: 1,
      safeArea: true,
      opacity: 0.85,
      massiveMode: false,
    );
    final controller = await _pumpScreen(tester, option: option);
    for (var i = 0; i < 40; i++) {
      controller.addDanmaku(DanmakuContentItem('饱和长弹幕测试内容 #$i'));
    }
    for (var frame = 0; frame < 15; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final saturatedCount = controller.scrollDanmaku.length;
    expect(saturatedCount, lessThan(20));

    controller.addDanmaku(DanmakuContentItem('我自己的弹幕', selfSend: true));
    await tester.pump(const Duration(milliseconds: 16));
    expect(
      controller.scrollDanmaku.any((item) => item.content.text == '我自己的弹幕'),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('LRU bitmap cache reuses identical textures and safely disposes on eviction/clear', (
    tester,
  ) async {
    var option = const DanmakuOption(
      fontSize: 18,
      area: 1,
      safeArea: true,
      opacity: 0.85,
      massiveMode: true,
    );
    final controller = await _pumpScreen(tester, option: option);
    controller.addDanmaku(DanmakuContentItem('复读机666'));
    controller.addDanmaku(DanmakuContentItem('复读机666'));
    await tester.pump(const Duration(milliseconds: 16));
    expect(controller.scrollDanmaku.length, 2);
    expect(
      identical(
        controller.scrollDanmaku[0].image,
        controller.scrollDanmaku[1].image,
      ),
      isTrue,
    );

    // Push >128 distinct keys so the LRU cache evicts earlier entries while
    // active on-screen items still keep their textures alive safely.
    for (var i = 0; i < 140; i++) {
      controller.addDanmaku(DanmakuContentItem('唯一淘汰弹幕 #$i'));
      if (i % 20 == 0) {
        controller.clear();
        await tester.pump(const Duration(milliseconds: 16));
      }
    }
    await tester.pump(const Duration(milliseconds: 16));

    // Re-updating typography/shadow clears the cache safely with zero race.
    option = option.copyWith(fontSize: 22, shadowBlurRadius: 0);
    controller.updateOption(option);
    await tester.pump(const Duration(milliseconds: 16));

    controller.pause();
    final disposedBefore = DanmakuImageDisposer.totalDisposed;
    controller.clear();
    await tester.pump();
    await tester.pump();
    expect(DanmakuImageDisposer.pendingCount, 0);
    expect(DanmakuImageDisposer.inFlightCount, 0);
    expect(DanmakuImageDisposer.totalDisposed, greaterThanOrEqualTo(disposedBefore));
    expect(tester.takeException(), isNull);
  });

  testWidgets('special danmaku animates smoothly on isolated special ticker', (
    tester,
  ) async {
    final controller = await _pumpScreen(tester);
    controller.addDanmaku(
      SpecialDanmakuContentItem(
        '高级弹幕',
        duration: 400,
        color: Colors.white,
        fontSize: 18,
        translateXTween: Tween<double>(begin: 0.1, end: 0.8),
        translateYTween: Tween<double>(begin: 0.2, end: 0.5),
      )..rect = Rect.zero,
    );
    for (var frame = 0; frame < 5; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(controller.specialDanmaku.length, 1);

    for (var frame = 0; frame < 35; frame++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(controller.specialDanmaku, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
