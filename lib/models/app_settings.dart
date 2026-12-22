import 'package:flutter/material.dart';

import '../core/asr/asr_protocol.dart';
import '../core/comment/ai_comment_detector.dart';
import '../core/live/live_timeshift.dart';
import '../core/player/audio_loudness_normalizer.dart';
import '../core/player/shader_service.dart';
import '../features/anime/state/anime_timeline_filter.dart';
import 'danmaku_comment.dart';
import 'danmaku_filter.dart';
import 'danmaku_style.dart';
import 'shortcut_bindings.dart';

enum AppPalette {
  pinkBlue,
  tianyiBlue,
  deepSea,
  sakura,
  amber,
  forest,
  twilight,
  coral,
}

extension AppPaletteInfo on AppPalette {
  String get label => switch (this) {
    AppPalette.pinkBlue => '粉蓝双拼',
    AppPalette.tianyiBlue => '天依蓝',
    AppPalette.deepSea => '深海蓝',
    AppPalette.sakura => '樱花粉',
    AppPalette.amber => '暖珀金',
    AppPalette.forest => '森系绿',
    AppPalette.twilight => '暮光紫',
    AppPalette.coral => '珊瑚红',
  };

  Color get seed => switch (this) {
    AppPalette.pinkBlue => const Color(0xFFFB7299),
    AppPalette.tianyiBlue => const Color(0xFF66CCFF),
    AppPalette.deepSea => const Color(0xFF0B4F8A),
    AppPalette.sakura => const Color(0xFFF4A7B9),
    AppPalette.amber => const Color(0xFFFBBF24),
    AppPalette.forest => const Color(0xFF2E7D5B),
    AppPalette.twilight => const Color(0xFF8B5CF6),
    AppPalette.coral => const Color(0xFFF87171),
  };

  Color get accent => switch (this) {
    AppPalette.pinkBlue => const Color(0xFF00AEEC),
    AppPalette.tianyiBlue => const Color(0xFF2D9CDB),
    AppPalette.deepSea => const Color(0xFF4F8FD6),
    AppPalette.sakura => const Color(0xFFE879A0),
    AppPalette.amber => const Color(0xFFF59E0B),
    AppPalette.forest => const Color(0xFF6EA987),
    AppPalette.twilight => const Color(0xFFC4B5FD),
    AppPalette.coral => const Color(0xFFFCA5A5),
  };

  List<Color> get swatch => switch (this) {
    AppPalette.pinkBlue => const [Color(0xFFFB7299), Color(0xFF00AEEC)],
    _ => [seed],
  };

  Color primaryFor(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    return switch (this) {
      AppPalette.pinkBlue =>
        dark ? const Color(0xFFFFB1C8) : const Color(0xFFB32B5B),
      AppPalette.tianyiBlue =>
        dark ? const Color(0xFF8DCDFF) : const Color(0xFF00639B),
      AppPalette.deepSea =>
        dark ? const Color(0xFFA8C7FA) : const Color(0xFF245CA6),
      AppPalette.sakura =>
        dark ? const Color(0xFFFFB1C6) : const Color(0xFFA33A58),
      AppPalette.amber =>
        dark ? const Color(0xFFFFD37A) : const Color(0xFF7A5200),
      AppPalette.forest =>
        dark ? const Color(0xFF9CD6A8) : const Color(0xFF246B4A),
      AppPalette.twilight =>
        dark ? const Color(0xFFD0BCFF) : const Color(0xFF5B3FA0),
      AppPalette.coral =>
        dark ? const Color(0xFFFFB4A9) : const Color(0xFFA82F2F),
    };
  }

  Color onPrimaryFor(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    return switch (this) {
      AppPalette.pinkBlue => dark ? const Color(0xFF5C0027) : Colors.white,
      AppPalette.tianyiBlue => dark ? const Color(0xFF00344F) : Colors.white,
      AppPalette.deepSea => dark ? const Color(0xFF062E6F) : Colors.white,
      AppPalette.sakura => dark ? const Color(0xFF5C0027) : Colors.white,
      AppPalette.amber => dark ? const Color(0xFF412D00) : Colors.white,
      AppPalette.forest => dark ? const Color(0xFF00391F) : Colors.white,
      AppPalette.twilight => dark ? const Color(0xFF2A005C) : Colors.white,
      AppPalette.coral => dark ? const Color(0xFF561F1A) : Colors.white,
    };
  }
}

enum VideoOutputDriver { gpuNext, gpu }

extension VideoOutputDriverLabel on VideoOutputDriver {
  String get label => switch (this) {
    VideoOutputDriver.gpuNext => 'gpu-next',
    VideoOutputDriver.gpu => 'gpu',
  };

  String get mpvValue => switch (this) {
    VideoOutputDriver.gpuNext => 'gpu-next',
    VideoOutputDriver.gpu => 'gpu',
  };
}

enum UpdateChannel { stable, preview }

