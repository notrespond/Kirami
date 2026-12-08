import 'dart:typed_data';

import 'package:bilipure/models/danmaku_shot.dart';
import 'package:flutter_test/flutter_test.dart';

final _shot = DanmakuVideoShot(
  imageUrls: const ['https://example.com/strip.jpg'],
  imageBytes: [
    Uint8List.fromList(const [1, 2, 3]),
  ],
  indexes: const [0, 6, 12, 18, 24],
  columns: 5,
  rows: 1,
  frameWidth: 480,
  frameHeight: 270,
);

void main() {
  test('maps a time to the nearest video shot frame and sprite cell', () {
    final atSeven = _shot.frameAt(const Duration(seconds: 7));
    expect(atSeven, isNotNull);
    expect(atSeven!.column, 1);
    expect(atSeven.row, 0);
    expect(atSeven.time, const Duration(seconds: 6));
    expect(atSeven.spriteWidth, 2400);
    expect(atSeven.spriteHeight, 270);
    expect(atSeven.imageBytes, hasLength(3));
  });

  test('clamps times outside the index range', () {
    expect(_shot.ordinalFor(const Duration(seconds: 999)), 4);
    expect(_shot.ordinalFor(const Duration(seconds: -1)), 0);
  });
}
