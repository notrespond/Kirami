import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/asr/asr_protocol.dart';
import '../core/comment/ai_comment_detector.dart';
import '../core/live/live_timeshift.dart';
import '../core/player/audio_loudness_normalizer.dart';
import '../core/player/shader_service.dart';
import '../core/storage/settings_store.dart';
import '../features/anime/state/anime_timeline_filter.dart';
import '../models/app_settings.dart';
import '../models/danmaku_comment.dart';
import '../models/danmaku_filter.dart';
import '../models/danmaku_style.dart';
import '../models/shortcut_bindings.dart';

final settingsStoreProvider = Provider<SettingsStore>((ref) => SettingsStore());

final initialSettingsProvider = Provider<AppSettings>(
  (ref) => const AppSettings(),
);

/// Overridden in `main()`; a legacy settings file without
/// `lastSeenAppVersion` is still an upgrade, not a fresh install.
final settingsExistedAtStartupProvider = Provider<bool>((ref) => false);

final settingsSaveErrorProvider =
    NotifierProvider<SettingsSaveErrorController, String?>(
      SettingsSaveErrorController.new,
    );

class SettingsSaveErrorController extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? value) => state = value;

  void clear() => state = null;
}

final shortcutRecordingActiveProvider =
    NotifierProvider<ShortcutRecordingActiveController, bool>(
      ShortcutRecordingActiveController.new,
    );

class ShortcutRecordingActiveController extends Notifier<bool> {
  @override
  bool build() => false;

  void setActive(bool value) => state = value;
}

final appSettingsProvider =
    NotifierProvider<AppSettingsController, AppSettings>(
      AppSettingsController.new,
    );

class AppSettingsController extends Notifier<AppSettings> {
  Future<void> _saveQueue = Future.value();
  int _revision = 0;

  @override
  AppSettings build() => ref.read(initialSettingsProvider);

  Future<void> _commit(AppSettings next) {
    state = next;
    final snapshot = next;
    final revision = ++_revision;
    _saveQueue = _saveQueue
        .catchError((Object _) {})
        .then((_) async {
          if (!ref.mounted || revision < _revision) return;
          await ref.read(settingsStoreProvider).save(snapshot);
          if (!ref.mounted) return;
          ref.read(settingsSaveErrorProvider.notifier).set(null);
        })
        .catchError((Object error) {
          if (!ref.mounted) return;
          ref.read(settingsSaveErrorProvider.notifier).set('$error');
        });
    return _saveQueue;
  }

  Future<void> setThemeMode(ThemeMode value) =>
      _commit(state.copyWith(themeMode: value));

  Future<void> toggleThemeMode() => setThemeMode(
    state.themeMode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark,
  );

  Future<void> setPalette(AppPalette value) =>
      _commit(state.copyWith(palette: value));

  Future<void> setFollowCoverColor(bool value) =>
      _commit(state.copyWith(followCoverColor: value));

  Future<void> setShaderProfile(UpscaleProfile value) {
    if (state.shaderProfile == value) return Future.value();
    return _commit(state.copyWith(shaderProfile: value));
  }

  Future<void> setShaderTier(ShaderTier value) =>
      _commit(state.copyWith(shaderTier: value));

  /// Persisted sub-option of the Bilibili shader menu. The player session still
  /// starts with enhancement off, so this only becomes effective after the
  /// user enables a profile in the current session.
  Future<void> setForceUpscale(bool value) {
    if (state.forceUpscale == value) return Future.value();
    return _commit(state.copyWith(forceUpscale: value));
  }

  Future<void> setAudioNormalizationEnabled(bool value) {
    if (state.audioNormalizationEnabled == value) return Future.value();
    return _commit(state.copyWith(audioNormalizationEnabled: value));
  }

  Future<void> setAudioNormalizationTarget(AudioNormalizationTarget value) {
    if (state.audioNormalizationTarget == value) return Future.value();
    return _commit(state.copyWith(audioNormalizationTarget: value));
  }

  /// Persists the shared player volume and mute state in one atomic commit.
  Future<void> setPlayerVolumeState({
    required double volume,
    required bool muted,
  }) {
    final nextVolume = volume.clamp(0, 100).toDouble();
    if (state.playerVolume == nextVolume && state.playerMuted == muted) {
      return Future.value();
    }
    return _commit(
      state.copyWith(playerVolume: nextVolume, playerMuted: muted),
    );
  }