extension UpdateChannelInfo on UpdateChannel {
  String get label => switch (this) {
    UpdateChannel.stable => '稳定版',
    UpdateChannel.preview => '预览版',
  };

  String get value => name;
}

class AppSettings {
  const AppSettings({
    this.themeMode = ThemeMode.dark,
    this.palette = AppPalette.deepSea,
    this.followCoverColor = false,
    this.shaderProfile = UpscaleProfile.auto,
    this.shaderTier = ShaderTier.balanced,
    this.forceUpscale = false,
    this.rtxVsr = false,
    this.outputDriver = VideoOutputDriver.gpu,
    this.hardwareDecoding = true,
    this.playerVolume = 80,
    this.playerMuted = false,
    this.audioNormalizationEnabled = false,
    this.audioNormalizationTarget = AudioNormalizationTarget.standard,
    this.lastVideoQualityQn,
    this.lastLiveQualityQn,
    this.liveTimeshiftCacheTier = LiveTimeshiftCacheTier.defaultTier,
    this.updateChannel = UpdateChannel.stable,
    this.autoCheckUpdates = true,
    this.ignoredUpdateVersion = '',
    this.lastSeenAppVersion = '',
    this.filterTextRules = const [],
    this.filterRegexRules = const [],
    this.filterUserRules = const [],
    this.danmakuOpacity = 0.85,
    this.danmakuArea = 1.0,
    this.danmakuSafeArea = true,
    this.danmakuFontSize = kDanmakuFontStandard,
    this.danmakuMergeDuplicates = true,
    this.danmakuPerformanceMode = false,
    this.danmakuSmartMask = false,
    this.danmakuSmartMaskFeather = false,
    this.danmakuSendMode = DanmakuCommentMode.scroll,
    this.danmakuSendColor = 0xFFFFFFFF,
    this.biliSubtitleFontSize = 18.0,
    this.biliSubtitleBgOpacity = 0.65,
    this.biliSubtitlePreferredLang = '',
    this.offlineAsrThreads = 2,
    this.offlineAsrDefaultLanguage = 'auto',
    this.offlineAsrPreferGpu = true,
    this.offlineAsrTranslateEnabled = false,
    this.offlineAsrBilingual = true,
    this.offlineAsrTranslateProvider = 'deepseek',
    this.offlineAsrTranslateBaseUrl = 'https://api.deepseek.com',
    this.offlineAsrTranslateModel = 'deepseek-flash',
    this.animeSkipAds = true,
    this.animeDanmakuEnabled = true,
    this.animeBangumiEnabled = false,
    this.animeBangumiApiBaseUrl = 'https://api.bgm.tv',
    this.animeBangumiImageBaseUrl = 'https://lain.bgm.tv',
    this.animeBangumiProxy = '',
    this.animeWebViewSniffEnabled = false,
    this.animeShaderEnabled = true,
    this.animeShaderTier = ShaderTier.balanced,
    this.animeTimelineFilter = TimelineWatchFilter.all,
    this.animeTimelineSort = TimelineSortMode.original,
    this.aiCommentFilterEnabled = true,
    this.aiCommentFilterMode = AiCommentFilterMode.collapse,
    this.aiCommentSensitivity = AiCommentSensitivity.standard,
    this.aiCommentBaitBoostEnabled = true,
    this.aiCommentFoldSummons = true,
    this.aiCommentExemptHighLikes = true,
    this.aiCommentBaitWords = kDefaultAiBaitWords,
    this.commentCloudLinkEnabled = true,
    this.downloadDirectory = '',
    this.shortcuts = const ShortcutBindings.defaults(),
  });

  final ThemeMode themeMode;
  final AppPalette palette;
  final bool followCoverColor;
  final UpscaleProfile shaderProfile;
  final ShaderTier shaderTier;

  /// Session sub-option of the Bilibili shader menu: ignore the viewport/fps
  /// skip guards and run the selected chain on a supersampled output texture.
  /// The main enhancement toggle still starts off for every new player.
  final bool forceUpscale;
  final bool rtxVsr;
  final VideoOutputDriver outputDriver;
  final bool hardwareDecoding;

  /// Shared playback volume for the main, live and anime players. The value is
  /// the last non-zero volume the user chose; muting is tracked separately so
  /// unmuting can restore it.
  final double playerVolume;
  final bool playerMuted;

  /// Automatic EBU R128 loudness leveling using Bilibili's `playurl.volume`
  /// metadata. Keeps the user's logical slider volume untouched.
  final bool audioNormalizationEnabled;
  final AudioNormalizationTarget audioNormalizationTarget;

  /// Last quality the user picked from the point-on-demand quality menu.
  /// `null` means "ask for the account's highest tier".
  final int? lastVideoQualityQn;

  /// Last quality the user picked from the live quality menu.
  /// `null` means "ask for the account's highest tier".
  final int? lastLiveQualityQn;

