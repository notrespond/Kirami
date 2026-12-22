/// Calibrated danmaku font-size tiers (logical pixels at the standard desktop
/// viewport). The standard tier matches the former large tier's visual size
/// and roughly Bilibili's 25px web baseline.
const double kDanmakuFontSmall = 20.0;
const double kDanmakuFontStandard = 25.0;
const double kDanmakuFontLarge = 31.0;

/// Bilibili's XML/protobuf font-size field uses 25 as its standard baseline.
const double kDanmakuProtocolFontBase = 25.0;

const List<double> kDanmakuFontTiers = <double>[
  kDanmakuFontSmall,
  kDanmakuFontStandard,
  kDanmakuFontLarge,
];

bool isDanmakuFontTier(double value) =>
    value == kDanmakuFontSmall ||
    value == kDanmakuFontStandard ||
    value == kDanmakuFontLarge;

/// Normalizes persisted/new font sizes.
///
/// Legacy tiers are migrated one step up: old 14/18 (small/standard) become
/// the new small tier, and old 22 (large) becomes the new standard tier.
double normalizeDanmakuFontSize(Object? raw, double fallback) {
  final value = raw is num ? raw.toDouble() : null;
  if (value != null && isDanmakuFontTier(value)) return value;
  if (value == 14.0 || value == 18.0) return kDanmakuFontSmall;
  if (value == 22.0) return kDanmakuFontStandard;
  return fallback;
}

/// Stroke width scaled gently with the selected tier so larger glyphs keep a
/// crisp outline without growing too thick or too thin.
double danmakuStrokeWidthForFontSize(double fontSize) {
  final size = fontSize > 0 ? fontSize : kDanmakuFontStandard;
  const anchor = kDanmakuFontSmall;
  return (1.8 + (size - anchor) * 0.04).clamp(1.6, 2.5).toDouble();
}