  /// Anime-player-only Anime4K toggle/tier. The Bilibili player's
  /// [setShaderProfile]/[setShaderTier] remain untouched.
  Future<void> setAnimeShader({bool? enabled, ShaderTier? tier}) {
    final next = state.copyWith(
      animeShaderEnabled: enabled,
      animeShaderTier: tier,
    );
    if (next.animeShaderEnabled == state.animeShaderEnabled &&
        next.animeShaderTier == state.animeShaderTier) {
      return Future.value();
    }
    return _commit(next);
  }

  Future<void> setRtxVsr(bool value) => _commit(state.copyWith(rtxVsr: value));

  Future<void> setOutputDriver(VideoOutputDriver value) =>
      _commit(state.copyWith(outputDriver: value));

  Future<void> setHardwareDecoding(bool value) =>
      _commit(state.copyWith(hardwareDecoding: value));

  Future<void> setLastVideoQualityQn(int value) {
    if (value <= 0 || value > 65535 || state.lastVideoQualityQn == value) {
      return Future.value();
    }
    return _commit(state.copyWith(lastVideoQualityQn: value));
  }

  Future<void> setLastLiveQualityQn(int value) {
    if (value <= 0 || value > 65535 || state.lastLiveQualityQn == value) {
      return Future.value();
    }
    return _commit(state.copyWith(lastLiveQualityQn: value));
  }

  Future<void> setLiveTimeshiftCacheTier(LiveTimeshiftCacheTier value) {
    if (state.liveTimeshiftCacheTier == value) return Future.value();
    return _commit(state.copyWith(liveTimeshiftCacheTier: value));
  }

  Future<void> setUpdateChannel(UpdateChannel value) =>
      _commit(state.copyWith(updateChannel: value));

  Future<void> setAutoCheckUpdates(bool value) =>
      _commit(state.copyWith(autoCheckUpdates: value));

  Future<void> setIgnoredUpdateVersion(String value) =>
      _commit(state.copyWith(ignoredUpdateVersion: value.trim()));

  Future<void> setLastSeenAppVersion(String value) =>
      _commit(state.copyWith(lastSeenAppVersion: value.trim()));

  /// Waits for all queued setting writes; used before installer handoff.
  Future<void> flush() => _saveQueue;

  Future<void> setDanmakuPreferences({
    required double opacity,
    required double area,
    bool? safeArea,
    required double fontSize,
  }) {
    final normalizedArea = area == 0.25 || area == 0.5 || area == 1.0
        ? area
        : state.danmakuArea;
    final normalizedFontSize = normalizeDanmakuFontSize(
      fontSize,
      state.danmakuFontSize,
    );
    final next = state.copyWith(
      danmakuOpacity: opacity.clamp(0.05, 1.0),
      danmakuArea: normalizedArea,
      danmakuSafeArea: safeArea,
      danmakuFontSize: normalizedFontSize,
    );
    if (next.danmakuOpacity == state.danmakuOpacity &&
        next.danmakuArea == state.danmakuArea &&
        next.danmakuSafeArea == state.danmakuSafeArea &&
        next.danmakuFontSize == state.danmakuFontSize) {
      return Future.value();
    }
    return _commit(next);
  }

  Future<void> setDanmakuMergeDuplicates(bool value) {
    if (state.danmakuMergeDuplicates == value) return Future.value();
    return _commit(state.copyWith(danmakuMergeDuplicates: value));
  }

  Future<void> setDanmakuPerformanceMode(bool value) {
    if (state.danmakuPerformanceMode == value) return Future.value();
    return _commit(state.copyWith(danmakuPerformanceMode: value));
  }

  Future<void> setDanmakuSmartMask(bool value) {
    if (state.danmakuSmartMask == value) return Future.value();
    return _commit(state.copyWith(danmakuSmartMask: value));
  }

  Future<void> setDanmakuSmartMaskFeather(bool value) {
    if (state.danmakuSmartMaskFeather == value) return Future.value();
    return _commit(state.copyWith(danmakuSmartMaskFeather: value));
  }

  Future<void> setBiliSubtitlePreferences({
    double? fontSize,
    double? bgOpacity,
    String? preferredLang,
  }) {
    final nextSize = fontSize == null
        ? state.biliSubtitleFontSize
        : (fontSize <= 15.0 ? 14.0 : (fontSize >= 20.0 ? 22.0 : 18.0));
    final nextOpacity = bgOpacity == null
        ? state.biliSubtitleBgOpacity
        : bgOpacity.clamp(0.0, 0.9).toDouble();
    final nextLang = preferredLang?.trim() ?? state.biliSubtitlePreferredLang;
    if (nextSize == state.biliSubtitleFontSize &&
        nextOpacity == state.biliSubtitleBgOpacity &&
        nextLang == state.biliSubtitlePreferredLang) {
      return Future.value();
    }
    return _commit(
      state.copyWith(
        biliSubtitleFontSize: nextSize,
        biliSubtitleBgOpacity: nextOpacity,
        biliSubtitlePreferredLang: nextLang,
      ),
    );
  }