  /// Bounded live timeshift back-buffer tier (0/64/128/256/512 MB).
  final LiveTimeshiftCacheTier liveTimeshiftCacheTier;

  final UpdateChannel updateChannel;
  final bool autoCheckUpdates;

  /// Release version the user chose to ignore. Empty means "nothing ignored".
  final String ignoredUpdateVersion;

  /// The app version whose post-update highlights were already shown. Empty
  /// means a fresh install (or an old settings file before this field existed).
  final String lastSeenAppVersion;
  final List<String> filterTextRules;
  final List<String> filterRegexRules;
  final List<String> filterUserRules;

  /// Player danmaku preferences. Kept separate from [DanmakuOption] so the
  /// persisted model does not depend on the vendored renderer package.
  final double danmakuOpacity;
  final double danmakuArea;
  final bool danmakuSafeArea;
  final double danmakuFontSize;
  final bool danmakuMergeDuplicates;
  final bool danmakuPerformanceMode;
  final bool danmakuSmartMask;

  /// Optional soft-edge feathering for the `.webmask` cutout. Defaults off.
  final bool danmakuSmartMaskFeather;
  final DanmakuCommentMode danmakuSendMode;
  final int danmakuSendColor;

  /// Bilibili CC/AI subtitle appearance and manual language preference.
  final double biliSubtitleFontSize;
  final double biliSubtitleBgOpacity;
  final String biliSubtitlePreferredLang;

  /// CPU thread cap (1..4, default 2) for the optional offline ASR sidecars.
  /// Activation itself is never persisted; it starts on demand per playback.
  final int offlineAsrThreads;

  /// Default recognition language for the optional multilingual SenseVoice pack
  /// (`auto`, `zh`, `en`, `ja`, `ko`, `yue`).
  final String offlineAsrDefaultLanguage;

  /// Whether the optional multilingual SenseVoice pack prefers Vulkan GPU.
  final bool offlineAsrPreferGpu;

  /// Whether finalized local live captions are translated via configured API.
  final bool offlineAsrTranslateEnabled;

  /// When translation is enabled, show source + translation stacked if true,
  /// or replace with translation only if false.
  final bool offlineAsrBilingual;

  /// Preset id from `TranslatorProviderPreset` (`deepseek`/`dashscope`/etc.).
  final String offlineAsrTranslateProvider;

  /// OpenAI-compatible API base URL (HTTPS required outside loopback).
  final String offlineAsrTranslateBaseUrl;

  /// Model identifier sent to `/chat/completions`.
  final String offlineAsrTranslateModel;

  /// Skips short mid-roll ad blocks in third-party HLS playlists.
  final bool animeSkipAds;

  /// Shows Bilibili / DanDanPlay comments over third-party anime streams.
  final bool animeDanmakuEnabled;

  /// Uses Bangumi for the anime timeline/index. Danmaku matching stays on the
  /// Bilibili PGC provider.
  final bool animeBangumiEnabled;

  /// Bangumi API base. May point at a reverse proxy.
  final String animeBangumiApiBaseUrl;

  /// Cover host used to rewrite `lain.bgm.tv` URLs; may include a path.
  final String animeBangumiImageBaseUrl;

  /// Optional HTTP proxy for Bangumi API requests only.
  final String animeBangumiProxy;

  /// Experimental hidden-WebView fallback for JS-rendered players.
  final bool animeWebViewSniffEnabled;

  /// Anime player-only Anime4K preference. Deliberately separate from
  /// [shaderProfile]/[shaderTier] so the Bilibili player's algorithm choice is
  /// never changed from the anime player.
  final bool animeShaderEnabled;
  final ShaderTier animeShaderTier;
  final TimelineWatchFilter animeTimelineFilter;
  final TimelineSortMode animeTimelineSort;
  final bool aiCommentFilterEnabled;
  final AiCommentFilterMode aiCommentFilterMode;
  final AiCommentSensitivity aiCommentSensitivity;
  final bool aiCommentBaitBoostEnabled;
  final bool aiCommentFoldSummons;
  final bool aiCommentExemptHighLikes;
  final List<String> aiCommentBaitWords;
  final bool commentCloudLinkEnabled;
  final String downloadDirectory;
  final ShortcutBindings shortcuts;

  AiCommentConfig get aiCommentConfig => AiCommentConfig(
    enabled: aiCommentFilterEnabled,
    mode: aiCommentFilterMode,
    sensitivity: aiCommentSensitivity,
    baitBoostEnabled: aiCommentBaitBoostEnabled,
    foldSummons: aiCommentFoldSummons,
    exemptHighLikes: aiCommentExemptHighLikes,
    baitWords: aiCommentBaitWords,
  );

  DanmakuFilter get filter => DanmakuFilter(
    textRules: filterTextRules,
    regexRules: filterRegexRules,
    userRules: filterUserRules,
  );

