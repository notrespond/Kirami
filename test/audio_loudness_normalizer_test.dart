import 'package:bilipure/core/player/audio_loudness_normalizer.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:bilipure/models/playback_stream.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('PlaybackVolumeInfo parses valid metadata and rejects invalid values', () {
    final parsed = PlaybackVolumeInfo.tryParse({
      'measured_i': -11.5,
      'measured_lra': 3.2,
      'measured_tp': -0.5,
      'measured_threshold': -22.0,
      'target_offset': -2.5,
      'target_i': -14,
      'target_tp': -1,
    });
    expect(parsed, isNotNull);
    expect(parsed!.measuredI, -11.5);
    expect(parsed.measuredTp, -0.5);
    expect(parsed.targetTp, -1.0);
    expect(parsed.isValid, isTrue);

    expect(PlaybackVolumeInfo.tryParse(null), isNull);
    expect(PlaybackVolumeInfo.tryParse({'measured_i': 0}), isNull);
    expect(PlaybackVolumeInfo.tryParse({'measured_i': -99}), isNull);
  });

  test('AudioLoudnessNormalizer attenuates without TP over-cut and boosts with LRA + soft-knee guard', () {
    // Loud track (-8 LUFS) toward standard (-14 LUFS) => -6.0 dB (~0.501x).
    const loud = PlaybackVolumeInfo(measuredI: -8.0, measuredTp: -0.5, targetTp: -1.0);
    final atten = AudioLoudnessNormalizer.compute(
      loud,
      enabled: true,
      target: AudioNormalizationTarget.standard,
    );
    expect(atten.applied, isTrue);
    expect(atten.gainDb, closeTo(-6.0, 0.001));
    expect(atten.gainLinear, closeTo(0.5012, 0.002));
    expect(atten.formattedDb, '-6.0 dB');
    expect(atten.statusLabel(enabled: true), '-8.0 LUFS · -6.0 dB');
    // Fallback mode (no libavfilter) uses mpv's cubic volume law:
    // 80 * 10^(-6/60) = 63.55, giving exact -6.0 dB rather than -18.0 dB.
    expect(atten.gainMpvFactor, closeTo(0.7943, 0.001));
    expect(AudioLoudnessNormalizer.effectiveMpvVolume(80, atten), closeTo(63.55, 0.2));
    expect(AudioLoudnessNormalizer.logicalFromMpvVolume(63.55, atten), closeTo(80.0, 0.5));

    // Positive AAC inter-sample true peak must not cause extra attenuation.
    const aacLoud = PlaybackVolumeInfo(measuredI: -13.0, measuredTp: 1.1, targetTp: -1.0);
    final aacAtten = AudioLoudnessNormalizer.compute(
      aacLoud,
      enabled: true,
      target: AudioNormalizationTarget.standard,
    );
    expect(aacAtten.gainDb, closeTo(-1.0, 0.001));

    // Soft-knee boost: (-20 LUFS, measuredTp -3.0) => 3.0 + (6.0 - 3.0) * 0.35 = +4.05 dB.
    const quiet = PlaybackVolumeInfo(measuredI: -20.0, measuredTp: -3.0, targetTp: -1.0);
    final boosted = AudioLoudnessNormalizer.compute(
      quiet,
      enabled: true,
      target: AudioNormalizationTarget.standard,
    );
    expect(boosted.applied, isTrue);
    expect(boosted.gainDb, closeTo(4.05, 0.001));
    expect(boosted.formattedDb, '+4.0 dB');
    expect(AudioLoudnessNormalizer.effectiveMpvVolume(100, boosted), lessThanOrEqualTo(150.0));

    // Soft-knee boost with transient > 0 dBTP still lifts gently instead of locking at 0 dB.
    const hotTransientQuiet = PlaybackVolumeInfo(measuredI: -20.0, measuredTp: 0.5, targetTp: -1.0);
    final softBoost = AudioLoudnessNormalizer.compute(
      hotTransientQuiet,
      enabled: true,
      target: AudioNormalizationTarget.standard,
    );
    expect(softBoost.gainDb, closeTo(2.1, 0.001));

    // High LRA dynamic range scales boost more conservatively than low LRA.
    const lowLra = PlaybackVolumeInfo(measuredI: -20.0, measuredTp: -10.0, measuredLra: 4.0);
    const highLra = PlaybackVolumeInfo(measuredI: -20.0, measuredTp: -10.0, measuredLra: 16.0);
    final lowLraBoost = AudioLoudnessNormalizer.compute(
      lowLra,
      enabled: true,
      target: AudioNormalizationTarget.standard,
    );
    final highLraBoost = AudioLoudnessNormalizer.compute(
      highLra,
      enabled: true,
      target: AudioNormalizationTarget.standard,
    );
    expect(lowLraBoost.gainDb, closeTo(6.0, 0.001));
    expect(highLraBoost.gainDb, closeTo(3.84, 0.001));
    expect(highLraBoost.gainDb, lessThan(lowLraBoost.gainDb));

    // Disabled or missing info passes through at 0 dB.
    final off = AudioLoudnessNormalizer.compute(
      loud,
      enabled: false,
      target: AudioNormalizationTarget.standard,
    );
    expect(off.applied, isFalse);
    expect(off.gainLinear, 1.0);
    expect(off.statusLabel(enabled: false), '已关闭');

    final missing = AudioLoudnessNormalizer.compute(
      null,
      enabled: true,
      target: AudioNormalizationTarget.gentle,
    );
    expect(missing.applied, isFalse);
    expect(missing.statusLabel(enabled: true), '无响度数据');
    expect(
      missing.statusLabel(enabled: true, dynamicsSupported: true),
      '动态实时均衡',
    );
    expect(
      atten.statusLabel(
        enabled: true,
        dynamicsSupported: true,
        dynamicFilterActive: true,
      ),
      '-8.0 LUFS · -6.0 dB · 防爆音',
    );

    // With alimiter active and gain mounted in af, soft-knee peak guard allows
    // slightly more boost while keeping player.setVolume strictly at user level.
    final limiterBoost = AudioLoudnessNormalizer.compute(
      quiet,
      enabled: true,
      target: AudioNormalizationTarget.standard,
      hasLimiter: true,
      gainInFilter: true,
    );
    expect(limiterBoost.gainDb, closeTo(4.95, 0.001));
    expect(limiterBoost.gainDb, greaterThan(boosted.gainDb));
    expect(limiterBoost.gainInFilter, isTrue);
    expect(limiterBoost.gainMpvFactor, 1.0);
    expect(AudioLoudnessNormalizer.effectiveMpvVolume(80, limiterBoost), 80.0);
    expect(AudioLoudnessNormalizer.logicalFromMpvVolume(80, limiterBoost), 80.0);
  });

  test('AudioLoudnessNormalizer builds hybrid lavfi filter graphs and safe fallbacks', () {
    expect(
      AudioLoudnessNormalizer.buildAudioFilterGraph(
        enabled: false,
        hasMetadata: true,
        target: AudioNormalizationTarget.standard,
        dynamicsSupported: true,
      ),
      '',
    );
    expect(
      AudioLoudnessNormalizer.buildAudioFilterGraph(
        enabled: true,
        hasMetadata: false,
        target: AudioNormalizationTarget.standard,
        dynamicsSupported: false,
      ),
      '',
    );

    for (final target in AudioNormalizationTarget.values) {
      final metaFilter = AudioLoudnessNormalizer.buildAudioFilterGraph(
        enabled: true,
        hasMetadata: true,
        target: target,
        dynamicsSupported: true,
        gainDb: 4.95,
      );
      expect(metaFilter, startsWith('lavfi=[volume=4.95dB,acompressor='));
      expect(metaFilter, contains('knee=4:makeup=1'));
      expect(
        metaFilter,
        contains('alimiter=limit=0.92:attack=5:release=80:asc=true:level=disabled'),
      );

      final zeroGainFilter = AudioLoudnessNormalizer.buildAudioFilterGraph(
        enabled: true,
        hasMetadata: true,
        target: target,
        dynamicsSupported: true,
      );
      expect(zeroGainFilter, startsWith('lavfi=[acompressor='));

      final dynamicFilter = AudioLoudnessNormalizer.buildAudioFilterGraph(
        enabled: true,
        hasMetadata: false,
        target: target,
        dynamicsSupported: true,
      );
      expect(dynamicFilter, startsWith('lavfi=[dynaudnorm='));
    }

    expect(
      AudioLoudnessNormalizer.buildAudioFilterGraph(
        enabled: true,
        hasMetadata: false,
        target: AudioNormalizationTarget.gentle,
        dynamicsSupported: true,
      ),
      'lavfi=[dynaudnorm=f=200:g=17:p=0.88:m=3.0:s=12]',
    );
    expect(
      AudioLoudnessNormalizer.buildAudioFilterGraph(
        enabled: true,
        hasMetadata: false,
        target: AudioNormalizationTarget.standard,
        dynamicsSupported: true,
      ),
      'lavfi=[dynaudnorm=f=150:g=15:p=0.92:m=4.0:s=12]',
    );
    expect(
      AudioLoudnessNormalizer.buildAudioFilterGraph(
        enabled: true,
        hasMetadata: false,
        target: AudioNormalizationTarget.loud,
        dynamicsSupported: true,
      ),
      'lavfi=[dynaudnorm=f=120:g=11:p=0.95:m=5.0:s=10]',
    );
  });

  test('AppSettings persists loudness normalization settings with safe defaults', () {
    const defaults = AppSettings();
    expect(defaults.audioNormalizationEnabled, isFalse);
    expect(defaults.audioNormalizationTarget, AudioNormalizationTarget.standard);

    final saved = defaults.copyWith(
      audioNormalizationEnabled: true,
      audioNormalizationTarget: AudioNormalizationTarget.gentle,
    );
    final decoded = AppSettings.fromJson(saved.toJson());
    expect(decoded.audioNormalizationEnabled, isTrue);
    expect(decoded.audioNormalizationTarget, AudioNormalizationTarget.gentle);

    final legacy = AppSettings.fromJson(const {'version': 1});
    expect(legacy.audioNormalizationEnabled, isFalse);
    expect(legacy.audioNormalizationTarget, AudioNormalizationTarget.standard);
  });
}