  Future<void> setOfflineAsrThreads(int value) {
    final next = value.clamp(1, 4);
    if (state.offlineAsrThreads == next) return Future.value();
    return _commit(state.copyWith(offlineAsrThreads: next));
  }

  Future<void> setOfflineAsrDefaultLanguage(String value) {
    final next = normalizeAsrLanguage(value);
    if (state.offlineAsrDefaultLanguage == next) return Future.value();
    return _commit(state.copyWith(offlineAsrDefaultLanguage: next));
  }

  Future<void> setOfflineAsrPreferGpu(bool value) {
    if (state.offlineAsrPreferGpu == value) return Future.value();
    return _commit(state.copyWith(offlineAsrPreferGpu: value));
  }

  Future<void> setOfflineAsrTranslateEnabled(bool value) {
    if (state.offlineAsrTranslateEnabled == value) return Future.value();
    return _commit(state.copyWith(offlineAsrTranslateEnabled: value));
  }

  Future<void> setOfflineAsrBilingual(bool value) {
    if (state.offlineAsrBilingual == value) return Future.value();
    return _commit(state.copyWith(offlineAsrBilingual: value));
  }

  Future<void> setOfflineAsrTranslateConfig({
    String? provider,
    String? baseUrl,
    String? model,
  }) {
    final nextProvider = provider?.trim() ?? state.offlineAsrTranslateProvider;
    final nextBaseUrl = baseUrl?.trim() ?? state.offlineAsrTranslateBaseUrl;
    final nextModel = model?.trim() ?? state.offlineAsrTranslateModel;
    if (nextProvider == state.offlineAsrTranslateProvider &&
        nextBaseUrl == state.offlineAsrTranslateBaseUrl &&
        nextModel == state.offlineAsrTranslateModel) {
      return Future.value();
    }
    return _commit(
      state.copyWith(
        offlineAsrTranslateProvider: nextProvider,
        offlineAsrTranslateBaseUrl: nextBaseUrl,
        offlineAsrTranslateModel: nextModel,
      ),
    );
  }

  Future<void> setAnimeSkipAds(bool value) {
    if (state.animeSkipAds == value) return Future.value();
    return _commit(state.copyWith(animeSkipAds: value));
  }

  Future<void> setAnimeDanmakuEnabled(bool value) {
    if (state.animeDanmakuEnabled == value) return Future.value();
    return _commit(state.copyWith(animeDanmakuEnabled: value));
  }

  Future<void> setAnimeBangumiEnabled(bool value) {
    if (state.animeBangumiEnabled == value) return Future.value();
    return _commit(state.copyWith(animeBangumiEnabled: value));
  }

  Future<void> setAnimeBangumiApiBaseUrl(String value) {
    final next = value.trim();
    if (state.animeBangumiApiBaseUrl == next) return Future.value();
    return _commit(state.copyWith(animeBangumiApiBaseUrl: next));
  }

  Future<void> setAnimeBangumiImageBaseUrl(String value) {
    final next = value.trim();
    if (state.animeBangumiImageBaseUrl == next) return Future.value();
    return _commit(state.copyWith(animeBangumiImageBaseUrl: next));
  }

  Future<void> setAnimeBangumiProxy(String value) {
    final next = value.trim();
    if (state.animeBangumiProxy == next) return Future.value();
    return _commit(state.copyWith(animeBangumiProxy: next));
  }

  Future<void> setAnimeWebViewSniffEnabled(bool value) {
    if (state.animeWebViewSniffEnabled == value) return Future.value();
    return _commit(state.copyWith(animeWebViewSniffEnabled: value));
  }

  Future<void> setAnimeTimelineFilter(TimelineWatchFilter value) {
    if (state.animeTimelineFilter == value) return Future.value();
    return _commit(state.copyWith(animeTimelineFilter: value));
  }

  Future<void> setAnimeTimelineSort(TimelineSortMode value) {
    if (state.animeTimelineSort == value) return Future.value();
    return _commit(state.copyWith(animeTimelineSort: value));
  }

  Future<void> setAiCommentFilterEnabled(bool value) {
    if (state.aiCommentFilterEnabled == value) return Future.value();
    return _commit(state.copyWith(aiCommentFilterEnabled: value));
  }