  AppSettings copyWith({
    ThemeMode? themeMode,
    AppPalette? palette,
    bool? followCoverColor,
    UpscaleProfile? shaderProfile,
    ShaderTier? shaderTier,
    bool? forceUpscale,
    bool? rtxVsr,
    VideoOutputDriver? outputDriver,
    bool? hardwareDecoding,
    double? playerVolume,
    bool? playerMuted,
    bool? audioNormalizationEnabled,
    AudioNormalizationTarget? audioNormalizationTarget,
    int? lastVideoQualityQn,
    int? lastLiveQualityQn,
    LiveTimeshiftCacheTier? liveTimeshiftCacheTier,
    UpdateChannel? updateChannel,
    bool? autoCheckUpdates,
    String? ignoredUpdateVersion,
    String? lastSeenAppVersion,
    List<String>? filterTextRules,
    List<String>? filterRegexRules,
    List<String>? filterUserRules,
    double? danmakuOpacity,
    double? danmakuArea,
    bool? danmakuSafeArea,
    double? danmakuFontSize,
    bool? danmakuMergeDuplicates,
    bool? danmakuPerformanceMode,
    bool? danmakuSmartMask,
    bool? danmakuSmartMaskFeather,
    DanmakuCommentMode? danmakuSendMode,
    int? danmakuSendColor,
    double? biliSubtitleFontSize,
    double? biliSubtitleBgOpacity,
    String? biliSubtitlePreferredLang,
    int? offlineAsrThreads,
    String? offlineAsrDefaultLanguage,
    bool? offlineAsrPreferGpu,
    bool? offlineAsrTranslateEnabled,
    bool? offlineAsrBilingual,
    String? offlineAsrTranslateProvider,
    String? offlineAsrTranslateBaseUrl,
    String? offlineAsrTranslateModel,
    bool? animeSkipAds,
    bool? animeDanmakuEnabled,
    bool? animeBangumiEnabled,
    String? animeBangumiApiBaseUrl,
    String? animeBangumiImageBaseUrl,
    String? animeBangumiProxy,
    bool? animeWebViewSniffEnabled,
    bool? animeShaderEnabled,
    ShaderTier? animeShaderTier,
    TimelineWatchFilter? animeTimelineFilter,
    TimelineSortMode? animeTimelineSort,
    bool? aiCommentFilterEnabled,
    AiCommentFilterMode? aiCommentFilterMode,
    AiCommentSensitivity? aiCommentSensitivity,
    bool? aiCommentBaitBoostEnabled,
    bool? aiCommentFoldSummons,
    bool? aiCommentExemptHighLikes,
    List<String>? aiCommentBaitWords,
    bool? commentCloudLinkEnabled,
    String? downloadDirectory,
    ShortcutBindings? shortcuts,
  }) => AppSettings(
    themeMode: themeMode ?? this.themeMode,
    palette: palette ?? this.palette,
    followCoverColor: followCoverColor ?? this.followCoverColor,
    shaderProfile: shaderProfile ?? this.shaderProfile,
    shaderTier: shaderTier ?? this.shaderTier,
    forceUpscale: forceUpscale ?? this.forceUpscale,
    rtxVsr: rtxVsr ?? this.rtxVsr,
    outputDriver: outputDriver ?? this.outputDriver,
    hardwareDecoding: hardwareDecoding ?? this.hardwareDecoding,
    playerVolume: playerVolume ?? this.playerVolume,
    playerMuted: playerMuted ?? this.playerMuted,
    audioNormalizationEnabled:
        audioNormalizationEnabled ?? this.audioNormalizationEnabled,
    audioNormalizationTarget:
        audioNormalizationTarget ?? this.audioNormalizationTarget,
    lastVideoQualityQn: lastVideoQualityQn ?? this.lastVideoQualityQn,
    lastLiveQualityQn: lastLiveQualityQn ?? this.lastLiveQualityQn,
    liveTimeshiftCacheTier:
        liveTimeshiftCacheTier ?? this.liveTimeshiftCacheTier,
    updateChannel: updateChannel ?? this.updateChannel,
    autoCheckUpdates: autoCheckUpdates ?? this.autoCheckUpdates,
    ignoredUpdateVersion: ignoredUpdateVersion ?? this.ignoredUpdateVersion,
    lastSeenAppVersion: lastSeenAppVersion ?? this.lastSeenAppVersion,
    filterTextRules: List.unmodifiable(filterTextRules ?? this.filterTextRules),
    filterRegexRules: List.unmodifiable(
      filterRegexRules ?? this.filterRegexRules,
    ),
    filterUserRules: List.unmodifiable(filterUserRules ?? this.filterUserRules),
    danmakuOpacity: danmakuOpacity ?? this.danmakuOpacity,
    danmakuArea: danmakuArea ?? this.danmakuArea,
    danmakuSafeArea: danmakuSafeArea ?? this.danmakuSafeArea,
    danmakuFontSize: danmakuFontSize ?? this.danmakuFontSize,
    danmakuMergeDuplicates:
        danmakuMergeDuplicates ?? this.danmakuMergeDuplicates,
    danmakuPerformanceMode:
        danmakuPerformanceMode ?? this.danmakuPerformanceMode,
    danmakuSmartMask: danmakuSmartMask ?? this.danmakuSmartMask,
    danmakuSmartMaskFeather:
        danmakuSmartMaskFeather ?? this.danmakuSmartMaskFeather,
    danmakuSendMode: danmakuSendMode ?? this.danmakuSendMode,
    danmakuSendColor: danmakuSendColor ?? this.danmakuSendColor,
    biliSubtitleFontSize: biliSubtitleFontSize ?? this.biliSubtitleFontSize,
    biliSubtitleBgOpacity: biliSubtitleBgOpacity ?? this.biliSubtitleBgOpacity,
    biliSubtitlePreferredLang:
        biliSubtitlePreferredLang ?? this.biliSubtitlePreferredLang,
    offlineAsrThreads: (offlineAsrThreads ?? this.offlineAsrThreads).clamp(
      1,
      4,
    ),
    offlineAsrDefaultLanguage: normalizeAsrLanguage(
      offlineAsrDefaultLanguage ?? this.offlineAsrDefaultLanguage,
    ),
    offlineAsrPreferGpu: offlineAsrPreferGpu ?? this.offlineAsrPreferGpu,
    offlineAsrTranslateEnabled:
        offlineAsrTranslateEnabled ?? this.offlineAsrTranslateEnabled,
    offlineAsrBilingual: offlineAsrBilingual ?? this.offlineAsrBilingual,
    offlineAsrTranslateProvider:
        offlineAsrTranslateProvider ?? this.offlineAsrTranslateProvider,
    offlineAsrTranslateBaseUrl:
        offlineAsrTranslateBaseUrl ?? this.offlineAsrTranslateBaseUrl,
    offlineAsrTranslateModel:
        offlineAsrTranslateModel ?? this.offlineAsrTranslateModel,
    animeSkipAds: animeSkipAds ?? this.animeSkipAds,
    animeDanmakuEnabled: animeDanmakuEnabled ?? this.animeDanmakuEnabled,
    animeBangumiEnabled: animeBangumiEnabled ?? this.animeBangumiEnabled,
    animeBangumiApiBaseUrl:
        animeBangumiApiBaseUrl ?? this.animeBangumiApiBaseUrl,
    animeBangumiImageBaseUrl:
        animeBangumiImageBaseUrl ?? this.animeBangumiImageBaseUrl,
    animeBangumiProxy: animeBangumiProxy ?? this.animeBangumiProxy,
    animeWebViewSniffEnabled:
        animeWebViewSniffEnabled ?? this.animeWebViewSniffEnabled,
    animeShaderEnabled: animeShaderEnabled ?? this.animeShaderEnabled,
    animeShaderTier: animeShaderTier ?? this.animeShaderTier,
    animeTimelineFilter: animeTimelineFilter ?? this.animeTimelineFilter,
    animeTimelineSort: animeTimelineSort ?? this.animeTimelineSort,
    aiCommentFilterEnabled:
        aiCommentFilterEnabled ?? this.aiCommentFilterEnabled,
    aiCommentFilterMode: aiCommentFilterMode ?? this.aiCommentFilterMode,
    aiCommentSensitivity: aiCommentSensitivity ?? this.aiCommentSensitivity,
    aiCommentBaitBoostEnabled:
        aiCommentBaitBoostEnabled ?? this.aiCommentBaitBoostEnabled,
    aiCommentFoldSummons: aiCommentFoldSummons ?? this.aiCommentFoldSummons,
    aiCommentExemptHighLikes:
        aiCommentExemptHighLikes ?? this.aiCommentExemptHighLikes,
    aiCommentBaitWords: List.unmodifiable(
      aiCommentBaitWords ?? this.aiCommentBaitWords,
    ),
    commentCloudLinkEnabled:
        commentCloudLinkEnabled ?? this.commentCloudLinkEnabled,
    downloadDirectory: downloadDirectory ?? this.downloadDirectory,
    shortcuts: shortcuts ?? this.shortcuts,
  );

