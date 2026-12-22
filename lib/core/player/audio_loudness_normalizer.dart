import 'dart:math' as math;

import '../../models/playback_stream.dart';

enum AudioNormalizationTarget {
  gentle(-16.0, '柔和', '柔和 (-16 LUFS)'),
  standard(-14.0, '标准', '标准 (-14 LUFS)'),
  loud(-12.0, '强劲', '强劲 (-12 LUFS)');

  const AudioNormalizationTarget(this.lufs, this.shortLabel, this.label);

  final double lufs;
  final String shortLabel;
  final String label;
}

class LoudnessGainResult {
  const LoudnessGainResult({
    required this.gainDb,
    required this.gainLinear,
    required this.applied,
    this.gainInFilter = false,
    this.measuredI,
    this.measuredTp,
    this.targetLufs,
  });

  static const LoudnessGainResult passthrough = LoudnessGainResult(
    gainDb: 0.0,
    gainLinear: 1.0,
    applied: false,
  );

  final double gainDb;
  final double gainLinear;
  final bool applied;

  /// True when [gainDb] is mounted inside mpv's `af` graph (`volume=XdB`)
  /// ahead of `acompressor` and `alimiter`, so `player.setVolume` must stay at
  /// the user's raw `0..100` level.
  final bool gainInFilter;
  final double? measuredI;
  final double? measuredTp;
  final double? targetLufs;

  /// Multiplier for mpv's cubic `volume` property (`linear = (vol / 100)^3`).
  /// Equal to `cbrt(gainLinear) = 10^(gainDb / 60)` when gain is applied via
  /// `player.setVolume` in fallback mode without `libavfilter`.
  double get gainMpvFactor => (!applied || gainInFilter)
      ? 1.0
      : math.pow(10.0, gainDb / 60.0).toDouble();

  String get formattedDb {
    if (!applied) return '0.0 dB';
    final prefix = gainDb > 0.05 ? '+' : '';
    return '$prefix${gainDb.toStringAsFixed(1)} dB';
  }

  String statusLabel({
    required bool enabled,
    bool dynamicsSupported = false,
    bool dynamicFilterActive = false,
  }) {
    if (!enabled) return '已关闭';
    if (!applied) {
      return dynamicsSupported ? '动态实时均衡' : '无响度数据';
    }
    final base = measuredI != null && measuredI!.isFinite
        ? '${measuredI!.toStringAsFixed(1)} LUFS · $formattedDb'
        : formattedDb;
    return dynamicFilterActive ? '$base · 防爆音' : base;
  }
}

/// Computes safe EBU R128 loudness compensation gain from Bilibili's
/// `playurl.volume` metadata and builds hybrid `libavfilter` audio graphs
/// (`acompressor + alimiter` when metadata exists, `dynaudnorm` otherwise).
abstract final class AudioLoudnessNormalizer {
  static const double maxMpvVolume = 150.0;
  static const double minGainDb = -18.0;
  static const double maxGainDb = 10.0;
  static const double softKneeSlope = 0.35;
  static const double maxSoftOverPeakDb = 2.5;
  static const double limiterSoftKneeSlope = 0.65;
  static const double limiterMaxSoftOverPeakDb = 6.0;

  static LoudnessGainResult compute(
    PlaybackVolumeInfo? info, {
    required bool enabled,
    required AudioNormalizationTarget target,
    bool hasLimiter = false,
    bool gainInFilter = false,
  }) {
    if (!enabled || info == null || !info.isValid) {
      return LoudnessGainResult.passthrough;
    }
    final rawDb = target.lufs - info.measuredI;
    final double safeDb;
    if (rawDb <= 0) {
      // Do not further attenuate based on measuredTp when already turning down,
      // preventing normal AAC tracks (> 0 dBTP) from becoming overly quiet.
      safeDb = rawDb.clamp(minGainDb, 0.0).toDouble();
    } else {
      final lraFactor = (info.measuredLra.isFinite && info.measuredLra > 10.0)
          ? (1.0 - (info.measuredLra - 10.0) * 0.06).clamp(0.45, 1.0).toDouble()
          : 1.0;
      final desiredBoost = rawDb * lraFactor;
      final headroom = info.measuredTp.isFinite
          ? (0.0 - info.measuredTp).clamp(0.0, maxGainDb).toDouble()
          : maxGainDb;
      final slope = hasLimiter ? limiterSoftKneeSlope : softKneeSlope;
      final overCap = hasLimiter ? limiterMaxSoftOverPeakDb : maxSoftOverPeakDb;
      safeDb = desiredBoost <= headroom
          ? desiredBoost.clamp(0.0, maxGainDb).toDouble()
          : (headroom +
                    math.min(
                      (desiredBoost - headroom) * slope,
                      overCap,
                    ))
                .clamp(0.0, maxGainDb)
                .toDouble();
    }
    final gainLinear = math.pow(10.0, safeDb / 20.0).toDouble();
    return LoudnessGainResult(
      gainDb: safeDb,
      gainLinear: gainLinear,
      applied: true,
      gainInFilter: gainInFilter,
      measuredI: info.measuredI,
      measuredTp: info.measuredTp.isFinite ? info.measuredTp : null,
      targetLufs: target.lufs,
    );
  }