  Future<void> setAiCommentFilterMode(AiCommentFilterMode value) {
    if (state.aiCommentFilterMode == value) return Future.value();
    return _commit(state.copyWith(aiCommentFilterMode: value));
  }

  Future<void> setAiCommentSensitivity(AiCommentSensitivity value) {
    if (state.aiCommentSensitivity == value) return Future.value();
    return _commit(state.copyWith(aiCommentSensitivity: value));
  }

  Future<void> setAiCommentBaitBoostEnabled(bool value) {
    if (state.aiCommentBaitBoostEnabled == value) return Future.value();
    return _commit(state.copyWith(aiCommentBaitBoostEnabled: value));
  }

  Future<void> setAiCommentFoldSummons(bool value) {
    if (state.aiCommentFoldSummons == value) return Future.value();
    return _commit(state.copyWith(aiCommentFoldSummons: value));
  }

  Future<void> setAiCommentExemptHighLikes(bool value) {
    if (state.aiCommentExemptHighLikes == value) return Future.value();
    return _commit(state.copyWith(aiCommentExemptHighLikes: value));
  }

  Future<void> setAiCommentBaitWords(List<String> words) {
    final cleaned = <String>[];
    final seen = <String>{};
    for (final raw in words) {
      final item = raw.trim();
      if (item.isEmpty) continue;
      if (seen.add(item.toLowerCase())) cleaned.add(item);
    }
    if (_sameList(state.aiCommentBaitWords, cleaned)) return Future.value();
    return _commit(state.copyWith(aiCommentBaitWords: cleaned));
  }

  Future<void> addAiCommentBaitWord(String word) {
    final trimmed = word.trim();
    if (trimmed.isEmpty) return Future.value();
    return setAiCommentBaitWords([...state.aiCommentBaitWords, trimmed]);
  }

  Future<void> removeAiCommentBaitWord(String word) {
    final lower = word.trim().toLowerCase();
    return setAiCommentBaitWords([
      for (final item in state.aiCommentBaitWords)
        if (item.toLowerCase() != lower) item,
    ]);
  }

  Future<void> setDownloadDirectory(String value) {
    final normalized = value.trim();
    if (state.downloadDirectory == normalized) return Future.value();
    return _commit(state.copyWith(downloadDirectory: normalized));
  }

  Future<void> resetAiCommentBaitWords() {
    return setAiCommentBaitWords(kDefaultAiBaitWords);
  }

  Future<void> setCommentCloudLinkEnabled(bool value) {
    if (state.commentCloudLinkEnabled == value) return Future.value();
    return _commit(state.copyWith(commentCloudLinkEnabled: value));
  }

  Future<void> setDanmakuSendMode(DanmakuCommentMode value) {
    if (state.danmakuSendMode == value) return Future.value();
    return _commit(state.copyWith(danmakuSendMode: value));
  }

  Future<void> setDanmakuSendColor(Color value) {
    final color = value.toARGB32() & 0xFFFFFF;
    if (state.danmakuSendColor == color) return Future.value();
    return _commit(state.copyWith(danmakuSendColor: color));
  }

  Future<void> setDanmakuFilter(DanmakuFilter value) {
    if (_sameList(state.filterTextRules, value.textRules) &&
        _sameList(state.filterRegexRules, value.regexRules) &&
        _sameList(state.filterUserRules, value.userRules)) {
      return Future.value();
    }
    return _commit(
      state.copyWith(
        filterTextRules: value.textRules,
        filterRegexRules: value.regexRules,
        filterUserRules: value.userRules,
      ),
    );
  }

  Future<void> setShortcutBinding(
    ShortcutAction action,
    ShortcutBinding? binding, {
    bool replaceConflicts = false,
  }) {
    final next = state.shortcuts.withBinding(
      action,
      binding,
      replaceConflicts: replaceConflicts,
    );
    if (next == state.shortcuts) return Future.value();
    return _commit(state.copyWith(shortcuts: next));
  }

  Future<void> resetShortcutBinding(ShortcutAction action) {
    final next = state.shortcuts.resetAction(action);
    if (next == state.shortcuts) return Future.value();
    return _commit(state.copyWith(shortcuts: next));
  }

  Future<void> resetAllShortcuts() {
    if (!state.shortcuts.hasAnyCustomBinding) return Future.value();
    return _commit(state.copyWith(shortcuts: const ShortcutBindings.defaults()));
  }

  Future<void> reset() => _commit(const AppSettings());
}

bool _sameList(List<String> left, List<String> right) {
  if (left.length != right.length) return false;
  for (var i = 0; i < left.length; i++) {
    if (left[i] != right[i]) return false;
  }
  return true;
}