  Map<String, Object?> toJson() => {
    'version': 1,
    'themeMode': themeMode.name,
    'palette': palette.name,
    'followCoverColor': followCoverColor,
    'shaderProfile': shaderProfile.name,
    'shaderTier': shaderTier.name,
    'forceUpscale': forceUpscale,
    'rtxVsr': rtxVsr,
    'outputDriver': outputDriver.name,
    'hardwareDecoding': hardwareDecoding,
    'player_volume': playerVolume,
    'player_muted': playerMuted,
    'audioNormalizationEnabled': audioNormalizationEnabled,
    'audioNormalizationTarget': audioNormalizationTarget.name,
    'lastVideoQualityQn': lastVideoQualityQn,
    'lastLiveQualityQn': lastLiveQualityQn,
    LiveTimeshiftCacheTier.settingsKey: liveTimeshiftCacheTier.megabytes,
    'updateChannel': updateChannel.name,
    'autoCheckUpdates': autoCheckUpdates,
    'ignoredUpdateVersion': ignoredUpdateVersion,
    'lastSeenAppVersion': lastSeenAppVersion,
    'filterTextRules': filterTextRules,
    'filterRegexRules': filterRegexRules,
    'filterUserRules': filterUserRules,
    'danmakuOpacity': danmakuOpacity,
    'danmakuArea': danmakuArea,
    'danmakuSafeArea': danmakuSafeArea,
    'danmakuFontSize': danmakuFontSize,
    'danmakuMergeDuplicates': danmakuMergeDuplicates,
    'danmakuPerformanceMode': danmakuPerformanceMode,
    'danmakuSmartMask': danmakuSmartMask,
    'danmakuSmartMaskFeather': danmakuSmartMaskFeather,
    'danmakuSendMode': danmakuSendMode.name,
    'danmakuSendColor': danmakuSendColor,
    'biliSubtitleFontSize': biliSubtitleFontSize,
    'biliSubtitleBgOpacity': biliSubtitleBgOpacity,
    'biliSubtitlePreferredLang': biliSubtitlePreferredLang,
    'offlineAsrThreads': offlineAsrThreads,
    'offlineAsrDefaultLanguage': offlineAsrDefaultLanguage,
    'offlineAsrPreferGpu': offlineAsrPreferGpu,
    'offlineAsrTranslateEnabled': offlineAsrTranslateEnabled,
    'offlineAsrBilingual': offlineAsrBilingual,
    'offlineAsrTranslateProvider': offlineAsrTranslateProvider,
    'offlineAsrTranslateBaseUrl': offlineAsrTranslateBaseUrl,
    'offlineAsrTranslateModel': offlineAsrTranslateModel,
    'animeSkipAds': animeSkipAds,
    'animeDanmakuEnabled': animeDanmakuEnabled,
    'animeBangumiEnabled': animeBangumiEnabled,
    'animeBangumiApiBaseUrl': animeBangumiApiBaseUrl,
    'animeBangumiImageBaseUrl': animeBangumiImageBaseUrl,
    'animeBangumiProxy': animeBangumiProxy,
    'animeWebViewSniffEnabled': animeWebViewSniffEnabled,
    'animeShaderEnabled': animeShaderEnabled,
    'animeShaderTier': animeShaderTier.name,
    'animeTimelineFilter': animeTimelineFilter.name,
    'animeTimelineSort': animeTimelineSort.name,
    'aiCommentFilterEnabled': aiCommentFilterEnabled,
    'aiCommentFilterMode': aiCommentFilterMode.name,
    'aiCommentSensitivity': aiCommentSensitivity.name,
    'aiCommentBaitBoostEnabled': aiCommentBaitBoostEnabled,
    'aiCommentFoldSummons': aiCommentFoldSummons,
    'aiCommentExemptHighLikes': aiCommentExemptHighLikes,
    'aiCommentBaitWords': aiCommentBaitWords,
    'commentCloudLinkEnabled': commentCloudLinkEnabled,
    'downloadDirectory': downloadDirectory,
    'shortcuts': shortcuts.toJson(),
  };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final fallback = const AppSettings();
    final themeMode = switch (json['themeMode']) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => fallback.themeMode,
    };
    final palette = _enumByName(
      AppPalette.values,
      json['palette'],
      fallback.palette,
    );
    final shader = _enumByName(
      UpscaleProfile.values,
      json['shaderProfile'],
      fallback.shaderProfile,
    );
    final shaderTier = _enumByName(
      ShaderTier.values,
      json['shaderTier'],
      fallback.shaderTier,
    );
    final driver = _enumByName(
      VideoOutputDriver.values,
      json['outputDriver'],
      fallback.outputDriver,
    );
    // The bundled libmpv has libplacebo disabled, so gpu-next cannot open any
    // video output; migrate saved settings to the compatible OpenGL driver.
    final effectiveDriver = driver == VideoOutputDriver.gpuNext
        ? VideoOutputDriver.gpu
        : driver;
    final updateChannel = _enumByName(
      UpdateChannel.values,
      json['updateChannel'],
      fallback.updateChannel,
    );
    return AppSettings(
      themeMode: themeMode,
      palette: palette,
      followCoverColor: _bool(
        json['followCoverColor'],
        fallback.followCoverColor,
      ),
      shaderProfile: shader,
      shaderTier: shaderTier,
      forceUpscale: _bool(json['forceUpscale'], fallback.forceUpscale),
      // RTX VSR is hidden and disabled: the current media_kit/libmpv pipeline
      // renders through OpenGL (vo=libmpv), where d3d11vpp cannot run and would
      // only suspend the working GLSL upscaler. Ignore legacy enabled values.
      rtxVsr: false,
      outputDriver: effectiveDriver,
      hardwareDecoding: _bool(
        json['hardwareDecoding'],
        fallback.hardwareDecoding,
      ),
      playerVolume: _double(
        json['player_volume'],
        fallback.playerVolume,
      ).clamp(0.0, 100.0).toDouble(),
      playerMuted: _bool(json['player_muted'], fallback.playerMuted),
      audioNormalizationEnabled: _bool(
        json['audioNormalizationEnabled'],
        fallback.audioNormalizationEnabled,
      ),
      audioNormalizationTarget: _enumByName(
        AudioNormalizationTarget.values,
        json['audioNormalizationTarget'],
        fallback.audioNormalizationTarget,
      ),
      lastVideoQualityQn: _qualityQn(json['lastVideoQualityQn']),
      lastLiveQualityQn: _qualityQn(json['lastLiveQualityQn']),
      liveTimeshiftCacheTier: LiveTimeshiftCacheTier.fromJsonValue(
        json[LiveTimeshiftCacheTier.settingsKey],
      ),
      updateChannel: updateChannel,
      autoCheckUpdates: _bool(
        json['autoCheckUpdates'],
        fallback.autoCheckUpdates,
      ),
      ignoredUpdateVersion:
          json['ignoredUpdateVersion']?.toString().trim() ??
          fallback.ignoredUpdateVersion,
      lastSeenAppVersion:
          json['lastSeenAppVersion']?.toString().trim() ??
          fallback.lastSeenAppVersion,
      filterTextRules: _strings(json['filterTextRules']),
      filterRegexRules: _strings(json['filterRegexRules']),
      filterUserRules: _strings(json['filterUserRules']),
      danmakuOpacity: _double(
        json['danmakuOpacity'],
        fallback.danmakuOpacity,
      ).clamp(0.05, 1.0),
      danmakuArea: _danmakuArea(json['danmakuArea'], fallback.danmakuArea),
      danmakuSafeArea: _bool(json['danmakuSafeArea'], fallback.danmakuSafeArea),
      danmakuFontSize: normalizeDanmakuFontSize(
        json['danmakuFontSize'],
        fallback.danmakuFontSize,
      ),
      danmakuMergeDuplicates: _bool(
        json['danmakuMergeDuplicates'],
        fallback.danmakuMergeDuplicates,
      ),
      danmakuPerformanceMode: _bool(
        json['danmakuPerformanceMode'],
        fallback.danmakuPerformanceMode,
      ),
      danmakuSmartMask: _bool(
        json['danmakuSmartMask'],
        fallback.danmakuSmartMask,
      ),
      danmakuSmartMaskFeather: _bool(
        json['danmakuSmartMaskFeather'],
        fallback.danmakuSmartMaskFeather,
      ),
      danmakuSendMode: _enumByName(
        DanmakuCommentMode.values,
        json['danmakuSendMode'],
        fallback.danmakuSendMode,
      ),
      danmakuSendColor: _color(
        json['danmakuSendColor'],
        fallback.danmakuSendColor,
      ),
      biliSubtitleFontSize: _subtitleFontSize(
        json['biliSubtitleFontSize'],
        fallback.biliSubtitleFontSize,
      ),
      biliSubtitleBgOpacity: _double(
        json['biliSubtitleBgOpacity'],
        fallback.biliSubtitleBgOpacity,
      ).clamp(0.0, 0.9),
      biliSubtitlePreferredLang: _string(
        json['biliSubtitlePreferredLang'],
        fallback.biliSubtitlePreferredLang,
      ),
      offlineAsrThreads: (json['offlineAsrThreads'] is num
              ? (json['offlineAsrThreads'] as num).toInt()
              : fallback.offlineAsrThreads)
          .clamp(1, 4),
      offlineAsrDefaultLanguage: normalizeAsrLanguage(
        _string(
          json['offlineAsrDefaultLanguage'],
          fallback.offlineAsrDefaultLanguage,
        ),
      ),
      offlineAsrPreferGpu: _bool(
        json['offlineAsrPreferGpu'],
        fallback.offlineAsrPreferGpu,
      ),
      offlineAsrTranslateEnabled: _bool(
        json['offlineAsrTranslateEnabled'],
        fallback.offlineAsrTranslateEnabled,
      ),
      offlineAsrBilingual: _bool(
        json['offlineAsrBilingual'],
        fallback.offlineAsrBilingual,
      ),
      offlineAsrTranslateProvider: _string(
        json['offlineAsrTranslateProvider'],
        fallback.offlineAsrTranslateProvider,
      ),
      offlineAsrTranslateBaseUrl: _string(
        json['offlineAsrTranslateBaseUrl'],
        fallback.offlineAsrTranslateBaseUrl,
      ),
      offlineAsrTranslateModel: _normalizeTranslateModel(
        provider: _string(
          json['offlineAsrTranslateProvider'],
          fallback.offlineAsrTranslateProvider,
        ),
        model: _string(
          json['offlineAsrTranslateModel'],
          fallback.offlineAsrTranslateModel,
        ),
      ),
      animeSkipAds: _bool(json['animeSkipAds'], fallback.animeSkipAds),
      animeDanmakuEnabled: _bool(
        json['animeDanmakuEnabled'],
        fallback.animeDanmakuEnabled,
      ),
      animeBangumiEnabled: _bool(
        json['animeBangumiEnabled'],
        fallback.animeBangumiEnabled,
      ),
      animeBangumiApiBaseUrl: _string(
        json['animeBangumiApiBaseUrl'],
        fallback.animeBangumiApiBaseUrl,
      ),
      animeBangumiImageBaseUrl: _string(
        json['animeBangumiImageBaseUrl'],
        fallback.animeBangumiImageBaseUrl,
      ),
      animeBangumiProxy: _string(
        json['animeBangumiProxy'],
        fallback.animeBangumiProxy,
      ),
      animeWebViewSniffEnabled: _bool(
        json['animeWebViewSniffEnabled'],
        fallback.animeWebViewSniffEnabled,
      ),
      animeShaderEnabled: _bool(
        json['animeShaderEnabled'],
        fallback.animeShaderEnabled,
      ),
      animeShaderTier: _enumByName(
        ShaderTier.values,
        json['animeShaderTier'],
        fallback.animeShaderTier,
      ),
      animeTimelineFilter: _enumByName(
        TimelineWatchFilter.values,
        json['animeTimelineFilter'],
        fallback.animeTimelineFilter,
      ),
      animeTimelineSort: _enumByName(
        TimelineSortMode.values,
        json['animeTimelineSort'],
        fallback.animeTimelineSort,
      ),
      aiCommentFilterEnabled: _bool(
        json['aiCommentFilterEnabled'],
        fallback.aiCommentFilterEnabled,
      ),
      aiCommentFilterMode: _enumByName(
        AiCommentFilterMode.values,
        json['aiCommentFilterMode'],
        fallback.aiCommentFilterMode,
      ),
      aiCommentSensitivity: _enumByName(
        AiCommentSensitivity.values,
        json['aiCommentSensitivity'],
        fallback.aiCommentSensitivity,
      ),
      aiCommentBaitBoostEnabled: _bool(
        json['aiCommentBaitBoostEnabled'],
        fallback.aiCommentBaitBoostEnabled,
      ),
      aiCommentFoldSummons: _bool(
        json['aiCommentFoldSummons'],
        fallback.aiCommentFoldSummons,
      ),
      aiCommentExemptHighLikes: _bool(
        json['aiCommentExemptHighLikes'],
        fallback.aiCommentExemptHighLikes,
      ),
      aiCommentBaitWords: json.containsKey('aiCommentBaitWords')
          ? _strings(json['aiCommentBaitWords'])
          : fallback.aiCommentBaitWords,
      commentCloudLinkEnabled: _bool(
        json['commentCloudLinkEnabled'],
        fallback.commentCloudLinkEnabled,
      ),
      downloadDirectory: _string(
        json['downloadDirectory'],
        fallback.downloadDirectory,
      ),
      shortcuts: ShortcutBindings.fromJson(json['shortcuts']),
    );
  }
}