  /// Builds the mpv `af` string for the hybrid loudness engine.
  ///
  /// - Disabled or lacking `libavfilter` support: returns `''` (clears `af`).
  /// - With EBU R128 metadata: applies static [gainDb] **before** the soft-knee
  ///   compressor and peak limiter (`level=disabled` so output stays strictly
  ///   <= `0.92` / `-0.72 dBFS`). Keeping static gain inside `af` keeps mpv's
  ///   cubic `volume` property at the user's `0..100` level and prevents the
  ///   post-filter `volume > 100%` multiplier from clipping peaks into WASAPI.
  /// - Without metadata (new uploads, third-party anime, live streams): gentle
  ///   Gaussian-smoothed `dynaudnorm` capped at 3x–5x gain to avoid hiss pumping.
  static String buildAudioFilterGraph({
    required bool enabled,
    required bool hasMetadata,
    required AudioNormalizationTarget target,
    required bool dynamicsSupported,
    double gainDb = 0.0,
  }) {
    if (!enabled || !dynamicsSupported) return '';
    if (hasMetadata) {
      final gainPrefix = gainDb.isFinite && gainDb.abs() >= 0.05
          ? 'volume=${gainDb.toStringAsFixed(2)}dB,'
          : '';
      return switch (target) {
        AudioNormalizationTarget.gentle =>
          'lavfi=[${gainPrefix}acompressor=threshold=-14dB:ratio=2.0:attack=20:release=220:knee=4:makeup=1,alimiter=limit=0.92:attack=5:release=80:asc=true:level=disabled]',
        AudioNormalizationTarget.standard =>
          'lavfi=[${gainPrefix}acompressor=threshold=-16dB:ratio=2.5:attack=15:release=180:knee=4:makeup=1,alimiter=limit=0.92:attack=5:release=80:asc=true:level=disabled]',
        AudioNormalizationTarget.loud =>
          'lavfi=[${gainPrefix}acompressor=threshold=-18dB:ratio=3.0:attack=12:release=160:knee=4:makeup=1,alimiter=limit=0.92:attack=5:release=80:asc=true:level=disabled]',
      };
    }
    return switch (target) {
      AudioNormalizationTarget.gentle =>
        'lavfi=[dynaudnorm=f=200:g=17:p=0.88:m=3.0:s=12]',
      AudioNormalizationTarget.standard =>
        'lavfi=[dynaudnorm=f=150:g=15:p=0.92:m=4.0:s=12]',
      AudioNormalizationTarget.loud =>
        'lavfi=[dynaudnorm=f=120:g=11:p=0.95:m=5.0:s=10]',
    };
  }

  /// Maps logical user volume (`0..100`) to mpv output volume (`0..150`)
  /// without mutating the user's visible slider value or saved preference.
  ///
  /// When [gain.gainInFilter] is true, [gain.gainDb] is already applied inside
  /// `af` ahead of `alimiter`, so mpv's `volume` stays at `logicalVolume`.
  /// Otherwise, mpv's cubic volume law (`(v/100)^3`) requires multiplying by
  /// `cbrt(gainLinear) = 10^(gainDb/60)` instead of `gainLinear`.
  static double effectiveMpvVolume(double logicalVolume, LoudnessGainResult gain) {
    final base = logicalVolume.clamp(0.0, 100.0).toDouble();
    if (!gain.applied || gain.gainInFilter || base <= 0.0) return base;
    return (base * gain.gainMpvFactor).clamp(0.0, maxMpvVolume).toDouble();
  }

  /// Converts an mpv volume report back to logical user volume (`0..100`).
  static double logicalFromMpvVolume(double mpvVolume, LoudnessGainResult gain) {
    if (!gain.applied || gain.gainInFilter || gain.gainMpvFactor <= 0.0) {
      return mpvVolume.clamp(0.0, 100.0).toDouble();
    }
    return (mpvVolume / gain.gainMpvFactor).clamp(0.0, 100.0).toDouble();
  }
}
