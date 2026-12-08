import 'dart:io';

import 'package:bilipure/core/player/quality_policy.dart';
import 'package:bilipure/core/storage/settings_store.dart';
import 'package:bilipure/providers/app_settings_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('account tier selects the highest standard quality', () {
    expect(PlayerQualityPolicy.videoTierQn(vip: true), 127);
    expect(PlayerQualityPolicy.videoTierQn(vip: false), 80);
    expect(PlayerQualityPolicy.liveTierQn(vip: true), 30000);
    expect(PlayerQualityPolicy.liveTierQn(vip: false), 10000);

    expect(
      PlayerQualityPolicy.videoInitialQn(remembered: null, vip: false),
      80,
    );
    expect(PlayerQualityPolicy.videoInitialQn(remembered: 116, vip: true), 116);
    expect(
      PlayerQualityPolicy.liveInitialQn(remembered: null, vip: true),
      30000,
    );
    expect(
      PlayerQualityPolicy.liveInitialQn(remembered: 10000, vip: false),
      10000,
    );
  });

  test('tier fallback is limited to a remembered miss', () {
    expect(
      PlayerQualityPolicy.needsTierFallback(
        rememberedQn: null,
        requestedQn: 80,
        actualQn: 80,
        tierQn: 80,
      ),
      isFalse,
    );
    expect(
      PlayerQualityPolicy.needsTierFallback(
        rememberedQn: 116,
        requestedQn: 116,
        actualQn: 116,
        tierQn: 127,
      ),
      isFalse,
    );
    expect(
      PlayerQualityPolicy.needsTierFallback(
        rememberedQn: 116,
        requestedQn: 116,
        actualQn: 80,
        tierQn: 127,
      ),
      isTrue,
    );
    expect(
      PlayerQualityPolicy.needsTierFallback(
        rememberedQn: 10000,
        requestedQn: 10000,
        actualQn: 250,
        tierQn: 30000,
      ),
      isTrue,
    );
    expect(
      PlayerQualityPolicy.needsTierFallback(
        rememberedQn: 80,
        requestedQn: 80,
        actualQn: 64,
        tierQn: 80,
      ),
      isFalse,
    );
  });

  test(
    'settings controller persists point-on-demand and live memories',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'bilipure-quality-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final store = SettingsStore(directory: directory);
      final container = ProviderContainer(
        overrides: [settingsStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);

      final controller = container.read(appSettingsProvider.notifier);
      await controller.setLastVideoQualityQn(116);
      await controller.setLastLiveQualityQn(20000);
      expect(container.read(appSettingsProvider).lastVideoQualityQn, 116);
      expect(container.read(appSettingsProvider).lastLiveQualityQn, 20000);

      final reloaded = await store.load();
      expect(reloaded.lastVideoQualityQn, 116);
      expect(reloaded.lastLiveQualityQn, 20000);

      await controller.setLastVideoQualityQn(0);
      expect(container.read(appSettingsProvider).lastVideoQualityQn, 116);
    },
  );
}