T _enumByName<T extends Enum>(List<T> values, Object? name, T fallback) {
  if (name is String) {
    for (final value in values) {
      if (value.name == name) return value;
    }
  }
  return fallback;
}

String _normalizeTranslateModel({
  required String provider,
  required String model,
}) {
  final p = provider.trim().toLowerCase();
  final m = model.trim();
  // Migrate deprecated DeepSeek legacy alias to the current V4.1 Flash handle.
  if (p == 'deepseek' && (m.isEmpty || m == 'deepseek-chat')) {
    return 'deepseek-flash';
  }
  return m;
}

bool _bool(Object? value, bool fallback) => value is bool ? value : fallback;

String _string(Object? value, String fallback) =>
    value is String ? value.trim() : fallback;

double _double(Object? value, double fallback) =>
    value is num ? value.toDouble() : fallback;

int? _qualityQn(Object? value) {
  final qn = value is num ? value.toInt() : null;
  return qn != null && qn > 0 && qn <= 65535 ? qn : null;
}

double _danmakuArea(Object? value, double fallback) {
  final area = _double(value, fallback);
  return area == 0.25 || area == 0.5 || area == 1.0 ? area : fallback;
}

double _subtitleFontSize(Object? value, double fallback) {
  final size = _double(value, fallback);
  return size == 14.0 || size == 18.0 || size == 22.0 ? size : fallback;
}

int _color(Object? value, int fallback) {
  if (value is! num) return fallback;
  final color = value.toInt();
  return color >= 0 && color <= 0xFFFFFF ? color : fallback;
}

List<String> _strings(Object? value) {
  if (value is! List) return const [];
  return List.unmodifiable(
    value
        .whereType<String>()
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty),
  );
}
