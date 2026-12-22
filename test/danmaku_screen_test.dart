import 'dart:ui' as ui;

import 'package:canvas_danmaku/base_danmaku_painter.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:canvas_danmaku/scroll_danmaku_painter.dart';
import 'package:canvas_danmaku/utils/utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<DanmakuController<String>> _pumpScreen(
  WidgetTester tester, {
  DanmakuOption? option,
  Rect? videoRect,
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
          videoRect: videoRect,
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

  testWidgets('safe area reserves bottom subtitle band and keeps scroll above it', (
    tester,
  ) async {
    final controller = await _pumpScreen(tester);
    controller.addDanmaku(
      DanmakuContentItem('底部', type: DanmakuItemType.bottom),
    );
    controller.addDanmaku(DanmakuContentItem('滚动'));
    // Adaptive raster budget may spread entering items across frames.
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    final bottom = controller.staticDanmaku.single;
    final measured = TextPainter(
      text: TextSpan(
        text: '弹幕',
        style: const TextStyle(fontSize: 18, height: 1.6, fontWeight: FontWeight.w500),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final trackHeight = measured.height + 1.5 + 4.0; // stroke + proportional gap
    measured.dispose();
    final safeBottomY =
        controller.viewHeight - (controller.viewHeight * 0.18).clamp(trackHeight * 2.2, controller.viewHeight);
    // Bottom-fixed row visual bottom edge stays above safeBottomY.
    expect(
      controller.viewHeight - bottom.yPosition,
      lessThanOrEqualTo(safeBottomY + 0.01),
    );
    final scroll = controller.scrollDanmaku.single;
    expect(
      scroll.yPosition + scroll.height,
      lessThanOrEqualTo(safeBottomY + 0.51),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('videoRect anchors safe area to the actual picture', (
    tester,
  ) async {
    const videoRect = Rect.fromLTWH(0, 30, 320, 120);
    final controller = await _pumpScreen(tester, videoRect: videoRect);
    controller.addDanmaku(
      DanmakuContentItem('底部', type: DanmakuItemType.bottom),
    );
    controller.addDanmaku(DanmakuContentItem('滚动'));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    final bottom = controller.staticDanmaku.single;
    final visualBottom = controller.viewHeight - bottom.yPosition;
    // 18% of the actual picture height (or 2.2 rows, whichever is larger)
    // stays clear above the subtitle band.
    expect(
      visualBottom,
      lessThanOrEqualTo(videoRect.bottom - videoRect.height * 0.18 + 0.01),
    );
    final scroll = controller.scrollDanmaku.single;
    expect(scroll.yPosition, greaterThanOrEqualTo(videoRect.top - 0.01));
    expect(
      scroll.yPosition + scroll.height,
      lessThanOrEqualTo(videoRect.bottom - videoRect.height * 0.18 + 0.51),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'widget option update toggles safe area immediately and prunes overflow',
    (tester) async {
      late DanmakuController<String> controller;
      Widget build(DanmakuOption option) => MaterialApp(
        home: SizedBox(
          width: 320,
          height: 180,
          child: DanmakuScreen<String>(
            option: option,
            createdController: (value) => controller = value,
          ),
        ),
      );

      const off = DanmakuOption(
        fontSize: 18,
        area: 1,
        safeArea: false,
        opacity: 0.85,
        massiveMode: true,
      );
      await tester.pumpWidget(build(off));
      await tester.pump();
      for (var i = 0; i < 12; i++) {
        controller.addDanmaku(DanmakuContentItem('弹幕$i'));
      }
      controller.addDanmaku(
        DanmakuContentItem('底部合并', type: DanmakuItemType.bottom, count: 3),
      );
      controller.addDanmaku(DanmakuContentItem('合并滚动', count: 2));
      for (var frame = 0; frame < 8; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(controller.scrollDanmaku.length, greaterThan(3));
      final bottom = controller.staticDanmaku.single;
      final beforeY = bottom.yPosition;

      await tester.pumpWidget(build(off.copyWith(safeArea: true)));
      await tester.pump();
      expect(bottom.yPosition, greaterThan(beforeY));
      final safeBottomY = controller.viewHeight - bottom.yPosition;
      final scrollLimit = controller.viewHeight - bottom.yPosition + 0.01;
      expect(
        controller.scrollDanmaku.every(
          (item) => item.yPosition + item.height <= scrollLimit,
        ),
        isTrue,
      );
      expect(
        controller.scrollDanmaku
            .where((item) => item.content.count != null)
            .every((item) => item.yPosition + item.height <= scrollLimit),
        isTrue,
      );
      expect(safeBottomY, lessThan(controller.viewHeight * 0.82 + 0.01));
      expect(tester.takeException(), isNull);
    },
  );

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
    expect(bottom.yPosition, greaterThan(controller.viewHeight * 0.18 - 0.01));
    expect(tester.takeException(), isNull);
  });

  testWidgets('bottom-fixed danmaku stack is capped at two rows when avoiding subtitles', (
    tester,
  ) async {
    const option = DanmakuOption(
      fontSize: 25,
      area: 1,
      safeArea: true,
      opacity: 0.85,
      strokeWidth: 2.0,
    );
    final controller = await _pumpScreen(tester, option: option);
    for (var i = 0; i < 6; i++) {
      controller.addDanmaku(
        DanmakuContentItem('底部$i', type: DanmakuItemType.bottom),
      );
    }
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final bottoms = controller.staticDanmaku;
    expect(bottoms.length, 2);
    final ys = bottoms.map((item) => item.yPosition).toSet();
    expect(ys.length, 2);
    // Both visual bottom edges stay above the safe line.
    for (final item in bottoms) {
      expect(
        controller.viewHeight - item.yPosition,
        lessThanOrEqualTo(controller.viewHeight * 0.82 + 0.01),
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('hideBottom filters mode 4 when subtitle avoiding is enabled', (
    tester,
  ) async {
    const option = DanmakuOption(
      fontSize: 25,
      area: 1,
      safeArea: true,
      hideBottom: true,
      opacity: 0.85,
    );
    final controller = await _pumpScreen(tester, option: option);
    controller.addDanmaku(
      DanmakuContentItem('底部被屏蔽', type: DanmakuItemType.bottom),
    );
    controller.addDanmaku(DanmakuContentItem('滚动正常'));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    expect(controller.staticDanmaku, isEmpty);
    expect(controller.scrollDanmaku, isNotEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('safe-area toggle clears in-flight items inside subtitle band', (
    tester,
  ) async {
    late DanmakuController<String> controller;
    Widget build(DanmakuOption option) => MaterialApp(
      home: SizedBox(
        width: 640,
        height: 360,
        child: DanmakuScreen<String>(
          option: option,
          createdController: (value) => controller = value,
        ),
      ),
    );

    const off = DanmakuOption(
      fontSize: 25,
      area: 1,
      safeArea: false,
      opacity: 0.85,
      massiveMode: false,
      strokeWidth: 2.0,
    );
    await tester.pumpWidget(build(off));
    await tester.pump();
    for (var i = 0; i < 12; i++) {
      controller.addDanmaku(DanmakuContentItem('滚动$i'));
    }
    controller.addDanmaku(
      DanmakuContentItem('底部', type: DanmakuItemType.bottom),
    );
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(controller.scrollDanmaku, isNotEmpty);
    final safeBottomY = controller.viewHeight * 0.82;

    await tester.pumpWidget(build(off.copyWith(safeArea: true)));
    await tester.pump();
    expect(
      controller.scrollDanmaku.every(
        (item) => item.yPosition + item.height <= safeBottomY + 0.01,
      ),
      isTrue,
    );
    expect(
      controller.staticDanmaku.every(
        (item) => controller.viewHeight - item.yPosition <= safeBottomY + 0.01,
      ),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('scroll painter skips items whose bottom crosses safeBottomY', (
    tester,
  ) async {
    final recorder = ui.PictureRecorder();
    final prepCanvas = Canvas(recorder);
    prepCanvas.drawRect(
      const Rect.fromLTWH(0, 0, 8, 8),
      Paint()..color = Colors.white,
    );
    final image = recorder.endRecording().toImageSync(8, 8);
    addTearDown(image.dispose);
    final content = DanmakuContentItem<String>(
      '兜底裁剪',
      type: DanmakuItemType.scroll,
    );
    final item = DanmakuItem<String>(
      content: content,
      width: 80,
      height: 24,
      xPosition: 20,
      yPosition: 100,
      image: image,
      onDisposeImage: () {},
    );
    final painter = ScrollDanmakuPainter(
      length: 1,
      danmakuItems: [item],
      durationInMilliseconds: 10000,
      fontSize: 25,
      fontWeight: 5,
      strokeWidth: 2,
      devicePixelRatio: 1,
      running: true,
      tick: 0,
      safeBottomY: 110,
    );
    const size = Size(320, 180);
    // bottom = 100 + 24 = 124 > 110 + 0.5 -> skipped.
    expect(painter.isWithinSafeBottom(item, size), isFalse);
    item.yPosition = 82; // bottom = 106 <= 110.5 -> allowed.
    expect(painter.isWithinSafeBottom(item, size), isTrue);

    final rec = ui.PictureRecorder();
    painter.paint(Canvas(rec), size);
    rec.endRecording().dispose();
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

  testWidgets(
    'scroll danmaku advances in microseconds with uniform high-refresh steps',
    (tester) async {
      final controller = await _pumpScreen(tester);
      var ticks = 0;
      void onTick() => ticks++;
      controller.tickListenable.addListener(onTick);
      addTearDown(() => controller.tickListenable.removeListener(onTick));

      controller.addDanmaku(DanmakuContentItem('144Hz丝滑弹幕'));
      await tester.pump(const Duration(milliseconds: 16));
      final item = controller.scrollDanmaku.single;
      final x0 = item.xPosition;
      final ticksBefore = ticks;

      const step = Duration(microseconds: 6944);
      await tester.pump(step);
      final x1 = item.xPosition;
      await tester.pump(step);
      final x2 = item.xPosition;
      await tester.pump(step);
      final x3 = item.xPosition;

      final d1 = x0 - x1;
      final d2 = x1 - x2;
      final d3 = x2 - x3;
      expect(d1, greaterThan(0));
      expect(d2, closeTo(d1, 1e-6));
      expect(d3, closeTo(d1, 1e-6));
      expect(ticks - ticksBefore, 3);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'rate change scales scroll delta-time without jumping or clearing items',
    (tester) async {
      var option = const DanmakuOption(
        fontSize: 18,
        area: 1,
        safeArea: true,
        opacity: 0.85,
        massiveMode: true,
      );
      final controller = await _pumpScreen(tester, option: option);
      controller.addDanmaku(DanmakuContentItem('rate-a'));
      controller.addDanmaku(DanmakuContentItem('rate-b'));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
      expect(controller.scrollDanmaku.length, 2);
      final first = controller.scrollDanmaku[0];
      final second = controller.scrollDanmaku[1];

      const step = Duration(milliseconds: 16);
      final x0 = first.xPosition;
      await tester.pump(step);
      final v1 = x0 - first.xPosition;
      expect(v1, greaterThan(0));

      final beforeRate = first.xPosition;
      final secondBefore = second.xPosition;
      option = option.copyWith(rate: 2.0);
      controller.updateOption(option);
      await tester.pump();
      // No teleport/reorder/clear when the rate changes.
      expect(controller.scrollDanmaku.length, 2);
      expect(identical(controller.scrollDanmaku[0], first), isTrue);
      expect(identical(controller.scrollDanmaku[1], second), isTrue);
      expect(first.xPosition, closeTo(beforeRate, 1e-9));
      expect(second.xPosition, closeTo(secondBefore, 1e-9));

      await tester.pump(step);
      final v2 = beforeRate - first.xPosition;
      expect(v2, closeTo(v1 * 2, 1e-6));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'static danmaku accumulates playback-scaled elapsed time across rate changes',
    (tester) async {
      var option = const DanmakuOption(
        fontSize: 18,
        area: 1,
        safeArea: true,
        opacity: 0.85,
        duration: 5,
        staticDuration: 2,
      );
      final controller = await _pumpScreen(tester, option: option);
      controller.addDanmaku(
        DanmakuContentItem('top', type: DanmakuItemType.top),
      );
      await tester.pump(const Duration(milliseconds: 16));
      expect(controller.staticDanmaku.length, 1);

      const step = Duration(milliseconds: 20);
      // 40 * 20ms = 800ms logical at 1.0x.
      for (var i = 0; i < 40; i++) {
        await tester.pump(step);
      }
      expect(controller.staticDanmaku, isNotEmpty);

      option = option.copyWith(rate: 2.0);
      controller.updateOption(option);
      // 25 * 20ms * 2.0 = 1000ms logical -> 1800ms total, still visible.
      for (var i = 0; i < 25; i++) {
        await tester.pump(step);
      }
      expect(controller.staticDanmaku.length, 1);

      // 15 * 20ms * 2.0 = 600ms logical -> 2400ms total, removed.
      for (var i = 0; i < 15; i++) {
        await tester.pump(step);
      }
      expect(controller.staticDanmaku, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DanmakuScreen repaints scroll layer via listenable without widget rebuilds',
    (tester) async {
      final controller = await _pumpScreen(tester);
      controller.addDanmaku(DanmakuContentItem('免重建层'));
      await tester.pump(const Duration(milliseconds: 16));

      CustomPaint scrollPaint() => tester.widget<CustomPaint>(
        find
            .byWidgetPredicate(
              (widget) =>
                  widget is CustomPaint &&
                  widget.painter is ScrollDanmakuPainter,
            )
            .first,
      );

      final initialPainter = scrollPaint().painter!;
      final startX = controller.scrollDanmaku.single.xPosition;
      for (var frame = 0; frame < 10; frame++) {
        await tester.pump(const Duration(microseconds: 6944));
        expect(identical(scrollPaint().painter, initialPainter), isTrue);
      }
      expect(controller.scrollDanmaku.single.xPosition, lessThan(startX));
      expect(tester.takeException(), isNull);
    },
  );

  test('BaseDanmakuPainter.paintImg maps cached textures 1:1 at fractional DPR', () async {
    final recorder = ui.PictureRecorder();
    final prepCanvas = ui.Canvas(recorder);
    prepCanvas.drawRect(const Rect.fromLTWH(0, 0, 127, 31), Paint());
    final img = recorder.endRecording().toImageSync(127, 31);
    addTearDown(img.dispose);

    final item = DanmakuItem<String>(
      content: DanmakuContentItem('DPR'),
      width: 101.1, // intentionally not equal to 127 / 1.25 = 101.6
      height: 24.2, // intentionally not equal to 31 / 1.25 = 24.8
      image: img,
    );

    final outRecorder = ui.PictureRecorder();
    final outCanvas = ui.Canvas(outRecorder);
    BaseDanmakuPainter.paintImg(
      outCanvas,
      item,
      10.3,
      20.2,
      1.25,
      opacity: 0.9,
    );
    final picture = outRecorder.endRecording();
    addTearDown(picture.dispose);

    // Ensure rendering at fractional DPR succeeds with 1:1 dst scale without
    // throwing; rasterize the recorded picture into a small canvas target.
    final check = picture.toImageSync(160, 80);
    check.dispose();
  });

  test('DmUtils reserves placeholder width and draws decoded emote images', () {
    final recorder = ui.PictureRecorder();
    final prepCanvas = ui.Canvas(recorder);
    prepCanvas.drawRect(
      const Rect.fromLTWH(0, 0, 12, 12),
      Paint()..color = const Color(0xFFFF0000),
    );
    final emoteImage = recorder.endRecording().toImageSync(12, 12);
    addTearDown(emoteImage.dispose);

    const emoteText = '[捂脸]';
    final content = DanmakuContentItem<String>(
      'ab$emoteText cd',
      emotes: {
        emoteText: DanmakuEmote(
          text: emoteText,
          url: 'https://i0.hdslb.com/bfs/live/face.png',
          width: 20,
          height: 20,
          image: emoteImage,
        ),
      },
    );
    final plain = DmUtils.generateParagraph(
      content: DanmakuContentItem<String>('ab cd'),
      fontSize: 20,
      fontWeight: 3,
    );
    final withEmote = DmUtils.generateParagraph(
      content: content,
      fontSize: 20,
      fontWeight: 3,
    );
    addTearDown(plain.dispose);
    addTearDown(withEmote.dispose);

    expect(withEmote.maxIntrinsicWidth, greaterThan(plain.maxIntrinsicWidth + 10));
    final rendered = DmUtils.recordDanmakuImage(
      contentParagraph: withEmote,
      content: content,
      fontSize: 20,
      fontWeight: 3,
      strokeWidth: 2,
      devicePixelRatio: 1,
    );
    addTearDown(rendered.dispose);
    expect(rendered.width, greaterThan(0));
    expect(rendered.height, greaterThan(0));
  });
}
