import 'package:bilipure/utils/cover_color_extractor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('palette clamps cover accents for dark and light cards', () {
    const red = Color(0xFFFF0000);
    final dark = CoverColorExtractor.paletteFor(red, isDark: true);
    final light = CoverColorExtractor.paletteFor(red, isDark: false);

    expect(dark.hoverBgStart.a, closeTo(0.38, 0.005));
    expect(dark.hoverBgEnd.a, closeTo(0.14, 0.005));
    expect(dark.hoverBorder.a, closeTo(0.52, 0.005));
    expect(dark.hoverGlow.a, closeTo(0.16, 0.005));
    expect(
      HSLColor.fromColor(dark.hoverTitleColor).lightness,
      closeTo(0.80, 0.005),
    );
    expect(
      HSLColor.fromColor(dark.hoverTitleColor).saturation,
      closeTo(0.78, 0.005),
    );

    expect(light.hoverBgStart.a, closeTo(0.11, 0.005));
    expect(light.hoverBorder.a, closeTo(0.42, 0.005));
    expect(
      HSLColor.fromColor(light.hoverTitleColor).lightness,
      closeTo(0.36, 0.005),
    );
    expect(light.hoverTitleColor, isNot(dark.hoverTitleColor));
  });

  test('empty covers fall back to the supplied theme colour', () async {
    const fallback = Color(0xFF123456);
    expect(
      await CoverColorExtractor.extract('', fallbackColor: fallback),
      fallback,
    );
    expect(CoverColorExtractor.cachedColor(''), isNull);
  });
}
