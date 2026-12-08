import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/constants/api_constants.dart';
import '../core/storage/image_cache.dart';
import '../ui/widgets/bili_network_image.dart';

/// Theme-aware palette derived from a cover's dominant vivid colour.
class CoverHoverPalette {
  const CoverHoverPalette({
    required this.hoverBgStart,
    required this.hoverBgEnd,
    required this.hoverBorder,
    required this.hoverTitleColor,
    required this.hoverGlow,
  });

  final Color hoverBgStart;
  final Color hoverBgEnd;
  final Color hoverBorder;
  final Color hoverTitleColor;
  final Color hoverGlow;
}

/// A tiny, dependency-free cover colour extractor.
///
/// It decodes the cover into a 24x14 image, filters grey/black/white pixels and
/// picks the heaviest of 24 HSV hue buckets. Results are kept in a 300-entry
/// LRU cache and concurrent requests for the same cover share one future.
abstract final class CoverColorExtractor {
  static const int _maxCacheEntries = 300;
  static const int _targetWidth = 24;
  static const int _targetHeight = 14;
  static const int _hueBuckets = 24;

  static final LinkedHashMap<String, Color> _cache = LinkedHashMap();
  static final Map<String, Future<Color>> _inFlight = {};

  /// Returns an already extracted colour, or null.
  static Color? cachedColor(String coverUrl) {
    final key = _normalize(coverUrl);
    if (key.isEmpty) return null;
    final color = _cache.remove(key);
    if (color != null) _cache[key] = color;
    return color;
  }

  static Future<Color> extract(
    String coverUrl, {
    required Color fallbackColor,
  }) {
    final key = _normalize(coverUrl);
    if (key.isEmpty) return Future.value(fallbackColor);
    final cached = cachedColor(key);
    if (cached != null) return Future.value(cached);
    final running = _inFlight[key];
    if (running != null) return running;
    final future = _extract(key, fallbackColor);
    _inFlight[key] = future;
    return future.whenComplete(() {
      if (identical(_inFlight[key], future)) _inFlight.remove(key);
    });
  }

  static String _normalize(String coverUrl) {
    final trimmed = coverUrl.trim();
    if (trimmed.isEmpty) return '';
    return biliImageUrl(trimmed, preset: BiliImagePreset.videoCover);
  }

  static Future<Color> _extract(String url, Color fallbackColor) async {
    try {
      final file = await biliImageCacheManager
          .getSingleFile(url, headers: ApiConstants.imageHeaders)
          .timeout(const Duration(seconds: 12));
      final bytes = await file.readAsBytes();
      final color = await _decodeDominant(bytes);
      if (color == null) return fallbackColor;
      _cache.remove(url);
      _cache[url] = color;
      if (_cache.length > _maxCacheEntries) {
        _cache.remove(_cache.keys.first);
      }
      return color;
    } catch (_) {
      // A failed cover keeps the theme fallback; failures are not cached so a
      // later hover can retry once the image cache is healthy.
      return fallbackColor;
    }
  }

  static Future<Color?> _decodeDominant(List<int> bytes) async {
    final codec = await ui.instantiateImageCodec(
      Uint8List.fromList(bytes),
      targetWidth: _targetWidth,
      targetHeight: _targetHeight,
    );
    try {
      final frame = await codec.getNextFrame();
      final image = frame.image;
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        if (data == null) return null;
        return _pickDominant(data);
      } finally {
        image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  static Color? _pickDominant(ByteData data) {
    final bucketWeight = List<double>.filled(_hueBuckets, 0);
    final bucketR = List<double>.filled(_hueBuckets, 0);
    final bucketG = List<double>.filled(_hueBuckets, 0);
    final bucketB = List<double>.filled(_hueBuckets, 0);

    for (var offset = 0; offset + 3 < data.lengthInBytes; offset += 4) {
      final r = data.getUint8(offset);
      final g = data.getUint8(offset + 1);
      final b = data.getUint8(offset + 2);
      final hsv = HSVColor.fromColor(Color.fromARGB(255, r, g, b));
      final saturation = hsv.saturation;
      final value = hsv.value;
      if (value < 0.16) continue;
      if (value > 0.93 && saturation < 0.16) continue;
      if (saturation < 0.18) continue;

      final bucket = (hsv.hue / (360 / _hueBuckets))
          .floor()
          .clamp(0, _hueBuckets - 1)
          .toInt();
      final weight =
          math.pow(saturation, 1.35).toDouble() *
          (1.0 - (value - 0.60).abs() * 0.8);
      bucketWeight[bucket] += weight;
      bucketR[bucket] += r * weight;
      bucketG[bucket] += g * weight;
      bucketB[bucket] += b * weight;
    }

    var best = 0;
    for (var i = 1; i < _hueBuckets; i++) {
      if (bucketWeight[i] > bucketWeight[best]) best = i;
    }
    final total = bucketWeight[best];
    if (total <= 0) return null;
    return Color.fromARGB(
      255,
      (bucketR[best] / total).round().clamp(0, 255).toInt(),
      (bucketG[best] / total).round().clamp(0, 255).toInt(),
      (bucketB[best] / total).round().clamp(0, 255).toInt(),
    );
  }

  /// Maps a base accent to the cover-hover palette used by cards.
  static CoverHoverPalette paletteFor(Color base, {required bool isDark}) {
    final hsl = HSLColor.fromColor(base);
    final hue = hsl.hue;
    final saturation = hsl.saturation;
    Color tone(double sMin, double sMax, double lightness, [double a = 1]) =>
        HSLColor.fromAHSL(
          a,
          hue,
          saturation.clamp(sMin, sMax).toDouble(),
          lightness,
        ).toColor();

    if (isDark) {
      return CoverHoverPalette(
        hoverBgStart: tone(0.35, 0.58, 0.20, 0.38),
        hoverBgEnd: tone(0.35, 0.58, 0.20, 0.14),
        hoverBorder: tone(0.45, 0.72, 0.62, 0.52),
        hoverTitleColor: tone(0.48, 0.78, 0.80),
        hoverGlow: tone(0.50, 0.75, 0.55, 0.16),
      );
    }
    return CoverHoverPalette(
      hoverBgStart: tone(0.40, 0.65, 0.55, 0.11),
      hoverBgEnd: tone(0.40, 0.65, 0.55, 0.03),
      hoverBorder: tone(0.45, 0.70, 0.48, 0.42),
      hoverTitleColor: tone(0.55, 0.78, 0.36),
      hoverGlow: tone(0.45, 0.68, 0.50, 0.12),
    );
  }
}
