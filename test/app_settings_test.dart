import 'dart:io';

import 'package:bilipure/core/live/live_timeshift.dart';
import 'package:bilipure/core/player/shader_service.dart';
import 'package:bilipure/core/storage/settings_store.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:bilipure/models/danmaku_comment.dart';
import 'package:bilipure/providers/app_settings_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory directory;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('bilipure-settings-');
  });
  tearDown(() => directory.delete(recursive: true));

  test('settings JSON round-trips every persisted field', () {
    const original = AppSettings(
      themeMode: ThemeMode.light,
      palette: AppPalette.pinkBlue,
      followCoverColor: true,
      shaderProfile: UpscaleProfile.videoCnn,
      shaderTier: ShaderTier.ultra,
      forceUpscale: true,
      rtxVsr: true,
      outputDriver: VideoOutputDriver.gpu,
      hardwareDecoding: false,
      playerVolume: 37.5,
      playerMuted: true,
      lastVideoQualityQn: 116,
      lastLiveQualityQn: 10000,
      liveTimeshiftCacheTier: LiveTimeshiftCacheTier.mb512,
      ignoredUpdateVersion: '0.3.0',
      filterTextRules: ['剧透'],
      filterRegexRules: ['^广告'],
      filterUserRules: ['abc123'],
      danmakuOpacity: 0.45,
      danmakuArea: 0.5,
      danmakuSafeArea: false,
      danmakuMergeDuplicates: false,
      danmakuPerformanceMode: true,
      danmakuSmartMaskFeather: true,
      danmakuFontSize: 31,
      danmakuSendMode: DanmakuCommentMode.top,
      danmakuSendColor: 0xFE0302,
      animeSkipAds: false,
      animeDanmakuEnabled: false,
      animeBangumiEnabled: true,
      animeBangumiApiBaseUrl: 'https://bgm.example/api',
      animeBangumiImageBaseUrl: 'https://bgm.example/img',
      animeBangumiProxy: 'PROXY 127.0.0.1:7890',
      animeWebViewSniffEnabled: true,
      animeShaderEnabled: false,
      animeShaderTier: ShaderTier.fast,
    );
    final restored = AppSettings.fromJson(original.toJson());
    expect(restored.themeMode, ThemeMode.light);
    expect(restored.palette, AppPalette.pinkBlue);
    expect(restored.followCoverColor, isTrue);
    expect(restored.shaderProfile, UpscaleProfile.videoCnn);
    expect(restored.shaderTier, ShaderTier.ultra);
    expect(restored.forceUpscale, isTrue);
    // Legacy persisted rtxVsr=true is ignored while the option is hidden.
    expect(restored.rtxVsr, isFalse);
    expect(restored.outputDriver, VideoOutputDriver.gpu);
    expect(restored.hardwareDecoding, isFalse);
    expect(restored.playerVolume, closeTo(37.5, 0.001));
    expect(restored.playerMuted, isTrue);
    expect(restored.lastVideoQualityQn, 116);
    expect(restored.lastLiveQualityQn, 10000);
    expect(restored.liveTimeshiftCacheTier, LiveTimeshiftCacheTier.mb512);
    expect(restored.ignoredUpdateVersion, '0.3.0');
    expect(restored.filter.textRules, ['剧透']);
    expect(restored.filter.regexRules, ['^广告']);
    expect(restored.filter.userRules, ['abc123']);
    expect(restored.danmakuOpacity, closeTo(0.45, 0.001));
    expect(restored.danmakuArea, 0.5);
    expect(restored.danmakuSafeArea, isFalse);
    expect(restored.danmakuMergeDuplicates, isFalse);
    expect(restored.danmakuPerformanceMode, isTrue);
    expect(restored.danmakuSmartMaskFeather, isTrue);
    expect(restored.danmakuFontSize, 31);
    expect(restored.danmakuSendMode, DanmakuCommentMode.top);
    expect(restored.danmakuSendColor, 0xFE0302);
    expect(restored.animeSkipAds, isFalse);
    expect(restored.animeDanmakuEnabled, isFalse);
    expect(restored.animeBangumiEnabled, isTrue);
    expect(restored.animeBangumiApiBaseUrl, 'https://bgm.example/api');
    expect(restored.animeBangumiImageBaseUrl, 'https://bgm.example/img');
    expect(restored.animeBangumiProxy, 'PROXY 127.0.0.1:7890');
    expect(restored.animeWebViewSniffEnabled, isTrue);
    expect(restored.animeShaderEnabled, isFalse);
    expect(restored.animeShaderTier, ShaderTier.fast);
  });

  test('legacy settings keep optional sources disabled by default', () {
    final settings = AppSettings.fromJson({'themeMode': 'dark'});
    expect(settings.animeBangumiEnabled, isFalse);
    expect(settings.animeBangumiApiBaseUrl, 'https://api.bgm.tv');
    expect(settings.animeBangumiImageBaseUrl, 'https://lain.bgm.tv');
    expect(settings.animeBangumiProxy, '');
    expect(settings.animeWebViewSniffEnabled, isFalse);
    expect(settings.animeShaderEnabled, isTrue);
    expect(settings.animeShaderTier, ShaderTier.balanced);
    expect(settings.forceUpscale, isFalse);
    expect(settings.playerVolume, 80);
    expect(settings.playerMuted, isFalse);
    expect(settings.danmakuMergeDuplicates, isTrue);
    expect(settings.danmakuPerformanceMode, isFalse);
    expect(settings.danmakuSmartMaskFeather, isFalse);
  });

  test('live timeshift cache tiers round-trip and fall back to 128 MB', () {
    for (final tier in LiveTimeshiftCacheTier.values) {
      final settings = AppSettings(liveTimeshiftCacheTier: tier);
      final json = settings.toJson();
      expect(json[LiveTimeshiftCacheTier.settingsKey], tier.megabytes);
      expect(
        AppSettings.fromJson(json).liveTimeshiftCacheTier,
        tier,
        reason: 'tier $tier',
      );
    }
    expect(
      AppSettings.fromJson({'themeMode': 'dark'}).liveTimeshiftCacheTier,
      LiveTimeshiftCacheTier.mb128,
    );
    for (final invalid in <Object?>[-1, 96, 1024, '128', 64.5, null, true]) {
      final settings = AppSettings.fromJson({
        LiveTimeshiftCacheTier.settingsKey: invalid,
        'themeMode': 'light',
      });
      expect(
        settings.liveTimeshiftCacheTier,
        LiveTimeshiftCacheTier.mb128,
        reason: 'invalid=$invalid',
      );
      expect(settings.themeMode, ThemeMode.light);
    }
  });

  test('player volume is clamped and malformed values fall back', () {
    expect(AppSettings.fromJson({'player_volume': 180}).playerVolume, 100);
    expect(AppSettings.fromJson({'player_volume': -12}).playerVolume, 0);
    expect(AppSettings.fromJson({'player_volume': 'loud'}).playerVolume, 80);
    expect(AppSettings.fromJson({'player_muted': 'yes'}).playerMuted, isFalse);
  });

  test(
    'legacy preferredQuality and out-of-range quality memories are ignored',
    () {
      final settings = AppSettings.fromJson({
        'preferredQuality': 'qn116',
        'lastVideoQualityQn': 999999,
        'lastLiveQualityQn': 0,
      });
      expect(settings.lastVideoQualityQn, isNull);
      expect(settings.lastLiveQualityQn, isNull);
    },
  );

  test('invalid danmaku preferences fall back or clamp', () {
    final settings = AppSettings.fromJson({
      'danmakuOpacity': 0,
      'danmakuArea': 0.7,
      'danmakuSafeArea': 'yes',
      'danmakuMergeDuplicates': 'yes',
      'danmakuPerformanceMode': 'yes',
      'danmakuSmartMaskFeather': 'yes',
      'danmakuFontSize': 99,
      'danmakuSendMode': 'unknown',
      'danmakuSendColor': -1,
    });
    expect(settings.danmakuOpacity, 0.05);
    expect(settings.danmakuArea, 1.0);
    expect(settings.danmakuSafeArea, isTrue);
    expect(settings.danmakuMergeDuplicates, isTrue);
    expect(settings.danmakuPerformanceMode, isFalse);
    expect(settings.danmakuSmartMaskFeather, isFalse);
    expect(settings.danmakuFontSize, 25);
    expect(settings.danmakuSendMode, DanmakuCommentMode.scroll);
    expect(settings.danmakuSendColor, 0xFFFFFFFF);
  });

  test('legacy gpu-next setting migrates to the supported gpu driver', () {
    final settings = AppSettings.fromJson({'outputDriver': 'gpuNext'});
    expect(settings.outputDriver, VideoOutputDriver.gpu);
  });

  test('legacy danmaku font tiers migrate one step up', () {
    expect(const AppSettings().danmakuFontSize, 25);
    expect(AppSettings.fromJson({'danmakuFontSize': 14}).danmakuFontSize, 20);
    expect(AppSettings.fromJson({'danmakuFontSize': 18}).danmakuFontSize, 20);
    expect(AppSettings.fromJson({'danmakuFontSize': 22}).danmakuFontSize, 25);
    expect(AppSettings.fromJson({'danmakuFontSize': 20}).danmakuFontSize, 20);
    expect(AppSettings.fromJson({'danmakuFontSize': 25}).danmakuFontSize, 25);
    expect(AppSettings.fromJson({'danmakuFontSize': 31}).danmakuFontSize, 31);
    // Subtitles keep their own 14/18/22 tiers.
    expect(AppSettings.fromJson({'biliSubtitleFontSize': 22}).biliSubtitleFontSize, 22);
  });

  test('invalid settings values fall back without losing valid fields', () {
    final settings = AppSettings.fromJson({
      'themeMode': 'system',
      'palette': 'unknown',
      'shaderProfile': 'unknown',
      'shaderTier': 'unknown',
      'outputDriver': 'unknown',
      'lastVideoQualityQn': -5,
      'lastLiveQualityQn': 'unknown',
      'dockBlur': false,
      'filterTextRules': [' 规则 ', '', 3],
    });
    expect(settings.themeMode, ThemeMode.dark);
    expect(settings.palette, AppPalette.deepSea);
    expect(settings.shaderProfile, UpscaleProfile.auto);
    expect(settings.shaderTier, ShaderTier.balanced);
    expect(settings.outputDriver, VideoOutputDriver.gpu);
    expect(settings.lastVideoQualityQn, isNull);
    expect(settings.lastLiveQualityQn, isNull);
    expect(settings.filterTextRules, ['规则']);
  });

  test('settings store persists and reports malformed files', () async {
    final store = SettingsStore(directory: directory);
    expect(await store.load(), isA<AppSettings>());
    const value = AppSettings(
      palette: AppPalette.forest,
      shaderTier: ShaderTier.fast,
      filterTextRules: ['屏蔽'],
    );
    await store.save(value);
    final restored = await store.load();
    expect(restored.palette, AppPalette.forest);
    expect(restored.shaderTier, ShaderTier.fast);
    expect(restored.filterTextRules, ['屏蔽']);

    await File('${directory.path}/settings.json').writeAsString('{broken');
    await expectLater(store.load(), throwsFormatException);
  });

  test(
    'controller updates immediately, persists and resets defaults',
    () async {
      final store = SettingsStore(directory: directory);
      final container = ProviderContainer(
        overrides: [
          settingsStoreProvider.overrideWithValue(store),
          initialSettingsProvider.overrideWithValue(const AppSettings()),
        ],
      );
      addTearDown(container.dispose);

      final controller = container.read(appSettingsProvider.notifier);
      await controller.setPalette(AppPalette.twilight);
      await controller.setShaderTier(ShaderTier.ultra);
      await controller.setDanmakuPreferences(
        opacity: 0.35,
        area: 0.25,
        safeArea: false,
        fontSize: 31,
      );
      await controller.setDanmakuSendMode(DanmakuCommentMode.bottom);
      await controller.setDanmakuSendColor(const Color(0xFF00CD00));
      await controller.setLiveTimeshiftCacheTier(LiveTimeshiftCacheTier.mb256);
      await controller.setAnimeBangumiEnabled(true);
      await controller.setAnimeBangumiApiBaseUrl(' https://bgm.example/api ');
      await controller.setAnimeBangumiImageBaseUrl('https://bgm.example/img');
      await controller.setAnimeBangumiProxy(' PROXY 127.0.0.1:7890 ');
      await controller.setAnimeWebViewSniffEnabled(true);
      expect(container.read(appSettingsProvider).palette, AppPalette.twilight);
      final saved = await store.load();
      expect(saved.palette, AppPalette.twilight);
      expect(saved.shaderTier, ShaderTier.ultra);
      expect(saved.danmakuOpacity, closeTo(0.35, 0.001));
      expect(saved.danmakuArea, 0.25);
      expect(saved.danmakuSafeArea, isFalse);
      expect(saved.danmakuFontSize, 31);
      expect(saved.danmakuSendMode, DanmakuCommentMode.bottom);
      expect(saved.danmakuSendColor, 0x00CD00);
      expect(saved.liveTimeshiftCacheTier, LiveTimeshiftCacheTier.mb256);
      expect(saved.animeBangumiEnabled, isTrue);
      expect(saved.animeBangumiApiBaseUrl, 'https://bgm.example/api');
      expect(saved.animeBangumiImageBaseUrl, 'https://bgm.example/img');
      expect(saved.animeBangumiProxy, 'PROXY 127.0.0.1:7890');
      expect(saved.animeWebViewSniffEnabled, isTrue);

      await controller.reset();
      expect(container.read(appSettingsProvider).palette, AppPalette.deepSea);
      expect(
        container.read(appSettingsProvider).liveTimeshiftCacheTier,
        LiveTimeshiftCacheTier.mb128,
      );
      expect(container.read(appSettingsProvider).animeBangumiEnabled, isFalse);
      expect(
        container.read(appSettingsProvider).animeWebViewSniffEnabled,
        isFalse,
      );
      expect((await store.load()).palette, AppPalette.deepSea);
    },
  );
}
