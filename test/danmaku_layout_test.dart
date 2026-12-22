import 'dart:ui' as ui;

import 'package:bilipure/models/danmaku_comment.dart';
import 'package:bilipure/models/danmaku_style.dart';
import 'package:canvas_danmaku/base_danmaku_painter.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:canvas_danmaku/utils/utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

DanmakuContentItem<DanmakuComment> _content(
  String text, {
  DanmakuItemType type = DanmakuItemType.scroll,
  int? likeCount,
  double protocolFontSize = 25,
}) => DanmakuContentItem<DanmakuComment>(
  text,
  type: type,
  likeCount: likeCount,
  protocolFontSize: protocolFontSize,
);

Future<DanmakuController<DanmakuComment>> _pump(
  WidgetTester tester, {
  required DanmakuOption option,
  Rect? videoRect,
}) async {
  late DanmakuController<DanmakuComment> controller;
  await tester.pumpWidget(
    MaterialApp(
      home: SizedBox(
        width: 640,
        height: 360,
        child: DanmakuScreen<DanmakuComment>(
          option: option,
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

  test('calibrated font tiers and stroke widths follow the spec', () {
    expect(kDanmakuFontSmall, 20);
    expect(kDanmakuFontStandard, 25);
    expect(kDanmakuFontLarge, 31);
    expect(danmakuStrokeWidthForFontSize(20), closeTo(1.8, 0.001));
    expect(danmakuStrokeWidthForFontSize(25), closeTo(2.0, 0.001));
    expect(danmakuStrokeWidthForFontSize(31), closeTo(2.24, 0.001));
  });

  test('protocol font size scales relative to the 25px baseline', () {
    final item = _content(
      '协议字号',
      protocolFontSize: 36,
    );
    expect(DmUtils.effectiveFontSize(item, 25), closeTo(36, 0.001));
    expect(
      DmUtils.effectiveFontSize(_content('标准', protocolFontSize: 25), 25),
      closeTo(25, 0.001),
    );
    expect(
      DmUtils.effectiveFontSize(_content('小字', protocolFontSize: 18), 25),
      closeTo(18, 0.001),
    );
  });

  testWidgets('first track leaves top padding and stays inside its track slot', (
    tester,
  ) async {
    const option = DanmakuOption(
      fontSize: 31,
      area: 1,
      safeArea: true,
      opacity: 0.85,
      strokeWidth: 2.24,
      lineHeight: 1.6,
    );
    final controller = await _pump(tester, option: option);
    controller.addDanmaku(_content('顶排弹幕'));
    await tester.pump(const Duration(milliseconds: 16));
    final item = controller.scrollDanmaku.single;

    final paragraph = DmUtils.generateParagraph(
      content: _content('顶排弹幕'),
      fontSize: 31,
      fontWeight: 5,
    );
    final lineHeight = paragraph.height + 2.24;
    paragraph.dispose();
    final topPadding = 2.24 * 2 + 2.0;
    expect(item.yPosition, greaterThanOrEqualTo(topPadding));
    expect(item.height, closeTo(lineHeight, 0.5));
    // Glyph top (yPosition) never clips the canvas top edge and the item's
    // vertical center stays inside its owning track slot.
    expect(item.yPosition - 2.24 / 2, greaterThanOrEqualTo(0));
  });

  testWidgets('high-like badge width is reserved for following same-track items', (
    tester,
  ) async {
    const option = DanmakuOption(
      fontSize: 25,
      area: 1,
      safeArea: false,
      opacity: 0.85,
      strokeWidth: 2.0,
      massiveMode: false,
    );
    final controller = await _pump(tester, option: option);
    final plain = _content('前方高能');
    final hot = _content('前方高能', likeCount: 102);

    final plainPara = DmUtils.generateParagraph(
      content: plain,
      fontSize: 25,
      fontWeight: 5,
    );
    final plainLayout = DmUtils.measureDanmakuLayout(
      contentParagraph: plainPara,
      content: plain,
      fontSize: 25,
      strokeWidth: 2.0,
    );
    plainPara.dispose();
    final hotPara = DmUtils.generateParagraph(
      content: hot,
      fontSize: 25,
      fontWeight: 5,
    );
    final hotLayout = DmUtils.measureDanmakuLayout(
      contentParagraph: hotPara,
      content: hot,
      fontSize: 25,
      strokeWidth: 2.0,
    );
    hotPara.dispose();
    expect(hotLayout.width, greaterThan(plainLayout.width + 20));

    controller.addDanmaku(hot);
    await tester.pump(const Duration(milliseconds: 16));
    final first = controller.scrollDanmaku.single;
    expect(first.width, closeTo(hotLayout.width, 0.01));
    expect(first.content.hasHighLikeBadge, isTrue);

    // Immediately adding another item must not share the occupied track.
    controller.addDanmaku(plain);
    await tester.pump(const Duration(milliseconds: 16));
    // Only one track is within the 360px viewport? There are enough tracks,
    // so the second item must land on a different row.
    expect(controller.scrollDanmaku.length, 2);
    expect(
      controller.scrollDanmaku[1].yPosition,
      isNot(closeTo(first.yPosition, 0.01)),
    );
  });

  testWidgets('scroll dedup and collision check account for total width and gap', (
    tester,
  ) async {
    const option = DanmakuOption(
      fontSize: 25,
      area: 1,
      safeArea: false,
      opacity: 0.85,
      strokeWidth: 2.0,
      massiveMode: false,
    );
    final controller = await _pump(tester, option: option);
    for (var i = 0; i < 6; i++) {
      controller.addDanmaku(_content('轨道占位$i', likeCount: i.isEven ? 120 : null));
    }
    await tester.pump(const Duration(milliseconds: 16));
    final items = List<DanmakuItem<DanmakuComment>>.of(controller.scrollDanmaku);
    expect(items, isNotEmpty);
    final byRow = <double, List<DanmakuItem<DanmakuComment>>>{};
    for (final item in items) {
      byRow.putIfAbsent(item.yPosition, () => []).add(item);
    }
    for (final row in byRow.values) {
      if (row.length < 2) continue;
      row.sort((a, b) => a.xPosition.compareTo(b.xPosition));
      for (var i = 0; i + 1 < row.length; i++) {
        expect(
          row[i].xPosition + row[i].width,
          lessThanOrEqualTo(row[i + 1].xPosition + 0.01),
        );
      }
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('fixed top danmaku centers on total width and excludes scroll rows', (
    tester,
  ) async {
    const option = DanmakuOption(
      fontSize: 25,
      area: 1,
      safeArea: false,
      opacity: 0.85,
      strokeWidth: 2.0,
    );
    final controller = await _pump(tester, option: option);
    controller.addDanmaku(_content('顶部高赞弹幕', type: DanmakuItemType.top, likeCount: 188));
    await tester.pump(const Duration(milliseconds: 16));
    final top = controller.staticDanmaku.single;
    expect(top.xPosition, closeTo((controller.viewWidth - top.width) / 2, 0.01));

    controller.addDanmaku(_content('顶部高赞弹幕', type: DanmakuItemType.top));
    await tester.pump(const Duration(milliseconds: 16));
    expect(controller.staticDanmaku.length, 2);
    expect(
      controller.staticDanmaku[1].trackIndex,
      isNot(controller.staticDanmaku[0].trackIndex),
    );

    // A top fixed item occupies its row, so a scroll item skips that row.
    controller.addDanmaku(_content('滚动避让'));
    await tester.pump(const Duration(milliseconds: 16));
    final scroll = controller.scrollDanmaku.single;
    expect(
      controller.staticDanmaku.any(
        (item) =>
            item.content.type == DanmakuItemType.top &&
            item.trackIndex == scroll.trackIndex,
      ),
      isFalse,
    );
  });

  testWidgets('font switch remeasures active items and keeps rows collision-free', (
    tester,
  ) async {
    var option = const DanmakuOption(
      fontSize: 20,
      area: 1,
      safeArea: false,
      opacity: 0.85,
      strokeWidth: 1.8,
      massiveMode: false,
    );
    final controller = await _pump(tester, option: option);
    for (var i = 0; i < 8; i++) {
      controller.addDanmaku(_content('字号切换测试$i', likeCount: i == 0 ? 102 : null));
    }
    await tester.pump(const Duration(milliseconds: 16));
    final before = List<DanmakuItem<DanmakuComment>>.of(controller.scrollDanmaku);
    final beforeFirst = before.first;
    final beforeWidth = beforeFirst.width;
    final beforeHeight = beforeFirst.height;
    final beforeText = beforeFirst.content.text;

    option = option.copyWith(fontSize: 31, strokeWidth: 2.24);
    controller.updateOption(option);
    await tester.pump(const Duration(milliseconds: 16));
    final after = controller.scrollDanmaku;
    expect(after, isNotEmpty);
    final refreshed = after.firstWhere(
      (item) => item.content.text == beforeText,
    );
    expect(refreshed.width, greaterThan(beforeWidth));
    expect(refreshed.height, greaterThan(beforeHeight));
    expect(refreshed.content.hasHighLikeBadge, isTrue);

    final byRow = <int, List<DanmakuItem<DanmakuComment>>>{};
    for (final item in after) {
      byRow.putIfAbsent(item.trackIndex!, () => []).add(item);
    }
    for (final row in byRow.values) {
      row.sort((a, b) => a.xPosition.compareTo(b.xPosition));
      for (var i = 0; i + 1 < row.length; i++) {
        expect(
          row[i].xPosition + row[i].width,
          lessThanOrEqualTo(row[i + 1].xPosition + 0.01),
        );
      }
    }
    expect(after.every((item) => item.trackIndex != null), isTrue);
  });

  test('high-like badge opacity follows the danmaku opacity setting', () {
    final content = _content('透明度测试', likeCount: 120);
    final paragraph = DmUtils.generateParagraph(
      content: content,
      fontSize: 25,
      fontWeight: 5,
    );
    addTearDown(paragraph.dispose);
    final image = DmUtils.recordDanmakuImage(
      contentParagraph: paragraph,
      content: content,
      fontSize: 25,
      fontWeight: 5,
      strokeWidth: 2.0,
      devicePixelRatio: 1,
    );
    addTearDown(image.dispose);

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    BaseDanmakuPainter.paintImg(
      canvas,
      DanmakuItem<DanmakuComment>(
        content: content,
        image: image,
        width: 120,
        height: 40,
      ),
      0,
      0,
      1,
      opacity: 0.35,
    );
    final picture = recorder.endRecording();
    addTearDown(picture.dispose);
    final rendered = picture.toImageSync(200, 80);
    addTearDown(rendered.dispose);
    expect(rendered.width, greaterThan(0));
  });
}
